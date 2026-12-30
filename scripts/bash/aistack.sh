#!/bin/bash
# maravento.com
#
################################################################################
#
# AI STACK MANAGER - Dockerized Version
# FILE: aistack.sh
#
# DESCRIPTION: Installs and manages a local AI stack in Docker, and the LLM
# models it serves. Models are handled apart from the stack installation, and
# online providers can be connected through Open WebUI.
#
# Stack: Docker + Portainer + Ollama + Open WebUI
# Optional: OpenCode CLI (AI CLI tool, runs natively)
# OpenCode Desktop (AI GUI app, native .deb package)
# LM Studio (desktop app for local LLMs, requires GUI)
#
# USAGE:
# COMMAND                                                   ACTION
# sudo bash aistack.sh                                      Interactive menu
# sudo bash aistack.sh --install stack                      Install
# sudo bash aistack.sh --install opencode                   Install
# sudo bash aistack.sh --install opencode-desktop appimage  Install
# sudo bash aistack.sh --install opencode-desktop deb       Install
# sudo bash aistack.sh --update opencode                    Update
# sudo bash aistack.sh --update opencode-desktop            Update
# sudo bash aistack.sh --uninstall all                      Uninstall
# sudo bash aistack.sh --uninstall opencode                 Uninstall
# sudo bash aistack.sh --uninstall opencode-desktop         Uninstall
# sudo bash aistack.sh --status                             Show status
# sudo bash aistack.sh --model                              Manage models
# sudo bash aistack.sh -h                                   Show usage
# sudo bash aistack.sh --help                               Show usage
#
# --install [stack|opencode|opencode-desktop] (default: stack)
# --update opencode|opencode-desktop
# --uninstall [all|opencode|opencode-desktop] (default: all)
# --install opencode-desktop [appimage|deb]
# --status | --model | --help
# Without arguments, runs interactive menu
#
# LOG: aistack.log (in the script directory)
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

# logging
script_dir="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
log_file="${script_dir}/aistack.log"
{ > "$log_file"; } 2>/dev/null || true
log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then echo "$msg" >&2; else echo "$msg"; fi
}
info() { log "INFO: $*"; }
warn() { log "WARNING: $*"; }
err()  { log "ERROR: $*"; }
abort() { err "$*"; exit 1; }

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
    abort "no local user; create one with sudo access -abort"
fi
info "local user: $local_user"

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

# dependencies (network checks, before the menu)
net_checked=0
for dep in iproute2 libc-bin sudo coreutils findutils util-linux passwd grep sed curl less jq file ca-certificates gnupg lsb-release; do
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

# Download a URL to a file; a failure logs the matching label with the full URL.
# A fourth argument replaces the silent mode, for example --progress-bar
download_file() {
    local label="$1" url="$2" dest="$3" display="${4:--sS}" http_code status=0
    http_code=$(retry_cmd "$label" curl -fL "$display" -w '%{http_code}' "$url" -o "$dest") || status=$?
    if [ "$status" -eq 0 ]; then
        # name shown in the log: the saved file if the URL has a query, else its last part
        if [[ "$url" == *\?* ]]; then log "SAVED: $(basename "${dest%.part}")"; else log "SAVED: $(basename "$url")"; fi
        return 0
    fi
    # label for the last three digits: the code of the final attempt
    case "${http_code: -3}" in
        2??) log "PARTIAL: $url" ;;
        5??) log "BUSY: ${http_code: -3} $url" ;;
        404|410) log "BROKEN: ${http_code: -3} $url" ;;
        ""|000) log "TIMEOUT: $url" ;;
        *) log "HTTP_ERROR: ${http_code: -3} $url" ;;
    esac
    return "$status"
}

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

# CONFIGURATION
# Declare the application paths, ports and component flags
aibase_dir="/home/$local_user/aiworker"
openwebui_port=3000
ollama_port=11434
portainer_port=9000

# Ensure the base directory exists and belongs to the local user from the start
sudo -u "$local_user" bash -c "mkdir -p \"$aibase_dir\""

has_gpu=false
hasnvidia_docker=false

# GPU Detection
detect_gpu() {
    has_gpu=false
    hasnvidia_docker=false
    local gpu_names docker_runtimes

    if ! command -v nvidia-smi &>/dev/null; then
        info "nvidia-smi unavailable; using CPU"
        return 0
    fi
    if ! gpu_names=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null); then
        abort "cannot query NVIDIA GPU -abort"
    fi
    if [[ -z "$gpu_names" ]]; then
        info "No NVIDIA GPU reported; using CPU"
        return 0
    fi
    has_gpu=true
    info "NVIDIA GPU: ${gpu_names%%$'\n'*}"

    if ! command -v docker &>/dev/null; then
        return 0
    fi
    if ! docker_runtimes=$(docker info --format '{{range $name, $runtime := .Runtimes}}{{println $name}}{{end}}' 2>/dev/null); then
        abort "cannot query Docker runtimes -abort"
    fi
    if grep -Fxq nvidia <<< "$docker_runtimes"; then
        hasnvidia_docker=true
    fi
    return 0
}

# NATIVE COMPONENTS
# True when a program outside Docker listens on the port
port_used_outside_docker() {
    grep -qE ":$1[[:space:]]" <<< "$2" || return 1
    ! docker ps --format '{{.Ports}}' 2>/dev/null | awk -F '[, ]+' -v port="$1" '
        {
            for (i = 1; i <= NF; i++) {
                if ($i !~ /->[0-9]+(-[0-9]+)?\/tcp$/) continue
                sub(/->.*/, "", $i)
                sub(/^.*:/, "", $i)
                n = split($i, p, "-")
                if (p[1] + 0 <= port + 0 && port + 0 <= p[n] + 0) found = 1
            }
        }
        END { exit !found }'
}

# Detect applications installed outside Docker
detect_native_components() {
    native_ollama=false
    native_openwebui=false
    native_portainer=false
    webuiport_used=false
    native_failed=()

    # ss exits 0 on some failures, so any diagnostic also means the check failed
    local tcp_listeners="" ss_err
    ss_err=$(mktemp 2>/dev/null) || ss_err=""
    if [ -z "$ss_err" ] || ! tcp_listeners=$(ss -lnt 2>"$ss_err") \
        || grep -q '[^[:space:]]' "$ss_err"; then
        warn "cannot check ports ${openwebui_port} and ${portainer_port} -alert"
        tcp_listeners=""
    fi
    [ -z "$ss_err" ] || rm -f -- "$ss_err"

    # Ollama native: binary or install directory
    if command -v ollama &>/dev/null || \
       [ -f "/usr/local/bin/ollama" ] || \
       [ -f "/usr/bin/ollama" ] || \
       [ -d "/usr/share/ollama" ]; then
        native_ollama=true
    fi

    # Open WebUI native: pip package
    if pip show open-webui &>/dev/null; then
        native_openwebui=true
    fi
    if port_used_outside_docker "$openwebui_port" "$tcp_listeners"; then
        webuiport_used=true
    fi

    # Portainer native: process on port 9000 outside Docker
    if port_used_outside_docker "$portainer_port" "$tcp_listeners"; then
        native_portainer=true
    fi
}

# NATIVE REMOVAL
# Offer removal of detected native applications
remove_native_components() {
    if [ "$native_ollama" = true ]; then
        echo ""
        warn "Native Ollama found outside Docker -alert"
        echo -e " ${text_dim}Paths: /usr/local/bin/ollama /usr/share/ollama ~/.ollama${text_reset}"
        read -rp " Remove native Ollama? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            systemctl stop ollama 2>/dev/null || true
            systemctl disable ollama 2>/dev/null || true
            rm -f /etc/systemd/system/ollama.service
            systemctl daemon-reload 2>/dev/null || true
            rm -f /usr/local/bin/ollama /usr/bin/ollama
            rm -rf /usr/share/ollama
            rm -rf "/home/$local_user/.ollama"
            id ollama &>/dev/null && userdel ollama 2>/dev/null || true
            ok "Native Ollama removed"
        fi
    fi

    if [ "$native_openwebui" = true ]; then
        echo ""
        warn "Native Open WebUI detected outside Docker -alert"
        read -rp " Remove native Open WebUI (pip uninstall)? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            if pip uninstall -y open-webui >/dev/null 2>&1; then
                ok "Native Open WebUI removed"
            else
                warn "Open WebUI pip uninstall failed -alert"
                native_failed+=("open-webui")
            fi
        fi
    fi

    if [ "$native_portainer" = true ]; then
        echo ""
        warn "port ${portainer_port} used outside Docker -alert"
        read -rp " Do you want to review and stop it manually? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            ss -tlnp | grep -E ":${portainer_port}[[:space:]]"
        fi
    fi
}

# ------------------------------------------------------------------------------
# MODEL CATALOG
# ------------------------------------------------------------------------------

# Independent from Apps -- fetched live, not hardcoded
selected_model=""

# COLORS
# Keep display variables empty for plain terminal output
text_red=''
text_green=''
text_yellow=''
text_cyan=''
text_magenta=''
text_white=''
text_dim=''
text_bold=''
text_reset=''

# DISPLAY
# Render terminal headings and status messages
header() {
    echo ""
    echo "==== $1 ===="
    echo -e " ${text_dim}Base directory: ${text_white}${aibase_dir}${text_reset}"
}

ok() { info "$*"; }
step() { echo -e "\n ${text_magenta}>>${text_reset} ${text_bold}$*${text_reset}"; }
line() { echo -e " ${text_dim}------------------------------------------------${text_reset}"; }

finish() {
    log "INFO: aistack done"
    exit 0
}

# FETCH MODELS
# Fetch the available model catalog from Ollama
# Unofficial endpoint (no documented public API for the full library),
# returns Ollama's own featured-models list: name + size, no license/RAM info.
fetch_available_models() {
    available_models=()

    local max_attempts=5
    local attempt=1
    local json=""
    while [ "$attempt" -le "$max_attempts" ]; do
        json=$(curl -fsSL --connect-timeout 5 --max-time 10 "https://ollama.com/api/tags" 2>/dev/null)
        if [[ -n "$json" ]] && jq -e '.models' &>/dev/null <<<"$json"; then
            break
        fi
        warn "Ollama catalog unavailable ($attempt/$max_attempts) -alert"
        attempt=$((attempt + 1))
        [ "$attempt" -le "$max_attempts" ] && sleep 5
    done

    if [[ -z "$json" ]] || ! jq -e '.models' &>/dev/null <<<"$json"; then
        warn "Ollama catalog failed after $max_attempts attempts -alert"
        return 1
    fi

    while IFS=$'\t' read -r name size; do
        [[ "${name##*/}" == *:* ]] || name+=":latest"
        available_models+=("${name}|${size}")
    done < <(jq -r '.models[] | [.name, .size] | @tsv' <<<"$json")

    [ "${#available_models[@]}" -gt 0 ]
}

# MODEL SELECTION
# Display the available models and read the selected model
select_model() {
    echo ""
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Fetching current model catalog from ollama.com..."
    if ! fetch_available_models; then
        err "model catalog unavailable; download aborted -abort"
        selected_model=""
        return 1
    fi

    echo ""
    echo "==== Available Models (live catalog) ===="

    local model_index=1
    local entry name size_h
    for entry in "${available_models[@]}"; do
        name="${entry%%|*}"
        size_h=$(numfmt --to=iec --suffix=B "${entry##*|}" 2>/dev/null || echo "${entry##*|}")
        echo -e " ${text_white}$model_index)${text_reset} $name ${text_dim}(${size_h})${text_reset}"
        model_index=$((model_index+1))
    done

    echo "0) Cancel"
    read -rp " -> Select model [0-${#available_models[@]}]: " choice
    echo ""

    if [[ "$choice" == "0" ]]; then
        selected_model=""
        info "model selection cancelled -skip"
        return 0
    elif [[ "$choice" =~ $UH_UINT ]] && [ "${#choice}" -le 5 ] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#available_models[@]}" ]; then
        selected_model="${available_models[$((choice-1))]%%|*}"
    else
        err "Invalid selection -abort"
        selected_model=""
        return 1
    fi

    echo ""
    ok "Model selected: ${selected_model}"
    sleep 1
}

# CONTAINERS
# Install Docker and Portainer
install_docker() {
    step "Installing Docker + Portainer"

    if command -v docker &> /dev/null; then
        ok "Docker is already installed"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing Docker..."
        retry_cmd "update package lists" apt-get update -qq 2>/dev/null || true

        # GPG key
        local key_dir=/etc/apt/keyrings key_stage
        if ! mkdir -p -- "$key_dir" || ! key_stage=$(mktemp -d "$key_dir/docker-key.XXXXXX"); then
            err "Cannot stage Docker GPG key -abort"
            exit 1
        fi
        if ! download_file "download signing key" "https://download.docker.com/linux/ubuntu/gpg" "$key_stage/key.asc"; then
            err "Docker GPG key download failed -abort"
            rm -rf -- "$key_stage"
            exit 1
        fi
        dockergpg_fingerprint=$(gpg --with-fingerprint --with-colons "$key_stage/key.asc" 2>/dev/null \
            | awk -F: '/^fpr/{print $10; exit}')
        dockergpg_expected="9DC858229FC7DD38854AE2D88D81803C0EBFCD88"
        if [ "$dockergpg_fingerprint" != "$dockergpg_expected" ]; then
            err "[1/2] Got: ${dockergpg_fingerprint:-<empty>}"
            err "[2/2] Docker GPG key fingerprint mismatch -abort"
            rm -rf -- "$key_stage"
            exit 1
        fi
        if ! gpg --dearmor -o "$key_stage/docker.gpg" "$key_stage/key.asc" ||
           ! chmod 644 "$key_stage/docker.gpg" ||
           ! mv -fT -- "$key_stage/docker.gpg" "$key_dir/docker.gpg"; then
            rm -rf -- "$key_stage"
            err "Cannot store Docker GPG key -abort"
            exit 1
        fi
        rm -rf -- "$key_stage"

        # Add repository
        echo \
            "deb [arch=$(dpkg --print-architecture) \
            signed-by=/etc/apt/keyrings/docker.gpg] \
            https://download.docker.com/linux/ubuntu \
            $(lsb_release -cs) stable" | \
            tee /etc/apt/sources.list.d/docker.list > /dev/null

        # Install Docker
        retry_cmd "update package lists" apt-get update || abort "package list update failed -abort"
        retry_cmd "install packages" apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || abort "package installation failed -abort"

        mkdir -p /etc/docker
        systemctl start docker
        systemctl enable docker
        usermod -aG docker "$local_user"

        ok "Docker installed successfully"
    fi

    # Verify Docker Compose plugin
    if ! docker compose version &>/dev/null; then
        err "Docker Compose plugin not available -abort"
        exit 1
    fi

    # Install Portainer
    local containers
    if ! containers=$(docker ps -a --format '{{.Names}}' 2>/dev/null); then
        abort "cannot list Docker containers -abort"
    fi
    if grep -Fxq 'portainer' <<< "$containers"; then
        docker start portainer >/dev/null || abort "cannot start Portainer -abort"
        ok "Portainer already running"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing Portainer..."
        docker volume create portainer_data 2>/dev/null || true
        docker run -d -p ${portainer_port}:9000 --name portainer --restart=always \
            -v /var/run/docker.sock:/var/run/docker.sock \
            -v portainer_data:/data portainer/portainer-ce:lts \
            || abort "cannot start Portainer -abort"

        ok "Portainer installed"
        info "Access: http://localhost:${portainer_port}"
    fi
}

# GPU SUPPORT
# Install NVIDIA container support when a compatible GPU is detected
install_nvidia_docker() {
    if [ "$has_gpu" = true ] && [ "$hasnvidia_docker" = false ]; then
        step "Installing NVIDIA Container Toolkit"

        # Add NVIDIA repository - using keyrings (apt-key is deprecated)
        local key_dir=/etc/apt/keyrings key_stage nvidia_key_fpr
        if ! mkdir -p -- "$key_dir" || ! key_stage=$(mktemp -d "$key_dir/nvidia-docker-key.XXXXXX"); then
            err "Cannot stage NVIDIA Docker GPG key -abort"
            exit 1
        fi
        if ! download_file "download signing key" "https://nvidia.github.io/libnvidia-container/gpgkey" "$key_stage/key.asc"; then
            err "Failed to download NVIDIA Docker GPG key -abort"
            rm -rf -- "$key_stage"
            exit 1
        fi
        if ! nvidia_key_fpr=$(gpg --batch --with-colons --show-keys "$key_stage/key.asc" |
            awk -F: '$1 == "pub" { primary = 1 } $1 == "fpr" && primary { print $10; primary = 0 }') ||
           [[ "$nvidia_key_fpr" != C95B321B61E88C1809C4F759DDCAE044F796ECB0 ]]; then
            rm -rf -- "$key_stage"
            err "NVIDIA GPG key fingerprint mismatch -abort"
            exit 1
        fi
        if ! gpg --dearmor -o "$key_stage/nvidia-docker.gpg" "$key_stage/key.asc" ||
           ! chmod 644 "$key_stage/nvidia-docker.gpg" ||
           ! mv -fT -- "$key_stage/nvidia-docker.gpg" "$key_dir/nvidia-docker.gpg"; then
            rm -rf -- "$key_stage"
            err "Cannot store NVIDIA Docker GPG key -abort"
            exit 1
        fi
        rm -rf -- "$key_stage"
        # Add repo with signed-by pointing to its own keyring (not the global one)
        nvidia_repo_tmp=$(mktemp)
        if ! download_file "download NVIDIA repository" \
            "https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list" "$nvidia_repo_tmp"; then
            err "cannot download the NVIDIA repository list -abort"
            rm -f "$nvidia_repo_tmp"
            exit 1
        fi
        sed 's|deb https://|deb [signed-by=/etc/apt/keyrings/nvidia-docker.gpg] https://|g' \
            "$nvidia_repo_tmp" | tee /etc/apt/sources.list.d/nvidia-docker.list > /dev/null
        rm -f "$nvidia_repo_tmp"

        retry_cmd "update package lists" apt-get update || abort "package list update failed -abort"
        retry_cmd "install packages" apt-get install -y nvidia-container-toolkit || abort "package installation failed -abort"

        # Configure Docker daemon -- merge nvidia runtime into existing config if present
        mkdir -p /etc/docker
        local daemon_json="/etc/docker/daemon.json"
        if command -v jq &>/dev/null && [ -s "$daemon_json" ]; then
            local tmp_daemon
            tmp_daemon=$(mktemp "${daemon_json}.XXXXXX")
            jq 'if (.runtimes.nvidia | type) == "object" then . else .runtimes = (.runtimes // {} | .nvidia = {"path": "nvidia-container-runtime", "runtimeArgs": []}) end' "$daemon_json" > "$tmp_daemon" && chmod --reference="$daemon_json" "$tmp_daemon" && mv "$tmp_daemon" "$daemon_json" || rm -f "$tmp_daemon"
        else
            cat > "$daemon_json" << EOF
{
    "runtimes": {
        "nvidia": {
            "path": "nvidia-container-runtime",
            "runtimeArgs": []
        }
    }
}
EOF
        fi

        systemctl restart docker
        hasnvidia_docker=true
        ok "NVIDIA Container Toolkit installed"
    fi
}

# COMPOSE FILE
# Write the container configuration file
create_docker_compose() {
        step "Creating docker-compose.yml"

        mkdir -p "${aibase_dir}"

        # Determine GPU runtime for Ollama
        local ollama_runtime=""
        local ollamagpu_devices=""
        if [ "$hasnvidia_docker" = true ]; then
                ollama_runtime="    runtime: nvidia"
                ollamagpu_devices="
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]"
        fi

        cat > "${aibase_dir}/docker-compose.yml" << EOF
services:
  # Ollama service - AI model runner
  ollama:
    image: ollama/ollama:latest
    container_name: ollama
    restart: always
    volumes:
      - ${aibase_dir}/ollama/models:/root/.ollama
    ports:
      - "127.0.0.1:${ollama_port}:11434"
    environment:
      - OLLAMA_HOST=0.0.0.0
${ollama_runtime}${ollamagpu_devices}

  # Open WebUI - Chat interface
  open-webui:
    image: ghcr.io/open-webui/open-webui:main
    container_name: open-webui
    restart: always
    volumes:
      - ${aibase_dir}/open-webui/data:/app/backend/data
    ports:
      - "${openwebui_port}:8080"
    environment:
      - OLLAMA_BASE_URL=http://ollama:${ollama_port}
    depends_on:
      - ollama
    extra_hosts:
      - host.docker.internal:host-gateway

EOF

}

# DEPLOYMENT
# Start the configured AI containers
deploy_stack() {
    step "Deploying AI Stack with Docker Compose"

    cd "${aibase_dir}" || { err "Cannot cd to ${aibase_dir} -abort"; return 1; }

    # Pull images with retry logic (large images can fail on unstable connections)
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Pulling Docker images (may take several minutes)..."
    local max_attempts=5
    local attempt=1
    until docker compose pull; do
        if [ $attempt -ge $max_attempts ]; then
            err "Compose pull failed after $max_attempts attempts -abort"
            return 1
        fi
        warn "Compose pull failed; retry $attempt/$max_attempts in 10s -alert"
        attempt=$((attempt + 1))
        sleep 10
    done

    # Start services
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Starting services..."
    docker compose up -d || abort "cannot start AI containers -abort"

    ok "AI Stack deployed successfully"
}

# CONTAINER CHECK
# Require Docker and the Ollama container before model operations
require_ollama_running() {
    if ! command -v docker &>/dev/null; then
        err "Docker is not installed -abort"
        return 1
    fi
    if ! systemctl is-active --quiet docker 2>/dev/null; then
        err "Docker stopped; run: systemctl start docker -abort"
        return 1
    fi
    if ! docker ps --format '{{.Names}}' | grep -q "^ollama$"; then
        err "Ollama container is not running -abort"
        info "cd ${aibase_dir} && docker compose up -d"
        return 1
    fi
}

# MODEL CHECK
# Match the complete installed model name and tag
model_is_installed() {
    local model_name="$1"
    [[ -n "$model_name" ]] || return 1
    [[ "${model_name##*/}" == *:* ]] || model_name+=":latest"
    docker exec ollama ollama list 2>/dev/null | awk -v model_name="$model_name" '
        NR > 1 && $1 == model_name { found=1 }
        END { exit !found }
    '
}

# MODEL DOWNLOAD
# Download the selected model into Ollama
download_model() {
    if [[ -z "${selected_model:-}" ]]; then
        info "No model selected -skip"
        return 0
    fi
    [[ "${selected_model##*/}" == *:* ]] || selected_model+=":latest"
    step "Downloading model: ${selected_model}"
    require_ollama_running || return 1

    # Wait for Ollama to be ready
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Waiting for Ollama service to be ready..."
    local max_attempts=30
    local attempt=0
    while ! curl -s --connect-timeout 2 "http://localhost:${ollama_port}/api/tags" &>/dev/null; do
        sleep 2
        attempt=$((attempt + 1))
        if [ $attempt -ge $max_attempts ]; then
            warn "Ollama not responding; continuing -alert"
            break
        fi
    done

    # Check if model already exists
    if model_is_installed "$selected_model"; then
        info "Model ${selected_model} already downloaded -skip"
        return 0
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Downloading ${selected_model} (may take several minutes)..."
    if ! docker exec ollama ollama pull "${selected_model}"; then
        err "model download failed -abort"
        return 1
    fi
    ok "Model ${selected_model} downloaded successfully"
}

# INSTALLED MODELS
# List the models already available in Ollama
list_installed_models() {
    require_ollama_running || return 1

    local models
    models=$(docker exec ollama ollama list 2>/dev/null | tail -n +2)
    if [[ -z "$models" ]]; then
        info "No models installed yet"
        info "Select an option below to download one"
        return 0
    fi

    echo ""
    echo -e " ${text_bold}Installed models:${text_reset}"
    echo ""
    echo "$models" | while read -r line; do
        local name=$(echo "$line" | awk '{print $1}')
        local size=$(echo "$line" | awk '{print $3, $4}')
        echo -e " ${text_white}*${text_reset} $name ${text_dim}($size)${text_reset}"
    done
    echo ""
}

# MODEL REMOVAL
# Remove the selected model from Ollama
remove_model() {
    require_ollama_running || return 1

    # Get list of installed models
    local models_list=()
    while IFS= read -r line; do
        models_list+=("$(echo "$line" | awk '{print $1}')")
    done < <(docker exec ollama ollama list 2>/dev/null | tail -n +2)

    if [ ${#models_list[@]} -eq 0 ]; then
        info "No models installed to remove"
        return 0
    fi

    echo ""
    echo "==== Installed Models ===="
    local model_index=1
    for model in "${models_list[@]}"; do
        echo -e " ${text_white}$model_index)${text_reset} $model"
        model_index=$((model_index+1))
    done
    echo ""
    echo -e " ${text_white}0)${text_reset} Cancel"
    read -rp " -> Select model to remove [0-${#models_list[@]}]: " choice
    echo ""

    if [[ "$choice" =~ $UH_UINT ]] && [ "${#choice}" -le 5 ] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#models_list[@]}" ]; then
        local model_to_remove="${models_list[$((choice-1))]}"
        read -rp " Remove model '$model_to_remove'? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            docker exec ollama ollama rm "$model_to_remove"
            ok "Model '$model_to_remove' removed"
        else
            info "Cancelled"
        fi
    elif [ "$choice" != "0" ]; then
        info "invalid option; action skipped -skip"
    fi
}

# MODEL REPLACEMENT
# Replace the selected model with another model
replace_current_model() {
    require_ollama_running || return 1

    local models_list=() model current_model model_index=1
    mapfile -t models_list < <(docker exec ollama ollama list 2>/dev/null | awk 'NR > 1 {print $1}')
    if [ ${#models_list[@]} -eq 0 ]; then
        info "No models installed to replace"
        return 0
    fi

    echo ""
    echo "==== Installed Models ===="
    for model in "${models_list[@]}"; do
        echo -e " ${text_white}$model_index)${text_reset} $model"
        model_index=$((model_index+1))
    done
    echo ""
    echo -e " ${text_white}0)${text_reset} Cancel"
    read -rp " -> Select model to replace [0-${#models_list[@]}]: " choice
    echo ""
    [ "$choice" != "0" ] || return 0
    if ! [[ "$choice" =~ $UH_UINT ]] || [ "${#choice}" -gt 5 ] || [ "$choice" -gt "${#models_list[@]}" ]; then
        info "invalid option; action skipped -skip"
        return 0
    fi
    current_model="${models_list[$((choice-1))]}"

    # Select new model
    select_model || return 1
    [[ -n "$selected_model" ]] || return 0

    # Remove the old model only after the new one is available
    download_model || return 1
    if [ "$current_model" != "$selected_model" ]; then
        docker exec ollama ollama rm "$current_model"
        ok "Removed $current_model"
    fi
}

# MODEL MENU
# Display the model management actions
menu_models() {
    while true; do
        echo ""
        echo "==== Manage Models ===="

        # Show installed models
        list_installed_models

        echo -e " ${text_white}1)${text_reset} Install additional model"
        echo -e " ${text_white}2)${text_reset} Remove a model"
        echo -e " ${text_white}3)${text_reset} Replace current model with another"
        echo -e " ${text_white}0)${text_reset} Back to main menu"
        echo -n " -> Option [0]: "
        read -r opt
        echo ""
        if [ -z "$opt" ]; then
            info "no option selected, back -skip"
            opt=0
        fi

        case "$opt" in
            1)
                select_model
                if [[ -n "$selected_model" ]]; then
                    download_model
                fi
                finish
                ;;
            2) remove_model; finish ;;
            3) replace_current_model; finish ;;
            0) return ;;
            *) info "invalid option -retry" ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# OPENCODE
# ------------------------------------------------------------------------------

# CLI tool, runs natively, NOT in Docker

# CLI INSTALLATION
# Install the optional OpenCode command line application
install_opencode() {
    step "Installing opencode (optional CLI tool)"

    echo -e " ${text_dim} OpenCode runs natively on your system (not in Docker)${text_reset}"
    echo -e " ${text_dim} It provides AI assistance directly in your terminal/editor${text_reset}"
    echo -e " ${text_dim} You don't need it if you already use Open Web UI${text_reset}"
    echo ""

    if command -v opencode &>/dev/null; then
        info "opencode already installed -skip"
        return 0
    fi

    # Detect Node.js installed via apt -- conflicts with nvm-managed Node.js
    if command -v node &>/dev/null; then
        local node_path
        node_path=$(command -v node)
        if [[ "$node_path" == /usr/bin/node || "$node_path" == /usr/local/bin/node ]]; then
            err "[1/2] apt Node.js: $node_path"
            err "[2/2] System Node.js conflicts with nvm -abort"
            info "Run: sudo apt remove --purge nodejs npm -y"
            info "Then run: sudo apt autoremove -y"
            return 1
        fi
    fi

    # Ensure nvm is installed (needed to manage Node.js without apt)
    local nvm_dir="/home/$local_user/.nvm"
    if [ ! -f "$nvm_dir/nvm.sh" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing nvm (Node Version Manager) for user: $local_user..."
        local nvm_tmp
        nvm_tmp=$(mktemp /tmp/nvm_install_XXXXXX.sh)
        if ! download_file "download nvm installer" "https://raw.githubusercontent.com/nvm-sh/nvm/master/install.sh" "$nvm_tmp"; then
            err "cannot download the nvm installer -abort"
            rm -f "$nvm_tmp"
            return 1
        fi
        if ! head -1 "$nvm_tmp" | grep -qE '^#!((/usr)?/bin/(ba)?sh|/usr/bin/env (ba)?sh)'; then
            err "Downloaded nvm script is not shell code -abort"
            rm -f "$nvm_tmp"
            return 1
        fi
        chown "$local_user" "$nvm_tmp"
        chmod +x "$nvm_tmp"
        if ! sudo -u "$local_user" bash "$nvm_tmp"; then
            err "nvm installation failed -abort"
            rm -f "$nvm_tmp"
            return 1
        fi
        rm -f "$nvm_tmp"
        ok "nvm installed"
    fi

    # Ensure Node.js LTS is installed via nvm
    local nvm_sh="$nvm_dir/nvm.sh"
    if ! sudo -u "$local_user" bash -c "source '$nvm_sh' && command -v node" &>/dev/null; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing Node.js LTS via nvm..."
        if ! sudo -u "$local_user" bash -c "source '$nvm_sh' && nvm install --lts"; then
            err "Node.js installation via nvm failed -abort"
            return 1
        fi
        ok "Node.js LTS installed"
    elif ! sudo -u "$local_user" bash -c "source '$nvm_sh' && node --version" >/dev/null 2>&1; then
        err "Node.js is installed but does not run -abort"
        return 1
    fi

    # pnpm is required (preferred over npm for security: avoids supply-chain attacks via hoisting)
    # Minimum version: 11
    local pnpm_home="/home/$local_user/.local/share/pnpm"
    local pnpm_env="source $(printf '%q' "$nvm_sh"); export PNPM_HOME=$(printf '%q' "$pnpm_home"); export PATH=\"\$PNPM_HOME/bin:\$PATH\""
    if [ ! -f "$pnpm_home/bin/pnpm" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing pnpm..."
        local pnpm_tmp
        pnpm_tmp=$(mktemp /tmp/pnpm_install_XXXXXX.sh)
        if ! download_file "download pnpm installer" "https://get.pnpm.io/install.sh" "$pnpm_tmp"; then
            err "cannot download the pnpm installer -abort"
            rm -f "$pnpm_tmp"
            return 1
        fi
        if ! head -1 "$pnpm_tmp" | grep -qE '^#!((/usr)?/bin/(ba)?sh|/usr/bin/env (ba)?sh)'; then
            err "Downloaded pnpm script is not shell code -abort"
            rm -f "$pnpm_tmp"
            return 1
        fi
        chown "$local_user" "$pnpm_tmp"
        chmod +x "$pnpm_tmp"
        if ! sudo -u "$local_user" bash "$pnpm_tmp"; then
            err "pnpm installation failed -abort"
            rm -f "$pnpm_tmp"
            return 1
        fi
        rm -f "$pnpm_tmp"
        ok "pnpm installed"
    fi

    # Verify pnpm version >= 11
    local pnpm_version pnpm_ver_full
    pnpm_ver_full=$(sudo -u "$local_user" bash -c "$pnpm_env; pnpm --version 2>/dev/null" || echo 'unknown')
    # major version number, empty if unknown
    pnpm_version=$(echo "$pnpm_ver_full" | grep -oE '^[0-9]+' || true)
    if [ -z "$pnpm_version" ] || [ "$pnpm_version" -lt 11 ]; then
        err "pnpm 11+ required (found: $pnpm_ver_full) -abort"
        info "Upgrade with: pnpm self-update"
        return 1
    fi

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing via pnpm (official package)..."
    local pnpm_bin="/home/$local_user/.local/share/pnpm/bin/pnpm"
    if ! printf 'a\n' | sudo -u "$local_user" bash -c "$pnpm_env; '$pnpm_bin' add -g opencode-ai@latest"; then
        err "pnpm failed to install opencode-ai -abort"
        return 1
    fi
    local opencode_bin="/home/$local_user/.local/share/pnpm/bin/opencode"
    if [ -f "$opencode_bin" ]; then
        # Rename the real binary and replace it with a wrapper that loads nvm before executing
        # This ensures node is in PATH regardless of how the user invokes opencode
        mv "$opencode_bin" "${opencode_bin}.real"
        cat > "$opencode_bin" << WRAPPER
#!/bin/bash
export NVM_DIR="/home/$local_user/.nvm"
[ -s "\$NVM_DIR/nvm.sh" ] && source "\$NVM_DIR/nvm.sh"
exec "${opencode_bin}.real" "\$@"
WRAPPER
        chmod +x "$opencode_bin"
        # Symlink into system PATH so root and other users can also invoke it
        ln -sf "$opencode_bin" /usr/local/bin/opencode

        # Run postinstall explicitly -- pnpm skips it by default for global packages.
        # pnpm root -g does not expose node_modules; locate the script directly
        # in the content-addressable store and cd into it before running node.
        local pnpm_store="/home/$local_user/.local/share/pnpm/store"
        local postinstall_path
        postinstall_path=$(find "$pnpm_store" -name "postinstall.mjs" -path "*/opencode-ai/*" 2>/dev/null | sort -V | tail -1)
        if [ -n "$postinstall_path" ]; then
            local postinstall_dir
            postinstall_dir=$(dirname "$postinstall_path")
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Running postinstall script..."
            sudo -u "$local_user" bash -c "$pnpm_env; cd '$postinstall_dir' && node postinstall.mjs"
        fi

        ok "opencode installed via pnpm"
        return 0
    fi

    # Fallback: Official install script as the real user (not root)
    # Separate download from execution to allow inspection and avoid pipe-to-bash
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing via official install script as user: $local_user..."
    local install_tmp
    install_tmp=$(mktemp /tmp/opencode_install_XXXXXX.sh)
    if ! download_file "download OpenCode installer" "https://opencode.ai/install" "$install_tmp"; then
        err "cannot download the OpenCode installer -abort"
        rm -f "$install_tmp"
        return 1
    fi
    # Verify the downloaded file is a valid shell script (sanity check)
    if ! head -1 "$install_tmp" | grep -qE '^#!((/usr)?/bin/(ba)?sh|/usr/bin/env (ba)?sh)'; then
        err "Downloaded opencode script is not shell code -abort"
        rm -f "$install_tmp"
        return 1
    fi
    chown "$local_user" "$install_tmp"
    chmod +x "$install_tmp"
    if sudo -u "$local_user" bash "$install_tmp"; then
        rm -f "$install_tmp"
        # The install script puts it in /home/$local_user/.opencode/bin
        if [ -f "/home/$local_user/.opencode/bin/opencode" ]; then
            # Create symlink in system PATH for root access
            ln -sf "/home/$local_user/.opencode/bin/opencode" /usr/local/bin/opencode
            ok "Created symlink: /usr/local/bin/opencode"
        fi

        if command -v opencode &>/dev/null; then
            ok "OpenCode installed successfully"
            return 0
        else
            err "opencode not found after installation -abort"
            info "You may need to log out and back in, or run: hash -r"
            return 1
        fi
    else
        err "Official install script failed -abort"
        info "Please install manually: https://opencode.ai"
        return 1
    fi
}

# CLI REMOVAL
# Remove the OpenCode command line application
uninstall_opencode() {
    step "Uninstalling opencode"

    local pnpm_home="/home/$local_user/.local/share/pnpm"
    local pnpm_bin="$pnpm_home/bin/pnpm"
    local nvm_sh="/home/$local_user/.nvm/nvm.sh"
    local pnpm_env="source $(printf '%q' "$nvm_sh") 2>/dev/null; export PNPM_HOME=$(printf '%q' "$pnpm_home"); export PATH=\"\$PNPM_HOME/bin:\$PATH\""

    # Check if opencode is actually installed anywhere
    local found=false
    [ -f "/usr/local/bin/opencode" ] && found=true
    [ -d "/home/$local_user/.opencode" ] && found=true
    [ -f "$pnpm_bin" ] && sudo -u "$local_user" bash -c "$pnpm_env; pnpm list -g opencode-ai" &>/dev/null 2>&1 && found=true

    if [ "$found" = false ]; then
        info "OpenCode is not installed -- nothing to do"
        return 0
    fi

    # Uninstall via pnpm (handles removal of the binary and package metadata)
    if [ -f "$pnpm_bin" ] && sudo -u "$local_user" bash -c "$pnpm_env; pnpm list -g opencode-ai" &>/dev/null 2>&1; then
        sudo -u "$local_user" bash -c "$pnpm_env; pnpm remove -g opencode-ai" &>/dev/null
        ok "OpenCode uninstalled via pnpm"
    fi
    # Remove the real binary left behind after pnpm remove (wrapper replaced it)
    rm -f "$pnpm_home/bin/opencode.real"
    # Remove system symlink
    rm -f /usr/local/bin/opencode

    # Remove user installation (as the real user)
    if [ -d "/home/$local_user/.opencode" ]; then
        sudo -u "$local_user" rm -rf "/home/$local_user/.opencode"
        ok "Removed /home/$local_user/.opencode"
    fi

    # Remove shell config lines only if any config file actually contains 'opencode'
    local has_entries=false
    for config in "/home/$local_user/.bashrc" "/home/$local_user/.zshrc" "/home/$local_user/.profile" "/home/$local_user/.bash_profile"; do
        [ -f "$config" ] && grep -q "opencode" "$config" 2>/dev/null && has_entries=true && break
    done

    if [ "$has_entries" = true ]; then
        echo ""
        printf '%s\n' ' This removes every line containing opencode, including manual entries.' \
            ' Files: .bashrc, .zshrc, .profile, .bash_profile.'
        read -rp " Remove matching lines? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            for config in "/home/$local_user/.bashrc" "/home/$local_user/.zshrc" "/home/$local_user/.profile" "/home/$local_user/.bash_profile"; do
                if [ -f "$config" ] && grep -q "opencode" "$config" 2>/dev/null; then
                    sed -i '/opencode/d' "$config" && ok "Cleaned $config"
                fi
            done
        fi
    fi

    ok "opencode completely uninstalled"

    # Offer to also remove nvm and pnpm installed by this script
    echo ""
    echo "OpenCode dependencies installed: nvm, Node.js, pnpm"
    echo ""
    read -rp " Also remove nvm, Node.js and pnpm? [y/N]: " remove_deps
    if [[ "$remove_deps" =~ ^[yY]$ ]]; then
        # Remove pnpm
        if [ -d "$pnpm_home" ]; then
            sudo -u "$local_user" rm -rf "$pnpm_home"
            ok "Removed $pnpm_home"
        fi

        # Remove nvm and Node.js
        local nvm_dir="/home/$local_user/.nvm"
        if [ -d "$nvm_dir" ]; then
            sudo -u "$local_user" rm -rf "$nvm_dir"
            ok "Removed $nvm_dir"
        fi

        # Clean nvm and pnpm entries from shell config files
        local shell_configs=()
        for config in "/home/$local_user/.bashrc" "/home/$local_user/.zshrc" "/home/$local_user/.profile" "/home/$local_user/.bash_profile"; do
            [ -f "$config" ] && shell_configs+=("$config")
        done

        for config in "${shell_configs[@]}"; do
            if grep -qE 'NVM_DIR|nvm\.sh|nvm_bash_completion|PNPM_HOME' "$config" 2>/dev/null; then
                # Remove nvm block (export NVM_DIR + the two source lines)
                sed -i '/export NVM_DIR/d' "$config"
                sed -i '/NVM_DIR\/nvm\.sh/d' "$config"
                sed -i '/NVM_DIR\/bash_completion/d' "$config"
                # Remove the pnpm block only when all five lines match the installer's text
                sed -i '/^export PNPM_HOME="[^"]\+"$/{N;N;N;N;/\ncase ":\$PATH:" in\n  \*\?":\$PNPM_HOME\(\/bin\|\):"\*) ;;\n  \*) export PATH="\$PNPM_HOME\1:\$PATH" ;;\nesac$/d}' "$config"
                # Remove the "# pnpm" and "# pnpm end" markers written by the pnpm installer
                sed -i '/^# pnpm$/d; /^# pnpm end$/d' "$config"
                # Remove blank lines left at the end of the file
                sed -z -i 's/\n\{2,\}$/\n/; s/^\n$//' "$config"
                ok "Cleaned nvm/pnpm entries from $config"
            fi
        done

        ok "nvm, Node.js and pnpm removed"
    fi
}

# CLI UPDATE
# Update the OpenCode command line application
update_opencode() {
    step "Updating opencode to latest version"

    if ! command -v opencode &>/dev/null; then
        err "OpenCode is not installed -abort"
        return 1
    fi

    local pnpm_home="/home/$local_user/.local/share/pnpm"
    local nvm_sh="/home/$local_user/.nvm/nvm.sh"
    local pnpm_env="source $(printf '%q' "$nvm_sh") 2>/dev/null; export PNPM_HOME=$(printf '%q' "$pnpm_home"); export PATH=\"\$PNPM_HOME/bin:\$PATH\""
    local pnpm_bin="$pnpm_home/bin/pnpm"

    if [ -f "$pnpm_bin" ] && sudo -u "$local_user" bash -c "$pnpm_env; pnpm list -g opencode-ai" &>/dev/null 2>&1; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Updating opencode-ai via pnpm..."
        if ! printf 'a\n' | sudo -u "$local_user" bash -c "$pnpm_env; '$pnpm_bin' update -g opencode-ai"; then
            err "pnpm update failed -abort"
            return 1
        fi

        # wrap the pnpm launcher so it runs with the nvm environment
        local opencode_bin="$pnpm_home/bin/opencode"
        if [ -f "$opencode_bin" ] && ! grep -q 'NVM_DIR' "$opencode_bin"; then
            mv "$opencode_bin" "${opencode_bin}.real"
            cat > "$opencode_bin" << WRAPPER
#!/bin/bash
export NVM_DIR="/home/$local_user/.nvm"
[ -s "\$NVM_DIR/nvm.sh" ] && source "\$NVM_DIR/nvm.sh"
exec "${opencode_bin}.real" "\$@"
WRAPPER
            chmod +x "$opencode_bin"
            ln -sf "$opencode_bin" /usr/local/bin/opencode
        fi

        # Run postinstall explicitly -- pnpm skips it by default for global packages.
        # pnpm root -g does not expose node_modules; locate the script directly
        # in the content-addressable store and cd into it before running node.
        local pnpm_store="/home/$local_user/.local/share/pnpm/store"
        local postinstall_path
        postinstall_path=$(find "$pnpm_store" -name "postinstall.mjs" -path "*/opencode-ai/*" 2>/dev/null | sort -V | tail -1)
        if [ -n "$postinstall_path" ]; then
            local postinstall_dir
            postinstall_dir=$(dirname "$postinstall_path")
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Running postinstall script..."
            sudo -u "$local_user" bash -c "$pnpm_env; cd '$postinstall_dir' && node postinstall.mjs"
        fi

        ok "OpenCode updated via pnpm"
    else
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: pnpm package missing, reinstalling..."
        local update_tmp
        update_tmp=$(mktemp /tmp/opencode_update_XXXXXX.sh)
        if ! download_file "download OpenCode installer" "https://opencode.ai/install" "$update_tmp"; then
            err "cannot download the OpenCode installer -abort"
            rm -f "$update_tmp"
            return 1
        fi
        if ! head -1 "$update_tmp" | grep -qE '^#!((/usr)?/bin/(ba)?sh|/usr/bin/env (ba)?sh)'; then
            err "Downloaded opencode script is not shell code -abort"
            rm -f "$update_tmp"
            return 1
        fi
        chown "$local_user" "$update_tmp"
        chmod +x "$update_tmp"
        if sudo -u "$local_user" bash "$update_tmp"; then
            rm -f "$update_tmp"
            ok "OpenCode updated via official script"
        else
            rm -f "$update_tmp"
            err "Update via official script failed -abort"
            return 1
        fi
    fi

    if command -v opencode &>/dev/null; then
        local ver
        ver=$(sudo -u "$local_user" bash -c "source '$nvm_sh' 2>/dev/null; opencode --version 2>/dev/null" || echo "unknown")
        ok "OpenCode is now at version: $ver"
    fi
}

# OPENCODE MENU
# Select the OpenCode command line or desktop workflow
menu_opencode() {
    while true; do
        echo ""
        echo "==== OpenCode Menu ===="
        echo -e " ${text_dim}Runs natively on your system, NOT installed inside Docker${text_reset}"
        echo ""
        echo -e " ${text_white}1)${text_reset} OpenCode CLI ${text_dim}(terminal AI assistant)${text_reset}"
        echo -e " ${text_white}2)${text_reset} OpenCode Desktop ${text_dim}(GUI app, AppImage/.deb)${text_reset}"
        echo -e " ${text_white}0)${text_reset} Back to main menu"
        echo -n " -> Option [0]: "
        read -r opt
        echo ""
        if [ -z "$opt" ]; then
            info "no option selected, back -skip"
            opt=0
        fi

        case "$opt" in
            1) menu_opencode_cli ;;
            2) menu_opencode_desktop ;;
            0) return ;;
            *) info "invalid option -retry" ;;
        esac
    done
}

# CLI MENU
# Display the OpenCode command line actions
# An action ends the run (matches the menu_models convention). "0) Back"
# returns immediately to the OpenCode chooser above.
menu_opencode_cli() {
    while true; do
        echo ""
        echo "==== OpenCode CLI Menu ===="
        echo -e " ${text_dim}Runs natively on your system, NOT installed inside Docker${text_reset}"
        echo ""
        echo -e " ${text_white}1)${text_reset} Install"
        echo -e " ${text_white}2)${text_reset} Update"
        echo -e " ${text_white}3)${text_reset} Uninstall"
        echo -e " ${text_white}0)${text_reset} Back"
        echo -n " -> Option [0]: "
        read -r opt
        echo ""
        if [ -z "$opt" ]; then
            info "no option selected, back -skip"
            opt=0
        fi

        case "$opt" in
            1) check_ipv4_interfaces; check_internet; install_opencode; finish ;;
            2) check_ipv4_interfaces; check_internet; update_opencode; finish ;;
            3) uninstall_opencode; finish ;;
            0) return ;;
            *) info "invalid option -retry" ;;
        esac
    done
}

# DESKTOP MENU
# Display the OpenCode desktop actions
# Same navigation convention as menu_opencode_cli above.
menu_opencode_desktop() {
    while true; do
        echo ""
        echo "==== OpenCode Desktop Menu ===="
        echo -e " ${text_dim}GUI app (AppImage or .deb), runs natively, NOT installed inside Docker${text_reset}"
        echo ""
        echo -e " ${text_white}1)${text_reset} Install"
        echo -e " ${text_white}2)${text_reset} Update"
        echo -e " ${text_white}3)${text_reset} Uninstall"
        echo -e " ${text_white}0)${text_reset} Back"
        echo -n " -> Option [0]: "
        read -r opt
        echo ""
        if [ -z "$opt" ]; then
            info "no option selected, back -skip"
            opt=0
        fi

        case "$opt" in
            1) check_ipv4_interfaces; check_internet; install_opencode_desktop; finish ;;
            2) check_ipv4_interfaces; check_internet; update_opencode_desktop; finish ;;
            3) uninstall_opencode_desktop; finish ;;
            0) return ;;
            *) info "invalid option -retry" ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# OPENCODE DESKTOP
# ------------------------------------------------------------------------------

# Optional GUI app - downloaded from GitHub Releases, NOT in Docker

opencodedesktop_repo="anomalyco/opencode"
opencodedesktopstate_file="${aibase_dir}/.opencode-desktop-state"
opencodedesktopappimage_dir="${aibase_dir}/opencode-desktop"
opencodedesktopappimage_path="${opencodedesktopappimage_dir}/OpenCodeDesktop.AppImage"
# The .deb's dpkg package name isn't predictable (observed in the wild as
# plain "opencode", not "opencode-desktop"), but the Electron binary it
# installs is a stable marker we can reverse-lookup the real package from.
opencodedesktopbin_marker="/opt/OpenCode/@opencode-aidesktop"

# Read a single key (FORMAT, VERSION, PKG) from the OpenCode Desktop state file
_opencode_desktop_state_get() {
    local key="$1"
    [ -f "$opencodedesktopstate_file" ] || return 0
    # The trailing || true matters: under `set -e -o pipefail`, grep finding
    # no match (a normal, expected outcome here) would otherwise be treated
    # as a failure and silently kill the whole script.
    grep "^${key}=" "$opencodedesktopstate_file" 2>/dev/null | tail -1 | cut -d= -f2- || true
}

# Persist which format is installed (appimage or deb), its version, and --
# for the .deb format -- the real package name, so update/uninstall/status
# never have to guess.
_opencode_desktop_state_write() {
    local format="$1" version="$2" pkg="${3:-}"
    {
        echo "FORMAT=$format"
        echo "VERSION=$version"
        [ -n "$pkg" ] && echo "PKG=$pkg"
    } > "$opencodedesktopstate_file"
    chown "$local_user" "$opencodedesktopstate_file"
}

# Detect the installed format ("deb" or "appimage"), if any.
# Trusts the state file first, then falls back to checking the filesystem
# directly, which covers an install with no state file
# (for example, one done manually, outside this script).
_opencode_desktop_detect() {
    local format
    format=$(_opencode_desktop_state_get FORMAT)
    case "$format" in
        deb)
            local pkg
            pkg=$(_opencode_desktop_state_get PKG)
            [ -n "$pkg" ] && dpkg -s "$pkg" &>/dev/null 2>&1 && { echo "deb"; return 0; }
            ;;
        appimage)
            [ -f "$opencodedesktopappimage_path" ] && { echo "appimage"; return 0; }
            ;;
    esac
    # Fallback detection (state file missing, stale, or installed outside this script)
    if [ -f "$opencodedesktopappimage_path" ]; then
        echo "appimage"
        return 0
    fi
    local fallback_pkg
    fallback_pkg=$(_opencode_desktop_deb_pkg)
    [ -n "$fallback_pkg" ] && echo "deb"
    return 0
}

# Resolve the installed .deb package name. Tries, in order:
# 1) the name recorded in the state file (trusted if it still resolves)
# 2) reverse-looking-up whatever package actually owns the known Electron
# binary -- robust regardless of naming, since this has been observed
# shipping as the literal package name "opencode", not "opencode-desktop"
# 3) a couple of common-name guesses, as a last resort
_opencode_desktop_deb_pkg() {
    local pkg
    pkg=$(_opencode_desktop_state_get PKG)
    if [ -n "$pkg" ] && dpkg -s "$pkg" &>/dev/null 2>&1; then
        echo "$pkg"
        return 0
    fi

    if [ -e "$opencodedesktopbin_marker" ]; then
        pkg=$(dpkg -S "$opencodedesktopbin_marker" 2>/dev/null | cut -d: -f1 | head -1 || true)
        if [ -n "$pkg" ] && dpkg -s "$pkg" &>/dev/null 2>&1; then
            echo "$pkg"
            return 0
        fi
    fi

    for candidate in opencode-desktop opencode; do
        if dpkg -s "$candidate" &>/dev/null 2>&1; then
            echo "$candidate"
            return 0
        fi
    done
    return 0
}

# Fetch the full "latest release" JSON from GitHub once. This is the
# equivalent of scraping a directory listing for the newest matching file
# (like the mintstick/bleachbit pattern), but using GitHub's structured API
# instead of HTML -- it gives us the real, published asset filenames instead
# of having to guess a naming convention.
_opencode_desktop_release_json() {
    # || true: a failed/rate-limited request must not kill the script -- the
    # caller checks for an empty result and falls back accordingly.
    curl -fsSL "https://api.github.com/repos/${opencodedesktop_repo}/releases/latest" 2>/dev/null || true
}

_opencode_desktop_version_from_json() {
    echo "$1" | grep -m1 '"tag_name"' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' || true
}

# Find the exact download URL for the given arch/ext among the assets that
# were actually published in the release -- never constructs/guesses it.
_opencode_desktop_asset_url_from_json() {
    local json="$1" arch="$2" ext="$3"
    echo "$json" \
        | grep -o '"browser_download_url": *"[^"]*"' \
        | cut -d'"' -f4 \
        | grep -iE "linux-${arch}\.${ext}\$" \
        | head -1 || true
}

# List the Linux asset filenames found in a release JSON (for diagnostics
# when no exact match is found for the requested arch/ext).
_opencode_desktop_list_linux_assets() {
    echo "$1" | grep -o '"name": *"[^"]*"' | cut -d'"' -f4 | grep -i linux || true
}

# Detect the latest version + download URL for a given arch/ext. Echoes two
# lines: the version tag, then the URL (URL may be empty if it had to be
# guessed and that guess could not be confirmed against real assets).
_opencode_desktop_resolve_release() {
    local arch="$1" ext="$2"
    local json="" version="" url=""
    json=$(_opencode_desktop_release_json)

    if [ -n "$json" ]; then
        version=$(_opencode_desktop_version_from_json "$json")
        # Try every known arch spelling against the REAL published assets --
        # observed in the wild: .deb uses Debian's amd64/arm64 while
        # .AppImage uses x86_64/arm64 for the very same release, so a single
        # fixed arch string isn't reliable across formats.
        local alias
        for alias in $(_opencode_desktop_arch_aliases); do
            url=$(_opencode_desktop_asset_url_from_json "$json" "$alias" "$ext")
            [ -n "$url" ] && break
        done
    fi

    if [ -z "$version" ]; then
        # GitHub API unreachable/rate-limited -- fall back to the redirect
        # trick: /releases/latest redirects to /releases/tag/<version>
        version=$(curl -fsSL -o /dev/null -w '%{url_effective}' \
            "https://github.com/${opencodedesktop_repo}/releases/latest" 2>/dev/null | sed -E 's#.*/tag/##' || true)
    fi

    if [ -z "$url" ] && [ -n "$version" ]; then
        if [ -n "$json" ]; then
            warn "release lacks linux-${arch}.${ext} -alert" >&2
            local linux_assets
            linux_assets=$(_opencode_desktop_list_linux_assets "$json")
            if [ -n "$linux_assets" ]; then
                info "Linux assets found in this release:" >&2
                echo "$linux_assets" | sed 's/^/ /' >&2 || true
            fi
        fi
        # Last-resort fallback: construct the URL from the known naming
        # convention, picking the arch spelling this format is known to use.
        # Unverified -- may 404 if the convention changed again.
        local guess_arch
        guess_arch=$(_opencode_desktop_guess_arch_for_ext "$ext")
        url="https://github.com/${opencodedesktop_repo}/releases/download/${version}/opencode-desktop-linux-${guess_arch}.${ext}"
        warn "using unverified download URL -fallback" >&2
    fi

    echo "$version"
    echo "$url"
}

# Map uname -m to the canonical architecture name (used for display and the
# "unsupported architecture" check).
_opencode_desktop_arch() {
    case "$(uname -m)" in
        x86_64|amd64) echo "x86_64" ;;
        aarch64|arm64) echo "arm64" ;;
        *) echo "" ;;
    esac
}

# All arch spellings worth trying against real release assets for the
# detected CPU. OpenCode's own release assets are NOT consistent about this
# across formats within the very same release (e.g. v1.17.8 ships
# opencode-desktop-linux-x86_64.AppImage right alongside
# opencode-desktop-linux-amd64.deb), so we try several rather than assume one.
_opencode_desktop_arch_aliases() {
    case "$(uname -m)" in
        x86_64|amd64) echo "x86_64 amd64 x64" ;;
        aarch64|arm64) echo "arm64 aarch64" ;;
        *) echo "" ;;
    esac
}

# Best single-guess arch spelling for a given extension, used only for the
# last-resort constructed URL when the GitHub API is unreachable and we
# can't verify against real assets. Based on the naming observed for the
# .deb (Debian arch names) vs .AppImage (x86_64) release assets.
_opencode_desktop_guess_arch_for_ext() {
    local ext="$1"
    case "$(uname -m)" in
        x86_64|amd64)
            case "$ext" in
                deb) echo "amd64" ;;
                *) echo "x86_64" ;;
            esac
            ;;
        aarch64|arm64)
            echo "arm64"
            ;;
        *)
            echo ""
            ;;
    esac
}

# Ask the user to choose between AppImage and .deb. Echoes "appimage" or "deb".
_opencode_desktop_choose_format() {
    echo "" >&2
    echo "==== OpenCode Desktop Format ====" >&2
    echo -e " ${text_white}1)${text_reset} AppImage ${text_dim}(portable, no apt involved, easy to remove)${text_reset}" >&2
    echo -e " ${text_white}2)${text_reset} .deb ${text_dim}(installed as a native package via apt/dpkg)${text_reset}" >&2
    read -rp " -> Format [1-2] [1]: " choice
    echo "" >&2
    if [ -z "$choice" ]; then
        info "no option selected, using AppImage -skip" >&2
        choice=1
    fi
    case "$choice" in
        1) echo "appimage" ;;
        2) echo "deb" ;;
        *) echo "" ;;
    esac
}

# DESKTOP INSTALLATION
# Install the OpenCode desktop application
# Optional first argument: "appimage" or "deb" to skip the interactive prompt
install_opencode_desktop() {
    step "Installing OpenCode Desktop (optional GUI app)"

    echo -e " ${text_dim} OpenCode Desktop is a separate GUI app, distinct from OpenCode CLI${text_reset}"
    echo -e " ${text_dim} Downloaded directly from GitHub Releases (not inside Docker)${text_reset}"
    echo ""

    local existing_format
    existing_format=$(_opencode_desktop_detect)
    if [ -n "$existing_format" ]; then
        ok "OpenCode Desktop is already installed (format: $existing_format)"
        info "Use Update to get latest version"
        return 0
    fi

    # Require a graphical environment
    if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
        err "No display: DISPLAY and WAYLAND_DISPLAY unset -abort"
        info "OpenCode Desktop requires a desktop environment to run"
        return 1
    fi

    local arch
    arch=$(_opencode_desktop_arch)
    if [ -z "$arch" ]; then
        err "Unsupported architecture: $(uname -m) -abort"
        info "OpenCode Desktop supports Linux x86_64 and arm64"
        return 1
    fi

    local format="${1:-}"
    if [ -z "$format" ]; then
        format=$(_opencode_desktop_choose_format)
    fi
    if [ "$format" != "appimage" ] && [ "$format" != "deb" ]; then
        err "Invalid format selection -abort"
        return 1
    fi

    local ext
    [ "$format" = "appimage" ] && ext="AppImage" || ext="deb"

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Checking latest OpenCode Desktop release..."
    local version url
    { read -r version; read -r url; } < <(_opencode_desktop_resolve_release "$arch" "$ext")
    if [ -z "$version" ] || [ -z "$url" ]; then
        err "Cannot resolve OpenCode Desktop release -abort"
        return 1
    fi
    ok "Latest version: $version"

    local asset_tmp
    asset_tmp=$(mktemp "/tmp/opencode_desktop_XXXXXX.${ext}")

    info "Downloading: $(basename "$url")"
    if ! download_file "download desktop package" "$url" "$asset_tmp" --progress-bar; then
        err "Failed to download OpenCode Desktop -abort"
        rm -f "$asset_tmp"
        return 1
    fi

    if [ "$format" = "deb" ]; then
        # Verify the downloaded file is actually a valid .deb package before installing
        if ! dpkg-deb -I "$asset_tmp" &>/dev/null; then
            err "Invalid downloaded .deb package -abort"
            rm -f "$asset_tmp"
            return 1
        fi

        local pkg_name
        pkg_name=$(dpkg-deb -f "$asset_tmp" Package 2>/dev/null || true)
        if [ -z "$pkg_name" ]; then
            err "Could not read package name from .deb -abort"
            rm -f "$asset_tmp"
            return 1
        fi

        info "Installing package: $pkg_name"
        chmod 644 "$asset_tmp"
        retry_cmd "update package lists" apt-get update -qq 2>/dev/null || true
        if ! retry_cmd "install packages" apt-get install -y "$asset_tmp"; then
            err "Failed to install OpenCode Desktop -abort"
            rm -f "$asset_tmp"
            return 1
        fi

        _opencode_desktop_state_write "deb" "$version" "$pkg_name"
        if ! rm -f -- "$asset_tmp" 2>/dev/null; then
            warn "cannot remove OpenCode Desktop package -alert"
        fi
        ok "OpenCode Desktop installed via .deb ($pkg_name, $version)"
    else
        # Sanity-check the download: a valid AppImage is always several MB and an
        # ELF executable; an HTML error page (e.g. 404) would be tiny and is not.
        local valid=false
        if command -v file &>/dev/null; then
            file "$asset_tmp" 2>/dev/null | grep -qi "ELF\|executable" && valid=true
        else
            local size
            size=$(stat -c%s "$asset_tmp" 2>/dev/null || echo 0)
            [ "$size" -gt 1000000 ] && valid=true
        fi
        if [ "$valid" != true ]; then
            err "Invalid downloaded AppImage -abort"
            rm -f "$asset_tmp"
            return 1
        fi

        if [[ "$(dpkg-query -W -f='${Status}' libfuse2 2>/dev/null)" != *"ok installed"* ]]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing libfuse2 (required by AppImage)..."
            retry_cmd "update package lists" apt-get update -qq 2>/dev/null || true
            retry_cmd "install packages" apt-get install -y libfuse2 &>/dev/null || abort "package installation failed -abort"
        fi

        sudo -u "$local_user" bash -c "mkdir -p '$opencodedesktopappimage_dir'"
        mv -T -- "$asset_tmp" "$opencodedesktopappimage_path"
        chown "$local_user" "$opencodedesktopappimage_path"
        chmod +x "$opencodedesktopappimage_path"

        local desktop_dir="/home/$local_user/.local/share/applications"
        mkdir -p "$desktop_dir"
        cat > "$desktop_dir/opencode-desktop.desktop" << EOF
[Desktop Entry]
Name=OpenCode Desktop
Comment=AI coding agent (desktop app)
Exec=${opencodedesktopappimage_path} --no-sandbox
Icon=opencode-desktop
Terminal=false
Type=Application
Categories=Development;
EOF
        chown "$local_user" "$desktop_dir/opencode-desktop.desktop"

        cat > /usr/local/bin/opencode-desktop << EOF
#!/bin/bash
exec ${opencodedesktopappimage_path} --no-sandbox "\$@"
EOF
        chmod +x /usr/local/bin/opencode-desktop

        _opencode_desktop_state_write "appimage" "$version"
        ok "OpenCode Desktop installed via AppImage ($version)"
        info "Launch: opencode-desktop or use the application menu"
    fi
}

# DESKTOP UPDATE
# Update the OpenCode desktop application
update_opencode_desktop() {
    step "Updating OpenCode Desktop to latest version"

    local format
    format=$(_opencode_desktop_detect)
    if [ -z "$format" ]; then
        err "OpenCode Desktop is not installed -abort"
        return 1
    fi

    local current_ver
    current_ver=$(_opencode_desktop_state_get VERSION)
    if [ -z "$current_ver" ] && [ "$format" = "deb" ]; then
        local existing_pkg
        existing_pkg=$(_opencode_desktop_deb_pkg)
        [ -n "$existing_pkg" ] && current_ver=$(dpkg-query -W -f='${Version}' "$existing_pkg" 2>/dev/null || true)
    fi
    info "Currently installed: ${current_ver:-unknown} (format: $format)"

    local arch
    arch=$(_opencode_desktop_arch)
    if [ -z "$arch" ]; then
        err "Unsupported architecture: $(uname -m) -abort"
        return 1
    fi

    local ext
    [ "$format" = "appimage" ] && ext="AppImage" || ext="deb"

    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Checking latest OpenCode Desktop release..."
    local version url
    { read -r version; read -r url; } < <(_opencode_desktop_resolve_release "$arch" "$ext")
    if [ -z "$version" ] || [ -z "$url" ]; then
        err "Cannot resolve OpenCode Desktop release -abort"
        return 1
    fi

    if [ "$version" = "$current_ver" ]; then
        ok "Already at the latest version ($version)"
        return 0
    fi
    ok "Latest version: $version"

    local asset_tmp
    asset_tmp=$(mktemp "/tmp/opencode_desktop_update_XXXXXX.${ext}")

    info "Downloading: $(basename "$url")"
    if ! download_file "download desktop package" "$url" "$asset_tmp" --progress-bar; then
        err "Failed to download OpenCode Desktop -abort"
        rm -f "$asset_tmp"
        return 1
    fi

    if [ "$format" = "deb" ]; then
        if ! dpkg-deb -I "$asset_tmp" &>/dev/null; then
            err "Invalid downloaded .deb package -abort"
            rm -f "$asset_tmp"
            return 1
        fi

        local pkg_name
        pkg_name=$(dpkg-deb -f "$asset_tmp" Package 2>/dev/null || true)
        if [ -z "$pkg_name" ]; then
            err "Could not read package name from .deb -abort"
            rm -f "$asset_tmp"
            return 1
        fi

        retry_cmd "update package lists" apt-get update -qq 2>/dev/null || true
        if ! retry_cmd "install packages" apt-get install -y "$asset_tmp"; then
            err "Failed to update OpenCode Desktop -abort"
            rm -f "$asset_tmp"
            return 1
        fi
        rm -f "$asset_tmp"

        _opencode_desktop_state_write "deb" "$version" "$pkg_name"
        local dpkg_ver
        dpkg_ver=$(dpkg-query -W -f='${Version}' "$pkg_name" 2>/dev/null || echo "unknown")
        ok "OpenCode Desktop updated to $version (dpkg version: $dpkg_ver)"
    else
        local valid=false
        if command -v file &>/dev/null; then
            file "$asset_tmp" 2>/dev/null | grep -qi "ELF\|executable" && valid=true
        else
            local size
            size=$(stat -c%s "$asset_tmp" 2>/dev/null || echo 0)
            [ "$size" -gt 1000000 ] && valid=true
        fi
        if [ "$valid" != true ]; then
            err "Invalid downloaded AppImage -abort"
            rm -f "$asset_tmp"
            return 1
        fi

        sudo -u "$local_user" bash -c "mkdir -p '$opencodedesktopappimage_dir'"
        mv -T -- "$asset_tmp" "$opencodedesktopappimage_path"
        chown "$local_user" "$opencodedesktopappimage_path"
        chmod +x "$opencodedesktopappimage_path"

        _opencode_desktop_state_write "appimage" "$version"
        ok "OpenCode Desktop updated to $version"
    fi
}

# Find likely leftover config/cache directories for OpenCode Desktop.
# We don't know the Electron app's exact productName (it doesn't have to
# match the dpkg package name -- confirmed in the wild: package "opencode"
# but binary "@opencode-aidesktop"), so we search by a loose case-insensitive
# match instead of guessing one exact path, and let the operator confirm.
_opencode_desktop_find_config_dirs() {
    local user_home="/home/$local_user"
    find "$user_home/.config" "$user_home/.cache" "$user_home/.local/share" \
        -mindepth 1 -maxdepth 1 -iname '*opencode*' 2>/dev/null || true
}

# DESKTOP REMOVAL
# Remove the OpenCode desktop application
uninstall_opencode_desktop() {
    step "Uninstalling OpenCode Desktop"

    local format
    format=$(_opencode_desktop_detect)
    if [ -z "$format" ]; then
        info "OpenCode Desktop is not installed -- nothing to do"
        return 0
    fi

    if [ "$format" = "deb" ]; then
        local pkg_name
        pkg_name=$(_opencode_desktop_deb_pkg)
        if [ -z "$pkg_name" ]; then
            err "Could not determine installed package name -abort"
            return 1
        fi
        if ! apt-get purge -y "$pkg_name"; then
            err "Failed to remove package: $pkg_name -abort"
            info "Try manually: apt-get purge -y $pkg_name"
            return 1
        fi
        ok "OpenCode Desktop package removed ($pkg_name)"
    else
        rm -f "$opencodedesktopappimage_path"
        rmdir "$opencodedesktopappimage_dir" 2>/dev/null || true
        rm -f /usr/local/bin/opencode-desktop
        rm -f "/home/$local_user/.local/share/applications/opencode-desktop.desktop"
        ok "OpenCode Desktop (AppImage) removed"
    fi

    # Look for leftover config/cache dirs rather than guessing one exact path --
    # the app's internal product name doesn't have to match the package name
    # or the binary name (we've seen all three differ for this app).
    local leftover_dirs
    leftover_dirs=$(_opencode_desktop_find_config_dirs)
    if [ -n "$leftover_dirs" ]; then
        echo ""
        info "Found possible leftover config/cache directories:"
        echo "$leftover_dirs" | sed 's/^/ /'
        read -rp " Remove all of the above? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            while IFS= read -r dir; do
                [ -n "$dir" ] || continue
                sudo -u "$local_user" rm -rf "$dir"
                ok "Removed $dir"
            done <<< "$leftover_dirs"
        fi
    fi

    rm -f "$opencodedesktopstate_file"
}

# ------------------------------------------------------------------------------
# UNINSTALL
# ------------------------------------------------------------------------------

# Individual components

# Uninstall Open Web UI only
uninstall_open_webui() {
    step "Uninstalling Open Web UI"

    local containers
    if ! containers=$(docker ps -a --format '{{.Names}}' 2>/dev/null); then
        abort "cannot list Docker containers -abort"
    fi
    if grep -Fxq 'open-webui' <<< "$containers"; then
        docker stop open-webui 2>/dev/null \
            || abort "cannot stop Open Web UI container -abort"
        docker rm open-webui 2>/dev/null \
            || abort "cannot remove Open Web UI container -abort"
        ok "Open Web UI container removed"

        read -rp " Remove Open Web UI image? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            docker rmi ghcr.io/open-webui/open-webui:main 2>/dev/null \
                || abort "cannot remove Open Web UI image -abort"
            ok "Open Web UI image removed"
        fi

        read -rp " Remove Open Web UI data? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            rm -rf "${aibase_dir}/open-webui/data" \
                || abort "cannot remove Open Web UI data -abort"
            ok "Open Web UI data removed"
        fi
    else
        info "Open Web UI container not found -skip"
    fi

    # Offer to remove native Open WebUI if found
    echo ""
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Checking for native Open WebUI outside Docker..."
    detect_native_components
    if [ "$native_openwebui" = true ]; then
        remove_native_components
    fi
}

# Uninstall Ollama container only
uninstall_ollama_container() {
    step "Uninstalling Ollama container"

    local containers
    if ! command -v docker &>/dev/null; then
        info "Docker is not installed -skip"
    else
        if ! containers=$(docker ps -a --format '{{.Names}}' 2>/dev/null); then
            abort "cannot list Docker containers -abort"
        fi
        if grep -Fxq 'ollama' <<< "$containers"; then
            docker stop ollama 2>/dev/null \
                || abort "cannot stop Ollama container -abort"
            docker rm ollama 2>/dev/null \
                || abort "cannot remove Ollama container -abort"
            ok "Ollama container removed"

            read -rp " Remove Ollama image? [y/N]: " confirm
            if [[ "$confirm" =~ ^[yY]$ ]]; then
                docker rmi ollama/ollama:latest 2>/dev/null \
                    || abort "cannot remove Ollama image -abort"
                ok "Ollama image removed"
            fi

            read -rp " Remove downloaded models? [y/N]: " confirm
            if [[ "$confirm" =~ ^[yY]$ ]]; then
                rm -rf "${aibase_dir}/ollama/models" \
                    || abort "cannot remove downloaded models -abort"
                ok "Models removed"
            fi
        else
            info "Ollama container not found -skip"
        fi
    fi

    # Offer to remove native Ollama if found
    echo ""
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Checking for native Ollama outside Docker..."
    detect_native_components
    if [ "$native_ollama" = true ]; then
        remove_native_components
    fi
}

# Uninstall Portainer only
uninstall_portainer() {
    step "Uninstalling Portainer"

    local containers
    if ! containers=$(docker ps -a --format '{{.Names}}' 2>/dev/null); then
        abort "cannot list Docker containers -abort"
    fi
    if grep -Fxq 'portainer' <<< "$containers"; then
        docker stop portainer 2>/dev/null \
            || abort "cannot stop Portainer container -abort"
        docker rm portainer 2>/dev/null \
            || abort "cannot remove Portainer container -abort"
        ok "Portainer container removed"

        read -rp " Remove Portainer volume (data)? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            docker volume rm portainer_data 2>/dev/null \
                || abort "cannot remove Portainer volume -abort"
            ok "Portainer data removed"
        fi

        read -rp " Remove Portainer image? [y/N]: " confirm
        if [[ "$confirm" =~ ^[yY]$ ]]; then
            docker rmi portainer/portainer-ce:lts 2>/dev/null \
                || abort "cannot remove Portainer image -abort"
            ok "Portainer image removed"
        fi
    else
        info "Portainer container not found -skip"
    fi
}

# Uninstall models only (keep everything else)
uninstall_models_only() {
    step "Removing AI models"

    if docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^ollama$"; then
        local models
        models=$(docker exec ollama ollama list 2>/dev/null | tail -n +2 | awk '{print $1}' | tr '\n' ', ')
        if [[ -n "$models" ]]; then
            echo -e " ${text_dim}Installed models: ${models}${text_reset}"
            echo ""
            read -rp " Remove ALL models? [y/N]: " confirm
            if [[ "$confirm" =~ ^[yY]$ ]]; then
                docker exec ollama ollama list 2>/dev/null | tail -n +2 | awk '{print $1}' | while read -r model; do
                    docker exec ollama ollama rm "$model"
                    ok "Removed: $model"
                done
            fi
        else
            info "No models installed to remove -skip"
        fi
    else
        warn "Ollama container is not running -alert"
    fi
}

# FULL REMOVAL
# Remove the selected AI stack components and data
uninstall_all() {
    local purge_failed=()
    local cleanup_failed=()

    echo ""
    echo -e "${text_bold}ATTENTION! This will remove ALL containers, images, volumes, and data${text_reset}"
    echo ""
    read -rp " Are you sure? Type 'CONFIRM' to continue: " confirm
    if [[ "$confirm" != "CONFIRM" ]]; then
        info "Operation cancelled"
        return 0
    fi
    echo ""

    # AI Stack containers (Ollama + Open WebUI)
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: AI Stack containers (Ollama + Open WebUI)..."
    if command -v docker &>/dev/null && [ -f "${aibase_dir}/docker-compose.yml" ]; then
        if cd "${aibase_dir}" && docker compose down -v >/dev/null 2>&1; then
            ok "Containers stopped and removed"
        else
            warn "Compose down failed, containers may remain -alert"
            cleanup_failed+=("ai-stack-containers")
        fi
    fi

    # Portainer
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Portainer..."
    if command -v docker &>/dev/null && docker ps -a --format '{{.Names}}' 2>/dev/null | grep -q "^portainer$"; then
        local portainer_failed=0
        docker stop portainer >/dev/null 2>&1 \
            || { portainer_failed=1; cleanup_failed+=("portainer-stop"); }
        docker rm portainer >/dev/null 2>&1 \
            || { portainer_failed=1; cleanup_failed+=("portainer-rm"); }
        local volumes
        if volumes=$(docker volume ls -q 2>/dev/null); then
            if grep -Fxq 'portainer_data' <<< "$volumes"; then
                docker volume rm portainer_data >/dev/null 2>&1 \
                    || { portainer_failed=1; cleanup_failed+=("portainer_data"); }
            fi
        else
            portainer_failed=1
            cleanup_failed+=("portainer-volume-query")
        fi
        if [ "$portainer_failed" -eq 0 ]; then
            ok "Portainer removed"
        else
            warn "Portainer removal incomplete -alert"
        fi
    fi

    # Docker
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Docker..."
    if docker --version >/dev/null 2>&1; then
        read -rp " Remove Docker completely? [y/N]: " remove_docker
        if [[ "$remove_docker" =~ ^[yY]$ ]]; then
            for pkg in docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker.io docker-doc docker-compose docker-compose-v2; do
                if dpkg -s "$pkg" &>/dev/null; then
                    if ! apt-get purge -y "$pkg"; then
                        warn "Failed to purge package: $pkg -alert"
                        purge_failed+=("$pkg")
                    fi
                fi
            done
            if [ ${#purge_failed[@]} -gt 0 ]; then
                warn "[1/2] packages not removed: ${purge_failed[*]}"
                warn "[2/2] apt-get purge ${purge_failed[*]} -alert"
            fi
            rm -rf /var/lib/docker
            rm -f /etc/apt/sources.list.d/docker.list
            apt-get clean
            if [ ${#purge_failed[@]} -gt 0 ]; then
                warn "Docker data removed, packages pending -alert"
            else
                ok "Docker removed"
            fi
        else
            info "Docker kept"
            # remove the downloaded images
            local entry
            for entry in "Ollama|ollama/ollama:latest" \
                "Open Web UI|ghcr.io/open-webui/open-webui:main" \
                "Portainer|portainer/portainer-ce:lts"; do
                docker image inspect "${entry#*|}" >/dev/null 2>&1 || continue
                if docker rmi "${entry#*|}" >/dev/null 2>&1; then
                    ok "${entry%%|*} image removed"
                else
                    warn "${entry%%|*} image not removed -alert"
                    cleanup_failed+=("${entry#*|}")
                fi
            done
        fi
    else
        info "Not installed -skip"
    fi

    # AI data directory
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: AI data directory (${aibase_dir})..."
    if [ -d "${aibase_dir}" ]; then
        read -rp " Remove all AI data? [y/N]: " remove_data
        if [[ "$remove_data" =~ ^[yY]$ ]]; then
            if [ -d "${aibase_dir}/lmstudio" ]; then
                find "${aibase_dir}" -mindepth 1 -maxdepth 1 ! -name "lmstudio" -exec rm -rf {} +
                ok "Data removed (lmstudio directory preserved)"
            else
                rm -rf "${aibase_dir}"
                ok "Data removed"
            fi
        else
            info "Data kept"
        fi
    fi

    # Native installations outside Docker
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Checking for native installations outside Docker..."
    detect_native_components
    remove_native_components

    echo ""
    if [ ${#purge_failed[@]} -gt 0 ] || [ ${#native_failed[@]} -gt 0 ] \
       || [ ${#cleanup_failed[@]} -gt 0 ]; then
        warn "AI Stack uninstalled, cleanup pending -alert"
    else
        ok "AI Stack completely uninstalled"
    fi
}

# STATUS
# Report the installed components and their current state
status_all() {
    echo ""
    echo -e " ${text_bold}${text_cyan}--- AI STACK STATUS -----------------------------${text_reset}"
    echo -e " ${text_dim}$(date '+%Y-%m-%d %H:%M:%S')${text_reset}"

    echo -e "\n ${text_bold}--- Docker ---------------------------------------${text_reset}"
    if docker --version >/dev/null 2>&1; then
        ok "Docker installed: $(docker --version)"
        info "Docker Compose: $(docker compose version 2>/dev/null || echo 'N/A')"
    else
        warn "Docker NOT installed -alert"
    fi

    echo -e "\n ${text_bold}--- Portainer ------------------------------------${text_reset}"
    if command -v docker &>/dev/null && docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^portainer$"; then
        ok "Portainer running: http://localhost:${portainer_port}"
    elif command -v docker &>/dev/null && docker ps -a --format '{{.Names}}' | grep -q "^portainer$"; then
        warn "Portainer container stopped -alert"
    else
        warn "Portainer not running -alert"
    fi

    echo -e "\n ${text_bold}--- Ollama ---------------------------------------${text_reset}"
    if command -v docker &>/dev/null && docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^ollama$"; then
        ok "Ollama container running"
        if curl -s --connect-timeout 2 "http://localhost:${ollama_port}/api/tags" &>/dev/null; then
            ok "Ollama API responding"
            local models
            models=$(docker exec ollama ollama list 2>/dev/null | tail -n +2 | awk '{print $1}' | tr '\n' ' ' || echo "none")
            info "Models: ${models:-none}"
        fi
    elif command -v docker &>/dev/null && docker ps -a --format '{{.Names}}' | grep -q "^ollama$"; then
        warn "Ollama container stopped -alert"
    else
        warn "Ollama container NOT running -alert"
    fi

    echo -e "\n ${text_bold}--- Open WebUI -----------------------------------${text_reset}"
    if command -v docker &>/dev/null && docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^open-webui$"; then
        ok "Open WebUI running: http://localhost:${openwebui_port}"
    elif command -v docker &>/dev/null && docker ps -a --format '{{.Names}}' | grep -q "^open-webui$"; then
        warn "Open WebUI container stopped -alert"
    else
        warn "Open WebUI NOT running -alert"
    fi

    echo -e "\n ${text_bold}--- OpenCode (optional) -------------------------${text_reset}"
    if command -v opencode &>/dev/null; then
        ok "opencode CLI installed: $(which opencode)"
    else
        info "OpenCode CLI NOT installed (optional, runs natively)"
    fi
    local opencode_desktop_format
    opencode_desktop_format=$(_opencode_desktop_detect)
    if [ -n "$opencode_desktop_format" ]; then
        local opencode_desktop_ver
        opencode_desktop_ver=$(_opencode_desktop_state_get VERSION)
        ok "OpenCode Desktop installed (format: $opencode_desktop_format, version: ${opencode_desktop_ver:-unknown})"
    else
        info "OpenCode Desktop NOT installed (optional, GUI app)"
    fi

    echo -e "\n ${text_bold}--- GPU -----------------------------------------${text_reset}"
    if [ "$has_gpu" = true ]; then
        ok "NVIDIA GPU detected"
        if [ "$hasnvidia_docker" = true ]; then
            ok "NVIDIA runtime configured in Docker"
        else
            warn "NVIDIA runtime not configured in Docker -alert"
        fi
    else
        info "GPU acceleration disabled (using CPU)"
    fi

    echo ""
    line
    info "Base directory: ${aibase_dir}"
}

# DOCKER UPDATE
# Upgrade the installed Docker packages, then recreate Portainer
update_docker_portainer() {
    local pkg docker_pkgs=()
    for pkg in docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker.io; do
        [[ "$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null)" != *"ok installed"* ]] || docker_pkgs+=("$pkg")
    done
    if [ ${#docker_pkgs[@]} -gt 0 ]; then
        retry_cmd "update package lists" apt-get update -qq || abort "package list update failed -abort"
        retry_cmd "update packages" apt-get install --only-upgrade -y "${docker_pkgs[@]}" >/dev/null 2>&1 || abort "package installation failed -abort"
    fi

    # Download the image, then recreate the container
    retry_cmd "download Portainer image" docker pull portainer/portainer-ce:lts \
        || abort "cannot download Portainer image -abort"
    docker stop portainer >/dev/null 2>&1 || true
    docker rm portainer >/dev/null 2>&1 || true
    docker run -d -p ${portainer_port}:9000 --name portainer --restart=always \
        -v /var/run/docker.sock:/var/run/docker.sock \
        -v portainer_data:/data portainer/portainer-ce:lts >/dev/null \
        || abort "cannot start Portainer -abort"
    docker image prune -f >/dev/null
}

# AI UPDATE
# Update the Ollama and Open WebUI containers, then every installed model
update_ai_containers() {
    local models_list=() model attempt
    retry_cmd "download Ollama image" docker pull ollama/ollama:latest \
        || abort "cannot download Ollama image -abort"
    retry_cmd "download Open WebUI image" docker pull ghcr.io/open-webui/open-webui:main \
        || abort "cannot download Open WebUI image -abort"
    docker compose up -d || abort "cannot start AI containers -abort"
    docker image prune -f >/dev/null

    for attempt in {1..30}; do
        docker exec ollama ollama list &>/dev/null && break
        [ "$attempt" -lt 30 ] || { warn "Ollama not responding; models not updated -alert"; return 0; }
        sleep 2
    done
    mapfile -t models_list < <(docker exec ollama ollama list 2>/dev/null | awk 'NR > 1 {print $1}')
    for model in "${models_list[@]}"; do
        docker exec ollama ollama pull "$model" || warn "cannot update $model -alert"
    done
}

# UPDATES
# Update the installed AI stack components
update_components() {
    step "Updating AI Stack Components"

    if [ ! -f "${aibase_dir}/docker-compose.yml" ]; then
        err "Stack missing; run: sudo bash aistack.sh --install -abort"
        return 1
    fi

    cd "${aibase_dir}"

    echo ""
    echo "==== AI Stack Update Menu ===="
    echo -e " ${text_white}1)${text_reset} Update All (Docker + Portainer + Ollama + LLM + Open WebUI)"
    echo -e " ${text_white}2)${text_reset} Update Ollama + LLM + Open WebUI"
    echo -e " ${text_white}3)${text_reset} Update Docker + Portainer"
    echo -e " ${text_white}0)${text_reset} Back"
    read -rp " -> Select option [0]: " update_opt
    echo ""
    if [ -z "$update_opt" ]; then
        info "no option selected, back -skip"
        update_opt=0
    fi

    case "$update_opt" in
        1)
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Updating EVERYTHING..."
            update_docker_portainer
            update_ai_containers
            ok "Full stack updated"
            ;;
        2)
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Updating Ollama, LLM and Web UI..."
            update_ai_containers
            ok "AI components updated"
            ;;
        3)
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Updating Docker Engine & Portainer..."
            update_docker_portainer
            ok "Docker and Portainer updated"
            ;;
        0)
            return
            ;;
        *)
            info "invalid option; action skipped -skip"
            return
            ;;
    esac

    echo ""
    info "Refresh Open WebUI with Ctrl+F5 after changes"
    finish
}

# STACK INSTALLATION
# Install the container stack independently of OpenCode
install_all() {
    step "Full AI Stack Installation (Dockerized)"
    echo ""

    # Check for native installations before proceeding
    detect_native_components
    local native_warn=false
    [ "$native_ollama" = true ] && native_warn=true
    [ "$native_openwebui" = true ] && native_warn=true
    [ "$native_portainer" = true ] && native_warn=true
    [ "$webuiport_used" = true ] && native_warn=true

    if [ "$native_warn" = true ]; then
        echo ""
        echo -e " ${text_yellow}+-----------------------------------------------------+${text_reset}"
        echo -e " ${text_yellow}| NATIVE COMPONENTS DETECTED OUTSIDE DOCKER |${text_reset}"
        echo -e " ${text_yellow}+-----------------------------------------------------+${text_reset}"
        echo ""
        [ "$native_ollama" = true ] && warn "Ollama is installed natively on this system -alert"
        [ "$native_openwebui" = true ] && warn "Open WebUI is installed natively -alert"
        [ "$webuiport_used" = true ] && warn "A service is using port ${openwebui_port} outside Docker -alert"
        [ "$native_portainer" = true ] && warn "A service is using port ${portainer_port} outside Docker -alert"
        echo ""
        echo -e " ${text_dim}These may conflict with Docker-based installation${text_reset}"
        echo -e " ${text_dim}(port conflicts, shared resources, etc.)${text_reset}"
        echo ""
        read -rp " Continue with Docker installation anyway? [y/N]: " proceed
        if [[ ! "$proceed" =~ ^[yY]$ ]]; then
            info "Installation cancelled"
            return 0
        fi
        echo ""
    fi

    detect_gpu
    echo ""

    install_docker
    echo ""

    install_nvidia_docker
    echo ""

    create_docker_compose
    echo ""

    deploy_stack
    echo ""

    docker restart portainer >/dev/null || abort "cannot restart Portainer -abort"

    line
    ok "${text_bold}AI Stack fully installed and running!${text_reset}"
    echo ""

    # POST-INSTALLATION MESSAGE
    # Display the service URLs and follow-up instructions
    echo -e " ${text_bold}${text_green}++++++++++++++++++++++++++++++++++++++++++++++++++++++${text_reset}"
    echo -e " ${text_bold}${text_green} WHAT TO DO NEXT${text_reset}"
    echo -e " ${text_bold}${text_green}++++++++++++++++++++++++++++++++++++++++++++++++++++++${text_reset}"
    echo ""
    echo -e " ${text_bold}Access your AI services:${text_reset}"
    echo ""
    echo -e " ${text_white}-> Open Web UI:${text_reset} ${text_cyan}http://localhost:${openwebui_port}${text_reset}"
    echo -e " ${text_white}-> Portainer:${text_reset} ${text_cyan}http://localhost:${portainer_port}${text_reset}"
    echo -e " ${text_white}-> Ollama API:${text_reset} ${text_cyan}http://localhost:${ollama_port}${text_reset}"
    echo ""
    echo -e " ${text_bold}First time using Open Web UI:${text_reset}"
    echo -e " ${text_dim}1. Open http://localhost:${openwebui_port} in your browser${text_reset}"
    echo -e " ${text_yellow} First startup takes 1-2 minutes -- Open WebUI downloads${text_reset}"
    echo -e " ${text_yellow} embedding models on first run. Subsequent starts are instant.${text_reset}"
    echo -e " ${text_dim}2. Create an admin account${text_reset}"
    echo -e " ${text_dim}3. Go to option 2 in main menu to download a local LLM model${text_reset}"
    echo -e " ${text_dim} or connect an API provider (OpenAI, Anthropic, etc.) in Settings${text_reset}"
    echo -e " ${text_dim}4. Start chatting!${text_reset}"
    echo ""
    echo -e " ${text_bold}Optional: OpenCode CLI tool${text_reset}"
    echo -e " ${text_dim}OpenCode provides AI assistance in your terminal/editor${text_reset}"
    echo -e " ${text_dim}To install it, select option 5 from main menu${text_reset}"
    echo ""
    echo -e " ${text_bold}Useful commands:${text_reset}"
    echo -e " ${text_dim}View logs: cd ${aibase_dir} && docker compose logs -f${text_reset}"
    echo -e " ${text_dim}Stop stack: cd ${aibase_dir} && docker compose down${text_reset}"
    echo -e " ${text_dim}Start stack: cd ${aibase_dir} && docker compose up -d${text_reset}"
    echo -e " ${text_dim}View status: sudo bash aistack.sh --status${text_reset}"
    echo ""
    echo -e " ${text_bold}${text_green}++++++++++++++++++++++++++++++++++++++++++++++++++++++${text_reset}"
    echo ""
}

# REMOVAL MENU
# Display the component removal actions
menu_uninstall() {
    while true; do
        echo ""
        echo "==== AI Stack Uninstall Menu ===="
        echo -e " ${text_red}COMPLETE${text_reset}"
        echo -e " ${text_white}1)${text_reset} Uninstall EVERYTHING (containers + Docker + data)"
        echo ""
        echo -e " ${text_yellow}COMPONENTS${text_reset}"
        echo -e " ${text_white}2)${text_reset} Uninstall Open Web UI only"
        echo -e " ${text_white}3)${text_reset} Uninstall Ollama only"
        echo -e " ${text_white}4)${text_reset} Uninstall Portainer only"
        echo -e " ${text_white}5)${text_reset} Uninstall models only (keep everything else)"
        echo ""
        echo -e " ${text_white}0)${text_reset} Back to main menu"
        echo -n " -> Option [0]: "
        read -r opt
        echo ""
        if [ -z "$opt" ]; then
            info "no option selected, back -skip"
            opt=0
        fi

        case "$opt" in
            1) uninstall_all; finish ;;
            2) uninstall_open_webui; finish ;;
            3) uninstall_ollama_container; finish ;;
            4) uninstall_portainer; finish ;;
            5) uninstall_models_only; finish ;;
            0) return ;;
            *) info "invalid option -retry" ;;
        esac
    done
}

# LM STUDIO
# Install the LM Studio application
install_lmstudio() {
    step "Installing LM Studio (optional desktop app)"

    # Require a graphical environment
    if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
        err "No display: DISPLAY and WAYLAND_DISPLAY unset -abort"
        info "LM Studio requires a desktop environment to run"
        return 1
    fi

    # Only x86_64 is supported
    local arch
    arch=$(uname -m)
    if [ "$arch" != "x86_64" ]; then
        err "LM Studio needs x86_64 (detected: $arch) -abort"
        return 1
    fi

    if [ -f "${aibase_dir}/lmstudio/LMStudio.AppImage" ]; then
        ok "LM Studio is already installed"
        return 0
    fi

    # Install libfuse2 dependency (required by AppImage)
    if [[ "$(dpkg-query -W -f='${Status}' libfuse2 2>/dev/null)" != *"ok installed"* ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Installing libfuse2 (required by AppImage)..."
        retry_cmd "update package lists" apt-get update -qq 2>/dev/null || true
        retry_cmd "install packages" apt-get install -y libfuse2 &>/dev/null || abort "package installation failed -abort"
    fi

    # Download AppImage
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: Downloading LM Studio AppImage..."
    sudo -u "$local_user" bash -c "mkdir -p \"${aibase_dir}/lmstudio\""
    # download as .part and rename it when complete
    local appimage="${aibase_dir}/lmstudio/LMStudio.AppImage"
    if ! download_file "download LM Studio" "https://lmstudio.ai/download/latest/linux/x64?format=AppImage" \
        "$appimage.part" --progress-bar; then
        err "Failed to download LM Studio -abort"
        rm -f "$appimage.part"
        return 1
    fi
    chown "$local_user" "$appimage.part"
    chmod +x "$appimage.part"
    mv -f -- "$appimage.part" "$appimage"

    # Create desktop entry for the local user
    local desktop_dir="/home/$local_user/.local/share/applications"
    mkdir -p "$desktop_dir"
    cat > "$desktop_dir/lmstudio.desktop" << EOF
[Desktop Entry]
Name=LM Studio
Comment=Run large language models locally
Exec=${aibase_dir}/lmstudio/LMStudio.AppImage --no-sandbox
Icon=lmstudio
Terminal=false
Type=Application
Categories=Development;Science;
EOF
    chown "$local_user" "$desktop_dir/lmstudio.desktop"

    # Create launcher in system PATH
    cat > /usr/local/bin/lmstudio << EOF
#!/bin/bash
exec ${aibase_dir}/lmstudio/LMStudio.AppImage --no-sandbox "\$@"
EOF
    chmod +x /usr/local/bin/lmstudio

    ok "LM Studio installed"
    info "Launch with: lmstudio or from your application menu"
}

# LM STUDIO REMOVAL
# Remove the LM Studio application
uninstall_lmstudio() {
    step "Uninstalling LM Studio"

    local found=false
    [ -f "${aibase_dir}/lmstudio/LMStudio.AppImage" ] && found=true
    [ -f "${aibase_dir}/lmstudio/LMStudio.AppImage.part" ] && found=true
    [ -f "/usr/local/bin/lmstudio" ] && found=true
    [ -f "/home/$local_user/.local/share/applications/lmstudio.desktop" ] && found=true

    if [ "$found" = false ]; then
        info "LM Studio is not installed -- nothing to do"
        return 0
    fi

    rm -f "${aibase_dir}/lmstudio/LMStudio.AppImage" "${aibase_dir}/lmstudio/LMStudio.AppImage.part"
    rmdir "${aibase_dir}/lmstudio" 2>/dev/null || true
    rm -f "/usr/local/bin/lmstudio"
    rm -f "/home/$local_user/.local/share/applications/lmstudio.desktop"

    ok "LM Studio uninstalled"
}

# LM STUDIO MENU
# Display the LM Studio installation and removal actions
menu_lmstudio() {
    header "LM Studio Menu"
    echo -e " LM Studio is an optional desktop app for running LLMs locally"
    echo -e " It is NOT part of Docker stack and runs natively on your system"
    echo ""
    echo -e " ${text_white}1)${text_reset} Install LM Studio"
    echo -e " ${text_white}2)${text_reset} Uninstall LM Studio"
    echo -e " ${text_white}0)${text_reset} Back to main menu"
    echo -n " -> Option [0]: "
    read -r opt
    echo ""
    if [ -z "$opt" ]; then
        info "no option selected, back -skip"
        opt=0
    fi
    case "$opt" in
        1) check_ipv4_interfaces; check_internet; install_lmstudio; finish ;;
        2) uninstall_lmstudio; finish ;;
        0) return ;;
        *) info "invalid option; action skipped -skip" ;;
    esac
}

# MENU
# Display the main application actions
menu_main() {
    while true; do
        header "AI Stack Manager - Dockerized v1.2"
        echo "Ollama . Open Web UI . Portainer"
        echo -e " ${text_white}1)${text_reset} Install Stack (Docker/Portainer + Ollama + Open WebUI)"
        echo -e " ${text_white}2)${text_reset} Manage LLM Models (download/remove/change)"
        echo -e " ${text_white}3)${text_reset} Update Components"
        echo -e " ${text_white}4)${text_reset} Uninstall Stack Components"
        echo -e " ${text_white}5)${text_reset} Install/Uninstall OpenCode"
        echo -e " ${text_white}6)${text_reset} Install/Uninstall LM Studio (optional desktop app)"
        echo -e " ${text_white}7)${text_reset} Status"
        echo -e " ${text_white}8)${text_reset} View logs"
        echo -e " ${text_white}0)${text_reset} Exit"
        echo -n " -> Option [0]: "
        read -r opt
        echo ""
        if [ -z "$opt" ]; then
            info "no option selected, exit -skip"
            opt=0
        fi

        case "$opt" in
            1) check_ipv4_interfaces; check_internet; install_all; finish ;;
            2) check_ipv4_interfaces; check_internet; menu_models ;;
            3) check_ipv4_interfaces; check_internet; update_components ;;
            4) menu_uninstall ;;
            5) menu_opencode ;;
            6) menu_lmstudio ;;
            7) detect_gpu; status_all; finish ;;
            8) if [ -f "${aibase_dir}/docker-compose.yml" ]; then
                    cd "${aibase_dir}" && docker compose logs | less -R
                fi
                finish ;;
            0) finish ;;
            *) info "invalid option -retry" ;;
        esac
    done
}

# ACTIONS
# Dispatch command line arguments to the selected operation
cli_mode() {
    case "${1:-}" in
        --install)
            check_ipv4_interfaces
            check_internet
            case "${2:-stack}" in
                stack)
                    detect_gpu
                    install_docker
                    install_nvidia_docker
                    create_docker_compose
                    deploy_stack
                    ;;
                opencode) install_opencode ;;
                opencode-desktop) install_opencode_desktop "${3:-}" ;;
                *) err "unknown installation component -abort"; return 1 ;;
            esac
            ;;
        --update)
            check_ipv4_interfaces
            check_internet
            case "${2:-}" in
                opencode) update_opencode ;;
                opencode-desktop) update_opencode_desktop ;;
                *) err "unknown update component -abort"; return 1 ;;
            esac
            ;;
        --uninstall)
            case "${2:-all}" in
                all) uninstall_all ;;
                opencode) uninstall_opencode ;;
                opencode-desktop) uninstall_opencode_desktop ;;
                *) err "unknown removal component -abort"; return 1 ;;
            esac
            ;;
        --status)
            detect_gpu
            status_all
            ;;
        --model)
            check_ipv4_interfaces
            check_internet
            select_model
            if [[ -n "$selected_model" ]]; then
                download_model
            fi
            ;;
        --help|-h)
            echo "AI Stack Manager"
            echo "Usage: $0 [OPTION] [COMPONENT] [FORMAT]"
            echo "  --install [stack|opencode|opencode-desktop]"
            echo "  --update opencode|opencode-desktop"
            echo "  --uninstall [all|opencode|opencode-desktop]"
            echo "  --status"
            echo "  --model"
            echo "  --help"
            echo "Defaults: --install selects stack; --uninstall selects all"
            echo "Optional format for --install opencode-desktop: appimage|deb"
            echo "Without arguments, opens the interactive menu"
            ;;
        *)
            err "invalid option -abort"
            cli_mode --help
            return 1
            ;;
    esac
}

# MAIN
# Choose the interactive menu or command line workflow
log "INFO: aistack start..."

if [[ $# -eq 0 ]]; then
    menu_main
else
    cli_mode "$@"
    finish
fi
