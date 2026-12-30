#!/bin/bash
# maravento.com
#
################################################################################
#
# serviceswatch -- global services watchdog
# FILE: serviceswatch.sh
#
# Watches many system services. Every minute it restarts the ones that are
# stopped. It ignores services that are missing or disabled.
# UniFi is restarted only after failing for a while, since its own update stops
# it: 10 minutes for UniFi Network and 20 for UniFi OS Server. The latter is
# also left alone until 20 minutes after the last line of its installer log.
#
# SERVICES NOT INCLUDED:
# Do not add them here: installing or updating a project replaces this file.
# - Create your own watchdog. Example with nginx, in /etc/cron.d/mywatch:
#       * * * * * root systemctl start nginx
#   It does nothing while the service is running.
# - Or open an issue to have the service added:
#   https://github.com/maravento/vault/issues
#
# USAGE:
# COMMAND                                  ACTION
# sudo bash serviceswatch.sh               Run the checks (what cron invokes)
# sudo bash serviceswatch.sh --install     Deploy the script and its cron file
# sudo bash serviceswatch.sh --uninstall   Remove them if no project needs them
#
# PHONE ALERTS (optional):
# --install asks once and generates an ntfy topic for this script, saved in
# /etc/scr/serviceswatch.topic. It receives the WARNING and ERROR lines of the
# checks, and the INFO ones ending in -up: a service is running again.
# The same alert is not repeated within one hour.
# An empty file disables the alerts. Delete it to be asked again.
#
# MESSAGES:
# WARNING: <service> is down -alert              Stopped; it will be restarted
# INFO: <service> restarted -up                  Running again
# WARNING: <service> restart FAILED -alert       Retried after 10 minutes
# INFO: <service> is down, waiting 3/20m         UniFi only; not sent
# INFO: uosserver is updating, waiting for it    UniFi only; not sent
# WARNING: UniFi ... -alert                      Login, keys or uhm.env problem
#
# LOG: /var/log/serviceswatch.log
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
log_file="/var/log/serviceswatch.log"
topic_file="/etc/scr/serviceswatch.topic"
log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$msg" >> "$log_file" 2>/dev/null || true
    case "$1" in
        WARNING:*|ERROR:*|INFO:*" -up") queue_alert "$1" "$msg" ;;
    esac
    if [[ "$1" == ERROR:* ]]; then echo "$msg" >&2; else echo "$msg"; fi
}

# Alerts wait in a file until the checks end: sending needs DNS, and the service
# that provides it can be the one being restarted
queue_alert() {
    local sent_mark
    [ -n "${state_dir:-}" ] && [ -s "$topic_file" ] || return 0
    sent_mark=$(cksum <<< "$1")
    sent_mark="$state_dir/sent.${sent_mark%% *}"
    [ -z "$(find "$sent_mark" -mmin -60 2>/dev/null)" ] || return 0
    mkdir -p "$state_dir" && echo "serviceswatch: $2" >> "$state_dir/pending" && touch "$sent_mark"
}

# prevent overlapping runs
# Fixed name: the installers run this file from a temporary path
script_lock="/var/lock/serviceswatch.lock"
(umask 077; : >> "$script_lock")
exec 200>"$script_lock"
# cron skips a busy turn; --install and --uninstall wait for it to finish
lock_wait=(-n)
[ -z "${1:-}" ] || lock_wait=(-w 90)
if ! flock "${lock_wait[@]}" 200; then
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

target_path="/etc/scr/serviceswatch.sh"
cron_file="/etc/cron.d/serviceswatch"
rotate_file="/etc/logrotate.d/serviceswatch"
state_dir="/run/serviceswatch"
uhm_env="/etc/uhm/uhm.env"
project_names=(pydhcp proxymon smbstack uhm)

# Seconds to wait after a failed restart before trying that service again
recovery_cooldown=600
# Seconds a UniFi backend gets to finish booting after a restart
backend_grace=180
# UniFi OS Server writes this log while it updates itself
installer_log="/var/lib/uosserver/logs/installer.log"

watched_services=(
    # shared by several projects
    apache2 unbound pydhcpd
    # administration and security
    fail2ban webmin ttyd suricata evebox
    # PyDHCP
    pydhcp-dns.path pydhcp-dns.timer
    # Proxymon
    squid
    # SMBStack
    smbd winbind rsyslog
    # UHM
    ulogd2 uhmd uhmalert unifi uosserver
)

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# An installer pauses its cron file while it replaces code with services down.
# A pause older than one hour is a leftover and is ignored.
update_in_progress() {
    [ -n "$(find /etc/cron.d -maxdepth 1 -name '*.update-disabled' -cmin -60 2>/dev/null)" ]
}

# Both scripts stop pydhcpd for seconds while holding their own lock
dhcp_reload_in_progress() {
    local lock_path
    for lock_path in /var/lock/pyleases.lock /var/lock/uhmleases.lock; do
        [ -e "$lock_path" ] || continue
        flock -n "$lock_path" true || return 0
    done
    return 1
}

# Maintenance scripts stop their services while holding their lock
lock_held() {
    [ -e "$1" ] && ! flock -n "$1" true
}

# Returns 0 when the last attempt on this service is recent
on_cooldown() {
    local last_attempt
    last_attempt=$(cat "$state_dir/$1" 2>/dev/null) || return 1
    [[ "$last_attempt" =~ $UH_UINT ]] || return 1
    (( $(date +%s) - last_attempt < recovery_cooldown ))
}

# Returns 0 while UniFi has been failing for less than its wait. The file holds
# the first failure; its mtime is the last one, so a gap starts over.
unifi_waiting() {
    local wait_file="$state_dir/$1.wait" first_failure elapsed wait_minutes=10
    [ "$1" != uosserver ] || wait_minutes=20
    mkdir -p "$state_dir"
    if [ -z "$(find "$wait_file" -newermt '-180 seconds' 2>/dev/null)" ]; then
        date +%s > "$wait_file"
        log "INFO: $1 $2, waiting 0/${wait_minutes}m"
        [ "$1" != uosserver ] || [ -f "$installer_log" ] \
            || log "INFO: UniFi installer.log not found"
        return 0
    fi
    touch "$wait_file"
    first_failure=$(cat "$wait_file" 2>/dev/null)
    [[ "$first_failure" =~ $UH_UINT ]] || { rm -f -- "$wait_file"; return 0; }
    elapsed=$(( ($(date +%s) - first_failure) / 60 ))
    (( elapsed < wait_minutes )) || return 1
    log "INFO: $1 $2, waiting $elapsed/${wait_minutes}m"
    return 0
}

# Restart one service, unless its last attempt is on cooldown
recover() {
    local service="$1" reason="$2"
    case "$service" in
        unifi|uosserver) unifi_waiting "$service" "$reason" && return 0 ;;
    esac
    # Checked after unifi_waiting so that both periods run at the same time
    if [[ "$service" == uosserver \
        && -n "$(find "$installer_log" -type f -mmin -20 2>/dev/null)" ]]; then
        log "INFO: $service is updating, waiting for it"
        return 0
    fi
    on_cooldown "$service" && return 0
    log "WARNING: $service $reason -alert"
    mkdir -p "$state_dir" && date +%s > "$state_dir/$service"
    systemctl reset-failed "$service" 2>/dev/null || true
    # A restart can succeed and the service still die at once
    if systemctl restart "$service" 200>&- 2>/dev/null \
        && sleep 1 && systemctl is-active --quiet "$service"; then
        log "INFO: $service restarted -up"
        # Only the UniFi chain keeps the cooldown after a good restart: quick
        # restarts repeat logins and make the controller answer HTTP 429
        case "$service" in
            uhmd|unifi|uosserver) ;;
            *) rm -f -- "$state_dir/$service" ;;
        esac
    else
        log "WARNING: $service restart FAILED -alert"
    fi
}

# Seconds since the service became active
active_seconds() {
    local since
    since=$(systemctl show -p ActiveEnterTimestamp --value "$1" 2>/dev/null)
    since=$(date -d "$since" +%s 2>/dev/null) || since=0
    echo "$(( $(date +%s) - since ))"
}

check_service() {
    local service="$1" state
    systemctl is-enabled --quiet "$service" 2>/dev/null || return 0
    state=$(systemctl show -p ActiveState -p SubState --value "$service" 2>/dev/null | paste -sd' ')
    case "$state" in
        "activating auto-restart"*|inactive*|failed*) ;;
        active*|reloading*)
            case "$service" in
                unifi|uosserver) [ ! -f "$uhm_env" ] || ( check_unifi "$service" ) ;;
                *) rm -f -- "$state_dir/$service" ;;
            esac
            return 0
            ;;
        *) return 0 ;;
    esac
    if [ "$service" = pydhcpd ] && dhcp_reload_in_progress; then
        return 0
    fi
    case "$service" in
        suricata|evebox) lock_held /var/lock/suricata-maintenance.lock && return 0 ;;
        unifi|uosserver) lock_held /var/lock/unifisetup.lock && return 0 ;;
    esac
    recover "$service" "is down"
}

# An active unit does not prove that UniFi works: its database can fail while
# the process keeps running. Log in the same way uhmd does. Runs in a subshell
# because the uhm.env reader exits on a malformed line.
check_unifi() {
    local service="$1" login_path=/api/login login_payload http_code
    local UNIFI_CONTROLLER_URL="" UNIFI_USERNAME="" UNIFI_PASSWORD="" UNIFI_CERT_PIN="" STARTUP_GRACE_SECONDS=""
    local tls_opts=(-k) dep_cmd

    for dep_cmd in curl jq; do
        if ! command -v "$dep_cmd" >/dev/null 2>&1; then
            log "WARNING: $dep_cmd is missing, UniFi unchecked -alert"
            return
        fi
    done

    if ! source /etc/uhm/tools/uhmenv.sh 2>/dev/null; then
        log "WARNING: cannot load uhmenv.sh, UniFi unchecked -alert"
        return
    fi
    load_uhm_env "$uhm_env" 'UNIFI_CONTROLLER_URL UNIFI_USERNAME UNIFI_PASSWORD UNIFI_CERT_PIN STARTUP_GRACE_SECONDS' key
    if [[ -z "$UNIFI_CONTROLLER_URL" || -z "$UNIFI_USERNAME" || -z "$UNIFI_PASSWORD" ]]; then
        log "WARNING: UniFi keys missing in uhm.env, unchecked -alert"
        return
    fi
    [[ "$STARTUP_GRACE_SECONDS" =~ $UH_UINT ]] || STARTUP_GRACE_SECONDS=120
    [ "$service" = uosserver ] && login_path=/api/auth/login
    [ -n "$UNIFI_CERT_PIN" ] && tls_opts+=(--pinnedpubkey "$UNIFI_CERT_PIN")

    # Credentials travel by environment and stdin, never in argv
    login_payload=$(UH_JQ_USER="$UNIFI_USERNAME" UH_JQ_PASS="$UNIFI_PASSWORD" jq -n \
        '{username: env.UH_JQ_USER, password: env.UH_JQ_PASS}')
    http_code=$(curl -s "${tls_opts[@]}" -o /dev/null -w "%{http_code}" --connect-timeout 5 --max-time 10 \
        -X POST "${UNIFI_CONTROLLER_URL}${login_path}" -H "Content-Type: application/json" \
        --data-binary @- <<< "$login_payload" 2>/dev/null) || true
    case "${http_code:-000}" in
        200) rm -f -- "$state_dir/$service" ;;
        000|5??)
            (( $(active_seconds uhmd) < STARTUP_GRACE_SECONDS )) && return
            (( $(active_seconds "$service") < backend_grace )) && return
            recover "$service" "login failed (HTTP ${http_code:-000})"
            ;;
        429) log "WARNING: UniFi HTTP 429, too many logins; stop uhmd -alert" ;;
        *) log "WARNING: UniFi login HTTP $http_code, check uhm.env -alert" ;;
    esac
}

# Send the queued alerts in one message. They stay queued if it fails, so they
# arrive when the connection returns. Failures are INFO: they must not queue.
send_alerts() {
    local topic push_code
    [ -s "$state_dir/pending" ] && [ -s "$topic_file" ] || return 0
    read -r topic < "$topic_file" || true
    if [[ ! "$topic" =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
        log "INFO: invalid topic in serviceswatch.topic, alerts not sent"
        return 0
    fi
    if ! command -v curl >/dev/null 2>&1; then
        log "INFO: curl is missing, alerts not sent"
        return 0
    fi
    push_code=$(tail -n 20 "$state_dir/pending" \
        | curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 15 \
            --data-binary @- "https://ntfy.sh/$topic" 2>/dev/null) || true
    if [[ "$push_code" == 2[0-9][0-9] ]]; then
        rm -f -- "$state_dir/pending"
    else
        log "INFO: ntfy push failed (HTTP ${push_code:-000}), will retry"
    fi
}

# ------------------------------------------------------------------------------
# INSTALL
# ------------------------------------------------------------------------------

install_module() {
    local source_path cron_tmp
    source_path="$(readlink -f "$0")"
    [ -d /etc/scr ] || install -d -m 755 -o root -g root /etc/scr || { log "ERROR: cannot create /etc/scr -abort"; exit 1; }
    if [ "$source_path" != "$target_path" ]; then
        install -m 750 -o root -g root "$source_path" "$target_path" \
            || { log "ERROR: cannot install serviceswatch.sh -abort"; exit 1; }
    fi
    cat > "$rotate_file" <<ROTATE || { log "ERROR: cannot write its logrotate file -abort"; exit 1; }
$log_file {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 640 root adm
}
ROTATE
    chmod 644 "$rotate_file" || { log "ERROR: cannot set logrotate file mode -abort"; exit 1; }
    cron_tmp=$(mktemp "${cron_file}.XXXXXX") \
        && printf '* * * * * root %s\n' "$target_path" > "$cron_tmp" \
        && chmod 644 "$cron_tmp" && mv -fT -- "$cron_tmp" "$cron_file" \
        || { log "ERROR: cannot write its cron file -abort"; exit 1; }
    rm -rf -- "$state_dir"
    log "INFO: serviceswatch installed, runs every minute"
    # Cron must not find the lock taken while the question waits
    flock -u 200
    set_topic
}

# Ask once per server. The answer is kept in topic_file, empty when it is no.
set_topic() {
    local answer="" topic=""
    if [ ! -e "$topic_file" ]; then
        # Without a terminal nobody can answer: the next --install asks
        [ -t 0 ] || return 0
        echo ""
        while true; do
            read -r -p "Do you want alerts of stopped services on your phone?
Sends the service name to ntfy.sh, an external service (y/n) [n] " answer || return 0
            case "$answer" in
                [Yy]*) topic="serviceswatch-alert-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"; break ;;
                [Nn]*|"") break ;;
                *) echo "answer y or n" ;;
            esac
        done
        (umask 077; printf '%s' "${topic:+$topic$'\n'}" > "$topic_file") \
            || { log "ERROR: cannot write serviceswatch.topic -abort"; exit 1; }
    fi
    [ -s "$topic_file" ] || return 0
    echo ""
    echo "ntfy topic: $(head -n 1 "$topic_file")"
    echo "Install free 'ntfy' app (Android/iOS) and subscribe to it"
    echo ""
}

# ------------------------------------------------------------------------------
# UNINSTALL
# ------------------------------------------------------------------------------

uninstall_module() {
    local project
    # Each project removes its own cron file when it is uninstalled
    for project in "${project_names[@]}"; do
        if [ -f "/etc/cron.d/$project" ] || [ -f "/etc/cron.d/$project.update-disabled" ]; then
            log "INFO: serviceswatch kept, used by $project"
            return 0
        fi
    done
    rm -f -- "$cron_file" "$rotate_file" "$target_path" "$topic_file" \
        || { log "ERROR: cannot remove serviceswatch -abort"; exit 1; }
    log "INFO: serviceswatch removed"
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

# Start and end go to the console only: this runs every minute
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: serviceswatch start..."
case "${1:-}" in
    --install) install_module ;;
    --uninstall) uninstall_module ;;
    "")
        if ! update_in_progress; then
            for watched in "${watched_services[@]}"; do
                check_service "$watched"
            done
        fi
        send_alerts
        ;;
    *)
        log "ERROR: invalid option -abort"
        echo "Usage: $(basename "$0") [--install|--uninstall]"
        exit 1
        ;;
esac
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: serviceswatch done"
