#!/usr/bin/env bash
# ==============================================================================
# 🚀 STOKE'S FORGE NEO INSTALLER (cc-v01)
# ==============================================================================
# Installs Stable Diffusion WebUI Forge Neo the first time you run it, and
# starts it every time after that. For Vast.ai, RunPod and local Linux machines
# with an NVIDIA GPU.
#
#   bash forge_neo_cc-v01.sh                  install if needed, then start
#   bash forge_neo_cc-v01.sh --no-launch      install only
#   bash forge_neo_cc-v01.sh --show-login     show your username and password
#   bash forge_neo_cc-v01.sh --update         get the latest Forge Neo, then start
#   bash forge_neo_cc-v01.sh --reinstall      rebuild the Python environment
#   bash forge_neo_cc-v01.sh -- --api         anything after -- goes to Forge
#
#   --dir PATH          where to install Forge Neo
#   --models-dir PATH   your models folder (or set MODELS_DIR, default /workspace/models)
#   --port NUMBER       port for the web page (default 7860)
#   --remote            allow other computers to connect, with a login
#   --local             only this computer can connect, no login
#   --help              show this help
#
# On a rented machine it uses /workspace and turns --remote on by itself.
# Elsewhere it installs next to this script and stays private to your computer.
#
# EXTENSIONS: edit forge_neo_extensions.txt, created next to this script on
# first run.
#
# LOGS: each run has its own file in the logs folder next to this script.
#
# Python and every package go inside the Forge Neo folder. Delete that folder to
# uninstall. Your models folder is separate, so it stays.
#
# https://github.com/stokemctoke/Stokes-Scripts
# SPDX-License-Identifier: MIT
# ==============================================================================

set -Euo pipefail

VERSION="cc-v01"
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"
REPO_URL="https://github.com/Haoming02/sd-webui-forge-classic"
EXTENSIONS_FILE="$SCRIPT_DIR/forge_neo_extensions.txt"

# Forge Neo picks its own PyTorch, built for CUDA 13. That needs driver 580+.
# Older drivers get the last PyTorch that was built for CUDA 12.
NEW_DRIVER=580
OLD_DRIVER=525
OLD_TORCH="pip install torch==2.14.0+cu126 torchvision==0.29.0+cu126 --extra-index-url https://download.pytorch.org/whl/cu126"

MIN_FREE_GB=20
TOTAL_STEPS=6

# ------------------------------------------------------------------------------
# Output and helpers
# ------------------------------------------------------------------------------

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; BLUE=$'\033[0;34m'; CYAN=$'\033[0;36m'
    YELLOW=$'\033[1;33m'; BOLD=$'\033[1m'; NC=$'\033[0m'
else
    RED=""; GREEN=""; BLUE=""; CYAN=""; YELLOW=""; BOLD=""; NC=""
fi
LOG_FILE=/dev/null
start_log() {
    # One file per run in logs/ next to this script. The newest 20 are kept.
    local dir="$SCRIPT_DIR/logs" old
    { mkdir -p "$dir" && [[ -w "$dir" ]]; } 2>/dev/null || dir="$(mktemp -d)"
    LOG_FILE="$dir/forge_neo_$(date +%Y-%m-%d_%H-%M-%S).log"
    printf '%s %s\n' "$(date '+%F %T')" "forge_neo $VERSION started" > "$LOG_FILE"
    old=("$dir"/forge_neo_[0-9]*.log)
    (( ${#old[@]} > 20 )) && rm -f "${old[@]:0:${#old[@]}-20}"
    return 0
}

log_info()    { printf '%s\n' "${BLUE}ℹ️  $1${NC}"; echo "$1" >> "$LOG_FILE"; }
log_success() { printf '%s\n' "${GREEN}✅ $1${NC}"; echo "OK: $1" >> "$LOG_FILE"; }
log_warn()    { printf '%s\n' "${YELLOW}⚠️  $1${NC}"; echo "WARNING: $1" >> "$LOG_FILE"; }
show()        { printf '   %s%-10s%s %s\n' "$BOLD" "$1" "$NC" "$2"; }
show_log()    { show "$@"; echo "$1: $2" >> "$LOG_FILE"; }  # never use this for the password
die() {
    printf '%s\n' "${RED}❌ $1${NC}" >&2
    echo "ERROR: $1" >> "$LOG_FILE"
    shift
    local line
    for line in "$@"; do
        printf '   %s\n' "$line" >&2
        echo "   $line" >> "$LOG_FILE"
    done
    [[ "$LOG_FILE" == /dev/null ]] || printf '   Log: %s\n' "$LOG_FILE" >&2
    exit 1
}
banner() {
    printf '%s\n' "${CYAN}========================================================" "   🚀 $1" \
        "========================================================${NC}"
}
STEP=0
step() { STEP=$((STEP + 1)); echo "[$STEP/$TOTAL_STEPS] $1" >> "$LOG_FILE"; printf '\n%s\n' "${CYAN}${BOLD}[$STEP/$TOTAL_STEPS] $1${NC}"; }

# Run something slow. Output goes to the log, and only shows if it fails.
run_logged() {
    local text="$1" start=$SECONDS code=0 first
    shift
    log_info "$text"
    printf '\n===== %s: %s =====\n' "$(date '+%F %T')" "$text" >> "$LOG_FILE"
    first=$(wc -l < "$LOG_FILE")
    "$@" >> "$LOG_FILE" 2>&1 || code=$?
    if (( code == 0 )); then
        log_success "Done in $(( (SECONDS - start) / 60 ))m $(( (SECONDS - start) % 60 ))s"
    else
        printf '%s\n' "${RED}❌ That failed. The end of the output:${NC}"
        tail -n +"$((first + 1))" "$LOG_FILE" | tail -n 20 | cut -c1-300 | sed 's/^/   /'
    fi
    return "$code"
}

retry() {
    local attempt
    for attempt in 1 2 3; do
        "$@" && return 0
        (( attempt < 3 )) && { log_warn "Trying again in 10 seconds"; sleep 10; }
    done
    return 1
}

# ------------------------------------------------------------------------------
# Options
# ------------------------------------------------------------------------------

LAUNCH=1; SHOW_LOGIN=0; UPDATE=0; REINSTALL=0; PORT=7860; FORGE_DIR=""; MODELS_DIR="${MODELS_DIR:-}"; FORGE_ARGS=()
RENTED=0
if [[ -n "${VAST_CONTAINERLABEL:-}${RUNPOD_POD_ID:-}" ]] || [[ -d /workspace && -w /workspace ]]; then
    RENTED=1
fi
REMOTE=$RENTED

while (( $# )); do
    case "$1" in
        --dir|--models-dir|--port)
            [[ -n "${2:-}" ]] || die "$1 needs a value"
            case "$1" in
                --dir) FORGE_DIR="$2" ;;
                --models-dir) MODELS_DIR="$2" ;;
                --port) PORT="$2" ;;
            esac
            shift ;;
        --no-launch) LAUNCH=0 ;;
        --show-login) SHOW_LOGIN=1 ;;
        --update)    UPDATE=1 ;;
        --reinstall) REINSTALL=1 ;;
        --remote)    REMOTE=1 ;;
        --local)     REMOTE=0 ;;
        -h|--help)   sed -n '5,35p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'; exit 0 ;;
        --)          shift; FORGE_ARGS=("$@"); break ;;
        *)           die "Unknown option: $1" "See --help. Put Forge's own options after --" ;;
    esac
    shift
done
if [[ ! "$PORT" =~ ^[1-9][0-9]{0,4}$ ]] || (( PORT > 65535 )); then
    die "--port must be a number from 1 to 65535"
fi

# MODELS_DIR is one setting for every script in the repo. Vast.ai hides variables set
# in a template from SSH sessions, so look for it in the container's first process too.
template_models_dir() {
    { tr '\0' '\n' < /proc/1/environ | sed -n 's/^MODELS_DIR=//p' | head -n 1; } 2>/dev/null || true
}

# /workspace/models everywhere, unless this user isn't allowed to write there.
default_models_dir() {
    local folder=/workspace/models
    while [[ ! -e "$folder" ]]; do folder="$(dirname "$folder")"; done
    if [[ -w "$folder" ]]; then echo /workspace/models; else echo "$HOME/models"; fi
}

(( RENTED )) && mkdir -p /workspace 2>/dev/null
if (( RENTED )) && [[ -d /workspace && -w /workspace ]]; then BASE=/workspace; else BASE="$SCRIPT_DIR"; fi
FORGE_DIR="$(readlink -m "${FORGE_DIR:-$BASE/sd-webui-forge-neo}")"
if [[ -z "$MODELS_DIR" ]]; then MODELS_DIR="$(template_models_dir)"; fi
if [[ -z "$MODELS_DIR" ]]; then MODELS_DIR="$(default_models_dir)"; fi
MODELS_DIR="${MODELS_DIR/#\~\//$HOME/}"
MODELS_DIR="$(readlink -m "$MODELS_DIR")"

VENV="$FORGE_DIR/venv"
PY="$VENV/bin/python"
READY="$VENV/.forge_neo_ready"
LOGIN_FILE="$FORGE_DIR/forge_neo_login.txt"

# Templates often have their own Python environment switched on. Ignore it.
unset PYTHONHOME PYTHONPATH CONDA_PREFIX CONDA_DEFAULT_ENV PIP_CONSTRAINT PIP_TARGET UV_SYSTEM_PYTHON
export VIRTUAL_ENV="$VENV"
export PATH="$VENV/bin:$PATH"
export UV_CACHE_DIR="$FORGE_DIR/.uv-cache"
export UV_PYTHON_INSTALL_DIR="$FORGE_DIR/python"
export UV_HTTP_TIMEOUT=120
export GIT_TERMINAL_PROMPT=0  # a missing repo fails instead of waiting for a password

# ------------------------------------------------------------------------------
# Install steps
# ------------------------------------------------------------------------------

check_machine() {
    local name driver major memory arch free ram
    [[ "$(uname -s)" == Linux ]] || die "This script is for Linux"
    command -v nvidia-smi >/dev/null 2>&1 || die "No NVIDIA GPU found (nvidia-smi is missing)" \
        "On Vast.ai, check that you rented a GPU instance."
    IFS=, read -r name driver memory arch < <(nvidia-smi --query-gpu=name,driver_version,memory.total,compute_cap \
        --format=csv,noheader,nounits 2>/dev/null | head -n 1)
    driver="${driver// /}"; major="${driver%%.*}"; memory="${memory// /}"; arch="${arch// /}"
    [[ -n "$name" && "$major" =~ ^[0-9]+$ ]] || die "nvidia-smi can't read the GPU" \
        "The driver on this machine is probably broken. Try another one."
    mkdir -p "$FORGE_DIR" 2>/dev/null || die "Can't create $FORGE_DIR"
    free=$(df -BG --output=avail "$FORGE_DIR" | tail -n 1 | tr -dc '0-9')
    ram=$(awk '/MemTotal/ {printf "%d", $2 / 1048576 + 0.5}' /proc/meminfo)

    show_log "GPU" "$name, $(( (${memory:-0} + 512) / 1024 )) GB"
    show_log "Driver" "$driver"
    show_log "Memory" "$ram GB"
    show_log "Free disk" "$free GB"
    show_log "Forge Neo" "$FORGE_DIR"
    show_log "Models" "$MODELS_DIR"

    if [[ -n "${TORCH_COMMAND:-}" ]]; then
        show_log "PyTorch" "your own TORCH_COMMAND"
    elif (( major >= NEW_DRIVER )); then
        show_log "PyTorch" "Forge Neo's own choice"
    elif [[ "$arch" =~ ^[1-9][0-9]\. || "$name" =~ RTX\ 50[0-9]0|Blackwell ]]; then  # 50 series and later
        die "This GPU needs driver $NEW_DRIVER or newer, and this machine has $driver" \
            "Rent one with a newer driver. In Vast.ai's search, set the CUDA version to 13.0 or higher."
    elif (( major >= OLD_DRIVER )); then
        export TORCH_COMMAND="$OLD_TORCH"
        show_log "PyTorch" "2.14 for CUDA 12.6"
        log_warn "Driver $driver is older than Forge Neo expects, so you get an older PyTorch"
    else
        die "Driver $driver is too old. Forge Neo needs $OLD_DRIVER or newer, ideally $NEW_DRIVER"
    fi
    if [[ ! -e "$READY" ]] && (( free < MIN_FREE_GB )); then
        die "Only $free GB of disk is free. The install needs about $MIN_FREE_GB GB, plus room for models"
    fi
    (( ram >= 16 )) || log_warn "Less than 16 GB of memory. Flux models may crash while loading"
}

has_library() { grep -q "$1" <<< "$(ldconfig -p 2>/dev/null)"; }

install_system_packages() {
    local need=() as_root=()
    command -v git    >/dev/null || need+=(git)
    command -v curl   >/dev/null || need+=(curl ca-certificates)
    command -v ffmpeg >/dev/null || need+=(ffmpeg)
    command -v cc     >/dev/null || need+=(build-essential)
    has_library 'libGL\.so\.1'                || need+=(libgl1)
    has_library 'libgthread-2\.0\.so\.0'      || need+=(libglib2.0-0)
    has_library 'libgomp\.so\.1'              || need+=(libgomp1)
    has_library 'libtcmalloc_minimal\.so\.4'  || need+=(libtcmalloc-minimal4)
    if (( ${#need[@]} == 0 )); then log_success "Nothing missing"; return 0; fi

    command -v apt-get >/dev/null || die "These are missing: ${need[*]}" \
        "Install them with your package manager, then run this again."
    if (( EUID != 0 )); then
        command -v sudo >/dev/null || die "These need installing as root: ${need[*]}"
        as_root=(sudo)
        sudo -v || die "Can't install system packages without your password"
    fi
    retry run_logged "Updating the package list" "${as_root[@]}" apt-get update \
        || die "apt could not update"
    retry run_logged "Installing ${need[*]}" "${as_root[@]}" env DEBIAN_FRONTEND=noninteractive \
        apt-get install -y -o DPkg::Lock::Timeout=180 "${need[@]}" \
        || die "Those packages could not be installed"
}

git_forge() { git -c safe.directory="$FORGE_DIR" -C "$FORGE_DIR" "$@"; }

clone_forge() {
    # The folder can already hold a models folder, so this doesn't use a plain clone.
    git_forge init -q -b neo &&
        { git_forge remote get-url origin >/dev/null 2>&1 || git_forge remote add origin "$REPO_URL"; } &&
        git_forge fetch --depth 1 origin neo:refs/remotes/origin/neo &&
        git_forge checkout -f -B neo --track origin/neo
}

get_forge() {
    # Check for .git here first, or git would find a repo this folder sits inside.
    if [[ ! -e "$FORGE_DIR/.git" ]] || ! git_forge rev-parse -q --verify HEAD >/dev/null 2>&1; then
        if [[ -e "$FORGE_DIR/webui.py" ]]; then
            die "$FORGE_DIR already has a WebUI in it that wasn't installed with git" \
                "Choose another folder with --dir"
        fi
        retry run_logged "Downloading Forge Neo" clone_forge || die "Could not download Forge Neo"
    elif [[ ! -e "$FORGE_DIR/modules_forge/forge_version.py" ]] \
        || ! grep -q "Neo" "$FORGE_DIR/README.md" 2>/dev/null; then
        die "$FORGE_DIR is a different program, not Forge Neo" "Choose another folder with --dir"
    elif (( UPDATE )); then
        if run_logged "Getting the latest Forge Neo" git_forge pull --ff-only; then
            rm -f "$READY"
        else
            log_warn "Could not update, so you're staying on the version you have"
        fi
    else
        log_success "Already downloaded"
    fi
    show_log "Version" "$(git_forge log -1 --format='%h, %cs')"
    printf '%s\n' /python/ /forge_neo_login.txt '*.before-update' > "$FORGE_DIR/.git/info/exclude"
}

# When an update changes too much, Forge Neo refuses to start until its settings
# and packages are replaced. It marks this with a version code.
handle_breaking_update() {
    local wanted saved file
    [[ -e "$FORGE_DIR/config.json" ]] || return 0
    wanted=$(sed -nE 's/^VERSION_UID.*= *"([^"]+)".*/\1/p' "$FORGE_DIR/modules/launch_utils.py")
    saved=$(sed -nE 's/.*"VERSION_UID": *"([^"]+)".*/\1/p' "$FORGE_DIR/config.json")
    [[ -n "$wanted" && "$wanted" != "$saved" ]] || return 0
    log_warn "This Forge Neo update needs fresh settings and packages"
    for file in config.json ui-config.json; do
        [[ -e "$FORGE_DIR/$file" ]] && mv "$FORGE_DIR/$file" "$FORGE_DIR/$file.before-update"
    done
    log_info "Your old settings are kept in $FORGE_DIR as .before-update files"
    rm -rf "$VENV"
}

get_uv() {
    # Forge Neo's own docs recommend uv: it fetches the right Python and installs faster.
    UV="$(command -v uv || true)"
    [[ -n "$UV" ]] && return 0
    UV_TEMP="$(mktemp -d)"
    trap 'rm -rf "$UV_TEMP"' EXIT
    curl -LsSf https://astral.sh/uv/install.sh -o "$UV_TEMP/install.sh" &&
        env UV_UNMANAGED_INSTALL="$UV_TEMP" sh "$UV_TEMP/install.sh" || return 1
    UV="$UV_TEMP/uv"
    [[ -x "$UV" ]]
}

create_env() {
    if (( REINSTALL )); then
        log_info "Removing the old Python environment"
        rm -rf "$VENV" "$FORGE_DIR/python" "$UV_CACHE_DIR"
    fi
    if "$PY" -c 'import sys; sys.exit(sys.version_info[:2] != (3, 13))' >/dev/null 2>&1 \
        && [[ -x "$VENV/bin/uv" ]]; then
        log_success "Already there"
        return 0
    fi
    rm -rf "$VENV"
    retry run_logged "Getting the uv installer" get_uv || die "Could not download uv"
    retry run_logged "Setting up Python 3.13" "$UV" venv --clear --seed --python 3.13 \
        --managed-python "$VENV" || die "Could not set up Python 3.13"
    retry run_logged "Adding uv to the environment" "$UV" pip install uv || die "Could not install uv"
}

write_extensions_file() {
    [[ -e "$EXTENSIONS_FILE" ]] && return 0
    cat > "$EXTENSIONS_FILE" <<'EOF' || log_warn "Could not create $EXTENSIONS_FILE"
# Extensions for Forge Neo, one GitHub link per line.
# Remove the # to switch one on, then run the script again.
# To remove an extension, delete its folder in sd-webui-forge-neo/extensions.
# ControlNet is built into Forge Neo, so you don't need the extension.

# Made for Forge Neo
#https://github.com/Haoming02/ADetailer-Neo
#https://github.com/eduardoabreu81/sd-civitai-browser-neo
#https://github.com/abzaloff/sd-dynamic-prompts

# Made for the original Forge or A1111. These may or may not work, so add one at a time
#https://github.com/zanllp/infinite-image-browsing
#https://github.com/catppuccin/stable-diffusion-webui
#https://github.com/bluelovers/sd-webui-pnginfo-beautify
#https://github.com/bluelovers/sd-webui-pnginfo-injection
#https://github.com/MINENEMA/sd-webui-quickrecents
#https://github.com/altoiddealer/--sd-webui-ar-plusplus
#https://github.com/AIrjen/OneButtonPrompt
#https://github.com/Tzigo/metadata_utils
#https://github.com/SenshiSentou/sd-webui-cardmaster
EOF
}

install_extensions() {
    local url name count=0
    write_extensions_file
    mkdir -p "$FORGE_DIR/extensions"
    while read -r url _; do
        [[ -z "$url" || "$url" == \#* ]] && continue
        if [[ ! "$url" =~ ^https://[^[:space:]]+/[^/[:space:]]+$ ]]; then
            log_warn "Skipped, not a link: $url"
            continue
        fi
        name="$(basename "$url" .git)"
        count=$((count + 1))
        [[ -d "$FORGE_DIR/extensions/$name/.git" ]] && continue
        rm -rf "$FORGE_DIR/extensions/$name"
        if run_logged "Adding $name" git clone --depth 1 "$url" "$FORGE_DIR/extensions/$name" </dev/null; then
            rm -f "$READY"
        else
            rm -rf "$FORGE_DIR/extensions/$name"
            log_warn "Skipped $name. Its link may have moved"
        fi
    done < "$EXTENSIONS_FILE"
    (( count )) || log_info "None switched on. Edit $EXTENSIONS_FILE to add some"
}

forge_python() { (cd "$FORGE_DIR" && "$PY" "$@"); }

packages_work() { "$PY" -c 'import torch, torchvision, gradio, transformers, cv2' >/dev/null 2>&1; }

install_packages() {
    if [[ -e "$READY" ]] && packages_work; then log_success "Already installed"; return 0; fi
    log_info "This is the slow part. To watch it, open another terminal and run:"
    printf '   tail -f %q\n' "$LOG_FILE"
    # Forge Neo installs everything itself. --exit stops it before the web page starts.
    retry run_logged "Installing PyTorch and Forge Neo's packages" \
        forge_python launch.py --uv --skip-torch-cuda-test --model-ref "$MODELS_DIR" --exit \
        || die "The packages did not install"
    packages_work || die "The packages installed but won't load. Try --reinstall" \
        "$("$PY" -c 'import torch, torchvision, gradio, transformers, cv2' 2>&1 | tail -n 2)"
}

test_gpu() {
    local result
    result=$("$PY" - 2>&1 <<'EOF'
import torch
x = torch.rand(256, 256, device="cuda")
(x @ x).sum().item()
print(f"PyTorch {torch.__version__} works on {torch.cuda.get_device_name(0)}")
EOF
    ) || die "PyTorch can't use this GPU" "$(tail -n 2 <<< "$result")" \
        "If you changed machine or driver, run this again with --reinstall."
    log_success "$(tail -n 1 <<< "$result")"
}

# ------------------------------------------------------------------------------
# Start
# ------------------------------------------------------------------------------

port_in_use() { (exec 3<> "/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

# How to open Forge and log in. This never goes in the log, as it has the password.
show_access() {
    local public_port="VAST_TCP_PORT_$PORT"
    if (( ! REMOTE )); then
        show "Open" "http://127.0.0.1:$PORT (no login needed)"
        return 0
    fi
    if [[ -n "${PUBLIC_IPADDR:-}" && -n "${!public_port:-}" ]]; then
        show "Open" "http://$PUBLIC_IPADDR:${!public_port}"
    else
        show "Port" "$PORT (open it in your instance's settings)"
    fi
    show "Username" "$(head -n 1 "$LOGIN_FILE" | cut -d: -f1)"
    show "Password" "$(head -n 1 "$LOGIN_FILE" | cut -d: -f2-)"
    show "Saved in" "$LOGIN_FILE"
}

# Forge prints a lot while it starts, so this shows the login again once it's ready.
announce_when_ready() {
    local waited=0
    until port_in_use "$PORT"; do
        sleep 2
        waited=$((waited + 2))
        (( waited < 1800 )) || return 0
    done
    sleep 3
    printf '\n'
    banner "FORGE NEO IS READY"
    show_access
    printf '%s\n\n' "${CYAN}========================================================${NC}"
}

start_forge() {
    local args=(--uv --skip-torch-cuda-test --cuda-malloc --port "$PORT" --model-ref "$MODELS_DIR")
    local malloc code watcher

    port_in_use "$PORT" && die "Port $PORT is already being used by something else" \
        "Stop that first, or choose another with --port"

    if (( REMOTE )); then
        if [[ ! -s "$LOGIN_FILE" ]]; then
            (umask 077; printf 'forge:%s\n' "$("$PY" -c 'import secrets; print(secrets.token_urlsafe(12))')" > "$LOGIN_FILE")
        fi
        args+=(--listen --gradio-auth-path "$LOGIN_FILE" --enable-insecure-extension-access)
    fi

    printf '\n'
    banner "FORGE NEO IS STARTING"
    show_access
    show "Models" "$MODELS_DIR"
    show "Log" "$LOG_FILE"
    show "Stop" "press Ctrl+C"
    printf '\n'

    cd "$FORGE_DIR" || exit 1
    # Keeps memory use down when you switch models a lot.
    malloc="$(ldconfig -p 2>/dev/null | awk '/libtcmalloc_minimal\.so\.4/ {print $NF; exit}')"
    export SD_WEBUI_RESTART=tmp/restart  # makes the web page's own restart button work
    rm -f tmp/restart
    trap '' INT  # let Forge handle Ctrl+C, then come back here
    while true; do
        announce_when_ready &
        watcher=$!
        # Shows on screen and goes in the log. PYTHONUNBUFFERED keeps it appearing live.
        (trap - INT; exec env PYTHONUNBUFFERED=1 ${malloc:+LD_PRELOAD="$malloc"} "$PY" launch.py \
            "${args[@]}" ${FORGE_ARGS[@]+"${FORGE_ARGS[@]}"}) 2>&1 | tee -ia "$LOG_FILE"
        code=${PIPESTATUS[0]}
        kill "$watcher" 2>/dev/null
        wait "$watcher" 2>/dev/null
        [[ -e tmp/restart ]] || break
    done
    if (( code != 0 && code != 130 )); then
        die "Forge Neo stopped with an error (code $code)" \
            "If it was killed with no message, the machine ran out of memory."
    fi
    printf '\nForge Neo has stopped. Stay Creative Trooper!\n'
}

if (( SHOW_LOGIN )); then
    if (( REMOTE )) && [[ ! -s "$LOGIN_FILE" ]]; then
        die "There's no login yet in $FORGE_DIR" "One is made the first time Forge Neo starts." \
            "If you installed it somewhere else, add --dir with that folder."
    fi
    show_access
    exit 0
fi

banner "STOKE'S FORGE NEO INSTALLER ($VERSION)"
start_log

step "Checking this machine"
check_machine
step "System packages"
install_system_packages
step "Forge Neo"
get_forge
handle_breaking_update
step "Python"
create_env
step "Extensions"
install_extensions
step "PyTorch and other packages"
mkdir -p "$MODELS_DIR" || die "Can't create $MODELS_DIR"
install_packages
test_gpu
touch "$READY"

if (( LAUNCH )); then
    start_forge
else
    log_success "Forge Neo is installed. Run this script again to start it"
fi
