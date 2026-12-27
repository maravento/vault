#!/bin/bash
# maravento.com
#
################################################################################
#
# gpsetup -- gateproxy proxy/firewall server installer
# FILE: gpsetup.sh
#
# USAGE:
# COMMAND               ACTION
# sudo bash gpsetup.sh  Run (no arguments)
#
# LOG: gpsetup.log, in the directory containing this script
#
################################################################################

set -Eeuo pipefail

# root check
if [ "$(id -u)" != "0" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: This script must be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

print_interfaces() {
    local iface_index iface_state
    echo ""
    echo "==== Available Network Interfaces ===="
    for iface_index in "${!iface_list[@]}"; do
        iface_state=$(ip -br link show "${iface_list[$iface_index]}" | awk '{print $2}')
        printf " [%d] %s (%s)\n" "$((iface_index+1))" "${iface_list[$iface_index]}" "$iface_state"
        describe_lan_ipv4 "${iface_list[$iface_index]}"
    done
}

public_interface() {
    local failure_message="cannot select the WAN interface"
    local iface state
    local -a iface_list=()
    while read -r iface state; do
        [ "$state" = UP ] || continue
        if ip -4 -o addr show dev "$iface" scope global 2>/dev/null \
            | awk '$4 != "" {found=1} END {exit !found}'; then
            iface_list+=("$iface")
        fi
    done < <(list_wired_ifaces)
    (( ${#iface_list[@]} > 0 )) || abort "no wired WAN interface with IPv4 -abort"
    while true; do
        failure_message="cannot display the network interfaces"
        print_interfaces
        failure_message="cannot read the WAN interface choice"
        read -r -p "Select WAN Interface [1-${#iface_list[@]}]: " iface_choice || abort "cannot read interface selection -abort"
        echo ""
        if [[ "$iface_choice" =~ $UH_UINT ]] \
           && [ "${#iface_choice}" -le 5 ] \
           && [ "$iface_choice" -ge 1 ] && [ "$iface_choice" -le "${#iface_list[@]}" ]; then
            iface_candidate="${iface_list[$((iface_choice-1))]}"
            while true; do
                failure_message="cannot read the WAN interface confirmation"
                read -r -p "Confirm WAN (Internet) interface is '$iface_candidate'? (y/n): " confirm_answer || abort "cannot read interface selection -abort"
                case "$confirm_answer" in
                    [Yy]) wan_iface="$iface_candidate"; break 2 ;;
                    [Nn]) break ;;
                    *) info "answer y or n -retry" ;;
                esac
            done
        else
            info "invalid WAN interface selection -retry"
        fi
    done
    info "WAN interface: $wan_iface"
}

local_interface() {
    local failure_message="cannot select the LAN interface"
    local iface state
    local -a iface_list=()
    while read -r iface state; do
        [ "$state" = UP ] && [ "$iface" != "$wan_iface" ] || continue
        iface_list+=("$iface")
    done < <(list_wired_ifaces)
    (( ${#iface_list[@]} > 0 )) || abort "no remaining wired LAN interface -abort"
    while true; do
        failure_message="cannot display the network interfaces"
        print_interfaces
        failure_message="cannot read the LAN interface choice"
        read -r -p "Select LAN Interface [1-${#iface_list[@]}]: " iface_choice || abort "cannot read interface selection -abort"
        echo ""
        if [[ "$iface_choice" =~ $UH_UINT ]] \
           && [ "${#iface_choice}" -le 5 ] \
           && [ "$iface_choice" -ge 1 ] && [ "$iface_choice" -le "${#iface_list[@]}" ]; then
            iface_candidate="${iface_list[$((iface_choice-1))]}"
            while true; do
                failure_message="cannot read the LAN interface choice"
                read -r -p "Confirm LAN interface is '$iface_candidate'? (y/n): " confirm_answer || abort "cannot read interface selection -abort"
                case "$confirm_answer" in
                    [Yy]) lan_choice="$iface_candidate"; break 2 ;;
                    [Nn]) break ;;
                    *) info "answer y or n -retry" ;;
                esac
            done
        else
            info "invalid LAN interface selection -retry"
        fi
    done
    info "LAN interface: $lan_choice"
    lan_iface="$lan_choice"
}

is_interfaces() {
    local failure_message="cannot configure the network interfaces"
    if ip link show eth0 &>/dev/null; then
        abort "ethX naming found; see Minimum Requirements -abort"
    elif ! check_wired_interfaces; then
        exit 1
    else
        info "Check Net Interfaces: OK"
        failure_message="cannot select the WAN interface"
        public_interface
        failure_message="cannot select the LAN interface"
        local_interface
    fi
}

# check persistent static IPv4
static_ipv4_query() {
    LC_ALL=C PAGER=cat SYSTEMD_PAGER=cat timeout -k 1s 3s "$@" </dev/null 2>/dev/null
}

keyfile_has_ipv4() {
    local file="$1" uuid="$2" cidr="$3"
    local line section='' saved_uuid='' method='' value key found=1
    [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            \[*\]) section="$line" ;;
            *=*)
                key="${line%%=*}"
                value="${line#*=}"
                case "$section:$key" in
                    '[connection]:uuid') saved_uuid="$value" ;;
                    '[ipv4]:method') method="$value" ;;
                    '[ipv4]:address'*)
                        if [[ "$key" =~ ^address[0-9]+$ && "${value%%,*}" == "$cidr" ]]; then
                            found=0
                        fi
                        ;;
                esac
                ;;
        esac
    done < "$file"
    [[ "$saved_uuid" == "$uuid" && ( "$method" == manual || "$method" == auto ) ]] &&
        return "$found"
    return 1
}

netplan_has_ipv4() (
    local id="$1" cidr="$2" uuid="${3:-}"
    local kind path entries key value runtime netplan_root dir profile_uuid
    local -a root_args=()
    [[ "$id" =~ ^[[:alnum:]_.-]+$ ]] || return 1
    id=${id//./\\.}
    for runtime in /run/netplan/*.yaml; do
        [[ -e "$runtime" || -L "$runtime" ]] || continue
        [[ -n "$uuid" ]] || return 1
        netplan_root=$(mktemp -d /tmp/static-ipv4.XXXXXXXX) || return 1
        trap 'rm -rf -- "$netplan_root"' EXIT
        for dir in /etc /lib /usr/lib; do
            [[ -d "$dir/netplan" ]] || continue
            mkdir -p -- "$netplan_root$dir" || return 1
            ln -s -- "$dir/netplan" "$netplan_root$dir/netplan" || return 1
        done
        root_args=(--root-dir "$netplan_root")
        break
    done
    for kind in ethernets wifis bridges bonds vlans; do
        path="$kind.$id"
        if [[ -n "$uuid" ]]; then
            profile_uuid=$(static_ipv4_query netplan get "${root_args[@]}" "$path.networkmanager.uuid") || continue
            profile_uuid=${profile_uuid//\"/}
            [[ "$profile_uuid" == null || -z "$profile_uuid" || "$profile_uuid" == "$uuid" ]] || continue
        fi
        entries=$(static_ipv4_query netplan get "${root_args[@]}" "$path.addresses") || entries=
        while read -r key value; do
            if [[ "$key" == - && "${value//\"/}" == "$cidr" ]]; then
                return 0
            fi
        done <<< "$entries"

        [[ -n "$uuid" && "$profile_uuid" == "$uuid" ]] || continue
        entries=$(static_ipv4_query netplan get "${root_args[@]}" "$path.networkmanager.passthrough") || continue
        while read -r key value; do
            value="${value//\"/}"
            if [[ "$key" =~ ^ipv4[.]address[0-9]+:$ && "${value%%,*}" == "$cidr" ]]; then
                return 0
            fi
        done <<< "$entries"
    done
    return 1
)

netplan_profile_id() {
    local LC_ALL=C
    local file="$1" uuid="$2" ssid encoded='' char escaped index
    ssid=$(static_ipv4_query nmcli --escape no -g 802-11-wireless.ssid connection show uuid "$uuid") || ssid=
    for (( index=0; index<${#ssid}; index++ )); do
        char=${ssid:index:1}
        if [[ "$char" =~ [a-zA-Z0-9._~-] || "$char" > $'\177' ]]; then
            encoded+="$char"
        else
            printf -v escaped '%%%02X' "'$char"
            encoded+="$escaped"
        fi
    done
    if [[ -n "$encoded" ]]; then
        file=${file%"-$encoded"}
    fi
    printf '%s' "$file"
}

has_persistent_ipv4() {
    local iface="$1" cidr="$2" uuid addresses profiles key file status
    uuid=$(static_ipv4_query nmcli -g GENERAL.CON-UUID device show "$iface") || uuid=
    if [[ -n "$uuid" && "$uuid" != -- ]]; then
        addresses=$(static_ipv4_query nmcli -g ipv4.addresses connection show uuid "$uuid") || return 1
        [[ ",${addresses// /}," == *",$cidr,"* ]] || return 1

        profiles=$(static_ipv4_query nmcli -t --escape no -f UUID,FILENAME connection show) || return 1
        while IFS=: read -r key file; do
            [[ "$key" == "$uuid" ]] || continue
            case "$file" in
                /etc/NetworkManager/system-connections/*)
                    keyfile_has_ipv4 "$file" "$uuid" "$cidr"
                    return "$?"
                    ;;
                /run/NetworkManager/system-connections/netplan-*.nmconnection)
                    file="${file##*/netplan-}"
                    file=$(netplan_profile_id "${file%.nmconnection}" "$uuid")
                    netplan_has_ipv4 "$file" "$cidr" "$uuid"
                    return "$?"
                    ;;
            esac
        done <<< "$profiles"
        return 1
    fi

    status=$(static_ipv4_query networkctl --no-pager status "$iface") || return 1
    while read -r key file; do
        if [[ "$key $file" =~ ^Network\ File:\ /run/systemd/network/10-netplan-(.+)[.]network$ ]]; then
            netplan_has_ipv4 "${BASH_REMATCH[1]}" "$cidr"
            return "$?"
        fi
    done <<< "$status"
    return 1
}

lan_ipv4_condition() {
    local iface="$1" address="$2" addresses cidr flags
    if addresses=$(static_ipv4_query ip -4 -o addr show dev "$iface" scope global); then
        while read -r _ _ _ cidr flags; do
            [[ "${cidr%/*}" == "$address" && "$cidr" == */* ]] || continue
            if [[ " $flags " == *" dynamic "* ]]; then
                printf 'dynamic'
                return 0
            fi
            if has_persistent_ipv4 "$iface" "$cidr"; then
                printf 'static'
                return 0
            fi
            break
        done <<< "$addresses"
    fi
    printf 'unverified'
}

check_static_lan() {
    case "$(lan_ipv4_condition "$1" "$2")" in
        static) return 0 ;;
        dynamic)
            log "ERROR: [1/2] LAN $1: $2 uses DHCP"
            log "ERROR: [2/2] configure a static LAN IPv4 -abort"
            ;;
        *)
            log "ERROR: [1/2] LAN $1: $2"
            log "ERROR: [2/2] cannot verify persistent static IPv4 -abort"
            ;;
    esac
    exit 1
}
describe_lan_ipv4() {
    local cidr
    while read -r cidr; do
        printf '      %s (%s)\n' "$cidr" \
            "$(lan_ipv4_condition "$1" "${cidr%/*}")"
    done < <(ip -4 -o addr show dev "$1" scope global | awk '{print $4}')
}

check_requirements() {
    local network_command
    for network_command in ip timeout awk python3 netplan networkctl systemctl; do
        command -v "$network_command" >/dev/null 2>&1 \
            || abort "network command '$network_command' missing -abort"
    done
    check_wired_interfaces || exit 1
    check_ipv4_interfaces
    case "$(systemctl show -p LoadState --value systemd-networkd.service)" in
        loaded|masked) ;;
        *) abort "systemd-networkd unavailable -abort" ;;
    esac
    if systemctl is-active --quiet NetworkManager.service; then
        command -v nmcli >/dev/null 2>&1 \
            || abort "nmcli unavailable for network transition -abort"
    fi
    is_interfaces
    ip -4 -o addr show dev "$lan_iface" scope global \
        | awk '$4 != "" {found=1} END {exit !found}' \
        || abort "LAN has no global IPv4 -abort"
    if ! check_internet; then
        err "no internet connection -abort"
        exit 1
    fi
}

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock") || {
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
    exit 1
}
failure_message="cannot open the installer lock"
exec 200>"$script_lock"
if ! flock -n 200; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: script $(basename "$0") is already running -abort" >&2
    exit 1
fi

# The log lives in this script's own directory, not inside $gp_path: that
# folder is deleted and re-downloaded during the run, and again at the end,
# so a log kept there would not survive. Emptied at the start of every run,
# so what it holds is always the last install attempt and nothing else.
failure_message="cannot find the installer log directory"
log_file="$(dirname "$(realpath "$0")")/gpsetup.log" || { failure_status=$?; report_failure; exit "$failure_status"; }
{ > "$log_file"; } 2>/dev/null || true
log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then echo "$msg" >&2; else echo "$msg"; fi
}

info() { log "INFO: $*"; }
warn() { log "WARNING: $*"; }
err() { log "ERROR: $*"; }
abort() { err "$*"; exit 1; }

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

acl_root=/etc/acl
gateproxy_env="/etc/gateproxy/gateproxy.env"
scr_root=/etc/scr

# validation - one variable per thing validated; use directly with =~
UH_IPV4='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$'
UH_NETMASK='^(0\.0\.0\.0|128\.0\.0\.0|192\.0\.0\.0|224\.0\.0\.0|240\.0\.0\.0|248\.0\.0\.0|252\.0\.0\.0|254\.0\.0\.0|255\.0\.0\.0|255\.128\.0\.0|255\.192\.0\.0|255\.224\.0\.0|255\.240\.0\.0|255\.248\.0\.0|255\.252\.0\.0|255\.254\.0\.0|255\.255\.0\.0|255\.255\.128\.0|255\.255\.192\.0|255\.255\.224\.0|255\.255\.240\.0|255\.255\.248\.0|255\.255\.252\.0|255\.255\.254\.0|255\.255\.255\.0|255\.255\.255\.128|255\.255\.255\.192|255\.255\.255\.224|255\.255\.255\.240|255\.255\.255\.248|255\.255\.255\.252|255\.255\.255\.254|255\.255\.255\.255)$'
UH_UINT='^(0|[1-9][0-9]*)$'
UH_PREFIX='0.0.0.0:0 128.0.0.0:1 192.0.0.0:2 224.0.0.0:3 240.0.0.0:4 248.0.0.0:5 252.0.0.0:6 254.0.0.0:7 255.0.0.0:8 255.128.0.0:9 255.192.0.0:10 255.224.0.0:11 255.240.0.0:12 255.248.0.0:13 255.252.0.0:14 255.254.0.0:15 255.255.0.0:16 255.255.128.0:17 255.255.192.0:18 255.255.224.0:19 255.255.240.0:20 255.255.248.0:21 255.255.252.0:22 255.255.254.0:23 255.255.255.0:24 255.255.255.128:25 255.255.255.192:26 255.255.255.224:27 255.255.255.240:28 255.255.255.248:29 255.255.255.252:30 255.255.255.254:31 255.255.255.255:32'

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# ACL PREPARATION
# Canonical block -- copied byte for byte into every script that creates a
# directory or a list under /etc/acl. Prepare /etc/acl first, then only the
# subdirectory and the lists this script needs. Never recursive.
# Usage: acl_prepare <dir> <dir_mode> <file_mode> [file ...]
acl_prepare() {
    local acl_dir="$1" dir_mode="$2" file_mode="$3" acl_file
    shift 3

    # mkdir without -p fails when the directory already exists, so a success
    # means this run created it and no concurrent run did.
    if mkdir -m "$dir_mode" -- "$acl_dir" 2>/dev/null; then
        if ! chown root:root -- "$acl_dir"; then
            log "ERROR: cannot set owner of $acl_dir -abort"
            exit 1
        fi
        log "WARNING: created ACL directory $acl_dir -alert"
    elif [ -d "$acl_dir" ] && [ ! -L "$acl_dir" ]; then
        acl_fix_perms "$acl_dir" "$dir_mode"
    else
        log "ERROR: $acl_dir is not a regular directory -abort"
        exit 1
    fi

    for acl_file in "$@"; do
        # Checked before the redirection: noclobber only protects regular
        # files, and opening a FIFO for writing blocks until a reader shows up.
        if [ -L "$acl_file" ] || { [ -e "$acl_file" ] && [ ! -f "$acl_file" ]; }; then
            log "ERROR: $(basename "$acl_file") is not a regular file -abort"
            exit 1
        fi
        # noclobber makes the redirection fail when the file already exists,
        # and umask 077 keeps the new file closed until chmod sets its mode.
        if (set -C; umask 077; : > "$acl_file") 2>/dev/null; then
            if ! { chmod "$file_mode" -- "$acl_file" \
                && chown root:root -- "$acl_file"; }; then
                log "ERROR: cannot set perms of $(basename "$acl_file") -abort"
                exit 1
            fi
            log "WARNING: created empty $(basename "$acl_file") -alert"
        elif [ -f "$acl_file" ] && [ ! -L "$acl_file" ]; then
            acl_fix_perms "$acl_file" "$file_mode"
        else
            log "ERROR: $(basename "$acl_file") is not a regular file -abort"
            exit 1
        fi
    done
}

# Repairs mode and owner of an existing ACL object
acl_fix_perms() {
    local acl_path="$1" want_mode="$2" cur_mode cur_owner
    cur_mode=$(stat -c '%a' -- "$acl_path" 2>/dev/null) || {
        log "ERROR: cannot stat $acl_path -abort"; exit 1; }
    cur_owner=$(stat -c '%U:%G' -- "$acl_path" 2>/dev/null) || {
        log "ERROR: cannot stat $acl_path -abort"; exit 1; }
    [[ "$cur_mode" == "$want_mode" && "$cur_owner" == "root:root" ]] && return 0
    if ! { chmod "$want_mode" -- "$acl_path" \
        && chown root:root -- "$acl_path"; }; then
        log "ERROR: cannot fix $(basename "$acl_path") perms -abort"
        exit 1
    fi
    log "INFO: $(basename "$acl_path") perms fixed -fixed"
}

# Module folders are deleted at the end, so each log is copied while it exists.
dump_module_log() {
    local module_log="$1"
    local module_name="$2"
    if [ -f "$module_log" ]; then
        cat "$module_log" >> "$log_file" 2>/dev/null || true
    else
        warn "$module_name log not found at $module_log -alert"
    fi
}
report_failure() {
    local failure_text="$failure_message"
    if (( ${#failure_text} <= 46 )); then
        failure_text+=" -abort"
    fi
    if declare -F err >/dev/null; then
        err "$failure_text"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: $failure_text" >&2
    fi
}

failure_message="cannot initialize Gateproxy"
trap 'report_failure' ERR

log "INFO: gpsetup start..."

# conflicting packages
check_conflicts() {
    local role="$1"; shift
    local found=() dep_pkg
    for dep_pkg in "$@"; do
        if dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null | grep -q "ok installed"; then
            found+=("$dep_pkg")
        fi
    done
    if [ "${#found[@]}" -gt 0 ]; then
        for dep_pkg in "${found[@]}"; do
            warn "conflicting $role: $dep_pkg -alert"
        done
        err "remove them with apt purge -abort"
        exit 1
    fi
}

# Unbound needs port 53 on 127.0.0.1 and the LAN address. A DNS server bound
# to other addresses only, such as systemd-resolved, does not conflict.
# Usage: check_dns_port <lan_ip>
check_dns_port() {
    local dns_listeners
    dns_listeners=$(ss -H -tulnp 'sport = :53') || abort "cannot check port 53 -abort"
    if awk -v lan="$1" '{address = $5; sub(/:53$/, "", address); sub(/%.*/, "", address)}
        (address == "0.0.0.0" || address == "*" || address == "127.0.0.1" || address == lan) && !/"unbound"/ {found=1}
        END {exit !found}' <<< "$dns_listeners"; then
        err "[1/2] port 53 in use by another DNS server"
        abort "[2/2] stop that service before installing -abort"
    fi
}

# overlapping packages
warn_overlap() {
    local feature="$1"; shift
    local dep_pkg
    for dep_pkg in "$@"; do
        if dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null | grep -q "ok installed"; then
            warn "$dep_pkg installed, keep its $feature disabled -alert"
        fi
    done
}

# port in use
check_port() {
    local proto="$1" port="$2" role="$3" port_listeners retry="${4:-false}"
    if ! port_listeners=$(python3 - "${proto,,}" "$port" <<'PY'
import subprocess
import sys

try:
    result = subprocess.run(
        ["ss", "-lnH", f"--{sys.argv[1]}", f"sport = :{sys.argv[2]}"],
        capture_output=True,
        text=True,
    )
except OSError:
    sys.exit(1)
if result.returncode != 0 or result.stderr.strip():
    sys.exit(1)
sys.stdout.write(result.stdout)
PY
    ); then
        err "[1/2] cannot check ${proto^^} port $port"
        err "[2/2] fix the ss query before installing -abort"
        exit 1
    fi
    if [ -n "$port_listeners" ]; then
        if [ "$retry" = true ]; then
            info "${proto^^} port $port in use; choose another -retry"
            return 1
        fi
        err "[1/2] ${proto^^} port $port in use by another $role"
        err "[2/2] stop that service before installing -abort"
        exit 1
    fi
}

# ACL download
get_acl() {
    local source_url="$1" target_file="$2" http_code
    http_code=$(curl -k -s -o /dev/null -w '%{http_code}' -I -L --connect-timeout 5 --max-time 15 --retry 1 "$source_url")
    case "$http_code" in
        2*|405) ;;
        000) log "TIMEOUT: $source_url"; return 1 ;;
        5*)  log "BUSY: $http_code $source_url"; return 1 ;;
        404|410)   log "BROKEN: $http_code $source_url"; return 1 ;;
        *)   log "HTTP_ERROR: $http_code $source_url"; return 1 ;;
    esac
    if ! wget -q --timeout=15 --tries=1 "$source_url" -O "$target_file"; then
        log "PARTIAL: $source_url"
        return 1
    fi
    log "SAVED: $(basename "$source_url")"
}

retry_cmd() {
    [ "$#" -ge 2 ] || return 2
    local retry_label="$1" retry_attempt retry_status
    shift
    for retry_attempt in 1 2 3; do
        if "$@"; then
            return 0
        else
            retry_status=$?
        fi
        [ "$retry_attempt" -lt 3 ] || return "$retry_status"
        if declare -F log >/dev/null; then
            log "INFO: $retry_label: retry $((retry_attempt + 1))/3" >&2
        else
            printf '%s INFO: %s: retry %s/3\n' \
                "$(date '+%Y-%m-%d %H:%M:%S')" "$retry_label" \
                "$((retry_attempt + 1))" >&2
        fi
        sleep 5
    done
}

download_url=""

# CRON_D
# Replace one task; retain other project tasks and serialize writers.
cron_d_set() (
    local match="$1" line="$2"
    local cron_file="/etc/cron.d/gateproxy"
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

log "INFO: Checking for conflicting pre-installed packages..."
failure_message="cannot check conflicting packages"
# ------------------------------------------------------------------------------
# PREFLIGHT CHECKS
# ------------------------------------------------------------------------------

check_conflicts "DNS server" bind9 pdns-recursor unbound
failure_message="cannot check conflicting packages"
check_conflicts "DHCP server" isc-dhcp-server kea-dhcp4-server udhcpd
failure_message="cannot check conflicting packages"
check_conflicts "proxy"       squid squid3 squid-openssl
failure_message="cannot check conflicting packages"
check_conflicts "web server"  apache2 nginx lighttpd caddy
failure_message="cannot check conflicting packages"
check_conflicts "PHP"         php libapache2-mod-php
failure_message="cannot check existing projects"
for project_dir in /etc/proxymon /etc/pydhcp /etc/smbstack /etc/uhm; do
    if [ -e "$project_dir" ] || [ -L "$project_dir" ]; then
        err "project already installed ($project_dir) -abort"
        exit 1
    fi
done
failure_message="cannot check conflicting packages"
check_conflicts "file server" samba
failure_message="cannot check conflicting packages"
check_conflicts "syslog"      syslog-ng
failure_message="cannot check conflicting packages"
check_conflicts "firewall"    firewalld fail2ban
failure_message="cannot check conflicting packages"
check_conflicts "IDS"         snort suricata evebox
failure_message="cannot check conflicting packages"
check_conflicts "web admin"   webmin ttyd
failure_message="cannot check conflicting packages"
check_conflicts "mail"        exim4
failure_message="cannot check the python3 dependency"
if ! dpkg -s python3 &>/dev/null; then
    err "'python3' is not installed -abort"
    exit 1
fi
failure_message="cannot check the required network port"
check_port udp 67 "DHCP server"
failure_message="cannot check port 53"
check_dns_port 127.0.0.1
failure_message="cannot check overlapping packages"
warn_overlap "dhcp" dnsmasq
if command -v ufw &>/dev/null && ufw status 2>/dev/null | grep -q "^Status: active"; then
    err "ufw active; disable it before Gateproxy -abort"
    exit 1
fi
info "No conflicting packages found: OK"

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
    err "no local user; create one with sudo access -abort"
    exit 1
fi
failure_message="cannot read the local user home directory"
local_home=$(getent passwd "$local_user" | cut -d: -f6) || { failure_status=$?; report_failure; exit "$failure_status"; }
if [ -z "$local_home" ] || [ ! -d "$local_home" ]; then
    err "no home directory for user $local_user -abort"
    exit 1
fi
info "Using local user: $local_user ($local_home)"

list_ifaces() {
    ip -br link show 2>/dev/null | awk '$1 != "lo" {sub(/@.*/, "", $1); printf "%s %s\n", $1, ($2 == "UP") ? "UP" : "DOWN"}'
}

# check wired interfaces
list_wired_ifaces() {
    local iface state
    while read -r iface state; do
        [ -d "/sys/class/net/$iface/wireless" ] && continue
        printf "%s %s\n" "$iface" "$state"
    done < <(list_ifaces)
}

check_wired_interfaces() {
    local iface state connected=0

    while read -r iface state; do
        info "wired interface: $iface=$state"
        [ "$state" = "UP" ] && connected=$((connected + 1))
    done < <(list_wired_ifaces)

    if [ "$connected" -lt 2 ]; then
        err "two connected wired interfaces are required -abort"
        return 1
    fi

    return 0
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
    local failure_message="cannot check internet access"
    local max_attempts="${1:-24}" attempt=1

    while (( attempt <= max_attempts )); do
        if getent hosts www.google.com >/dev/null 2>&1; then
            info "internet is available"
            return 0
        fi
        info "waiting for internet ($attempt/$max_attempts)"
        attempt=$((attempt + 1))
        failure_message="cannot wait before the next attempt"
        sleep 5
    done

    return 1
}

check_requirements

# CHECK SO & DESKTOP
# Check the operating system and desktop environment
log "INFO: Check System..."
# lsb_release (lsb-release package) is used below but the DEPENDENCIES block
# hasn't run yet at this point in the script -- ensure it exists here instead.
failure_message="cannot install lsb-release"
command -v lsb_release &>/dev/null || retry_cmd "install lsb-release" apt-get install -y lsb-release
# Get the current desktop environment in lowercase
failure_message="cannot read the desktop environment"
desktop_env=$(echo "${XDG_CURRENT_DESKTOP:-}" | tr '[:upper:]' '[:lower:]') || { failure_status=$?; report_failure; exit "$failure_status"; }
# Get the Ubuntu version number
failure_message="cannot read the Ubuntu version"
os_version=$(lsb_release -rs) || { failure_status=$?; report_failure; exit "$failure_status"; }
# Get the distribution ID
failure_message="cannot read the distribution name"
os_id=$(lsb_release -is | tr '[:upper:]' '[:lower:]') || { failure_status=$?; report_failure; exit "$failure_status"; }
info "Desktop: $desktop_env"
info "OS: $os_id $os_version"
if [ "$os_id" != "ubuntu" ]; then
    warn "unsupported OS $os_id, Ubuntu only -alert"
elif [ "$os_version" != "24.04" ] && [ "$os_version" != "26.04" ]; then
    warn "unsupported version $os_version -alert"
fi

log "INFO: Clearing apt package cache..."
apt-get clean &>/dev/null || true
rm -f /var/cache/apt/archives/*.deb 2>/dev/null || true

# PPA
# Enable the required Ubuntu repository components
file="/etc/apt/sources.list.d/ubuntu.sources"
required_components=("main" "restricted" "universe" "multiverse")
changed=0

if [ -f "$file" ]; then
    while IFS= read -r line; do
        if [[ "$line" =~ ^Components: ]]; then
            failure_message="cannot read Components from ubuntu.sources"
            read -ra found <<< "${line#Components: }"

            for required in "${required_components[@]}"; do
                if ! grep -qx "$required" <<< "$(printf '%s\n' "${found[@]}")"; then
                    info "Missing '$required' in: $line"
                    failure_message="cannot edit $(basename "$file")"
                    sed -i "s|^$line|Components: ${required_components[*]}|" "$file"
                    changed=1
                    break
                fi
            done
        fi
    done < <(grep "^Components:" "$file")

    if [[ $changed -eq 1 ]]; then
        log "INFO: Updating package list. Wait..."
        failure_message="cannot update APT package lists"
        retry_cmd "update package lists" apt update > /dev/null 2>&1 || { report_failure; exit 1; }
    else
        info "No changes made. No update needed"
    fi
else
    info "$(basename "$file") not found -skip"
fi

# ------------------------------------------------------------------------------
# PREPARATION
# ------------------------------------------------------------------------------

failure_message="cannot find the installer path"
script_path="$(realpath "$0")" || { failure_status=$?; report_failure; exit "$failure_status"; }
failure_message="cannot find the Gateproxy working directory"
gp_path=$(pwd)/gateproxy || { failure_status=$?; report_failure; exit "$failure_status"; }
failure_message="cannot create ACL directories"
mkdir -p "$acl_root" &>/dev/null
failure_message="cannot create Gateproxy scripts"
mkdir -p "$scr_root" &>/dev/null

# ------------------------------------------------------------------------------
# DEPENDENCIES
# ------------------------------------------------------------------------------

# PACKAGES
# Install the base system packages
log "INFO: Check Dependencies..."

pkgs='python3-yaml python3-requests curl wget software-properties-common apt-transport-https aptitude net-tools plocate git git-gui gitk gist expect tcl-expect libnotify-bin gcc make perl bzip2 7zip rar unrar unzip zip unace cabextract arj zlib1g-dev tzdata tar coreutils dconf-editor python-is-python3 iproute2 util-linux-extra iptables kmod procps psmisc grep sed findutils cron libc-bin diffutils passwd'
failure_message="cannot collect missing package names"
missing=$(for wanted_pkg in $pkgs; do [[ "$(dpkg-query -W -f='${Status}' "$wanted_pkg" 2>/dev/null)" == *"ok installed"* ]] || echo "$wanted_pkg"; done)
unavailable=""
for wanted_pkg in $missing; do
    apt-cache show "$wanted_pkg" &>/dev/null || unavailable+=" $wanted_pkg"
done

if [ -n "$unavailable" ]; then
    for unavailable_pkg in $unavailable; do
        warn "'$unavailable_pkg' is not available in APT -alert"
    done
    err "enable package repositories and retry -abort"
    exit 1
fi
if [ -n "$missing" ]; then
    log "INFO: Waiting for apt/dpkg to finish..."
    apt_wait=0
    apt_wait_limit=60
    while lslocks -rno PATH | grep -E '^/var/(lib/(dpkg/lock(-frontend)?|apt/lists/lock)|cache/apt/archives/lock)$' > /dev/null; do
        if [ "$apt_wait" -ge "$apt_wait_limit" ]; then
            err "apt/dpkg lock not released -abort"
            exit 1
        fi
        info "Waiting for apt/dpkg ($apt_wait/$apt_wait_limit)"
        failure_message="cannot wait before the next attempt"
        sleep 5
        apt_wait=$((apt_wait + 1))
    done
    failure_message="cannot remove APT package lists"
    find /var/lib/apt/lists -mindepth 1 ! -path /var/lib/apt/lists/lock -delete
    failure_message="cannot configure pending DPKG packages"
    dpkg --configure -a
    failure_message="cannot update APT package lists"
    retry_cmd "update package lists" apt-get -qq update
    failure_message="cannot install packages with apt-get"
    retry_cmd "install packages" apt-get -y install $missing || { report_failure; exit 1; }
fi

# ------------------------------------------------------------------------------
# CONFIG
# ------------------------------------------------------------------------------

# time
failure_message="cannot purge conflicting time packages"
apt purge -y ntp ntpdate ntpsec chrony &>/dev/null || true
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y --reinstall systemd-timesyncd &>/dev/null || { report_failure; exit 1; }
hwclock -w &>/dev/null || warn "cannot write system time to the RTC -alert"
failure_message="cannot enable systemd-timesyncd"
systemctl enable --now systemd-timesyncd &>/dev/null || warn "systemd-timesyncd failed to start -alert"
timedatectl set-ntp true &>/dev/null || warn "timedatectl set-ntp failed -alert"
if ntp_synchronized=$(timedatectl show --property=NTPSynchronized --value 2>>"$log_file"); then
    if [ "$ntp_synchronized" != yes ]; then
        warn "system clock is not synchronized -alert"
    fi
else
    warn "cannot read NTP synchronization state -alert"
fi
# Performance Co-Pilot (PCP)
for pcp_service in pmcd pmproxy pmlogger; do
    if ! pcp_load_state=$(systemctl show "${pcp_service}.service" --property=LoadState --value 2>>"$log_file"); then
        warn "cannot check $pcp_service.service -alert"
        continue
    fi
    [ "$pcp_load_state" = not-found ] && continue
    systemctl disable --now "${pcp_service}.service" >>"$log_file" 2>&1 \
        || warn "cannot disable $pcp_service.service -alert"
done
# install | remove
(
    apt() { LC_ALL=C command apt "$@" >>"$log_file" 2>&1; }
    apt-file() { LC_ALL=C command apt-file "$@" >>"$log_file" 2>&1; }
    log "INFO: Installing apt-file..."
    failure_message="cannot install apt-file"
    retry_cmd "install packages" apt -qq install -y apt-file || { report_failure; exit 1; }
    log "INFO: Updating apt-file package index..."
    failure_message="cannot update the apt-file package index"
    retry_cmd "update package index" apt-file update || { report_failure; exit 1; }
)
apt -qq remove -y zsys &>/dev/null || true
ubuntu-drivers autoinstall &>/dev/null || true
# configure
pro config set apt_news=false || true
failure_message="cannot find a disk device"
disk_path=$(lsblk -dno NAME,TYPE | awk '$2=="disk"{print "/dev/"$1; exit}') || { failure_status=$?; report_failure; exit "$failure_status"; }
[ -n "$disk_path" ] && hdparm -W "$disk_path" &>/dev/null || true
failure_message="cannot set the loopback address to 127.0.0.1"
ifconfig lo 127.0.0.1
#systemctl disable avahi-daemon cups-browser &> /dev/null # optional
cp /etc/apt/sources.list{,.bak} &>/dev/null || true

# CLEAN | UPDATE | FIX
upgrade() {
    local failure_message="cannot update system packages"
    log "INFO: Update and Clean. Wait..."
    failure_message="cannot update the package list"
    retry_cmd "update package lists" apt update || { report_failure; exit 1; }
    failure_message="cannot upgrade system packages"
    retry_cmd "update packages" apt upgrade -y || { report_failure; exit 1; }
    failure_message="cannot remove unused packages"
    retry_cmd "remove unused packages" apt autoremove --purge -y || { report_failure; exit 1; }
    failure_message="cannot upgrade system packages"
    retry_cmd "update packages" aptitude safe-upgrade -y || { report_failure; exit 1; }
    failure_message="cannot configure pending DPKG packages"
    dpkg --configure -a
    failure_message="cannot install packages with apt"
    retry_cmd "install packages" apt install -f -y || { report_failure; exit 1; }
    failure_message="cannot reload systemd configuration"
    systemctl daemon-reload
    failure_message="cannot write pending data to disk"
    sync
    failure_message="cannot update the file search database"
    updatedb
    failure_message="cannot update the desktop application index"
    command -v update-desktop-database &>/dev/null && update-desktop-database
    true
}

failure_message="cannot update system packages"
upgrade

# GATEPROXY GIT
# Download the Gateproxy project files
echo ""
[ -d "$gp_path" ] && rm -rf "$gp_path"
download_url="https://raw.githubusercontent.com/maravento/vault/master/scripts/python/gitfolder.py"
failure_message="cannot download $(basename "${download_url%%\?*}")"
retry_cmd "download gitfolder.py" wget -qO gitfolder.py --timeout=15 --tries=1 "$download_url" || { report_failure; exit 1; }
log "SAVED: gitfolder.py"
download_url=""
failure_message="cannot set permissions on gitfolder.py"
chmod +x gitfolder.py
failure_message="cannot download the Gateproxy repository"
retry_cmd "download project sources" python3 gitfolder.py https://github.com/maravento/vault/gateproxy || { report_failure; exit 1; }

# IDENTITY
# Writes this host name, user and home into the reference config files
echo ""
failure_message="cannot set the server hostname"
hostnamectl set-hostname "$HOSTNAME"
failure_message="cannot edit Gateproxy config files"
find "$gp_path/conf" -type f -print0 | xargs -0 -I "{}" sed -i "s:gateproxy:$HOSTNAME:g" "{}"
# changing name user account in config files
find "$gp_path/conf" -type f -print0 | xargs -0 -I "{}" sed -i "s:your_user:$local_user:g" "{}"
# changing user home path in config files
find "$gp_path/conf" -type f -print0 | xargs -0 -I "{}" sed -i "s:your_home:$local_home:g" "{}"

failure_message="cannot apply the selected interface names"
find "$gp_path/conf" "$gp_path/scr" -type f -print0 | xargs -0 -I "{}" sed -i "s:eth0:$wan_iface:g; s:eth1:$lan_iface:g" "{}"

# START
# Display the installation introduction and system requirements
echo ""
echo "==== Welcome to GateProxy ===="
echo ""
echo "    Minimum Requirements:"
echo "    CPU:      4+ cores (>= 3.0 GHz)"
echo "    NIC:      2 (WAN & LAN)"
echo "    RAM:      4 GB cache_mem (12+ GB RAM recommended)"
echo "    Storage:  100000 MB rock cache plus system and service files"
echo "    OS:       Ubuntu 24.04/26.04 LTS"
echo ""
echo "    For a clean system only. GateProxy replaces system files"
echo "    (Apache, PHP, Squid, logrotate) without asking again."
echo "    Press ENTER to continue or CTRL+C to abort"
echo ""
failure_message="cannot read the continue confirmation"
read -r enter_answer
echo ""
while true; do
    failure_message="cannot read the server IP answer"
    read -r -p "Do you want to change? Server IP 192.168.0.10? (y/n): " change_ip
    case "$change_ip" in
        [Yy]*)
            while true; do
                failure_message="cannot read the server IP answer"
                read -r -p "Enter IP (e.g. 192.168.0.10): " input_ip
                if [ -z "$input_ip" ]; then
                    server_ip="192.168.0.10"
                    info "Using default IP $server_ip"
                    break
                fi
                new_server_ip=$(printf '%s' "$input_ip" | { [[ "$input_ip" =~ $UH_IPV4 ]] && cat || true; })
                if [ -z "$new_server_ip" ]; then
                    info "invalid IPv4 address -retry"
                    continue
                fi
                # 192.168.137.0/24 is reserved by iptables.sh for the Windows ICS block
                # rule (see "Block Windows ICS network range"); a server IP in that
                # range would have its own LAN traffic dropped by that rule.
                if [[ "$new_server_ip" == 192.168.137.* ]]; then
                    info "$new_server_ip is in ICS range 192.168.137.0/24 -retry"
                    continue
                fi
                server_ip="$new_server_ip"

                find "$gp_path/conf" -type f -print0 | while IFS= read -r -d '' file; do
                    failure_message="cannot edit $(basename "$file")"
                    sed -i "s:192.168.0.10:$new_server_ip:g" "$file" || exit $?
                done

                info "You have entered IP $server_ip :OK"
                break
            done
            break
            ;;
        [Nn]*|"")
            server_ip="192.168.0.10"
            info "Default IP: $server_ip"
            break
            ;;
        *)
            info "answer y or n -retry"
            ;;
    esac
done
failure_message="cannot check port 53"
check_dns_port "$server_ip"

# PARAMETERS
# Collect and validate the server configuration parameters
is_ask() {
    local failure_message="cannot read server configuration answers"
    inquiry="$1"
    retry_message="$2"
    ask_function="$3"
    while true; do
        failure_message="cannot read the configuration answer"
        read -r -p "$inquiry: " answer
        case "$answer" in
        [Yy]*)
            # execute command yes
            while true; do
                if $ask_function; then
                    break
                else
                    info "$retry_message"
                fi
            done
            break
            ;;
        [Nn]*|"")
            # execute command no (default on empty ENTER)
            info "$inquiry: NO"
            break
            ;;
        *)
            echo
            info "answer y or n -retry"
            ;;
        esac
    done
}

# netmask
server_mask="255.255.255.0"
mask_prefix="24"

# netmask -- CIDR prefix (mask_prefix) is derived from this, not asked
# separately, so the two can never contradict each other.
is_mask1() {
    local failure_message="cannot complete is mask1"
    failure_message="cannot read the network mask answer"
    read -r -p "Enter Netmask (e.g. 255.255.255.0): " mask_answer
    if [ -z "$mask_answer" ]; then
        server_mask="255.255.255.0"
        info "Using default Netmask $server_mask"
    else
        server_mask=$(printf '%s' "$mask_answer" | { [[ "$mask_answer" =~ $UH_NETMASK ]] && cat || true; })
        if [ -z "$server_mask" ]; then
            server_mask="255.255.255.0"
            return 1
        fi
        info "You have entered Netmask $mask_answer :OK"
    fi
    if [[ " $UH_PREFIX " =~ [[:space:]]${server_mask//./\\.}:([0-9]+)[[:space:]] ]]; then
        mask_prefix="${BASH_REMATCH[1]}"
    else
        warn "mask '$server_mask' invalid; /24 -fallback"
        mask_prefix=24
    fi
    find "$gp_path/conf" -type f -print0 | xargs -0 -I "{}" sed -i "s:/24:/$mask_prefix:g" "{}"
    info "Subnet-Mask derived from Netmask: /$mask_prefix"
    return 0
}

# dns primary
is_dns1() {
    local failure_message="cannot complete is dns1"
    failure_message="cannot read the primary DNS answer"
    read -r -p "Enter DNS1 (e.g. 1.1.1.2): " dns1_answer
    if [ -z "$dns1_answer" ]; then
        dns_primary="1.1.1.2"
        info "Using default DNS1 $dns_primary"
        return 0
    fi
    dns_primary=$(printf '%s' "$dns1_answer" | { [[ "$dns1_answer" =~ $UH_IPV4 ]] && cat || true; })
    if [ "$dns_primary" ]; then
        info "You have entered DNS1 $dns1_answer :OK"
        return 0
    else
        return 1
    fi
}

# dns secondary
is_dns2() {
    local failure_message="cannot complete is dns2"
    failure_message="cannot read the secondary DNS answer"
    read -r -p "Enter DNS2 (e.g. 1.0.0.2): " dns2_answer
    if [ -z "$dns2_answer" ]; then
        dns_secondary="1.0.0.2"
        info "Using default DNS2 $dns_secondary"
        return 0
    fi
    dns_secondary=$(printf '%s' "$dns2_answer" | { [[ "$dns2_answer" =~ $UH_IPV4 ]] && cat || true; })
    if [ "$dns_secondary" ]; then
        info "You have entered DNS2 $dns2_answer :OK"
        return 0
    else
        return 1
    fi
}

# squid ports
is_port() {
    local proxy_answer intercept_answer
    read -r -p "Enter Squid proxy port [3128]: " proxy_answer
    proxy_answer="${proxy_answer:-3128}"
    read -r -p "Enter Squid intercept port [3129]: " intercept_answer
    intercept_answer="${intercept_answer:-3129}"
    local port_answer
    local -A reserved_ports=(
        [53]="DNS" [67]="DHCP" [68]="DHCP"
        [80]="Apache" [443]="Apache" [3092]="SMBStack"
        [18770]="Proxymon" [18771]="Proxymon" [18800]="WPAD"
    )
    for port_answer in "$proxy_answer" "$intercept_answer"; do
        if ! [[ "$port_answer" =~ $UH_UINT ]] || [ "${#port_answer}" -gt 5 ] || [ "$port_answer" -lt 1 ] || [ "$port_answer" -gt 65535 ]; then
            return 1
        fi
    done
    if [[ "$proxy_answer" == "$intercept_answer" ]]; then
        return 1
    fi
    if [[ "$proxy_answer" == 3129 ]]; then
        info "Port 3129 reserved for Squid intercept -retry"
        return 1
    fi
    for port_answer in "$proxy_answer" "$intercept_answer"; do
        if [[ -n "${reserved_ports[$port_answer]:-}" ]]; then
            info "Port $port_answer reserved for ${reserved_ports[$port_answer]} -retry"
            return 1
        fi
        check_port tcp "$port_answer" Squid true || return 1
    done
    squid_port="$proxy_answer"
    squid_intercept_port="$intercept_answer"
    info "Squid proxy port: $squid_port"
    info "Squid intercept port: $squid_intercept_port"
}

apply_squid_ports() {
    find "$gp_path/conf" "$gp_path/scr" -type f -print0 | xargs -0 -I "{}" sed -i \
        -e 's:3128:__GATEPROXY_SQUID_PROXY_PORT__:g' \
        -e 's:3129:__GATEPROXY_SQUID_INTERCEPT_PORT__:g' \
        -e "s:__GATEPROXY_SQUID_PROXY_PORT__:$squid_port:g" \
        -e "s:__GATEPROXY_SQUID_INTERCEPT_PORT__:$squid_intercept_port:g" "{}"
}

dns_primary=1.1.1.2
dns_secondary=1.0.0.2
squid_port=3128
squid_intercept_port=3129

echo ""
while true; do
    failure_message="cannot read the proxy port answer"
    read -r -p "Server settings:
Mask 255.255.255.0 (CIDR auto), DNS 1.1.1.2 1.0.0.2
Squid proxy port 3128, Squid intercept port 3129
    Do you want to change? (y/n)" answer
    case "$answer" in
    [Yy]*)
        # execute command yes
        failure_message="cannot read server configuration answers"
        is_ask "Do you want to change? Mask 255.255.255.0? (y/n)" "invalid netmask -retry" is_mask1
        failure_message="cannot read server configuration answers"
        is_ask "Do you want to change? DNS1 1.1.1.2? (y/n)" "invalid DNS1 -retry" is_dns1
        failure_message="cannot read server configuration answers"
        is_ask "Do you want to change? DNS2 1.0.0.2? (y/n)" "invalid DNS2 -retry" is_dns2
        failure_message="cannot read server configuration answers"
        is_ask "Change Squid ports [3128/3129]? (y/n) [n]" "Invalid Squid ports: use distinct ports 1-65535 -retry" is_port
        break
        ;;
    [Nn]*|"")
        # execute command no (default on empty ENTER)
        info "Server settings: keep defaults"
        break
        ;;
    *)
        echo
        info "answer y or n -retry"
        ;;
    esac
done

check_port tcp "$squid_port" Squid
check_port tcp "$squid_intercept_port" Squid

# FAIL2BAN ALERTS
# Keep a valid ntfy topic from an existing gateproxy.env; otherwise ask
alert_topic=""
if [ -f "$gateproxy_env" ]; then
    failure_message="cannot read gateproxy.env"
    alert_topic=$(sed -n 's/^NTFY_TOPIC=\([A-Za-z0-9_-]\{1,64\}\)$/\1/p' "$gateproxy_env" | tail -n 1)
fi
echo ""
while [ -z "$alert_topic" ]; do
    failure_message="cannot read the ntfy alerts answer"
    read -r -p "Do you want Fail2ban ban alerts on your phone?
Sends the jail name and the banned IP to ntfy.sh, an external service (y/n) [n] " answer
    case "$answer" in
    [Yy]*)
        failure_message="cannot generate the ntfy topic"
        alert_topic="gateproxy-alert-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
        info "Fail2ban ntfy alerts: YES"
        ;;
    [Nn]*|"")
        info "Fail2ban ntfy alerts: NO"
        break
        ;;
    *)
        echo
        info "answer y or n -retry"
        ;;
    esac
done

failure_message="cannot apply Squid ports"
apply_squid_ports

failure_message="cannot calculate the server subnet"
# Subnet = each octet of the IP AND the same octet of the mask
server_subnet=""
if [[ "$server_ip" =~ $UH_IPV4 && "$server_mask" =~ $UH_NETMASK ]]; then
    IFS=. read -r -a server_octets <<< "$server_ip"
    IFS=. read -r -a mask_octets <<< "$server_mask"
    server_subnet="$((server_octets[0] & mask_octets[0])).$((server_octets[1] & mask_octets[1]))"
    server_subnet+=".$((server_octets[2] & mask_octets[2])).$((server_octets[3] & mask_octets[3]))"
fi
[ -n "$server_subnet" ] || { failure_status=1; report_failure; exit "$failure_status"; }
info "Localnet: $server_subnet (from Server IP and Netmask)"

if [ "$server_subnet" != "192.168.0.0" ]; then
    find "$gp_path/conf" -type f -print0 | xargs -0 -I "{}" sed -i "s:192.168.0.0:$server_subnet:g" "{}"
fi

apply_gateproxy_network() (
    local network_file=/etc/netplan/00-networkd.yaml
    local cloud_file=/etc/cloud/cloud.cfg.d/99-disable-network-config.cfg
    local file unit state attempt=0 ready=false committed=false
    local network_written=false cloud_written=false cloud_existed=false
    local services_changed=false
    local nm_snapshot="" connection
    local -a nm_connections=()
    local -a original_files=() moved_files=()
    local -a units=(NetworkManager.service systemd-networkd.service
        NetworkManager-dispatcher.service NetworkManager-wait-online.service
        systemd-networkd.socket systemd-networkd-wait-online.service)
    local -A unit_enabled=() unit_active=()

    network_error() {
        err "$* -abort"
        exit 1
    }

    restore_network_activity() {
        local restore_unit restore_ok=0
        for restore_unit in "${units[@]}"; do
            [ "${unit_enabled[$restore_unit]}" != not-found ] || continue
            if [ "${unit_active[$restore_unit]}" = true ]; then
                systemctl start "$restore_unit" || restore_ok=1
            else
                systemctl stop "$restore_unit" || restore_ok=1
            fi
        done
        return "$restore_ok"
    }

    restore_network() {
        local restore_unit mode restore_ok=0
        if "$network_written"; then
            rm -f -- "$network_file" || restore_ok=1
        fi
        for file in "${moved_files[@]}"; do
            mv -f -- "${file}.bak" "$file" || restore_ok=1
        done
        if "$cloud_written"; then
            if "$cloud_existed"; then
                cp -p -- "${cloud_file}.bak" "$cloud_file" || restore_ok=1
            else
                rm -f -- "$cloud_file" || restore_ok=1
            fi
        fi
        if "$services_changed"; then
            for restore_unit in NetworkManager.service systemd-networkd.service; do
                [ "${unit_enabled[$restore_unit]}" != not-found ] || continue
                systemctl unmask "$restore_unit" || restore_ok=1
                systemctl unmask --runtime "$restore_unit" || restore_ok=1
            done
            restore_network_activity || restore_ok=1
            netplan apply 2>&1 | tee -a "$log_file" || restore_ok=1
            restore_network_activity || restore_ok=1
            for connection in "${nm_connections[@]}"; do
                nmcli connection up uuid "$connection" || restore_ok=1
            done
            # Restore main units first; their Also= units follow afterwards.
            for restore_unit in "${units[@]}"; do
                mode="${unit_enabled[$restore_unit]}"
                case "$mode" in
                    enabled) systemctl enable "$restore_unit" || restore_ok=1 ;;
                    enabled-runtime)
                        systemctl disable "$restore_unit" || restore_ok=1
                        systemctl enable --runtime "$restore_unit" || restore_ok=1
                        ;;
                    disabled|indirect) systemctl disable "$restore_unit" || restore_ok=1 ;;
                    masked) systemctl mask "$restore_unit" || restore_ok=1 ;;
                    masked-runtime)
                        systemctl mask --runtime "$restore_unit" || restore_ok=1
                        ;;
                esac
            done
        else
            netplan generate 2>&1 | tee -a "$log_file" || restore_ok=1
        fi
        if [ "$restore_ok" -eq 0 ]; then
            info "previous network configuration restored -fixed"
        else
            err "network restore failed; check Netplan/services -abort"
        fi
    }

    [ ! -L "$network_file" ] && [ ! -L "$cloud_file" ] \
        || network_error "network configuration is a symbolic link"
    [ ! -e "$cloud_file" ] || [ -f "$cloud_file" ] \
        || network_error "cloud network configuration is not a file"
    for unit in "${units[@]}"; do
        state=$(systemctl is-enabled "$unit" 2>/dev/null) || true
        unit_enabled[$unit]="${state:-not-found}"
        if systemctl is-active --quiet "$unit"; then
            unit_active[$unit]=true
        else
            unit_active[$unit]=false
        fi
    done
    if "${unit_active[NetworkManager.service]}"; then
        nm_snapshot=$(nmcli -t -f UUID connection show --active) \
            || network_error "cannot read NetworkManager connections"
        if [ -n "$nm_snapshot" ]; then
            mapfile -t nm_connections <<< "$nm_snapshot"
        fi
    fi
    mapfile -d '' -t original_files < <(
        find /etc/netplan -maxdepth 1 -type f -name '*.yaml' -print0)
    trap 'if ! "$committed"; then restore_network; fi' EXIT
    for file in "${original_files[@]}"; do
        mv -f -- "$file" "${file}.bak" \
            || network_error "cannot preserve $(basename "$file")"
        moved_files+=("$file")
    done
    if [ -f "$cloud_file" ]; then
        cp -p -- "$cloud_file" "${cloud_file}.bak" \
            || network_error "cannot preserve cloud network configuration"
        cloud_existed=true
    fi
    mkdir -p /etc/cloud/cloud.cfg.d \
        || network_error "cannot prepare cloud network configuration"
    cloud_written=true
    echo 'network: {config: disabled}' > "$cloud_file" \
        || network_error "cannot disable cloud network configuration"
    network_written=true
    install -m 600 -o root -g root \
        "$gp_path/conf/netplan/00-networkd.yaml" "$network_file" \
        || network_error "cannot write Netplan configuration"
    netplan generate 2>&1 | tee -a "$log_file" || network_error "netplan generate failed"

    services_changed=true
    if [ "${unit_enabled[NetworkManager.service]}" != not-found ]; then
        systemctl stop NetworkManager.service \
            || network_error "cannot stop NetworkManager"
        case "${unit_enabled[NetworkManager.service]}" in
            masked|masked-runtime) ;;
            *) systemctl disable NetworkManager.service \
                || network_error "cannot disable NetworkManager" ;;
        esac
    fi
    if systemctl is-active --quiet NetworkManager.service; then
        network_error "NetworkManager is still active"
    fi
    systemctl unmask systemd-networkd.service \
        || network_error "cannot unmask systemd-networkd"
    systemctl unmask --runtime systemd-networkd.service \
        || network_error "cannot unmask runtime systemd-networkd"
    systemctl enable systemd-networkd.service \
        || network_error "cannot enable systemd-networkd"
    systemctl start systemd-networkd.service \
        || network_error "cannot start systemd-networkd"
    netplan apply 2>&1 | tee -a "$log_file" || network_error "netplan apply failed"

    log "INFO: Waiting for $lan_iface at $server_ip..."
    while [ "$attempt" -lt 30 ]; do
        if ip -4 -o addr show dev "$lan_iface" scope global \
            | awk -v expected="$server_ip/$mask_prefix" \
                '$4 == expected {found=1} END {exit !found}' \
            && ip -4 -o addr show dev "$wan_iface" scope global \
                | awk '$4 != "" {found=1} END {exit !found}'; then
            ready=true
            break
        fi
        sleep 2
        attempt=$((attempt + 1))
    done
    if ! "$ready"; then
        err "[1/2] WAN $wan_iface; LAN $lan_iface"
        network_error "[2/2] IPv4 setup incomplete; check Netplan"
    fi
    validate_network_interfaces after
    check_static_lan "$lan_iface" "$server_ip"
    check_internet || network_error "no internet connection"
    systemctl is-active --quiet systemd-networkd.service \
        || network_error "systemd-networkd is not active"
    if systemctl is-active --quiet NetworkManager.service; then
        network_error "NetworkManager is still active"
    fi
    committed=true
)

validate_network_interfaces() {
    local phase="${1:-before}" iface state
    [ "$wan_iface" != "$lan_iface" ] || abort "WAN and LAN must differ -abort"
    for iface in "$wan_iface" "$lan_iface"; do
        [ ! -d "/sys/class/net/$iface/wireless" ] || abort "wired interfaces are required -abort"
        state=$(ip -br link show "$iface" 2>/dev/null | awk '{print $2}')
        [ "$state" = UP ] || abort "interface '$iface' is not UP -abort"
    done
    ip -4 -o addr show dev "$wan_iface" scope global 2>/dev/null \
        | awk '$4 != "" {found=1} END {exit !found}' \
        || abort "WAN has no global IPv4 -abort"
    if [ "$phase" = after ]; then
        ip -4 -o addr show dev "$lan_iface" scope global 2>/dev/null \
            | awk -v expected="$server_ip/$mask_prefix" '$4 == expected {found=1} END {exit !found}' \
            || abort "LAN IPv4 or prefix differs from configuration -abort"
    fi
}

write_gateproxy_env() {
    local config_dir config_tmp
    config_dir="$(dirname "$gateproxy_env")"
    [ ! -L "$config_dir" ] || abort "gateproxy config folder is a symbolic link -abort"
    [ ! -L "$gateproxy_env" ] || abort "gateproxy.env is a symbolic link -abort"
    if [ -e "$gateproxy_env" ] && [ ! -f "$gateproxy_env" ]; then
        abort "gateproxy.env is not a regular file -abort"
    fi
    install -d -m 750 -o root -g root "$config_dir"
    if [ -f "$gateproxy_env" ]; then
        cp -f "$gateproxy_env" "${gateproxy_env}.bak"
    fi
    config_tmp=$(mktemp "$config_dir/gateproxy.env.XXXXXX")
    if ! cat > "$config_tmp" <<ENV
# =============================================================================
# Gateproxy
# /etc/gateproxy/gateproxy.env
# =============================================================================

# Network
WAN_IFACE=$wan_iface

# Backup
BACKUP_DIR=/etc/bak/gateproxy

# Fail2ban alerts
NTFY_TOPIC=$alert_topic
# =============================================================================
ENV
    then
        rm -f "$config_tmp"
        abort "cannot write gateproxy.env -abort"
    fi
    if ! { chown root:root "$config_tmp" && chmod 640 "$config_tmp" \
        && mv -fT -- "$config_tmp" "$gateproxy_env"; }; then
        rm -f "$config_tmp"
        abort "cannot publish gateproxy.env -abort"
    fi
}

validate_network_interfaces before

# ------------------------------------------------------------------------------
# INSTALL
# ------------------------------------------------------------------------------

# NETPLAN
# Validate the configuration, switch renderer and verify the resulting network.
log "INFO: Applying network configuration..."
if ! apply_gateproxy_network; then
    exit 1
fi
write_gateproxy_env
info "Network OK: $lan_iface has $server_ip"

failure_message="cannot remove extra IPs from $lan_iface"
ip -4 -o addr show dev "$lan_iface" scope global | awk '{print $4}' | while read -r extra_addr; do
    if [ "${extra_addr%%/*}" != "$server_ip" ]; then
        failure_message="cannot read the network interface addresses"
        ip addr del "$extra_addr" dev "$lan_iface" 2>/dev/null \
            && warn "removed $extra_addr from $lan_iface -alert"
    fi
done

# AVAHI
# Configure the local Avahi daemon
avahi_conf="/etc/avahi/avahi-daemon.conf"
if command -v avahi-daemon &>/dev/null && [ -f "$avahi_conf" ]; then
    log "INFO: Restricting avahi-daemon to $lan_iface..."
    failure_message="cannot edit avahi-daemon.conf"
    sed -i "s/^use-ipv6=yes/use-ipv6=no/" "$avahi_conf"
    failure_message="cannot edit avahi-daemon.conf"
    sed -i "s/^#allow-interfaces=.*/allow-interfaces=$lan_iface/" "$avahi_conf"
    systemctl restart avahi-daemon &>/dev/null || warn "avahi-daemon restart failed -alert"
fi

# ESSENTIAL
# Install the supporting system packages
echo ""
log "INFO: Essential Packages..."
# DISK & STORAGE MANAGEMENT
# Install disk and storage management packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y --no-install-recommends smartmontools || { report_failure; exit 1; }

# FILE SYSTEMS SUPPORT
# Install file system support packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y nfs-common ntfs-3g xfsprogs jfsutils dosfstools e2fsprogs hfsprogs hfsutils hfsplus mtools nilfs-tools f2fs-tools exfat-fuse || { report_failure; exit 1; }

# FUSE & VIRTUAL FILE SYSTEMS
# Install FUSE and virtual file system packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y libfuse2t64 gvfs-fuse bindfs sshfs go-mtpfs || { report_failure; exit 1; }

# VOLUME & QUOTA MANAGEMENT
# Install volume and quota management packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y lvm2 quota attr || { report_failure; exit 1; }
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y udisks2 udisks2-btrfs udisks2-lvm2 || { report_failure; exit 1; }

# SYSTEM UTILITIES & MONITORING
# Install system utilities and monitoring packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y trash-cli pm-utils btop htop lsof inotify-tools dmidecode pv tree moreutils preload debconf-utils mokutil util-linux linux-tools-common apparmor-utils || { report_failure; exit 1; }

# PACKAGE MANAGEMENT TOOLS
# Install package management tools
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y dpkg ppa-purge apt-utils || { report_failure; exit 1; }

# TEXT & FILE UTILITIES
# Install text and file utilities
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y rename renameutils sharutils dos2unix colordiff ripgrep yamllint || { report_failure; exit 1; }

# LOGGING & SYSTEM SERVICES
# Install logging and system service packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y finger logrotate || { report_failure; exit 1; }

# DRIVERS & KERNEL MODULES
# Install driver and kernel module packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y linux-firmware linux-headers-$(uname -r) module-assistant || { report_failure; exit 1; }

# DEVELOPMENT: COMPILERS & BUILD TOOLS
# Install compilers and build tools
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y build-essential autoconf autoconf-archive autogen automake dh-autoreconf pkg-config || { report_failure; exit 1; }

# DEVELOPMENT: LIBRARIES & HEADERS
# Install development libraries and headers
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y uuid-dev libmnl-dev libssl-dev libffi-dev libpam0g-dev libpcap-dev libasound2-dev libglib2.0-dev libudisks2-dev liblvm2-dev python3-dev || { report_failure; exit 1; }

# PROGRAMMING: PYTHON
# Install Python runtime and development packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y python3-pip python3-venv python3-psutil || { report_failure; exit 1; }

# PROGRAMMING: RUBY
# Install Ruby runtime packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y rubygems-integration rake ruby ruby-did-you-mean ruby-json ruby-minitest ruby-net-telnet ruby-power-assert ruby-test-unit || { report_failure; exit 1; }

# PROGRAMMING: JAVASCRIPT & WEB
# Install JavaScript and web development packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y javascript-common libjs-jquery xsltproc || { report_failure; exit 1; }

# NETWORK DEPENDENCIES
# Install network utilities used by the server
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y bind9-dnsutils conntrack i2c-tools wsdd ipset arptables ebtables || { report_failure; exit 1; }

# GEOLOCATION DATABASES
# Install the geolocation databases
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y geoip-database || { report_failure; exit 1; }

# GRAPHICS & DISPLAY
# if there any problems, install the package: libegl-mesa0
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y libfontconfig1 || { report_failure; exit 1; }

# RUNTIME LIBRARIES
# Install the required runtime libraries
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y libuser gir1.2-gtop-2.0 || { report_failure; exit 1; }

# MAIL
# Stop the existing mail service before configuring mail packages
service sendmail stop &>/dev/null || true
update-rc.d -f sendmail remove &>/dev/null || true
failure_message="cannot install packages with apt"
DEBIAN_FRONTEND=noninteractive retry_cmd "install packages" apt install -y postfix || { report_failure; exit 1; }
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y mailutils || { report_failure; exit 1; }

# FONTS
# Install the server font packages
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y fonts-lato fonts-liberation fonts-dejavu || { report_failure; exit 1; }
failure_message="cannot accept the Microsoft fonts license"
echo ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true | debconf-set-selections
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y ttf-mscorefonts-installer fontconfig || { report_failure; exit 1; }
failure_message="cannot update the font cache"
fc-cache -f

failure_message="cannot wait before the next attempt"
sleep 1

failure_message="cannot update system packages"
upgrade

# SETUP
# Prepare the application installation directories
echo ""
log "INFO: Gateproxy Packages..."
if grep -qFw "$HOSTNAME" /etc/hosts 2>/dev/null; then
    info "$HOSTNAME already resolves in /etc/hosts -skip"
elif grep -q "^127\.0\.1\.1" /etc/hosts; then
    failure_message="cannot edit hosts"
    sed -i "/^127\.0\.1\.1/a $server_ip\t$HOSTNAME" /etc/hosts
else
    info "/etc/hosts missing 127.0.1.1, appending hostname entry"
    failure_message="cannot write hosts"
    printf '%s\t%s\n' "$server_ip" "$HOSTNAME" >> /etc/hosts
fi
failure_message="cannot edit hosts"
sed -i '/^\s*\(fe00::\|ff00::\|ff02::\)/ s/^/#/' /etc/hosts
failure_message="cannot write hosts"
grep -q "ipv6.msftncsi.com" /etc/hosts || echo "$server_ip ipv6.msftncsi.com ipv6.msftconnecttest.com" | tee -a /etc/hosts >/dev/null

# PHP
# Install PHP and its Apache module, and apply the security settings
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y php libapache2-mod-php php-cli php-curl php-sqlite3 || { report_failure; exit 1; }

install_php_hardening() (
    local conf_dir="${1%/*}/conf.d" target staged
    [ -d "$conf_dir" ] || return 1
    target="$conf_dir/99-project-php-hardening.ini"
    staged=$(mktemp -- "$target.XXXXXXXX") || return 1
    trap 'rm -f -- "$staged"' EXIT
    cat > "$staged" <<'PHP_HARDENING' || return 1
expose_php = Off
display_errors = Off
display_startup_errors = Off
log_errors = On
allow_url_include = Off
enable_dl = Off
session.use_strict_mode = 1
session.use_only_cookies = 1
session.cookie_httponly = 1
session.upload_progress.enabled = 0
file_uploads = Off
upload_max_filesize = 2M
post_max_size = 8M
max_file_uploads = 20
PHP_HARDENING
    [ ! -L "$target" ] || return 1
    if [ -e "$target" ]; then
        [ -f "$target" ] || return 1
        if cmp -s -- "$staged" "$target" && [ "$(stat -c %a -- "$target")" = 644 ]; then
            return 0
        fi
        [ -f "$target.bak" ] || cp -p -- "$target" "$target.bak" || return 1
    fi
    chmod 0644 -- "$staged" && mv -fT -- "$staged" "$target"
)

# Detect PHP version
if command -v php &>/dev/null; then
    failure_message="cannot read the PHP version"
    # First line of php -v: "PHP 8.3.6 (cli) ..."; keep major.minor
    php_version=$(php -v 2>/dev/null) || { failure_status=$?; report_failure; exit "$failure_status"; }
    php_version="${php_version%%$'\n'*}"
    php_version="${php_version#PHP }"
    php_version="${php_version%%-*}"
    php_version=$(cut -d. -f1-2 <<< "${php_version%% *}")
    if [[ ! "$php_version" =~ ^[0-9]+\.[0-9]+$ ]]; then
        abort "cannot read php version: '$php_version' -abort"
    fi
    info "PHP version detected: $php_version"
else
    err "PHP not installed -abort"
    exit 1
fi

# Ensure php.ini exists for Apache
if [ ! -f /etc/php/$php_version/apache2/php.ini ]; then
    if [ -f /etc/php/$php_version/cli/php.ini ]; then
        failure_message="cannot create the Apache PHP directory"
        mkdir -p /etc/php/$php_version/apache2
        failure_message="cannot copy Apache php.ini"
        cp /etc/php/$php_version/cli/php.ini /etc/php/$php_version/apache2/php.ini
        info "php.ini copied to /etc/php/$php_version/apache2/"
    else
        err "php.ini not found -abort"
        exit 1
    fi
fi

cp -f /etc/php/$php_version/apache2/php.ini{,.bak} &>/dev/null || true
failure_message="cannot edit Apache php.ini"
sed -i \
  -e 's/^\s*;*\s*max_execution_time\s*=.*/max_execution_time = 120/' \
  -e 's/^\s*max_input_time\s*=.*/max_input_time = 120/' \
  -e 's/^;\s*max_input_time\s*=.*/max_input_time = 120/' \
  -e 's/^\s*;*\s*memory_limit\s*=.*/memory_limit = 1024M/' \
  -e 's/^\s*;*\s*opcache.memory_consumption\s*=.*/opcache.memory_consumption = 256/' \
  -e 's/^\s*;*\s*realpath_cache_size\s*=.*/realpath_cache_size = 16M/' \
  -e 's/^\s*;*\s*allow_url_fopen\s*=.*/allow_url_fopen = Off/' \
  -e 's/^\s*;*\s*session.cookie_samesite\s*=.*/session.cookie_samesite = Strict/' \
  /etc/php/$php_version/apache2/php.ini
install_php_hardening "/etc/php/$php_version/apache2/php.ini" || { failure_status=$?; report_failure; exit "$failure_status"; }

# HTTP SERVER SECTION
# apache2
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y apache2 apache2-bin apache2-data apache2-doc \
                apache2-utils || { report_failure; exit 1; }
failure_message="cannot enable apache2.service"
systemctl enable apache2.service
#apt install -y libapache2-mod-dnssd
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt -qq install -y --reinstall apache2-doc || { report_failure; exit 1; }
failure_message="cannot update system packages"
upgrade
cp -f /etc/apache2/ports.conf{,.bak} &>/dev/null || true

cp -f /etc/apache2/mods-available/mpm_prefork.conf{,.bak} &>/dev/null || true
failure_message="cannot edit mpm_prefork.conf"
sed -i \
  -e 's/^\(StartServers[[:space:]]*\)5/\110/' \
  -e 's/^\(MinSpareServers[[:space:]]*\)5/\110/' \
  -e 's/^\(MaxSpareServers[[:space:]]*\)10/\115/' \
  -e 's/^\(MaxRequestWorkers[[:space:]]*\)150/\1200/' \
  -e 's/^\(MaxConnectionsPerChild[[:space:]]*\)0/\11000/' \
  /etc/apache2/mods-available/mpm_prefork.conf

# Enable modules
a2dismod -q mpm_event || true
a2enmod -q mpm_prefork || true
a2enmod -q "php${php_version}" || true
a2enmod -q headers mime rewrite || true

# PROXY SECTION
# squid-cache
while pgrep -x squid > /dev/null; do
    failure_message="cannot stop Squid processes"
    killall -s SIGTERM squid &>/dev/null
    failure_message="cannot wait before the next attempt"
    sleep 5
done
failure_message="cannot remove old Squid files"
rm -rf /var/spool/squid* /var/log/squid* /etc/squid &>/dev/null
failure_message="cannot remove squid.pid"
rm -f /run/squid.pid &>/dev/null
#DEBIAN_FRONTEND=noninteractive apt install -y --no-install-recommends squid-openssl
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y squid-openssl squid-langpack squid-common || { report_failure; exit 1; }
# ACLs SECTION
acl_mac_path="$acl_root"
acl_squid_path="/etc/squid/acl"
# Copy the Squid lists from the repo template; /etc/squid was removed above.
# mac-*.txt is created empty below when missing (pydhcp's own pysetup.sh also
# seeds it).
while IFS= read -r -d '' acl_src; do
    acl_dest="$acl_squid_path/${acl_src##*/}"
    if [ ! -f "$acl_dest" ]; then
        failure_message="cannot create the ACL destination directory"
        mkdir -p "$(dirname "$acl_dest")"
        failure_message="cannot copy $(basename "$acl_dest")"
        cp "$acl_src" "$acl_dest"
    fi
done < <(find "$gp_path/conf/squid/acl" -maxdepth 1 -type f -print0)
# ACL directories and files
shopt -s nullglob
acl_prepare "$acl_root" 700 600 "$acl_mac_path/mac-limited.txt" \
    "$acl_mac_path/mac-unlimited.txt"
acl_prepare "$acl_squid_path" 755 644 "$acl_squid_path"/*.txt
shopt -u nullglob
failure_message="cannot update system packages"
upgrade
failure_message="cannot create Squid log files"
mkdir -p /var/log/squid &>/dev/null
failure_message="cannot create Squid log files"
touch /var/log/squid/{access,cache,store,deny}.log &>/dev/null
failure_message="cannot set owner of Squid log files"
chown proxy:proxy /var/log/squid/*.log
failure_message="cannot set permissions on Squid log files"
chmod 640 /var/log/squid/*.log
for cache_type in rock ufs; do
    failure_message="cannot create Squid cache directories"
    mkdir -p /var/spool/squid/${cache_type} 2>/dev/null
done
failure_message="cannot set owner of Squid cache directories"
chown -R proxy:proxy /var/spool/squid
failure_message="cannot set permissions on Squid cache directories"
chmod -R 700 /var/spool/squid
failure_message="cannot add www-data to the proxy group"
usermod -aG proxy www-data
failure_message="cannot enable squid.service"
systemctl enable squid.service
# Squid and Apache rotation files are replaced, not edited; the previous
# file is kept as .bak in the same path.
if [ -f /etc/logrotate.d/squid ]; then
    failure_message="cannot back up Squid logrotate settings"
    cp -f /etc/logrotate.d/squid /etc/logrotate.d/squid.bak
fi
failure_message="cannot write Squid logrotate settings"
cat > /etc/logrotate.d/squid <<'EOF'
/var/log/squid/*.log {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 0640 proxy proxy
    sharedscripts
    prerotate
        test ! -x /usr/sbin/sarg-reports || /usr/sbin/sarg-reports daily
    endscript
    postrotate
        test ! -e /run/squid.pid || test ! -x /usr/sbin/squid || /usr/sbin/squid -k rotate
    endscript
}
EOF
failure_message="cannot set Squid logrotate permissions"
chown root:root /etc/logrotate.d/squid
chmod 644 /etc/logrotate.d/squid
# Apache rotates daily and keeps 14 by default; the projects, weekly and 7
if [ -f /etc/logrotate.d/apache2 ]; then
    failure_message="cannot back up Apache logrotate settings"
    cp -f /etc/logrotate.d/apache2 /etc/logrotate.d/apache2.bak
fi
failure_message="cannot write Apache logrotate settings"
cat > /etc/logrotate.d/apache2 <<'EOF'
/var/log/apache2/*.log {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 640 root adm
    sharedscripts
    prerotate
        if [ -d /etc/logrotate.d/httpd-prerotate ]; then
            run-parts /etc/logrotate.d/httpd-prerotate
        fi
    endscript
    postrotate
        if pgrep -f ^/usr/sbin/apache2 > /dev/null; then
            invoke-rc.d apache2 reload 2>&1 | logger -t apache2.logrotate
        fi
    endscript
}
EOF
failure_message="cannot set Apache logrotate permissions"
chown root:root /etc/logrotate.d/apache2
chmod 644 /etc/logrotate.d/apache2
# Let's Encrypt certificate for client to Squid proxy encryption (Optional)
#apt install -y certbot python3-certbot-apache

# ADMIN SECTION
# webmin
# https://www.maravento.com/2019/06/instalar-modulo-webmin-por-linea-de.html
download_url="https://raw.githubusercontent.com/webmin/webmin/master/setup-repos.sh"
failure_message="cannot download $(basename "${download_url%%\?*}")"
retry_cmd "download setup-repos.sh" curl -fL --connect-timeout 15 --max-time 60 -o setup-repos.sh "$download_url" || { report_failure; exit 1; }
log "SAVED: setup-repos.sh"
download_url=""
failure_message="cannot set permissions on setup-repos.sh"
chmod +x setup-repos.sh
failure_message="cannot run setup-repos.sh"
echo "y" | ./setup-repos.sh
failure_message="cannot update system packages"
upgrade
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y webmin || { report_failure; exit 1; }
failure_message="cannot update system packages"
upgrade
systemctl enable webmin.service 2>/dev/null || true
info "Webmin Access: https://localhost:10000"
failure_message="cannot remove setup-repos.sh"
rm -f setup-repos.sh

# webmin modules
# Text Editor | Service Monitor | Netplan Manager
systemctl stop webmin.service 2>/dev/null || true
/usr/share/webmin/install-module.pl "$gp_path/conf/webmin/text-editor.wbm" || warn "text-editor module install failed -alert"
find "$acl_mac_path" -maxdepth 1 -type f | tee /etc/webmin/text-editor/files &>/dev/null || true
# List of modules to install
for module in servicemon nic; do
    log "INFO: Installing $module module..."
    if retry_cmd "download helper script" wget -q -O "$gp_path/${module}.sh" --timeout=15 --tries=1 "https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/${module}.sh"; then
        log "SAVED: ${module}.sh"
        failure_message="cannot set permissions on ${module}.sh"
        chmod +x "$gp_path/${module}.sh"
        "$gp_path/${module}.sh" --install || warn "$module module install failed -alert"
        failure_message="cannot remove ${module}.sh"
        rm -f "$gp_path/${module}.sh"
    else
        log "PARTIAL: https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/${module}.sh"
    fi
done

# Proxy Monitor
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y rsync nbtscan libcgi-session-perl libgd-perl sarg || { report_failure; exit 1; }
if (cd "$gp_path" && retry_cmd "clone project sources" git clone https://github.com/maravento/proxymon); then
    if cd "$gp_path/proxymon"; then
        if [ -f pmsetup.sh ]; then
            failure_message="cannot set permissions on pmsetup.sh"
            chmod +x pmsetup.sh
            if ! PROXYMON_LAN="$lan_iface" PROXYMON_SERVER_IP="$server_ip" \
                PROXYMON_BANDATA_DNS="$server_ip" \
                PROXYMON_CONFIRM_CONFIG_CHANGES=yes \
                PROXYMON_SQUID_MGR_PORT="${squid_port:-3128}" \
                PROXYMON_SQUID_INTERCEPT_PORT="$squid_intercept_port" ./pmsetup.sh --install; then
                warn "pmsetup.sh install failed -alert"
            fi
        else
            warn "pmsetup.sh not found in proxymon repo -alert"
        fi
        dump_module_log "$gp_path/proxymon/pmsetup.log" "proxymon"
        failure_message="cannot enter the Gateproxy directory"
        cd "$gp_path"
    else
        warn "cannot enter proxymon directory -alert"
    fi
else
    warn "cannot clone proxymon -alert"
fi

# DHCP SECTION
# pydhcp
log "INFO: Installing pydhcp..."

if (cd "$gp_path" && retry_cmd "clone project sources" git clone https://github.com/maravento/pydhcp); then
    pydhcp_path="$gp_path/pydhcp"

    if [ -d "$pydhcp_path" ]; then
        if cd "$pydhcp_path"; then
            failure_message="cannot create the pydhcp answer script"
            pydhcp_expect=$(mktemp) || { failure_status=$?; report_failure; exit "$failure_status"; }
            failure_message="cannot write the pydhcp answer script"
            cat > "$pydhcp_expect" <<EOF
set timeout -1
spawn env PYDHCP_LAN_IFACE=$lan_iface PYDHCP_SERVER_IP=$server_ip bash pysetup.sh --install
expect {
    "Continue with Unbound and PyDHCP configuration?" {
        send "y\r"
        exp_continue
    }
    "Enter pool start" {}
}
send "\r"
expect "Enter pool end"
send "\r"
expect "Enter DNS1"
send "$dns_primary\r"
expect "Enter DNS2"
send "$dns_secondary\r"
expect "Enter local domain"
send "\r"
expect "DHCP pool lease cleanup interval"
send "\r"
expect "Deploy WPAD/PAC"
send "y\r"
expect {
    "Replace existing Apache configurations for WPAD?" {
        send "y\r"
        exp_continue
    }
    eof {}
}
catch wait result
exit [lindex \$result 3]
EOF
            expect -f "$pydhcp_expect" || warn "pydhcp install failed -alert"
            failure_message="cannot remove the pydhcp answer script"
            rm -f "$pydhcp_expect"
            dump_module_log "$pydhcp_path/pysetup.log" "pydhcp"

            failure_message="cannot enter the Gateproxy directory"
            cd "$gp_path"

        else
            warn "cannot enter pydhcp directory -alert"
        fi
    else
        warn "pydhcp directory not found -alert"
    fi
else
    warn "cannot clone pydhcp -alert"
fi

# LOGS SECTION
# ulog2
# https://www.maravento.com/2014/07/registros-iptables.html
failure_message="cannot set owner of /var/log"
chown root:root /var/log
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y ulogd2 || { report_failure; exit 1; }
failure_message="cannot create ulog"
mkdir -p /var/log/ulog &>/dev/null
failure_message="cannot create syslogemu.log"
touch /var/log/ulog/syslogemu.log &>/dev/null
failure_message="cannot add the local user to the ulog group"
usermod -a -G ulog "$local_user"
info "Ulog Access: /var/log/ulog/syslogemu.log"
# rsyslog
# in case fails: apt install -y libfastjson4
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y rsyslog || { report_failure; exit 1; }
failure_message="cannot enable rsyslog.service"
systemctl enable rsyslog.service

# BACKUP SECTION
# Timeshift
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y timeshift || { report_failure; exit 1; }
# FreeFileSync
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y libatk-adaptor libgail-common || { report_failure; exit 1; }
download_url="https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/ffsupdate.sh"
failure_message="cannot download $(basename "${download_url%%\?*}")"
retry_cmd "download ffsupdate.sh" wget -O "$gp_path/scr/ffsupdate.sh" --timeout=15 --tries=1 "$download_url" || { report_failure; exit 1; }
log "SAVED: ffsupdate.sh"
download_url=""
failure_message="cannot set permissions on ffsupdate.sh"
chmod +x "$gp_path/scr/ffsupdate.sh"
"$gp_path/scr/ffsupdate.sh" || warn "ffsupdate failed; FreeFileSync absent -alert"
failure_message="cannot update the project cron file"
cron_d_set "/etc/scr/ffsupdate.sh" "@weekly root /etc/scr/ffsupdate.sh"
failure_message="cannot wait before the next attempt"
sleep 1

# NET TOOLS
# Net Tools (Replace NIC and IP/CIDR)
failure_message="cannot install packages with apt"
(
    apt() { LC_ALL=C command apt "$@" >>"$log_file" 2>&1; }
    log "INFO: Installing iw..."
    retry_cmd "install packages" apt install -y iw || { report_failure; exit 1; }
)
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y fping || { report_failure; exit 1; }              # Net diagnostics: fping -a -g 192.168.0.0/24
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y ethtool || { report_failure; exit 1; }            # Net config: ethtool eth0
# Net test: On server: iperf3 -s | On client: iperf3 -c SERVER_IP
failure_message="cannot install packages with apt"
DEBIAN_FRONTEND=noninteractive retry_cmd "install packages" apt install -y iperf3  2>/dev/null || { report_failure; exit 1; }
# Net Scanning (Replace NIC and IP/CIDR)
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y masscan || { report_failure; exit 1; }            # masscan --ports 0-65535 192.168.0.0/16
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y nast || { report_failure; exit 1; }               # nast -m
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y arp-scan || { report_failure; exit 1; }           # arp-scan --localnet
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y arping || { report_failure; exit 1; }             # arping -I eth0 192.168.0.10
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y netdiscover || { report_failure; exit 1; }        # netdiscover
# Nmap
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y nmap python3-nmap ndiff || { report_failure; exit 1; }
# Domain/IP Scanning
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y traceroute || { report_failure; exit 1; }         # traceroute google.com
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y mtr-tiny || { report_failure; exit 1; }           # mtr google.com

# SECURITY SECTION
# fail2ban
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y fail2ban || { report_failure; exit 1; }
failure_message="cannot copy jail.local"
cp "$gp_path/conf/fail2ban/jail.local" /etc/fail2ban/jail.local
failure_message="cannot copy ntfy.conf"
cp "$gp_path/conf/fail2ban/ntfy.conf" /etc/fail2ban/action.d/ntfy.conf
failure_message="cannot edit fail2ban.conf"
sed -i 's/^#\?allowipv6 *= *.*/allowipv6 = 0/' /etc/fail2ban/fail2ban.conf
failure_message="cannot enable fail2ban.service"
systemctl enable fail2ban.service
info "Check: sudo fail2ban-client status <jail_name>"
info "Unban all: sudo fail2ban-client unban --all"
info "Unban: fail2ban-client set <jail> unban --all"
# ttyd (web terminal)
failure_message="cannot install packages with apt"
retry_cmd "install packages" apt install -y ttyd || { report_failure; exit 1; }
failure_message="cannot copy ttyd.service"
cp -f "$gp_path/conf/ttyd/ttyd.service" /etc/systemd/system/ttyd.service
failure_message="cannot reload systemd configuration"
systemctl daemon-reload
failure_message="cannot enable ttyd.service"
systemctl enable ttyd.service
info "ttyd Access: http://localhost:7681"
# SURIDATA SECTION
# Suricata, EveBox and the Suricata-driven blocklist are their own project
# now. gitfolder.py is already in the parent directory, downloaded for the
# Gateproxy repository above, so it is reused as is.
log "INFO: Installing suridata..."
suridata_path="$(dirname "$gp_path")/suridata"
[ -d "$suridata_path" ] && rm -rf "$suridata_path"
failure_message="cannot enter the Gateproxy parent directory"
cd "$(dirname "$gp_path")"
failure_message="cannot download the Suridata repository"
if retry_cmd "download project sources" python3 gitfolder.py https://github.com/maravento/vault/suridata; then
    if [ -f "$suridata_path/surisetup.sh" ]; then
        failure_message="cannot set permissions on surisetup.sh"
        chmod +x "$suridata_path/surisetup.sh"
        failure_message="cannot install suridata"
        if ! (cd "$suridata_path" && SURIDATA_WAN_IFACE="$wan_iface" \
            SURIDATA_LAN_IFACE="$lan_iface" SURIDATA_SERVER_IP="$server_ip" \
            ./surisetup.sh --install); then
            warn "surisetup.sh install failed -alert"
        fi
        dump_module_log "$suridata_path/surisetup.log" "suridata"
    else
        warn "surisetup.sh not found in the suridata repo -alert"
    fi
else
    warn "cannot download suridata -alert"
fi
failure_message="cannot enter the Gateproxy directory"
cd "$gp_path"

# OPTIONAL PACK
# Offer the optional desktop package installation
echo ""
while true; do
    failure_message="cannot read the optional package answer"
    read -r -p "Do you want to install Optional GTK Pack?
mesa-utils, lynis, gparted, gnome-disk-utility, qdirstat, baobab,
gsmartcontrol, cpu-x, synaptic, gdebi, gtkhash, wmctrl, fsearch  (y/n)" answer
    case "$answer" in
    [Yy]*)
        # execute command yes
        info "Optional GTK Pack: YES"
        # gtk
        failure_message="cannot install packages with apt"
        retry_cmd "install packages" apt install -y --no-install-recommends gsmartcontrol || { report_failure; exit 1; }
        failure_message="cannot install packages with apt"
        retry_cmd "install packages" apt install -y gparted gnome-disk-utility qdirstat baobab cpu-x synaptic gdebi gtkhash wmctrl mesa-utils || { report_failure; exit 1; }
        # lynis
        failure_message="cannot install packages with apt"
        retry_cmd "install packages" apt install -y lynis || { report_failure; exit 1; }
        info "Lynis Run: lynis -c -Q and log: /var/log/lynis.log"
        # fsearch
        add-apt-repository -y ppa:christian-boxdoerfer/fsearch-stable || true
        failure_message="cannot update system packages"
        upgrade
        retry_cmd "install packages" apt install -y fsearch || true
        break
        ;;
    [Nn]*|"")
        # execute command no (default on empty ENTER)
        info "Optional GTK Pack: NO"
        break
        ;;
    *)
        echo
        info "answer y or n -retry"
        ;;
    esac
done

failure_message="cannot update system packages"
upgrade

# SHARED ###
# Samba with Shared folder, Recycle Bin and Audit
echo ""
while true; do
    failure_message="cannot read the Samba installation answer"
    read -r -p "Do you want to install Samba?
with SHARED folder, Recycle Bin and Audit (y/n)" answer

    case "$answer" in
    [Yy]*)
        info "Samba (smbstack): YES"
        if (cd "$gp_path" && retry_cmd "clone project sources" git clone https://github.com/maravento/smbstack); then
            smbstack_path="$gp_path/smbstack"

            if [ -d "$smbstack_path" ]; then
                if cd "$smbstack_path"; then
                    if ! SMBSTACK_IFACE="$lan_iface" bash smbsetup.sh --install; then
                        warn "smbsetup.sh --install failed -alert"
                    fi
                    dump_module_log "$smbstack_path/smbsetup.log" "smbstack"
                    failure_message="cannot enter the Gateproxy directory"
                    cd "$gp_path"
                else
                    warn "cannot enter smbstack directory -alert"
                fi
            else
                warn "smbstack directory not found -alert"
            fi
        else
            warn "cannot clone smbstack -alert"
        fi
        break
        ;;

    [Nn]*|"")
        # default on empty ENTER
        info "Samba (smbstack): NO"
        break
        ;;

    *)
        echo
        info "answer y or n -retry"
        ;;
    esac
done

failure_message="cannot update system packages"
upgrade

# UHM ###
# UniFi Host Manager (UHM) (optional, requires pydhcp already installed above).
# Only prompted if a local UniFi Network controller is actually detected --
# classic (dpkg package "unifi") or unifi-os (/var/lib/uosserver, podman-based).
# gateproxy does not install UniFi/podman itself. To install UniFi Network
# self-hosted / UniFi OS Server first, use unifisetup.sh:
# https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/unifisetup.sh
echo ""
unifi_type=""
if [ "$(dpkg-query -W -f='${db:Status-Status}' unifi 2>/dev/null)" = installed ]; then
    unifi_type="classic"
elif [ -f /var/lib/uosserver/server.conf ]; then
    unifi_type="unifi-os"
fi

if [ -n "$unifi_type" ]; then
    info "UniFi Network controller detected ($unifi_type)"
    while true; do
        failure_message="cannot read the UHM installation answer"
        read -r -p "UniFi detected ($unifi_type).
Do you want to install UniFi Host Manager (UHM)? (y/n) " answer

        case "$answer" in
        [Yy]*)
            info "UniFi Host Manager (UHM): YES"
            if (cd "$gp_path" && retry_cmd "clone project sources" git clone https://github.com/maravento/uhm); then
                uhm_path="$gp_path/uhm"

                if [ -d "$uhm_path" ]; then
                    if cd "$uhm_path"; then
                        log "INFO: Launching uhm installer (interactive)..."
                        if ! UHM_LAN_IFACE="$lan_iface" UHM_SERVER_IP="$server_ip" bash uhmsetup.sh; then
                            warn "uhmsetup.sh failed -alert"
                        fi
                        dump_module_log "$uhm_path/uhmsetup.log" "uhm"
                        failure_message="cannot enter the Gateproxy directory"
                        cd "$gp_path"
                    else
                        warn "cannot enter uhm directory -alert"
                    fi
                else
                    warn "uhm directory not found -alert"
                fi
            else
                warn "cannot clone uhm -alert"
            fi
            break
            ;;

        [Nn]*|"")
            # default on empty ENTER
            info "UniFi Host Manager (UHM): NO"
            break
            ;;

        *)
            echo
            info "answer y or n -retry"
            ;;
        esac
    done
else
    info "no UniFi controller; UHM skipped -skip"
fi

failure_message="cannot update system packages"
upgrade

# ACLs ###
echo ""
# Allow IP
retry_cmd "download allowip.txt" get_acl https://raw.githubusercontent.com/maravento/blackip/master/bipupdate/lst/allowip.txt "$acl_squid_path/allowip.txt" || true
if [ -f "$acl_squid_path/allowip.txt" ]; then
    acl_fix_perms "$acl_squid_path/allowip.txt" 644
fi
if [ ! -s "$acl_squid_path/allowip.txt" ]; then
    warn "allowip.txt is empty -alert"
fi

# Block TLDs
retry_cmd "download blocktlds.txt" get_acl https://raw.githubusercontent.com/maravento/blackweb/master/bwupdate/lst/blocktlds.txt "$acl_squid_path/blocktlds.txt" || true
if [ -f "$acl_squid_path/blocktlds.txt" ]; then
    acl_fix_perms "$acl_squid_path/blocktlds.txt" 644
fi
if [ ! -s "$acl_squid_path/blocktlds.txt" ]; then
    info "blocktlds.txt is empty, ACL disabled in squid.conf"
    failure_message="cannot edit squid.conf"
    sed -i '/^acl blocktlds /s/^/#/; /^http_access deny workdays blocktlds/s/^/#/' "$gp_path/conf/squid/squid.conf"
fi

# Ransomware Extensions (Squid, optional)
retry_cmd "download rwext.txt" get_acl https://raw.githubusercontent.com/maravento/blackweb/master/fpack/rw/rwext.txt "$acl_squid_path/rwext.txt" || true
if [ -f "$acl_squid_path/rwext.txt" ]; then
    acl_fix_perms "$acl_squid_path/rwext.txt" 644
fi
if [ ! -s "$acl_squid_path/rwext.txt" ]; then
    warn "rwext.txt is empty -alert"
fi

# Bad User-Agents (Squid, optional)
retry_cmd "download blockua.txt" get_acl https://raw.githubusercontent.com/maravento/blackweb/master/fpack/ua/blockua.txt "$acl_squid_path/blockua.txt" || true
if [ -f "$acl_squid_path/blockua.txt" ]; then
    acl_fix_perms "$acl_squid_path/blockua.txt" 644
fi
if [ ! -s "$acl_squid_path/blockua.txt" ]; then
    warn "blockua.txt is empty -alert"
fi

# Web3 Domains/TLDs (Squid, optional)
retry_cmd "download web3domains.txt" get_acl https://raw.githubusercontent.com/maravento/blackweb/master/fpack/web3/web3domains.txt "$acl_squid_path/web3domains.txt" || true
if [ -f "$acl_squid_path/web3domains.txt" ]; then
    acl_fix_perms "$acl_squid_path/web3domains.txt" 644
fi
if [ ! -s "$acl_squid_path/web3domains.txt" ]; then
    warn "web3domains.txt is empty -alert"
fi
retry_cmd "download web3tld.txt" get_acl https://raw.githubusercontent.com/maravento/blackweb/master/fpack/web3/web3tld.txt "$acl_squid_path/web3tld.txt" || true
if [ -f "$acl_squid_path/web3tld.txt" ]; then
    acl_fix_perms "$acl_squid_path/web3tld.txt" 644
fi
if [ ! -s "$acl_squid_path/web3tld.txt" ]; then
    warn "web3tld.txt is empty -alert"
fi

# Blackweb
if (cd "$gp_path" && retry_cmd "download blackweb archive" get_acl https://raw.githubusercontent.com/maravento/blackweb/master/blackweb.tar.gz blackweb.tar.gz && [ -f blackweb.tar.gz ]); then
    failure_message="cannot extract blackweb.tar.gz"
    (cd "$gp_path" && cat blackweb.tar.gz* | tar xzf -)
    failure_message="cannot copy blackweb.txt"
    cp "$gp_path/blackweb.txt" "$acl_squid_path/blackweb.txt"
    acl_fix_perms "$acl_squid_path/blackweb.txt" 644
else
    warn "blackweb.tar.gz not available -alert"
fi
failure_message="cannot remove blackweb download files"
rm -f "$gp_path"/blackweb.*
failure_message="cannot wait before the next attempt"
sleep 1

# ADD CONFIG ###
log "INFO: Applying Config..."
# squid
cp -f /etc/squid/squid.conf{,.bak} &>/dev/null || true
# serviceswatch.sh skips its checks while this file exists
failure_message="cannot pause serviceswatch"
touch /etc/cron.d/gpsetup.update-disabled
systemctl stop squid.service &>/dev/null || true
failure_message="cannot copy squid.conf"
cp -f "$gp_path/conf/squid/squid.conf" /etc/squid/squid.conf
failure_message="cannot set owner of squid.conf"
chown root:root /etc/squid/squid.conf
failure_message="cannot set permissions on squid.conf"
chmod 644 /etc/squid/squid.conf
squid --foreground -z || warn "squid -z failed with custom config -alert"
failure_message="cannot resume serviceswatch"
rm -f /etc/cron.d/gpsetup.update-disabled
squid -k parse >>"$log_file" 2>&1 || warn "squid.conf has errors -alert"
pac_file="/var/www/wpad/wpad.pac"
if [ -f "$pac_file" ] && grep -q "PROXY [0-9.]*:3128;" "$pac_file"; then
    if [ "$squid_port" != "3128" ]; then
        sed -i -E "s/(PROXY [0-9.]+:)3128;/\1${squid_port};/" "$pac_file" \
            || warn "cannot set Squid port in wpad.pac -alert"
    fi
fi
# scripts
# Download external scripts to project scr folder
scripts=(
    "https://raw.githubusercontent.com/maravento/vault/refs/heads/master/blackusb/linux/blackusb.sh"
    "https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/cleaner.sh"
    "https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/filereport.sh"
    "https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/hwclock.sh"
)
for url in "${scripts[@]}"; do
    failure_message="cannot read the downloaded filename"
    fname=$(basename "$url") || { failure_status=$?; report_failure; exit "$failure_status"; }

    if retry_cmd "download helper script" wget -q -O "$gp_path/scr/$fname" --timeout=15 --tries=1 "$url"; then
        log "SAVED: $fname"
    else
        log "PARTIAL: $url"
        rm -f -- "$gp_path/scr/$fname"
    fi
done

# scripts
failure_message="cannot copy Gateproxy scripts"
cp -fr "$gp_path/scr/"* "$scr_root"
failure_message="cannot set owner of Gateproxy scripts"
chown -R root:root "$scr_root"/*
find "$scr_root" -name "*.sh" -exec chmod 750 {} \;
# log rotation for /var/log/iptables.log (iptables.sh and killswitch.sh)
failure_message="cannot write iptables logrotate"
cat > /etc/logrotate.d/iptables <<'EOF'
/var/log/iptables.log {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 640 root adm
}
EOF
chmod 644 /etc/logrotate.d/iptables
chown root:root /etc/logrotate.d/iptables
# Default: leave /tmp and shared-memory mounts unchanged; see README.
# Read-only shared memory is independent of the two /tmp alternatives.
#echo 'none /run/shm tmpfs defaults,ro 0 0' | tee -a /etc/fstab &> /dev/null # Optional
# Choose at most one /tmp recipe before running the installer.
#echo 'tmpfs /tmp tmpfs defaults,size=30%,nofail,noatime,mode=1777 0 0' | tee -a /etc/fstab &> /dev/null # Optional
#failure_message="cannot write fstab"
#grep -qxF 'tmpfs /tmp tmpfs defaults,size=2G,nofail,noatime,mode=1777 0 0' /etc/fstab || \
#    echo 'tmpfs /tmp tmpfs defaults,size=2G,nofail,noatime,mode=1777 0 0' >> /etc/fstab # Optional
failure_message="cannot wait before the next attempt"
sleep 1

log "INFO: Proxy Apache Config..."

cp -f /etc/apache2/sites-available/000-default.conf{,.bak} &>/dev/null || true
failure_message="cannot edit 000-default.conf"
sed -i "s_\(#LogLevel info ssl:warn\)_\1\n\tLogLevel warn_" /etc/apache2/sites-available/000-default.conf
# httpoxy (CVE-2016-5387): a client-supplied "Proxy:" header reaches PHP and
# CGI as HTTP_PROXY, and many HTTP libraries obey it. Apache does not strip it
# on its own, and mod_headers is enabled above. This is the only directive
# worth injecting here: everything else apache2 already ships enabled, or it
# only reorders DirectoryIndex.
grep -qE '^[[:space:]]*RequestHeader unset Proxy early[[:space:]]*$' /etc/apache2/sites-available/000-default.conf \
    || sed -i '0,/DocumentRoot/s|^\([[:space:]]*DocumentRoot.*\)|\1\n\n\tRequestHeader unset Proxy early|' \
       /etc/apache2/sites-available/000-default.conf
failure_message="cannot wait before the next attempt"
sleep 1

log "INFO: Adding Parameters..."
failure_message="cannot write syslogemu.log"
grep -qxF '*.none    /var/log/ulog/syslogemu.log' /etc/rsyslog.conf || \
    echo '*.none    /var/log/ulog/syslogemu.log' | tee -a /etc/rsyslog.conf >/dev/null

# backup conf files
cp -f /etc/security/limits.conf{,.bak} &>/dev/null || true
cp -f /etc/systemd/system.conf{,.bak} &>/dev/null || true
cp -f /etc/systemd/user.conf{,.bak} &>/dev/null || true
cp -f /etc/hosts{,.bak} &>/dev/null || true

# adding parameters
failure_message="cannot write limits.conf"
grep -qxF 'root    hard    nofile  65535' /etc/security/limits.conf || tee -a /etc/security/limits.conf >/dev/null <<EOT
*       soft    nproc   65535
*       hard    nproc   65535
*       soft    nofile  65535
*       hard    nofile  65535
root    soft    nproc   65535
root    hard    nproc   65535
root    soft    nofile  65535
root    hard    nofile  65535
EOT
failure_message="cannot write system optimization settings"
cat > /etc/sysctl.d/99-system-optimization.conf <<'EOT'
# System optimization
vm.swappiness = 10
net.ipv4.tcp_congestion_control = bbr
EOT
failure_message="cannot write system.conf"
grep -qxF "DefaultLimitNOFILE=65535" /etc/systemd/system.conf || echo "DefaultLimitNOFILE=65535" | tee -a /etc/systemd/system.conf >/dev/null
failure_message="cannot write user.conf"
grep -qxF "DefaultLimitNOFILE=65535" /etc/systemd/user.conf || echo "DefaultLimitNOFILE=65535" | tee -a /etc/systemd/user.conf >/dev/null
if ! sysctl_err=$(sysctl --system 2>&1 >/dev/null); then
    sysctl_keys=$(grep -oP '(setting key "|cannot stat /proc/sys/)\K[^": ]+' <<<"$sysctl_err" || true)
    while read -r sysctl_key; do
        warn "sysctl key not applied: ${sysctl_key:-unknown} -alert"
    done <<<"$sysctl_keys"
fi

log "INFO: Apache Config..."
cp -f /etc/apache2/apache2.conf{,.bak} &>/dev/null || true
#echo 'RequestReadTimeout header=10-20,MinRate=500 body=20,MinRate=500' | tee -a /etc/apache2/apache2.conf # optional

# Hardening
if [ -f /etc/apache2/conf-available/security.conf ]; then
    failure_message="cannot copy Apache security.conf"
    cp -f /etc/apache2/conf-available/security.conf{,.bak} &>/dev/null
else
    failure_message="cannot create Apache security.conf"
    touch /etc/apache2/conf-available/security.conf
fi
failure_message="cannot edit Apache security.conf"
sed -i "s/^#*\s*ServerSignature.*/ServerSignature Off/" /etc/apache2/conf-available/security.conf
failure_message="cannot edit Apache security.conf"
sed -i "s/^#*\s*ServerTokens.*/ServerTokens Prod/" /etc/apache2/conf-available/security.conf
declare -A headers=(
    ["X-Content-Type-Options"]="nosniff"
    ["X-Frame-Options"]="sameorigin"
    ["X-XSS-Protection"]="1; mode=block"
    ["Referrer-Policy"]="strict-origin-when-cross-origin"
)
for name in "${!headers[@]}"; do
    value="${headers[$name]}"
    if grep -q "Header set $name" /etc/apache2/conf-available/security.conf; then
        failure_message="cannot edit Apache security.conf"
        sed -i "s|^#*\s*Header set $name.*|Header set $name \"$value\"|" /etc/apache2/conf-available/security.conf
    else
        failure_message="cannot write Apache security.conf"
        echo "Header set $name \"$value\"" >> /etc/apache2/conf-available/security.conf
    fi
done
failure_message="cannot write Apache security.conf"
grep -q "^FileETag None" /etc/apache2/conf-available/security.conf || \
    echo 'FileETag None' >> /etc/apache2/conf-available/security.conf

failure_message="cannot write Apache security.conf"
grep -q "^Header unset ETag" /etc/apache2/conf-available/security.conf || \
    echo 'Header unset ETag' >> /etc/apache2/conf-available/security.conf

failure_message="cannot write Apache security.conf"
grep -q "^Timeout" /etc/apache2/conf-available/security.conf || \
    echo 'Timeout 60' >> /etc/apache2/conf-available/security.conf
failure_message="cannot edit apache2.conf"
sed -i 's/Options -Indexes FollowSymLinks/Options -Indexes +FollowSymLinks/g' /etc/apache2/apache2.conf
a2enconf -q security || true
failure_message="cannot wait before the next attempt"
sleep 1

# APACHE PASSWORD
# Create the Apache authentication password file
log "INFO: Create Apache Password: /var/www/..."
until htpasswd -c /etc/apache2/.htpasswd "$local_user"; do
    info "passwords empty or not matching -retry"
done

# APACHE CONFIG
# Validate Apache configuration
apache2ctl configtest || true
apachectl -t -D DUMP_INCLUDES -S || true
failure_message="cannot wait before the next attempt"
sleep 1

# CRONTAB
# Register the project startup and maintenance tasks
echo ""
log "INFO: Add Crontab Tasks..."
failure_message="cannot update the project cron file"
cron_d_set "systemctl daemon-reload" "@reboot root systemctl daemon-reload"
failure_message="cannot update the project cron file"
[ ! -f "$scr_root/hwclock.sh" ] || \
    cron_d_set "/etc/scr/hwclock.sh" "@reboot root /etc/scr/hwclock.sh"
failure_message="cannot update the project cron file"
[ ! -f "$scr_root/blackusb.sh" ] || \
    cron_d_set "/etc/scr/blackusb.sh" "@reboot root /etc/scr/blackusb.sh --off"
failure_message="cannot update the project cron file"
[ ! -f "$scr_root/cleaner.sh" ] || \
    cron_d_set "/etc/scr/cleaner.sh" "@weekly root /etc/scr/cleaner.sh"
failure_message="cannot wait before the next attempt"
sleep 1

# ENDING ###
# Disable NFS (Network File System) / NIS (Network Information Service)
if systemctl list-unit-files | grep -q '^rpcbind'; then
    systemctl stop rpcbind.service rpcbind.socket &>/dev/null || true
    systemctl disable rpcbind.service rpcbind.socket &>/dev/null || true
    systemctl mask rpcbind.service rpcbind.socket &>/dev/null || true
fi

# Restart Daemon
failure_message="cannot restart the systemd manager"
systemctl daemon-reexec &>/dev/null
# Update initramfs (optional)
#update-initramfs -u -k all
# create alias "upgrade"
failure_message="cannot add upgrade alias to .bashrc"
sudo -u "$local_user" bash -c "grep -q '^alias upgrade=' '${local_home}/.bashrc' 2>/dev/null || printf '%s\n' 'alias upgrade=\"sudo apt update && sudo apt upgrade -y && sudo apt autoremove --purge -y && sudo aptitude -y safe-upgrade && sudo sync && sudo dpkg --configure -a && sudo apt install -f -y && sudo systemctl daemon-reload && sudo updatedb && sudo update-desktop-database && { if command -v snap >/dev/null 2>&1; then sudo snap refresh; fi; }\"' >> ${local_home}/.bashrc"
failure_message="cannot add server alias to .bashrc"
sudo -u "$local_user" bash -c "grep -q '^alias server=' '${local_home}/.bashrc' 2>/dev/null || printf '%s\n' 'alias server=\"sudo /etc/scr/serverboot.sh\"' >> ${local_home}/.bashrc"
if [ -f "$scr_root/cleaner.sh" ]; then
    failure_message="cannot add cleaner alias to .bashrc"
    sudo -u "$local_user" bash -c "grep -q '^alias cleaner=' '${local_home}/.bashrc' 2>/dev/null || printf '%s\n' 'alias cleaner=\"sudo /etc/scr/cleaner.sh\"' >> ${local_home}/.bashrc"
fi
# IPv4 priority
failure_message="cannot edit gai.conf"
sed -i 's/^#\s*precedence ::ffff:0:0\/96\s\+100/precedence ::ffff:0:0\/96  100/' /etc/gai.conf
# snap
if command -v snap >/dev/null 2>&1; then
    snap unset system proxy.http || true
    snap unset system proxy.https || true
    failure_message="cannot refresh snap packages"
    retry_cmd "refresh snap packages" snap refresh snapd || { report_failure; exit 1; }
    failure_message="cannot reload systemd configuration"
    systemctl daemon-reload
    systemctl restart snapd || true
    failure_message="cannot refresh snap packages"
    retry_cmd "refresh snap packages" snap refresh || { report_failure; exit 1; }
fi
# logs
failure_message="cannot set permissions on /var/log"
chmod 755 /var/log
failure_message="cannot set owner of /var/log"
chown root:syslog /var/log

failure_message="cannot update system packages"
upgrade

echo ""
if [ -n "$alert_topic" ]; then
    echo "ntfy topic: $alert_topic"
    echo "Install free 'ntfy' app (Android/iOS) and subscribe to it"
    echo ""
fi
echo "Done. Press ENTER to Reboot"
echo "after reboot, run:"
echo "systemctl list-units --type service --state running,failed"
failure_message="cannot read the continue confirmation"
read -r enter_answer
failure_message="cannot restart the systemd manager"
systemctl daemon-reexec
failure_message="cannot reload systemd configuration"
systemctl daemon-reload
failure_message="cannot update CA certificates"
update-ca-certificates -f
systemctl reload apache2 || true
failure_message="cannot edit journald.conf"
sed -i '/^#\?SystemMaxUse=$/s/.*/SystemMaxUse=50M/' /etc/systemd/journald.conf
failure_message="cannot clean old journal files"
journalctl --vacuum-size=50M
a2query -s || true
#apt -qq -y remove --purge `deborphan --guess-all` # optional
#dpkg -l | grep "^rc" | cut -d " " -f 3 | xargs dpkg --purge &> /dev/null # optional
failure_message="cannot enter the requested directory"
cd /
failure_message="cannot remove gitfolder.py"
rm -f "$(dirname "$gp_path")/gitfolder.py"
failure_message="cannot remove the Suridata repository"
rm -rf "$(dirname "$gp_path")/suridata"
failure_message="cannot remove the Gateproxy repository"
rm -rf "$gp_path"
(sleep 2 && rm -- "$script_path") &

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: gpsetup done"
failure_message="cannot reboot the server"
reboot
