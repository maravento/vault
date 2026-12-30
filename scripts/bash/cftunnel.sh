#!/bin/bash
# maravento.com
#
################################################################################
#
# Cloudflare Tunnel Service Manager (cftunnel)
# FILE: cftunnel.sh
#
# DESCRIPTION:
# Creates, starts, stops and deletes Cloudflare Tunnels, and manages their
# cron autostart entry. Configuration and credentials are stored under
# ~/.cloudflared/.
# The log is cleared at startup.
#
# USAGE:
# COMMAND                      ACTION
# bash cftunnel.sh --create    Create tunnel
# bash cftunnel.sh --start     Start
# bash cftunnel.sh --startall  Start all tunnels
# bash cftunnel.sh --stop      Stop
# bash cftunnel.sh --status    Show status
# bash cftunnel.sh --delete    Delete tunnel
#
# LOG: ~/.cloudflared/preflight.log
#
################################################################################

set -uo pipefail

# no-root check
if [ "$(command -p id -u)" == "0" ]; then
    echo "$(command -p date '+%Y-%m-%d %H:%M:%S') ERROR: This script should not be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

# path for cron
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# awk is a command, not a package: check it before its first use
command -v awk >/dev/null 2>&1 || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: awk not found -abort" >&2; exit 1; }

# dependencies
for dep in cloudflared curl cron procps util-linux iproute2 coreutils grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: dependency '$dep' is not installed -abort" >&2
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# Cloudflare API Token (Zone:DNS:Edit permission), only needed for 'delete'
# to auto-remove the DNS record. Leave empty to skip automatic DNS deletion.
token_cloudflare=""

_resolve_user_home() {
    local user_home=""
    # 1. getent with explicit user from SUDO_USER or USER or logname
    local try_user="${SUDO_USER:-${USER:-}}"
    [ -z "$try_user" ] && try_user=$(logname 2>/dev/null || true)
    [ -n "$try_user" ] && user_home=$(getent passwd "$try_user" | cut -d: -f6)
    # 2. Fall back to $HOME if set and valid
    [ -z "$user_home" ] && [ -n "${HOME:-}" ] && [ -d "$HOME" ] && user_home="$HOME"
    # 3. getent with current UID
    [ -z "$user_home" ] && user_home=$(getent passwd "$(id -u)" | cut -d: -f6)
    echo "$user_home"
}

USER_HOME=$(_resolve_user_home)
if [ -z "$USER_HOME" ] || [ ! -d "$USER_HOME" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid home directory: ${USER_HOME:-empty} -abort" >&2
    exit 1
fi

CONFIG_DIR="$USER_HOME/.cloudflared"
CLOUDFLARED_BIN="$(command -v cloudflared)"
mkdir -p "$CONFIG_DIR"

# logging
log_file="$CONFIG_DIR/preflight.log"
{ > "$log_file"; } 2>/dev/null || true

log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then echo "$msg" >&2; else echo "$msg"; fi
}

# validation - one variable per thing validated; use directly with =~
UH_IPV4='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$'
UH_UINT='^(0|[1-9][0-9]*)$'
UH_UUID='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
UH_FQDN='^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$'

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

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

is_valid_port() {
    [[ "$1" =~ $UH_UINT ]] && [ "${#1}" -le 5 ] \
        && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

preflight_check() {
    local max_retries=10
    local interval=5
    local log_file="$CONFIG_DIR/preflight.log"
    local attempt=1
    local reason

    while (( attempt <= max_retries )); do
        reason=""

        if ! getent hosts cloudflare.com >/dev/null 2>&1; then
            reason="DNS failed: cloudflare.com"
        elif ! curl -sf --max-time 5 https://www.cloudflare.com/cdn-cgi/trace >/dev/null 2>&1; then
            reason="Cloudflare edge unreachable"
        elif ! curl -sf --max-time 5 https://api.cloudflare.com/cdn-cgi/trace >/dev/null 2>&1; then
            reason="Cloudflare API unreachable"
        else
            log "INFO: preflight passed, attempt $attempt/$max_retries"
            return 0
        fi

        log "WARNING: preflight $attempt/$max_retries: $reason -alert"
        sleep "$interval"
        ((attempt++))
    done

    log "ERROR: preflight failed after $max_retries attempts -abort"
    return 1
}

detect_tunnels() {
    local tunnels=()
    if [[ -d "$CONFIG_DIR" ]]; then
        local old_nullglob
        old_nullglob=$(shopt -p nullglob)
        shopt -s nullglob
        for file in "$CONFIG_DIR"/*.yml; do
            [[ -f "$file" ]] && tunnels+=("$(basename "$file" .yml)")
        done
        eval "$old_nullglob"
    fi
    printf '%s\n' "${tunnels[@]}"
}

get_tunnel_id() {
    local config_file="$1"
    if [[ -f "$config_file" ]]; then
        grep "^tunnel:" "$config_file" | head -1 | awk '{print $2}'
    fi
}

_pid_is_valid() {
    local pid="$1"
    [[ -n "$pid" && "$pid" =~ $UH_UINT ]]
}

# Confirms the PID still runs cloudflared with this tunnel's config: a PID
# file can outlive its process and the number may have been reused.
_pid_is_tunnel() {
    local pid="$1" tunnel_name="$2" args=() arg
    [[ -n "$pid" ]] || return 1
    [[ "$(cat "/proc/$pid/comm" 2>/dev/null)" == "cloudflared" ]] || return 1
    { mapfile -d '' -t args < "/proc/$pid/cmdline"; } 2>/dev/null || return 1
    for arg in "${args[@]}"; do
        [[ "$arg" == "$CONFIG_DIR/${tunnel_name}.yml" ]] && return 0
    done
    return 1
}

# Deletes the DNS record for $1 (hostname) via the Cloudflare API, only if it
# is a CNAME to tunnel $2 (UUID).
# Requires the 'token_cloudflare' variable (Zone:DNS:Edit) set above. Never
# aborts the caller: missing token, missing zone, or missing record are all
# reported and skipped.
delete_dns_record() {
    local tunnel_hostname="$1" tunnel_id="$2"

    if [[ -z "$tunnel_hostname" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no hostname in config, DNS deletion -skip"
        return 0
    fi

    if [[ -z "$token_cloudflare" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: token_cloudflare not set, DNS deletion -skip"
        printf 'DNS record: %s\n' "$tunnel_hostname"
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: remove the DNS record in Cloudflare dashboard"
        return 0
    fi

    if [[ ! "$tunnel_id" =~ $UH_UUID ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no tunnel UUID in config, DNS deletion -skip"
        return 0
    fi

    local api_token="$token_cloudflare"
    local zones_response
    zones_response=$(curl -sf -X GET "https://api.cloudflare.com/client/v4/zones?per_page=50" \
        -H @- -H "Content-Type: application/json" <<< "Authorization: Bearer $api_token") || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Cloudflare API unreachable, zone list -skip"
        return 0
    }

    # pick the zone whose name is the longest suffix match of $tunnel_hostname
    local zone_id=""
    local zone_name=""
    local candidate
    while IFS=$'\t' read -r candidate cid; do
        [[ -z "$candidate" ]] && continue
        if [[ "$tunnel_hostname" == "$candidate" || "$tunnel_hostname" == *".$candidate" ]]; then
            if [[ ${#candidate} -gt ${#zone_name} ]]; then
                zone_name="$candidate"
                zone_id="$cid"
            fi
        fi
    done < <(echo "$zones_response" | awk 'match($0,/"id":"[a-f0-9]+"/){id=substr($0,RSTART+6,RLENGTH-7)} match($0,/"name":"[^"]+"/){name=substr($0,RSTART+8,RLENGTH-9); if(id!="") print name"\t"id; id=""}' RS='}' ORS='\n')

    if [[ -z "$zone_id" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no matching Cloudflare zone for '$tunnel_hostname', skipping -skip"
        return 0
    fi

    local records_response
    records_response=$(curl -sf -X GET "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records?type=CNAME&name=${tunnel_hostname}" \
        -H @- -H "Content-Type: application/json" <<< "Authorization: Bearer $api_token") || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: could not query DNS records for '$tunnel_hostname', skipping -skip"
        return 0
    }

    local record_id
    record_id=$(echo "$records_response" | awk -v target="\"content\":\"${tunnel_id}.cfargotunnel.com\"" 'index($0,"\"type\":\"CNAME\"") && index($0,target) && match($0,/"id":"[a-f0-9]+"/){print substr($0,RSTART+6,RLENGTH-7); exit}' RS='}')

    if [[ -z "$record_id" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no DNS record to this tunnel: $tunnel_hostname -skip"
        return 0
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Deleting DNS record for '$tunnel_hostname' (zone: $zone_name)..."
    if curl -sf -X DELETE "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records/${record_id}" \
        -H @- -H "Content-Type: application/json" <<< "Authorization: Bearer $api_token" >/dev/null; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: DNS record for '$tunnel_hostname' deleted"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: failed to delete DNS record for '$tunnel_hostname' -alert"
    fi
}

start_tunnel() {
    local tunnel_name="$1"
    local config_file="$CONFIG_DIR/${tunnel_name}.yml"
    local pid_file="$CONFIG_DIR/${tunnel_name}.pid"
    local log_file="$CONFIG_DIR/${tunnel_name}.log"

    echo "Starting tunnel: $tunnel_name"
    echo "Config: ${config_file/#$USER_HOME/\~}"

    if [[ ! -f "$config_file" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: config file does not exist: ${config_file/#$USER_HOME/\~} -alert"
        return 1
    fi

    # Check if already running
    if [[ -f "$pid_file" ]]; then
        local old_pid
        old_pid=$(cat "$pid_file")
        if _pid_is_valid "$old_pid" && _pid_is_tunnel "$old_pid" "$tunnel_name"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel_name' already running (PID $old_pid)"
            local restart
            read -r -p "Stop existing tunnel and start new one? (y/n): " restart
            if [[ ! "$restart" =~ ^[Yy]$ ]]; then
                return 0
            fi
            kill "$old_pid" 2>/dev/null
            sleep 1
            if _pid_is_tunnel "$old_pid" "$tunnel_name"; then
                kill -9 "$old_pid" 2>/dev/null
                sleep 1
            fi
            rm -f "$pid_file"
        else
            rm -f "$pid_file"
        fi
    fi

    # Extract tunnel ID from YAML
    local tunnel_id
    tunnel_id=$(get_tunnel_id "$config_file")
    if [[ -z "$tunnel_id" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: no 'tunnel:' entry found in config file -alert"
        return 1
    fi

    echo "Running: cloudflared --config ${config_file/#$USER_HOME/\~} tunnel run $tunnel_id"
    nohup "$CLOUDFLARED_BIN" --config "$config_file" tunnel run "$tunnel_id" >> "$log_file" 2>&1 200>&- &

    local new_pid=$!
    echo "$new_pid" > "$pid_file"

    # check for 5 seconds that the process keeps running; the connection to
    # Cloudflare is not checked
    local checks=5
    while [[ $checks -gt 0 ]]; do
        sleep 1
        kill -0 "$new_pid" 2>/dev/null || break
        ((checks--))
    done
    if [[ $checks -eq 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel_name' started (PID $new_pid)"
        echo "Log file: ${log_file/#$USER_HOME/\~}"
        return 0
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: failed to start tunnel '$tunnel_name' -alert"
    tail -20 "$log_file"
    rm -f "$pid_file"
    return 1
}

stop_tunnel() {
    local tunnel_name="$1"
    local pid_file="$CONFIG_DIR/${tunnel_name}.pid"

    if [[ ! -f "$pid_file" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel_name' not running"
        return
    fi

    local pid
    pid=$(cat "$pid_file")
    if ! _pid_is_valid "$pid"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: invalid PID in ${pid_file/#$USER_HOME/\~} ('$pid'), removed stale file -fixed"
        rm -f "$pid_file"
        return
    fi

    if ! _pid_is_tunnel "$pid" "$tunnel_name"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: PID $pid is not this tunnel, removed stale file -fixed"
        rm -f "$pid_file"
        return
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Stopping tunnel '$tunnel_name' (PID $pid)..."
    kill "$pid" 2>/dev/null
    sleep 1
    if _pid_is_tunnel "$pid" "$tunnel_name"; then
        kill -9 "$pid"
    fi

    rm -f "$pid_file"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel_name' stopped"
}

stop_all_tunnels() {
    local tunnels=()
    mapfile -t tunnels < <(detect_tunnels | grep -v '^$')

    if [[ ${#tunnels[@]} -eq 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: no tunnel configuration files found in ${CONFIG_DIR/#$USER_HOME/\~}/ -alert"
        return 1
    fi

    local stopped=0 already=0
    for tunnel in "${tunnels[@]}"; do
        local pid_file="$CONFIG_DIR/${tunnel}.pid"
        if [[ -f "$pid_file" ]]; then
            local pid
            pid=$(cat "$pid_file")
            if ! _pid_is_valid "$pid"; then
                rm -f "$pid_file"
                ((already++))
                continue
            fi
            if _pid_is_tunnel "$pid" "$tunnel"; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Stopping tunnel '$tunnel' (PID $pid)..."
                kill "$pid" 2>/dev/null
                sleep 1
                _pid_is_tunnel "$pid" "$tunnel" && kill -9 "$pid" 2>/dev/null
                rm -f "$pid_file"
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel' stopped"
                ((stopped++))
            else
                rm -f "$pid_file"
                ((already++))
            fi
        else
            ((already++))
        fi
    done

    if [[ $stopped -eq 0 ]]; then
        echo "All tunnels were already stopped"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: all tunnels stopped"
    fi
}

create_tunnel() {
    echo "Cloudflare Tunnel - Create New Tunnel"
    echo "======================================"
    echo ""

    check_ipv4_interfaces
    if ! preflight_check; then
        return 1
    fi

    if [[ ! -f "$CONFIG_DIR/cert.pem" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no Cloudflare certificate, login required"
        local do_login
        read -r -p "Run 'cloudflared tunnel login' now? (y/n): " do_login
        if [[ "$do_login" =~ ^[Yy]$ ]]; then
            "$CLOUDFLARED_BIN" tunnel login
            if [[ ! -f "$CONFIG_DIR/cert.pem" ]]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: login did not complete, cert.pem not found -alert"
                return 1
            fi
        else
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: login required to create a tunnel -alert"
            return 1
        fi
    fi

    local tunnel_name
    read -r -p "Tunnel name: " tunnel_name
    if [[ -z "$tunnel_name" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: tunnel name cannot be empty -alert"
        return 1
    fi

    if [[ "$tunnel_name" == */* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: tunnel name contains a slash -alert"
        return 1
    fi

    local config_file="$CONFIG_DIR/${tunnel_name}.yml"
    if [[ -f "$config_file" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: config file already exists: ${config_file/#$USER_HOME/\~} -alert"
        return 1
    fi

    echo "Running: cloudflared tunnel create $tunnel_name"
    local create_output
    create_output=$("$CLOUDFLARED_BIN" tunnel create "$tunnel_name" 2>&1)
    echo "$create_output"

    local tunnel_id
    tunnel_id=$(echo "$create_output" | grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | head -1)
    if [[ -z "$tunnel_id" ]]; then
        tunnel_id=$("$CLOUDFLARED_BIN" tunnel list 2>/dev/null | awk -v name="$tunnel_name" '$2==name {print $1}' | head -1)
    fi
    if [[ -z "$tunnel_id" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: no tunnel ID, config not created -alert"
        return 1
    fi

    local credentials_file="$CONFIG_DIR/${tunnel_id}.json"

    local tunnel_hostname service no_tls_verify service_type svc_ip svc_port domain
    while true; do
        read -r -p "Public hostname (e.g. sub.domain.com): " tunnel_hostname
        if [[ -z "$tunnel_hostname" ]]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: hostname is required, aborting -alert"
            return 1
        fi
        if [[ ! "$tunnel_hostname" =~ $UH_FQDN ]]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: invalid hostname format: '$tunnel_hostname' -retry"
            continue
        fi
        domain="${tunnel_hostname#*.}"
        if ! getent hosts "$domain" >/dev/null 2>&1; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: [1/2] domain '$domain' does not resolve"
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: [2/2] zone apex without A/AAAA can be valid -alert"
        fi
        break
    done

    read -r -p "Service type (http/https/tcp) [http]: " service_type
    service_type="${service_type:-http}"
    case "$service_type" in
        http|https|tcp)
            read -r -p "Server IP [127.0.0.1]: " svc_ip
            svc_ip="${svc_ip:-127.0.0.1}"
            if [[ ! "$svc_ip" =~ $UH_IPV4 ]]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: invalid IP: '$svc_ip' -alert"
                return 1
            fi
            read -r -p "Port: " svc_port
            if ! is_valid_port "$svc_port"; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: invalid port: '$svc_port' -alert"
                return 1
            fi
            service="${service_type}://${svc_ip}:${svc_port}"
            ;;
        *)
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: invalid service type: $service_type -alert"
            return 1
            ;;
    esac

    no_tls_verify=""
    if [[ "$service" == https://* ]]; then
        local tls_answer
        read -r -p "Origin uses a self-signed certificate? [y/N]: " tls_answer
        if [[ "$tls_answer" =~ ^[Yy]$ ]]; then
            no_tls_verify="yes"
        fi
    fi

    {
        echo "tunnel: $tunnel_id"
        echo "credentials-file: $credentials_file"
        echo ""
        echo "ingress:"
        echo "  - hostname: $tunnel_hostname"
        echo "    service: $service"
        if [[ "$no_tls_verify" == "yes" ]]; then
            echo "    originRequest:"
            echo "      noTLSVerify: true"
        fi
        echo "  - service: http_status:404"
    } > "$config_file"

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: config created: $(basename "$config_file")"

    local do_route setup_rc=0
    read -r -p "Route DNS '$tunnel_hostname' to this tunnel now? (y/n): " do_route
    if [[ "$do_route" =~ ^[Yy]$ ]]; then
        if ! "$CLOUDFLARED_BIN" tunnel route dns "$tunnel_name" "$tunnel_hostname"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: DNS route failed: $tunnel_hostname -alert"
            setup_rc=1
        fi
    fi

    local do_start
    read -r -p "Start tunnel '$tunnel_name' now? (y/n): " do_start
    if [[ "$do_start" =~ ^[Yy]$ ]]; then
        start_tunnel "$tunnel_name" || setup_rc=1
    fi

    if [[ $setup_rc -ne 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: tunnel '$tunnel_name' setup incomplete -alert"
        return 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel_name' setup complete"
}

start_multiple_tunnels() {
    echo "Cloudflare Tunnel - Start Multiple Tunnels"
    echo "============================================"
    echo ""

    check_ipv4_interfaces
    if ! preflight_check; then
        return 1
    fi

    local tunnels=()
    mapfile -t tunnels < <(detect_tunnels | grep -v '^$')
    local tunnel_count=${#tunnels[@]}

    if [[ $tunnel_count -eq 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: no tunnel configuration files found in ${CONFIG_DIR/#$USER_HOME/\~}/ -alert"
        echo "Tip: Create configuration files with .yml extension"
        return 1
    fi

    echo "Detected $tunnel_count tunnel(s):"
    for i in "${!tunnels[@]}"; do
        echo "  $((i+1)). ${tunnels[i]}"
    done
    echo ""

    local answer failed=0
    for tunnel in "${tunnels[@]}"; do
        read -r -p "Start tunnel '$tunnel'? (y/n): " answer
        if [[ "$answer" =~ ^[Yy]$ ]]; then
            start_tunnel "$tunnel" || failed=1
            echo ""
        else
            echo "Skipping tunnel '$tunnel'"
            echo ""
        fi
    done

    if [[ $failed -ne 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: some tunnels did not start -alert"
        return 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel startup completed"
}

# Returns 1 if it fails before starting any tunnel, 2 if one or more tunnels
# fail to start: autostart is kept only in the second case
startall_tunnels() {
    local failed=0
    check_ipv4_interfaces
    if ! preflight_check; then
        return 1
    fi
    local tunnels=()
    mapfile -t tunnels < <(detect_tunnels | grep -v '^$')

    if [[ ${#tunnels[@]} -eq 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: no tunnel configuration files found in ${CONFIG_DIR/#$USER_HOME/\~}/ -alert"
        return 1
    fi

    for tunnel in "${tunnels[@]}"; do
        local pid_file="$CONFIG_DIR/${tunnel}.pid"
        if [[ -f "$pid_file" ]]; then
            local old_pid
            old_pid=$(cat "$pid_file")
            if _pid_is_valid "$old_pid" && _pid_is_tunnel "$old_pid" "$tunnel"; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel' already running (PID $old_pid) -skip"
                continue
            else
                rm -f "$pid_file"
            fi
        fi
        start_tunnel "$tunnel" || failed=1
        sleep 5
    done
    if [[ $failed -ne 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: some tunnels did not start -alert"
        return 2
    fi
}

status_all_tunnels() {
    local tunnels=()
    mapfile -t tunnels < <(detect_tunnels | grep -v '^$')

    if [[ ${#tunnels[@]} -eq 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: no tunnel configuration files found in ${CONFIG_DIR/#$USER_HOME/\~}/ -alert"
        return 1
    fi

    for tunnel in "${tunnels[@]}"; do
        local pid_file="$CONFIG_DIR/${tunnel}.pid"
        if [[ -f "$pid_file" ]]; then
            local pid
            pid=$(cat "$pid_file")
            if _pid_is_valid "$pid" && _pid_is_tunnel "$pid" "$tunnel"; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel' up (PID $pid)"
            else
                rm -f "$pid_file"
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel' down"
            fi
        else
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel' down"
        fi
    done
}

delete_tunnel() {
    echo "Cloudflare Tunnel - Delete Tunnel"
    echo "=================================="
    echo ""

    check_ipv4_interfaces
    if ! preflight_check; then
        return 1
    fi

    local tunnels=()
    mapfile -t tunnels < <(detect_tunnels | grep -v '^$')

    if [[ ${#tunnels[@]} -eq 0 ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: no tunnel configuration files found in ${CONFIG_DIR/#$USER_HOME/\~}/ -alert"
        return 1
    fi

    echo "Detected tunnel(s):"
    for i in "${!tunnels[@]}"; do
        echo "  $((i+1)). ${tunnels[i]}"
    done
    echo ""

    local tunnel_name
    read -r -p "Tunnel name or number to delete: " tunnel_name
    if [[ -z "$tunnel_name" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: tunnel name cannot be empty -alert"
        return 1
    fi

    if [[ "$tunnel_name" =~ $UH_UINT ]]; then
        local index=$((tunnel_name - 1))
        if [[ $index -lt 0 || $index -ge ${#tunnels[@]} ]]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: invalid selection: $tunnel_name -alert"
            return 1
        fi
        tunnel_name="${tunnels[$index]}"
    fi

    if [[ "$tunnel_name" == */* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: tunnel name contains a slash -alert"
        return 1
    fi

    local config_file="$CONFIG_DIR/${tunnel_name}.yml"
    if [[ ! -f "$config_file" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: config file does not exist: ${config_file/#$USER_HOME/\~} -alert"
        return 1
    fi

    local confirm
    echo "This will stop and permanently delete tunnel '$tunnel_name' (Cloudflare side + local config)"
    read -r -p "Continue? (y/n): " confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        echo "Aborted."
        return 0
    fi

    local tunnel_id tunnel_hostname
    tunnel_id=$(get_tunnel_id "$config_file")
    tunnel_hostname=$(grep "hostname:" "$config_file" | head -1 | awk '{print $3}')

    stop_tunnel "$tunnel_name"

    echo "Running: cloudflared tunnel delete $tunnel_name"
    if ! "$CLOUDFLARED_BIN" tunnel delete "$tunnel_name" 2>&1; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: tunnel delete failed, retrying with --force -alert"
        if ! "$CLOUDFLARED_BIN" tunnel delete -f "$tunnel_name" 2>&1; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: tunnel delete failed; local files kept -abort" >&2
            return 1
        fi
    fi

    delete_dns_record "$tunnel_hostname" "$tunnel_id"

    rm -f "$config_file" "$CONFIG_DIR/${tunnel_name}.pid" "$CONFIG_DIR/${tunnel_name}.log"
    [[ -n "$tunnel_id" ]] && rm -f "$CONFIG_DIR/${tunnel_id}.json"

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: tunnel '$tunnel_name' deleted"
}

# This script runs as a normal user, so it cannot write /etc/cron.d, which
# only root can modify. Its autostart entry lives in the user's own crontab.
_cron_remove() {
    local script_path="$1"
    if crontab -l 2>/dev/null | grep -qF "$script_path"; then
        crontab -l 2>/dev/null | { grep -vF "$script_path" || true; } | crontab -
        pkill -HUP -x crond 2>/dev/null || pkill -HUP -x cron 2>/dev/null || true
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: autostart removed from crontab"
    fi
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: cftunnel start..."

ACTION="${1:-}"

if [[ -z "$ACTION" ]]; then
    echo ""
    echo "==== Cloudflare Tunnel Service Manager (cftunnel) ===="
    echo "  1. create    - Create a new tunnel interactively"
    echo "  2. start     - Start tunnels interactively"
    echo "  3. startall  - Start all tunnels and enable autostart"
    echo "  4. stop      - Stop all tunnels and remove autostart"
    echo "  5. status    - Show status of all tunnels"
    echo "  6. delete    - Delete a tunnel"
    echo "  0. exit"
    read -r -p "Select an option [0]: " menu_choice
    echo ""
    if [ -z "$menu_choice" ]; then
        log "INFO: no option selected, exit -skip"
        menu_choice=0
    fi
    case "$menu_choice" in
        1) ACTION="--create" ;;
        2) ACTION="--start" ;;
        3) ACTION="--startall" ;;
        4) ACTION="--stop" ;;
        5) ACTION="--status" ;;
        6) ACTION="--delete" ;;
        0) echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: cftunnel done"
           exit 0 ;;
        *) echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2; exit 1 ;;
    esac
fi

case "$ACTION" in
    --create)
        create_tunnel || exit "$?"
        ;;
    --start)
        # prevent overlapping runs
        script_lock="/var/lock/$(basename "$0" .sh).lock"
        if ! { exec 200>"$script_lock"; }; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
            exit 1
        fi
        if ! flock -n 200; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: script $(basename "$0") is already running -abort" >&2
            exit 1
        fi
        start_multiple_tunnels || exit "$?"
        ;;
    --startall)
        # prevent overlapping runs
        script_lock="/var/lock/$(basename "$0" .sh).lock"
        if ! { exec 200>"$script_lock"; }; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
            exit 1
        fi
        if ! flock -n 200; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: script $(basename "$0") is already running -abort" >&2
            exit 1
        fi
        script_path=$(realpath "$0")
        start_rc=0
        startall_tunnels || start_rc=$?
        [[ $start_rc -eq 1 ]] && exit 1
        if ! crontab -l 2>/dev/null | grep -qF "$script_path"; then
            cron_entry="@reboot /bin/bash \"$script_path\" --startall"
            (crontab -l 2>/dev/null; echo "$cron_entry") | crontab -
            pkill -HUP -x crond 2>/dev/null || pkill -HUP -x cron 2>/dev/null || true
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: autostart enabled in crontab"
            echo "Entry: $cron_entry"
        else
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: autostart entry already exists in crontab -skip"
        fi
        [[ $start_rc -eq 0 ]] || exit 1
        ;;
    --stop)
        stop_all_tunnels
        _cron_remove "$(realpath "$0")"
        ;;
    --status)
        status_all_tunnels
        ;;
    --delete)
        delete_tunnel || exit "$?"
        ;;
    *)
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2
        echo "Usage: $0 {--create|--start|--startall|--stop|--status|--delete}"
        echo ""
        echo "Examples:"
        echo "  $0 --create                   # Create a new tunnel interactively"
        echo "  $0 --start                    # Start tunnels interactively"
        echo "  $0 --startall                 # Start all tunnels and enable autostart"
        echo "  $0 --stop                     # Stop all tunnels and remove autostart"
        echo "  $0 --status                   # Show status of all tunnels"
        echo "  $0 --delete                   # Delete a tunnel (stop + remove from Cloudflare + local config)"
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: cftunnel done"
