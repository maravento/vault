#!/bin/bash
# maravento.com
#
################################################################################
#
# Disk Check Monitor
# FILE: diskcheck.sh
# DESCRIPTION: Checks temperature, SMART status and degradation indicators on
# HDD, SSD and NVMe. Sends a desktop alert and logs to syslog on any issue.
# Requires: inxi, smartmontools, util-linux, libnotify-bin
#
# USAGE:
# COMMAND                 ACTION
# sudo bash diskcheck.sh  Run (no arguments)
#
# Intended to run periodically via root's crontab.
# Log rotate: /etc/logrotate.d/diskcheck
#
# LOG: /var/log/diskcheck.log, written to file and screen
#      Rotation is self-installed by this script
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

# logging
log_file="/var/log/diskcheck.log"
log() {
    local msg="$1"
    local log_msg="$(date '+%Y-%m-%d %H:%M:%S') $msg"
    echo "$log_msg" >> "$log_file" 2>/dev/null || true
    if [[ "$msg" == ERROR:* ]]; then
        echo "$log_msg" >&2
    else
        echo "$log_msg"
    fi
}

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock") || {
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
    exit 1
}
exec 200>"$script_lock"
if ! flock -n 200; then
    log "ERROR: script $(basename "$0") is already running -abort"
    exit 1
fi

# Start
log "INFO: diskcheck start..."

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
            log "INFO: waiting for an interface with IPv4..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    log "ERROR: no interface with IPv4 -abort"
    exit 1
}

# check internet
check_internet() {
    local max_attempts=24 attempt=1

    while (( attempt <= max_attempts )); do
        if getent hosts www.google.com >/dev/null 2>&1; then
            return 0
        fi
        if (( attempt == 1 )); then
            log "INFO: waiting for internet..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    log "ERROR: no internet connection -abort"
    exit 1
}

# dependencies
net_checked=0
for dep in inxi smartmontools util-linux libnotify-bin systemd coreutils grep sudo software-properties-common apt bsdutils logrotate iproute2 libc-bin; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        if [ "$net_checked" -eq 0 ]; then
            if ! command -v ip >/dev/null 2>&1; then
                log "INFO: installing iproute2"
                apt-get install -y iproute2 >/dev/null 2>&1 || { log "ERROR: cannot install iproute2 -abort"; exit 1; }
                # the download proves link and internet; only IPv4 is left to check
                check_ipv4_interfaces
            else
                check_ipv4_interfaces
                check_internet
            fi
            apt-get update -qq || { log "ERROR: cannot update package lists -abort"; exit 1; }
            net_checked=1
        fi
        log "INFO: installing $dep"
        if ! apt-get install -y "$dep" >/dev/null 2>&1; then
            log "ERROR: cannot install $dep -abort"
            exit 1
        fi
    fi
done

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
    log "ERROR: no local user; create one with sudo access -abort"
    exit 1
fi
log "INFO: using local user: $local_user"

# check ppa
the_ppa=malcscott/ppa
if [[ "$(dpkg-query -W -f='${Status}' hddtemp 2>/dev/null)" != *"ok installed"* ]]; then
    if ! getent hosts www.google.com >/dev/null 2>&1; then
        log "WARNING: no internet; hddtemp not installed -alert"
    elif ! add-apt-repository -y ppa:$the_ppa >/dev/null 2>&1; then
        log "WARNING: add PPA $the_ppa failed; hddtemp absent -alert"
    else
        apt-get update -qq
        if ! apt-get install -y hddtemp >/dev/null 2>&1; then
            log "WARNING: hddtemp install from $the_ppa failed -alert"
        fi
    fi
fi

# ------------------------------------------------------------------------------
# LOGROTATE
# ------------------------------------------------------------------------------

logrotate_conf=/etc/logrotate.d/diskcheck
if [ ! -f "$logrotate_conf" ]; then
    cat > "$logrotate_conf" << 'EOF'
/var/log/diskcheck.log {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 640 root adm
}
EOF
    logrotate_ok=$?
    chmod 644 "$logrotate_conf" || logrotate_ok=1
    chown root:root "$logrotate_conf" || logrotate_ok=1
    if [ "$logrotate_ok" -eq 0 ]; then
        log "INFO: logrotate config created: $(basename "$logrotate_conf")"
    else
        log "WARNING: cannot create logrotate config -alert"
    fi
else
    log "INFO: logrotate config OK"
fi

# ------------------------------------------------------------------------------
# ALERTS
# ------------------------------------------------------------------------------

# NOTIFY SEND
# Sends a desktop notification to another user, on X11 and on Wayland.
# Stays silent when that user has no graphical session open.
notify_send() {
    local target_user="$1"; shift
    [ -z "$target_user" ] && return 0
    local target_uid
    target_uid=$(id -u "$target_user" 2>/dev/null) || return 0
    local dbus_address="unix:path=/run/user/${target_uid}/bus"
    local xdg_runtime_dir="/run/user/${target_uid}"
    local session_type
    session_type=$(loginctl show-session \
        "$(loginctl show-user "$target_user" 2>/dev/null | awk -F= '/^Sessions=/{print $2}')" \
        -p Type --value 2>/dev/null || echo "x11")
    if [[ "$session_type" == "wayland" ]]; then
        sudo -u "$target_user" \
            DBUS_SESSION_BUS_ADDRESS="$dbus_address" \
            WAYLAND_DISPLAY=wayland-1 \
            XDG_RUNTIME_DIR="$xdg_runtime_dir" \
            notify-send "$@" 2>/dev/null || true
    else
        sudo -u "$target_user" \
            DISPLAY=:0 \
            DBUS_SESSION_BUS_ADDRESS="$dbus_address" \
            XDG_RUNTIME_DIR="$xdg_runtime_dir" \
            notify-send "$@" 2>/dev/null || true
    fi
}

# NOTIFY ALERT
# Writes the message to syslog and to the log, then raises the desktop alert
notify_alert() {
    local msg="$1"
    local icon="${2:-dialog-warning}"
    local detail="${3:-$msg}" action="${4:-}" alert_line alert_log
    while IFS= read -r alert_line; do
        [ -n "$alert_line" ] || continue
        if [ -n "$action" ]; then
            alert_log="WARNING: [1/2] $alert_line"
        else
            alert_log="WARNING: ${alert_line#ALERT: } -alert"
        fi
        logger -t disktemp "$(date '+%Y-%m-%d %H:%M:%S') $alert_log"
        log "$alert_log"
    done <<< "$detail"
    if [ -n "$action" ]; then
        alert_log="WARNING: [2/2] $action -alert"
        logger -t disktemp "$(date '+%Y-%m-%d %H:%M:%S') $alert_log"
        log "$alert_log"
    fi
    notify_send "$local_user" -i "$icon" "DISK ALERT" "$msg"
}

# ------------------------------------------------------------------------------
# TEMPERATURE CHECK
# ------------------------------------------------------------------------------

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

degrees=50

# option 1 (ssd sata and nvme)
inxi_output=$(inxi -xD -c0)
temp_output=$(printf '%s\n' "$inxi_output" | awk -v max="$degrees" '
    # with root, inxi may wrap temp: onto the line after its /dev/ name
    {
        for (i=1; i<=NF; i++) {
            if ($i ~ /^\/dev\//) dev = substr($i, 6)
            if ($i == "temp:") {
                temp = $(i+1)+0
                if (temp > max)
                    print "ALERT: " dev " temperature above limit: " temp "C"
            }
        }
    }
')
if [ -n "$temp_output" ]; then
    notify_alert "$temp_output" "checkbox"
fi

# option 2 (failover for some ssd sata and hdd: each disk inxi reports no temperature for)
# USB disks are left out: card readers and USB bridges have no sensor
inxi_temp_disks=$(printf '%s\n' "$inxi_output" | awk '
    { for (i=1; i<=NF; i++) { if ($i ~ /^\/dev\//) dev = substr($i, 6); if ($i == "temp:") print dev } }
')
no_temp_disks=$(lsblk -dno NAME,TYPE,TRAN | awk '$2=="disk" && $3!="usb" {print $1}' | grep -vxF -f <(printf '%s\n' "$inxi_temp_disks"))
if [ -n "$no_temp_disks" ]; then
    if ! command -v hddtemp >/dev/null 2>&1; then
        for disk in $no_temp_disks; do
            log "WARNING: $disk: no temperature, hddtemp absent -alert"
        done
    else
        for disk in $no_temp_disks; do
            temperature=$(hddtemp "/dev/$disk" --numeric 2>/dev/null)
            [[ "$temperature" =~ $UH_UINT ]] || continue
            if [ "$temperature" -gt "$degrees" ]; then
                notify_alert "ALERT: $disk temperature above limit: ${temperature}C" "checkbox"
            fi
        done
    fi
fi

# ------------------------------------------------------------------------------
# SMART HEALTH
# ------------------------------------------------------------------------------

# Detects HDD/SSD/NVMe degradation and alerts for timely replacement
log "INFO: Check Disk SMART Health. Wait..."

# Alert thresholds
reallocated_threshold=10 # reallocated sectors (sign of bad sectors)
pending_threshold=5 # sectors pending reallocation
uncorrectable_threshold=1 # uncorrectable errors (critical from the first one)

# Detect all disks in the system (HDD, SSD, NVMe)
disk_devices=$(lsblk -dno NAME,TYPE | awk '$2=="disk" {print "/dev/"$1}')

if [ -z "$disk_devices" ]; then
    log "INFO: no disks found -skip"
else
    for DISK in $disk_devices; do
        log "INFO: Checking $DISK"
        disk_alerts=0

        if ! smartctl -i "$DISK" &>/dev/null; then
            log "INFO: ${DISK##*/}: SMART unavailable or unsupported -skip"
            continue
        fi

        # bit 3 of the exit code means the disk is failing, on ATA, SAS and NVMe
        smart_health=$(smartctl -H "$DISK" 2>/dev/null)
        smart_rc=$?
        smart_status=$(awk '/overall-health|SMART Health Status/ {print $NF}' <<< "$smart_health")
        if (( smart_rc & 8 )); then
            notify_alert "$DISK: SMART status FAILED. Replace immediately." "drive-harddisk" "${DISK##*/}: SMART failed; replace immediately"
            disk_alerts=$((disk_alerts + 1))
        fi
        smart_ok=""
        if [ "$smart_status" = "PASSED" ] || [ "$smart_status" = "OK" ]; then
            smart_ok=", SMART OK"
        elif ! (( smart_rc & 8 )); then
            log "WARNING: ${DISK##*/}: cannot read SMART health -alert"
            disk_alerts=$((disk_alerts + 1))
        fi

        # NVMe: uses its own attributes
        if echo "$DISK" | grep -q "nvme"; then
            critical_warning=$(smartctl -A "$DISK" 2>/dev/null | awk -F: '/Critical Warning/{gsub(/ /,"",$2);print $2}')
            if [ -n "$critical_warning" ] && [ "$critical_warning" != "0x00" ] && [ "$critical_warning" != "0" ]; then
                notify_alert "$DISK (NVMe): Critical warning detected ($critical_warning). Check disk immediately." "drive-harddisk" "${DISK##*/}: NVMe critical warning=$critical_warning" "check disk immediately"
                disk_alerts=$((disk_alerts + 1))
            fi
            wear_percent=$(smartctl -A "$DISK" 2>/dev/null | awk -F: '/Percentage Used/{gsub(/[ %]/,"",$2);print $2}')
            if [ -n "$wear_percent" ] && [ "$wear_percent" -ge 90 ] 2>/dev/null; then
                notify_alert "$DISK (NVMe): Wear level at ${wear_percent}%. Plan replacement soon." "drive-harddisk" "${DISK##*/}: wear=${wear_percent}%" "plan replacement soon"
                disk_alerts=$((disk_alerts + 1))
            fi
            [ "$disk_alerts" -eq 0 ] && log "INFO: ${DISK##*/}: OK"
            continue
        fi

        # HDD / SSD SATA: classic SMART attributes
        smart_attrs=$(smartctl -A "$DISK" 2>/dev/null)
        reallocated_sectors=$(echo "$smart_attrs" | awk '/Reallocated_Sector_Ct/ {print $10}')
        pending_sectors=$(echo "$smart_attrs" | awk '/Current_Pending_Sector/ {print $10}')
        uncorrectable_errors=$(echo "$smart_attrs" | awk '/Offline_Uncorrectable/ {print $10}')
        power_hours=$(echo "$smart_attrs" | awk '$1 == 9 && /Power_On/ {print $10 + 0}')

        if [ -n "$reallocated_sectors" ] && [ "$reallocated_sectors" -ge "$reallocated_threshold" ] 2>/dev/null; then
            notify_alert "$DISK: $reallocated_sectors reallocated sectors detected. Disk degrading -- plan replacement." "drive-harddisk" "${DISK##*/}: reallocated sectors=$reallocated_sectors" "disk degrading; plan replacement"
            disk_alerts=$((disk_alerts + 1))
        fi
        if [ -n "$pending_sectors" ] && [ "$pending_sectors" -ge "$pending_threshold" ] 2>/dev/null; then
            notify_alert "$DISK: $pending_sectors pending sectors. Possible imminent failure." "drive-harddisk" "${DISK##*/}: pending sectors=$pending_sectors" "possible imminent failure"
            disk_alerts=$((disk_alerts + 1))
        fi
        if [ -n "$uncorrectable_errors" ] && [ "$uncorrectable_errors" -ge "$uncorrectable_threshold" ] 2>/dev/null; then
            notify_alert "$DISK: $uncorrectable_errors uncorrectable errors. Replace disk immediately." "drive-harddisk" "${DISK##*/}: uncorrectable errors=$uncorrectable_errors" "replace disk immediately"
            disk_alerts=$((disk_alerts + 1))
        fi
        if [ -n "$power_hours" ] && [ "$power_hours" -ge 40000 ] 2>/dev/null; then
            notify_alert "$DISK: ${power_hours}h of use. Consider replacement as preventive measure." "drive-harddisk" "${DISK##*/}: hours of use=$power_hours${smart_ok}" "consider preventive replacement"
            disk_alerts=$((disk_alerts + 1))
        fi

        [ "$disk_alerts" -eq 0 ] && log "INFO: ${DISK##*/}: OK"
    done
fi

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
log "INFO: diskcheck done"
