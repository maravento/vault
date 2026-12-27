#!/bin/bash
# maravento.com
#
################################################################################
#
# suribk -- configuration backup for suridata
# FILE: suribk.sh
#
# USAGE:
# COMMAND                          ACTION
# sudo bash suribk.sh              Create a backup now
# sudo bash suribk.sh --install    Register the @monthly cron entry
# sudo bash suribk.sh --uninstall  Remove the cron entry (keeps archives)
# sudo bash suribk.sh --restore    Restore a backup chosen from the list
#
# LOG: /var/log/suridata.log
#
################################################################################

set -euo pipefail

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

# logging
log_file="/var/log/suridata.log"
log() {
    local log_msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$log_msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then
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

# dependencies
for dep_pkg in zip unzip iproute2 coreutils findutils util-linux cron diffutils grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" != *"ok installed"* ]]; then
        log "ERROR: dependency '$dep_pkg' is not installed -abort"
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - one variable per thing validated; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'
UH_PREFIX='0.0.0.0:0 128.0.0.0:1 192.0.0.0:2 224.0.0.0:3 240.0.0.0:4 248.0.0.0:5 252.0.0.0:6 254.0.0.0:7 255.0.0.0:8 255.128.0.0:9 255.192.0.0:10 255.224.0.0:11 255.240.0.0:12 255.248.0.0:13 255.252.0.0:14 255.254.0.0:15 255.255.0.0:16 255.255.128.0:17 255.255.192.0:18 255.255.224.0:19 255.255.240.0:20 255.255.248.0:21 255.255.252.0:22 255.255.254.0:23 255.255.255.0:24 255.255.255.128:25 255.255.255.192:26 255.255.255.224:27 255.255.255.240:28 255.255.255.248:29 255.255.255.252:30 255.255.255.254:31 255.255.255.255:32'

suridata_env="/etc/suricata/data/suridata.env"
restore_tmp=""
installed_path="/etc/suricata/$(basename "$0")"

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# CRON_D
# Replace one task; retain other project tasks and serialize writers.
cron_d_set() (
    local match="$1" line="$2"
    local cron_file="/etc/cron.d/suridata"
    local cron_tmp cron_status

    [ -n "$match" ] || return 1
    [ ! -L "$cron_file" ] || return 1
    [ ! -e "$cron_file" ] || [ -f "$cron_file" ] || return 1
    [ ! -L "${cron_file}.lock" ] || return 1
    (umask 077; : >> "${cron_file}.lock") || return 1
    exec 201>"${cron_file}.lock" || return 1
    flock -x 201 || return 1
    if [ -e "${cron_file}.update-disabled" ] && [ "${UPDATE_CRON_OWNER:-}" != "$$" ]; then
        return 1
    fi

    cron_tmp=$(mktemp "${cron_file}.XXXXXX") || return 1
    trap 'rm -f -- "$cron_tmp"' EXIT
    if [ -f "$cron_file" ]; then
        grep -vF -- "$match" "$cron_file" > "$cron_tmp" || {
            cron_status=$?
            [ "$cron_status" -eq 1 ] || return 1
        }
    fi
    if [ -n "$line" ]; then
        printf '%s\n' "$line" >> "$cron_tmp" || return 1
    fi
    if [ -s "$cron_tmp" ]; then
        chmod 644 "$cron_tmp" && chown root:root "$cron_tmp" || return 1
        mv -fT -- "$cron_tmp" "$cron_file" || return 1
    else
        rm -f -- "$cron_file" || return 1
    fi
)

# Monthly is the floor, not a recommendation: it exists so an untouched
# system still has a recent copy. Run it by hand before any change.
register_cron() {
    # Deploy self first: the cron entry must point at a path that exists,
    # whether this ran from the repo or from its final location.
    local script_path
    script_path="$(readlink -f "$0")"
    if [ "$script_path" != "$installed_path" ]; then
        if ! mkdir -p "$(dirname "$installed_path")"; then
            log "ERROR: cannot create $(dirname "$installed_path") -abort"
            exit 1
        fi
        install -m 644 -o root -g root "$(dirname "$script_path")/suridataenv.sh" "$(dirname "$installed_path")/suridataenv.sh" \
            || { log "ERROR: cannot deploy suridataenv.sh -abort"; exit 1; }
        cmp -s -- "$(dirname "$script_path")/suridataenv.sh" "$(dirname "$installed_path")/suridataenv.sh" \
            || { log "ERROR: src and dst do not match: suridataenv.sh -abort"; exit 1; }
        install -m 750 -o root -g root "$script_path" "$installed_path" \
            || { log "ERROR: cannot deploy $(basename "$installed_path") -abort"; exit 1; }
        cmp -s -- "$script_path" "$installed_path" \
            || { log "ERROR: src and dst do not match: $(basename "$installed_path") -abort"; exit 1; }
        log "INFO: deployed to $installed_path"
    fi

    cron_d_set "$installed_path" "@monthly root $installed_path" || { log "ERROR: cannot write project cron -abort"; return 1; }
    log "INFO: suribk backup cron registered, runs @monthly"
}

deregister_cron() {
    cron_d_set "$installed_path" "" || { log "ERROR: cannot write project cron -abort"; return 1; }
    log "INFO: suribk backup cron removed, archives kept"
}

# Keep only the last 3 backups. --restore calls it at the end, so a failed
# restore never loses the chosen backup.
prune_backups() {
    if [[ "$(readlink -m -- "$backup_dir")" != "$backup_dir" ]]; then
        log "ERROR: BACKUP_DIR must be $backup_dir -abort"
        exit 1
    fi
    backup_pattern=".*/suribk_[0-9]{8}_[0-9]{6}[.]zip"
    retention_ok=1
    find "$backup_dir" -mindepth 1 -maxdepth 1 -regextype posix-extended \
        \( ! -type f -o ! -regex "$backup_pattern" \) -exec rm -rf -- {} + || retention_ok=0
    find "$backup_dir" -mindepth 1 -maxdepth 1 -regextype posix-extended \
        -type f -regex "$backup_pattern" -print0 |
        sort -z | head -z -n -3 | xargs -0 -r rm -f -- || retention_ok=0
    (( retention_ok )) || log "WARNING: backup retention incomplete -alert"
}

do_backup() {
    if ! install -d -m 700 -o root -g root "$backup_dir"; then
        log "ERROR: cannot create BACKUP_DIR from $(basename "$suridata_env") -abort"
        exit 1
    fi

    # Project files and relevant system configuration are listed explicitly
    # so the project state can be restored. The rule set under /var/lib/suricata
    # is left out on purpose: suricata-update downloads it again.
    backup_list=()
    for backup_item in \
        /etc/suricata \
        /etc/evebox \
        /etc/systemd/system/evebox.service \
        /etc/apt/sources.list.d/evebox.list \
        /etc/logrotate.d/suridata \
        /etc/cron.d/suridata \
        /var/lib/suricata/suridata.offset \
        /var/lib/suricata/suridata.sids
    do
        if [ -e "$backup_item" ]; then
            backup_list+=("$backup_item")
        else
            log "INFO: $backup_item not found"
        fi
    done

    if (( ${#backup_list[@]} == 0 )); then
        log "ERROR: cannot find Suridata installation paths -abort"
        exit 1
    fi

    # Build under a .part name so zip always starts from nothing, and so a failed
    # run can only ever delete its own work. The archive takes its final name once
    # zip has succeeded, which also keeps the retention glob from seeing a partial.
    while [[ -e "$backup_zip" || -L "$backup_zip" \
          || -e "${backup_zip}.part" || -L "${backup_zip}.part" ]]; do
        sleep 1
        backup_zip="${backup_dir}/suribk_$(date +%Y%m%d_%H%M%S).zip"
    done
    backup_part="${backup_zip}.part"
    trap 'rm -f -- "$backup_part"; log "ERROR: backup interrupted -abort"; exit 130' INT
    if (
        umask 077
        if [[ -t 2 ]] && zip_output=$(mktemp); then
            printf 'Compressing' >&2
            # fd 200 is closed here so the orphan sleep cannot keep the lock after the script exits
            while sleep 1; do printf '.' >&2; done 200>&- &
            progress_pid=$!
            trap '
                kill "$progress_pid" 2>/dev/null || true
                wait "$progress_pid" 2>/dev/null || true
                printf "\n" >&2
                cat -- "$zip_output" >&2
                rm -f -- "$zip_output"
            ' EXIT
            zip -MM -r -q -y "$backup_part" "${backup_list[@]}" >"$zip_output" 2>&1
        else
            zip -MM -r -q -y "$backup_part" "${backup_list[@]}"
        fi
    ); then
        trap - INT
        chmod 600 "$backup_part"
        if ! mv -fT -- "$backup_part" "$backup_zip"; then
            rm -f "$backup_part"
            log "ERROR: cannot rename to $(basename "$backup_zip") -abort"
            exit 1
        fi
        log "INFO: backup written to $(basename "$backup_zip")"
    else
        zip_status=$?
        trap - INT
        rm -f "$backup_part"
        log "ERROR: zip failed ($zip_status): $(basename "$backup_zip") -abort"
        exit 1
    fi
}

# Restore one backup chosen from the list. A new backup is made first.
do_restore() {
    local copies=() entries=() copy_name stamp choice confirm entry copy_index stage
    local restore_item unit units=() netmask_prefix env_status

    if [[ ! -t 0 ]]; then
        log "ERROR: restore needs an interactive terminal -abort"
        exit 1
    fi
    # The installer lock: an update in progress also pauses the cron
    (umask 077; : >> /var/lock/surisetup.lock)
    exec 204>>/var/lock/surisetup.lock
    if ! flock -n 204; then
        log "ERROR: surisetup.sh is running; try again later -abort"
        exit 1
    fi
    mapfile -t copies < <(find "$backup_dir" -mindepth 1 -maxdepth 1 -type f -regextype posix-extended \
        -regex '.*/suribk_[0-9]{8}_[0-9]{6}[.]zip' 2>/dev/null | sort -r)
    if (( ${#copies[@]} == 0 )); then
        log "ERROR: no backups found in $backup_dir -abort"
        exit 1
    fi

    echo ""
    echo "==== Suridata Restore ===="
    for copy_index in "${!copies[@]}"; do
        copy_name="$(basename "${copies[$copy_index]}")"
        echo "$((copy_index + 1))) ${copy_name:7:4}-${copy_name:11:2}-${copy_name:13:2} ${copy_name:16:2}:${copy_name:18:2}:${copy_name:20:2}"
    done
    while true; do
        read -r -p "Select backup [Enter cancels]: " choice || {
            log "ERROR: cannot read backup selection -abort"
            exit 1
        }
        if [ -z "$choice" ]; then
            log "INFO: restore cancelled"
            return 0
        fi
        if [[ "$choice" =~ $UH_UINT ]] && (( ${#choice} <= 3 )) && (( choice >= 1 && choice <= ${#copies[@]} )); then
            break
        fi
        log "INFO: invalid backup selection -retry"
    done
    copy_name="$(basename "${copies[choice - 1]}")"
    stamp="${copy_name:7:4}-${copy_name:11:2}-${copy_name:13:2} ${copy_name:16:2}:${copy_name:18:2}:${copy_name:20:2}"

    # Work on a copy: the new backup can remove the oldest one by retention
    restore_tmp="$(mktemp -d /var/tmp/suribk-restore.XXXXXX)" || {
        log "ERROR: cannot create the restore folder -abort"
        exit 1
    }
    trap 'rm -rf -- "$restore_tmp"' EXIT
    stage="${restore_tmp}/stage"
    if ! cp -- "${copies[choice - 1]}" "${restore_tmp}/copy.zip"; then
        log "ERROR: cannot copy $copy_name -abort"
        exit 1
    fi
    if ! unzip -tq "${restore_tmp}/copy.zip" >/dev/null 2>&1; then
        log "ERROR: backup $copy_name is damaged -abort"
        exit 1
    fi
    if [ ! -f /etc/suricata/suridata.sh ]; then
        log "ERROR: suridata is not installed -abort"
        exit 1
    fi
    # Entries a backup may hold; anything else stops the restore
    mapfile -t entries < <(unzip -Z1 "${restore_tmp}/copy.zip")
    for entry in "${entries[@]}"; do
        if ! [[ "$entry" =~ (^|/)\.\.(/|$) ]]; then
            case "$entry" in
                etc/suricata/*|etc/evebox/*|etc/systemd/system/evebox.service|etc/apt/sources.list.d/evebox.list) continue ;;
                etc/logrotate.d/suridata|etc/cron.d/suridata|var/lib/suricata/suridata.offset|var/lib/suricata/suridata.sids) continue ;;
            esac
        fi
        log "ERROR: [1/2] unexpected entry in backup: $entry"
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    done
    if ! (umask 022; unzip -X -K -q "${restore_tmp}/copy.zip" -d "$stage"); then
        log "ERROR: cannot extract $copy_name -abort"
        exit 1
    fi
    # The reader exits on a malformed line, so it runs in a subshell
    env_status=0
    (
        unset BACKUP_DIR WAN_IFACE
        load_suridata_env "${stage}${suridata_env}" 'WAN_IFACE|INTERFACESv4|SERV_SUBNET|SERV_MASK|BACKUP_DIR' || exit 2
        [ "${BACKUP_DIR:-}" = "$backup_dir" ] || exit 2
        # Optional key: suridata.sh rejects it only when present and empty
        [ -n "${WAN_IFACE-absent}" ] || exit 2
        [[ " $UH_PREFIX " =~ [[:space:]]${SERV_MASK//./\\.}:([0-9]+)[[:space:]] ]] || exit 2
        netmask_prefix="${BASH_REMATCH[1]}"
        [ -n "$INTERFACESv4" ] && [ -n "$SERV_SUBNET" ] || exit 2
        ip -4 route show dev "$INTERFACESv4" | grep -qE "^${SERV_SUBNET//./\\.}/${netmask_prefix} " || exit 3
        [ -z "${WAN_IFACE:-}" ] || [ -n "$(ip -4 -o addr show dev "$WAN_IFACE" scope global)" ] || exit 3
    ) 2>/dev/null || env_status=$?
    if (( env_status != 0 )); then
        if (( env_status == 3 )); then
            log "ERROR: [1/2] the backup uses another network or interface"
        else
            log "ERROR: [1/2] invalid suridata.env in the backup"
        fi
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    fi
    # cp cannot replace a link with a folder, or a folder with a link
    for entry in "${entries[@]}"; do
        restore_item="/${entry%/}"
        if { [ -L "$restore_item" ] && [ -d "${stage}${restore_item}" ] && [ ! -L "${stage}${restore_item}" ]; } \
           || { [ -L "${stage}${restore_item}" ] && [ -d "$restore_item" ] && [ ! -L "$restore_item" ]; }; then
            log "ERROR: [1/2] link and folder differ: $(basename "$restore_item")"
            log "ERROR: [2/2] the restore was not started -abort"
            exit 1
        fi
    done

    echo ""
    echo "This replaces the Suricata, EveBox and Suridata configuration and the"
    echo "project scripts with the backup of $stamp."
    echo "The current list of blocked IPs, the rules and the events are kept."
    echo "Suricata and EveBox restart. A new backup is made first."
    read -r -p "Type RESTORE to continue: " confirm || {
        log "ERROR: cannot read confirmation -abort"
        exit 1
    }
    if [ "$confirm" != "RESTORE" ]; then
        log "INFO: restore cancelled"
        return 0
    fi

    do_backup

    # The same locks, in the same order, that the project scripts use
    (umask 077; : >> /var/lock/suridata.lock; : >> /var/lock/suricata-maintenance.lock)
    exec 202>>/var/lock/suridata.lock 203>>/var/lock/suricata-maintenance.lock
    if ! flock -w 60 202 || ! flock -w 60 203; then
        log "ERROR: a Suridata task is running; try again later -abort"
        exit 1
    fi

    # The list of blocked IPs is restored only when it is missing
    if [ -e /etc/suricata/acl/blocksuri.txt ]; then
        find "$stage" -path "${stage}/etc/suricata/acl/blocksuri.txt" -delete
    fi
    find "$stage" -path "${stage}${installed_path}" -delete

    # Not restored: evebox.list, and the offset and SID state, which must match
    # the current eve.json; suridata.sh creates them again when missing
    for restore_item in \
        /etc/suricata \
        /etc/evebox \
        /etc/systemd/system/evebox.service \
        /etc/logrotate.d/suridata \
        /etc/cron.d/suridata
    do
        [ -e "${stage}${restore_item}" ] || continue
        if ! cp -a --remove-destination -T -- "${stage}${restore_item}" "$restore_item"; then
            log "ERROR: [1/2] cannot restore $(basename "$restore_item")"
            log "ERROR: [2/2] restore incomplete; run --restore again -abort"
            exit 1
        fi
    done

    # A failed update leaves the project cron paused; the restored one replaces it
    if [ -e "${stage}/etc/cron.d/suridata" ]; then
        rm -f -- /etc/cron.d/suridata.update-disabled || log "WARNING: cannot clear paused cron -alert"
    fi
    systemctl daemon-reload || log "WARNING: cannot reload systemd units -alert"
    # A failed update also leaves both services stopped
    for unit in suricata evebox; do
        if systemctl is-enabled --quiet "$unit" || systemctl is-active --quiet "$unit"; then units+=("$unit"); fi
    done
    for unit in "${units[@]}"; do
        systemctl restart "$unit" || true
    done
    sleep 3
    for unit in "${units[@]}"; do
        if ! systemctl is-active --quiet "$unit"; then
            log "ERROR: [1/2] $unit does not start with this backup"
            log "ERROR: [2/2] run --restore with a known good backup -abort"
            exit 1
        fi
    done
    prune_backups
    log "INFO: restored the backup of $stamp"
}

# ------------------------------------------------------------------------------
# ENV
# ------------------------------------------------------------------------------

# PERMS
# Owner and mode of every .env this script reads
env_specs=("$suridata_env root:root 640")
# --restore must work when this file is missing or damaged
if [ "${1:-}" = "--restore" ]; then env_specs=(); fi
for env_spec in "${env_specs[@]}"; do
    read -r env_path env_owner_want env_perms_want <<< "$env_spec"
    if [ ! -f "$env_path" ]; then
        log "ERROR: $(basename "$env_path") not found -abort"
        exit 1
    fi
    env_owner=$(stat -c '%U:%G' "$env_path" 2>/dev/null)
    env_perms=$(stat -c '%a' "$env_path" 2>/dev/null)
    if [[ "$env_owner" != "$env_owner_want" ]] \
       || [[ "$env_perms" != "$env_perms_want" ]]; then
        if chown "$env_owner_want" "$env_path" 2>/dev/null \
           && chmod "$env_perms_want" "$env_path" 2>/dev/null; then
            log "INFO: $(basename "$env_path") perms fixed -fixed"
        else
            log "ERROR: cannot fix $(basename "$env_path") perms -abort"
            exit 1
        fi
    fi
done
unset env_specs env_spec env_path env_owner_want env_perms_want
unset env_owner env_perms

# LOAD_CONF
# Load the shared reader and select BACKUP_DIR
if ! source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/suridataenv.sh" 2>/dev/null; then
    log "ERROR: cannot load suridataenv.sh -abort"
    exit 1
fi
env_keys='BACKUP_DIR'
unset BACKUP_DIR
# LOAD
# Use the fixed restore directory or read BACKUP_DIR from the environment file
if [ "${1:-}" = "--restore" ]; then
    BACKUP_DIR="/etc/bak/suridata"
else
    load_suridata_env "$suridata_env" "$env_keys" || { log "ERROR: cannot load suridata.env -abort"; exit 1; }
fi

# KEY CHECK
# Check that BACKUP_DIR resolves to the expected directory
backup_dir="/etc/bak/suridata"
if [[ "${BACKUP_DIR:-}" != "$backup_dir" ]] \
   || [[ "$(readlink -m -- "$backup_dir")" != "$backup_dir" ]]; then
    log "ERROR: BACKUP_DIR must be $backup_dir -abort"
    exit 1
fi
backup_zip="${backup_dir}/suribk_$(date +%Y%m%d_%H%M%S).zip"

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

case "${1:-}" in
    --install)
        log "INFO: suribk start..."
        register_cron || exit 1
        log "INFO: suribk done"
        exit 0
        ;;
    --uninstall)
        log "INFO: suribk start..."
        deregister_cron || exit 1
        log "INFO: suribk done"
        exit 0
        ;;
    --restore)
        log "INFO: suribk start..."
        do_restore
        log "INFO: suribk done"
        exit 0
        ;;
    "")
        log "INFO: suribk start..."
        ;;
    *)
        log "ERROR: invalid option -abort"
        echo "Usage: $(basename "$0") [--install|--uninstall|--restore]"
        echo "Without arguments: create a backup"
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# BACKUP
# ------------------------------------------------------------------------------

do_backup
prune_backups

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: suribk done"
