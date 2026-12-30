#!/bin/bash
# maravento.com
#
################################################################################
#
# FreeFileSync Update
# FILE: ffsupdate.sh
#
# DESCRIPTION: Downloads and silently installs the latest FreeFileSync
# release. Run as root, intended for cron/unattended use.
# The log is rewritten on each run.
#
# USAGE:
# COMMAND                 ACTION
# sudo bash ffsupdate.sh  Run (no arguments)
#
# LOG: /var/log/ffsupdate.log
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
log_file="/var/log/ffsupdate.log"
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
    local msg="$1"
    local log_msg="$(date '+%Y-%m-%d %H:%M:%S') $msg"
    echo "$log_msg" >> "$log_file" 2>/dev/null || true
    if [[ "$msg" == ERROR:* ]]; then
        echo "$log_msg" >&2
    else
        echo "$log_msg"
    fi
}

# Download a file and log the result; a failed file is removed
get_file() {
    local source_url="$1" target_file="$2" http_code curl_status
    http_code=$(curl -sL --connect-timeout 10 --speed-limit 1 --speed-time 60 -A "$user_agent" \
        -w '%{http_code}' -o "$target_file" "$source_url")
    curl_status=$?
    case "$curl_status:$http_code" in
        0:200)
            log "SAVED: $(basename "$target_file")"
            return 0 ;;
        28:*) log "TIMEOUT: $source_url" ;;
        *:200) log "PARTIAL: $source_url" ;;
        *:5*) log "BUSY: $http_code $source_url" ;;
        *:404|*:410) log "BROKEN: $http_code $source_url" ;;
        *) log "HTTP_ERROR: $http_code $source_url" ;;
    esac
    rm -f "$target_file"
    return 1
}

# Start
log "INFO: ffsupdate start..."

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
for dep in expect tcl-expect curl tar coreutils util-linux iproute2 libc-bin grep; do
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

check_ipv4_interfaces
check_internet

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------

ffs_work_dir=$(mktemp -d) || {
    log "ERROR: cannot create temporary directory -abort"
    exit 1
}
trap 'rm -rf -- "$ffs_work_dir"' EXIT
cd "$ffs_work_dir" || {
    log "ERROR: cannot enter temporary directory -abort"
    exit 1
}
ffsfile="$ffs_work_dir/FreeFileSync.tar.gz"
ffsrun="$ffs_work_dir/FreeFileSync.run"
ffspage="$ffs_work_dir/download.php"
url="https://www.freefilesync.org/download.php"
user_agent="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Ubuntu Chromium/63.0.3239.84 Chrome/63.0.3239.84 Safari/537.36"

trap 'log "ERROR: FreeFileSync installation failed -abort"; exit 1' ERR INT TERM

retry_cmd "download FreeFileSync page" get_file "$url" "$ffspage" || exit 1
link=$(grep -Pio '/download/[^"]+Linux[^"]+gz' "$ffspage") || true
if [ -z "$link" ]; then
    log "ERROR: download link missing; site may have changed -abort"
    exit 1
fi

retry_cmd "download FreeFileSync" get_file "https://www.freefilesync.org$link" "$ffsfile" || exit 1

if ! tar xf "$ffsfile" >/dev/null 2>&1; then
    log "ERROR: extraction failed; archive may be corrupt -abort"
    rm -f "$ffsfile"
    exit 1
fi

extracted=$(ls FreeFileSync*.run 2>/dev/null | head -1) || true
if [ -z "$extracted" ]; then
    log "ERROR: no FreeFileSync installer after extraction -abort"
    rm -f "$ffsfile"
    exit 1
fi

mv "$extracted" "$ffsrun"
chmod +x "$ffsrun"

if /usr/bin/expect -f /dev/stdin "$ffsrun" "$log_file" <<'EOF'
proc installer_error {message} {
    set line "[clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}] ERROR: $message -abort"
    puts stderr $line
    catch {
        set output [open [lindex $::argv 1] a]
        puts $output $line
        close $output
    }
    exit 65
}
set timeout 120
log_user 0
spawn [lindex $argv 0]
log_user 1
expect {
    -re {Accept[^\r\n]*license[^\r\n]*\[y/n/s\]} {
        send -- "y\r"
    }
    timeout {
        installer_error "license prompt timed out"
    }
    eof {
        installer_error "installer exited before license prompt"
    }
}
expect {
    -exact "to begin installation:" {
        send -- "\r"
    }
    timeout {
        installer_error "installation prompt timed out"
    }
    eof {
        installer_error "installer exited before installation"
    }
}
expect {
    eof {}
    timeout {
        installer_error "installation timed out"
    }
}
set result [wait]
if {[lindex $result 2] != 0 || [llength $result] > 4} {
    installer_error "cannot read installer exit status"
}
if {[lindex $result 3] != 0} {
    installer_error "installer failed with code [lindex $result 3]"
}
exit 0
EOF
then
    :
else
    expect_rc=$?
    if (( expect_rc != 65 )); then
        log "ERROR: Expect failed (rc=$expect_rc) -abort"
    fi
    exit 1
fi

rm -f "$ffsfile" "$ffsrun"

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# End
log "INFO: ffsupdate done"
