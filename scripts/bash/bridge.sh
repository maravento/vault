#!/bin/bash
# maravento.com
#
################################################################################
#
# Network Bridge Manager Script
# FILE: bridge.sh
#
# DESCRIPTION: Detects the active Ethernet interface and turns it into a
# NetworkManager bridge, so a virtual machine can reach the LAN directly.
# Waits for DHCP on the bridge, and restores the original connection on off.
#
# USAGE:
# COMMAND                       ACTION
# sudo bash bridge.sh --on      Enable bridge
# sudo bash bridge.sh --off     Disable bridge
# sudo bash bridge.sh --status  Show status
# sudo bash bridge.sh --clean   Clean bridge configuration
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
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: waiting for an interface with IPv4..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no interface with IPv4 -abort" >&2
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
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: waiting for internet..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no internet connection -abort" >&2
    exit 1
}

# dependencies
net_checked=0
for dep in iproute2 bridge-utils util-linux network-manager libc-bin coreutils grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        if [ "$net_checked" -eq 0 ]; then
            if ! command -v ip >/dev/null 2>&1; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: installing iproute2"
                apt-get install -y iproute2 >/dev/null 2>&1 || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install iproute2 -abort" >&2; exit 1; }
                # the download proves link and internet; only IPv4 is left to check
                check_ipv4_interfaces
            else
                check_ipv4_interfaces
                check_internet
            fi
            apt-get update -qq || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot update package lists -abort" >&2; exit 1; }
            net_checked=1
        fi
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: installing $dep"
        if ! apt-get install -y "$dep" >/dev/null 2>&1; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install $dep -abort" >&2
            exit 1
        fi
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# Declare the configuration values used by this script
BRIDGE_NAME="br0"
BRIDGE_SLAVE="${BRIDGE_NAME}-slave"
INTERFACE=""
# interface and UUID of the profile that was active before the bridge
profile_file="/run/bridge.profile"

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

detect_ethernet_interface() {
    local wifi_interfaces
    wifi_interfaces=$(nmcli -t -f DEVICE,TYPE device status | grep -E ":wifi$" | cut -d: -f1)
    for wifi in $wifi_interfaces; do
        if nmcli -t -f DEVICE,STATE device status | grep -q "^${wifi}:connected"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: WiFi $wifi active; run nmcli radio wifi off -abort" >&2
            return 1
        fi
    done

    local ethernet_interfaces
    ethernet_interfaces=$(nmcli -t -f DEVICE,TYPE device status | grep -E ":ethernet$" | cut -d: -f1)

    for eth in $ethernet_interfaces; do
        if nmcli -t -f DEVICE,STATE device status | grep -q "^${eth}:connected"; then
            if ip addr show "$eth" 2>/dev/null | grep -q "inet "; then
                echo "$eth"
                return 0
            fi
        fi
    done

    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no active Ethernet interface with an IP -abort" >&2
    return 1
}

# Prints the Ethernet port linked to the bridge: the one in the slave profile or,
# without it, the only Ethernet member of the bridge. Returns 1 if there is none
# or more than one.
get_bridge_port() {
    local port member ports=()
    port=$(nmcli -g connection.interface-name connection show "$BRIDGE_SLAVE" 2>/dev/null)
    if [ -n "$port" ] && ip link show "$port" >/dev/null 2>&1; then
        echo "$port"
        return 0
    fi

    while read -r member; do
        if nmcli -t -f DEVICE,TYPE device status | grep -qxF "${member}:ethernet"; then
            ports+=("$member")
        fi
    done < <(ip -br link show master "$BRIDGE_NAME" 2>/dev/null | awk '{sub(/@.*/, "", $1); print $1}')

    [ "${#ports[@]}" -eq 1 ] || return 1
    echo "${ports[0]}"
}

get_ethernet_interface_for_status() {
    get_bridge_port && return 0

    local ethernet_interfaces
    ethernet_interfaces=$(nmcli -t -f DEVICE,TYPE device status | grep -E ":ethernet$" | cut -d: -f1)

    for eth in $ethernet_interfaces; do
        if nmcli -t -f DEVICE,STATE device status | grep -q "^${eth}:connected"; then
            echo "$eth"
            return 0
        fi
    done

    if [ -n "$ethernet_interfaces" ]; then
        echo "$ethernet_interfaces" | head -1
        return 0
    fi

    echo "unknown"
}

# Saves the interface and the UUID of its active profile
save_active_profile() {
    local uuid
    uuid=$(nmcli -g GENERAL.CON-UUID device show "$INTERFACE" 2>/dev/null)
    [ -n "$uuid" ] && echo "$INTERFACE $uuid" > "$profile_file"
}

# True if the profile exists and is not a slave of a bridge, bond or team
is_main_profile() {
    local slave_type
    slave_type=$(nmcli -g connection.slave-type connection show uuid "$1" 2>/dev/null) || return 1
    [ -z "$slave_type" ]
}

# Prints the UUID of the original profile of an interface: the saved one or,
# without it, the last used
get_original_profile() {
    local interface="$1" saved_interface="" uuid="" timestamp last_uuid="" last_used=-1
    [ "$interface" = "unknown" ] && return 1

    { read -r saved_interface uuid < "$profile_file"; } 2>/dev/null
    if [ "$saved_interface" = "$interface" ] && [ -n "$uuid" ] && is_main_profile "$uuid"; then
        echo "$uuid"
        return 0
    fi

    while IFS=: read -r uuid timestamp; do
        [ "$(nmcli -g connection.interface-name connection show uuid "$uuid" 2>/dev/null)" = "$interface" ] || continue
        is_main_profile "$uuid" || continue
        if [ "$timestamp" -gt "$last_used" ]; then
            last_used="$timestamp"
            last_uuid="$uuid"
        fi
    done < <(nmcli -t -f UUID,TIMESTAMP connection show)

    [ -n "$last_uuid" ] || return 1
    echo "$last_uuid"
}

get_profile_name() {
    nmcli --escape no -g connection.id connection show uuid "$1" 2>/dev/null
}

bridge_exists() {
    ip link show "$BRIDGE_NAME" &>/dev/null || \
    nmcli connection show "$BRIDGE_NAME" &>/dev/null || \
    nmcli connection show "$BRIDGE_SLAVE" &>/dev/null
}

show_restored_status() {
    echo ""
    echo "=== RESTORED STATUS ==="
    local original_conn
    original_conn=$(get_original_profile "$INTERFACE")
    if [ -n "$original_conn" ]; then
        echo "Original connection reactivated: $(get_profile_name "$original_conn")"
        nmcli connection show uuid "$original_conn" | grep -E "GENERAL.STATE|IP4.ADDRESS" | head -2
    else
        ip addr show "$INTERFACE" 2>/dev/null | grep -E "inet|ether" | head -2 \
            || echo " Interface not available"
    fi
}

show_final_status() {
    echo ""
    echo "=== FINAL STATUS ==="
    if ip link show "$BRIDGE_NAME" 2>/dev/null | grep -q "state UP"; then
        echo "Bridge ${BRIDGE_NAME} activated successfully"
        echo ""
        ip -br addr show "$BRIDGE_NAME"
        echo ""
        if bridge link show dev "$INTERFACE" 2>/dev/null | grep -q "$BRIDGE_NAME"; then
            echo "${INTERFACE} successfully linked to bridge"
        else
            echo "${INTERFACE} NOT linked to bridge"
        fi
        local original_conn
        original_conn=$(get_original_profile "$INTERFACE")
        [ -n "$original_conn" ] && echo "Original connection '$(get_profile_name "$original_conn")' preserved (inactive)"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] bridge not active" >&2
        return 1
    fi
    return 0
}

cleanup_all_connections() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Cleaning up all bridge connections..."
    nmcli connection delete "$BRIDGE_SLAVE" 2>/dev/null || true
    nmcli connection delete "$BRIDGE_NAME" 2>/dev/null || true
    ip link set dev "$BRIDGE_NAME" down 2>/dev/null || true
    ip link delete "$BRIDGE_NAME" type bridge 2>/dev/null || true
    sleep 2
}

create_bridge_connection() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Creating bridge configuration..."
    local original_conn
    original_conn=$(get_original_profile "$INTERFACE")
    [ -n "$original_conn" ] && echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: original connection detected: $(get_profile_name "$original_conn")"

    if ! nmcli connection add type bridge con-name "$BRIDGE_NAME" ifname "$BRIDGE_NAME" \
        ipv4.method auto ipv6.method auto \
        ipv4.dhcp-timeout 30 ipv6.dhcp-timeout 30 \
        bridge.stp no \
        connection.autoconnect no 2>&1; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] cannot create bridge" >&2
        return 1
    fi

    if ! nmcli connection add type bridge-slave con-name "$BRIDGE_SLAVE" ifname "$INTERFACE" \
        master "$BRIDGE_NAME" connection.autoconnect no 2>&1; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] cannot create bridge-slave" >&2
        nmcli connection delete "$BRIDGE_NAME" 2>/dev/null || true
        return 1
    fi

    sleep 2
    return 0
}

force_interface_to_bridge() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Forcing link of $INTERFACE to $BRIDGE_NAME..."

    ip link set dev "$INTERFACE" down 2>/dev/null || true
    sleep 1
    ip link set dev "$INTERFACE" master "$BRIDGE_NAME" 2>/dev/null || true
    sleep 1
    ip link set dev "$INTERFACE" up 2>/dev/null || true
    sleep 2

    if ! bridge link show dev "$INTERFACE" 2>/dev/null | grep -q "$BRIDGE_NAME"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Retrying link..."
        ip link set dev "$INTERFACE" nomaster 2>/dev/null || true
        sleep 1
        ip link set dev "$INTERFACE" master "$BRIDGE_NAME" 2>/dev/null || true
        sleep 2
    fi
}

activate_bridge() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Activating bridge..."

    ip link set dev "$INTERFACE" down 2>/dev/null || true
    ip addr flush dev "$INTERFACE" 2>/dev/null || true
    ip link set dev "$INTERFACE" up 2>/dev/null || true
    sleep 2

    local active_conn
    active_conn=$(get_original_profile "$INTERFACE")
    if [ -n "$active_conn" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: deactivating active connection: $(get_profile_name "$active_conn")"
        nmcli connection down uuid "$active_conn" 2>/dev/null || true
        sleep 2
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Activating bridge first..."
    if ! nmcli connection up "$BRIDGE_NAME" 2>&1; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] cannot activate bridge" >&2
        return 1
    fi
    sleep 3

    force_interface_to_bridge

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Activating slave..."
    if ! nmcli connection up "$BRIDGE_SLAVE" 2>&1; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Problem activating slave, but continuing..."
    fi
    sleep 3

    if bridge link show dev "$INTERFACE" 2>/dev/null | grep -q "$BRIDGE_NAME"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $INTERFACE linked to $BRIDGE_NAME"
        return 0
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] cannot link $INTERFACE to $BRIDGE_NAME" >&2
        return 1
    fi
}

wait_for_dhcp() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Waiting for DHCP configuration..."
    local max_attempts=6
    local attempt=0

    while [ $attempt -lt $max_attempts ]; do
        if ip addr show "$BRIDGE_NAME" | grep -q "inet "; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: IP address obtained via DHCP"
            return 0
        fi

        attempt=$((attempt + 1))
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Attempt $attempt/$max_attempts..."

        if [ $((attempt % 2)) -eq 0 ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Forcing DHCP renewal..."
            nmcli device reapply "$BRIDGE_NAME" 2>/dev/null || true
        fi

        sleep 5
    done

    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] no IP from DHCP on $BRIDGE_NAME" >&2
    return 1
}

# Returns 1 if the original profile is not active again
restore_normal_network() {
    local restored=1
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Restoring normal network configuration..."
    nmcli connection down "$BRIDGE_SLAVE" 2>/dev/null || true
    nmcli connection down "$BRIDGE_NAME" 2>/dev/null || true
    sleep 2
    nmcli connection delete "$BRIDGE_SLAVE" 2>/dev/null || true
    nmcli connection delete "$BRIDGE_NAME" 2>/dev/null || true
    sleep 1
    ip link set dev "$BRIDGE_NAME" down 2>/dev/null || true
    ip link delete "$BRIDGE_NAME" type bridge 2>/dev/null || true

    if [ -n "$INTERFACE" ] && [ "$INTERFACE" != "unknown" ]; then
        ip addr flush dev "$INTERFACE" 2>/dev/null || true
        ip link set dev "$INTERFACE" up 2>/dev/null || true
    fi

    local original_conn
    original_conn=$(get_original_profile "$INTERFACE")
    if [ -n "$original_conn" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: reactivating original connection: $(get_profile_name "$original_conn")"
        if nmcli connection up uuid "$original_conn" ifname "$INTERFACE" 2>/dev/null; then
            rm -f "$profile_file"
            restored=0
        else
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: cannot reactivate the original connection -alert"
        fi
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: [1/2] no original connection for $INTERFACE"
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: [2/2] activate one manually -alert"
    fi

    sleep 3
    [ "$restored" -eq 0 ] || return 1
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: normal configuration restored"
}

# Deletes the bridge and gives its port the original profile back. Exits without
# changes if the port cannot be identified.
remove_bridge() {
    if ! INTERFACE=$(get_bridge_port); then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] cannot identify the port of $BRIDGE_NAME" >&2
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] network unchanged -abort" >&2
        exit 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Deactivating bridge, restoring normal config..."
    cleanup_all_connections
    if ! restore_normal_network; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: network not restored -abort" >&2
        exit 1
    fi
    show_restored_status
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: bridge start..."

# Main
case "${1:-}" in
    --on)
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Scanning for active Ethernet interface..."
        INTERFACE=$(detect_ethernet_interface) || exit 1
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: active Ethernet interface: $INTERFACE"

        if bridge_exists; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: bridge $BRIDGE_NAME exists; run --off first -abort" >&2
            exit 1
        fi

        if ! save_active_profile; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot save the active profile -abort" >&2
            exit 1
        fi

        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Activating bridge ${BRIDGE_NAME} on ${INTERFACE}..."
        cleanup_all_connections

        if ! create_bridge_connection || ! activate_bridge || ! wait_for_dhcp || ! show_final_status; then
            if restore_normal_network; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] network restored -abort" >&2
            else
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] network not restored -abort" >&2
            fi
            exit 1
        fi
        ;;

    --off)
        if bridge_exists; then
            remove_bridge
        else
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: bridge $BRIDGE_NAME not active -skip"
        fi
        ;;

    --status)
        INTERFACE=$(get_ethernet_interface_for_status)
        echo "=== CONNECTION STATUS ==="
        nmcli connection show | grep -E "(${BRIDGE_NAME}|${BRIDGE_SLAVE})" \
            || echo "No active bridge connections"
        original_conn=$(get_original_profile "$INTERFACE")
        [ -n "$original_conn" ] && echo "Original connection: $(get_profile_name "$original_conn")"

        echo ""
        echo "=== INTERFACE STATUS ==="
        echo "Bridge ${BRIDGE_NAME}:"
        if ip link show "$BRIDGE_NAME" 2>/dev/null; then
            ip -br addr show "$BRIDGE_NAME"
            if bridge link show dev "$INTERFACE" 2>/dev/null | grep -q "$BRIDGE_NAME"; then
                echo "${INTERFACE} linked to bridge"
            else
                echo "${INTERFACE} NOT linked to bridge"
            fi
        else
            echo "Does not exist"
        fi

        echo ""
        if [ "$INTERFACE" != "unknown" ]; then
            echo "Physical interface ${INTERFACE}:"
            ip -br addr show "$INTERFACE" 2>/dev/null || echo " No IP address"
        else
            echo "Physical interface: No Ethernet interface detected"
        fi
        ;;

    --clean)
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Complete cleanup of bridge connections..."
        if ip link show "$BRIDGE_NAME" >/dev/null 2>&1; then
            remove_bridge
        else
            cleanup_all_connections
        fi
        rm -f "$profile_file"
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: cleanup completed"
        ;;

    *)
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2
        echo "Usage: sudo $0 [--on|--off|--status|--clean]"
        echo ""
        echo "Options:"
        echo "--on - Activate bridge ${BRIDGE_NAME}"
        echo "--off - Deactivate bridge and restore original configuration"
        echo "--status - Check detailed status"
        echo "--clean - Clean up bridge connections"
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: bridge done"

exit 0
