#!/bin/bash
# maravento.com
#
################################################################################
#
# rclonemgr -- Rclone cloud remote mount and sync manager
# FILE: rclonemgr.sh
#
# DESCRIPTION:
# Manages Rclone cloud remotes (Gdrive, PCloud, Dropbox, OneDrive, Mega...):
# mounts configured remotes as local folders and mirrors two folders per
# remote: cloud download/ to local download/, and local upload/ to cloud
# upload/. Each mirror deletes in its destination what its source lacks.
# Requires Rclone remotes already configured (rclone config) for each
# service.
#
# USAGE:
# COMMAND                                 ACTION
# sudo bash rclonemgr.sh                  Interactive menu
# sudo bash rclonemgr.sh mount --start    Start
# sudo bash rclonemgr.sh mount --stop     Stop
# sudo bash rclonemgr.sh mount --restart  Restart
# sudo bash rclonemgr.sh mount --status   Show status
# sudo bash rclonemgr.sh sync --run       Run synchronization
# sudo bash rclonemgr.sh sync --status    Show status
#
# Without arguments, shows an interactive menu.
#
# LOG: /var/log/rclonemgr.log
#
################################################################################

set -uo pipefail

# root check
if [ "$(command -p id -u)" != "0" ]; then
    echo "$(command -p date '+%Y-%m-%d %H:%M:%S') ERROR: This script must be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

# path for cron
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# awk is a command, not a package: check it before its first use
command -v awk >/dev/null 2>&1 || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: awk not found -abort" >&2; exit 1; }

# prevent overlapping runs
mount_lock="/var/lock/$(basename "$0" .sh)-mount.lock"
sync_lock="/var/lock/$(basename "$0" .sh)-sync.lock"

lock_mount() {
    exec 200>"$mount_lock"
    if ! flock -n 200; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: another mount operation is running -abort" >&2
        exit 1
    fi
}

lock_sync() {
    exec 201>"$sync_lock"
    if ! flock -n 201; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: a sync pass is already running -abort" >&2
        exit 1
    fi
}

# LOG FILE for debugging
log_file="/var/log/rclonemgr.log"
{ > "$log_file"; } 2>/dev/null || true
exec 1> >(tee -a "$log_file")
exec 2>&1

# local_user detection
detect_local_user() {
    local uid_min uid_max
    local user uid best_user="" best_uid=999999

    uid_min=$(awk '/^UID_MIN/{print $2}' /etc/login.defs 2>/dev/null)
    uid_max=$(awk '/^UID_MAX/{print $2}' /etc/login.defs 2>/dev/null)
    uid_min=${uid_min:-1000}
    uid_max=${uid_max:-60000}

    while IFS=: read -r user _ uid _ _ _ shell; do
        [ "$user" = "root" ] && continue
        [ -z "$uid" ] && continue
        [ "$uid" -lt "$uid_min" ] && continue
        [ "$uid" -gt "$uid_max" ] && continue

        case "$shell" in
            */false|*/nologin) continue ;;
        esac

        id -nG "$user" 2>/dev/null | grep -qw sudo || continue

        if [ "$uid" -lt "$best_uid" ]; then
            best_uid="$uid"
            best_user="$user"
        fi
    done </etc/passwd

    [ -n "$best_user" ] || return 1
    echo "$best_user"
}

if ! local_user=$(detect_local_user); then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no local user; create one with sudo access -abort" >&2
    exit 1
fi
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: using local user: $local_user"

# check ipv4 interfaces
list_ifaces() {
    ip -br link show 2>/dev/null | awk '$1 != "lo" {sub(/@.*/, "", $1); printf "%s %s\n", $1, ($2 == "UP") ? "UP" : "DOWN"}'
}

list_ipv4_ifaces() {
    local iface state
    while read -r iface state; do
        [ "$state" = UP ] || continue
        if ip -4 -o addr show dev "$iface" scope global 2>/dev/null \
            | awk '$4 != "" {found=1} END {exit !found}'; then
            printf '%s\n' "$iface"
        fi
    done < <(list_ifaces)
}

check_ipv4_interfaces() {
    local max_attempts=24 attempt=1

    while (( attempt <= max_attempts )); do
        if [ -n "$(list_ipv4_ifaces)" ]; then
            return 0
        fi
        if (( attempt == 1 )); then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: waiting for an interface with IPv4..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no interface with IPv4 -abort" >&2
    exit 1
}

# check internet (essential for @reboot)
check_internet() {
    local max_attempts="${1:-24}" attempt=1

    while (( attempt <= max_attempts )); do
        if getent hosts www.google.com >/dev/null 2>&1; then
            return 0
        fi
        if (( attempt == 1 )); then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: waiting for internet..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    return 1
}

# dependencies
net_checked=0
for dep in fuse3 curl iproute2 libc-bin bsdutils util-linux procps logrotate coreutils grep sudo; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        if [ "$net_checked" -eq 0 ]; then
            if ! command -v ip >/dev/null 2>&1; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: installing iproute2"
                apt-get install -y iproute2 >/dev/null 2>&1 || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install iproute2 -abort" >&2; exit 1; }
                # the download proves link and internet; only IPv4 is left to check
                check_ipv4_interfaces
            else
                check_ipv4_interfaces
                check_internet
            fi
            apt-get update -qq || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot update package lists -abort" >&2; exit 1; }
            net_checked=1
        fi
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: installing $dep"
        if ! apt-get install -y "$dep" >/dev/null 2>&1; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install $dep -abort" >&2
            exit 1
        fi
    fi
done

# dependencies (curl install)
if ! command -v rclone &>/dev/null; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] 'rclone' is not installed" >&2
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] install it with: curl https://rclone.org/install.sh | sudo bash -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

rclone_path="/home/$local_user/rclone"
cloud_path="$rclone_path/cloud"
sync_path="$rclone_path/sync"

# Log Level (INFO, DEBUG, NOTICE, ERROR)
loglevel="NOTICE"

# add any services supported by Rclone
services=(
    # Mega
    mega
    # Pcloud
    pcloud
    # Dropbox
    dropbox
    # Google Drive
    drive
    # MS OneDrive
    onedrive
    # Add more services here as needed
)

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# SERVICE CHECK
# Answers whether the remote is already configured in the user's rclone
is_service_configured() {
    local service_name="$1"
    sudo -u "$local_user" bash -c "rclone listremotes | grep -q '^${service_name}:\$'"
}

# ------------------------------------------------------------------------------
# MOUNT
# ------------------------------------------------------------------------------

# Mounts the configured cloud remote as a local drive

# Exact match against the kernel mount table: a path that only starts the same
# as another mount does not count.
is_mounted() {
    findmnt --kernel --noheadings --mountpoint "$1" >/dev/null 2>&1
}

# MOUNT START
# Creates the mount point and starts rclone for each remote
# rclone mounts keep rclone.log open for as long as they run and never reopen
# it, so the rotation truncates the file in place (copytruncate)
set_rclone_logrotate() {
    local rotate_file="/etc/logrotate.d/rclonemgr"
    cat > "$rotate_file" <<EOF || { echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: cannot write $(basename "$rotate_file") -alert"; return 0; }
$rclone_path/rclone.log {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
    su $local_user $local_user
}
EOF
    chmod 644 "$rotate_file"
}

mount_start() {
    local mount_failed=0
    set_rclone_logrotate
    for service_name in "${services[@]}"; do
        local service_path="$cloud_path/$service_name"
        [ -d "$service_path" ] || sudo -u "$local_user" mkdir -p "$service_path"

        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Mounting $service_name to $service_path"

        if ! is_service_configured "$service_name"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: rclone remote '$service_name' not configured -alert"
            continue
        fi

        if is_mounted "$service_path"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $service_name is already mounted at $service_path -skip"
            continue
        fi

        # --daemon returns when the remote is mounted or has failed (60 s at most)
        if sudo -u "$local_user" timeout 60 rclone mount "$service_name:" "$service_path" \
            --log-file "$rclone_path/rclone.log" \
            --log-level "$loglevel" \
            --vfs-cache-mode writes \
            --daemon \
            >/dev/null 2>&1 200>&- 201>&- && is_mounted "$service_path"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $service_name mounted"
        else
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: $service_name may not be mounted correctly -alert"
            mount_failed=1
        fi
    done

    if (( mount_failed )); then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: mount incomplete -abort" >&2
        return 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Mount start finished"
}

# MOUNT STOP
# Unmounts each mounted remote, forcing it when the graceful way fails
mount_stop() {
    local stop_failed=0 mount_info
    for service_name in "${services[@]}"; do
        local service_path="$cloud_path/$service_name"
        if mount_info=$(findmnt --kernel --raw --noheadings --output FSTYPE,SOURCE --mountpoint "$service_path"); then
            if [[ "$mount_info" != "fuse.rclone $service_name:" ]]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: unexpected mount at $service_name -alert"
                stop_failed=1
                continue
            fi
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Unmounting $service_name"
            if fusermount -u "$service_path" 2>/dev/null; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $service_name unmounted"
            else
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: graceful unmount failed for $service_name, forcing -alert"
                if [[ $(findmnt --kernel --raw --noheadings --output FSTYPE,SOURCE --mountpoint "$service_path") == "fuse.rclone $service_name:" ]] &&
                   fusermount -uz "$service_path"; then
                    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $service_name force-unmounted"
                else
                    echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: cannot unmount $service_name -alert"
                    stop_failed=1
                fi
            fi
        else
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $service_name is not mounted -skip"
        fi
    done

    if (( stop_failed )); then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: unmount incomplete -abort" >&2
        return 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Mount stop finished"
}

# MOUNT RESTART
# Unmounts everything, waits, and mounts again
mount_restart() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Restarting mount..."
    mount_stop || return 1
    sleep 3
    mount_start || return 1
}

# MOUNT STATUS
# Prints which remotes are mounted and lists the rclone mount processes
mount_status() {
    echo "=== Rclone Mount Status ==="

    echo "Mount status:"
    for service_name in "${services[@]}"; do
        local service_path="$cloud_path/$service_name"
        if is_mounted "$service_path"; then
            echo "$service_name is MOUNTED at $service_path"
        else
            echo "$service_name is NOT MOUNTED"
        fi
    done

    echo ""
    echo "Rclone processes:"
    ps aux | grep "[r]clone mount" || echo " No rclone mount processes found"
}

# RUN MOUNT
# Takes the mount action, locks what it needs and calls it
run_mount() {
    case "${1:-}" in
    --start)
        lock_mount
        check_ipv4_interfaces
        check_internet || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no internet connection -abort"; exit 1; }
        mount_start || exit 1
        ;;
    --stop)
        lock_mount
        lock_sync
        mount_stop || exit 1
        ;;
    --restart)
        lock_mount
        lock_sync
        check_ipv4_interfaces
        check_internet || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no internet connection -abort"; exit 1; }
        mount_restart || exit 1
        ;;
    --status) mount_status ;;
    *)
        echo
        echo "Usage: $0 mount { --start | --stop | --restart | --status }"
        echo
        exit 1
        ;;
    esac
}

# ------------------------------------------------------------------------------
# SYNC
# ------------------------------------------------------------------------------

# Two one-way mirrors: cloud download to local, local upload to cloud

# SYNC TRANSFER
# Copies one direction between a local folder and the mounted cloud
sync_transfer() {
    local direction="$1" service_name="$2" src="$3" dst="$4" dst_contents
    # A missing source is created only when the destination is readable and empty
    if ! sudo -u "$local_user" test -d "$src"; then
        if ! sudo -u "$local_user" mkdir -p -- "$dst" ||
            ! dst_contents=$(sudo -u "$local_user" ls -A -- "$dst"); then
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: cannot prepare $service_name sync folders -alert"
            return 1
        fi
        if [ -n "$dst_contents" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: $service_name $direction source folder missing -alert"
            return 1
        fi
    fi
    if ! sudo -u "$local_user" mkdir -p -- "$src" "$dst"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: cannot prepare $service_name sync folders -alert"
        return 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Sync $direction $service_name"
    if sudo -u "$local_user" rclone sync "$src" "$dst" --update --modify-window 1h --skip-links --verbose --transfers 30 --checkers 8 --contimeout 60s --timeout 300s --retries 3 --low-level-retries 10 --stats 1s --stats-file-name-length 0 --log-file="$rclone_path/rsync.log"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Sync $direction $service_name completed"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: Sync $direction $service_name failed -alert"
        return 1
    fi
}

# SYNC RUN
# Syncs download and upload folders for every mounted remote
sync_run() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Run Sync"
    logger -t rclonemgr "Run Sync" || true
    local sync_failed=0

    for service_name in "${services[@]}"; do
        local service_path="$cloud_path/$service_name"
        if ! is_service_configured "$service_name"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $service_name is not configured in rclone -skip"
            continue
        fi
        if ! is_mounted "$service_path"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $service_name is not mounted -skip"
            continue
        fi

        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $service_name is mounted"
        sync_transfer "Download" "$service_name" "$service_path/download" "$sync_path/$service_name/download" || sync_failed=1
        sync_transfer "Upload" "$service_name" "$sync_path/$service_name/upload" "$service_path/upload" || sync_failed=1
    done

    return "$sync_failed"
}

# SYNC STATUS
# Prints, per remote, whether it is configured and whether it is mounted
sync_status() {
    echo "=== Rclone Sync Status ==="
    for service_name in "${services[@]}"; do
        if is_service_configured "$service_name"; then
            if is_mounted "$cloud_path/$service_name"; then
                echo "$service_name: configured, mounted"
            else
                echo "$service_name: configured, NOT mounted (sync will skip it)"
            fi
        else
            echo "$service_name: NOT configured in Rclone"
        fi
    done
}

# RUN SYNC
# Takes the sync action, locks what it needs and calls it
run_sync() {
    case "${1:-}" in
    --run)
        lock_sync
        check_ipv4_interfaces
        check_internet || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no internet connection -abort"; exit 1; }
        sync_run || {
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: sync finished with failures -alert"
            exit 1
        }
        ;;
    --status) sync_status ;;
    *)
        echo
        echo "Usage: $0 sync { --run | --status }"
        echo
        exit 1
        ;;
    esac
}

# ------------------------------------------------------------------------------
# MENU
# ------------------------------------------------------------------------------

# Interactive menu shown when the script runs without arguments

# SHOW MENU
# Lists the seven options and runs the one chosen
show_menu() {
    echo ""
    echo "==== Rclone Manager ===="
    echo "1) Mount start"
    echo "2) Mount stop"
    echo "3) Mount restart"
    echo "4) Mount status"
    echo "5) Sync run"
    echo "6) Sync status"
    echo "7) Exit"
    read -rp "Select an option [1-7] [7]: " opt
    echo ""
    if [ -z "$opt" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no option selected, exit -skip"
        opt=7
    fi
    case "$opt" in
    1) run_mount --start ;;
    2) run_mount --stop ;;
    3) run_mount --restart ;;
    4) run_mount --status ;;
    5) run_sync --run ;;
    6) run_sync --status ;;
    7) ;;
    *) echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2; exit 1 ;;
    esac
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

# Dispatch the requested mode and action to its function

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: rclonemgr start..."

requested_mode="${1:-}"
requested_action="${2:-}"

case "$requested_mode" in
mount)
    run_mount "$requested_action"
    ;;
sync)
    run_sync "$requested_action"
    ;;
'')
    show_menu
    ;;
*)
    echo
    echo "Usage: $0 { mount { --start | --stop | --restart | --status } | sync { --run | --status } }"
    echo
    exit 1
    ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: rclonemgr done"

exit 0
