#!/bin/bash
# maravento.com
#
################################################################################
#
# nwatchbk -- configuration backup for nwatch
# FILE: tools/nwatchbk.sh
#
# USAGE:
# COMMAND                            ACTION
# sudo bash nwatchbk.sh              Create a backup now
# sudo bash nwatchbk.sh --install    Register the @monthly cron entry
# sudo bash nwatchbk.sh --uninstall  Remove the cron entry (keeps archives)
# sudo bash nwatchbk.sh --restore    Restore a backup chosen from the list
#
# LOG: /var/log/nwatch.log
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
log_file="/var/log/nwatch.log"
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
for dep_pkg in python3 zip unzip sqlite3 iproute2 procps apache2 coreutils findutils util-linux cron diffutils grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" != *"ok installed"* ]]; then
        log "ERROR: dependency '$dep_pkg' is not installed -abort"
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

nwatch_env="/etc/nwatch/nwatch.env"
installed_path="/var/www/nwatch/tools/$(basename "$0")"
db_file="/var/www/nwatch/data/nwatch.db"
db_damaged=0
backup_stage=""
restore_tmp=""

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# CRON_D
# Replace one task; retain other project tasks and serialize writers.
cron_d_set() (
    local match="$1" line="$2"
    local cron_file="/etc/cron.d/nwatch"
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
        install -m 644 -o root -g root "$(dirname "$script_path")/nwatchenv.sh" "$(dirname "$installed_path")/nwatchenv.sh" \
            || { log "ERROR: cannot deploy nwatchenv.sh -abort"; exit 1; }
        cmp -s -- "$(dirname "$script_path")/nwatchenv.sh" "$(dirname "$installed_path")/nwatchenv.sh" \
            || { log "ERROR: src and dst do not match: nwatchenv.sh -abort"; exit 1; }
        install -m 750 -o root -g root "$script_path" "$installed_path" \
            || { log "ERROR: cannot deploy $(basename "$installed_path") -abort"; exit 1; }
        cmp -s -- "$script_path" "$installed_path" \
            || { log "ERROR: src and dst do not match: $(basename "$installed_path") -abort"; exit 1; }
        log "INFO: deployed to $installed_path"
    fi

    cron_d_set "$installed_path" "@monthly root $installed_path" || { log "ERROR: cannot write project cron -abort"; return 1; }
    log "INFO: nwatchbk backup cron registered, runs @monthly"
}

deregister_cron() {
    cron_d_set "$installed_path" "" || { log "ERROR: cannot write project cron -abort"; return 1; }
    log "INFO: nwatchbk backup cron removed, archives kept"
}

# Keep only the last 3 backups. --restore calls it at the end, so a failed
# restore never loses the chosen backup.
prune_backups() {
    if [[ "$(readlink -m -- "$backup_dir")" != "$backup_dir" ]]; then
        log "ERROR: BACKUP_DIR must be $backup_dir -abort"
        exit 1
    fi
    backup_pattern=".*/nwatchbk_[0-9]{8}_[0-9]{6}[.]zip"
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
        log "ERROR: cannot create BACKUP_DIR from $(basename "$nwatch_env") -abort"
        exit 1
    fi

    # The live database is copied with the SQLite backup API, so a write in
    # progress cannot leave a torn copy in the archive.
    backup_stage=$(mktemp -d "$backup_dir/nwatchbk-stage.XXXXXX")
    trap 'rm -rf -- "$backup_stage" "$restore_tmp"' EXIT
    if [ -f "$db_file" ] && (( ! db_damaged )); then
        if ! python3 - "$backup_stage" <<'SQLITE_BACKUP'
import os, sqlite3, stat, sys
stage = sys.argv[1]
target = os.path.join(stage, 'var/www/nwatch/data/nwatch.db')
os.makedirs(os.path.dirname(target), exist_ok=True)
with sqlite3.connect('file:/var/www/nwatch/data/nwatch.db?mode=ro', uri=True, timeout=30) as source:
    with sqlite3.connect(target) as destination:
        source.backup(destination)
original = os.stat('/var/www/nwatch/data/nwatch.db')
os.chmod(target, stat.S_IMODE(original.st_mode))
os.chown(target, original.st_uid, original.st_gid)
SQLITE_BACKUP
        then
            log "ERROR: cannot snapshot nwatch.db -abort"
            exit 1
        fi
    fi

    # Project files and relevant system configuration are listed explicitly
    # so the project state can be restored.
    backup_list=()
    for backup_item in \
        /etc/nwatch \
        /var/www/nwatch \
        /etc/apache2/sites-available/nwatch.conf \
        /etc/apache2/ports.conf \
        /etc/logrotate.d/nwatch \
        /etc/cron.d/nwatch
    do
        if [ -e "$backup_item" ]; then
            backup_list+=("$backup_item")
        else
            log "INFO: $(basename "$backup_item") not present"
        fi
    done

    if (( ${#backup_list[@]} == 0 )); then
        log "ERROR: cannot find Nwatch installation paths -abort"
        exit 1
    fi

    # Build under a .part name so zip always starts from nothing, and so a failed
    # run can only ever delete its own work. The archive takes its final name once
    # zip has succeeded, which also keeps the retention glob from seeing a partial.
    while [[ -e "$backup_zip" || -L "$backup_zip" \
          || -e "${backup_zip}.part" || -L "${backup_zip}.part" ]]; do
        sleep 1
        backup_zip="${backup_dir}/nwatchbk_$(date +%Y%m%d_%H%M%S).zip"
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
            zip -MM -r -q -y "$backup_part" "${backup_list[@]}" -x '*/nwatch.db' '*/nwatch.db-wal' '*/nwatch.db-shm' >"$zip_output" 2>&1
        else
            zip -MM -r -q -y "$backup_part" "${backup_list[@]}" -x '*/nwatch.db' '*/nwatch.db-wal' '*/nwatch.db-shm'
        fi
    ); then
        trap - INT
        if [ -f "$backup_stage/var/www/nwatch/data/nwatch.db" ] \
           && ! (cd "$backup_stage" && zip -q "$backup_part" var/www/nwatch/data/nwatch.db); then
            rm -f -- "$backup_part"
            log "ERROR: cannot archive nwatch.db snapshot -abort"
            exit 1
        fi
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

# An empty file also passes quick_check, so the tables are counted
db_usable() {
    local result
    [ -f "$1" ] || return 1
    result=$(sqlite3 -cmd '.timeout 30000' "$1" "PRAGMA quick_check; SELECT count(*) FROM sqlite_master
        WHERE type = 'table' AND name IN ('devices', 'device_events', 'port_scan_state', 'port_events');" 2>/dev/null) || return 1
    [ "$result" = $'ok\n4' ]
}

# Restore one backup chosen from the list. A new backup is made first.
do_restore() {
    local copies=() entries=() copy_name stamp choice confirm entry i stage
    local restore_item env_status env_key env_value iface db_missing=0 daemon daemon_pattern

    if [[ ! -t 0 ]]; then
        log "ERROR: restore needs an interactive terminal -abort"
        exit 1
    fi
    # The installer lock: an update in progress also pauses the cron
    (umask 077; : >> /var/lock/nwatchsetup.lock)
    exec 204>>/var/lock/nwatchsetup.lock
    if ! flock -n 204; then
        log "ERROR: nwatchsetup.sh is running; try again later -abort"
        exit 1
    fi
    mapfile -t copies < <(find "$backup_dir" -mindepth 1 -maxdepth 1 -type f -regextype posix-extended \
        -regex '.*/nwatchbk_[0-9]{8}_[0-9]{6}[.]zip' 2>/dev/null | sort -r)
    if (( ${#copies[@]} == 0 )); then
        log "ERROR: no backups found in $backup_dir -abort"
        exit 1
    fi

    echo ""
    echo "==== Nwatch Restore ===="
    for i in "${!copies[@]}"; do
        copy_name="$(basename "${copies[$i]}")"
        echo "$((i + 1))) ${copy_name:9:4}-${copy_name:13:2}-${copy_name:15:2} ${copy_name:18:2}:${copy_name:20:2}:${copy_name:22:2}"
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
    stamp="${copy_name:9:4}-${copy_name:13:2}-${copy_name:15:2} ${copy_name:18:2}:${copy_name:20:2}:${copy_name:22:2}"

    # Work on a copy: the new backup can remove the oldest one by retention
    restore_tmp="$(mktemp -d /var/tmp/nwatchbk-restore.XXXXXX)" || {
        log "ERROR: cannot create the restore folder -abort"
        exit 1
    }
    trap 'rm -rf -- "$backup_stage" "$restore_tmp"' EXIT
    stage="${restore_tmp}/stage"
    if ! cp -- "${copies[choice - 1]}" "${restore_tmp}/copy.zip"; then
        log "ERROR: cannot copy $copy_name -abort"
        exit 1
    fi
    if ! unzip -tq "${restore_tmp}/copy.zip" >/dev/null 2>&1; then
        log "ERROR: backup $copy_name is damaged -abort"
        exit 1
    fi
    if [ ! -f /var/www/nwatch/tools/nwatchlan.sh ]; then
        log "ERROR: nwatch is not installed -abort"
        exit 1
    fi
    # Entries a backup may hold; anything else stops the restore
    mapfile -t entries < <(unzip -Z1 "${restore_tmp}/copy.zip")
    for entry in "${entries[@]}"; do
        if ! [[ "$entry" =~ (^|/)\.\.(/|$) ]]; then
            case "$entry" in
                etc/nwatch/*|var/www/nwatch/*|etc/logrotate.d/nwatch|etc/cron.d/nwatch) continue ;;
                etc/apache2/sites-available/nwatch.conf|etc/apache2/ports.conf) continue ;;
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
        unset BACKUP_DIR LAN_IFACES MGMT_IFACE NET_CIDR SERVER_IP NWATCH_DB_TIMEOUT_MS \
            LAN_POLL_INTERVAL LAN_OFFLINE_GRACE PORT_POLL_INTERVAL PURGE_CLOSED_AFTER_HOURS
        load_nwatch_env "${stage}${nwatch_env}" 'BACKUP_DIR LAN_IFACES MGMT_IFACE NET_CIDR SERVER_IP NWATCH_DB_TIMEOUT_MS LAN_POLL_INTERVAL LAN_OFFLINE_GRACE PORT_POLL_INTERVAL PURGE_CLOSED_AFTER_HOURS' || exit 2
        [ "${BACKUP_DIR:-}" = "$backup_dir" ] || exit 2
        for env_key in LAN_IFACES MGMT_IFACE NET_CIDR SERVER_IP; do
            [ -n "${!env_key:-}" ] || exit 2
        done
        for env_key in NWATCH_DB_TIMEOUT_MS LAN_POLL_INTERVAL LAN_OFFLINE_GRACE PORT_POLL_INTERVAL PURGE_CLOSED_AFTER_HOURS; do
            env_value="${!env_key:-}"
            [[ "$env_value" =~ $UH_UINT ]] && [ "$env_value" != 0 ] && (( ${#env_value} <= 18 )) || exit 2
        done
        for iface in ${LAN_IFACES//,/ } "$MGMT_IFACE"; do
            ip link show dev "$iface" || exit 3
        done
    ) >/dev/null 2>&1 || env_status=$?
    if (( env_status != 0 )); then
        if (( env_status == 3 )); then
            log "ERROR: [1/2] an interface of the backup is not here"
        else
            log "ERROR: [1/2] invalid nwatch.env in the backup"
        fi
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    fi
    # The current history is kept; the one of the backup replaces it only when
    # the current database is missing or damaged
    if [ ! -f "$db_file" ]; then
        db_missing=1
    elif ! db_usable "$db_file"; then
        db_damaged=1
    fi
    if (( db_missing || db_damaged )); then
        if ! db_usable "${stage}${db_file}"; then
            log "ERROR: [1/2] no usable nwatch.db here or in the backup"
            log "ERROR: [2/2] the restore was not started -abort"
            exit 1
        fi
        rm -f -- "${stage}${db_file}-wal" "${stage}${db_file}-shm"
    else
        rm -f -- "${stage}${db_file}"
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
    echo "This replaces the Nwatch configuration, its web panel and its scripts with"
    echo "the backup of $stamp."
    if (( db_missing || db_damaged )); then
        echo "The database is missing or damaged: its history returns to that date."
    else
        echo "The current history of devices and ports is kept."
    fi
    echo "Both monitors restart. A new backup is made first."
    read -r -p "Type RESTORE to continue: " confirm || {
        log "ERROR: cannot read confirmation -abort"
        exit 1
    }
    if [ "$confirm" != "RESTORE" ]; then
        log "INFO: restore cancelled"
        return 0
    fi

    do_backup

    # Not stopped with their own script: a wrong backup may have broken it
    for daemon in nwatchlan nwatchports; do
        daemon_pattern="^([^ ]*/)?bash ([^ ]*/)?${daemon}[.]sh --start"
        pkill -f "$daemon_pattern" || true
        for i in {1..20}; do
            pgrep -f "$daemon_pattern" >/dev/null || break
            sleep 0.5
        done
        if pgrep -f "$daemon_pattern" >/dev/null; then
            log "ERROR: cannot stop ${daemon}.sh -abort"
            exit 1
        fi
        rm -f -- "/run/${daemon}.pid"
    done
    if (( db_damaged )); then
        # The -wal and -shm files belong to their own database: all move together
        if ! rm -f -- "${db_file}.damaged" "${db_file}.damaged-wal" "${db_file}.damaged-shm" \
           || ! mv -fT -- "$db_file" "${db_file}.damaged"; then
            log "ERROR: cannot set aside the damaged nwatch.db -abort"
            exit 1
        fi
        for restore_item in -wal -shm; do
            [ ! -e "${db_file}${restore_item}" ] || mv -fT -- "${db_file}${restore_item}" "${db_file}.damaged${restore_item}" || {
                log "ERROR: cannot set aside the damaged nwatch.db -abort"
                exit 1
            }
        done
        log "WARNING: damaged database kept as nwatch.db.damaged -alert"
    elif (( db_missing )); then
        # Left by the missing database, they would damage the restored one
        rm -f -- "${db_file}-wal" "${db_file}-shm"
    fi
    # An older damaged database in the backup must not replace the current one
    find "$stage" \( -path "${stage}${db_file}.damaged" -o -path "${stage}${db_file}.damaged-wal" \
        -o -path "${stage}${db_file}.damaged-shm" \) -delete

    # Result of the last scan: the monitor writes it again
    rm -f -- "${stage}/var/www/nwatch/data/port_scan_status.conf" "${stage}${installed_path}"

    # Not restored, shared with other software: ports.conf
    for restore_item in \
        /etc/nwatch \
        /var/www/nwatch \
        /etc/apache2/sites-available/nwatch.conf \
        /etc/logrotate.d/nwatch \
        /etc/cron.d/nwatch
    do
        [ -e "${stage}${restore_item}" ] || continue
        if ! cp -a --remove-destination -T -- "${stage}${restore_item}" "$restore_item"; then
            log "ERROR: [1/2] cannot restore $(basename "$restore_item")"
            log "ERROR: [2/2] restore incomplete; run --restore again -abort"
            exit 1
        fi
    done

    # The monitors must not inherit the lock of the installer, nor this terminal
    for daemon in nwatchlan nwatchports; do
        if ! setsid --wait bash "/var/www/nwatch/tools/${daemon}.sh" --start 204>&- \
           || ! kill -0 "$(cat "/run/${daemon}.pid" 2>/dev/null)" 2>/dev/null; then
            log "ERROR: [1/2] $daemon does not start with this backup"
            log "ERROR: [2/2] run --restore with a known good backup -abort"
            exit 1
        fi
    done

    if ! apache2ctl configtest >/dev/null 2>&1; then
        log "ERROR: [1/2] Apache rejects the configuration of this backup"
        log "ERROR: [2/2] run --restore with a known good backup -abort"
        exit 1
    fi
    # A failed update leaves apache2 stopped
    if [ -e /etc/cron.d/nwatch.update-disabled ] && systemctl is-enabled --quiet apache2; then
        systemctl start apache2 || log "WARNING: cannot start apache2 -alert"
    fi
    # A failed update leaves the project cron paused; the restored one replaces it
    if [ -e "${stage}/etc/cron.d/nwatch" ]; then
        rm -f -- /etc/cron.d/nwatch.update-disabled || log "WARNING: cannot clear paused cron -alert"
    fi
    if systemctl is-active --quiet apache2; then
        systemctl reload apache2 || log "WARNING: cannot reload apache2 -alert"
    fi
    grep -qE "^[[:space:]]*Listen[[:space:]]+([^[:space:]]+:)?9777([[:space:]]|$)" /etc/apache2/ports.conf \
        || log "WARNING: port 9777 off; run nwatchsetup.sh --update -alert"
    load_nwatch_env "$nwatch_env" 'SERVER_IP'
    [[ "$(ip -4 -o addr show)" == *" ${SERVER_IP}/"* ]] \
        || log "WARNING: SERVER_IP of nwatch.env is not here; edit it -alert"
    prune_backups
    log "INFO: restored the backup of $stamp"
}

# ------------------------------------------------------------------------------
# ENV
# ------------------------------------------------------------------------------

# PERMS
# Owner and mode of every .env this script reads
env_specs=("$nwatch_env root:www-data 640")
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
if ! source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/nwatchenv.sh" 2>/dev/null; then
    log "ERROR: cannot load nwatchenv.sh -abort"
    exit 1
fi
env_keys='BACKUP_DIR'
unset BACKUP_DIR
# LOAD
if [ "${1:-}" = "--restore" ]; then
    BACKUP_DIR="/etc/bak/nwatch"
else
    load_nwatch_env "$nwatch_env" "$env_keys" || { log "ERROR: cannot load nwatch.env -abort"; exit 1; }
fi

# KEY CHECK
backup_dir="/etc/bak/nwatch"
if [[ "${BACKUP_DIR:-}" != "$backup_dir" ]] \
   || [[ "$(readlink -m -- "$backup_dir")" != "$backup_dir" ]]; then
    log "ERROR: BACKUP_DIR must be $backup_dir -abort"
    exit 1
fi
backup_zip="${backup_dir}/nwatchbk_$(date +%Y%m%d_%H%M%S).zip"

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

case "${1:-}" in
    --install)
        log "INFO: nwatchbk start..."
        register_cron || exit 1
        log "INFO: nwatchbk done"
        exit 0
        ;;
    --uninstall)
        log "INFO: nwatchbk start..."
        deregister_cron || exit 1
        log "INFO: nwatchbk done"
        exit 0
        ;;
    --restore)
        log "INFO: nwatchbk start..."
        do_restore
        ;;
    "")
        log "INFO: nwatchbk start..."
        do_backup
        prune_backups
        ;;
    *)
        log "ERROR: invalid option -abort"
        echo "Usage: $(basename "$0") [--install|--uninstall|--restore]"
        echo "Without arguments: create a backup"
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: nwatchbk done"
