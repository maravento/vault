#!/bin/bash
# maravento.com
#
################################################################################
#
# gpwatch -- GateProxy services watchdog
# FILE: scr/gpwatch.sh
#
# USAGE:
# COMMAND               ACTION
# sudo bash gpwatch.sh  Run (no arguments)
#
# LOG: /var/log/gpwatch.log
#
################################################################################

set -uo pipefail

# root check
if [ "$(id -u)" != "0" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: This script must be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

# path for cron
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# logging
log_file="/var/log/gpwatch.log"
log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then echo "$msg" >&2; else echo "$msg"; fi
}

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock")
exec 200>"$script_lock"
if ! flock -n 200; then
    log "ERROR: script $(basename "$0") is already running -abort"
    exit 1
fi

# dependencies
for dep_pkg in coreutils findutils grep systemd util-linux; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" != *"ok installed"* ]]; then
        log "ERROR: dependency '$dep_pkg' is not installed -abort"
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

state_dir="/run/gpwatch"

# Seconds to wait after a failed restart before trying that service again
recovery_cooldown=600

# Components that serviceswatch.sh does not cover
watched_services=(webmin fail2ban ttyd suricata evebox)

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# An installer pauses its cron file while it replaces code with services down.
# A pause older than one hour is a leftover and is ignored.
update_in_progress() {
    [ -n "$(find /etc/cron.d -maxdepth 1 -name '*.update-disabled' -cmin -60 2>/dev/null)" ]
}

# Returns 0 when the last attempt on this service is recent
on_cooldown() {
    local last_attempt
    last_attempt=$(cat "$state_dir/$1" 2>/dev/null) || return 1
    [[ "$last_attempt" =~ $UH_UINT ]] || return 1
    (( $(date +%s) - last_attempt < recovery_cooldown ))
}

# Restart one service, unless its last attempt is on cooldown
recover() {
    local service="$1"
    on_cooldown "$service" && return 0
    log "WARNING: $service is down -alert"
    mkdir -p "$state_dir" && date +%s > "$state_dir/$service"
    systemctl reset-failed "$service" 2>/dev/null || true
    if systemctl restart "$service" 200>&- 2>/dev/null; then
        log "INFO: $service restarted -fixed"
        rm -f -- "$state_dir/$service"
    else
        log "WARNING: $service restart FAILED -alert"
    fi
}

check_service() {
    local service="$1" state
    systemctl is-enabled --quiet "$service" 2>/dev/null || return 0
    state=$(systemctl show -p ActiveState -p SubState --value "$service" 2>/dev/null | paste -sd' ')
    case "$state" in
        "activating auto-restart"*|inactive*|failed*) ;;
        active*|reloading*)
            rm -f -- "$state_dir/$service"
            return 0
            ;;
        *) return 0 ;;
    esac
    recover "$service"
}

# ------------------------------------------------------------------------------
# CHECKS
# ------------------------------------------------------------------------------

# Start and end go to the console only: this runs every minute
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: gpwatch start..."
if ! update_in_progress; then
    for watched in "${watched_services[@]}"; do
        check_service "$watched"
    done
fi
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: gpwatch done"
