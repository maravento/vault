#!/bin/bash
# maravento.com
#
################################################################################
#
# Services Monitor module installation/uninstallation script for Webmin
# FILE: servicemon.sh
#
# DESCRIPTION:
# Installs or uninstalls the Services Monitor module for Webmin, a web
# interface to monitor, start, stop and restart systemd services.
#
# USAGE:
# COMMAND                              ACTION
# sudo bash servicemon.sh              Interactive menu
# sudo bash servicemon.sh --install    Install
# sudo bash servicemon.sh --uninstall  Uninstall
# sudo bash servicemon.sh -h           Show usage
# sudo bash servicemon.sh --help       Show usage
#
# Run with no argument for an interactive menu.
#
# Webmin is required by the module.
# --install offers to install Webmin when it is missing.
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

# logging
log() {
    if [[ "$1" == ERROR:* ]]; then
        printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >&2
    else
        printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1"
    fi
}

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

require_commands() {
    local command_name
    for command_name in "$@"; do
        if ! command -v "$command_name" >/dev/null 2>&1; then
            log "ERROR: missing command '$command_name' -abort"
            return 1
        fi
    done
}

require_webmin() {
    if [ ! -d /usr/share/webmin ] && [ ! -d /etc/webmin ]; then
        log "ERROR: Webmin is not installed on this system -abort"
        return 1
    fi
}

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
for dep in coreutils util-linux iproute2 libc-bin grep sed; do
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

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

mod_name="servicemon"
mod_dir="/usr/share/webmin/$mod_name"
etc_dir="/etc/webmin/$mod_name"

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# Install the Webmin platform only after explicit confirmation.
webmin_usable() {
    [ -f /usr/share/webmin/web-lib.pl ] &&
        [ -f /usr/share/webmin/ui-lib.pl ] &&
        [ -d /etc/webmin ]
}

install_webmin() (
    local repo_url="https://raw.githubusercontent.com/webmin/webmin/master"
    local setup_script

    require_commands ip awk getent apt-get mktemp rm sh sleep || return 1
    check_ipv4_interfaces
    check_internet

    if ! command -v curl >/dev/null 2>&1; then
        if ! apt-get update -qq || ! apt-get install -y curl; then
            log "ERROR: cannot install curl for Webmin -abort"
            return 1
        fi
    fi

    setup_script=$(mktemp) || {
        log "ERROR: cannot create Webmin setup file -abort"
        return 1
    }
    trap 'rm -f -- "$setup_script"' EXIT

    if ! curl --fail --silent --show-error --location --retry 3 \
        --connect-timeout 10 --max-time 90 -o "$setup_script" \
        "$repo_url/webmin-setup-repo.sh"; then
        log "ERROR: cannot download Webmin repository setup -abort"
        return 1
    fi
    if ! sh "$setup_script" --force --install-packages=webmin </dev/null; then
        log "ERROR: cannot configure the Webmin APT repository -abort"
        return 1
    fi
    if ! apt-get install -y --install-recommends webmin; then
        log "ERROR: cannot install Webmin -abort"
        return 1
    fi
    if ! webmin_usable; then
        log "ERROR: Webmin installation files are incomplete -abort"
        return 1
    fi
)

# ------------------------------------------------------------------------------
# INSTALL
# ------------------------------------------------------------------------------

install_module() {
    local answer
    require_commands dpkg-query || return 1
    if ! webmin_usable; then
        if [ "$(dpkg-query -W -f='${Status}' webmin 2>/dev/null)" = "install ok installed" ]; then
            log "ERROR: Webmin installation files are incomplete -abort"
            return 1
        fi
        log "INFO: Services Monitor requires Webmin, not installed"
        if ! read -r -p 'Add the official APT repository and install Webmin? [y/N]: ' answer ||
            [[ "$answer" != y && "$answer" != Y ]]; then
            log "INFO: aborted by user"
            return 0
        fi
        install_webmin || return 1
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Creating Services Monitor module structure..."

    mkdir -p "$mod_dir/images"
    mkdir -p "$mod_dir/lang"
    mkdir -p "$mod_dir/help"
    mkdir -p "$etc_dir"

    cat > "$mod_dir/index.cgi" <<'INDEXCGI'
#!/usr/bin/perl
# Services Monitor - Main interface
use strict;
use warnings;

do '../web-lib.pl';
do '../ui-lib.pl';
&init_config();
&ReadParse();

our $module_name;
our %text;
our %in;
my %known_services = map { $_ => 1 } get_all_services();

foreach my $key (keys %in) {
    if ($key =~ /^(start|stop|restart)_(.+)$/) {
        my $action = $1;
        my $service = $2;

        unless (exists $known_services{$service}) {
            &ui_print_header(undef, "Error", "");
            print "<p>Invalid service: " . &html_escape($service) . "</p>";
            &ui_print_footer("/", $text{'index'});
            exit 1;
        }

        system("logger", "-t", "servicemon", "-p", "daemon.info",
               "User action: $action on service $service");

        system("systemctl", $action, $service);

        sleep 2;

        my $status = check_service_status($service);

        if ($action eq 'stop' && $status ne 'active') {
            system("logger", "-t", "servicemon", "-p", "daemon.warning", "Service stopped: $service");
        } elsif ($action eq 'start' && $status eq 'active') {
            system("logger", "-t", "servicemon", "-p", "daemon.info", "Service started: $service");
        } elsif ($action eq 'restart' && $status eq 'active') {
            system("logger", "-t", "servicemon", "-p", "daemon.info", "Service restarted: $service");
        }

        my $timestamp = time();
        &redirect("index.cgi?nocache=$timestamp");
    }
}

our %text;
&load_language($module_name);

our %config;
&read_file("$ENV{'WEBMIN_CONFIG'}/$module_name/config", \%config);

my $filter_mode = $config{'filter_mode'} || 'default';

my $auto_refresh = $config{'auto_refresh'} || '0';
my $refresh_interval = $config{'refresh_interval'} || '30';

$refresh_interval = 30 if $refresh_interval !~ /^\d+$/ || $refresh_interval < 5;

print "Cache-Control: no-cache, no-store, must-revalidate, max-age=0\r\n";
print "Pragma: no-cache\r\n";
print "Expires: Thu, 01 Jan 1970 00:00:00 GMT\r\n";

&ui_print_header(undef, $text{'index_title'}, "", undef, 1, 1);

print <<'EOCSS';
<style>
.service-table {
    width: 100%;
    border-collapse: collapse;
    background: white;
    box-shadow: 0 2px 4px rgba(0,0,0,0.1);
    border-radius: 6px;
    overflow: hidden;
}
.service-table th {
    background: linear-gradient(to bottom, #f8f9fa 0%, #e9ecef 100%);
    padding: 12px 15px;
    text-align: left;
    font-weight: 600;
    color: inherit;
    border-bottom: 2px solid #dee2e6;
}
.service-table td {
    padding: 12px 15px;
    border-bottom: 1px solid #f1f3f5;
    color: inherit;
}
.service-table tr:hover {
    background-color: #f8f9fa;
}
.service-row-failed {
    background-color: #fff5f5;
}
.service-row-failed:hover {
    background-color: #ffe3e3;
}
.service-row-active {
    background-color: #f0fff4;
}
.service-row-active:hover {
    background-color: #d4f4dd;
}
.status-badge {
    display: inline-block;
    padding: 4px 12px;
    border-radius: 12px;
    font-size: 13px;
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.5px;
}
.status-active {
    background-color: #d4edda;
    color: #155724;
    border: 1px solid #c3e6cb;
}
.status-failed {
    background-color: #f8d7da;
    color: #721c24;
    border: 1px solid #f5c6cb;
}
.status-stopped, .status-activating, .status-deactivating {
    background-color: #e9ecef;
    color: #495057;
    border: 1px solid #ced4da;
}
.action-btn {
    padding: 6px 16px;
    border-radius: 4px;
    border: 1px solid;
    cursor: pointer;
    font-size: 13px;
    font-weight: 500;
    transition: all 0.2s;
}
.btn-start {
    background-color: #28a745;
    color: white;
    border-color: #28a745;
}
.btn-start:hover {
    background-color: #218838;
    transform: translateY(-1px);
    box-shadow: 0 2px 4px rgba(0,0,0,0.2);
}
.btn-stop {
    background-color: #dc3545;
    color: white;
    border-color: #dc3545;
}
.btn-stop:hover {
    background-color: #c82333;
    transform: translateY(-1px);
    box-shadow: 0 2px 4px rgba(0,0,0,0.2);
}
.btn-restart {
    background-color: #ffc107;
    color: #212529;
    border-color: #ffc107;
}
.btn-restart:hover {
    background-color: #e0a800;
    transform: translateY(-1px);
    box-shadow: 0 2px 4px rgba(0,0,0,0.2);
}
.btn-refresh {
    background-color: #007bff;
    color: white;
    border-color: #007bff;
    padding: 8px 20px;
    font-size: 14px;
}
.btn-refresh:hover {
    background-color: #0056b3;
}
.summary-box {
    margin: 20px 0;
    padding: 20px;
    background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
    border-radius: 8px;
    box-shadow: 0 4px 6px rgba(0,0,0,0.1);
    color: white;
}
.summary-box h3 {
    margin-top: 0;
    color: white;
    font-size: 20px;
    margin-bottom: 15px;
}
.summary-stats {
    display: flex;
    justify-content: space-around;
    flex-wrap: wrap;
    gap: 15px;
}
.stat-item {
    background: rgba(255,255,255,0.2);
    padding: 15px 25px;
    border-radius: 6px;
    text-align: center;
    backdrop-filter: blur(10px);
}
.stat-number {
    font-size: 32px;
    font-weight: bold;
    display: block;
    margin-bottom: 5px;
}
.stat-label {
    font-size: 13px;
    opacity: 0.9;
    text-transform: uppercase;
    letter-spacing: 1px;
}
.service-name {
    font-weight: 600;
    color: inherit;
    font-size: 14px;
}
.service-icon {
    font-size: 18px;
    margin-right: 8px;
}
.alert-banner {
    padding: 15px 20px;
    border-radius: 6px;
    margin-bottom: 20px;
    display: flex;
    align-items: center;
    font-weight: 500;
}
.alert-success {
    background-color: #d4edda;
    color: #155724;
    border-left: 4px solid #28a745;
}
.alert-warning {
    background-color: #fff3cd;
    color: #856404;
    border-left: 4px solid #ffc107;
}
.alert-info {
    background-color: #d1ecf1;
    color: #0c5460;
    border-left: 4px solid #17a2b8;
}
.refresh-indicator {
    position: fixed;
    bottom: 20px;
    right: 20px;
    background: rgba(0, 123, 255, 0.9);
    color: white;
    padding: 10px 20px;
    border-radius: 20px;
    font-size: 13px;
    box-shadow: 0 4px 6px rgba(0,0,0,0.3);
    z-index: 1000;
}
</style>
EOCSS

my @all_services = get_all_services();

print &ui_form_start("index.cgi", "post");

my $total_services = 0;
my $active_services = 0;
my $failed_services = 0;

my @failed_list = ();
my @stopped_list = ();
my @changing_list = ();
my %state_of;
my @active_list = ();

foreach my $service (@all_services) {
    my $status = check_service_status($service);
    $state_of{$service} = $status;

    if ($status eq 'active') {
        push @active_list, $service;
    } elsif ($status eq 'stopped') {
        push @stopped_list, $service;
    } elsif ($status eq 'activating' || $status eq 'deactivating') {
        push @changing_list, $service;
    } else {
        push @failed_list, $service;
    }
}

print "<div class='summary-box'>";
print "<h3> $text{'summary_title'}</h3>";
print "<div class='summary-stats'>";

$total_services = scalar(@all_services);
$active_services = scalar(@active_list);
$failed_services = scalar(@failed_list);

print "<div class='stat-item'>";
print "<span class='stat-number'>$total_services</span>";
print "<span class='stat-label'>$text{'summary_total'}</span>";
print "</div>";

print "<div class='stat-item'>";
print "<span class='stat-number' style='color: #d4edda;'>$active_services</span>";
print "<span class='stat-label'>$text{'summary_active'}</span>";
print "</div>";

print "<div class='stat-item'>";
print "<span class='stat-number'>" . scalar(@stopped_list) . "</span>";
print "<span class='stat-label'>$text{'summary_stopped'}</span>";
print "</div>";

print "<div class='stat-item'>";
print "<span class='stat-number'>" . scalar(@changing_list) . "</span>";
print "<span class='stat-label'>$text{'summary_changing'}</span>";
print "</div>";

print "<div class='stat-item'>";
print "<span class='stat-number' style='color: #f8d7da;'>$failed_services</span>";
print "<span class='stat-label'>$text{'summary_failed'}</span>";
print "</div>";

print "</div>";
print "</div>";

my $filter_text = $text{'filter_showing_default'};
if ($filter_mode eq 'active') {
    $filter_text = $text{'filter_showing_active'};
} elsif ($filter_mode eq 'failed') {
    $filter_text = $text{'filter_showing_failed'};
}

print "<div class='alert-banner alert-info'>";
print " <strong>$filter_text</strong>";
print "</div>";

if ($failed_services == 0) {
    print "<div class='alert-banner alert-success'>";
    print " <strong>$text{'summary_all_ok'}</strong>";
    print "</div>";
} else {
    print "<div class='alert-banner alert-warning'>";
    print " <strong>$failed_services $text{'summary_needs_attention'}</strong>";
    print "</div>";
}

print "<table class='service-table'>";
print "<thead>";
print "<tr>";
print "<th style='width: 40%;'>$text{'table_service'}</th>";
print "<th style='width: 25%;'>$text{'table_status'}</th>";
print "<th style='width: 35%; text-align: center;'>$text{'table_actions'}</th>";
print "</tr>";
print "</thead>";
print "<tbody>";

my $services_shown = 0;

if ($filter_mode eq 'default' || $filter_mode eq 'failed') {
    foreach my $service (@failed_list, $filter_mode eq 'default' ? (@changing_list, @stopped_list) : ()) {
        my $state = $state_of{$service};
        my $display_name = $service;
        $display_name =~ s/\.service$//;

        print "<tr class='service-row-$state'>";
        print "<td><span class='service-icon'> </span><span class='service-name'>$display_name</span></td>";
        print "<td><span class='status-badge status-$state'> $text{'status_' . $state}</span></td>";
        print "<td style='text-align: center;'>";
        print &ui_submit($text{'action_start'}, "start_$service", undef, undef, "class='action-btn btn-start'");
        print " ";
        print &ui_submit($text{'action_restart'}, "restart_$service", undef, undef, "class='action-btn btn-restart'");
        print "</td>";
        print "</tr>";
        $services_shown++;
    }
}

if ($filter_mode eq 'default' || $filter_mode eq 'active') {
    foreach my $service (@active_list) {
        my $display_name = $service;
        $display_name =~ s/\.service$//;

        print "<tr class='service-row-active'>";
        print "<td><span class='service-icon'> </span><span class='service-name'>$display_name</span></td>";
        print "<td><span class='status-badge status-active'> $text{'status_active'}</span></td>";
        print "<td style='text-align: center;'>";
        print &ui_submit($text{'action_stop'}, "stop_$service", undef, undef, "class='action-btn btn-stop'");
        print " ";
        print &ui_submit($text{'action_restart'}, "restart_$service", undef, undef, "class='action-btn btn-restart'");
        print "</td>";
        print "</tr>";
        $services_shown++;
    }
}

if ($services_shown == 0) {
    print "<tr>";
    print "<td colspan='3' style='text-align: center; padding: 30px; color: #666;'>";
    print "$text{'filter_no_services'}";
    print "</td>";
    print "</tr>";
}

print "</tbody>";
print "</table>";

print "<div style='margin-top: 20px; text-align: center;'>";
print &ui_submit($text{'action_refresh'}, "refresh", undef, undef, "class='action-btn btn-refresh'");
print "</div>";

print &ui_form_end();

if ($auto_refresh eq '1') {
    my $interval_ms = $refresh_interval * 1000;
    print <<AUTOREFRESH;
<div class='refresh-indicator' id='refreshIndicator'>
 Auto-refresh: <span id='countdown'>$refresh_interval</span>s
</div>

<script>
var refreshInterval = $refresh_interval;
var countdown = refreshInterval;
var countdownElement = document.getElementById('countdown');

function updateCountdown() {
    countdown--;
    if (countdown <= 0) {
        location.reload();
    } else {
        countdownElement.textContent = countdown;
    }
}

setInterval(updateCountdown, 1000);
</script>
AUTOREFRESH
}

&ui_print_footer("/", $text{'index'});

sub get_all_services {
    my @services;
    my $output = `systemctl list-unit-files --type=service --state=enabled --no-pager --no-legend 2>/dev/null`;
    # systemd lists a template, not its enabled instances (wg-quick@wg0.service)
    my %instances = map { m{([^/]+)$} ? ($1 => 1) : () }
        glob('/etc/systemd/system/*.{wants,requires}/*@?*.service');
    foreach my $instance (keys %instances) {
        my $state = `systemctl is-enabled \Q$instance\E 2>/dev/null`;
        $output .= "$instance enabled\n" if $state eq "enabled\n";
    }

    my %seen;
    foreach my $line (split(/\n/, $output)) {
        if ($line =~ /^(\S+\.service)\s+/) {
            my $service = $1;
            next if $service =~ /\@\.service$/;
            next if $service =~ /^(NetworkManager-|cloud-|snap|getty@|nvidia-|podman-|systemd-|grub-|e2scrub|dmesg|gpu-manager|secureboot-|ua-|ubuntu-advantage)/;
            next if $service =~ /^(thermald|sssd|blueman-|anacron|libvirtd|nut-driver|samba-ad-dc|ssl-cert)\.service$/;
            next if $seen{$service}++;
            push @services, $service;
        }
    }

    return sort @services;
}

sub check_service_status {
    my ($service) = @_;
    my $active_output = `systemctl is-active \Q$service\E 2>/dev/null`;
    chomp($active_output);
    return 'active' if $active_output eq 'active';
    # a service that ended without errors is stopped, not failed
    return 'stopped' if $active_output eq 'inactive';
    if ($active_output eq 'activating' || $active_output eq 'deactivating') {
        # a service restarted again and again after an error is failed
        my $detail = `systemctl show \Q$service\E --property=SubState --property=Result 2>/dev/null`;
        return 'failed' if $detail =~ /^SubState=auto-restart/m && $detail !~ /^Result=success$/m;
        return $active_output;
    }
    return 'failed';
}

INDEXCGI

    chmod +x "$mod_dir/index.cgi"

    cat > "$mod_dir/module.info" <<'EOF'
desc=Services Monitor
longdesc=Monitor and manage system services
category=system
os_support=*-linux
version=1.0
depends=webmin
EOF

    cat > "$mod_dir/module.info.es" <<'EOF'
desc=Monitor de Servicios
longdesc=Monitorea y gestiona servicios del sistema
category=system
os_support=*-linux
version=1.0
depends=webmin
EOF

    cat > "$mod_dir/lang/en" <<'EOF'
index_title=Services Monitor
index_table=System Services Status
table_service=Service
table_status=Status
table_actions=Actions
status_active=Active
status_failed=Failed
status_stopped=Stopped
status_activating=Starting
status_deactivating=Stopping
action_start=Start
action_stop=Stop
action_restart=Restart
action_refresh=Refresh Status
summary_title=Summary
summary_total=Total services
summary_active=Active services
summary_failed=Failed services
summary_stopped=Stopped services
summary_changing=Starting or stopping
summary_all_ok=No failed services
summary_needs_attention=service(s) require attention
index=Webmin Index
index_return=Return to Services Monitor
config_title=Services Monitor Configuration
config_header=Module Configuration
config_about_title=About This Module
config_about_desc=Services Monitor is a Webmin module that allows you to monitor and manage system services that are enabled to start automatically. It provides a modern and user-friendly interface for service management.
config_features_title=Features
config_feature_1=Monitor all enabled system services in real-time
config_feature_2=Start, stop, and restart services with one click
config_feature_3=Visual status indicators (Active, Stopped, Starting, Stopping, Failed)
config_feature_4=Syslog integration for all service actions
config_feature_5=Multi-language support (English and Spanish)
config_location_title=Module Locations
config_module_dir=Module directory
config_config_dir=Configuration directory
config_access_url=Access URL
config_logs_title=System Logs
config_logs_desc=All service actions are logged to syslog with the tag 'servicemon'. You can view them using:
config_notifications_title=System Logs
config_notifications_desc=All service actions are logged to syslog with the tag 'servicemon'.
config_filter_title=Service Display Filter
config_filter_desc=Select which services to display in the main interface:
config_filter_default=Default (All services)
config_filter_active=Active services only
config_filter_failed=Failed services only
config_filter_help=This setting controls which services are shown in the main monitor interface. 'Default' shows all services, 'Active' shows only running services, and 'Failed' shows only failed services.
config_save=Save Configuration
config_saved=Configuration saved successfully
config_refresh_title=Auto-Refresh Settings
config_refresh_desc=Configure automatic page refresh to monitor services in real-time.
config_auto_refresh=Enable auto-refresh
config_refresh_interval=Refresh interval (seconds)
config_refresh_help=When enabled, the page will automatically reload every X seconds. Minimum recommended: 30 seconds to avoid excessive server load.
filter_showing_default=Showing: All services
filter_showing_active=Showing: Active services only
filter_showing_failed=Showing: Failed services only
filter_no_services=No services match the current filter
EOF

    cat > "$mod_dir/lang/es" <<'EOF'
index_title=Monitor de Servicios
index_table=Estado de Servicios del Sistema
table_service=Servicio
table_status=Estado
table_actions=Acciones
status_active=Activo
status_failed=Fallido
status_stopped=Detenido
status_activating=Iniciando
status_deactivating=Deteniendo
action_start=Iniciar
action_stop=Detener
action_restart=Reiniciar
action_refresh=Actualizar Estado
summary_title=Resumen
summary_total=Total de servicios
summary_active=Servicios activos
summary_failed=Servicios fallidos
summary_stopped=Servicios detenidos
summary_changing=Iniciando o deteniendo
summary_all_ok=No hay servicios fallidos
summary_needs_attention=servicio(s) que requieren atencion
index=Indice de Webmin
index_return=Volver al Monitor de Servicios
config_title=Configuracion del Monitor de Servicios
config_header=Configuracion del Modulo
config_about_title=Acerca de Este Modulo
config_about_desc=Monitor de Servicios es un modulo de Webmin que le permite monitorear y gestionar servicios del sistema que estan habilitados para iniciarse automaticamente. Proporciona una interfaz moderna y facil de usar para la gestion de servicios.
config_features_title=Caracteristicas
config_feature_1=Monitorear todos los servicios del sistema habilitados en tiempo real
config_feature_2=Iniciar, detener y reiniciar servicios con un clic
config_feature_3=Indicadores visuales de estado (Activo, Detenido, Iniciando, Deteniendo, Fallido)
config_feature_4=Integracion con syslog para todas las acciones de servicios
config_feature_5=Soporte multiidioma (Ingles y Espanol)
config_location_title=Ubicaciones del Modulo
config_module_dir=Directorio del modulo
config_config_dir=Directorio de configuracion
config_access_url=URL de acceso
config_logs_title=Registros del Sistema
config_logs_desc=Todas las acciones de servicios se registran en syslog con la etiqueta 'servicemon'. Puede verlos usando:
config_notifications_title=Registros del Sistema
config_notifications_desc=Todas las acciones de servicios se registran en syslog con la etiqueta 'servicemon'.
config_filter_title=Filtro de Visualizacion de Servicios
config_filter_desc=Seleccione que servicios mostrar en la interfaz principal:
config_filter_default=Predeterminado (Todos los servicios)
config_filter_active=Solo servicios activos
config_filter_failed=Solo servicios fallidos
config_filter_help=Esta configuracion controla que servicios se muestran en la interfaz principal del monitor. 'Predeterminado' muestra todos los servicios, 'Activo' muestra solo los servicios en ejecucion, y 'Fallido' muestra solo los servicios fallidos.
config_save=Guardar Configuracion
config_saved=Configuracion guardada exitosamente
config_refresh_title=Configuracion de Auto-actualizacion
config_refresh_desc=Configure la recarga automatica de la pagina para monitorear servicios en tiempo real.
config_auto_refresh=Activar auto-actualizacion
config_refresh_interval=Intervalo de actualizacion (segundos)
config_refresh_help=Cuando esta activado, la pagina se recargara automaticamente cada X segundos. Minimo recomendado: 30 segundos para evitar carga excesiva del servidor.
filter_showing_default=Mostrando: Todos los servicios
filter_showing_active=Mostrando: Solo servicios activos
filter_showing_failed=Mostrando: Solo servicios fallidos
filter_no_services=No hay servicios que coincidan con el filtro actual
EOF

    cat > "$mod_dir/config.info" <<'EOF'
filter_mode=Service Display Filter,4,default-Default (All services),active-Active services only,failed-Failed services only
auto_refresh=Auto-refresh,1,1-Enabled,0-Disabled
refresh_interval=Refresh interval (seconds),3,30
EOF

    cat > "$mod_dir/config.info.es" <<'EOF'
filter_mode=Filtro de Visualizacion de Servicios,4,default-Predeterminado (Todos los servicios),active-Solo servicios activos,failed-Solo servicios fallidos
auto_refresh=Auto-actualizacion,1,1-Activado,0-Desactivado
refresh_interval=Intervalo de actualizacion (segundos),3,30
EOF

    cat > "$mod_dir/defaultconfig" <<'EOF'
filter_mode=default
auto_refresh=0
refresh_interval=30
EOF

    # write the default settings only if there are none
    if [ ! -f "$etc_dir/config" ] && ! cat > "$etc_dir/config" <<'EOF'
filter_mode=default
auto_refresh=0
refresh_interval=30
EOF
    then
        rm -f "$etc_dir/config"
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot create servicemon settings -abort" >&2
        exit 1
    fi

    cat > "$mod_dir/servicemon-lib.pl" <<'EOF'
#!/usr/bin/perl
# Services Monitor library functions

do '../web-lib.pl';
do '../ui-lib.pl';
&init_config();

1;
EOF

    chmod +x "$mod_dir/servicemon-lib.pl"

    cat > "$mod_dir/install_check.pl" <<'EOF'
#!/usr/bin/perl
# Check if systemctl is available

do '../web-lib.pl';

sub module_install_check {
    if (!&has_command("systemctl")) {
        return "systemctl command not found - systemd is required";
    }
    return undef;
}
EOF

    chmod +x "$mod_dir/install_check.pl"

    cat > "$mod_dir/help/intro.html" <<'EOF'
<header>Services Monitor</header>

<h3>Introduction</h3>
<p>The Services Monitor module allows you to view and manage system services that are enabled to start automatically. It provides a simple interface to start, stop, and restart services.</p>

<h3>Features</h3>
<ul>
<li>View all enabled system services</li>
<li>See service status (Active, Stopped, Starting, Stopping or Failed)</li>
<li>Start, stop, or restart services</li>
<li>Real-time status updates</li>
<li>Automatic notifications via syslog</li>
<li>Configurable service filtering</li>
</ul>

<h3>Service Status</h3>
<p><b>Active:</b> The service is currently running</p>
<p><b>Stopped:</b> The service is not running and ended without errors</p>
<p><b>Starting / Stopping:</b> The service is changing state</p>
<p><b>Failed:</b> The service ended with an error or cannot start</p>

<h3>Service Filtering</h3>
<p>You can configure which services to display in the module configuration:</p>
<ul>
<li><b>Default:</b> Shows all services</li>
<li><b>Active only:</b> Shows only running services</li>
<li><b>Failed only:</b> Shows only failed services</li>
</ul>

<h3>Notifications</h3>
<p>When a service is stopped, the module will:</p>
<ul>
<li>Log the event to syslog with tag 'servicemon'</li>
</ul>

<footer>
EOF

    cat > "$mod_dir/help/intro.es.html" <<'EOF'
<header>Monitor de Servicios</header>

<h3>Introduccion</h3>
<p>El modulo Monitor de Servicios le permite ver y gestionar servicios del sistema que estan habilitados para iniciarse automaticamente. Proporciona una interfaz simple para iniciar, detener y reiniciar servicios.</p>

<h3>Caracteristicas</h3>
<ul>
<li>Ver todos los servicios del sistema habilitados</li>
<li>Ver el estado de los servicios (Activo, Detenido, Iniciando, Deteniendo o Fallido)</li>
<li>Iniciar, detener o reiniciar servicios</li>
<li>Actualizaciones de estado en tiempo real</li>
<li>Notificaciones automaticas via syslog</li>
<li>Filtrado configurable de servicios</li>
</ul>

<h3>Estado de los Servicios</h3>
<p><b>Activo:</b> El servicio esta actualmente en ejecucion</p>
<p><b>Detenido:</b> El servicio no esta en ejecucion y termino sin errores</p>
<p><b>Iniciando / Deteniendo:</b> El servicio esta cambiando de estado</p>
<p><b>Fallido:</b> El servicio termino con un error o no puede iniciarse</p>

<h3>Filtrado de Servicios</h3>
<p>Puede configurar que servicios mostrar en la configuracion del modulo:</p>
<ul>
<li><b>Predeterminado:</b> Muestra todos los servicios</li>
<li><b>Solo activos:</b> Muestra solo servicios en ejecucion</li>
<li><b>Solo fallidos:</b> Muestra solo servicios fallidos</li>
</ul>

<h3>Notificaciones</h3>
<p>Cuando un servicio se detiene, el modulo:</p>
<ul>
<li>Registra el evento en syslog con la etiqueta 'servicemon'</li>
</ul>

<footer>
EOF

    cat > "$mod_dir/CHANGELOG" <<'EOF'
Version 1.1 (2024)
- Added configurable service filtering
- Filter options: Default (All), Active only, Failed only
- Enhanced configuration interface

Version 1.0 (2024)
- Initial release
- Monitor enabled system services
- Start, stop, and restart services
- Multi-language support (English and Spanish)
- Real-time status updates
- Syslog integration for service events
- Modern and user-friendly interface
- Configuration page with module information
EOF

    icon_b64=$(mktemp)
    cat > "$icon_b64" << 'ICONEOF'
R0lGODlhMAAwAPAAAAAAAAAAACH5BAEAAAAALAAAAAAwADAAAAKrhI+py+0Po5wqJEszCpyf7mkUiAGkOJJqiUKr2krvGS/zDdYGzusmj6vdLjPfynb0/XIVmnLZQTKfsOZU95I6W8NNUQj8yq5hcWRbzk62xOA5BIX/Pj0XML6rP9JuvJ3v4cTGAChncpFR+JSXtshIlgSm5mWWWPlYJdLVFqmxSdlpOQmayRU6isXnGHfnqEhVyBITazgbuxiFWXKlxFJ6uGpVGywsS3yMHFMAADs=
ICONEOF

    base64 -d "$icon_b64" > "$mod_dir/images/icon.gif" || true
    rm -f "$icon_b64"

    if ! chown -R root:root "$mod_dir" "$etc_dir"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set servicemon owner and group -abort" >&2
        exit 1
    fi
    if ! chmod -R 755 "$mod_dir"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set servicemon permissions -abort" >&2
        exit 1
    fi
    chmod 644 "$mod_dir"/*.info* "$mod_dir/lang/"* "$mod_dir/help/"* "$mod_dir/CHANGELOG" 2>/dev/null || true
    chmod 755 "$mod_dir"/*.cgi "$mod_dir"/*.pl 2>/dev/null || true
    chmod 644 "$mod_dir/images/"* 2>/dev/null || true

    if [ -f /etc/webmin/webmin.acl ]; then
        if ! grep -qE "^root:.*\bservicemon\b" /etc/webmin/webmin.acl 2>/dev/null; then
            sed -i.bak 's/\(^root:.*\)/\1 servicemon/' /etc/webmin/webmin.acl
            rm -f /etc/webmin/webmin.acl.bak
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: module added to webmin.acl"
        fi
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: webmin.acl not found, ACL not updated -alert"
    fi

    rm -f /var/webmin/module.infos.cache

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Restarting Webmin service..."
    systemctl restart webmin.service 2>/dev/null || /etc/webmin/restart 2>/dev/null || true

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Services Monitor installed"
    echo "Module location: $mod_dir"
    echo "Config location: $etc_dir"
    echo ""
    echo "Features:"
    echo "Modern and user-friendly interface"
    echo "Syslog integration (tag: servicemon)"
    echo "Real-time service monitoring"
    echo "Configuration page available"
    echo "Configurable service filtering"
    echo ""
    echo "Please log out and log back into Webmin to see new module"
    echo "You can find it under 'System' category"
    webmin_port=$(awk -F= '$1 == "port" {print $2; exit}' /etc/webmin/miniserv.conf 2>/dev/null) || webmin_port=""
    if [[ "$webmin_port" =~ $UH_UINT ]] && (( ${#webmin_port} <= 5 && webmin_port >= 1 && webmin_port <= 65535 )); then
        echo "https://localhost:${webmin_port}/servicemon/"
    else
        echo "Webmin path: /servicemon/"
    fi
    unset webmin_port
    echo ""
    echo "To view syslog entries: grep servicemon /var/log/syslog"
    echo ""
}

# ------------------------------------------------------------------------------
# UNINSTALL
# ------------------------------------------------------------------------------

uninstall_module() {
    require_webmin || return 1
    if [ ! -d "$mod_dir" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: module not installed -skip"
        return 0
    fi

    rm -rf "$mod_dir"
    rm -rf "$etc_dir"
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: module directories removed"

    if [ -f /etc/webmin/webmin.acl ]; then
        if grep -q "servicemon" /etc/webmin/webmin.acl 2>/dev/null; then
            sed -i.bak 's/ servicemon//g' /etc/webmin/webmin.acl
            rm -f /etc/webmin/webmin.acl.bak
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: module removed from webmin.acl"
        fi
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: webmin.acl not found, ACL not updated -alert"
    fi

    rm -f /var/webmin/module.infos.cache
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: module cache cleared"

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Restarting Webmin service..."
    systemctl restart webmin.service 2>/dev/null || /etc/webmin/restart 2>/dev/null || true

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Services Monitor uninstalled"
}

show_menu() {
    echo ""
    echo "==== Services Monitor Webmin Installation Menu ===="
    echo "1) Install module"
    echo "2) Uninstall module"
    echo "3) Exit"
    echo -n "Select an option [1-3] [3]: "
}

show_usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "--install Install Services Monitor module"
    echo "--uninstall Uninstall Services Monitor module"
    echo "-h, --help Show this help message"
    echo ""
    echo "If no option is provided, interactive menu will be shown"
    echo ""
    echo "Examples:"
    echo "$0 --install # Install module without menu"
    echo "$0 --uninstall # Uninstall module without menu"
    echo "$0 # Show interactive menu"
    echo ""
}

main() {
    if [ $# -gt 0 ]; then
        case "$1" in
            --install)
                install_module || exit 1
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: servicemon done"
                exit 0
                ;;
            --uninstall)
                uninstall_module || exit 1
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: servicemon done"
                exit 0
                ;;
            -h|--help)
                show_usage
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: servicemon done"
                exit 0
                ;;
            *)
                echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2
                echo ""
                show_usage
                exit 1
                ;;
        esac
    fi

    while true; do
        show_menu
        read -r option || return 1
        echo ""
        if [ -z "$option" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: no option selected, exit -skip"
            option=3
        fi

        case $option in
            1)
                install_module || return 1
                break
                ;;
            2)
                uninstall_module || return 1
                break
                ;;
            3)
                break
                ;;
            *)
                echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: invalid option -retry"
                sleep 2
                ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: servicemon start..."

main "$@" || exit 1

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: servicemon done"
