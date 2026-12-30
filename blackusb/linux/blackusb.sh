#!/bin/bash
# maravento.com
#
################################################################################
#
# blackusb -- USB device access control via udev rules
# FILE: blackusb/linux/blackusb.sh
#
# USAGE:
# COMMAND                           ACTION
# sudo bash blackusb.sh --show      Show connected USB devices
# sudo bash blackusb.sh --on        Activate blackusb
# sudo bash blackusb.sh --off       Temporarily deactivate blackusb
# sudo bash blackusb.sh --eject     Add an entry on eject
# sudo bash blackusb.sh --generate  Generate or refresh the whitelist rules
# sudo bash blackusb.sh --delete    Delete the udev rules file
# sudo bash blackusb.sh --trigger   Trigger the insertion or removal event
# sudo bash blackusb.sh --edit      Edit the udev rules file by hand
# sudo bash blackusb.sh -h          Show this help
# sudo bash blackusb.sh --help      Show this help
#
# LOG: /var/log/blackusb.log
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

# dependencies; calls from udev only check, so a USB event never waits for apt
case "${1:-}" in
    --trigger|trigger_async|allow_trigger|allow_trigger_async) dep_install=0 ;;
    *) dep_install=1 ;;
esac
net_checked=0
for dep in udev systemd util-linux coreutils iproute2 libc-bin nano; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        if [ "$dep_install" -eq 0 ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: dependency '$dep' is not installed -abort" >&2
            exit 1
        fi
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

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

# ------------------------------------------------------------------------------
# OWN VALUES
# ------------------------------------------------------------------------------

# How to Use:
# block usb except whitelist (00-blackusb.rules)
# Safe (demo) mode, remove to run real commands
demo='no'

# Commands to run on trigger
# To enable paranoid mode (shutdown on unknown device), uncomment 'poweroff'
commands_list=(
    'sync'
    #'poweroff'
)

# ADVANCED CONFIG
# Log file, rotation, udev rule and the commands that the rule runs

# Logging, you possibly don't want to turn it off
log_enabled='yes'
log_file='/var/log/blackusb.log'
if [ ! -f "$log_file" ]; then touch "$log_file"; fi

# Rotate log_file weekly, keep 7 (deployed once, never overwritten)
logrotate_file='/etc/logrotate.d/blackusb'
if [ ! -f "$logrotate_file" ]; then
    cat >"$logrotate_file" <<EOF
$log_file {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
}
EOF
fi

# Path to udev rule, edit carefully
rule_file='/etc/udev/rules.d/00-blackusb.rules'

# Path to the app, do not edit
scr="$(
    cd "$(dirname "$0")"
    pwd -P
)"
program="${0##*/}"
program_abs="$scr/$program"

# Run this when uknown usb device is added
trigger_cmd_add="/bin/bash $program_abs --trigger"

# Run this when specified usb device is removed
trigger_cmd_remove="/bin/bash $program_abs --trigger"

# Run this when a whitelisted usb device is added (logging only, no block)
trigger_cmd_allow="/bin/bash $program_abs allow_trigger"

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

die() {
    printf '%s ERROR: %s -abort\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >&2
    exit 1
}

message() { printf '%s INFO: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

if [[ ! -d $(dirname "$rule_file") ]]; then
    die "No udev rules folder found"
fi

usage() {
    cat <<EOF

BlackUSB

usage: ${0##*/} [action]

  action
    --on - activate blackusb
    --off - temporarily deactivate blackusb
    --eject - add entry on eject event
    --generate - generate or refresh whitelist udev rules file
    --delete - delete udev rules file
    --trigger - trigger event on insertion or removal
    --edit - edit udev rules file manually
    --show - show currently connected usb devices

  config (check source)
    udev rule file: $rule_file
    editor: nano
    safe (demo) mode: $demo
    logs: $log_enabled, $log_file

EOF
}

rule_end="SUBSYSTEM==\"usb\", ENV{ACTION}==\"add\", ENV{DEVTYPE}==\"usb_device\", RUN+=\""$trigger_cmd_add"\", ATTR{authorized}=\"0\", OPTIONS+=\"last_rule\"
LABEL=\"end\""

read_values() {
    for devdir in /sys/bus/usb/devices/*/; do
        [[ -f "${devdir}idVendor" ]] || continue
        vendors+=("$(<"${devdir}idVendor")")
        products+=("$(<"${devdir}idProduct")")
        serials+=("$(cat "${devdir}serial" 2>/dev/null | tr -d '"\\' | tr -d '[:cntrl:]' || true)")
        products_name+=("$(cat "${devdir}product" 2>/dev/null | tr -d '"\\' | tr -d '[:cntrl:]' || true)")
    done
}

show_values() {
    for ((device_index = 0; device_index < "${#vendors[@]}"; device_index++)); do
        show_usbs=" $device_index"
        [[ -z ${products_name[$device_index]} ]] || show_usbs="${show_usbs} Name=${products_name[$device_index]//\?/ },"
        show_usbs="${show_usbs} Vendor=${vendors[$device_index]}, Product=${products[$device_index]}"
        [[ -z ${serials[$device_index]} ]] || show_usbs="${show_usbs}, Serial=${serials[$device_index]}"
        echo "$show_usbs"
    done
}

eject_product() {
    if [[ -z ${products_name[$number]} ]]; then
        rulevar+="\n${string_eject}\n"
    else
        rulevar+="\n#${products_name[$number]}"
        rulevar+="\n${string_eject}\n"
    fi
}

choose_remove() {
    echo -e "\nChoose number to add"
    read -r -e number
    [[ "$number" =~ $UH_UINT ]] || die "wrong number"
    [ "${#number}" -le 5 ] || die "wrong number"
    [[ -z "${vendors[$number]:-}" ]] && die "wrong number"

    string_eject="SUBSYSTEM==\"usb\", ENV{ID_VENDOR_ID}==\"${vendors[$number]}\", ENV{ID_MODEL_ID}==\"${products[$number]}\""
    [[ -z ${serials[$number]} ]] || string_eject="${string_eject}, ENV{ID_SERIAL_SHORT}==\"${serials[$number]}\""
    string_eject="${string_eject}, ACTION==\"remove\", RUN+=\""$trigger_cmd_remove"\", OPTIONS+=\"last_rule\""

    [[ -f "${rule_file}.off" ]] && rule_file="${rule_file}.off"

    if [[ ! -f "$rule_file" ]]; then
        rulevar='# blackusb rules file\n'
        eject_product
    else
        rulevar="$(<"$rule_file")"
        if [[ "$rulevar" =~ .*"$rule_end".* ]]; then
            rulevar="${rulevar%%"$rule_end"}"
            rulevar="${rulevar/%$'\n'/}"
            eject_product
            rulevar+="\n$rule_end"
        else
            eject_product
        fi
    fi

    echo -e "$rulevar" >"$rule_file" || die "cannot update udev rules"
    udevadm control --reload || die "cannot reload udev rules"
    message "added: ${products_name[$number]//\?/ } ${vendors[$number]} ${products[$number]} ${serials[$number]}"
}

gen_whitelist() {
    count=0
    [[ -f "${rule_file}.off" ]] && rule_file="${rule_file}.off"

    if [[ ! -f "$rule_file" ]]; then
        rulevar='# blackusb rules file\n'
    else
        rulevar="$(<"$rule_file")"
        rulevar="${rulevar%%"$rule_end"}"
        rulevar="${rulevar/%$'\n'/}"
    fi

    for ((device_index = 0; device_index < "${#vendors[@]}"; device_index++)); do
        string="SUBSYSTEM==\"usb\", ATTR{idVendor}==\"${vendors[$device_index]}\", ATTR{idProduct}==\"${products[$device_index]}\""
        [[ -z ${serials[$device_index]} ]] || string="${string}, ATTR{serial}==\"${serials[$device_index]}\""
        string="${string}, ENV{ACTION}==\"add\", RUN+=\""$trigger_cmd_allow"\", GOTO=\"end\""

        if [[ !("$rulevar" =~ .*"$string".*) ]]; then
            if [[ -z ${products_name[$device_index]} ]]; then
                rulevar+="\n${string}\n"
            else
                rulevar+="\n#${products_name[$device_index]}"
                rulevar+="\n${string}\n"
            fi
            ((count++))
        fi
    done

    rulevar+="\n$rule_end"
    echo -e "$rulevar" >"$rule_file" || die "cannot update udev rules"
    udevadm control --reload || die "cannot reload udev rules"
}

del_rule() {
    [[ -f "${rule_file}.off" ]] && rule_file="${rule_file}.off"
    if [[ -f "$rule_file" ]]; then
        rm "$rule_file" && message "$rule_file deleted" || die "error deleting $rule_file"
        udevadm control --reload || die "cannot reload udev rules"
    else
        die "$rule_file does not exist"
    fi
}

deactivate() {
    if [[ -f "$rule_file" ]]; then
        mv "$rule_file" "${rule_file}.off" || die "cannot update udev rules"
        udevadm control --reload || die "cannot reload udev rules"
        message "blackusb deactivated"
    else
        message "blackusb already inactive"
    fi
}

activate() {
    if [[ -f "${rule_file}.off" ]]; then
        mv "${rule_file}.off" "$rule_file" || die "cannot update udev rules"
        udevadm control --reload || die "cannot reload udev rules"
        message "blackusb activated"
    else
        read_values && gen_whitelist && message "rules refreshed, $count rules added, blackusb activated"
    fi
}

edit_rules() {
    if [[ -f "${rule_file}.off" ]]; then
        die "blackusb deactivated, activate it first"
    elif [[ ! -f "${rule_file}" ]]; then
        die "udev file does not exist, activate blackusb first"
    else
        nano "$rule_file"
    fi
}

trigger() {
    [[ ! -f "$rule_file" ]] && die "Rules file not found. Run: $(basename "$0") --on"
    read_values
    rulevar="$(<"$rule_file")"
    newdevice=""

    for ((device_index = 0; device_index < "${#vendors[@]}"; device_index++)); do
        string="SUBSYSTEM==\"usb\", ATTR{idVendor}==\"${vendors[$device_index]}\", ATTR{idProduct}==\"${products[$device_index]}\""
        [[ -z ${serials[$device_index]} ]] || string="${string}, ATTR{serial}==\"${serials[$device_index]}\""
        match="${string}, ENV{ACTION}==\"add\""

        if [[ "${ACTION:-}" != 'remove' && !("$rulevar" =~ .*"$match".*) ]]; then
            [[ -z ${products_name[$device_index]} ]] || string+=", Name=${products_name[$device_index]}"
            newdevice+="${newdevice:+; }${string}"
        fi
    done

    # One event, one line: real line breaks in device data become spaces.
    newdevice="${newdevice//$'\n'/ }"
    newdevice="${newdevice//$'\r'/ }"
    local log_time trigger_msg
    log_time=$(date '+%Y-%m-%d %H:%M:%S')
    if [[ $demo = 'yes' ]]; then
        if [[ -z $newdevice ]]; then
            trigger_msg="$log_time INFO: demo mode, would handle a device ejection"
        else
            trigger_msg="$log_time INFO: demo mode, would block unknown device: $newdevice"
        fi
        printf '%s\n' "$trigger_msg" >>"$log_file"
    else
        if [[ -z $newdevice ]]; then
            trigger_msg="$log_time INFO: device ejected"
        else
            trigger_msg="$log_time WARNING: unknown device blocked: $newdevice -alert"
        fi
        [[ $log_enabled = 'yes' ]] && (printf '%s\n' "$trigger_msg" >>"$log_file" && printf '%s\n' "$trigger_msg" | systemd-cat --priority=7)
        for command_item in "${commands_list[@]}"; do
            "$command_item"
        done
    fi
}

# Logs a whitelisted device connecting (RUN+= from the per-device udev rule,
# before its GOTO="end"). Device identity comes from the ID_* env vars udev
# sets for the matching add event, not from a re-scan of /sys/bus/usb/devices.
log_allowed() {
    local vendor="${ID_VENDOR_ID:-unknown}"
    local product="${ID_MODEL_ID:-unknown}"
    local serial="${ID_SERIAL_SHORT:-}"
    local name="${ID_MODEL:-}"

    local allow_msg="allowed device connected: Vendor=$vendor, Product=$product"
    [[ -n $name ]] && allow_msg+=", Name=${name//_/ }"
    [[ -n $serial ]] && allow_msg+=", Serial=$serial"
    # One event, one line: real line breaks in device data become spaces.
    allow_msg="${allow_msg//$'\n'/ }"
    allow_msg="${allow_msg//$'\r'/ }"
    allow_msg="$(date '+%Y-%m-%d %H:%M:%S') INFO: $allow_msg"

    [[ $log_enabled = 'yes' ]] && printf '%s\n' "$allow_msg" >>"$log_file"
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: blackusb start..."

case "${1:-}" in
--generate)
    read_values && gen_whitelist && message "rules refreshed, $count rules added"
    [[ "${rule_file##*.}" = 'off' ]] && message "blackusb inactive"
    ;;

--delete)
    del_rule
    ;;

--off)
    deactivate
    ;;

--on)
    activate
    ;;

--trigger)
    setsid /bin/bash "$program_abs" trigger_async </dev/null >/dev/null 2>&1 &
    disown
    ;;

allow_trigger)
    setsid /bin/bash "$program_abs" allow_trigger_async </dev/null >/dev/null 2>&1 &
    disown
    ;;

allow_trigger_async)
    log_allowed
    ;;

trigger_async)
    trigger
    ;;

--edit)
    edit_rules
    ;;

--show)
    read_values && show_values
    ;;

--eject)
    read_values && show_values && choose_remove
    [[ "${rule_file##*.}" = 'off' ]] && message "blackusb inactive"
    ;;

--help|-h)
    usage
    ;;

*)
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2
    usage
    exit 1
    ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: blackusb done"
