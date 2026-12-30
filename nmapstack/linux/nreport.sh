#!/bin/bash
# maravento.com
#
################################################################################
#
# nreport -- nmap network report
# FILE: linux/nreport.sh
#
# USAGE:
# COMMAND               ACTION
# sudo bash nreport.sh  Run (no arguments)
#
# LOG: /var/log/nreport.log
#
################################################################################

set -euo pipefail

# root check
if [ "$(id -u)" != "0" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: This script must be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

# logging
log_file="/var/log/nreport.log"
log() {
    local msg="$1"
    local log_msg="$(date '+%Y-%m-%d %H:%M:%S') $msg"
    echo "$log_msg" >> "$log_file" 2>/dev/null || true
    if [[ "$msg" == ERROR:* ]]; then
        echo "$log_msg" >&2
    else
        echo "$log_msg"
    fi
}

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock") || {
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
    exit 1
}
exec 200>"$script_lock"
if ! flock -n 200; then
    log "ERROR: script $(basename "$0") is already running -abort"
    exit 1
fi

# Single-run tool, not a daemon -- the log only ever needs to hold the
# current execution, so it is truncated on every start instead of rotated.
truncate -s 0 "$log_file" 2>/dev/null || true

# awk and grep are needed by the user detection and the interface checks
for dep_cmd in awk grep; do
    command -v "$dep_cmd" >/dev/null 2>&1 || { log "ERROR: dependency '$dep_cmd' missing -abort"; exit 1; }
done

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
            log "INFO: waiting for an interface with IPv4..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    log "ERROR: no interface with IPv4 -abort"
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
            log "INFO: waiting for internet..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    log "ERROR: no internet connection -abort"
    exit 1
}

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
    log "ERROR: no valid local user found -abort"
    exit 1
fi
log "INFO: Using local user: $local_user"

# Report directory (owned by user)
report_dir="/home/${local_user}/Report"
mkdir -p "$report_dir"
chown "$local_user:$local_user" "$report_dir"
chmod 0755 "$report_dir"

# Private temp directory -- isolated from /tmp symlink attacks
script_tmpdir=$(mktemp -d)
trap 'rm -rf "$script_tmpdir"' EXIT

# dependencies; missing ones are installed
net_checked=0
for dep in nmap xsltproc iproute2 util-linux libc-bin grep sed coreutils; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep" 2>/dev/null)" != *"ok installed"* ]]; then
        if [ "$net_checked" -eq 0 ]; then
            if ! command -v ip >/dev/null 2>&1; then
                log "INFO: installing iproute2"
                apt-get install -y iproute2 >/dev/null 2>&1 || { log "ERROR: cannot install iproute2 -abort"; exit 1; }
                # the download proves link and internet; only IPv4 is left to check
                check_ipv4_interfaces
            else
                check_ipv4_interfaces
                check_internet
            fi
            apt-get update -qq || { log "ERROR: cannot update package lists -abort"; exit 1; }
            net_checked=1
        fi
        log "INFO: installing $dep"
        if ! apt-get install -y "$dep" >/dev/null 2>&1; then
            log "ERROR: cannot install $dep -abort"
            exit 1
        fi
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - one variable per thing validated; use directly with =~
UH_IPV4='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$'
UH_FQDN='^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$'
UH_HOST='^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$'

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

timestamp() { date +%F-%H_%M_%S; }

# Create embedded custom XSL stylesheet
create_custom_xsl() {
    local xsl_file="$1"

    cat > "$xsl_file" << 'XSLEOF'
<?xml version="1.0" encoding="UTF-8"?>
<xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
<xsl:output method="html" encoding="UTF-8" indent="yes" doctype-system="about:legacy-compat"/>

<xsl:template match="/">
<html>
<head>
  <meta charset="UTF-8"/>
  <meta name="viewport" content="width=device-width, initial-scale=1.0"/>
  <title>Nmap Scan Report - <xsl:value-of select="nmaprun/runstats/finished/@timestr"/></title>
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    body {
      font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Arial, sans-serif;
      background: #f5f7fa;
      color: #2c3e50;
      line-height: 1.6;
      padding: 20px;
    }
    .container { max-width: 1200px; margin: 0 auto; background: white; box-shadow: 0 2px 10px rgba(0,0,0,0.1); border-radius: 8px; }
    .header { background: linear-gradient(to bottom, #553c7b, #3b2a5a); color: white; padding: 30px; border-radius: 8px 8px 0 0; }
    .header h1 { font-size: 2em; margin-bottom: 10px; }
    .header .info { opacity: 0.9; font-size: 0.95em; }
    .summary { padding: 25px; background: #f8f9fa; border-bottom: 1px solid #e9ecef; }
    .summary-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 15px; margin-top: 15px; }
    .summary-item { background: white; padding: 15px; border-radius: 6px; border-left: 4px solid #553c7b; }
    .summary-item strong { display: block; color: #553c7b; font-size: 0.85em; text-transform: uppercase; margin-bottom: 5px; }
    .summary-item span { font-size: 1.3em; font-weight: bold; color: #2c3e50; }
    .content { padding: 25px; }
    .host { margin-bottom: 30px; border: 1px solid #e9ecef; border-radius: 6px; overflow: hidden; }
    .host-header { background: #553c7b; color: white; padding: 15px 20px; }
    .host-header h2 { font-size: 1.4em; }
    .host-info { padding: 20px; background: #f8f9fa; border-bottom: 1px solid #e9ecef; }
    .host-info-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(250px, 1fr)); gap: 15px; }
    .info-item { display: flex; align-items: center; }
    .info-item strong { min-width: 100px; color: #553c7b; }
    .ports { padding: 20px; }
    .ports h3 { margin-bottom: 15px; color: #2c3e50; border-bottom: 2px solid #553c7b; padding-bottom: 8px; }
    .port-table { width: 100%; border-collapse: collapse; margin-top: 15px; }
    .port-table th { background: #553c7b; color: white; padding: 12px; text-align: left; font-weight: 600; font-size: 0.9em; }
    .port-table td { padding: 12px; border-bottom: 1px solid #e9ecef; }
    .port-table tr:hover { background: #f8f9fa; }
    .port-open { color: #27ae60; font-weight: bold; }
    .port-closed { color: #e74c3c; }
    .port-filtered { color: #f39c12; }
    .script-output { background: #2c3e50; color: #ecf0f1; padding: 15px; border-radius: 6px; margin-top: 10px; font-family: 'Courier New', monospace; font-size: 0.9em; overflow-x: auto; white-space: pre-wrap; word-wrap: break-word; }
    .badge { display: inline-block; padding: 4px 10px; border-radius: 12px; font-size: 0.85em; font-weight: 600; }
    .badge-success { background: #d4edda; color: #155724; }
    .badge-danger { background: #f8d7da; color: #721c24; }
    .badge-warning { background: #fff3cd; color: #856404; }
    .footer { padding: 20px; text-align: center; background: #f8f9fa; border-top: 1px solid #e9ecef; color: #6c757d; font-size: 0.9em; }
    .no-data { padding: 40px; text-align: center; color: #6c757d; font-style: italic; }
    @media (max-width: 768px) {
      .summary-grid, .host-info-grid { grid-template-columns: 1fr; }
      .port-table { font-size: 0.85em; }
      .port-table th, .port-table td { padding: 8px; }
    }
  </style>
</head>
<body>
<div class="container">

  <!-- Header -->
  <div class="header">
    <h1> Nmap Scan Report</h1>
    <div class="info">
      <div>Command: <xsl:value-of select="nmaprun/@args"/></div>
      <div>Scan started: <xsl:value-of select="nmaprun/@startstr"/></div>
      <div>Nmap version: <xsl:value-of select="nmaprun/@version"/></div>
    </div>
  </div>

  <!-- Summary -->
  <div class="summary">
    <h2> Scan Summary</h2>
    <div class="summary-grid">
      <div class="summary-item">
        <strong>Total Hosts</strong>
        <span><xsl:value-of select="count(nmaprun/host)"/></span>
      </div>
      <div class="summary-item">
        <strong>Hosts Up</strong>
        <span><xsl:value-of select="count(nmaprun/host[status[@state='up']])"/></span>
      </div>
      <div class="summary-item">
        <strong>Open Ports</strong>
        <span><xsl:value-of select="count(nmaprun/host/ports/port[state[@state='open']])"/></span>
      </div>
      <xsl:if test="nmaprun/host[@timedout='true']">
        <div class="summary-item">
          <strong>Incomplete Hosts</strong>
          <span><xsl:value-of select="count(nmaprun/host[@timedout='true'])"/></span>
        </div>
      </xsl:if>
      <div class="summary-item">
        <strong>Duration</strong>
        <span><xsl:value-of select="format-number(nmaprun/runstats/finished/@elapsed, '#.##')"/>s</span>
      </div>
    </div>
  </div>

  <!-- Hosts -->
  <div class="content">
    <xsl:choose>
      <xsl:when test="count(nmaprun/host) = 0">
        <div class="no-data">
          <h3>No hosts found</h3>
          <p>The scan did not discover any active hosts in the specified range.</p>
        </div>
      </xsl:when>
      <xsl:otherwise>
        <xsl:for-each select="nmaprun/host">
          <div class="host">

            <!-- Host Header -->
            <div class="host-header">
              <h2>
                <xsl:choose>
                  <xsl:when test="address[@addrtype='ipv4']">
                    <xsl:value-of select="address[@addrtype='ipv4']/@addr"/>
                  </xsl:when>
                  <xsl:when test="address[@addrtype='ipv6']">
                    <xsl:value-of select="address[@addrtype='ipv6']/@addr"/>
                  </xsl:when>
                  <xsl:otherwise>Unknown</xsl:otherwise>
                </xsl:choose>
                <xsl:if test="hostnames/hostname[@name!='']">
                  (<xsl:value-of select="hostnames/hostname/@name"/>)
                </xsl:if>
              </h2>
            </div>

            <!-- Host Info -->
            <div class="host-info">
              <div class="host-info-grid">
                <div class="info-item">
                  <strong>Status:</strong>
                  <xsl:choose>
                    <xsl:when test="status[@state='up']">
                      <span class="badge badge-success">UP</span>
                    </xsl:when>
                    <xsl:otherwise>
                      <span class="badge badge-danger">DOWN</span>
                    </xsl:otherwise>
                  </xsl:choose>
                </div>

                <xsl:if test="@timedout='true'">
                  <div class="info-item">
                    <strong>Scan:</strong>
                    <span class="badge badge-warning">INCOMPLETE: time limit reached</span>
                  </div>
                </xsl:if>

                <xsl:if test="address[@addrtype='mac']">
                  <div class="info-item">
                    <strong>MAC:</strong>
                    <span><xsl:value-of select="address[@addrtype='mac']/@addr"/>
                    <xsl:if test="address[@addrtype='mac']/@vendor">
                      (<xsl:value-of select="address[@addrtype='mac']/@vendor"/>)
                    </xsl:if>
                    </span>
                  </div>
                </xsl:if>

                <xsl:if test="os/osmatch">
                  <div class="info-item">
                    <strong>OS:</strong>
                    <span><xsl:value-of select="os/osmatch[1]/@name"/> (<xsl:value-of select="os/osmatch[1]/@accuracy"/>%)</span>
                  </div>
                </xsl:if>

                <xsl:if test="uptime">
                  <div class="info-item">
                    <strong>Uptime:</strong>
                    <span><xsl:value-of select="format-number(uptime/@seconds div 86400, '#.#')"/> days</span>
                  </div>
                </xsl:if>
              </div>
            </div>

            <!-- Ports -->
            <xsl:if test="ports/port">
              <div class="ports">
                <h3> Open Ports (<xsl:value-of select="count(ports/port[state[@state='open']])"/>)</h3>
                <table class="port-table">
                  <thead>
                    <tr>
                      <th>Port</th>
                      <th>State</th>
                      <th>Service</th>
                      <th>Version</th>
                    </tr>
                  </thead>
                  <tbody>
                    <xsl:for-each select="ports/port[state[@state='open']]">
                      <tr>
                        <td><strong><xsl:value-of select="@portid"/>/<xsl:value-of select="@protocol"/></strong></td>
                        <td>
                          <xsl:attribute name="class">
                            <xsl:choose>
                              <xsl:when test="state[@state='open']">port-open</xsl:when>
                              <xsl:when test="state[@state='closed']">port-closed</xsl:when>
                              <xsl:otherwise>port-filtered</xsl:otherwise>
                            </xsl:choose>
                          </xsl:attribute>
                          <xsl:value-of select="state/@state"/>
                        </td>
                        <td><xsl:value-of select="service/@name"/></td>
                        <td>
                          <xsl:value-of select="service/@product"/>
                          <xsl:if test="service/@version">
                            <xsl:text> </xsl:text><xsl:value-of select="service/@version"/>
                          </xsl:if>
                          <xsl:if test="service/@extrainfo">
                            <br/><small><xsl:value-of select="service/@extrainfo"/></small>
                          </xsl:if>
                        </td>
                      </tr>

                      <!-- Script Output for this port -->
                      <xsl:if test="script">
                        <tr>
                          <td colspan="4">
                            <xsl:for-each select="script">
                              <div style="margin: 10px 0;">
                                <strong>Script: <xsl:value-of select="@id"/></strong>
                                <div class="script-output"><xsl:value-of select="@output"/></div>
                              </div>
                            </xsl:for-each>
                          </td>
                        </tr>
                      </xsl:if>
                    </xsl:for-each>
                  </tbody>
                </table>
              </div>
            </xsl:if>

            <!-- Host Scripts -->
            <xsl:if test="hostscript/script">
              <div class="ports">
                <h3> Host Scripts</h3>
                <xsl:for-each select="hostscript/script">
                  <div style="margin: 15px 0;">
                    <strong><xsl:value-of select="@id"/></strong>
                    <div class="script-output"><xsl:value-of select="@output"/></div>
                  </div>
                </xsl:for-each>
              </div>
            </xsl:if>

          </div>
        </xsl:for-each>
      </xsl:otherwise>
    </xsl:choose>
  </div>

  <!-- Footer -->
  <div class="footer">
    <p>Report generated by N Report | Nmap <xsl:value-of select="nmaprun/@version"/></p>
    <p>Scan completed: <xsl:value-of select="nmaprun/runstats/finished/@timestr"/></p>
  </div>

</div>
</body>
</html>
</xsl:template>

</xsl:stylesheet>
XSLEOF
}

# spinner while PID runs
show_spinner_for_pid() {
    local pid=$1
    local spin='|/-\\'
    local spinner_index=0
    local exit_code
    printf "Working..."
    while kill -0 "$pid" 2>/dev/null; do
        spinner_index=$(( (spinner_index+1) %4 ))
        printf "\rWorking... %s" "${spin:$spinner_index:1}"
        sleep 0.2
    done
    if wait "$pid"; then
        exit_code=0
    else
        exit_code=$?
    fi
    printf '\r%20s\r' ''
    if [ "$exit_code" -ne 0 ]; then
        log "WARNING: nmap PID $pid exited $exit_code -alert"
    fi
    return 0
}

# convert XML -> HTML with improved error handling
xml_to_html() (
    local xml="$1"
    local html="$2"
    local xsl="$script_tmpdir/nreport-custom.xsl"
    local xsl_error="$script_tmpdir/xsltproc_error.log"
    local default_xsl="/usr/share/nmap/nmap.xsl"

    log "INFO: Converting XML to HTML: $xml -> $html"

    # Verify XML file exists and is not empty
    if [ ! -f "$xml" ]; then
        log "WARNING: XML file does not exist: $xml -alert"
        return 1
    fi

    if [ ! -s "$xml" ]; then
        log "WARNING: XML file is empty: $xml -alert"
        return 1
    fi

    # Create custom XSL if not present
    if [ ! -f "$xsl" ]; then
        log "INFO: Creating custom XSL stylesheet..."
        create_custom_xsl "$xsl"
    fi

    local html_tmp
    if ! html_tmp=$(mktemp -- "${html}.XXXXXX"); then
        log "WARNING: cannot stage HTML report -alert"
        return 1
    fi
    trap 'rm -f -- "$html_tmp"' EXIT

    # Try conversion with custom XSL
    log "INFO: Converting with custom XSL..."
    local xsl_rc=0
    xsltproc -o "$html_tmp" "$xsl" "$xml" 2>"$xsl_error" || xsl_rc=$?
    if (( xsl_rc == 0 )) && [[ -s "$html_tmp" ]] &&
       ! grep -q '^compilation error:' "$xsl_error"; then
        if ! chmod 0644 "$html_tmp" || ! mv -fT -- "$html_tmp" "$html"; then
            log "WARNING: cannot publish HTML report -alert"
            return 1
        fi
        log "INFO: Conversion successful"
        rm -f "$xsl_error"
        return 0
    else
        log "INFO: custom XSL failed, trying default nmap XSL -retry"
    fi

    # Fallback: try default nmap XSL
    if [ -f "$default_xsl" ]; then
        log "INFO: Attempting conversion with default nmap XSL..."
        xsl_rc=0
        if ! : > "$html_tmp"; then
            log "WARNING: cannot reset HTML temporary file -alert"
            return 1
        fi
        xsltproc -o "$html_tmp" "$default_xsl" "$xml" 2>"$xsl_error" || xsl_rc=$?
        if (( xsl_rc == 0 )) && [[ -s "$html_tmp" ]] &&
           ! grep -q '^compilation error:' "$xsl_error"; then
            if ! chmod 0644 "$html_tmp" || ! mv -fT -- "$html_tmp" "$html"; then
                log "WARNING: cannot publish HTML report -alert"
                return 1
            fi
            log "INFO: Conversion successful with default XSL"
            rm -f "$xsl_error"
            return 0
        else
            local xsl_detail xsl_first
            IFS= read -r xsl_first < "$xsl_error" || true
            case "$xsl_first" in
                "$default_xsl":*) xsl_detail="XSL ${xsl_first#"$default_xsl":}" ;;
                "$xml":*) xsl_detail="XML ${xsl_first#"$xml":}" ;;
                *) xsl_detail="" ;;
            esac
            local diagnostic='^(XSL|XML) ([0-9]{1,10}): (parser error|namespace error|validity error)'
            if (( xsl_rc == 0 )) && [[ -s "$html_tmp" ]]; then
                xsl_detail="default XSL compilation error"
            elif (( xsl_rc == 0 )); then
                xsl_detail="default XSL produced empty HTML"
            elif [[ "$xsl_detail" =~ $diagnostic ]]; then
                xsl_detail="${BASH_REMATCH[1]} line ${BASH_REMATCH[2]}: ${BASH_REMATCH[3]}"
            elif [[ "$xsl_first" == "warning: failed to load external entity "* ]]; then
                xsl_detail="cannot load XSL dependency"
            elif grep -Fxq 'xsltRunStylesheet : run failed' "$xsl_error"; then
                xsl_detail="XSL transformation failed"
            else
                xsl_detail="xsltproc failed"
            fi
            log "WARNING: $xsl_detail (rc=$xsl_rc) -fallback"
        fi
    else
        log "WARNING: default nmap XSL not found -alert"
    fi

    # Last resort: create basic HTML wrapper
    if ! {
        echo '<!DOCTYPE html>'
        echo '<html><head><meta charset="UTF-8">'
        echo '<title>Nmap Scan Report</title>'
        echo '<style>body{font-family:monospace;padding:20px;background:#f5f5f5}pre{background:#fff;padding:15px;border:1px solid #ddd;overflow:auto}</style>'
        echo '</head><body><h1>Nmap Scan Report</h1><pre>'
        # Escape XML special characters for HTML display
        sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' "$xml" &&
        echo '</pre></body></html>'
    } > "$html_tmp" || ! chmod 0644 "$html_tmp" || ! mv -fT -- "$html_tmp" "$html"; then
        log "WARNING: cannot publish unformatted HTML report -alert"
        return 1
    fi
    log "WARNING: no usable XSL, report built without format -alert"
)

# Clean intermediate files from a given base path
cleanup_intermediate_files() {
    local base="$1"
    log "INFO: Cleaning intermediate files: ${base}.*"
    rm -f "${base}.xml" "${base}.nmap" "${base}.gnmap" 2>/dev/null || true
}

# Verify and finalize HTML report
finalize_html_report() {
    local html_file="$1"

    if [ ! -f "$html_file" ]; then
        log "ERROR: HTML report was not created: $html_file -abort"
        exit 1
    fi

    if [ ! -s "$html_file" ]; then
        log "ERROR: HTML report is empty: $html_file -abort"
        exit 1
    fi

    # Set proper ownership and permissions
    chown "$local_user:$local_user" "$html_file" 2>/dev/null || true
    chmod 0644 "$html_file"

    local file_size=$(du -h "$html_file" | cut -f1)
    log "INFO: Report saved: $html_file (size: $file_size)"
    echo ""
    echo "----------------------------------------"
    echo "Report: $html_file"
    echo "Size: $file_size"
    echo "----------------------------------------"
    echo ""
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
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: invalid LAN interface selection -retry" >&2
    done
}

select_lan_address() {
    local iface="$1" choice address_index
    local -a addresses
    mapfile -t addresses < <(ip -4 -o addr show dev "$iface" scope global | awk '{print $4}')
    if [ "${#addresses[@]}" -eq 0 ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: LAN has no global IPv4 -abort" >&2
        return 1
    fi
    if [ "${#addresses[@]}" -eq 1 ]; then
        lan_cidr_answer="${addresses[0]}"
        return 0
    fi
    echo "" >&2
    echo "==== Available LAN IPv4 Addresses ====" >&2
    for address_index in "${!addresses[@]}"; do
        printf ' [%d] %s\n' "$((address_index+1))" "${addresses[$address_index]}" >&2
    done
    while true; do
        read -r -p "Select LAN IPv4 [1-${#addresses[@]}]: " choice || {
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot read IPv4 selection -abort" >&2
            return 1
        }
        echo "" >&2
        if [[ "$choice" =~ $UH_UINT ]] && [ "${#choice}" -le 5 ] \
            && [ "$choice" -ge 1 ] && [ "$choice" -le "${#addresses[@]}" ]; then
            lan_cidr_answer="${addresses[$((choice-1))]}"
            return 0
        fi
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: invalid LAN IPv4 selection -retry" >&2
    done
}

UH_UINT='^(0|[1-9][0-9]*)$'

# Select the scan interface and its actual IPv4 prefix.
select_interface() {
    select_lan_interface || exit 1
    selected_iface="$lan_iface_answer"
    select_lan_address "$selected_iface" || exit 1
    selected_net="$lan_cidr_answer"
}

log "INFO: nreport start..."

# ------------------------------------------------------------------------------
# MENU
# ------------------------------------------------------------------------------

# Display the available actions and read the selected option
report_stamp=$(timestamp)
echo ""
echo "==== N Report - Network Scanner ===="
echo "1) LAN Scan"
echo "2) Advanced LAN Scan"
echo "3) IP/Host Scan"
echo "4) Exit"
while true; do
    read -rp "Select [1-4] (default: 4): " opt
    echo ""
    opt="${opt:-4}"
    [[ "$opt" =~ ^[1-4]$ ]] && break
    log "INFO: invalid option '$opt' -retry"
done

case "$opt" in
    1)
        # Option 1: LAN Scan => scan_TIMESTAMP.html
        log "INFO: === Option 1: LAN Scan ==="
        select_interface
        iface="$selected_iface"
        net="$selected_net"
        log "INFO: Using network: $net on $iface"
        xml_file="${report_dir}/scan_${report_stamp}.xml"
        html_file="${report_dir}/scan_${report_stamp}.html"

        log "INFO: Starting LAN Scan on $net"

        # Run nmap in background
        nmap -sS -T4 -F -sV "$net" -oX "$xml_file" > "$script_tmpdir/nmap_out" 2>&1 &
        pid=$!
        show_spinner_for_pid "$pid"

        # Convert and finalize
        xml_to_html "$xml_file" "$html_file" || { log "ERROR: Failed to convert XML to HTML -abort"; exit 1; }
        finalize_html_report "$html_file"
        cleanup_intermediate_files "${report_dir}/scan_${report_stamp}"
        ;;

    2)
        # Option 2: Advanced LAN Scan => scan_deep_TIMESTAMP.html
        log "INFO: === Option 2: Advanced LAN Scan ==="
        select_interface
        iface="$selected_iface"
        net="$selected_net"
        log "INFO: Using network: $net on $iface"
        xml_file="${report_dir}/scan_deep_${report_stamp}.xml"
        html_file="${report_dir}/scan_deep_${report_stamp}.html"

        log "INFO: Starting Advanced LAN Scan on $net"
        log "WARNING: this scan can take up to 30 minutes per host -alert"

        # Run nmap in background
        nmap -sS -T4 -p- -sV -sC --max-retries 3 --host-timeout 30m "$net" -oX "$xml_file" > "$script_tmpdir/nmap_out" 2>&1 &
        pid=$!
        show_spinner_for_pid "$pid"

        # Convert and finalize
        xml_to_html "$xml_file" "$html_file" || { log "ERROR: Failed to convert XML to HTML -abort"; exit 1; }
        finalize_html_report "$html_file"
        cleanup_intermediate_files "${report_dir}/scan_deep_${report_stamp}"
        ;;

    3)
        # Option 3: IP/Host Scan => scan_ip_TIMESTAMP.html
        log "INFO: === Option 3: IP/Host Scan ==="
        select_interface
        iface="$selected_iface"
        net="$selected_net"
        log "INFO: Discovering active hosts on $net ..."
        echo ""
        nmap -sn "$net" 2>/dev/null | awk '/report for/{ip=$NF; gsub(/[()]/, "", ip); name=(NF > 5 ? $5 : "")} /MAC/{printf " %-18s %s %s %s %s\n", ip, $3, $4, $5, name}' | sort -t. -k4 -n
        echo ""
        target_empty=0
        while true; do
            read -rp "Target IP or hostname: " target
            target="${target#"${target%%[![:space:]]*}"}"
            target="${target%"${target##*[![:space:]]}"}"
            [ -n "$target" ] && break
            target_empty=$((target_empty + 1))
            if [ "$target_empty" -ge 3 ]; then
                log "ERROR: target cannot be empty -abort"
                exit 1
            fi
            log "INFO: No target specified -retry"
        done

        # Validate target format (IPv4, FQDN or host name)
        if ! [[ "$target" =~ $UH_IPV4 ]] && ! [[ "$target" =~ $UH_FQDN ]] && ! [[ "$target" =~ $UH_HOST ]]; then
            log "ERROR: Invalid target format: $target -abort"
            exit 1
        fi

        base="${report_dir}/scan_ip_${report_stamp}"
        xml_file="${base}.xml"
        html_file="${report_dir}/scan_ip_${report_stamp}.html"

        log "INFO: Starting IP/Host Scan on: $target"
        log "INFO: all ports, with vulnerability detection"
        log "WARNING: this scan can take up to 30 minutes per host -alert"

        # Full scan: all 65535 ports, OS detection, version intensity, vuln scripts and traceroute
        nmap -Pn -sS -T4 -p- -sV --version-intensity 8 -sC -O \
             --script vuln --traceroute \
             -oA "$base" \
             --max-retries 3 --host-timeout 30m \
             "$target" > "$script_tmpdir/nmap_out" 2>&1 &
        pid=$!
        show_spinner_for_pid "$pid"

        # Verify XML was created
        if [ ! -f "$xml_file" ]; then
            log "WARNING: XML file not found: $xml_file -fallback"

            # Check if .nmap file exists as fallback
            if [ -f "${base}.nmap" ]; then
                log "WARNING: Found .nmap file, converting to HTML -fallback"
                target_html=$(printf '%s' "$target" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
                {
                    echo '<!DOCTYPE html>'
                    echo '<html><head><meta charset="UTF-8">'
                    echo '<title>Nmap Scan Report - '"$target_html"'</title>'
                    echo '<style>body{font-family:monospace;padding:20px;background:#f5f5f5}pre{background:#fff;padding:15px;border:1px solid #ddd;overflow:auto;line-height:1.4}</style>'
                    echo '</head><body><h1>Nmap Scan Report: '"$target_html"'</h1>'
                    echo '<p><strong>Note:</strong> XML output not available, displaying text format.</p><pre>'
                    sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' "${base}.nmap"
                    echo '</pre></body></html>'
                } > "$html_file"

                finalize_html_report "$html_file"
                cleanup_intermediate_files "$base"
                log "INFO: nreport done"
                exit 0
            else
                cp -f "$script_tmpdir/nmap_out" "${base}_nmap_out.log" 2>/dev/null || true
                log "ERROR: no nmap output found -abort"
                exit 1
            fi
        fi

        # Verify XML is not empty
        if [ ! -s "$xml_file" ]; then
            log "ERROR: XML file is empty: $xml_file -abort"
            exit 1
        fi

        log "INFO: XML file created successfully ($(du -h "$xml_file" | cut -f1))"

        # Convert to HTML
        if ! xml_to_html "$xml_file" "$html_file"; then
            log "ERROR: Failed to convert XML to HTML -abort"
            exit 1
        fi

        # Finalize and cleanup
        finalize_html_report "$html_file"
        cleanup_intermediate_files "$base"
        ;;

    4)
        log "INFO: nreport done"
        exit 0
        ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: nreport done"
echo ""
