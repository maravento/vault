#!/bin/bash
# maravento.com
#
################################################################################
#
# Internet Watchdog Script
# FILE: watchdog.sh
#
# DESCRIPTION:
# Monitors Internet connectivity by pinging a public IP every minute. Logs
# and notifies when the connection goes down, and logs packet loss and
# average latency when it comes back. Runs safely in the background and
# avoids multiple instances.
#
# USAGE:
# COMMAND                    ACTION
# bash watchdog.sh --start   Start
# bash watchdog.sh --stop    Stop
# bash watchdog.sh --status  Show status
#
# LOG: connection.log, next to this script
#      PID file: /var/lock/watchdog-<uid>.pid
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

# dependencies
for dep in libnotify-bin iputils-ping util-linux coreutils grep sed; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: dependency '$dep' is not installed -abort" >&2
        exit 1
    fi
done

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'
# Desktop notification helper (X11 and Wayland, silent if no desktop session)
# desktop notification to the current user (X11 and Wayland, no sudo)
notify_send_self() {
    local current_uid
    current_uid=$(id -u)
    local dbus_address="unix:path=/run/user/${current_uid}/bus"
    local xdg_runtime_dir="/run/user/${current_uid}"
    local session_type
    session_type=$(loginctl show-session \
        "$(loginctl show-user "$(id -un)" 2>/dev/null | awk -F= '/^Sessions=/{print $2}')" \
        -p Type --value 2>/dev/null || echo "x11")
    if [[ "$session_type" == "wayland" ]]; then
        DBUS_SESSION_BUS_ADDRESS="$dbus_address" \
        WAYLAND_DISPLAY=wayland-1 \
        XDG_RUNTIME_DIR="$xdg_runtime_dir" \
        notify-send "$@" 2>/dev/null || true
    else
        DISPLAY=:0 \
        DBUS_SESSION_BUS_ADDRESS="$dbus_address" \
        XDG_RUNTIME_DIR="$xdg_runtime_dir" \
        notify-send "$@" 2>/dev/null || true
    fi
}

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

PIDFILE="/var/lock/watchdog-${UID}.pid"
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
LOGFILE="$SCRIPT_DIR/connection.log"
TARGET="1.1.1.1"

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# PID CHECK
# Check whether the recorded process belongs to this daemon
# Returns 0 for this daemon, 1 for another process, 2 if unreadable
daemon_alive() {
    local pid="$1" args=() self i
    [ -n "$pid" ] || return 1
    { mapfile -d '' -t args < "/proc/$pid/cmdline"; } 2>/dev/null || return 2
    [ "${#args[@]}" -gt 0 ] || return 2
    self="$(basename -- "$0")"
    case "$(basename -- "${args[0]:-}")" in
        "$self") i=0 ;;
        bash|sh) i=1 ;;
        *) return 1 ;;
    esac
    [ "$(basename -- "${args[i]:-}")" = "$self" ] || return 1
    [ "${args[i+1]:-}" = --start ]
}

start() {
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

    watchdog_pid=$(cat "$PIDFILE" 2>/dev/null)
    if [ -f "$PIDFILE" ] && [[ "$watchdog_pid" =~ $UH_UINT ]] && daemon_alive "$watchdog_pid"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: watchdog already running (PID $watchdog_pid) -abort" >&2
        exit 1
    fi

    # individual log without rotation: emptied once no other instance runs
    { > "$LOGFILE"; } 2>/dev/null || true

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: starting watchdog in background..."
    (
        # only state changes are logged: OK -> DOWN and DOWN -> OK
        link_state="ok"
        while true; do
            result=$(ping -c 3 -W 2 "$TARGET")
            ping_status=$?

            if echo "$result" | grep -q "0 received" || [ "$ping_status" -ge 2 ]; then
                if [ "$link_state" = ok ]; then
                    echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: Internet DOWN, no reply from $TARGET -alert" >> "$LOGFILE"
                    notify_send_self -i network-error -u critical "Watchdog" "Internet DOWN"
                    link_state="down"
                fi
            elif [ "$link_state" = down ]; then
                loss=$(echo "$result" | grep -oP '\d+(?=% packet loss)')
                latency=$(echo "$result" | grep -E "rtt|round-trip" | sed 's/.*=\s*//' | awk -F '/' '{print $2}')
                latency="${latency:-N/A}"
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Internet OK, loss ${loss}%, latency ${latency} ms" >> "$LOGFILE"
                link_state="ok"
            fi

            sleep 60
        done
    ) 200>&- > /dev/null 2>&1 &

    watchdog_pid=$!
    if ! echo "$watchdog_pid" > "$PIDFILE"; then
        kill "$watchdog_pid" 2>/dev/null
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: watchdog failed to start -abort" >&2
        exit 1
    fi
    sleep 0.2
    if ! daemon_alive "$watchdog_pid"; then
        kill "$watchdog_pid" 2>/dev/null
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: watchdog failed to start -abort" >&2
        rm -f "$PIDFILE"
        exit 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: watchdog started (PID $(cat "$PIDFILE"))"
}

stop() {
    if [ -f "$PIDFILE" ]; then
        PID=$(cat "$PIDFILE")
        if ! [[ "$PID" =~ $UH_UINT ]]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid PID in $(basename "$PIDFILE") -abort" >&2
            rm -f "$PIDFILE"
            exit 1
        fi
        if [ ! -d "/proc/$PID" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: watchdog is not running"
        else
            daemon_alive "$PID"
            alive_rc=$?
            if [ "$alive_rc" -eq 2 ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot verify watchdog PID $PID -abort" >&2
                exit 1
            elif [ "$alive_rc" -eq 1 ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: PID $PID is not the watchdog"
            elif ! kill "$PID" 2>/dev/null; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot send stop signal (PID $PID) -abort" >&2
                exit 1
            else
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: sent stop signal to watchdog (PID $PID)"
                rm -f "$PIDFILE"
            fi
        fi
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: watchdog is not running"
    fi
}

status() {
    watchdog_pid=$(cat "$PIDFILE" 2>/dev/null)
    if [ -f "$PIDFILE" ] && [[ "$watchdog_pid" =~ $UH_UINT ]] && daemon_alive "$watchdog_pid"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: watchdog is running (PID $watchdog_pid)"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: watchdog is not running"
    fi
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: watchdog start..."

case "${1:-}" in
    --start) start ;;
    --stop) stop ;;
    --status) status ;;
    *)
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2
        echo "Usage: $0 {--start|--stop|--status}"
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: watchdog done"
