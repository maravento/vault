#!/bin/bash
# maravento.com
#
################################################################################
#
# Mount | Umount NTFS Disk Drive (HDD/SSD)
# FILE: ntfsdrive.sh
#
# DESCRIPTION: Mounts or unmounts an NTFS disk by label or UUID, owned by the
# local user. Asks for the identifier and the mount folder name.
#
# USAGE:
# COMMAND                 ACTION
# sudo bash ntfsdrive.sh  Run (no arguments)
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
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: no local user; create one with sudo access -abort" >&2
    exit 1
fi
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: using local user: $local_user"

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
for dep in ntfs-3g util-linux bsdextrautils iproute2 libc-bin coreutils grep; do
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
# FUNCTIONS
# ------------------------------------------------------------------------------

list_drives() {
    echo "Connected Devices"
    lsblk -o NAME,LABEL,UUID,SIZE,FSTYPE | grep -i ntfs | column -t
    echo ""
}

mount_drive() {
    list_drives
    read -r -p "Enter the label or UUID of the disk to be mounted ('exit' to exit): " disk_id

    [ -z "$disk_id" ] || [ "$disk_id" == "exit" ] && return

    device_path=$(blkid -t LABEL="$disk_id" -o device 2>/dev/null || blkid -t UUID="$disk_id" -o device 2>/dev/null)

    if [[ "$device_path" == *$'\n'* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: several disks match; enter a unique UUID -abort" >&2
        return 1
    fi

    if [ -n "$device_path" ]; then
        disk_label=$(lsblk -no LABEL "$device_path" | tr -d ' /')
        [ -z "$disk_label" ] && disk_label=$(basename "$device_path")

        mounted_at=$(findmnt --kernel -nl --first-only -o TARGET --source "$device_path")
        if [ -n "$mounted_at" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: device already mounted: $mounted_at -skip"
            return
        fi

        # Add a number to the folder if it is mounted or holds files
        mount_point="/media/$local_user/$disk_label"
        folder_number=0
        while mountpoint -q "$mount_point" || [ -n "$(ls -A "$mount_point" 2>/dev/null)" ]; do
            folder_number=$((folder_number + 1))
            mount_point="/media/$local_user/${disk_label}_$folder_number"
        done

        # Only a folder created by this run may be removed on failure.
        local created_dir=0
        [ -d "$mount_point" ] || created_dir=1
        if ! mkdir -p "$mount_point"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot create mount folder -abort" >&2
            return 1
        fi
        if ! chown "$local_user:$local_user" "$mount_point"; then
            (( created_dir )) && rmdir "$mount_point" 2>/dev/null
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set mount folder owner -abort" >&2
            return 1
        fi

        if mount -o uid=$(id -u "$local_user"),gid=$(id -g "$local_user"),fmask=0022,dmask=0022,windows_names -t ntfs-3g "$device_path" "$mount_point"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: device mounted: $mount_point"
        else
            (( created_dir )) && rmdir "$mount_point" 2>/dev/null
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot mount device -abort" >&2
            return 1
        fi
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no disk with label or UUID $disk_id -skip"
    fi
}

umount_drive() {
    mount_points=$(lsblk -nl -o MOUNTPOINT | grep -E "^/mnt|^/media")

    if [ -z "$mount_points" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no disks mounted in /mnt or /media -skip"
        return
    fi

    echo "Mounted devices:"
    echo "$mount_points"
    echo ""

    read -r -p "Enter the name of the folder where the disk is mounted ('exit' to exit): " folder_name
    [ "$folder_name" == "exit" ] && return

    if [ -z "$folder_name" ] || [[ "$folder_name" == */* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: invalid folder name -skip"
        return
    fi

    mount_point=$(echo "$mount_points" | awk -F/ -v f="$folder_name" '$NF == f')

    if [[ "$mount_point" == *$'\n'* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: more than one mount named $folder_name -abort" >&2
        return 1
    fi

    if [ -n "$mount_point" ]; then
        if ! umount "$mount_point"; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot unmount device -abort" >&2
            return 1
        fi
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: device unmounted: $mount_point"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no mounted disk at /$folder_name -skip"
    fi
}

echo "Do you want to mount or unmount an NTFS disk?"

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: ntfsdrive start..."

echo "" >&2
echo "==== NTFS Drive Menu ====" >&2
select choice in "Mount" "Unmount" "Exit"; do
    echo "" >&2
    case $choice in
        "Mount") mount_drive || exit 1; break ;;
        "Unmount") umount_drive || exit 1; break ;;
        "Exit") break ;;
        *) echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: invalid option -retry" ;;
    esac
done

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: ntfsdrive done"
