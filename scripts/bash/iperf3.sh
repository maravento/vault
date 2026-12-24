#!/bin/bash
# maravento.com
#
################################################################################
#
# iperf3 LAN Performance Test
# FILE: iperf3.sh
#
# DESCRIPTION: Interactive LAN throughput and latency tester (ping/TCP/UDP).
# Prompts for the local interface, target server IPs, duration and
# parallel streams; the iperf3 server must already be running on each
# target. Not run as root.
#
# USAGE:
# COMMAND         ACTION
# bash iperf3.sh  Run (no arguments)
#
# OUTPUT: logs saved under ./iperf3_logs/
#
################################################################################

set -uo pipefail

# no-root check
if [ "$(id -u)" == "0" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: This script should not be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

# awk is a command, not a package: check it before its first use
command -v awk >/dev/null 2>&1 || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: awk not found -abort" >&2; exit 1; }

# dependencies
for dep in iperf3 iputils-ping iproute2 coreutils sed curl; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: dependency '$dep' is not installed -abort" >&2
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - one variable per thing validated; use directly with =~
UH_IPV4='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$'
UH_UINT='^(0|[1-9][0-9]*)$'

# CONFIGURATION
# Test parameters and log path, meant to be edited by the user
test_duration=30
stream_count=4
ping_count=5
log_dir="./iperf3_logs"
iperf_cmd=""
iperf_port=""

# COLORS
# Escape codes used by the output helpers
text_red='\033[0;31m'
text_green='\033[0;32m'
text_yellow='\033[1;33m'
text_blue='\033[1;34m'
text_cyan='\033[0;36m'
text_reset='\033[0m'

trap 'printf "%s ${text_red}ERROR:${text_reset} interrupted; logs in %s -abort\n" "$(date "+%Y-%m-%d %H:%M:%S")" "$log_dir/" >&2; exit 130' INT TERM

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# OUTPUT HELPERS
# Single place for the colored ERROR, INFO, WARNING and header lines
die() { echo -e "$(date '+%Y-%m-%d %H:%M:%S') ${text_red}ERROR:${text_reset} $* -abort" >&2; exit 1; }
info() { echo -e "$(date '+%Y-%m-%d %H:%M:%S') ${text_blue}INFO:${text_reset} $*"; }
ok() { echo -e "$(date '+%Y-%m-%d %H:%M:%S') ${text_green}INFO:${text_reset} $*"; }
warn() { echo -e "$(date '+%Y-%m-%d %H:%M:%S') ${text_yellow}WARNING:${text_reset} $*"; }
hdr() { echo -e "\n${text_cyan}--------------------------------------------------${text_reset}"; \
         echo -e "${text_cyan} $*${text_reset}"; \
         echo -e "${text_cyan}--------------------------------------------------${text_reset}"; }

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

# SANITIZE LABEL
# Turns an address into a string safe for a log filename
sanitize_label() {
    local raw="$1"
    echo "$raw" | tr -cs '[:alnum:]_.-' '_' | sed 's/^_//;s/_$//'
}

# PORT CHECK
# Opens a TCP connection to the port through the given interface
port_open() {
    local ip="$1" port="$2" iface="$3" connect_time
    connect_time=$(curl -s --interface "if!$iface" --noproxy '*' --max-time 2 \
        -o /dev/null -w '%{time_connect}' "telnet://$ip:$port" < /dev/null)
    [[ "$connect_time" =~ [1-9] ]]
}

# DETECT IPERF
# Finds whether the target answers on the iperf3 or the iperf port
detect_iperf() {
    local ip="$1" iface="$2"

    if port_open "$ip" 5201 "$iface"; then
        iperf_cmd="iperf3"
        iperf_port=5201
        return 0
    fi

    if port_open "$ip" 5001 "$iface"; then
        warn "[1/2] iperf v2 detected on $ip:5001"
        warn "[2/2] start iperf3 -s on $ip:5201 -alert"
        return 1
    fi

    warn "cannot reach iperf3 at $ip:5201 -alert"
    return 1
}

# LATENCY TEST
# Pings the target and appends the result to the log
run_ping() {
    local ip="$1"
    local iface="$2"
    local log="$3"
    echo "" >> "$log"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: latency test (ping ${ping_count})" >> "$log"
    ping -I "$iface" -c "$ping_count" -i 0.5 "$ip" 2>&1 | tee -a "$log"
}

# TCP UPLOAD
# Measures upload throughput through the selected interface
run_iperf3_tcp() {
    local ip="$1"
    local iface="$2"
    local log="$3"
    echo "" >> "$log"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: iperf TCP test (${stream_count} streams)" >> "$log"
    $iperf_cmd -c "$ip" -p "$iperf_port" -t "$test_duration" -P "$stream_count" \
        --bind-dev "$iface" 2>&1 | tee -a "$log"
}

# UDP TEST
# Measures UDP throughput with iperf3
run_iperf3_udp() {
    local ip="$1"
    local iface="$2"
    local log="$3"
    echo "" >> "$log"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: iperf UDP test" >> "$log"
    iperf3 -c "$ip" -p "$iperf_port" -u -b 1G -t "$test_duration" \
        --bind-dev "$iface" 2>&1 | tee -a "$log"
}

# TCP DOWNLOAD
# Measures download throughput with iperf3 in reverse mode
run_iperf3_reverse() {
    local ip="$1"
    local iface="$2"
    local log="$3"
    echo "" >> "$log"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: iperf TCP reverse test" >> "$log"
    $iperf_cmd -c "$ip" -p "$iperf_port" -t "$test_duration" -P "$stream_count" \
        -R --bind-dev "$iface" 2>&1 | tee -a "$log"
}

# RUN TESTS
# Runs latency, upload, download and UDP against one target; returns 1 if
# any of them fails
run_tests() {
    local ip="$1"
    local iface="$2"
    local label="$3"
    local failed=0
    local log="$log_dir/${label}_$(date +%Y%m%d_%H%M%S).log"

    hdr "Test: $label | Interface: $iface | Server: $ip"
    {
        echo "Server: $ip"
        echo "Local Interface: $iface"
        echo "Date: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "Test Duration: ${test_duration}s"
        echo "Parallel Streams: $stream_count"
    } | tee "$log"

    run_ping "$ip" "$iface" "$log" || failed=1
    run_iperf3_tcp "$ip" "$iface" "$log" || failed=1
    run_iperf3_reverse "$ip" "$iface" "$log" || failed=1
    run_iperf3_udp "$ip" "$iface" "$log" || failed=1

    echo ""
    ok "Log saved to: $log"
    return "$failed"
}

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------

main() {
    mkdir -p "$log_dir"

    hdr "iperf3 LAN Performance Test"

    select_lan_interface || exit 1
    selected_iface="$lan_iface_answer"
    ok "Interface selected: $selected_iface"

    echo ""
    echo "Enter target server IPs. Empty line to finish:"
    echo ""

    declare -a target_ips=()

    while true; do
        read -rp " Server IP: " t_ip
        [[ -z "$t_ip" ]] && break

        if ! [[ "$t_ip" =~ $UH_IPV4 ]]; then
            info "invalid server IPv4 -retry"
            continue
        fi

        target_ips+=("$t_ip")
        ok "Added: $t_ip"
    done

    if [[ ${#target_ips[@]} -eq 0 ]]; then
        die "no server entered"
    fi

    echo ""
    read -rp "Test duration in seconds [${test_duration}]: " dur_input
    if [[ "$dur_input" =~ $UH_UINT ]]; then
        if [ "${#dur_input}" -gt 3 ] || [ "$dur_input" -gt 300 ]; then
            info "duration capped at 300s -fixed"
            test_duration=300
        elif [ "$dur_input" -lt 5 ]; then
            info "duration raised to 5s -fixed"
            test_duration=5
        else
            test_duration="$dur_input"
        fi
    fi

    read -rp "Parallel TCP streams [${stream_count}]: " par_input
    if [[ "$par_input" =~ $UH_UINT ]]; then
        if [ "${#par_input}" -gt 2 ] || [ "$par_input" -gt 64 ]; then
            info "streams capped at 64 -fixed"
            stream_count=64
        elif [ "$par_input" -lt 1 ]; then
            info "streams raised to 1 -fixed"
            stream_count=1
        else
            stream_count="$par_input"
        fi
    fi

    local failed=0
    for ip in "${target_ips[@]}"; do
        local label
        label="$(sanitize_label "$ip")"

        echo ""
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: checking connectivity to $ip..."
        if ! ping -I "$selected_iface" -c 2 -W 2 "$ip" &>/dev/null; then
            warn "no ping: $ip via $selected_iface -alert"
            failed=1
            continue
        fi
        ok "Host $ip reachable"

        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Checking iperf on $ip..."

        if ! detect_iperf "$ip" "$selected_iface"; then
            failed=1
            continue
        fi

        ok "Using $iperf_cmd on port $iperf_port"

        run_tests "$ip" "$selected_iface" "$label" || failed=1
    done

    hdr "Tests finished"
    info "Logs saved to: $log_dir/"
    ls -lh "$log_dir/"
    [ "$failed" -eq 0 ] || die "one or more tests failed"
}

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: iperf3 start..."

main "$@"

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: iperf3 done"
