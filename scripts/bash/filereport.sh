#!/bin/bash
# maravento.com
#
################################################################################
#
# File Report
# FILE: filereport.sh
#
# DESCRIPTION: File size report for headless servers, readable in a browser.
# Asks for the folder to scan, defaulting to the local user's home, and
# writes a timestamped HTML report owned by the non-root local user. Shows
# logical file sizes, which can differ from the disk space used. Skips
# /proc and /sys. Run as root.
#
# USAGE:
# COMMAND                  ACTION
# sudo bash filereport.sh  Run (no arguments)
#
# Asks for the folder to scan.
#
# OUTPUT: /home/<local_user>/Report/filereport_TIMESTAMP.html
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
for dep in findutils util-linux iproute2 libc-bin coreutils grep; do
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

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: filereport start..."

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# target folder to scan (default: the local user's home)
read -r -p "Enter the folder to scan [/home/$local_user]: " scan_answer
targetfolder="${scan_answer:-/home/$local_user}"
if [ ! -d "$targetfolder" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: folder '$targetfolder' does not exist -abort" >&2
    exit 1
fi

# report directory (owned by user)
report_dir="/home/${local_user}/Report"
if ! { mkdir -p "$report_dir" \
    && chown "$local_user:$local_user" "$report_dir" \
    && chmod 0755 "$report_dir"; }; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot prepare report directory -abort" >&2
    exit 1
fi
report_file="${report_dir}/filereport_$(date +%F-%H_%M_%S).html"

# ------------------------------------------------------------------------------
# REPORT
# ------------------------------------------------------------------------------

# Collect the file inventory used to build the report
scan_list=$(mktemp)
trap 'rm -f "$scan_list"' EXIT
if ! find -H "$targetfolder" \( -fstype proc -o -fstype sysfs \) -prune -o -type f -printf '%s\t%p\0' 2>/dev/null |
    while IFS= read -r -d '' record; do
        size=${record%%$'\t'*}
        name=${record#*$'\t'}
        name=${name//\\/\\\\}
        name=${name//$'\t'/\\t}
        name=${name//$'\n'/\\n}
        printf '%s\t%s\n' "$size" "$name" || exit 1
    done > "$scan_list"; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: scan incomplete, partial report -alert" >&2
fi
total_files=$(wc -l < "$scan_list")
total_bytes=$(awk -F'\t' '{s+=$1} END{printf "%.0f", s+0}' "$scan_list")

# HTML-escape a value that goes into element content.
awk_esc='function esc(s) { gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); gsub(/>/, "\\&gt;", s); return s }'
html_escape() {
    local escaped_text="$1"
    escaped_text="${escaped_text//&/\&amp;}"
    escaped_text="${escaped_text//</\&lt;}"
    escaped_text="${escaped_text//>/\&gt;}"
    printf '%s' "$escaped_text"
}

row_ext=$(awk -F'\t' '
    { name = $2; sub(/.*\//, "", name)
      if (name ~ /.\./) { ext = tolower(name); sub(/.*\./, "", ext) } else ext = "(none)"
      count[ext]++; bytes[ext] += $1 }
    END { for (e in count) printf "%d\t%s\t%d\n", bytes[e], e, count[e] }' "$scan_list" |
    sort -t "$(printf '\t')" -k1,1nr | head -30 |
    LC_ALL=C awk -F'\t' -v total="$total_bytes" "$awk_esc"'{share = (total>0 ? $1*100/total : 0); avg = ($3>0 ? $1/$3 : 0); printf "<tr><td>%s</td><td class=\"bar-cell\"><div class=\"bar\"><span style=\"width:%.1f%%\"></span></div></td><td>%d</td><td>%.1f</td><td>%.1f</td><td>%.1f%%</td></tr>\n", esc($2), share, $3, avg/1048576, $1/1048576, share}')

row_dir=$(awk -F'\t' '{ dir = $2; sub(/\/[^\/]*$/, "", dir); if (dir == "") dir = "/"; bytes[dir] += $1; count[dir]++ }
    END { for (d in bytes) printf "%d\t%s\t%d\n", bytes[d], d, count[d] }' "$scan_list" |
    sort -t "$(printf '\t')" -k1,1nr | head -30 |
    LC_ALL=C awk -F'\t' "$awk_esc"'{printf "<tr><td>%s</td><td>%d</td><td>%.1f</td></tr>\n", esc($2), $3, $1/1048576}')

row_file=$(sort -t "$(printf '\t')" -k1,1nr "$scan_list" | head -50 |
    LC_ALL=C awk -F'\t' "$awk_esc"'{printf "<tr><td>%s</td><td>%.1f</td></tr>\n", esc($2), $1/1048576}')

if ! {
    cat <<'HTMLHEAD'
<!DOCTYPE html>
<html>
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>File Report</title>
<style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Arial, sans-serif;
           background: #f5f7fa; color: #2c3e50; line-height: 1.6; padding: 20px; }
    .container { max-width: 1200px; margin: 0 auto; background: white;
                 box-shadow: 0 2px 10px rgba(0,0,0,0.1); border-radius: 8px; }
    .header { background: linear-gradient(to bottom, #553c7b, #3b2a5a); color: white;
              padding: 30px; border-radius: 8px 8px 0 0; }
    .header h1 { font-size: 2em; margin-bottom: 10px; }
    .header .info { opacity: 0.9; font-size: 0.95em; word-break: break-all; }
    .summary { padding: 25px; background: #f8f9fa; border-bottom: 1px solid #e9ecef; }
    .summary-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 15px; }
    .summary-item { background: white; padding: 15px; border-radius: 6px; border-left: 4px solid #553c7b; }
    .summary-item strong { display: block; color: #553c7b; font-size: 0.85em;
                           text-transform: uppercase; margin-bottom: 5px; }
    .summary-item span { font-size: 1.3em; font-weight: bold; color: #2c3e50; }
    .content { padding: 25px; }
    .content h2 { margin: 25px 0 15px; color: #2c3e50; border-bottom: 2px solid #553c7b; padding-bottom: 8px; }
    table { width: 100%; border-collapse: collapse; margin-bottom: 10px; }
    th { background: #553c7b; color: white; padding: 12px; text-align: left; font-weight: 600; font-size: 0.9em; }
    td { padding: 10px 12px; border-bottom: 1px solid #e9ecef; font-size: 0.9em; word-break: break-all; }
    tr:hover td { background: #f8f9fa; }
    .bar { background: #e9ecef; border-radius: 4px; height: 8px; width: 100%; min-width: 120px; }
    .bar span { display: block; height: 100%; border-radius: 4px; background: #553c7b; }
    .bar-cell { width: auto; padding-right: 1.5rem; text-align: left; }
    td:nth-child(n+2), th:nth-child(n+2) { text-align: right; white-space: nowrap; }
    .footer { padding: 15px 25px; background: #f8f9fa; border-top: 1px solid #e9ecef;
              font-size: 0.85em; color: #7f8c8d; border-radius: 0 0 8px 8px; }
</style>
</head>
<body>
<div class="container">
HTMLHEAD
    echo '<div class="header">'
    echo '<h1>File Report</h1>'
    echo "<div class=\"info\">$(html_escape "$targetfolder")</div>"
    echo '</div>'
    echo '<div class="summary"><div class="summary-grid">'
    echo "<div class=\"summary-item\"><strong>Files</strong><span>$total_files</span></div>"
    echo "<div class=\"summary-item\"><strong>Total size</strong><span>$(LC_ALL=C awk -v b="$total_bytes" 'BEGIN{printf "%.1f", b/1048576}') MB</span></div>"
    echo "<div class=\"summary-item\"><strong>Date</strong><span>$(date '+%Y-%m-%d %H:%M')</span></div>"
    echo '</div></div>'
    echo '<div class="content">'
    echo '<h2>Top 30 extensions by size</h2>'
    echo '<table><tr><th>Extension</th><th class="bar-cell"></th><th>Files</th><th>Avg. size (MB)</th><th>Total size (MB)</th><th>Share</th></tr>'
    echo "$row_ext"
    echo '</table>'
    echo '<h2>Top 30 folders by size</h2>'
    echo '<table><tr><th>Folder</th><th>Files</th><th>Size (MB)</th></tr>'
    echo "$row_dir"
    echo '</table>'
    echo '<h2>Top 50 largest files</h2>'
    echo '<table><tr><th>File</th><th>Size (MB)</th></tr>'
    echo "$row_file"
    echo '</table>'
    echo '</div>'
    echo "<div class=\"footer\">Generated by filereport.sh on $(date '+%Y-%m-%d %H:%M:%S')</div>"
    echo '</div></body></html>'
} > "$report_file"; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot write report -abort" >&2
    exit 1
fi
if ! chown "$local_user:$local_user" "$report_file"; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set report owner -abort" >&2
    exit 1
fi
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: saved ~/Report/$(basename "$report_file")"

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: filereport done"
