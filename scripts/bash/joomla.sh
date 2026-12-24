#!/bin/bash
# maravento.com
#
################################################################################
#
# Joomla install | remove
# FILE: joomla.sh
#
# DESCRIPTION: Interactive menu to install Joomla with its Apache/MySQL/PHP
# stack and local mkcert certificates, remove Joomla only, or remove the
# whole stack. Run as root.
#
# USAGE:
# COMMAND              ACTION
# sudo bash joomla.sh  Run (no arguments)
#
# Included: Apache/MySQL/PHP/mkcert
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

# start
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: joomla start..."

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

# conflicting packages
check_conflicts() {
    local role="$1"; shift
    local found=() dep_pkg
    for dep_pkg in "$@"; do
        if dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null | grep -q "ok installed"; then
            found+=("$dep_pkg")
        fi
    done
    if [ "${#found[@]}" -gt 0 ]; then
        for dep_pkg in "${found[@]}"; do
            echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: conflicting $role: $dep_pkg -alert"
        done
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: [1/2] apt purge can delete ALL its databases"
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: [2/2] back them up and verify the copy first -alert"
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: remove them with apt purge -abort" >&2
        exit 1
    fi
}

echo ""
echo "==== Joomla Installation Menu ===="
echo "1) Install Joomla & dependencies"
echo "2) Delete Joomla"
echo "3) Delete MySQL/Apache2/PHP/mkcert"
echo "4) Exit"
read -r -p "Select an option [1-4]: " menu_option
echo ""

# Conflicts first: nothing is installed or changed if MariaDB is present
if [ "$menu_option" = 1 ] && [ ! -d "/var/www/html/joomla" ]; then
    check_conflicts database mariadb-server mariadb-server-core mariadb-client mariadb-client-core
fi

# dependencies
net_checked=0
for dep in iproute2 libc-bin coreutils diffutils util-linux grep sed unzip curl; do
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

# Ask a password; empty answers retry, 3 empty answers abort
read_password() {
    local answer attempt
    for attempt in 1 2 3; do
        IFS= read -r -sp "$1" answer
        echo >&2
        if [[ "$answer" == *[![:space:]]* ]]; then
            printf '%s' "$answer"
            return 0
        fi
        [ "$attempt" -lt 3 ] && echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: password cannot be empty -retry" >&2
    done
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: password cannot be empty -abort" >&2
    return 1
}

install_joomla() {
    if [ -d "/var/www/html/joomla" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Joomla already installed -skip"
        return 0
    fi

    check_ipv4_interfaces
    check_internet

    # existing configurations that will be modified: ask first
    local existing_configs=() apache_php_ini config_answer
    for apache_php_ini in /etc/php/*/apache2/php.ini; do
        [ -f "$apache_php_ini" ] && existing_configs+=("$apache_php_ini")
    done
    if [ "${#existing_configs[@]}" -gt 0 ]; then
        echo "Joomla will modify these existing configurations:"
        printf ' %s\n' "${existing_configs[@]}"
        read -r -p "Continue with these changes? [y/N]: " config_answer || config_answer=""
        case "${config_answer,,}" in
            y|yes) ;;
            *) echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: installation cancelled"; return 0 ;;
        esac
    fi

    root_password=$(read_password "MySQL root password (if it already has one, the current one): ") || exit 1
    db_password=$(read_password "joomla_user password (if it already exists, the current one): ") || exit 1

    # Escape backslashes and single quotes for safe embedding in SQL string literals
    sqlroot_password="${root_password//\\/\\\\}"
    sqlroot_password="${sqlroot_password//\'/\'\'}"
    sqldb_password="${db_password//\\/\\\\}"
    sqldb_password="${sqldb_password//\'/\'\'}"

    retry_cmd "update package lists" apt update || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot update package lists -abort" >&2
        exit 1
    }
    retry_cmd "update packages" apt upgrade -y

    retry_cmd "install packages" apt install -y apache2 apache2-bin apache2-data apache2-doc apache2-utils || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install Apache prerequisites -abort" >&2
        exit 1
    }
    # apache2-doc breaks after apache2 installs or upgrades; reinstall it always
    retry_cmd "install packages" apt -qq install -y --reinstall apache2-doc || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot reinstall apache2-doc -abort" >&2
        exit 1
    }

    retry_cmd "install packages" apt install -y php php-mysql php-xml php-mbstring php-curl php-zip php-gd libapache2-mod-php php-cli php-intl php-bcmath || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install PHP prerequisites -abort" >&2
        exit 1
    }

    # First line of php -v: "PHP 8.3.6 (cli) ..."; keep major.minor
    php_version=$(php -v)
    php_version="${php_version%%$'\n'*}"
    php_version="${php_version#PHP }"
    php_version="${php_version%%-*}"
    php_version=$(cut -d. -f1-2 <<< "${php_version%% *}")
    php_ini="/etc/php/${php_version}/apache2/php.ini"

    if [ -f "$php_ini" ]; then
        if ! { [ -f "${php_ini}.bak" ] || cp -p "$php_ini" "${php_ini}.bak"; }; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot back up $php_ini -abort" >&2
            exit 1
        fi
        { sed -i -e 's/^memory_limit = .*/memory_limit = 512M/' \
            -e 's/^max_execution_time = .*/max_execution_time = 300/' \
            -e 's/^output_buffering = .*/output_buffering = off/' \
            -e 's~^;date.timezone =.*~date.timezone = America/Bogota~' "$php_ini" \
            && install_php_hardening "$php_ini"; } || {
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot edit $php_ini -abort" >&2
            exit 1
        }
        echo "php.ini updated in: $php_ini"
    else
        echo "$php_ini Not found"
    fi

    retry_cmd "install packages" apt install mysql-server --no-remove -y || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot install MySQL -abort" >&2
        exit 1
    }
    dpkg --configure -a
    retry_cmd "install packages" apt install -f

    secure_sql=$(cat <<EOF
ALTER USER 'root'@'localhost' IDENTIFIED WITH caching_sha2_password BY '${sqlroot_password}';
DELETE FROM mysql.user WHERE User='';
DROP DATABASE IF EXISTS test;
DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';
FLUSH PRIVILEGES;
EOF
)
    # A reinstall keeps MySQL: root then only accepts its current password
    if ! mysql -u root <<<"$secure_sql" 2>/dev/null &&
        ! mysql -u root -p"${root_password}" <<<"$secure_sql" 2>/dev/null; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] cannot log in to MySQL as root" >&2
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] use its current root password -abort" >&2
        exit 1
    fi

    db_exists=$(mysql -u root -p"${root_password}" -sse "SELECT SCHEMA_NAME FROM INFORMATION_SCHEMA.SCHEMATA WHERE SCHEMA_NAME='joomla_db'" 2>/dev/null) || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot query MySQL -abort" >&2
        exit 1
    }
    user_exists=$(mysql -u root -p"${root_password}" -sse "SELECT COUNT(*) FROM mysql.user WHERE user = 'joomla_user' AND host = 'localhost'" 2>/dev/null) || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot query MySQL -abort" >&2
        exit 1
    }

    if [ -z "$db_exists" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Creating joomla_db database..."
        mysql -u root -p"${root_password}" <<EOF || {
CREATE DATABASE joomla_db CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
EOF
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot create joomla_db -abort" >&2
            exit 1
        }
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: joomla_db exists -skip"
    fi

    if [ "${user_exists:-1}" -eq 0 ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Creating joomla_user user..."
        mysql -u root -p"${root_password}" <<EOF || {
CREATE USER 'joomla_user'@'localhost' IDENTIFIED BY '${sqldb_password}';
GRANT ALL PRIVILEGES ON joomla_db.* TO 'joomla_user'@'localhost';
FLUSH PRIVILEGES;
EOF
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot create joomla_user -abort" >&2
            exit 1
        }
    elif db_error=$(mysql -u joomla_user -p"${db_password}" joomla_db -e "SELECT 1" 2>&1 >/dev/null); then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: joomla_user exists -skip"
    elif [[ "$db_error" == *"ERROR 1045 "* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [1/2] joomla_user exists with another password" >&2
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: [2/2] use its current password -abort" >&2
        exit 1
    else
        db_error="${db_error##*ERROR }"
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: joomla_user cannot open joomla_db: error ${db_error%%[ :]*} -abort" >&2
        exit 1
    fi

    latest_version=$(curl -sf "https://api.github.com/repos/joomla/joomla-cms/releases/latest" | grep -oP '"tag_name": "\K[0-9.]+')

    if [ -z "$latest_version" ]; then
        latest_version=$(curl -sf "https://downloads.joomla.org/" | grep -oP 'Joomla_\d+\.\d+\.\d+-Stable-Full_Package\.zip' | sort -V | tail -n 1 | grep -oP '\d+\.\d+\.\d+')
        if [ -z "$latest_version" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot get latest Joomla version -abort" >&2
            exit 1
        fi
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: latest Joomla version: $latest_version"

    download_url="https://update.joomla.org/releases/$latest_version/Joomla_$latest_version-Stable-Full_Package.zip"

    get_file "$download_url" joomla.zip || exit 1

    # Removes the folder created here if the installation does not finish
    trap '' INT TERM
    if ! mkdir /var/www/html/joomla; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot create the Joomla folder -abort" >&2
        exit 1
    fi
    trap 'rm -rf /var/www/html/joomla' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    if ! unzip joomla.zip -d /var/www/html/joomla; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot extract joomla.zip -abort" >&2
        rm -f joomla.zip
        exit 1
    fi

    if ! chown -R www-data:www-data /var/www/html/joomla; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set Joomla owner and group -abort" >&2
        exit 1
    fi
    if ! chmod -R 755 /var/www/html/joomla; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot set Joomla permissions -abort" >&2
        exit 1
    fi
    rm -f joomla.zip

    if ! command -v mkcert &>/dev/null; then
        retry_cmd "install packages" apt install libnss3-tools -y
        mkcert_version=$(curl -sf "https://api.github.com/repos/FiloSottile/mkcert/releases/latest" | grep -oP '"tag_name": "\K[^"]+')
        mkcert_version="${mkcert_version:-v1.4.4}"
        get_file "https://github.com/FiloSottile/mkcert/releases/download/${mkcert_version}/mkcert-${mkcert_version}-linux-amd64" mkcert || exit 1
        if ! { chmod +x mkcert \
            && mv mkcert /usr/local/bin/mkcert; }; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot deploy mkcert -abort" >&2
            exit 1
        fi
        mkcert -install
    fi

    # Public copy of the CA certificate, without its key, for the local user
    if ! { mkcert localhost && install -D -m 644 "$(mkcert -CAROOT)/rootCA.pem" \
        /usr/local/share/mkcert/rootCA.pem; }; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot create the certificate -abort" >&2
        exit 1
    fi
    if ! { mkdir -p /etc/ssl/certs && mv localhost.pem /etc/ssl/certs/; }; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot publish certificate -abort" >&2
        exit 1
    fi
    if ! { mkdir -p /etc/ssl/private && mv localhost-key.pem /etc/ssl/private/; }; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot publish certificate key -abort" >&2
        exit 1
    fi

    cat > /etc/apache2/sites-available/joomla.conf <<EOF || {
# Joomla answers only to this server, on every site that serves its folder
<Directory /var/www/html/joomla>
    Options Indexes FollowSymLinks
    AllowOverride All
    Require local
    php_admin_flag file_uploads On
    php_admin_value upload_max_filesize 256M
    php_admin_value post_max_size 256M
</Directory>

<VirtualHost *:80>
    ServerAdmin joomla_user@localhost
    DocumentRoot /var/www/html

    ErrorLog \${APACHE_LOG_DIR}/joomla_error.log
    CustomLog \${APACHE_LOG_DIR}/joomla_access.log combined
</VirtualHost>

<VirtualHost *:443>
    ServerAdmin joomla_user@localhost
    DocumentRoot /var/www/html

    SSLEngine on
    SSLCertificateFile /etc/ssl/certs/localhost.pem
    SSLCertificateKeyFile /etc/ssl/private/localhost-key.pem

    ErrorLog \${APACHE_LOG_DIR}/joomla_error.log
    CustomLog \${APACHE_LOG_DIR}/joomla_access.log combined
</VirtualHost>
EOF
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot write joomla.conf -abort" >&2
        exit 1
    }

    if ! { a2enmod ssl && a2enmod rewrite && a2ensite joomla.conf \
        && apache2ctl configtest; }; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot enable the Joomla site -abort" >&2
        exit 1
    fi
    if ! systemctl reload-or-restart apache2; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot reload Apache -abort" >&2
        exit 1
    fi
    if ! curl -skf --noproxy '*' --max-time 10 --retry 5 --retry-delay 1 \
        --retry-connrefused -o /dev/null https://localhost/joomla/; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: Joomla does not answer at localhost -abort" >&2
        exit 1
    fi

    trap - EXIT INT TERM
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Joomla installed and Apache reloaded"
    echo "Access: https://localhost/joomla"
    echo "Config: https://localhost/joomla/administrator/index.php"
    echo
    echo "DB name: joomla_db"
    echo "DB user: joomla_user"
    echo "Password: one you chose at beginning of installation"
    echo "To trust the certificate, run this as your user, without sudo:"
    echo "CAROOT=/usr/local/share/mkcert mkcert -install"
}

delete_joomla() {
    IFS= read -r -sp "Enter the MySQL root password: " root_password
    echo
    if [[ "$root_password" != *[![:space:]]* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: password cannot be empty -abort" >&2
        exit 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Removing Joomla..."
    # Database first: if it cannot be removed, the files stay
    if command -v mysql >/dev/null; then
        if ! mysql -u root -p"${root_password}" -e "SELECT 1" >/dev/null 2>&1; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot log in to MySQL as root -abort" >&2
            exit 1
        fi
        mysql -u root -p"${root_password}" <<EOF || {
DROP DATABASE IF EXISTS joomla_db;
DROP USER IF EXISTS 'joomla_user'@'localhost';
FLUSH PRIVILEGES;
EOF
            echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: MySQL cleanup failed -abort" >&2
            exit 1
        }
    fi
    rm -rf /var/www/html/joomla

    a2dissite joomla.conf
    rm -f /etc/apache2/sites-available/joomla.conf
    systemctl reload apache2
    rm -f /etc/ssl/certs/localhost.pem /etc/ssl/private/localhost-key.pem
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Joomla removed"
}

# Asks "$1" and returns 0 only on y/Y; Enter or anything else is No
confirm_component() {
    local answer
    read -r -p "$1 (y/N): " answer || answer=""
    [[ "$answer" =~ ^[Yy]$ ]]
}

# Lists the installed packages whose whole name matches the expression in "$1"
component_packages() {
    dpkg-query -W -f='${db:Status-Status} ${Package}\n' | awk -v names="^($1)\$" \
        '$1 != "not-installed" && $1 != "config-files" && $2 ~ names {print $2}'
}

# Purges the packages in "$2" only if apt changes no other package
purge_component() {
    local label="$1" packages="$2" changes others
    if ! changes=$(apt-get -s purge $packages); then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: $label kept, apt cannot check it -alert"
        return 1
    fi
    others=$(awk '/^(Inst|Remv|Purg) / {print $2}' <<< "$changes" | grep -vxF "$packages" | sort -u)
    if [ -n "$others" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: $label kept, apt would change others -alert"
        echo "Other packages affected:" $others
        return 1
    fi
    if ! apt-get purge -y $packages; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') WARNING: $label purge failed, data kept -alert"
        return 1
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $label removed"
}

# Asks "$2" about the packages that match "$3"; the paths after it are deleted
# only when those packages are gone
remove_component() {
    local label="$1" question="$2" packages
    packages=$(component_packages "$3")
    if [ -z "$packages" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $label not installed -skip"
        return 0
    fi
    echo "$label packages:" $packages
    if ! confirm_component "$question"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: $label kept -skip"
        return 0
    fi
    purge_component "$label" "$packages" && rm -rf "${@:4}"
}

# Each stack is confirmed on its own: the user may keep any of them. PHP goes
# before Apache2 because its module depends on it. Shared libraries are kept.
delete_dependencies() {
    local nss_package
    remove_component MySQL "Remove MySQL? It deletes ALL databases in /var/lib/mysql" \
        'mysql-server(-core)?(-[0-9.]+)?' \
        /var/lib/mysql /var/log/mysql
    remove_component PHP "Remove PHP and the modules Joomla installed?" \
        '(libapache2-mod-)?php[0-9.]*|php[0-9.]*-(common|cli|opcache|readline|mysql|xml|mbstring|curl|zip|gd|intl|bcmath)' \
        /etc/php /var/lib/php
    remove_component Apache2 "Remove Apache2? It deletes ALL sites in /var/www/html" \
        'apache2(-bin|-data|-doc|-utils)?' \
        /etc/apache2 /var/www/html /var/log/apache2

    nss_package=$(component_packages libnss3-tools)
    if confirm_component "Remove mkcert, its localhost certificate and libnss3-tools?"; then
        rm -f /usr/local/bin/mkcert /etc/ssl/certs/localhost.pem /etc/ssl/private/localhost-key.pem
        rm -f /usr/local/share/mkcert/rootCA.pem
        rmdir /usr/local/share/mkcert 2>/dev/null || true
        [ -z "$nss_package" ] || purge_component libnss3-tools "$nss_package"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: mkcert kept -skip"
    fi
}

# ------------------------------------------------------------------------------
# MENU
# ------------------------------------------------------------------------------

menu_option="${menu_option:-4}"

case "$menu_option" in
    1) install_joomla ;;
    2) delete_joomla ;;
    3) delete_dependencies ;;
    4) ;;
    *) echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: invalid option -abort" >&2; exit 1 ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

# end
echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: joomla done"
