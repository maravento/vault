#!/bin/bash
# maravento.com
#
################################################################################
#
# phpvbox -- phpVirtualBox web interface installer
# FILE: phpvbox.sh
#
# DESCRIPTION:
# Installs phpVirtualBox, a web interface for VirtualBox, under Apache.
# Requires VirtualBox 7.x already installed.
#
# USAGE:
# COMMAND               ACTION
# sudo bash phpvbox.sh  Run (no arguments)
#
################################################################################

set -euo pipefail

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

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: phpvbox start..."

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

check_ipv4_interfaces
check_internet

# existing configurations that will be modified: ask first
existing_configs=()
[ -f /etc/default/virtualbox ] && existing_configs+=(/etc/default/virtualbox)
for apache_php_ini in /etc/php/*/apache2/php.ini; do
    [ -f "$apache_php_ini" ] && existing_configs+=("${apache_php_ini%/*}/conf.d/99-project-php-hardening.ini")
done
if [ "${#existing_configs[@]}" -gt 0 ]; then
    echo "Configuration targets:"
    printf ' %s\n' "${existing_configs[@]}"
    echo "Apache and vboxweb-service will be restarted."
    read -r -p "Continue with these changes? [y/N]: " config_answer || config_answer=""
    case "${config_answer,,}" in
        y|yes) ;;
        *) echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: installation cancelled"
           echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: phpvbox done"
           exit 0 ;;
    esac
fi

# check dependencies
pkgs=(bsdutils util-linux unzip apache2 apache2-bin apache2-data apache2-doc apache2-utils libapache2-mod-php php php-soap php-xml curl procps cron iproute2 libc-bin coreutils diffutils passwd grep sed)
missing=()
for dep_pkg in "${pkgs[@]}"; do
    [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" == *"ok installed"* ]] || missing+=("$dep_pkg")
done
unavailable=()
for dep_pkg in "${missing[@]}"; do
    apt-cache show "$dep_pkg" &>/dev/null || unavailable+=("$dep_pkg")
done
if [ "${#unavailable[@]}" -gt 0 ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] not in APT: ${unavailable[*]}" >&2
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] install them manually -abort" >&2
    exit 1
fi
if [ "${#missing[@]}" -gt 0 ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Waiting for APT/DPKG locks to be released..."
    apt_lock_timeout=120
    apt_lock_elapsed=0
    while lslocks -rno PATH | grep -E '^/var/(lib/(dpkg/lock(-frontend)?|apt/lists/lock)|cache/apt/archives/lock)$' > /dev/null; do
        if [ "$apt_lock_elapsed" -ge "$apt_lock_timeout" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: APT/DPKG locks still held after ${apt_lock_timeout}s -abort" >&2
            exit 1
        fi
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: waiting for apt lock (${apt_lock_elapsed}s)"
        sleep 5
        apt_lock_elapsed=$((apt_lock_elapsed + 5))
    done
    retry_cmd "update package lists" apt-get -qq update || { printf '%s ERROR: package list update failed -abort\n' "$(date '+%Y-%m-%d %H:%M:%S')" >&2; exit 1; }
    if ! retry_cmd "install packages" apt-get -y install "${missing[@]}"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install ${missing[*]} -abort" >&2
        exit 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: installed: ${missing[*]}"
else
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: dependencies OK"
fi
# apache2-doc breaks after apache2 installs or upgrades; reinstall it always
if ! retry_cmd "install packages" apt-get -qq install -y --reinstall apache2-doc; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot reinstall apache2-doc -abort" >&2
    exit 1
fi

# check Virtualbox 7x
output=$(dpkg -l | grep -P 'virtualbox-\d+\.\d+' | awk '{print $2}' || true)
if ! echo "$output" | grep -q "virtualbox-7"; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: VirtualBox 7 not installed -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

install_php_hardening() (
    local conf_dir="${1%/*}/conf.d" target staged
    [ -d "$conf_dir" ] || return 1
    target="$conf_dir/99-project-php-hardening.ini"
    staged=$(mktemp -- "$target.XXXXXXXX") || return 1
    trap 'rm -f -- "$staged"' EXIT
    cat > "$staged" <<'PHP_HARDENING' || return 1
expose_php = Off
display_errors = Off
display_startup_errors = Off
log_errors = On
allow_url_include = Off
enable_dl = Off
session.use_strict_mode = 1
session.use_only_cookies = 1
session.cookie_httponly = 1
session.upload_progress.enabled = 0
file_uploads = Off
upload_max_filesize = 2M
post_max_size = 8M
max_file_uploads = 20
PHP_HARDENING
    [ ! -L "$target" ] || return 1
    if [ -e "$target" ]; then
        [ -f "$target" ] || return 1
        if cmp -s -- "$staged" "$target" && [ "$(stat -c %a -- "$target")" = 644 ]; then
            return 0
        fi
        [ -f "$target.bak" ] || cp -p -- "$target" "$target.bak" || return 1
    fi
    chmod 0644 -- "$staged" && mv -fT -- "$staged" "$target"
)

# Download a file and log the result; a failed file is removed
get_file() {
    local source_url="$1" target_file="$2" http_code curl_status
    http_code=$(curl -sL --retry 2 --connect-timeout 10 -w '%{http_code}' -o "$target_file" "$source_url")
    curl_status=$?
    case "$http_code" in
        200)
            if [ "$curl_status" -eq 0 ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') SAVED: $(basename "$target_file")"
                return 0
            fi
            echo "$(date '+%Y-%m-%d %H:%M:%S') PARTIAL: $source_url" ;;
        000) echo "$(date '+%Y-%m-%d %H:%M:%S') TIMEOUT: $source_url" ;;
        5*) echo "$(date '+%Y-%m-%d %H:%M:%S') BUSY: $http_code $source_url" ;;
        404|410) echo "$(date '+%Y-%m-%d %H:%M:%S') BROKEN: $http_code $source_url" ;;
        *) echo "$(date '+%Y-%m-%d %H:%M:%S') HTTP_ERROR: $http_code $source_url" ;;
    esac
    rm -f "$target_file"
    return 1
}

# ------------------------------------------------------------------------------
# PHPVBOX
# ------------------------------------------------------------------------------

# phpVirtualBox answers only to this server
cat > /etc/apache2/conf-available/phpvirtualbox.conf <<'PHPVBOX_CONF' || {
<Directory /var/www/html/phpvirtualbox>
    Require local
</Directory>
PHPVBOX_CONF
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot write phpvirtualbox.conf -abort" >&2
    exit 1
}
if ! a2enconf -q phpvirtualbox; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot enable phpvirtualbox.conf -abort" >&2
    exit 1
fi
if ! systemctl reload-or-restart apache2; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot reload apache2 -abort" >&2
    exit 1
fi

(
    work_dir=$(mktemp -d) || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot create temporary directory -abort" >&2
        exit 1
    }
    trap 'rm -rf -- "$work_dir"' EXIT
    cd -- "$work_dir"
    # download phpvirtualbox
    get_file "https://github.com/phpvirtualbox/phpvirtualbox/archive/master.zip" master.zip || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: master.zip not available -abort" >&2
        exit 1
    }
    download_sha256="$(sha256sum master.zip | awk '{print $1}')"
    echo "master.zip SHA256: $download_sha256"
    unzip -q master.zip
    # ren config
    mv phpvirtualbox-master/config.php-example phpvirtualbox-master/config.php
    #mv phpvirtualbox-master/recovery.php-disabled phpvirtualbox-master/recovery.php
    # change user
    safe_local_user=$(printf '%s' "$local_user" | sed -e 's/[\&:]/\\&/g')
    sed -i "0,/var \\\$username/{/var \\\$username/s:'vbox':'$safe_local_user':}" phpvirtualbox-master/config.php
    # a reinstall keeps the user's config.php
    if [ -f /var/www/html/phpvirtualbox/config.php ]; then
        cp -p /var/www/html/phpvirtualbox/config.php phpvirtualbox-master/config.php
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: existing config.php kept"
    fi
    # move folder to final path (remove previous install to avoid nesting on reinstall)
    rm -rf /var/www/html/phpvirtualbox
    mv phpvirtualbox-master/ /var/www/html/phpvirtualbox
)
# set chown
chown -R www-data:www-data /var/www/html/phpvirtualbox
# config.php holds a system password: only Apache and root can read it
chmod 640 /var/www/html/phpvirtualbox/config.php
# create virtualbox file config
if [ -f /etc/default/virtualbox ] && [ ! -f /etc/default/virtualbox.bak ]; then
    cp -p /etc/default/virtualbox /etc/default/virtualbox.bak || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot back up /etc/default/virtualbox -abort" >&2
        exit 1
    }
fi
echo "VBOXWEB_USER=$local_user" | tee /etc/default/virtualbox
echo "VBOXWEB_HOST=localhost" | tee -a /etc/default/virtualbox
# add user to vboxusers group if not already a member
if ! id -nG "$local_user" | grep -qw vboxusers; then
    usermod -aG vboxusers "$local_user"
fi
for apache_php_ini in /etc/php/*/apache2/php.ini; do
    [ -f "$apache_php_ini" ] || continue
    install_php_hardening "$apache_php_ini" || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot write 99-project-php-hardening.ini -abort" >&2
        exit 1
    }
done

# restart services
if ! service apache2 restart; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot restart apache2 -abort" >&2
    exit 1
fi
service vboxweb-service stop >/dev/null 2>&1 || true
if ! service vboxweb-service start; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot start vboxweb-service -abort" >&2
    exit 1
fi

# Creating the script
cat > /etc/init.d/phpvbox_port.sh <<'PHPVBOX_PORT'
#!/bin/bash
if pgrep -x vboxwebsrv > /dev/null; then
    echo "vboxweb OK"
  else
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: vboxweb starting..."
    service vboxweb-service start
    sleep 10
    # check again
    if pgrep -x vboxwebsrv > /dev/null; then
        echo "vboxweb start successful"
    else
        echo "vboxweb failed to start"
        logger "vboxweb failed to start"
    fi
fi
PHPVBOX_PORT
# execution permissions
chmod +x /etc/init.d/phpvbox_port.sh

# Add the task to /etc/cron.d (single file per project)
cron_tmp=$(mktemp)
printf '%s\n' "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" "*/30 * * * * root /etc/init.d/phpvbox_port.sh" > "$cron_tmp"
install -m 644 -o root -g root "$cron_tmp" /etc/cron.d/phpvbox
rm -f "$cron_tmp"
if ! service cron restart; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot restart cron -abort" >&2
    exit 1
fi
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: script and cron task added"
echo
if grep -q "^var \$password = 'pass';" /var/www/html/phpvirtualbox/config.php; then
    echo "Before using it, edit: /var/www/html/phpvirtualbox/config.php"
    echo "Replace 'pass' with the system password of: $local_user"
fi
echo "Access: http://localhost/phpvirtualbox"
echo "Default user: admin / Default password: admin"
echo "Go to: Admin menu -> Change Password"
echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: default admin password; change it -alert"
echo "Use vinagre or remmina to connect (activate Enable Server into Remote Display of VM)"

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: phpvbox done"
