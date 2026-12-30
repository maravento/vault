#!/bin/bash
# maravento.com
#
################################################################################
#
# UniFi Setup - Installer / Uninstaller / Updater for Ubuntu
# FILE: unifisetup.sh
#
# DESCRIPTION:
# Installs, updates, and removes UniFi Network Application and UniFi OS
# Server on Ubuntu, using Ubiquiti's own official release catalog to detect
# and download versions. Menu-driven with no arguments, or scriptable with
# a direct action argument. Only considers NICs with an IPv4 address
# assigned; IPv6-only interfaces are not detected.
# Status checks local installation and service state without online queries.
# The log is rewritten on each run.
#
# USAGE:
# COMMAND                                       ACTION
# sudo bash unifisetup.sh                       Interactive menu
# sudo bash unifisetup.sh --install network     Install
# sudo bash unifisetup.sh --install osserver    Install
# sudo bash unifisetup.sh --update network      Update
# sudo bash unifisetup.sh --update osserver     Update
# sudo bash unifisetup.sh --uninstall network   Uninstall
# sudo bash unifisetup.sh --uninstall osserver  Uninstall
# sudo bash unifisetup.sh --status              Show status
# sudo bash unifisetup.sh -h                    Show usage
# sudo bash unifisetup.sh --help                Show usage
#
# LOG: unifisetup.log, next to this script
#
# --install network and --update network set UniFi's JRE as the system
# default java. Uninstalling UniFi does not change the default java back.
# To change it manually:
# sudo update-alternatives --config java   Choose the default java
# sudo update-alternatives --auto java     Back to automatic selection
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

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock") || {
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
    exit 1
}
exec 200>"$script_lock"
if ! flock -n 200; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: script $(basename "$0") is already running -abort" >&2
    exit 1
fi

# logging
script_dir="$(cd "$(dirname "$0")" && pwd)"
log_file="${script_dir}/unifisetup.log"
{ > "$log_file"; } 2>/dev/null || true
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

log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then echo "$msg" >&2; else echo "$msg"; fi
}

info() { log "INFO: $*"; }
warn() { log "WARNING: $*"; }
err() { log "ERROR: $*"; }
abort() { err "$*"; exit 1; }

# Download a file and log the result; a failed file is removed
get_file() {
    local source_url="$1" target_file="$2" http_code curl_status
    http_code=$(curl -sL --retry 2 --connect-timeout 10 -w '%{http_code}' -o "$target_file" "$source_url")
    curl_status=$?
    case "$http_code" in
        200)
            if [ "$curl_status" -eq 0 ]; then
                log "SAVED: $(basename "$target_file")"
                return 0
            fi
            log "PARTIAL: $source_url" ;;
        000) log "TIMEOUT: $source_url" ;;
        5*) log "BUSY: $http_code $source_url" ;;
        404|410) log "BROKEN: $http_code $source_url" ;;
        *) log "HTTP_ERROR: $http_code $source_url" ;;
    esac
    rm -f "$target_file"
    return 1
}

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

# ------------------------------------------------------------------------------
# OWN VALUES
# ------------------------------------------------------------------------------

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

# Values this script declares itself -- not read from any .env
downloads_api="https://download.svc.ui.com/v1/software-downloads"
work_dir="${script_dir}/unifisetup-work"
downloads_json="${work_dir}/downloads.json"
min_major="24"
min_minor="04"

# ------------------------------------------------------------------------------
# PLATFORM
# ------------------------------------------------------------------------------

select_lan_interface() {
    local -a ifaces
    local iface_index choice addrs
    mapfile -t ifaces < <(list_ipv4_ifaces)
    if [ "${#ifaces[@]}" -eq 0 ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no active interface with global IPv4 -abort" >&2
        return 1
    fi
    if [ "${#ifaces[@]}" -eq 1 ]; then
        lan_iface_answer="${ifaces[0]}"
        return 0
    fi
    echo "" >&2
    echo "==== Available LAN Interfaces ====" >&2
    for iface_index in "${!ifaces[@]}"; do
        addrs=$(ip -4 -o addr show dev "${ifaces[$iface_index]}" scope global | awk '{print $4}' | paste -sd' ')
        printf ' [%d] %s (UP, %s)\n' "$((iface_index+1))" "${ifaces[$iface_index]}" "$addrs" >&2
    done
    while true; do
        read -r -p "Select LAN Interface [1-${#ifaces[@]}]: " choice || {
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot read LAN selection -abort" >&2
            return 1
        }
        echo "" >&2
        if [[ "$choice" =~ $UH_UINT ]] && [ "${#choice}" -le 5 ] \
            && [ "$choice" -ge 1 ] && [ "$choice" -le "${#ifaces[@]}" ]; then
            lan_iface_answer="${ifaces[$((choice-1))]}"
            return 0
        fi
        info "invalid LAN interface selection -retry" >&2
    done
}

select_lan_address() {
    local iface="$1" choice address_index
    local -a addresses
    mapfile -t addresses < <(ip -4 -o addr show dev "$iface" scope global | awk '{print $4}')
    if [ "${#addresses[@]}" -eq 0 ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: LAN has no global IPv4 -abort" >&2
        return 1
    fi
    if [ "${#addresses[@]}" -eq 1 ]; then
        lan_cidr_answer="${addresses[0]}"
        return 0
    fi
    echo "" >&2
    echo "==== Available LAN IPv4 Addresses ====" >&2
    for address_index in "${!addresses[@]}"; do
        printf ' [%d] %s\n' "$((address_index+1))" "${addresses[$address_index]}" >&2
    done
    while true; do
        read -r -p "Select LAN IPv4 [1-${#addresses[@]}]: " choice || {
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot read IPv4 selection -abort" >&2
            return 1
        }
        echo "" >&2
        if [[ "$choice" =~ $UH_UINT ]] && [ "${#choice}" -le 5 ] \
            && [ "$choice" -ge 1 ] && [ "$choice" -le "${#addresses[@]}" ]; then
            lan_cidr_answer="${addresses[$((choice-1))]}"
            return 0
        fi
        info "invalid LAN IPv4 selection -retry" >&2
    done
}

get_server_address() {
    select_lan_interface || return 1
    select_lan_address "$lan_iface_answer" || return 1
    printf '%s\n' "${lan_cidr_answer%/*}"
}

os_check() {
    if [ ! -f /etc/os-release ]; then
        err "/etc/os-release not found, cannot detect OS -abort"
        exit 1
    fi

    # shellcheck disable=SC1091
    . /etc/os-release

    if [ "${ID:-}" != "ubuntu" ]; then
        warn "[1/2] Ubuntu required; detected ${ID:-unknown}"
        warn "[2/2] continuing anyway -alert"
    fi

    if [ "$(printf '%s\n' "${VERSION_ID:-0}" "${min_major}.${min_minor}" | sort -V | head -n1)" != "${min_major}.${min_minor}" ]; then
        warn "[1/2] untested below Ubuntu ${min_major}.${min_minor}"
        warn "[2/2] Ubuntu ${VERSION_ID:-unknown} untested -alert"
    fi

    os_codename="${VERSION_CODENAME:-noble}"
    info "Ubuntu ${VERSION_ID:-unknown} (${os_codename}) detected"
}

arch_check() {
    architecture="$(dpkg --print-architecture)"
    case "${architecture}" in
        amd64) osserver_arch="x64" ;;
        arm64) osserver_arch="arm64" ;;
        *)
            err "unsupported architecture: ${architecture} -abort"
            exit 1
            ;;
    esac
}

# ------------------------------------------------------------------------------
# PREFLIGHT CHECKS
# ------------------------------------------------------------------------------

# awk is a command, not a package: check it before its first use
command -v awk >/dev/null 2>&1 || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: awk not found -abort" >&2; exit 1; }

# dependencies the script itself needs, including the tools it uses to
# install UniFi; UniFi's own packages are installed by install_network/osserver
net_checked=0
for dep in coreutils findutils util-linux procps grep sed iproute2 libc-bin curl gnupg jq ca-certificates apt-transport-https; do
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

ensure_prereqs() {
    if ! { mkdir -p /etc/apt/keyrings && mkdir -p -m 700 "${work_dir}"; }; then
        err "cannot create prerequisite directories -abort"
        exit 1
    fi
}

# ------------------------------------------------------------------------------
# VERSIONS
# ------------------------------------------------------------------------------

fetch_downloads_json() {
    log "INFO: Fetching official Ubiquiti release catalog..."
    if ! get_file "${downloads_api}" "${downloads_json}"; then
        err "release catalog download failed -abort"
        exit 1
    fi
}

# Populates: latest_network_version, latest_network_url
get_latest_network() {
    local row
    row="$(jq -r '.downloads[] | select(.name | test("^UniFi Network Application [0-9.]+ for Debian/Ubuntu$")) | [.version, .file_url] | @tsv' "${downloads_json}" | sort -k1,1V | tail -n1)"
    latest_network_version="$(echo "$row" | cut -f1)"
    latest_network_url="$(echo "$row" | cut -f2)"
}

# Populates: latest_osserver_version, latest_osserver_url
get_latest_osserver() {
    local row
    row="$(jq -r --arg arch "${osserver_arch}" '.downloads[] | select(.name | test("^UniFi OS Server [0-9.]+ for Linux \\(" + $arch + "\\)$")) | [.version, .file_url] | @tsv' "${downloads_json}" | sort -k1,1V | tail -n1)"
    latest_osserver_version="$(echo "$row" | cut -f1)"
    latest_osserver_url="$(echo "$row" | cut -f2)"
}

# Populates: installed_network_version ("" if not installed)
get_installed_network() {
    installed_network_version="$(dpkg-query -W -f='${Version}' unifi 2>/dev/null | cut -d'-' -f1 || true)"
    # a removed package with only its settings left counts as not installed
    if [ "$(dpkg-query -W -f='${db:Status-Status}' unifi 2>/dev/null)" = config-files ]; then
        installed_network_version=""
    fi
}

# Populates: installed_osserver_version ("" if not installed)
get_installed_osserver() {
    installed_osserver_version=""
    if [ -f /var/lib/uosserver/server.conf ]; then
        installed_osserver_version="$(grep -m1 -E '^(APP_VERSION|UOS_SERVER_VERSION)=' /var/lib/uosserver/server.conf 2>/dev/null | cut -d'=' -f2 || true)"
    fi
}

# ------------------------------------------------------------------------------
# REPOSITORIES
# ------------------------------------------------------------------------------

install_repo_key() {
    local url="$1" key_file="$2" key_tmp
    key_tmp=$(mktemp "${key_file}.XXXXXX") || return 1
    if ! curl -fsSL "$url" | gpg --dearmor > "$key_tmp" 2>>"$log_file" ||
       ! chmod 644 "$key_tmp" ||
       ! mv -fT -- "$key_tmp" "$key_file"; then
        rm -f -- "$key_tmp"
        return 1
    fi
}

ensure_mongodb_repo() {
    if [ -f /etc/apt/sources.list.d/mongodb-org-8.0.list ]; then
        return 0
    fi
    log "INFO: Adding MongoDB 8.0 repository..."
    if ! install_repo_key https://pgp.mongodb.com/server-8.0.asc /etc/apt/keyrings/mongodb-server-8.0.gpg; then
        err "failed to add MongoDB repository key -abort"
        return 1
    fi
    # "noble" is intentionally fixed, not the detected codename: MongoDB only
    # publishes an apt suite per supported Ubuntu LTS, not per release. Every
    # codename this script supports (24.04+) maps to the "noble" suite until
    # MongoDB ships one for a newer LTS.
    echo "deb [ arch=amd64,arm64 signed-by=/etc/apt/keyrings/mongodb-server-8.0.gpg ] https://repo.mongodb.org/apt/ubuntu noble/mongodb-org/8.0 multiverse" \
        > /etc/apt/sources.list.d/mongodb-org-8.0.list
}

ensure_adoptium_repo() {
    if [ -f /etc/apt/sources.list.d/adoptium.list ]; then
        return 0
    fi
    log "INFO: Adding Adoptium (Temurin) repository..."

    # Adoptium doesn't always have a suite for a brand-new Ubuntu release
    # yet. Check its dists listing first
    # and fall back to noble, our guaranteed-supported baseline, if the
    # detected codename isn't published there.
    local adoptium_codename="${os_codename}"
    if ! curl -fsSL "https://packages.adoptium.net/artifactory/deb/dists/" \
        | sed -e 's/<[^>]*>//g' -e '/^$/d' | awk '{print $1}' | sed 's#/$##' \
        | grep -iq "^${adoptium_codename}$"; then
        info "Adoptium suite requested: ${adoptium_codename}"
        warn "Adoptium suite missing; using noble -fallback"
        adoptium_codename="noble"
    fi

    if ! install_repo_key https://packages.adoptium.net/artifactory/api/gpg/key/public /etc/apt/keyrings/packages-adoptium.gpg; then
        err "failed to add Adoptium repository key -abort"
        return 1
    fi
    echo "deb [signed-by=/etc/apt/keyrings/packages-adoptium.gpg] https://packages.adoptium.net/artifactory/deb ${adoptium_codename} main" \
        > /etc/apt/sources.list.d/adoptium.list
}

# Sets: java_package, needs_adoptium (true/false)
determine_java_package() {
    local major minor
    major="$(echo "$1" | cut -d'.' -f1)"
    minor="$(echo "$1" | cut -d'.' -f2)"

    if [ "$major" -gt 10 ] || { [ "$major" -eq 10 ] && [ "$minor" -ge 1 ]; }; then
        if apt-cache search --names-only '^openjdk-25-jre-headless$' | grep -q .; then
            java_package="openjdk-25-jre-headless"
            needs_adoptium="false"
        else
            java_package="temurin-25-jre"
            needs_adoptium="true"
        fi
    elif [ "$major" -eq 9 ] || [ "$major" -eq 10 ]; then
        java_package="openjdk-21-jre-headless"
        needs_adoptium="false"
    else
        java_package="openjdk-17-jre-headless"
        needs_adoptium="false"
    fi
}

# ------------------------------------------------------------------------------
# NETWORK
# ------------------------------------------------------------------------------

install_network() {
    local target_version="$1"
    local target_url="$2"

    # The default java and the Java keystore are system-wide: ask first.
    # Runs for both --install and --update, which share this function.
    local existing_configs=() config_answer
    [ -n "$(update-alternatives --list java 2>/dev/null)" ] && existing_configs+=("default java (update-alternatives)")
    [ -e /etc/ssl/certs/java/cacerts ] && existing_configs+=("/etc/ssl/certs/java/cacerts")
    if [ "${#existing_configs[@]}" -gt 0 ]; then
        echo "unifisetup will modify these existing configurations:"
        printf ' %s\n' "${existing_configs[@]}"
        read -r -p "Continue with these changes? [y/N]: " config_answer || config_answer=""
        case "${config_answer,,}" in
            y|yes) ;;
            *) info "installation cancelled"; log "INFO: unifisetup done"; exit 0 ;;
        esac
    fi

    if ! ensure_mongodb_repo; then
        return 1
    fi

    log "INFO: Updating apt package lists..."
    retry_cmd "update package lists" apt-get update -qq >>"$log_file" 2>&1 || {
        err "cannot update package lists -abort"
        return 1
    }

    # Needs a populated apt cache to know if openjdk-25 is available,
    # otherwise it always falls back to Adoptium on a fresh install.
    determine_java_package "${target_version}"
    if [ "${needs_adoptium}" = "true" ]; then
        if ! ensure_adoptium_repo; then
            return 1
        fi
        retry_cmd "update package lists" apt-get update -qq >>"$log_file" 2>&1 || {
            err "cannot update package lists -abort"
            return 1
        }
    fi

    log "INFO: Installing Java runtime (${java_package})..."
    if ! retry_cmd "install packages" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${java_package}" ca-certificates-java >>"$log_file" 2>&1; then
        err "failed to install ${java_package} -abort"
        return 1
    fi

    # Pin this JRE as the default "java" in PATH, instead of trusting
    # update-alternatives' auto-priority -- another JRE on this host
    # (e.g. for a different app) could otherwise end up as the default
    # that UniFi's service picks up.
    local java_bin
    java_bin="$(dpkg -L "${java_package}" 2>/dev/null | grep -E '/bin/java$' | head -n1)"
    if [ -n "${java_bin}" ]; then
        info "Setting ${java_package} as default java"
        update-alternatives --set java "${java_bin}" >>"$log_file" 2>&1 || {
            err "cannot set default Java -abort"
            return 1
        }
    else
        err "cannot locate Java binary for ${java_package} -abort"
        return 1
    fi

    # ca-certificates-java can leave a fresh JRE's cacerts keystore empty
    # or half-built (a known Debian/Ubuntu packaging bug), which breaks
    # UniFi's own outbound HTTPS calls. Rebuild it from scratch.
    log "INFO: Refreshing CA certificates for Java..."
    rm -f /etc/ssl/certs/java/cacerts 2>/dev/null
    if update-ca-certificates -f >>"$log_file" 2>&1; then
        mkdir -p /etc/ssl/certs/java
        printf '\xfe\xed\xfe\xed\x00\x00\x00\x02\x00\x00\x00\x00\xe2\x68\x6e\x45\xfb\x43\xdf\xa4\xd9\x92\xdd\x41\xce\xb6\xb2\x1c\x63\x30\xd7\x92' \
            > /etc/ssl/certs/java/cacerts
        if [ -x /var/lib/dpkg/info/ca-certificates-java.postinst ]; then
            /var/lib/dpkg/info/ca-certificates-java.postinst configure >>"$log_file" 2>&1 || true
        fi
    else
        warn "failed to refresh CA certificates -alert"
    fi

    local deb_file="${work_dir}/unifi_${target_version}_all.deb"
    log "INFO: Downloading UniFi Network ${target_version}..."
    if ! get_file "${target_url}" "${deb_file}"; then
        err "UniFi Network package download failed -abort"
        return 1
    fi

    log "INFO: Installing UniFi Network ${target_version}..."
    if retry_cmd "install packages" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold' "${deb_file}" >>"$log_file" 2>&1; then
        info "UniFi Network ${target_version} installed"
    else
        err "UniFi Network package installation failed -abort"
        rm -f "${deb_file}"
        return 1
    fi
    rm -f "${deb_file}"
}

action_install_network() {
    get_installed_network
    if [ -n "${installed_network_version}" ]; then
        info "UniFi Network v${installed_network_version} installed"
        err "use update instead -abort"
        return 1
    fi
    get_installed_osserver
    if [ -n "${installed_osserver_version}" ]; then
        info "UniFi OS Server version: ${installed_osserver_version}"
        err "remove UniFi OS Server first -abort"
        return 1
    fi
    get_latest_network
    if [ -z "${latest_network_version}" ]; then
        err "latest UniFi Network version unavailable -abort"
        return 1
    fi
    if install_network "${latest_network_version}" "${latest_network_url}"; then
        echo ""
        local server_address
        server_address=$(get_server_address) || return 1
        info "UniFi Network URL: https://${server_address}:8443"
    else
        return 1
    fi
}

action_update_network() {
    get_installed_network
    if [ -z "${installed_network_version}" ]; then
        err "UniFi Network not installed; use install -abort"
        return 1
    fi
    get_latest_network
    if [ -z "${latest_network_version}" ]; then
        err "latest UniFi Network version unavailable -abort"
        return 1
    fi
    if dpkg --compare-versions "${installed_network_version}" ge "${latest_network_version}"; then
        info "UniFi Network v${installed_network_version} is current"
        return 0
    fi
    install_network "${latest_network_version}" "${latest_network_url}"
}

# Backs up the latest UniFi autobackup (.unf), the same format UniFi itself generates
backup_network_config() {
    local autobackup_dir
    autobackup_dir="$(grep -s '^autobackup\.dir=' /usr/lib/unifi/data/system.properties 2>/dev/null | cut -d'=' -f2-)"
    autobackup_dir="${autobackup_dir:-/usr/lib/unifi/data/backup/autobackup}"

    local latest_unf candidates=""
    if [ -d "${autobackup_dir}" ]; then
        candidates="$(find "${autobackup_dir}" -type f -name '*.unf' \
            -printf '%T@ %p\n' 2>/dev/null)" || {
            err "cannot search UniFi autobackups -abort"
            return 1
        }
    fi
    latest_unf="$(printf '%s\n' "$candidates" |
        sort -nr | head -n1 | cut -d' ' -f2-)"

    if [ -z "${latest_unf}" ]; then
        err "[1/2] UniFi Network: no .unf autobackup found"
        err "[2/2] uninstall stopped, nothing removed -abort"
        return 1
    fi

    local dest tmp_dir
    dest="${script_dir}/unifi-backup-$(basename "${latest_unf}")"
    tmp_dir="$(mktemp -d "${dest}.XXXXXX" 2>>"$log_file")" || {
        err "cannot create temporary backup directory -abort"
        return 1
    }

    if { [ ! -e "${dest}" ] ||
            cp --attributes-only -p -- "${dest}" "${tmp_dir}/backup" 2>>"$log_file"; } &&
        cp -- "${latest_unf}" "${tmp_dir}/backup" 2>>"$log_file" &&
        mv -T -- "${tmp_dir}/backup" "${dest}" 2>>"$log_file"; then
        rmdir -- "${tmp_dir}" 2>>"$log_file"
        info "Backup saved: ${dest}"
    else
        err "UniFi Network backup could not be saved -abort"
        rm -f -- "${tmp_dir}/backup"
        rmdir -- "${tmp_dir}" 2>>"$log_file"
        return 1
    fi
}

action_uninstall_network() {
    # version of the package, installed or with only its settings left
    installed_network_version="$(dpkg-query -W -f='${Version}' unifi 2>/dev/null | cut -d'-' -f1 || true)"
    if [ -z "${installed_network_version}" ]; then
        info "UniFi Network not installed, nothing to remove"
        return 0
    fi

    read -rp "Remove UniFi Network Application ${installed_network_version}? (y/N) " confirm
    case "$confirm" in
        [Yy]*) ;;
        *) info "Uninstall cancelled by user"; return 0 ;;
    esac

    echo "Back up current configuration (latest .unf autobackup)"
    read -rp "before removing? (y/N) " do_backup
    case "$do_backup" in
        [Yy]*) backup_network_config || return 1 ;;
    esac

    local remove_mongo="n"
    local mongo_failed="no"
    read -rp "Remove MongoDB? Other apps may use it (y/N) " remove_mongo

    local was_active="no"
    systemctl is-active --quiet unifi && was_active="yes"
    systemctl stop unifi 2>/dev/null || true

    log "INFO: Purging unifi package..."
    DEBIAN_FRONTEND=noninteractive apt-get purge -y -qq unifi >>"$log_file" 2>&1 || {
        err "cannot purge unifi package, uninstall aborted -abort"
        if [ "${was_active}" = "yes" ]; then
            systemctl start unifi >>"$log_file" 2>&1 ||
                warn "cannot restart unifi -alert"
        fi
        return 1
    }

    case "$remove_mongo" in
        [Yy]*)
            log "INFO: Purging MongoDB packages..."
            if DEBIAN_FRONTEND=noninteractive apt-get purge -y -qq 'mongodb-org*' >>"$log_file" 2>&1; then
                rm -rf /var/lib/mongodb /etc/mongod.conf* /var/log/mongodb
                rm -f /etc/apt/sources.list.d/mongodb-org-8.0.list /etc/apt/keyrings/mongodb-server-8.0.gpg
            else
                warn "MongoDB purge failed; its data is kept -alert"
                mongo_failed="yes"
            fi
            ;;
    esac

    rm -rf /usr/lib/unifi /var/log/unifi

    if [ "${mongo_failed}" = "yes" ]; then
        err "UniFi Network removed; MongoDB packages remain -abort"
        return 1
    fi

    info "UniFi Network removed"
    info "Java and Adoptium repo kept; other apps may need them"
}

# ------------------------------------------------------------------------------
# OS SERVER
# ------------------------------------------------------------------------------

ensure_osserver_prereqs() {
    local pkgs=(podman slirp4netns uidmap dbus libpam-systemd)
    local missing=()
    for pkg in "${pkgs[@]}"; do
        [[ "$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null)" == *"ok installed"* ]] || missing+=("$pkg")
    done
    if [ "${#missing[@]}" -gt 0 ]; then
        log "INFO: Installing UniFi OS Server prerequisites..."
        retry_cmd "install packages" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}" >>"$log_file" 2>&1
    fi
}

install_osserver() {
    local target_version="$1"
    local target_url="$2"

    ensure_osserver_prereqs || return 1

    local installer_file="${work_dir}/uosserver-${target_version}"
    log "INFO: Downloading UniFi OS Server ${target_version}..."
    info "This is a large file, it may take a while"
    if ! get_file "${target_url}" "${installer_file}"; then
        err "UniFi OS Server download failed -abort"
        return 1
    fi

    chmod +x "${installer_file}"

    log "INFO: Running UniFi OS Server installer..."
    if "${installer_file}" --non-interactive --force-install 200>&- >>"$log_file" 2>&1; then
        info "OS Server ${target_version} installed"
    else
        err "UniFi OS Server installer failed -abort"
        rm -f "${installer_file}"
        return 1
    fi
    rm -f "${installer_file}"
}

action_install_osserver() {
    get_installed_osserver
    if [ -n "${installed_osserver_version}" ]; then
        info "UniFi OS Server v${installed_osserver_version} installed"
        err "use update instead -abort"
        return 1
    fi
    get_installed_network
    if [ -n "${installed_network_version}" ]; then
        info "UniFi Network version: ${installed_network_version}"
        err "remove UniFi Network first -abort"
        return 1
    fi
    get_latest_osserver
    if [ -z "${latest_osserver_version}" ]; then
        err "latest UniFi OS Server version unavailable -abort"
        return 1
    fi
    if install_osserver "${latest_osserver_version}" "${latest_osserver_url}"; then
        echo ""
        local server_address
        server_address=$(get_server_address) || return 1
        info "UniFi OS Server URL: https://${server_address}:11443"
    else
        return 1
    fi
}

action_update_osserver() {
    get_installed_osserver
    if [ -z "${installed_osserver_version}" ]; then
        err "OS Server not installed; use install -abort"
        return 1
    fi
    get_latest_osserver
    if [ -z "${latest_osserver_version}" ]; then
        err "latest UniFi OS Server version unavailable -abort"
        return 1
    fi
    if dpkg --compare-versions "${installed_osserver_version}" ge "${latest_osserver_version}"; then
        info "UniFi OS Server v${installed_osserver_version} is current"
        return 0
    fi
    info "OS Server current: ${installed_osserver_version}"
    info "OS Server target: ${latest_osserver_version}"
    install_osserver "${latest_osserver_version}" "${latest_osserver_url}"
}

# UniFi OS Server has no on-disk backup file to reuse: its UI generates the
# .unifi backup on demand and streams it straight to the browser, it never
# persists a copy server-side (unlike UniFi Network Application's .unf
# autobackups). So the only thing we can back up here is its persistent
# state directory, /var/lib/uosserver.
backup_osserver_config() {
    if [ ! -d /var/lib/uosserver ]; then
        warn "uosserver data dir missing; backup skipped -alert"
        return 0
    fi
    local dest tmp_dir
    dest="${script_dir}/uosserver-backup-${installed_osserver_version}-$(date +%Y%m%d%H%M%S).tar.gz"
    tmp_dir="$(mktemp -d "${dest}.XXXXXX" 2>>"$log_file")" || {
        err "cannot create temporary backup directory -abort"
        return 1
    }

    if { [ ! -e "${dest}" ] ||
            cp --attributes-only -p -- "${dest}" "${tmp_dir}/backup" 2>>"$log_file"; } &&
        tar -czf "${tmp_dir}/backup" -C /var/lib uosserver 2>>"$log_file" &&
        mv -T -- "${tmp_dir}/backup" "${dest}" 2>>"$log_file"; then
        rmdir -- "${tmp_dir}" 2>>"$log_file"
        info "Backup saved: ${dest}"
    else
        warn "UniFi OS Server backup could not be saved -alert"
        rm -f -- "${tmp_dir}/backup"
        rmdir -- "${tmp_dir}" 2>>"$log_file"
        return 1
    fi
}

action_uninstall_osserver() {
    get_installed_osserver
    if [ -z "${installed_osserver_version}" ]; then
        info "OS Server not installed, nothing to remove"
        return 0
    fi

    read -rp "Remove UniFi OS Server ${installed_osserver_version}? (y/N) " confirm
    case "$confirm" in
        [Yy]*) ;;
        *) info "Uninstall cancelled by user"; return 0 ;;
    esac

    local unit_path
    unit_path="$(systemctl show -p FragmentPath --value uosserver 2>/dev/null || true)"

    # Quiesce before the backup, recording whether it was running: a failed
    # backup below must leave the service exactly as it was found. Stopping
    # the unit stops its container, and starting it back brings the
    # container up again. The disable and
    # the container removal come after the backup.
    local was_active="no"
    systemctl is-active --quiet uosserver && was_active="yes"
    if ! systemctl stop uosserver >>"$log_file" 2>&1; then
        err "[1/2] cannot stop uosserver, uninstall aborted"
        err "[2/2] systemctl status uosserver -abort"
        return 1
    fi
    # A successful stop is not proof on its own, so the state is read back.
    # Aborting while the unit is still up leaves the service exactly as it
    # was found, so there is nothing to restore.
    if systemctl is-active --quiet uosserver; then
        err "[1/2] uosserver active after stop; uninstall aborted"
        err "[2/2] systemctl status uosserver -abort"
        return 1
    fi

    read -rp "Back up /var/lib/uosserver (not a .unifi file) before removing? (y/N) " do_backup
    case "$do_backup" in
        [Yy]*) backup_osserver_config || {
            err "uosserver backup failed; uninstall stopped -abort"
            if [ "${was_active}" = "yes" ]; then
                systemctl start uosserver >>"$log_file" 2>&1 ||
                    warn "cannot restart uosserver -alert"
            fi
            return 1
        } ;;
    esac

    systemctl disable --now uosserver >>"$log_file" 2>&1 || true

    if id -u uosserver >/dev/null 2>&1; then
        runuser -u uosserver -- podman stop -a 2>/dev/null || true
        runuser -u uosserver -- podman rm -fa 2>/dev/null || true
        # Rootless podman keeps a "systemd --user" instance alive via
        # linger, so containers survive without a login session. That
        # instance holds the uosserver UID open until it's torn down,
        # which blocks userdel below.
        loginctl disable-linger uosserver 2>/dev/null || true
        loginctl terminate-user uosserver 2>/dev/null || true
        sleep 2
        pkill -u uosserver 2>/dev/null || true
        sleep 1
        pkill -9 -u uosserver 2>/dev/null || true
    fi

    if [ -n "${unit_path}" ] && [ -f "${unit_path}" ]; then
        rm -f "${unit_path}"
    fi
    systemctl daemon-reload

    rm -rf /var/lib/uosserver

    if id -u uosserver >/dev/null 2>&1; then
        if ! userdel -r uosserver 2>>"$log_file"; then
            warn "userdel uosserver failed, see unifisetup.log -alert"
        fi
    fi
    if getent group uosserver >/dev/null 2>&1; then
        if ! groupdel uosserver 2>>"$log_file"; then
            warn "could not remove group uosserver -alert"
        fi
    fi

    info "OS Server removed"
}

# ------------------------------------------------------------------------------
# STATUS
# ------------------------------------------------------------------------------

action_status() {
    local unit label properties load_state active_state key value query_status
    local installed

    if [ "$(dpkg-query -W -f='${db:Status-Status}' systemd 2>/dev/null)" != installed ]; then
        err "dependency 'systemd' is not installed -abort"
        return 1
    fi
    if ! command -v systemctl >/dev/null 2>&1; then
        err "systemctl command not found -abort"
        return 1
    fi

    for unit in unifi.service uosserver.service; do
        installed=0
        case "$unit" in
            unifi.service)
                label="UniFi Network"
                if [ "$(dpkg-query -W -f='${db:Status-Status}' unifi 2>/dev/null)" = installed ]; then
                    installed=1
                fi
                ;;
            uosserver.service)
                label="UniFi OS Server"
                [ -f /var/lib/uosserver/server.conf ] && installed=1
                ;;
        esac

        query_status=0
        properties="$(systemctl show "$unit" --property=LoadState --property=ActiveState 2>/dev/null)" || query_status=$?
        load_state=""
        active_state=""
        while IFS='=' read -r key value; do
            case "$key" in
                LoadState) load_state="$value" ;;
                ActiveState) active_state="$value" ;;
            esac
        done <<< "$properties"

        if [ "$load_state" = not-found ]; then
            if [ "$installed" -eq 1 ]; then
                info "$label: not running ($unit not found)"
            else
                info "$label: not installed"
            fi
            continue
        fi
        if [ "$query_status" -ne 0 ]; then
            err "cannot read $unit state -abort"
            return 1
        fi
        case "$load_state" in
            loaded|masked|error|bad-setting) ;;
            *)
                err "$unit: cannot determine unit load state -abort"
                return 1
                ;;
        esac
        case "$active_state" in
            active|reloading) info "$label: running" ;;
            inactive|maintenance) info "$label: not running" ;;
            failed) info "$label: not running (failed)" ;;
            activating) info "$label: starting" ;;
            deactivating) info "$label: stopping" ;;
            *)
                err "$unit: cannot determine service state -abort"
                return 1
                ;;
        esac
    done
}

run_action() {
    case "$1" in
        action_status|action_uninstall_network|action_uninstall_osserver) ;;
        *)
            check_ipv4_interfaces
            check_internet
            ensure_prereqs
            fetch_downloads_json
            ;;
    esac
    "$1"
}

# ------------------------------------------------------------------------------
# MENU
# ------------------------------------------------------------------------------

menu() {
    while true; do
        echo ""
        echo "==== UniFi Setup ===="
        echo "1. Install UniFi Network Application"
        echo "2. Install UniFi OS Server"
        echo "3. Update UniFi Network Application"
        echo "4. Update UniFi OS Server"
        echo "5. Uninstall UniFi Network Application"
        echo "6. Uninstall UniFi OS Server"
        echo "7. Show local installation and service status"
        echo "8. Exit"
        read -rp "Select an option (1-8) [8]: " choice || return 1
        echo ""
        if [ -z "$choice" ]; then
            info "no option selected, exit -skip"
            choice=8
        fi
        case "$choice" in
            1) run_action action_install_network || exit 1; break ;;
            2) run_action action_install_osserver || exit 1; break ;;
            3) run_action action_update_network || exit 1; break ;;
            4) run_action action_update_osserver || exit 1; break ;;
            5) run_action action_uninstall_network || exit 1; break ;;
            6) run_action action_uninstall_osserver || exit 1; break ;;
            7) run_action action_status || exit 1; break ;;
            8) break ;;
            *) info "invalid option -retry" ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

action="${1:-}"
component="${2:-}"
case "$action:$component" in
    :|--status:|--help:|-h:) ;;
    --install:network|--install:osserver|--update:network|--update:osserver|--uninstall:network|--uninstall:osserver) ;;
    *)
        err "invalid option -abort"
        echo "Usage: $0 [--install|--update|--uninstall] {network|osserver}"
        echo "       $0 [--status|--help]"
        exit 1
        ;;
esac
if [ "$action" = --help ] || [ "$action" = -h ]; then
    echo "Usage: $0 [--install|--update|--uninstall] {network|osserver}"
    echo "       $0 [--status|--help]"
    echo "Without arguments, opens the interactive menu"
    exit 0
fi

# Start
log "INFO: unifisetup start..."

os_check
arch_check

case "$action:$component" in
    --install:network) run_action action_install_network || exit 1 ;;
    --install:osserver) run_action action_install_osserver || exit 1 ;;
    --update:network) run_action action_update_network || exit 1 ;;
    --update:osserver) run_action action_update_osserver || exit 1 ;;
    --uninstall:network) run_action action_uninstall_network || exit 1 ;;
    --uninstall:osserver) run_action action_uninstall_osserver || exit 1 ;;
    --status:) run_action action_status || exit 1 ;;
    :) menu || exit 1 ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: unifisetup done"
