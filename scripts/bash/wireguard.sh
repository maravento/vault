#!/bin/bash
# maravento.com
#
################################################################################
#
# WireGuard Install Server or Client | Uninstall
# FILE: wireguard.sh
#
# DESCRIPTION: Installs WireGuard as a server or as a client, generating the
# key pair and the interface configuration. Also uninstalls it.
#
# USAGE:
# COMMAND                 ACTION
# sudo bash wireguard.sh  Run (no arguments)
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

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'
# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: wireguard start..."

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

# Aborts if a new installation would overwrite existing keys or tunnels
check_existing_config() {
    local file
    for file in /etc/wireguard/{private.key,public.key,wg0.conf}; do
        if [ -e "$file" ] || [ -L "$file" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: $file exists, move it -abort" >&2
            exit 1
        fi
    done
}

echo ""
echo "==== WireGuard Installation Menu ===="
echo "1) Install WireGuard Server"
echo "2) Install WireGuard Client"
echo "3) Uninstall WireGuard"
echo "4) Exit"
read -rp "Select an option (1, 2, 3 or 4) [4]: " option
echo ""
if [ -z "$option" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no option selected, exit -skip"
    option=4
fi

# Before any package is installed: a new installation writes these files
if [[ "$option" == [12] ]] && ! command -v wg &>/dev/null; then
    check_existing_config
fi

# dependencies
net_checked=0
for dep in iproute2 util-linux libc-bin coreutils sed iptables kmod procps; do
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

# Function to install WireGuard as Server
install_wireguard_server() {
    check_ipv4_interfaces
    check_internet
    if ! command -v wg &> /dev/null; then
        # WireGuard Install
        retry_cmd "update package lists" apt update || {
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot update package lists -abort" >&2
                exit 1
        }
        retry_cmd "install packages" apt install -y wireguard wireguard-tools || {
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install WireGuard packages -abort" >&2
                exit 1
        }

        # qrcode (Optional)
        # e.g: sudo qrencode -t ansiutf8 < qr.conf
        retry_cmd "install packages" apt install -y qrencode

        # testing
        modprobe wireguard || true

        # create dir
        mkdir -p /etc/wireguard
        cd /etc/wireguard || exit

        # restrict permissions while generating key material, restore afterward
        prev_umask=$(umask)
        umask 077

        # Generate private and public keys
        wg genkey | tee /etc/wireguard/private.key | wg pubkey | tee /etc/wireguard/public.key

        # Display keys to copy into configuration file
        server_private_key=$(cat /etc/wireguard/private.key)
        server_public_key=$(cat /etc/wireguard/public.key)

        echo "Public key: $server_public_key"

        # Verify that the keys have been read correctly
        if [ -z "$server_private_key" ] || [ -z "$server_public_key" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: failed to read keys -abort" >&2
            exit 1
        fi

        # List numbered network interfaces, excluding 'lo'
        interfaces=$(ip -o link | awk '$2 != "lo:" {print $2, $(NF-2)}' | sed -E 's_(@[^ ]*)?: _ _')

        # Show numbered interfaces
        echo "Available network interfaces:"
        printf "%s\n" "$interfaces" | nl -s '. '

        # Prompt the user to choose an interface by number
        read -rp "Enter the public network interface number: " num
        if ! [[ "$num" =~ $UH_UINT ]]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: please enter a valid number -abort" >&2
                exit 1
        fi

        # Get the name of the selected interface
        public_eth=$(printf "%s\n" "$interfaces" | sed -n "${num}p" | awk '{print $1}')

        # Verify the selected public interface
        if [ -z "$public_eth" ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no interface selected or invalid number -abort" >&2
                exit 1
        fi

        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: selected public interface: $public_eth"

        # Create the wg0.conf configuration file
        cat > /etc/wireguard/wg0.conf << EOL
[Interface]
Address = 10.0.0.1/24
#SaveConfig = true
ListenPort = 51820
PrivateKey = $server_private_key
PostUp = iptables -I FORWARD -i wg0 -j ACCEPT; iptables -I FORWARD -o wg0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT; iptables -t nat -I POSTROUTING -o $public_eth -j MASQUERADE
PostDown = iptables -D FORWARD -i wg0 -j ACCEPT; iptables -D FORWARD -o wg0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT; iptables -t nat -D POSTROUTING -o $public_eth -j MASQUERADE

# This is an example. Each client should add their own public key and IP address.
# Uncomment these lines for clients and replace the values
#[Peer]
# PublicKey = <Client's Public Key>
# AllowedIPs = <Assigned Client IP>/32
EOL
        if [ $? -ne 0 ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot write wg0.conf -abort" >&2
                exit 1
        fi

        # Permissions for files and keys
        if ! chmod 600 /etc/wireguard/{private.key,wg0.conf}; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set private.key/wg0.conf permissions -abort" >&2
                exit 1
        fi
        if ! chmod 644 /etc/wireguard/public.key; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set public.key permissions -abort" >&2
                exit 1
        fi

        # restore the umask that was active before key generation
        umask "$prev_umask"

        if ! printf 'net.ipv4.ip_forward=1\n' > /etc/sysctl.d/99-wireguard.conf; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot write 99-wireguard.conf -abort" >&2
                exit 1
        fi
        if ! sysctl --system >/dev/null; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot apply sysctl settings -abort" >&2
                exit 1
        fi
        if ! wg-quick up wg0; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot bring up wg0 -abort" >&2
                exit 1
        fi
        if ! systemctl enable wg-quick@wg0; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot enable wg-quick@wg0 -abort" >&2
                exit 1
        fi
        if command -v ufw &>/dev/null; then
                if ! ufw allow 51820/udp; then
                        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: cannot open 51820/udp, clients may fail -alert"
                fi
        fi
        wg show
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: WireGuard installation complete"
    else
        # Read-only: wg alone does not prove a working server, and this branch changes nothing.
        if [[ -s /etc/wireguard/private.key && -s /etc/wireguard/public.key && -s /etc/wireguard/wg0.conf ]] \
              && systemctl is-enabled --quiet wg-quick@wg0; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: WireGuard is already installed -skip"
        else
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: WireGuard server installation is incomplete -abort" >&2
            return 1
        fi
    fi
}

# Function to install WireGuard as Client
install_wireguard_client() {
    check_ipv4_interfaces
    check_internet
    if ! command -v wg &> /dev/null; then
        # WireGuard Install
        retry_cmd "update package lists" apt update || {
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot update package lists -abort" >&2
                exit 1
        }
        retry_cmd "install packages" apt install -y wireguard wireguard-tools || {
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install WireGuard packages -abort" >&2
                exit 1
        }

        # Generate private and public keys for the client
        if ! client_private_key=$(wg genkey) || [ -z "$client_private_key" ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot generate client private key -abort" >&2
                exit 1
        fi
        if ! client_public_key=$(echo "$client_private_key" | wg pubkey) || [ -z "$client_public_key" ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot generate client public key -abort" >&2
                exit 1
        fi

        # Configure the WireGuard configuration file with the generated keys
        prev_umask=$(umask)
        umask 077
        echo "[Interface]
PrivateKey = $client_private_key
Address = <Client IP>/32
# DNS = 8.8.8.8 # Optional

[Peer]
PublicKey = <Server's Public Key>
Endpoint = <Server's Public IP>:51820 # Real IP
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25 # Optional" > /etc/wireguard/wg0.conf
        client_conf_rc=$?
        umask "$prev_umask"
        if [ "$client_conf_rc" -ne 0 ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot write wg0.conf -abort" >&2
                exit 1
        fi

        # Permissions for files and keys
        if ! chmod 600 /etc/wireguard/wg0.conf; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set wg0.conf permissions -abort" >&2
                exit 1
        fi

        # Show completion message
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: WireGuard client installation complete"
        echo
        echo "Client's Public Key: $client_public_key"
        echo
        echo "Please edit following file and replace placeholders:"
        echo "/etc/wireguard/wg0.conf"
        echo "  - Replace <Client IP>/32 with your assigned client IP (e.g., 10.0.0.2/32)"
        echo "  - Replace <Server's Public Key> with server's public key"
        echo "  - Replace <Server's Public IP>:51820 with server's IP address (e.g., 192.168.0.10:51820)"
        echo "Once you have made changes, enable and start WireGuard with:"
        echo "  sudo systemctl enable wg-quick@wg0"
        echo "  sudo wg-quick up wg0"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: WireGuard is already installed -skip"
    fi
}

# WireGuard Uninstaller Feature
uninstall_wireguard() {
    local purge_failed=0 answer
    if command -v wg &> /dev/null; then
        echo "This will delete ALL tunnels and private keys in /etc/wireguard:"
        ls -A /etc/wireguard
        read -rp "Do you want to continue? (y/N): " answer || answer=""
        if ! [[ "$answer" =~ ^[Yy]$ ]]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: uninstall cancelled -skip"
            return 0
        fi
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Uninstalling WireGuard..."

        # Stop WireGuard interface
        wg-quick down wg0 2>/dev/null || true

        # Disable the service
        if ! systemctl disable wg-quick@wg0; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: wg0 may be down, /etc/wireguard kept -alert"
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: disable failed, uninstall incomplete -abort" >&2
                return 1
        fi

        # Uninstall packages
        if ! apt purge -y wireguard wireguard-tools qrencode; then
                purge_failed=1
        fi

        # The keys go only after every step above worked
        if [ "$purge_failed" -gt 0 ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: wg0 may be down, /etc/wireguard kept -alert"
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: purge failed, uninstall incomplete -abort" >&2
                return 1
        fi

        # Delete configuration files and keys
        if ! rm -rf /etc/wireguard; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot remove /etc/wireguard -abort" >&2
                return 1
        fi

        # Remove what the server install added outside /etc/wireguard
        if ! rm -f /etc/sysctl.d/99-wireguard.conf; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot remove 99-wireguard.conf -abort" >&2
                return 1
        fi
        if command -v ufw &>/dev/null && ! ufw delete allow 51820/udp; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: cannot close 51820/udp, remove it by hand -alert"
        fi

        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: WireGuard has been successfully uninstalled"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: WireGuard is not installed -skip"
    fi
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

case $option in
    1)
        install_wireguard_server || exit 1
        ;;
    2)
        install_wireguard_client || exit 1
        ;;
    3)
        uninstall_wireguard || exit 1
        ;;
    4)
        ;;
    *)
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: wireguard done"
