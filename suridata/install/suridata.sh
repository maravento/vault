#!/bin/bash
# maravento.com
#
################################################################################
#
# suridata -- Suricata drop-alert IP blocker
# FILE: suridata.sh
#
# USAGE:
# COMMAND                ACTION
# sudo bash suridata.sh  Run (no arguments)
#
# LOG: /var/log/suridata.log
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

# path for cron
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# awk is a command, not a package: check it before its first use
command -v awk >/dev/null 2>&1 || { echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: awk not found -abort" >&2; exit 1; }

# logging
log_file="/var/log/suridata.log"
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
    log "ERROR: cannot open $(basename "$script_lock") -abort"
    exit 1
}
exec 200>"$script_lock"
if ! flock -n 200; then
    log "ERROR: script $(basename "$0") is already running -abort"
    exit 1
fi

# dependencies
for dep in jq ipset iptables ulogd2 coreutils grep iproute2 python3 util-linux sed; do
    if ! dpkg-query -W -f='${Status}' "$dep" 2>/dev/null | grep -q 'ok installed'; then
        log "ERROR: dependency '$dep' is not installed -abort"
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - one variable per thing validated; use directly with =~
UH_NETMASK='^(0\.0\.0\.0|128\.0\.0\.0|192\.0\.0\.0|224\.0\.0\.0|240\.0\.0\.0|248\.0\.0\.0|252\.0\.0\.0|254\.0\.0\.0|255\.0\.0\.0|255\.128\.0\.0|255\.192\.0\.0|255\.224\.0\.0|255\.240\.0\.0|255\.248\.0\.0|255\.252\.0\.0|255\.254\.0\.0|255\.255\.0\.0|255\.255\.128\.0|255\.255\.192\.0|255\.255\.224\.0|255\.255\.240\.0|255\.255\.248\.0|255\.255\.252\.0|255\.255\.254\.0|255\.255\.255\.0|255\.255\.255\.128|255\.255\.255\.192|255\.255\.255\.224|255\.255\.255\.240|255\.255\.255\.248|255\.255\.255\.252|255\.255\.255\.254|255\.255\.255\.255)$'
UH_IPV4='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$'
UH_UINT='^(0|[1-9][0-9]*)$'

rules_file="/var/lib/suricata/rules/suricata.rules"
eve_log="/var/log/suricata/eve.json"
offset_file="/var/lib/suricata/suridata.offset"
sids_file="/var/lib/suricata/suridata.sids"
out_file="/etc/suricata/acl/blocksuri.txt"
allow_file="/etc/suricata/acl/allowsuri.txt"
dns_file="/etc/suricata/acl/dns.txt"

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# EXCLUDED ADDRESSES
# Match IPv4 addresses against 0.0.0.0, which ipset rejects, loopback, dns.txt,
# allowsuri.txt and the calculated LAN and WAN bounds
is_excluded_ipv4() {
    local address="$1" address_int first_address last_address bound
    local octet_1 octet_2 octet_3 octet_4
    [[ "$address" =~ $UH_IPV4 ]] || return 1
    [[ "$address" != 0.0.0.0 && "$address" != 127.* && -z "${allow_ips[$address]:-}" ]] || return 0
    IFS=. read -r octet_1 octet_2 octet_3 octet_4 <<< "$address"
    address_int=$(( (octet_1 << 24) + (octet_2 << 16) + (octet_3 << 8) + octet_4 ))
    for bound in "${local_bounds[@]}"; do
        read -r first_address last_address <<< "$bound"
        if (( address_int >= first_address && address_int <= last_address )); then
            return 0
        fi
    done
    return 1
}

# APPLY
# Rebuilds the live ipset from blocksuri.txt and makes sure both rules are
# in place. Runs on every path, because an existing list must stay blocked
# even on a run that finds no SID to match.
apply_blocklist() {
    # IPSET UPDATE
    # Rebuilds the live ipset from blocksuri.txt on every run, so an IP
    # removed from the file by hand stops being blocked on the next run.
    # The new set is filled apart and swapped in, with no empty window.
    local ip load_failed=0 read_failed=0
    local -a load_ips=()
    if ! ipset -! create suridata hash:ip; then
        log "ERROR: cannot create ipset 'suridata' -abort"
        exit 1
    fi

    # the file is read whole first: publishing a half-read list would lift
    # blocks that are still current
    if [ ! -f "$out_file" ]; then
        log "WARNING: cannot read $(basename "$out_file") -alert"
        log "WARNING: ipset left as it is -alert"
        return 0
    fi

    while IFS= read -r ip || [[ -n "$ip" ]]; do
        [[ "$ip" =~ ^#.*$ || -z "$ip" ]] && continue
        if [[ "$ip" =~ $UH_IPV4 ]]; then
            load_ips+=("$ip")
        fi
    done < "$out_file" || read_failed=1
    if (( read_failed )); then
        log "WARNING: cannot read $(basename "$out_file") -alert"
        log "WARNING: ipset left as it is -alert"
        return 0
    fi

    if ! ipset -! create suridata_new hash:ip; then
        load_failed=1
        log "WARNING: cannot create ipset 'suridata_new' -alert"
    elif ! ipset flush suridata_new; then
        load_failed=1
        log "WARNING: cannot flush ipset 'suridata_new' -alert"
    else
        for ip in "${load_ips[@]}"; do
            if ! ipset add suridata_new "$ip" -exist; then
                load_failed=1
                log "WARNING: cannot add $ip to 'suridata_new' -alert"
                break
            fi
        done
    fi

    if (( load_failed )); then
        log "WARNING: load incomplete, current blocks kept -alert"
        ipset destroy suridata_new 2>/dev/null || true
    elif ipset swap suridata_new suridata; then
        log "INFO: ${#load_ips[@]} IP(s) published"
        if ! ipset destroy suridata_new; then
            log "WARNING: cannot destroy ipset 'suridata_new' -alert"
        fi
    else
        log "WARNING: cannot swap new set, current blocks kept -alert"
        ipset destroy suridata_new 2>/dev/null || true
    fi

    # IPTABLES RULES
    # Adds each rule only when it is absent, because this script runs from cron.
    # DROP goes in first so that NFLOG, inserted after it, ends up above it and
    # logs the attempt before the packet is discarded.
    iptables_insert() {
        iptables -t mangle -C PREROUTING "$@" 2>/dev/null && return 0
        if ! iptables -t mangle -I PREROUTING 1 "$@"; then
            log "WARNING: cannot apply iptables rule -alert"
        fi
    }
    iptables_insert -i "$INTERFACESv4" -m set --match-set suridata dst -j DROP
    iptables_insert -i "$INTERFACESv4" -m set --match-set suridata dst \
        -j NFLOG --nflog-prefix "SURIDATA DROP: "
}

# ------------------------------------------------------------------------------
# ENV
# ------------------------------------------------------------------------------

# PERMS
# Owner and mode of every .env this script reads
suridata_env="/etc/suricata/data/suridata.env"
env_specs=("$suridata_env root:root 640")
for env_spec in "${env_specs[@]}"; do
    read -r env_path env_owner_want env_perms_want <<< "$env_spec"
    if [ ! -f "$env_path" ]; then
        log "ERROR: $(basename "$env_path") not found -abort"
        exit 1
    fi
    env_owner=$(stat -c '%U:%G' "$env_path" 2>/dev/null)
    env_perms=$(stat -c '%a' "$env_path" 2>/dev/null)
    if [[ "$env_owner" != "$env_owner_want" ]] \
       || [[ "$env_perms" != "$env_perms_want" ]]; then
        if chown "$env_owner_want" "$env_path" 2>/dev/null \
           && chmod "$env_perms_want" "$env_path" 2>/dev/null; then
            log "INFO: $(basename "$env_path") perms fixed -fixed"
        else
            log "ERROR: cannot fix $(basename "$env_path") perms -abort"
            exit 1
        fi
    fi
done
unset env_specs env_spec env_path env_owner_want env_perms_want
unset env_owner env_perms

# LOAD_CONF
source "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/suridataenv.sh" || {
    log "ERROR: cannot load suridataenv.sh -abort"
    exit 1
}
env_keys="WAN_IFACE|INTERFACESv4|SERV_SUBNET|SERV_MASK"

# LOAD
load_suridata_env "$suridata_env" "$env_keys" || true

# KEY CHECK
# Collect every failure first, then decide -- a single abort reports them all
key_errors=()
# WAN_IFACE is optional: an absent line means a single LAN with no WAN to
# exclude. A present line must carry a value
if grep -q "^WAN_IFACE=" "$suridata_env" && [[ -z "${WAN_IFACE:-}" ]]; then
    key_errors+=("WAN_IFACE not set")
fi
if ! grep -q "^INTERFACESv4=" "$suridata_env"; then
    key_errors+=("INTERFACESv4 missing line")
elif [[ -z "${INTERFACESv4:-}" ]]; then
    key_errors+=("INTERFACESv4 not set")
fi
if ! grep -q "^SERV_SUBNET=" "$suridata_env"; then
    key_errors+=("SERV_SUBNET missing line")
elif [[ -z "${SERV_SUBNET:-}" ]]; then
    key_errors+=("SERV_SUBNET not set")
elif ! [[ "$SERV_SUBNET" =~ $UH_IPV4 ]]; then
    key_errors+=("SERV_SUBNET invalid IPv4")
fi
if ! grep -q "^SERV_MASK=" "$suridata_env"; then
    key_errors+=("SERV_MASK missing line")
elif [[ -z "${SERV_MASK:-}" ]]; then
    key_errors+=("SERV_MASK not set")
elif ! [[ "$SERV_MASK" =~ $UH_NETMASK ]]; then
    key_errors+=("SERV_MASK invalid netmask")
fi
if (( ${#key_errors[@]} > 0 )); then
    for key_error in "${key_errors[@]}"; do
        log "WARNING: $key_error -alert"
    done
    log "ERROR: ${#key_errors[@]} key(s) invalid in $(basename "$suridata_env") -abort"
    exit 1
fi
unset key_errors key_error

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------

log "INFO: suridata start..."

for input_file in "$rules_file" "$eve_log"; do
    if [ ! -f "$input_file" ]; then
        log "ERROR: $(basename "$input_file") not found -abort"
        exit 1
    fi
done

# EXCLUSION NETWORKS
# Use the configured LAN mask and, when a WAN exists, its current IPv4 prefixes
wan_cidrs=()
if [[ -n "${WAN_IFACE:-}" ]]; then
    mapfile -t wan_cidrs < <(ip -4 -o addr show dev "$WAN_IFACE" scope global 2>/dev/null | awk '{print $4}')
    if (( ${#wan_cidrs[@]} == 0 )); then
        log "ERROR: WAN_IFACE in $(basename "$suridata_env") has no IPv4 address -abort"
        exit 1
    fi
fi
# JSON list of [first, last] addresses as integers: the LAN from
# SERV_SUBNET and SERV_MASK, then each WAN prefix. jq reads it below.
range_inputs=("$SERV_SUBNET/$SERV_MASK" "${wan_cidrs[@]}")
local_ranges=""
for range_input in "${range_inputs[@]}"; do
    range_ip="${range_input%%/*}"
    range_mask="${range_input#*/}"
    if [[ "$range_mask" =~ ^(3[0-2]|[12][0-9]|[0-9])$ ]]; then
        range_mask=$(( (0xFFFFFFFF << (32 - range_mask)) & 0xFFFFFFFF ))
    elif [[ "$range_mask" =~ $UH_NETMASK ]]; then
        IFS=. read -r -a range_octets <<< "$range_mask"
        range_mask=$(( (range_octets[0] << 24) | (range_octets[1] << 16)
            | (range_octets[2] << 8) | range_octets[3] ))
    else
        range_ip=""
    fi
    [[ "$range_input" == */* && "$range_ip" =~ $UH_IPV4 ]] || {
        log "ERROR: cannot calculate exclusion networks -abort"
        exit 1
    }
    IFS=. read -r -a range_octets <<< "$range_ip"
    range_first=$(( ((range_octets[0] << 24) | (range_octets[1] << 16)
        | (range_octets[2] << 8) | range_octets[3]) & range_mask ))
    range_last=$(( range_first | (~range_mask & 0xFFFFFFFF) ))
    local_ranges+="${local_ranges:+, }[$range_first, $range_last]"
done
local_ranges="[$local_ranges]"
mapfile -t local_bounds < <(printf '%s' "$local_ranges" | jq -r '.[] | "\(.[0]) \(.[1])"')
touch "$out_file"

# ALLOW LISTS
# Addresses that are never blocked: the administrator's own list and dns.txt,
# which is used only when the administrator has placed it there
declare -A allow_ips=()
for list_file in "$dns_file" "$allow_file"; do
    [ -f "$list_file" ] || continue
    while IFS=$' \t\r' read -r ip _ || [[ -n "$ip" ]]; do
        if [[ "$ip" =~ $UH_IPV4 ]]; then allow_ips["$ip"]=1; fi
    done < "$list_file"
done

# EXCLUDED IP PURGE
# Remove listed addresses that belong to dns.txt, allowsuri.txt or an
# excluded network
excluded_ips=()
clean_file=$(mktemp "${out_file}.XXXXXX") || {
    log "ERROR: cannot create blocklist temporary file -abort"
    exit 1
}
while IFS= read -r ip || [[ -n "$ip" ]]; do
    [ -z "$ip" ] && continue
    if is_excluded_ipv4 "$ip"; then
        excluded_ips+=("$ip")
        continue
    fi
    if ! echo "$ip" >> "$clean_file"; then
        rm -f "$clean_file"
        log "ERROR: cannot write blocklist temporary file -abort"
        exit 1
    fi
done < "$out_file"
if (( ${#excluded_ips[@]} > 0 )); then
    if ! { chmod 600 "$clean_file" && mv -fT -- "$clean_file" "$out_file"; }; then
        rm -f "$clean_file"
        log "ERROR: cannot replace $(basename "$out_file") -abort"
        exit 1
    fi
    for ip in "${excluded_ips[@]}"; do
        ipset del suridata "$ip" 2>/dev/null || true
        log "INFO: $ip removed (excluded address)"
    done
    log "INFO: ${#excluded_ips[@]} excluded IP(s) purged"
else
    rm -f "$clean_file"
fi

# DROP SIDS
# The SIDs that suricata-update currently resolves to the drop action
mapfile -t drop_sids < <(grep '^drop ' "$rules_file" 2>/dev/null | grep -oP 'sid:\K\d+' | sort -u)
if [ "${#drop_sids[@]}" -eq 0 ]; then
    log "INFO: no drop SIDs in $(basename "$rules_file")"
    apply_blocklist
    log "INFO: suridata done"
    exit 0
fi

# SID maps are passed to jq via --slurpfile (file), never --argjson (argv):
# drop.conf's broad re: categories (ET MALWARE, ET PHISHING, ...) resolve to
# tens of thousands of SIDs, and that JSON blob blows past the shell's
# argument-length limit -- jq fails with "argument list too long".
sid_map_file= new_sid_map_file= sid_grep_file= backfill_raw_file= eve_chunk_file=
trap 'rm -f -- "${sid_map_file:-}" "${new_sid_map_file:-}" "${sid_grep_file:-}" "${backfill_raw_file:-}" "${eve_chunk_file:-}"' EXIT
if ! { sid_map_file=$(mktemp) &&
       new_sid_map_file=$(mktemp) &&
       sid_grep_file=$(mktemp) &&
       backfill_raw_file=$(mktemp) &&
       eve_chunk_file=$(mktemp); }; then
    log "ERROR: cannot create SID temporary file -abort"
    exit 1
fi
if ! printf '%s\n' "${drop_sids[@]}" | jq -R 'select(length>0)' | jq -s 'map({(.): true}) | add' > "$sid_map_file"; then
    log "ERROR: failed to build drop SID map -abort"
    exit 1
fi

# NEW DROP SIDS
# The SIDs that became drop since the last run, plus their past alerts.
# suricataupdate.sh runs once a day; any alert for a SID that already
# happened before its conversion to drop would otherwise be lost forever,
# since the scan below only tails NEW eve.json content. Backfill by doing a
# one-time full scan restricted to just the newly-dropped SIDs.
touch "$sids_file"
mapfile -t new_sids < <(comm -23 <(printf '%s\n' "${drop_sids[@]}") <(sort -u "$sids_file"))

backfill_ips=""
backfill_failed=0
if [ "${#new_sids[@]}" -gt 0 ]; then
    log "INFO: rescanning eve.json for ${#new_sids[@]} new drop SID(s)"
    if ! printf '%s\n' "${new_sids[@]}" | jq -R 'select(length>0)' | jq -s 'map({(.): true}) | add' > "$new_sid_map_file"; then
        log "ERROR: failed to build new SID map -abort"
        exit 1
    fi
    # Cheap text pre-filter before the expensive JSON parse: grep -F over
    # the whole file is far faster than jq parsing every line, and it's
    # safe to over-match (e.g. SID 201787 also matches inside 2017871) --
    # jq's exact-key lookup below still discards anything that isn't a
    # real match, this step only cuts down how much jq has to parse.
    # grep exits 1 when the SID has no history in eve.json, which is normal.
    # Anything above 1, or an incomplete pattern file, leaves the rescan pending.
    grep_status=2
    if printf '"signature_id":%s\n' "${new_sids[@]}" > "$sid_grep_file"; then
        grep -aF -f "$sid_grep_file" "$eve_log" > "$backfill_raw_file"
        grep_status=$?
    fi
    # eve.json holds one event per line, so a damaged line is read as text and
    # skipped. Without this a single damaged line would discard the whole scan.
    if (( grep_status > 1 )); then
        backfill_failed=1
        log "WARNING: cannot search eve.json for new SIDs -alert"
    elif ! backfill_ips=$(jq -rR --slurpfile sids "$new_sid_map_file" --argjson networks "$local_ranges" --arg ipv4_re "$UH_IPV4" '
        def loc:
            if type != "string" then false
            elif (test($ipv4_re) | not) then false
            else split(".") | map(tonumber) as $octets
            | if any($octets[]; . > 255) then false
              else ($octets | reduce .[] as $octet (0; . * 256 + $octet)) as $ip
              | any($networks[]; $ip >= .[0] and $ip <= .[1]) end
            end;
        (try fromjson catch null) as $eve_event
        | if ($eve_event | type) != "object" then "!"
          else $eve_event
            | select(.event_type=="alert")
            | select(.alert.signature_id != null)
            | select($sids[0][(.alert.signature_id|tostring)] == true)
            | select(.app_proto != "dns" or ((.alert.signature // "") | test("^ET (DROP|TOR) ")))
            | if (.src_ip|loc) and (.dest_ip|loc) then empty
              elif (.src_ip|loc) then .dest_ip
              elif (.dest_ip|loc) then .src_ip
              else empty end
          end
    ' "$backfill_raw_file" 2>>"$log_file"); then
        backfill_failed=1
        log "WARNING: jq failed rescanning eve.json for new SIDs -alert"
    fi
    if (( backfill_failed == 0 )); then
        backfill_bad=$(printf '%s\n' "$backfill_ips" | grep -c '^!$') || backfill_bad=0
        if (( backfill_bad > 0 )); then
            log "WARNING: $backfill_bad damaged line(s) in the SID rescan -alert"
        fi
        backfill_ips=$(printf '%s\n' "$backfill_ips" | grep -v '^!$')
    fi
    backfill_ips=$(printf '%s' "$backfill_ips" | sort -u)
fi

# the SID list only advances when its rescan finished: a failed backfill stays
# pending so the next run retries it, same criterion the eve scan uses
if (( backfill_failed )); then
    log "WARNING: new SIDs pending; retry next run -alert"
fi

# EVE JSON
# Reads only what eve.json grew since the last run, by saved offset
current_state=$(stat -c '%d:%i %s' "$eve_log" 2>/dev/null) || {
    log "ERROR: cannot inspect eve.json state -abort"
    exit 1
}
read -r current_identity current_size <<< "$current_state"
last_offset=0
last_identity=""
if [ -f "$offset_file" ]; then
    read -r last_offset last_identity < "$offset_file" || true
    [[ "$last_offset" =~ $UH_UINT ]] || last_offset=0
    if [ -n "$last_identity" ] && [ "$last_identity" != "$current_identity" ]; then
        log "INFO: eve.json identity changed -- offset reset to 0"
        last_offset=0
    fi
fi
if ! [ "$last_offset" -le "$current_size" ] 2>/dev/null; then
    log "INFO: eve.json truncated -- offset reset to 0"
    last_offset=0
fi

new_ips=""
jq_failed=0
read_failed=0
eve_bytes=0
if (( current_size > last_offset )); then
    if ! dd if="$eve_log" bs=64K iflag=skip_bytes,count_bytes skip="$last_offset" count="$((current_size - last_offset))" status=none > "$eve_chunk_file" 2>/dev/null; then
        read_failed=1
    else
        # eve.json holds one event per line, so a line ending on a newline is
        # complete. What follows the last newline is an event Suricata is still
        # writing: it stays pending and the offset stops before it. LC_ALL=C
        # makes awk count bytes, so a multibyte signature cannot shift it.
        eve_tail=0
        if [ -n "$(tail -c 1 "$eve_chunk_file")" ]; then
            eve_tail=$(LC_ALL=C awk 'BEGIN { RS = "\n" } END { print length($0) }' "$eve_chunk_file")
            [[ "$eve_tail" =~ $UH_UINT ]] || eve_tail=0
        fi
        eve_bytes=$(( $(stat -c%s "$eve_chunk_file") - eve_tail ))
        if (( eve_bytes > 0 )); then
            eve_scan=$(head -c "$eve_bytes" "$eve_chunk_file" | jq -rR --slurpfile sids "$sid_map_file" --argjson networks "$local_ranges" --arg ipv4_re "$UH_IPV4" '
        def loc:
            if type != "string" then false
            elif (test($ipv4_re) | not) then false
            else split(".") | map(tonumber) as $octets
            | if any($octets[]; . > 255) then false
              else ($octets | reduce .[] as $octet (0; . * 256 + $octet)) as $ip
              | any($networks[]; $ip >= .[0] and $ip <= .[1]) end
            end;
        (try fromjson catch null) as $eve_event
        | if ($eve_event | type) != "object" then "!"
          else $eve_event
            | select(.event_type=="alert")
            | select(.alert.signature_id != null)
            | select($sids[0][(.alert.signature_id|tostring)] == true)
            | select(.app_proto != "dns" or ((.alert.signature // "") | test("^ET (DROP|TOR) ")))
            | if (.src_ip|loc) and (.dest_ip|loc) then empty
              elif (.src_ip|loc) then .dest_ip
              elif (.dest_ip|loc) then .src_ip
              else empty end
          end
    ' 2>>"$log_file") || jq_failed=1
            if (( jq_failed == 0 )); then
                eve_bad=$(printf '%s\n' "$eve_scan" | grep -c '^!$') || eve_bad=0
                if (( eve_bad > 0 )); then
                    log "WARNING: $eve_bad damaged line(s) in the eve.json batch -alert"
                fi
                new_ips=$(printf '%s\n' "$eve_scan" | grep -v '^!$' | sed '/^$/d' | sort -u)
            fi
        fi
    fi
fi
if (( read_failed )); then
    log "WARNING: cannot read eve.json; retry next run -alert"
elif (( jq_failed )); then
    log "WARNING: eve.json parse failed; retry next run -alert"
fi

new_ips=$(printf '%s\n%s\n' "$new_ips" "$backfill_ips" | sed '/^$/d' | sort -u)

# NEW IPS
# Merges the valid, not-yet-listed, non-excluded IPs into blocksuri.txt. The
# list is replaced whole, so a failed write never leaves a cut address in it.
added_ips=()
write_failed=0
if [ -n "$new_ips" ]; then
    while IFS= read -r ip; do
        [ -z "$ip" ] && continue
        [[ "$ip" =~ $UH_IPV4 ]] || continue
        is_excluded_ipv4 "$ip" && continue
        grep -qxF "$ip" "$out_file" 2>/dev/null && continue
        added_ips+=("$ip")
    done <<< "$new_ips"
fi

if (( ${#added_ips[@]} > 0 )); then
    # Comments stay on top in their order; only the addresses are sorted
    sorted_file=$(mktemp "${out_file}.XXXXXX") || {
        log "ERROR: cannot create blocklist temporary file -abort"
        exit 1
    }
    if { grep '^#' "$out_file"; grep -hv '^#' "$out_file" <(printf '%s\n' "${added_ips[@]}") | sort -t . -k1,1n -k2,2n -k3,3n -k4,4n; } > "$sorted_file" \
        && chmod 600 "$sorted_file" && mv -fT -- "$sorted_file" "$out_file"; then
        for ip in "${added_ips[@]}"; do
            log "INFO: $ip added to blocksuri.txt"
        done
        log "INFO: ${#added_ips[@]} new IP(s) added"
    else
        rm -f "$sorted_file"
        write_failed=1
        log "WARNING: cannot update $(basename "$out_file") -alert"
    fi
fi

# STATE
# Advances only when every new address is on the list, so a failed write is
# retried on the next run
if (( write_failed == 0 )); then
    if (( read_failed == 0 && jq_failed == 0 )); then
        printf '%s %s\n' "$(( last_offset + eve_bytes ))" "$current_identity" > "$offset_file"
    fi
    if (( backfill_failed == 0 )) && ! printf '%s\n' "${drop_sids[@]}" > "$sids_file"; then
        log "WARNING: cannot update $(basename "$sids_file") -alert"
        log "WARNING: SID list may be incomplete -alert"
    fi
fi

apply_blocklist

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: suridata done"
