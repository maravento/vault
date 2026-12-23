#!/bin/bash
# maravento.com
#
################################################################################
#
# Realtek Driver Manager
# FILE: realtekdrv.sh
#
# DESCRIPTION: Switches the Realtek NIC driver between the in-kernel r8169 and
# the proprietary DKMS drivers r8168 (RTL8111/8168) and r8125 (RTL8125 2.5G).
# The proprietary ones can perform better, but need maintenance out of tree.
#
# USAGE:
# COMMAND                  ACTION
# sudo bash realtekdrv.sh  Run (no arguments)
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

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# dependencies
net_checked=0
for dep in pciutils kmod initramfs-tools util-linux iproute2 libc-bin coreutils grep; do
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

# Function to show detected chipset
show_chipset() {
    echo "Detected chipset:"
    lspci | grep -i ethernet
}

# Function to show current Realtek kernel module
show_current_module() {
    echo "Current Realtek network module:"
    lspci -k | grep -A 2 -i ethernet | grep -i 'kernel driver'
}

block_file="/etc/modprobe.d/blacklist-r8169.conf"
nics_before=""
block_before=""
new_package=""

# Answers whether a package is installed
package_installed() {
    [[ "$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null)" == *"ok installed"* ]]
}

# Shows the driver that controls a card, or none
nic_driver() {
    local link
    link=$(readlink "/sys/bus/pci/devices/$1/driver") || link="none"
    echo "${link##*/}"
}

# Lists each Realtek Ethernet card: PCI address and current driver
list_nics() {
    local device driver
    for device in /sys/bus/pci/devices/*; do
        [[ "$(cat "$device/class")" == 0x0200* ]] || continue
        driver=$(nic_driver "${device##*/}")
        case "$driver" in
            r8169|r8168|r8125) ;;
            none) [ "$(cat "$device/vendor")" = "0x10ec" ] || continue ;;
            *) continue ;;
        esac
        echo "${device##*/} $driver"
    done
}

# Moves a card to a loaded driver and checks that the driver took it
bind_nic() {
    local address="$1" driver="$2" current
    current=$(nic_driver "$address")
    [ "$current" != "$driver" ] || return 0
    if [ "$current" != "none" ]; then
        echo "$address" > "/sys/bus/pci/drivers/$current/unbind"
    fi
    if [ "$driver" != "none" ]; then
        echo "$address" > "/sys/bus/pci/drivers/$driver/bind"
    fi
    [ "$(nic_driver "$address")" = "$driver" ]
} 2>/dev/null

# Applies the module configuration to the next boot
update_boot() {
    depmod -a && update-initramfs -u
}

# Saves the state that a failed change must recover
save_state() {
    nics_before=$(list_nics)
    if [ -z "$nics_before" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no Realtek NIC -abort" >&2
        exit 1
    fi
    block_before=$(cat "$block_file" 2>/dev/null)
}

# Recovers drivers, block and package, network first, and exits with error
abort_change() {
    local address driver
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: $1 -alert" >&2
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: recovering the previous state..."

    while read -r address driver; do
        [ "$driver" = "none" ] || modprobe "$driver"
        if ! bind_nic "$address" "$driver"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: $address is not using $driver -alert" >&2
        fi
    done <<< "$nics_before"

    if [ -n "$block_before" ]; then
        printf '%s\n' "$block_before" > "$block_file"
    else
        rm -f "$block_file"
    fi

    if [ -n "$new_package" ]; then
        modprobe -r "${new_package%-dkms}" 2>/dev/null
        if ! apt-get purge -y "$new_package"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot remove $new_package -alert" >&2
        fi
    fi

    if ! update_boot; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot update initramfs -alert" >&2
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: driver not changed -abort" >&2
    exit 1
}

# Function to install a proprietary driver: r8168 or r8125
install_driver() {
    local driver="$1" address current
    if [ "$driver" = "r8125" ] && ! lspci | grep -i 'RTL8125' >/dev/null; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no RTL8125 NIC -abort" >&2
        exit 1
    fi

    save_state
    if [[ "$nics_before" == *" $driver"* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $driver already active -skip"
        return 0
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing and configuring '$driver' driver..."
    check_ipv4_interfaces
    check_internet
    if ! retry_cmd "update package lists" apt-get -qq update; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot update package lists -abort" >&2
        exit 1
    fi

    package_installed "$driver-dkms" || new_package="$driver-dkms"
    if ! retry_cmd "install packages" apt-get install -y "$driver-dkms"; then
        abort_change "cannot install $driver-dkms"
    fi
    # The network may drop while it changes: a closed session must not stop it
    trap '' HUP INT TERM
    modprobe "$driver" || abort_change "cannot load $driver"

    while read -r address current; do
        case "$current" in
            r8169) bind_nic "$address" "$driver" || abort_change "$address needs r8169" ;;
            none) bind_nic "$address" "$driver" ;;
        esac
    done <<< "$nics_before"
    if [[ "$(list_nics)" != *" $driver"* ]]; then
        abort_change "no NIC works with $driver"
    fi

    if ! grep -sxF 'blacklist r8169' "$block_file" >/dev/null; then
        echo "blacklist r8169" >> "$block_file" || abort_change "cannot block r8169"
    fi
    update_boot || abort_change "cannot update initramfs"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $driver installed and in use"
}

# Function to restore r8169 driver
restore_r8169() {
    local address current realtek_pkg packages=()
    for realtek_pkg in r8168-dkms r8125-dkms; do
        ! package_installed "$realtek_pkg" || packages+=("$realtek_pkg")
    done

    save_state
    if [[ "$nics_before" == *" r8169"* && "$nics_before" != *" r8168"* && "$nics_before" != *" r8125"* ]] \
        && [ ! -e "$block_file" ] && [ "${#packages[@]}" -eq 0 ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: r8169 already active -skip"
        return 0
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Restoring 'r8169' driver..."
    trap '' HUP INT TERM
    modprobe r8169 || abort_change "cannot load r8169"
    while read -r address current; do
        if ! bind_nic "$address" r8169 && [ "$current" != "none" ]; then
            abort_change "$address needs $current"
        fi
    done <<< "$nics_before"
    if [[ "$(list_nics)" != *" r8169"* ]]; then
        abort_change "no NIC works with r8169"
    fi

    rm -f "$block_file" || abort_change "cannot unblock r8169"
    update_boot || abort_change "cannot update initramfs"

    if [ "${#packages[@]}" -gt 0 ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Removing Realtek DKMS packages..."
        for realtek_pkg in "${packages[@]}"; do
            modprobe -r "${realtek_pkg%-dkms}" 2>/dev/null
        done
        if ! apt-get purge -y "${packages[@]}" || ! update_boot; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: r8169 in use; DKMS removal failed -abort" >&2
            exit 1
        fi
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: r8169 restored and in use"
}

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: realtekdrv start..."

show_chipset
show_current_module

while true; do
    echo ""
    echo "==== Realtek Driver Menu ===="
    echo "1. Install r8168 (Realtek 1G proprietary DKMS driver)"
    echo "2. Restore r8169 (Default 1G in-kernel driver)"
    echo "3. Install r8125 (Realtek 2.5G proprietary DKMS driver)"
    echo "4. Exit"
    read -rp "Select an option (1-4) [4]: " option || exit 1
    echo ""
    if [ -z "$option" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no option selected, exit -skip"
        option=4
    fi

    case $option in
        1) install_driver r8168; break ;;
        2) restore_r8169; break ;;
        3) install_driver r8125; break ;;
        4) break ;;
        *) echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: invalid option -retry"; continue ;;
    esac
done

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: realtekdrv done"
