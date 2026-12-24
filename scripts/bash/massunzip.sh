#!/bin/bash
# maravento.com
#
################################################################################
#
# massunzip -- mass decompression of password-protected archives
# FILE: massunzip.sh
#
# DESCRIPTION:
# Mass decompression of password-protected archives in the current
# directory, trying a predefined list of passwords against each file.
# If a name already exists, the extracted file gets a new one (name_1).
#
# USAGE:
# COMMAND            ACTION
# bash massunzip.sh  Run (no arguments)
#
# Run (as a non-root user) from the directory containing the archives.
#
# NOTE:
# The password list inside this script holds placeholders, not real
# credentials. Replace them with your own passwords before running it.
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

if ! policy=$(apt-cache policy) || ! grep -qE '/multiverse' <<< "$policy"; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] run: sudo add-apt-repository multiverse" >&2
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] multiverse off; then sudo apt update -abort" >&2
    exit 1
fi

# dependencies
for dep in 7zip 7zip-rar util-linux coreutils grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: dependency '$dep' is not installed -abort" >&2
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# PASSWORDS
# These passwords are placeholders, not credentials for real archives.
# Replace them with your archive passwords before running this script.
# This editable example list is intentionally kept inside the script.
shopt -s nullglob nocaseglob nocasematch
passw=(
  passfoo
  passbar
  www.passfoobar.com
  banana
  chocolate
  whiskey
  vodka
  icecream
)

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: massunzip start..."

# CHECK
# Try the configured passwords against each supported archive
found_files=0
exit_status=0
for archive_file in *.gz *.rar *.zip *.zip.001 *.7z *.7z.001; do
    found_files=1
    [[ ("$archive_file" =~ \.part[[:digit:]]+\.rar$) && ! ("$archive_file" =~ \.part0*1\.rar$) ]] && continue

    matched=0
    for archive_password in "${passw[@]}"; do
        if 7z t -p"$archive_password" "./$archive_file" &>/dev/null; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: password match '$archive_file'"
            if ! 7z x -y -p"$archive_password" "./$archive_file" -aou &>/dev/null; then
                exit_status=1
                echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: extraction failed: $archive_file -alert"
            fi
            matched=1
            break
        fi
    done

    if [ "$matched" -eq 0 ]; then
        exit_status=1
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: no password matched for: $archive_file -alert"
    fi
done

if [ "$found_files" -eq 0 ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no compressed files found in current directory"
fi

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
if (( exit_status )); then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: one or more archives failed -abort" >&2
    exit 1
fi
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: massunzip done"

exit 0
