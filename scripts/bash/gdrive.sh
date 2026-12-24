#!/bin/bash
# maravento.com
#
################################################################################
#
# Mount | Umount Google Drive folder via google-drive-ocamlfuse
# FILE: gdrive.sh
#
# DESCRIPTION: Mounts/unmounts the local user's Google Drive folder,
# auto-detecting the local sudo user. Not run as root.
#
# USAGE:
# COMMAND                 ACTION
# bash gdrive.sh --start  Start
# bash gdrive.sh --stop   Stop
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

# dependencies
for dep in libfuse2t64 libsqlite3-0 fuse3 util-linux coreutils grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: dependency '$dep' is not installed -abort" >&2
        exit 1
    fi
done

# dependencies (external repo)
for dep in google-drive-ocamlfuse; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] 'google-drive-ocamlfuse' is not installed" >&2
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] add ppa:alessandro-strada/ppa first -abort" >&2
        exit 1
    fi
done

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

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

drive_dir="/home/$local_user/gdrive"

# Reads the kernel mount table, so a mount whose process died also counts
is_mounted() {
    findmnt --kernel --noheadings --mountpoint "$1" >/dev/null 2>&1
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: gdrive start..."

case "${1:-}" in
--start)
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: mounting Google Drive..."
    if is_mounted "$drive_dir"; then
        if [ ! -d "$drive_dir" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: Google Drive mount is broken; run --stop first -abort" >&2
            exit 1
        fi
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Google Drive already mounted -skip"
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: gdrive done"
        exit 0
    fi
    if [ -e "$drive_dir" ] && [ ! -d "$drive_dir" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: $drive_dir exists but is not a directory -abort" >&2
        exit 1
    fi
    if [ ! -d "$drive_dir" ] && ! { mkdir -p "$drive_dir" && chmod 755 "$drive_dir"; }; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot create $(basename "$drive_dir") folder -abort" >&2
        exit 1
    fi
    if ! google-drive-ocamlfuse "$drive_dir" 200>&-; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot mount Google Drive -abort" >&2
        exit 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Google Drive mounted"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: gdrive done"
    exit 0
    ;;
--stop)
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: unmounting Google Drive..."
    if ! is_mounted "$drive_dir"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Google Drive not mounted -skip"
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: gdrive done"
        exit 0
    fi
    if ! fusermount -u "$drive_dir"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot unmount Google Drive -abort" >&2
        exit 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Google Drive unmounted"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: gdrive done"
    exit 0
    ;;
*)
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2
    echo "Usage: $0 {--start|--stop}"
    exit 1
    ;;
esac
