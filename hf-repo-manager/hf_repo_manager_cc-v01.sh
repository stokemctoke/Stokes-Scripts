#!/usr/bin/env bash
# ==============================================================================
# 🚀 STOKE'S HUGGING FACE REPO MANAGER (cc-v01)
# ==============================================================================
# Download preset models, download repos (all, or just the files you pick), and
# upload folders to Hugging Face. Sets up everything it needs on first run.
#
#   bash hf_repo_manager_cc-v01.sh                     open the menu
#   bash hf_repo_manager_cc-v01.sh presets             list the preset models
#   bash hf_repo_manager_cc-v01.sh presets NAME...     download presets by filename
#   bash hf_repo_manager_cc-v01.sh download OWNER/REPO [--include "*.safetensors"]
#   bash hf_repo_manager_cc-v01.sh upload FOLDER OWNER/REPO [--public]
#
#   --dir PATH      models folder to use (or set MODELS_DIR)
#   --comfyui       use ComfyUI folder names (--forge switches back)
#   --yes           don't ask for confirmation
#   --update        update the Python packages first
#   --reinstall     rebuild the environment from scratch first
#   --reset-presets back up your preset list and get the latest one
#   --help          show this help
#
# TOKEN: never write it in this file. The script uses HF_TOKEN from your
# environment, then a saved Hugging Face login, then asks you. A READ token is
# enough to download. Uploading needs a WRITE token.
#
# PRESETS: edit hf_repo_manager_presets.conf, created next to this script on
# first run. It is separate so that new versions don't overwrite your list.
#
# LOGS: each run has its own file in the logs folder next to this script.
#
# Packages go in hf_repo_manager_env, next to this script. Delete that folder
# to uninstall.
#
# https://github.com/stokemctoke/Stokes-Scripts
# SPDX-License-Identifier: MIT
# ==============================================================================

set -uo pipefail

SCRIPT_PATH="${BASH_SOURCE[0]}"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
VERSION="cc-v01"
ENV_DIR="$SCRIPT_DIR/hf_repo_manager_env"
PRESETS_FILE="$SCRIPT_DIR/hf_repo_manager_presets.conf"
PY="$ENV_DIR/bin/python"
APP="$ENV_DIR/hf_repo_manager_app.py"
PACKAGES=("huggingface_hub>=2.8,<3")
# When the built-in list below changes, change this and add the sha256 of the list it
# replaces. The fingerprints tell whether someone has edited their copy.
LIST_VERSION="2026-12-30-b"
OLD_LISTS="
53d91804a550be7be48fab99d3a1f1c08bf3ce0f505e6578a1aa99c2faf759f2
3c157f460f93c9c5395aabdb53df23ab227caa41dcd59d5ab96d70370a38d49c
"
PY_CHECK='import sys; sys.exit(sys.version_info < (3, 10))'
IMPORT_CHECK='import huggingface_hub as h, sys; sys.exit(tuple(map(int, h.__version__.split(".")[:2])) < (2, 8))'

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; BLUE=$'\033[0;34m'; YELLOW=$'\033[1;33m'; NC=$'\033[0m'
else
    RED=""; GREEN=""; BLUE=""; YELLOW=""; NC=""
fi
LOG_FILE=/dev/null
start_log() {
    # One file per run in logs/ next to this script. The newest 20 are kept.
    local dir="$SCRIPT_DIR/logs" old
    { mkdir -p "$dir" && [[ -w "$dir" ]]; } 2>/dev/null || dir="$(mktemp -d)"
    LOG_FILE="$dir/hf_repo_manager_$(date +%Y-%m-%d_%H-%M-%S).log"
    printf '%s %s\n' "$(date '+%F %T')" "hf_repo_manager $VERSION started" > "$LOG_FILE"
    old=("$dir"/hf_repo_manager_[0-9]*.log)
    (( ${#old[@]} > 20 )) && rm -f "${old[@]:0:${#old[@]}-20}"
    return 0
}

log_info()    { printf '%s\n' "${BLUE}ℹ️  $1${NC}"; echo "$1" >> "$LOG_FILE"; }
log_success() { printf '%s\n' "${GREEN}✅ $1${NC}"; echo "OK: $1" >> "$LOG_FILE"; }
log_warn()    { printf '%s\n' "${YELLOW}⚠️  $1${NC}"; echo "WARNING: $1" >> "$LOG_FILE"; }
die() {
    printf '%s\n   Log: %s\n' "${RED}❌ $1${NC}" "$LOG_FILE" >&2
    echo "ERROR: $1" >> "$LOG_FILE"
    exit 1
}

# ------------------------------------------------------------------------------
# 1. Environment
# ------------------------------------------------------------------------------

find_python() {
    # Prefer the system Python over any venv or conda that happens to be active.
    local candidate
    for candidate in /usr/bin/python3 python3 python3.13 python3.12 python3.11 python3.10; do
        if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c "$PY_CHECK" 2>/dev/null; then
            command -v "$candidate"
            return 0
        fi
    done
    return 1
}

apt_install() {
    command -v apt-get >/dev/null 2>&1 || return 1
    local as_root=()
    if (( EUID != 0 )); then
        command -v sudo >/dev/null 2>&1 || return 1
        as_root=(sudo)
    fi
    log_info "Installing with apt: $*"
    "${as_root[@]}" apt-get update -qq 2>&1 | tee -a "$LOG_FILE"
    "${as_root[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@" 2>&1 | tee -a "$LOG_FILE"
}

create_env() {
    local python version
    python="$(find_python)" || {
        apt_install python3 python3-venv
        python="$(find_python)" || die "Python 3.10 or newer is needed. Install it and run this again."
    }
    log_info "Creating environment in $ENV_DIR"
    rm -rf "$ENV_DIR"
    if ! "$python" -m venv "$ENV_DIR" >> "$LOG_FILE" 2>&1; then
        rm -rf "$ENV_DIR"
        version="$("$python" -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
        apt_install "python${version}-venv"
        "$python" -m venv "$ENV_DIR" 2>&1 | tee -a "$LOG_FILE" || {
            rm -rf "$ENV_DIR"
            die "Could not create the environment. If this script is on a USB or Windows-formatted drive (exFAT, FAT32), move it to a Linux drive. Your models can still go on that one."
        }
    fi
}

install_packages() {
    log_info "Installing packages"
    "$PY" -m pip install --quiet --disable-pip-version-check --upgrade "${PACKAGES[@]}" \
        2>&1 | tee -a "$LOG_FILE"
}

setup_env() {
    if (( REINSTALL )) || ! "$PY" -c "$IMPORT_CHECK" >/dev/null 2>&1; then
        create_env
        install_packages || die "Install failed. Check the messages above and your connection, then run this again."
        "$PY" -c "$IMPORT_CHECK" || die "The packages installed but won't load. Try --reinstall."
        log_success "Environment ready"
    elif (( UPDATE )); then
        install_packages || log_warn "Update failed, carrying on with the installed version"
    fi
}

write_default_presets() {
    if (( RESET_PRESETS )) && [[ -e "$PRESETS_FILE" ]]; then
        local backup
        backup="$PRESETS_FILE.$(date +%Y%m%d-%H%M%S).bak"
        mv "$PRESETS_FILE" "$backup" || die "Could not back up $PRESETS_FILE"
        log_success "Your old preset list is now $backup"
    fi
    if [[ -e "$PRESETS_FILE" ]]; then
        if grep -qxF "# Preset models for the Hugging Face Repo Manager. List version: $LIST_VERSION" "$PRESETS_FILE"; then
            return 0
        fi
        if ! grep -qxF "$(sha256sum "$PRESETS_FILE" | cut -d' ' -f1)" <<< "$OLD_LISTS"; then
            log_info "There's a newer built-in model list. To get it, use --reset-presets. Yours is backed up first"
            return 0
        fi
        log_info "Updating your model list. You hadn't changed it, so nothing is lost"
    fi
    cat > "$PRESETS_FILE" <<'EOF' || log_warn "Could not create $PRESETS_FILE"
# Preset models for the Hugging Face Repo Manager. List version: 2026-12-30-b
#
# [Section]                       starts a group in the menu
# URL | FOLDER | NOTE | GPU       a model. NOTE and GPU (in GB) are optional
# + URL | FOLDER | NOTE           a file that every model in the section needs
#
# FOLDER is inside your models folder. To rename a file, add the new name to the
# end:  Lora/my-lora.safetensors
# Copy the URL from the file's page on Hugging Face. Lines starting with # are ignored.
#
# GPU is a rough guide: the size of the model plus 1.5 GB. Smaller GPUs can often
# still run it, but slower, because part of it has to sit in normal memory.
#
# In Forge Neo, use a .safetensors file if one fits your GPU. Its author doesn't
# recommend .gguf files, but they are the smallest, so they help on small GPUs.

[MOSS-Image, follows JSON layouts and writes text well]
+ https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/vae/flux2-vae.safetensors | VAE | FLUX.2 VAE, 336 MB
+ https://huggingface.co/Comfy-Org/MOSS-Image/resolve/main/text_encoders/qwen3.5_9b_int8_convrot.safetensors | text_encoder | text encoder, 9.7 GB
https://huggingface.co/Comfy-Org/MOSS-Image/resolve/main/diffusion_models/moss_image_sft_bf16.safetensors | Stable-diffusion/Moss | full quality, 10.2 GB | 12
https://huggingface.co/Comfy-Org/MOSS-Image/resolve/main/diffusion_models/moss_image_sft_int8_convrot.safetensors | Stable-diffusion/Moss | int8, 5.4 GB | 8
https://huggingface.co/lvladikov/MOSS-SFT-Distill-4step-LoRA/resolve/main/moss_sft_4step_rank_64_lora_comfyui.safetensors | Lora | fast LoRA. 4 steps, CFG 1, Euler, Normal, shift 5. 595 MB
https://huggingface.co/DeVilDoNia/HaDeS-MOSS-Turbo/resolve/main/HaDeS-MOSS-Turbo-v0.6.safetensors | Lora | fast LoRA, good with text. 4 steps, CFG 1, Euler, Simple, shift 5. 4 MB
https://huggingface.co/Comfy-Org/MOSS-Image/resolve/main/loras/moss_image_edit_lora_rank_64_bf16.safetensors | Lora | LoRA for editing images, 297 MB
https://huggingface.co/Comfy-Org/MOSS-Image/resolve/main/diffusion_models/moss_image_base_bf16.safetensors | Stable-diffusion/Moss | base, for training LoRAs, 10.2 GB | 12

[FLUX.1 dev]
+ https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/vae/ae.safetensors | VAE | Flux VAE, 335 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/clip_l.safetensors | text_encoder | text encoder, 246 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/t5xxl_fp8_e4m3fn.safetensors | text_encoder | text encoder, 4.9 GB
https://huggingface.co/Comfy-Org/Flux-1-Dev/resolve/main/flux1-dev.safetensors | Stable-diffusion/Flux1 | full quality, 23.8 GB | 24
https://huggingface.co/Kijai/flux-fp8/resolve/main/flux1-dev-fp8-e4m3fn.safetensors | Stable-diffusion/Flux1 | fp8, 11.9 GB | 16
https://huggingface.co/city96/FLUX.1-dev-gguf/resolve/main/flux1-dev-Q8_0.gguf | Stable-diffusion/Flux1 | Q8 GGUF, near full quality, 12.7 GB | 16
https://huggingface.co/city96/FLUX.1-dev-gguf/resolve/main/flux1-dev-Q5_K_S.gguf | Stable-diffusion/Flux1 | Q5 GGUF, 8.3 GB | 10
https://huggingface.co/city96/FLUX.1-dev-gguf/resolve/main/flux1-dev-Q4_K_S.gguf | Stable-diffusion/Flux1 | Q4 GGUF, 6.8 GB | 8
https://huggingface.co/city96/FLUX.1-dev-gguf/resolve/main/flux1-dev-Q3_K_S.gguf | Stable-diffusion/Flux1 | Q3 GGUF, visible quality loss, 5.2 GB | 8

[FLUX.1 Krea dev, more natural photos]
+ https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/vae/ae.safetensors | VAE | Flux VAE, 335 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/clip_l.safetensors | text_encoder | text encoder, 246 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/t5xxl_fp8_e4m3fn.safetensors | text_encoder | text encoder, 4.9 GB
https://huggingface.co/shadwosii/flux-krea-fp8/resolve/main/flux1-krea-dev-fp8.safetensors | Stable-diffusion/Flux1 | fp8, 11.9 GB | 16
https://huggingface.co/Comfy-Org/Flux-1-Krea-Dev/resolve/main/split_files/diffusion_models/flux1-krea-dev_fp8_scaled.safetensors | Stable-diffusion/Flux1 | fp8 scaled, the version Forge Neo recommends, 11.9 GB | 16
https://huggingface.co/QuantStack/FLUX.1-Krea-dev-GGUF/resolve/main/flux1-krea-dev-Q8_0.gguf | Stable-diffusion/Flux1 | Q8 GGUF, near full quality, 12.7 GB | 16
https://huggingface.co/QuantStack/FLUX.1-Krea-dev-GGUF/resolve/main/flux1-krea-dev-Q5_K_M.gguf | Stable-diffusion/Flux1 | Q5 GGUF, 8.4 GB | 10
https://huggingface.co/QuantStack/FLUX.1-Krea-dev-GGUF/resolve/main/flux1-krea-dev-Q4_K_M.gguf | Stable-diffusion/Flux1 | Q4 GGUF, 6.9 GB | 8
https://huggingface.co/QuantStack/FLUX.1-Krea-dev-GGUF/resolve/main/flux1-krea-dev-Q3_K_M.gguf | Stable-diffusion/Flux1 | Q3 GGUF, visible quality loss, 5.4 GB | 8

[FLUX.1 schnell, fast in 4 steps]
+ https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/vae/ae.safetensors | VAE | Flux VAE, 335 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/clip_l.safetensors | text_encoder | text encoder, 246 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/t5xxl_fp8_e4m3fn.safetensors | text_encoder | text encoder, 4.9 GB
https://huggingface.co/Kijai/flux-fp8/resolve/main/flux1-schnell-fp8-e4m3fn.safetensors | Stable-diffusion/Flux1 | fp8, 11.9 GB | 16
https://huggingface.co/city96/FLUX.1-schnell-gguf/resolve/main/flux1-schnell-Q8_0.gguf | Stable-diffusion/Flux1 | Q8 GGUF, near full quality, 12.7 GB | 16
https://huggingface.co/city96/FLUX.1-schnell-gguf/resolve/main/flux1-schnell-Q5_K_S.gguf | Stable-diffusion/Flux1 | Q5 GGUF, 8.3 GB | 10
https://huggingface.co/city96/FLUX.1-schnell-gguf/resolve/main/flux1-schnell-Q4_K_S.gguf | Stable-diffusion/Flux1 | Q4 GGUF, 6.8 GB | 8

[FLUX.1 Kontext, edit images with a prompt]
+ https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/vae/ae.safetensors | VAE | Flux VAE, 335 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/clip_l.safetensors | text_encoder | text encoder, 246 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/t5xxl_fp8_e4m3fn.safetensors | text_encoder | text encoder, 4.9 GB
https://huggingface.co/Comfy-Org/Flux-1-Kontext-Dev/resolve/main/split_files/diffusion_models/flux1-dev-kontext_fp8_scaled.safetensors | Stable-diffusion/Flux1 | fp8, 11.9 GB | 16
https://huggingface.co/QuantStack/FLUX.1-Kontext-dev-GGUF/resolve/main/flux1-kontext-dev-Q8_0.gguf | Stable-diffusion/Flux1 | Q8 GGUF, near full quality, 12.7 GB | 16
https://huggingface.co/QuantStack/FLUX.1-Kontext-dev-GGUF/resolve/main/flux1-kontext-dev-Q5_K_M.gguf | Stable-diffusion/Flux1 | Q5 GGUF, 8.4 GB | 10
https://huggingface.co/QuantStack/FLUX.1-Kontext-dev-GGUF/resolve/main/flux1-kontext-dev-Q4_K_M.gguf | Stable-diffusion/Flux1 | Q4 GGUF, 6.9 GB | 8

[FLUX.2 Klein 4B, fast, for small GPUs]
+ https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/vae/flux2-vae.safetensors | VAE | FLUX.2 VAE, 336 MB
+ https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/text_encoders/qwen_3_4b.safetensors | text_encoder | text encoder, 8.0 GB
https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/diffusion_models/flux-2-klein-4b.safetensors | Stable-diffusion/Flux2 | full quality, 7.8 GB | 10
https://huggingface.co/black-forest-labs/FLUX.2-klein-4b-fp8/resolve/main/flux-2-klein-4b-fp8.safetensors | Stable-diffusion/Flux2 | fp8, 4.1 GB | 6
https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/diffusion_models/flux-2-klein-base-4b.safetensors | Stable-diffusion/Flux2 | base, for training LoRAs, 7.8 GB | 10
https://huggingface.co/unsloth/FLUX.2-klein-4B-GGUF/resolve/main/flux-2-klein-4b-Q8_0.gguf | Stable-diffusion/Flux2 | Q8 GGUF, near full quality, 4.3 GB | 6
https://huggingface.co/unsloth/FLUX.2-klein-4B-GGUF/resolve/main/flux-2-klein-4b-Q4_K_M.gguf | Stable-diffusion/Flux2 | Q4 GGUF, 2.6 GB | 6

[FLUX.2 Klein 9B]
+ https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/vae/flux2-vae.safetensors | VAE | FLUX.2 VAE, 336 MB
+ https://huggingface.co/Comfy-Org/Flux-2-Klein-9B/resolve/main/split_files/text_encoders/qwen_3_8b_fp8mixed.safetensors | text_encoder | text encoder, 8.7 GB
https://huggingface.co/black-forest-labs/FLUX.2-klein-9b-fp8/resolve/main/flux-2-klein-9b-fp8.safetensors | Stable-diffusion/Flux2 | fp8, 9.4 GB, accept licence first | 12
https://huggingface.co/unsloth/FLUX.2-klein-9B-GGUF/resolve/main/flux-2-klein-9b-Q8_0.gguf | Stable-diffusion/Flux2 | Q8 GGUF, near full quality, 10.2 GB | 12
https://huggingface.co/unsloth/FLUX.2-klein-9B-GGUF/resolve/main/flux-2-klein-9b-Q5_K_M.gguf | Stable-diffusion/Flux2 | Q5 GGUF, 7.0 GB | 10
https://huggingface.co/unsloth/FLUX.2-klein-9B-GGUF/resolve/main/flux-2-klein-9b-Q4_K_M.gguf | Stable-diffusion/Flux2 | Q4 GGUF, 5.7 GB | 8

[Krea 2]
+ https://huggingface.co/Comfy-Org/Krea-2/resolve/main/vae/qwen_image_vae.safetensors | VAE | Qwen Image VAE, 254 MB
+ https://huggingface.co/Comfy-Org/Krea-2/resolve/main/text_encoders/qwen3vl_4b_int8_convrot.safetensors | text_encoder | text encoder, 4.9 GB
https://huggingface.co/Comfy-Org/Krea-2/resolve/main/diffusion_models/krea2_turbo_int8_convrot.safetensors | Stable-diffusion/Krea2 | int8, 13.5 GB | 16
https://huggingface.co/Comfy-Org/Krea-2/resolve/main/diffusion_models/krea2_turbo_fp8_scaled.safetensors | Stable-diffusion/Krea2 | fp8, 13.1 GB | 16
https://huggingface.co/Comfy-Org/Krea-2/resolve/main/diffusion_models/krea2_raw_fp8_scaled.safetensors | Stable-diffusion/Krea2 | raw, not the turbo version, fp8, 13.1 GB | 16
https://huggingface.co/vantagewithai/Krea-2-Turbo-GGUF/resolve/main/krea2_turbo-Q8_0.gguf | Stable-diffusion/Krea2 | Q8 GGUF, near full quality, 13.7 GB | 16
https://huggingface.co/vantagewithai/Krea-2-Turbo-GGUF/resolve/main/krea2_turbo-Q5_K_M.gguf | Stable-diffusion/Krea2 | Q5 GGUF, 8.9 GB | 10
https://huggingface.co/vantagewithai/Krea-2-Turbo-GGUF/resolve/main/krea2_turbo-Q4_K_M.gguf | Stable-diffusion/Krea2 | Q4 GGUF, 7.5 GB | 10
https://huggingface.co/vantagewithai/Krea-2-Turbo-GGUF/resolve/main/krea2_turbo-Q3_K_M.gguf | Stable-diffusion/Krea2 | Q3 GGUF, visible quality loss, 6.0 GB | 8

[Chroma1-HD, built on FLUX.1 schnell]
+ https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/vae/ae.safetensors | VAE | Flux VAE, 335 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/t5xxl_fp8_e4m3fn.safetensors | text_encoder | text encoder, 4.9 GB
https://huggingface.co/silveroxides/Chroma1-HD-GGUF/resolve/main/Chroma1-HD-Q8_0.gguf | Stable-diffusion/Chroma | Q8 GGUF, near full quality, 9.7 GB | 12
https://huggingface.co/silveroxides/Chroma1-HD-GGUF/resolve/main/Chroma1-HD-Q5_K_M.gguf | Stable-diffusion/Chroma | Q5 GGUF, 6.7 GB | 8
https://huggingface.co/silveroxides/Chroma1-HD-GGUF/resolve/main/Chroma1-HD-Q4_K_M.gguf | Stable-diffusion/Chroma | Q4 GGUF, 5.6 GB | 8

[Z-Image and Z-Image Turbo]
+ https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/vae/ae.safetensors | VAE | Flux VAE, 335 MB
+ https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/text_encoders/qwen_3_4b.safetensors | text_encoder | text encoder, 8.0 GB
https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/diffusion_models/z_image_turbo_bf16.safetensors | Stable-diffusion/ZImage | full quality, 12.3 GB | 16
https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/diffusion_models/z_image_turbo_int8_convrot.safetensors | Stable-diffusion/ZImage | int8, 6.2 GB | 8
https://huggingface.co/Comfy-Org/Z-Image/resolve/main/split_files/diffusion_models/z_image_bf16.safetensors | Stable-diffusion/ZImage | not turbo, slower, full quality, 12.3 GB | 16
https://huggingface.co/Comfy-Org/Z-Image/resolve/main/split_files/diffusion_models/z_image_int8_convrot.safetensors | Stable-diffusion/ZImage | not turbo, slower, int8, 6.2 GB | 8
https://huggingface.co/unsloth/Z-Image-Turbo-GGUF/resolve/main/z-image-turbo-Q8_0.gguf | Stable-diffusion/ZImage | Q8 GGUF, near full quality, 7.2 GB | 10
https://huggingface.co/unsloth/Z-Image-Turbo-GGUF/resolve/main/z-image-turbo-Q4_K_M.gguf | Stable-diffusion/ZImage | Q4 GGUF, 3.9 GB | 6

[Qwen-Image 2.1]
+ https://huggingface.co/Comfy-Org/Qwen-Image-2.1/resolve/main/vae/qwen_image_2.1_vae_bf16.safetensors | VAE | Qwen Image 2.1 VAE, 676 MB
+ https://huggingface.co/Comfy-Org/Qwen-Image-2.1/resolve/main/text_encoders/qwen3vl_8b_int8_convrot.safetensors | text_encoder | text encoder, 9.4 GB
https://huggingface.co/Comfy-Org/Qwen-Image-2.1/resolve/main/diffusion_models/qwen_image_2.1_turbo_bf16.safetensors | Stable-diffusion/Qwen | turbo, full quality, 14.2 GB | 16
https://huggingface.co/Comfy-Org/Qwen-Image-2.1/resolve/main/diffusion_models/qwen_image_2.1_turbo_int8_convrot.safetensors | Stable-diffusion/Qwen | turbo, int8, 7.3 GB | 10
https://huggingface.co/Comfy-Org/Qwen-Image-2.1/resolve/main/diffusion_models/qwen_image_2.1_bf16.safetensors | Stable-diffusion/Qwen | not turbo, slower, full quality, 14.2 GB | 16
https://huggingface.co/Comfy-Org/Qwen-Image-2.1/resolve/main/diffusion_models/qwen_image_2.1_int8_convrot.safetensors | Stable-diffusion/Qwen | not turbo, slower, int8, 7.3 GB | 10

[Qwen-Image 2512 and Qwen-Image-Edit 2511]
+ https://huggingface.co/Comfy-Org/Krea-2/resolve/main/vae/qwen_image_vae.safetensors | VAE | Qwen Image VAE, 254 MB
+ https://huggingface.co/Comfy-Org/Qwen-Image/resolve/main/split_files/text_encoders/qwen_2.5_vl_7b_fp8_scaled.safetensors | text_encoder | text encoder, 9.4 GB
https://huggingface.co/Comfy-Org/Qwen-Image/resolve/main/split_files/diffusion_models/qwen_image_2512_fp8_e4m3fn.safetensors | Stable-diffusion/Qwen | makes images, fp8, 20.4 GB | 24
https://huggingface.co/Comfy-Org/Qwen-Image-Edit/resolve/main/split_files/diffusion_models/qwen_image_edit_2511_int8_convrot.safetensors | Stable-diffusion/Qwen | edits images with a prompt, int8, 20.5 GB | 24

[Anima, anime and illustration]
+ https://huggingface.co/Comfy-Org/Krea-2/resolve/main/vae/qwen_image_vae.safetensors | VAE | Qwen Image VAE, 254 MB
+ https://huggingface.co/circlestone-labs/Anima/resolve/main/split_files/text_encoders/qwen_3_06b_base.safetensors | text_encoder | text encoder, 1.2 GB
https://huggingface.co/circlestone-labs/Anima/resolve/main/split_files/diffusion_models/anima-base-v1.0.safetensors | Stable-diffusion/Anima | base, 4.2 GB | 6
https://huggingface.co/circlestone-labs/Anima/resolve/main/split_files/diffusion_models/anima-aesthetic-v1.1.safetensors | Stable-diffusion/Anima | aesthetic, more polished look, 4.2 GB | 6
https://huggingface.co/circlestone-labs/Anima/resolve/main/split_files/diffusion_models/anima-turbo-v1.2.safetensors | Stable-diffusion/Anima | turbo, fewer steps, 4.2 GB | 6

[Lumina 2, anime]
+ https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/vae/ae.safetensors | VAE | Flux VAE, 335 MB
+ https://huggingface.co/duongve/NetaYume-Lumina-Image-2.0/resolve/main/Text_Encoder/gemma_2_2b_fp16.safetensors | text_encoder | text encoder, 5.2 GB
https://huggingface.co/duongve/NetaYume-Lumina-Image-2.0/resolve/main/Unet/v4/NetaYumev4_unet.safetensors | Stable-diffusion/Lumina | NetaYume v4, 5.2 GB | 8
https://huggingface.co/neta-art/Neta-Lumina/resolve/main/Unet/neta-lumina-v1.0.safetensors | Stable-diffusion/Lumina | Neta Lumina, 5.2 GB | 8

[SDXL and SD 1.5]
https://huggingface.co/SG161222/RealVisXL_V5.0/resolve/main/RealVisXL_V5.0_fp16.safetensors | Stable-diffusion/SDXL | SDXL, realistic photos, 6.9 GB | 8
https://huggingface.co/RunDiffusion/Juggernaut-XL-v9/resolve/main/Juggernaut-XL_v9_RunDiffusionPhoto_v2.safetensors | Stable-diffusion/SDXL | SDXL, all-round photo style, 7.1 GB | 10
https://huggingface.co/stabilityai/stable-diffusion-xl-base-1.0/resolve/main/sd_xl_base_1.0.safetensors | Stable-diffusion/SDXL | the original SDXL, 6.9 GB | 8
https://huggingface.co/Comfy-Org/stable-diffusion-1.5/resolve/main/v1-5-pruned-emaonly-fp16.safetensors | Stable-diffusion/SD15 | the original SD 1.5, 2.1 GB | 6
https://huggingface.co/madebyollin/sdxl-vae-fp16-fix/resolve/main/sdxl_vae.safetensors | VAE | SDXL VAE, fixes black images, 335 MB
https://huggingface.co/stabilityai/sd-vae-ft-mse-original/resolve/main/vae-ft-mse-840000-ema-pruned.safetensors | VAE | SD 1.5 VAE, better colour and faces, 335 MB
https://huggingface.co/xinsir/controlnet-union-sdxl-1.0/resolve/main/diffusion_pytorch_model_promax.safetensors | ControlNet/sdxl-controlnet-union-promax.safetensors | SDXL ControlNet, pose, depth, edges and more, 2.5 GB

[Wan 2.2 video, from text]
+ https://huggingface.co/Comfy-Org/Wan-2.2/resolve/main/split_files/diffusion_models/wan2.2_t2v_low_noise_14B_fp8_scaled.safetensors | Stable-diffusion/Wan | the second half of the model, 14.3 GB
+ https://huggingface.co/Comfy-Org/Wan-2.1/resolve/main/split_files/text_encoders/umt5_xxl_int8_convrot.safetensors | text_encoder | text encoder, 5.7 GB
+ https://huggingface.co/Comfy-Org/Wan-2.1/resolve/main/split_files/vae/wan_2.1_vae.safetensors | VAE | Wan VAE, 254 MB
https://huggingface.co/Comfy-Org/Wan-2.2/resolve/main/split_files/diffusion_models/wan2.2_t2v_high_noise_14B_fp8_scaled.safetensors | Stable-diffusion/Wan | the model, comes in two halves, fp8, 14.3 GB | 16
https://huggingface.co/Comfy-Org/Wan-2.2/resolve/main/split_files/loras/wan2.2_t2v_lightx2v_4steps_lora_v1.1_high_noise.safetensors | Lora | 4 step LoRA, first half, 1.2 GB
https://huggingface.co/Comfy-Org/Wan-2.2/resolve/main/split_files/loras/wan2.2_t2v_lightx2v_4steps_lora_v1.1_low_noise.safetensors | Lora | 4 step LoRA, second half, 1.2 GB

[Wan 2.2 video, from an image]
+ https://huggingface.co/Comfy-Org/Wan-2.2/resolve/main/split_files/diffusion_models/wan2.2_i2v_low_noise_14B_fp8_scaled.safetensors | Stable-diffusion/Wan | the second half of the model, 14.3 GB
+ https://huggingface.co/Comfy-Org/Wan-2.1/resolve/main/split_files/text_encoders/umt5_xxl_int8_convrot.safetensors | text_encoder | text encoder, 5.7 GB
+ https://huggingface.co/Comfy-Org/Wan-2.1/resolve/main/split_files/vae/wan_2.1_vae.safetensors | VAE | Wan VAE, 254 MB
https://huggingface.co/Comfy-Org/Wan-2.2/resolve/main/split_files/diffusion_models/wan2.2_i2v_high_noise_14B_fp8_scaled.safetensors | Stable-diffusion/Wan | the model, comes in two halves, fp8, 14.3 GB | 16
https://huggingface.co/Comfy-Org/Wan-2.2/resolve/main/split_files/loras/wan2.2_i2v_lightx2v_4steps_lora_v1_high_noise.safetensors | Lora | 4 step LoRA, first half, 1.2 GB
https://huggingface.co/Comfy-Org/Wan-2.2/resolve/main/split_files/loras/wan2.2_i2v_lightx2v_4steps_lora_v1_low_noise.safetensors | Lora | 4 step LoRA, second half, 1.2 GB

[Image upscalers]
https://huggingface.co/Kim2091/UltraSharpV2/resolve/main/4x-UltraSharpV2.safetensors | ESRGAN | best all-rounder, slow, 140 MB
https://huggingface.co/Kim2091/UltraSharpV2/resolve/main/4x-UltraSharpV2_Lite.safetensors | ESRGAN | faster UltraSharpV2, 30 MB
https://huggingface.co/Phips/4xNomos2_hq_dat2/resolve/main/4xNomos2_hq_dat2.safetensors | ESRGAN | clean photos, slow, 140 MB
https://huggingface.co/Phips/4xRealWebPhoto_v4_dat2/resolve/main/4xRealWebPhoto_v4_dat2.safetensors | ESRGAN | compressed web photos, slow, 140 MB
https://huggingface.co/Phips/4xNomosWebPhoto_RealPLKSR/resolve/main/4xNomosWebPhoto_RealPLKSR.safetensors | ESRGAN | web photos, fast, 30 MB
https://huggingface.co/Comfy-Org/Real-ESRGAN/resolve/main/RealESRGAN_x4plus.safetensors | ESRGAN | the classic, 67 MB
https://huggingface.co/Kim2091/2x-AnimeSharpV4/resolve/main/2x-AnimeSharpV4_RCAN.safetensors | ESRGAN | anime, 2x, 31 MB
https://huggingface.co/Kim2091/UltraSharp/resolve/main/4x-UltraSharp.pth | ESRGAN | the original UltraSharp, 67 MB
https://huggingface.co/FacehugmanIII/4x_foolhardy_Remacri/resolve/main/4x_foolhardy_Remacri.pth | ESRGAN | soft, natural detail, 67 MB

[PiD, redraws your image at 4K as it finishes]
+ https://huggingface.co/Comfy-Org/PixelDiT/resolve/main/text_encoders/gemma_2_2b_it_elm_fp8_scaled.safetensors | text_encoder | text encoder, 2.6 GB
https://huggingface.co/Comfy-Org/PixelDiT/resolve/main/diffusion_models/pid_1.5_flux1_1024_to_4096_4step_bf16.safetensors | Stable-diffusion/PiD | for FLUX.1, Chroma and Z-Image, 2.8 GB
https://huggingface.co/Comfy-Org/PixelDiT/resolve/main/diffusion_models/pid_1.5_flux2_1024_to_4096_4step_bf16.safetensors | Stable-diffusion/PiD | for FLUX.2 Klein and MOSS-Image, 2.8 GB
https://huggingface.co/Comfy-Org/PixelDiT/resolve/main/diffusion_models/pid_1.5_qwenimage_1024_to_4096_4step_bf16.safetensors | Stable-diffusion/PiD | for Krea 2, Qwen-Image 2512 and Anima, 2.8 GB

[Other text encoders and VAEs]
https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/t5xxl_fp16.safetensors | text_encoder | T5 for FLUX.1, best quality, 9.8 GB
https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/text_encoders/qwen_3_4b_fp4_flux2.safetensors | text_encoder | for FLUX.2 Klein 4B, smaller, for ComfyUI, 3.8 GB
https://huggingface.co/Comfy-Org/Flux-2-Dev/resolve/main/split_files/text_encoders/mistral_3_small_flux2_fp4_mixed.safetensors | text_encoder | for FLUX.2 dev, smaller, for ComfyUI, 12.3 GB
https://huggingface.co/black-forest-labs/FLUX.2-small-decoder/resolve/main/full_encoder_small_decoder.safetensors | VAE/flux2-vae-small-decoder.safetensors | faster VAE for FLUX.2 and MOSS-Image, 250 MB
https://huggingface.co/city96/t5-v1_1-xxl-encoder-gguf/resolve/main/t5-v1_1-xxl-encoder-Q5_K_M.gguf | text_encoder | T5 for FLUX.1, smaller, 3.4 GB

[Face fixing and background removal]
https://huggingface.co/Bingsu/adetailer/resolve/main/face_yolov9c.pt | adetailer | finds faces, for ADetailer, 52 MB
https://huggingface.co/Bingsu/adetailer/resolve/main/hand_yolov9c.pt | adetailer | finds hands, for ADetailer, 52 MB
https://huggingface.co/Comfy-Org/BiRefNet/resolve/main/background_removal/birefnet.safetensors | background_removal | cuts out backgrounds, for ComfyUI, 445 MB

[Extras for FLUX.1]
https://huggingface.co/alimama-creative/FLUX.1-Turbo-Alpha/resolve/main/diffusion_pytorch_model.safetensors | Lora/flux1-turbo-alpha.safetensors | 8 step LoRA for dev, 694 MB
https://huggingface.co/Shakker-Labs/FLUX.1-dev-ControlNet-Union-Pro-2.0/resolve/main/diffusion_pytorch_model.safetensors | ControlNet/flux1-controlnet-union-pro-2.safetensors | pose, depth and edges, for ComfyUI, 4.3 GB

[FLUX.1 Fill, inpainting (for ComfyUI)]
+ https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/vae/ae.safetensors | VAE | Flux VAE, 335 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/clip_l.safetensors | text_encoder | text encoder, 246 MB
+ https://huggingface.co/comfyanonymous/flux_text_encoders/resolve/main/t5xxl_fp8_e4m3fn.safetensors | text_encoder | text encoder, 4.9 GB
https://huggingface.co/Comfy-Org/Flux-1-Dev/resolve/main/split_files/diffusion_models/flux1-fill-dev.safetensors | Stable-diffusion/Flux1 | full quality, 23.8 GB | 24
https://huggingface.co/YarvixPA/FLUX.1-Fill-dev-GGUF/resolve/main/flux1-fill-dev-Q8_0.gguf | Stable-diffusion/Flux1 | Q8 GGUF, near full quality, 12.7 GB | 16
https://huggingface.co/YarvixPA/FLUX.1-Fill-dev-GGUF/resolve/main/flux1-fill-dev-Q5_K_S.gguf | Stable-diffusion/Flux1 | Q5 GGUF, 8.3 GB | 10
https://huggingface.co/YarvixPA/FLUX.1-Fill-dev-GGUF/resolve/main/flux1-fill-dev-Q4_K_S.gguf | Stable-diffusion/Flux1 | Q4 GGUF, 6.8 GB | 8

[FLUX.2 dev, the big one (for ComfyUI)]
+ https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/vae/flux2-vae.safetensors | VAE | FLUX.2 VAE, 336 MB
+ https://huggingface.co/Comfy-Org/Flux-2-Dev/resolve/main/split_files/text_encoders/mistral_3_small_flux2_fp8.safetensors | text_encoder | text encoder, 18.0 GB
https://huggingface.co/Comfy-Org/Flux-2-Dev/resolve/main/split_files/diffusion_models/flux2_dev_fp8mixed.safetensors | Stable-diffusion/Flux2 | fp8, 35.5 GB | 48
https://huggingface.co/Comfy-Org/Flux-2-Dev/resolve/main/split_files/loras/Flux_2-Turbo-LoRA_comfyui.safetensors | Lora | turbo LoRA, fewer steps, 2.8 GB
https://huggingface.co/city96/FLUX.2-dev-gguf/resolve/main/flux2-dev-Q4_K_M.gguf | Stable-diffusion/Flux2 | Q4 GGUF, 20.1 GB | 24
https://huggingface.co/city96/FLUX.2-dev-gguf/resolve/main/flux2-dev-Q2_K.gguf | Stable-diffusion/Flux2 | Q2 GGUF, visible quality loss, 12.9 GB | 16

[FLUX.3 Image Klein, newest (for ComfyUI)]
+ https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/resolve/main/split_files/vae/flux2-vae.safetensors | VAE | FLUX.2 VAE, 336 MB
+ https://huggingface.co/Comfy-Org/Krea-2/resolve/main/text_encoders/qwen3vl_4b_int8_convrot.safetensors | text_encoder | text encoder, 4.9 GB
https://huggingface.co/black-forest-labs/flux-3-image-klein-comfy/resolve/main/diffusion_models/flux3-image-klein-bf16.safetensors | Stable-diffusion/Flux3 | full quality, 11.1 GB, accept licence first | 12
https://huggingface.co/unsloth/flux-3-image-klein-FP8/resolve/main/flux-3-image-klein-FP8.safetensors | Stable-diffusion/Flux3 | fp8, 6.4 GB | 8
https://huggingface.co/black-forest-labs/flux-3-image-klein-comfy/resolve/main/diffusion_models/flux3-image-klein-int8-convrot.safetensors | Stable-diffusion/Flux3 | int8, 5.8 GB, accept licence first | 8
https://huggingface.co/black-forest-labs/flux-3-image-klein-comfy/resolve/main/diffusion_models/flux3-image-klein-base-bf16.safetensors | Stable-diffusion/Flux3 | base, for training LoRAs, 11.1 GB, accept licence first | 12
https://huggingface.co/unsloth/flux-3-image-klein-GGUF/resolve/main/flux-3-image-klein-UD-Q4_K_XL.gguf | Stable-diffusion/Flux3 | Q4 GGUF, 3.9 GB | 6

[SeedVR2, AI photo and video upscaler (for ComfyUI)]
+ https://huggingface.co/Comfy-Org/SeedVR2/resolve/main/vae/ema_vae_fp16.safetensors | VAE | SeedVR2 VAE, 501 MB
https://huggingface.co/Comfy-Org/SeedVR2/resolve/main/diffusion_models/seedvr2_7b_int8_convrot.safetensors | Stable-diffusion/SeedVR2 | 7B int8, best quality, 8.3 GB | 24
https://huggingface.co/Comfy-Org/SeedVR2/resolve/main/diffusion_models/seedvr2_3b_int8_convrot.safetensors | Stable-diffusion/SeedVR2 | 3B int8, 3.5 GB | 12
EOF
}

# ------------------------------------------------------------------------------
# 2. The app (written into the environment folder, then run from there)
# ------------------------------------------------------------------------------

write_app() {
    cat > "$APP" <<'PYEOF' || die "Could not write to $ENV_DIR"
import argparse
import fnmatch
import glob
import json
import logging
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse

os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")

from huggingface_hub import (HfApi, get_hf_file_metadata, hf_hub_download, hf_hub_url,
                             login, snapshot_download)
from huggingface_hub.errors import (EntryNotFoundError, GatedRepoError, HfHubHTTPError,
                                    RepositoryNotFoundError, RevisionNotFoundError)
from huggingface_hub.utils import filter_repo_objects

VERSION = "cc-v01"
SITE = "https://huggingface.co"
PRESETS_FILE = Path(os.environ["HFRM_PRESETS_FILE"])
SETTINGS_FILE = Path(sys.prefix) / "settings.json"
REPO_RE = re.compile(r"[A-Za-z0-9][\w.-]*/[\w.-]+")
MAX_LISTED = 60

# Presets are written with Forge folder names. ComfyUI calls the same things this.
COMFYUI_FOLDERS = {"Stable-diffusion": "diffusion_models", "VAE": "vae", "Lora": "loras",
                   "text_encoder": "text_encoders", "ESRGAN": "upscale_models",
                   "ControlNet": "controlnet", "adetailer": "ultralytics/bbox"}

# Never uploaded: caches, version control, environments and likely secrets.
UPLOAD_IGNORE = [
    ".git/*", "*/.git/*", ".cache/*", "*/.cache/*", "*__pycache__/*", "*.incomplete", "*.part",
    "*.DS_Store", "*_env/*", ".venv/*", "*/.venv/*", "venv/*", "*/venv/*",
    ".env", "*/.env", ".env.*", "*/.env.*", "*.pem", "*id_rsa*", "*id_ed25519*",
]

COLOUR = sys.stdout.isatty() and not os.environ.get("NO_COLOR")


def paint(code):
    return f"\033[{code}m" if COLOUR else ""


R, G, B, C, Y, D, BOLD, N = map(paint, ("0;31", "0;32", "0;34", "0;36", "1;33", "2", "1", "0"))


class HideTokens(logging.Formatter):
    """Makes sure a token can never end up in the log."""

    def format(self, record):
        return re.sub(r"hf_[A-Za-z0-9]{16,}", "hf_(hidden)", super().format(record))


def start_log():
    handler = logging.FileHandler(os.environ["HFRM_LOG_FILE"], encoding="utf-8")
    handler.setFormatter(HideTokens("%(asctime)s %(levelname)s: %(message)s", "%Y-%m-%d %H:%M:%S"))
    for name in ("hf_repo_manager", "huggingface_hub"):  # the library's own warnings too
        logging.getLogger(name).addHandler(handler)
    log.setLevel(logging.INFO)
    log.propagate = False


log = logging.getLogger("hf_repo_manager")


def info(text):
    print(f"{B}ℹ️  {text}{N}", flush=True)
    log.info(text)


def ok(text):
    print(f"{G}✅ {text}{N}", flush=True)
    log.info(text)


def warn(text):
    print(f"{Y}⚠️  {text}{N}", flush=True)
    log.warning(text)


def err(text):
    print(f"{R}❌ {text}{N}", flush=True)
    log.error(text)


class Back(Exception):
    """Return to the menu without doing anything."""


class State:
    models_dir = None
    token = None       # None: use HF_TOKEN or the saved login. False: use no token.
    user = None
    role = None
    comfyui = False    # folder names: ComfyUI or Forge
    gpu = None         # (name, memory in GB) of the biggest NVIDIA GPU
    assume_yes = False
    interactive = sys.stdin.isatty()


# --- Small helpers -----------------------------------------------------------

def ask(prompt, default=""):
    hint = f" [{default}]" if default else ""
    return input(f"{prompt}{hint}: ").strip() or default


def confirm(prompt, default=True):
    if State.assume_yes:
        return True
    if not State.interactive:
        err("Confirmation needed. Add --yes to run this without a terminal.")
        return False
    answer = ask(f"{prompt} [{'Y/n' if default else 'y/N'}]").lower()
    return answer.startswith("y") if answer else default


def size_text(count):
    if count is None:
        return "unknown size"
    for unit in ("B", "KB", "MB", "GB"):
        if count < 1000:
            return f"{count:.0f} {unit}" if unit == "B" else f"{count:.1f} {unit}"
        count /= 1000
    return f"{count:.2f} TB"


def free_space(path):
    path = Path(path).absolute()
    while not path.exists():
        path = path.parent
    return shutil.disk_usage(path).free


def enough_space(path, needed):
    free = free_space(path)
    print(f"   Needs {BOLD}{size_text(needed)}{N}, free {size_text(free)}")
    if needed > free:
        err(f"Not enough disk space. You are short by {size_text(needed - free)}.")
        return False
    return True


def parse_numbers(text, count):
    """'1,3-5' -> [0, 2, 3, 4]. Raises ValueError with a readable message."""
    picked = set()
    for part in re.split(r"[,\s]+", text.strip()):
        if not part:
            continue
        match = re.fullmatch(r"(\d+)(?:-(\d+))?", part)
        if not match:
            raise ValueError(f"'{part}' is not a number or a range")
        first, last = int(match[1]), int(match[2] or match[1])
        if not 1 <= first <= last <= count:
            raise ValueError(f"'{part}' is outside 1 to {count}")
        picked.update(range(first - 1, last))
    if not picked:
        raise ValueError("nothing selected")
    return sorted(picked)


def split_repo(text):
    """Accept OWNER/NAME, datasets/OWNER/NAME or a full URL. Returns (type, id) or None."""
    text = re.sub(r"^(https?://)?(www\.)?(huggingface\.co|hf\.co)/", "", text.strip()).strip("/")
    kind = "model"
    for prefix, name in (("datasets/", "dataset"), ("spaces/", "space")):
        if text.startswith(prefix):
            kind, text = name, text[len(prefix):]
    text = re.split(r"/(?:tree|blob|resolve)/|[?#]", text)[0]
    return (kind, text) if REPO_RE.fullmatch(text) else None


def repo_url(kind, repo):
    return f"{SITE}/{'' if kind == 'model' else kind + 's/'}{repo}"


def explain(error, url="the repo page"):
    log.error("Full details of the next error:", exc_info=error)
    status = getattr(getattr(error, "response", None), "status_code", None)
    if isinstance(error, GatedRepoError):
        err(f"This repo is gated. Accept its licence at {url} and use a token from that account.")
    elif isinstance(error, RepositoryNotFoundError):
        err("Repo not found. Check the name. Private repos look the same without the right token.")
    elif isinstance(error, (EntryNotFoundError, RevisionNotFoundError)):
        err("That file or branch isn't there. It may have been moved or renamed.")
    elif status in (401, 403):
        err(f"Access denied. Check your token has permission for {url}")
    elif status == 429:
        err("Hugging Face is rate limiting you. Wait a few minutes and try again.")
    else:
        err(f"{type(error).__name__}: {str(error).strip().splitlines()[0] if str(error).strip() else 'no details'}")


# --- Settings: models folder and token ----------------------------------------

def load_settings():
    try:
        settings = json.loads(SETTINGS_FILE.read_text())
        return settings if isinstance(settings, dict) else {}
    except (OSError, ValueError):
        return {}


def save_settings():
    try:
        SETTINGS_FILE.write_text(json.dumps({"models_dir": str(State.models_dir),
                                             "comfyui": State.comfyui}))
    except OSError:
        pass


def shared_models_dir():
    """MODELS_DIR is one setting for every script in the repo. HF_MODELS_DIR is just for this one."""
    given = os.environ.get("HF_MODELS_DIR") or os.environ.get("MODELS_DIR")
    if given:
        return given
    # Vast.ai hides variables set in a template from SSH sessions, but the container's
    # first process still has them.
    try:
        for entry in Path("/proc/1/environ").read_bytes().split(b"\0"):
            if entry.startswith(b"MODELS_DIR="):
                return os.fsdecode(entry.partition(b"=")[2]) or None
    except OSError:
        pass
    return None


def default_models_dir():
    saved = load_settings().get("models_dir")
    if saved:
        return saved
    # /workspace/models everywhere, unless this user isn't allowed to write there.
    folder = Path("/workspace/models")
    while not folder.exists():
        folder = folder.parent
    return "/workspace/models" if os.access(folder, os.W_OK) else str(Path.home() / "models")


def find_gpu():
    try:
        output = subprocess.run(["nvidia-smi", "--query-gpu=name,memory.total",
                                 "--format=csv,noheader,nounits"],
                                capture_output=True, text=True, timeout=10, check=True).stdout
        cards = [line.rsplit(",", 1) for line in output.splitlines() if "," in line]
        return max(((name.strip(), round(int(memory) / 1024)) for name, memory in cards),
                   key=lambda card: card[1], default=None)
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


def switch_folders():
    State.comfyui = not State.comfyui
    save_settings()
    ok(f"Presets now use {'ComfyUI' if State.comfyui else 'Forge'} folder names")


def use_models_dir(text):
    path = Path(text).expanduser().absolute()
    try:
        path.mkdir(parents=True, exist_ok=True)
        if not os.access(path, os.W_OK):
            raise PermissionError("you don't have permission to write there")
    except OSError as error:
        err(f"Can't use {path}: {error}")
        return False
    State.models_dir = path
    save_settings()
    return True


def choose_models_dir():
    print(f"\n{C}📂 Where should models go?{N}")
    while not use_models_dir(ask("Models folder", str(State.models_dir or default_models_dir()))):
        pass


def check_token():
    """True: works. False: rejected or missing. None: could not reach Hugging Face."""
    State.user = State.role = None
    try:
        me = HfApi().whoami(token=State.token)
    except HfHubHTTPError as error:
        status = getattr(error.response, "status_code", None)
        return False if status in (401, 403) else None
    except (OSError, ValueError):
        return False if not has_token() else None
    except Exception:
        return None
    State.user = me.get("name")
    State.role = ((me.get("auth") or {}).get("accessToken") or {}).get("role") or "unknown"
    return True


def has_token():
    from huggingface_hub import get_token
    return bool(State.token or (State.token is None and get_token()))


def enter_token():
    from getpass import getpass
    print(f"\n{Y}🔑 Paste a Hugging Face token (it won't show as you type).{N}")
    print(f"{D}   Get one at {SITE}/settings/tokens. Press Enter to skip: public downloads only.{N}")
    for _ in range(3):
        token = getpass("   Token: ").strip()
        if not token:
            break
        State.token = token
        result = check_token()
        if result is False:
            err("Hugging Face rejected that token. Try again, or press Enter to skip.")
            continue
        if result is None:
            warn("Couldn't reach Hugging Face to check it. Using it for this session.")
            return
        ok(f"Signed in as {State.user} ({State.role} token)")
        print(f"{D}   Saving keeps the token on this machine's disk. Best not to on a rented one.{N}")
        if ask("   Save it for next time? [y/N]").lower().startswith("y"):
            try:
                login(token=token, add_to_git_credential=False)
                ok("Saved")
            except Exception as error:
                warn(f"Couldn't save it: {error}")
        return
    State.token = False
    State.user = State.role = None
    warn("No token. Public downloads only.")


def start_token():
    if has_token():
        result = check_token()
        if result:
            return
        if result is None:
            warn("Couldn't reach Hugging Face to check your token. Carrying on with it.")
            return
        source = "HF_TOKEN in your environment" if os.environ.get("HF_TOKEN") else "Your saved token"
        err(f"{source} was rejected. It may be revoked or mistyped.")
    if State.interactive:
        enter_token()
    else:
        State.token = False
        warn("No working token. Public downloads only.")


# --- Presets ------------------------------------------------------------------

def load_presets():
    """Read the presets file into [{"name", "models", "needs"}, ...]."""
    sections = []
    try:
        lines = PRESETS_FILE.read_text(encoding="utf-8").splitlines()
    except OSError as error:
        err(f"Can't read {PRESETS_FILE}: {error}")
        return sections
    for number, line in enumerate(lines, 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            sections.append({"name": line[1:-1].strip(), "models": [], "needs": []})
            continue
        needed = line.startswith("+")
        url, folder, note, gpu = ([part.strip() for part in line.lstrip("+ ").split("|")]
                                  + ["", "", ""])[:4]
        parts = urlparse(url)
        match = re.fullmatch(r"/(?:(datasets|spaces)/)?([^/]+/[^/]+)/(?:resolve|blob)/([^/]+)/(.+)",
                             unquote(parts.path))
        folder_path = Path(folder)
        if parts.hostname not in ("huggingface.co", "hf.co") or not match:
            warn(f"Presets line {number} skipped: not a Hugging Face file link")
            continue
        if not folder or folder_path.is_absolute() or ".." in folder_path.parts:
            warn(f"Presets line {number} skipped: it needs ' | FOLDER' inside the models folder")
            continue
        name = match[4].rsplit("/", 1)[-1]
        if folder_path.suffix and folder_path.suffix == Path(name).suffix:
            folder, name = str(folder_path.parent), folder_path.name  # saved under a new name
        if not sections:
            sections.append({"name": "Models", "models": [], "needs": []})
        sections[-1]["needs" if needed else "models"].append({
            "kind": (match[1] or "models")[:-1], "repo": match[2], "revision": match[3],
            "file": match[4], "folder": folder, "name": name, "note": note,
            "gpu": int(gpu) if gpu.isdigit() else None})
    return [section for section in sections if section["models"]]


def preset_target(preset):
    first, *rest = Path(preset["folder"]).parts
    if State.comfyui:
        first = COMFYUI_FOLDERS.get(first, first)
    return State.models_dir.joinpath(first, *rest, preset["name"])


def fetch_preset(preset):
    """Download to a holding folder and move into place only once complete."""
    holding = State.models_dir / "_partial_downloads"
    work = holding / f"{preset['repo']}--{preset['file']}".replace("/", "--")
    shutil.rmtree(work, ignore_errors=True)  # left over if a run was killed; can't be resumed
    try:
        got = hf_hub_download(preset["repo"], preset["file"], repo_type=preset["kind"],
                              revision=preset["revision"], local_dir=work, token=State.token)
        target = preset_target(preset)
        target.parent.mkdir(parents=True, exist_ok=True)
        os.replace(got, target)
    finally:
        shutil.rmtree(work, ignore_errors=True)
        try:
            holding.rmdir()  # only succeeds when empty
        except OSError:
            pass


def show_models(section, numbered=True):
    for index, preset in enumerate(section["models"], 1):
        if preset_target(preset).exists():
            mark = f"{G}✓ have it{N}"
        elif preset["gpu"] and State.gpu:
            fits = preset["gpu"] <= State.gpu[1]
            mark = f"{G}fits your GPU{N}" if fits else f"{Y}wants {preset['gpu']} GB{N}"
        else:
            mark = f"{D}{preset['gpu']} GB GPU{N}" if preset["gpu"] else ""
        number = f" {G}{index:>2}){N} " if numbered else "   "
        print(f"{number}{preset['name']:<48} {mark}\n      {D}{preset['note'] or preset['folder']}{N}")


def list_presets():
    for section in load_presets():
        print(f"\n{C}{section['name']}{N}")
        show_models(section, numbered=False)
    return True


def pick_from(prompt, count):
    """Numbers chosen by the user, or None to go back."""
    while True:
        text = ask(prompt)
        if not text:
            return None
        if text.lower() in ("a", "all"):
            return list(range(count))
        try:
            return parse_numbers(text, count)
        except ValueError as error:
            err(f"Didn't understand that: {error}")


def choose_presets(sections):
    """Browse the sections and return the files to download."""
    while True:
        print(f"\n{C}--- PRESET MODELS ---{N}")
        if State.gpu:
            print(f"{D}Your GPU: {State.gpu[0]}, {State.gpu[1]} GB{N}")
        for index, section in enumerate(sections, 1):
            print(f" {G}{index:>2}){N} {section['name']}")
        print(f"{D}Edit this list in {PRESETS_FILE}{N}\n")
        picked = pick_from("Pick a section, or Enter to go back", len(sections))
        if picked is None:
            raise Back
        if len(picked) > 1:
            err("One section at a time")
            continue
        section = sections[picked[0]]
        print(f"\n{C}{section['name']}{N}")
        show_models(section)
        print()
        picked = pick_from("Pick some (e.g. 1,3-5), 'a' for all, or Enter to go back",
                           len(section["models"]))
        if picked is None:
            continue
        chosen = [section["models"][index] for index in picked]
        missing = [preset for preset in section["needs"] if not preset_target(preset).exists()]
        if missing:
            print("\nThese also need, and you don't have:")
            for preset in missing:
                print(f"   {preset['name']} {D}({preset['note']}){N}")
            if confirm("Include them?"):
                chosen += missing
        return chosen


def match_presets(sections, names, extras):
    """Find presets by filename for the command line. Wildcards work."""
    chosen = []
    for name in names:
        pattern = name.lower()
        found = [(section, preset) for section in sections for preset in section["models"]
                 if pattern in (preset["name"].lower(), Path(preset["name"]).stem.lower())
                 or fnmatch.fnmatchcase(preset["name"].lower(), pattern)]
        if not found:
            err(f"No preset called '{name}'. Run 'presets' on its own to list them.")
            return None
        for section, preset in found:
            chosen += [preset] + (section["needs"] if extras else [])
    return chosen


def do_presets(names=None, extras=True):
    sections = load_presets()
    if not sections:
        warn(f"No presets found. Add some to {PRESETS_FILE}")
        return False
    chosen = match_presets(sections, names, extras) if names else choose_presets(sections)
    if not chosen:
        return False
    chosen = list({preset_target(preset): preset for preset in chosen}.values())

    print()
    info("Checking files")
    queue, failed, needed, skipped = [], [], 0, 0
    for preset in chosen:
        try:
            url = hf_hub_url(preset["repo"], preset["file"], repo_type=preset["kind"],
                             revision=preset["revision"])
            size = get_hf_file_metadata(url, token=State.token).size
        except Exception as error:
            print(f"   {preset['name']}")
            explain(error, repo_url(preset["kind"], preset["repo"]))
            failed.append(preset["name"])
            continue
        target = preset_target(preset)
        if target.exists() and (size is None or target.stat().st_size == size):
            print(f"   {D}{preset['name']}: already here, skipping{N}")
            skipped += 1
            continue
        if target.exists():
            warn(f"{preset['name']} is a different size to the one online and will be replaced")
        queue.append((preset, size))
        needed += size or 0

    if queue:
        if not enough_space(State.models_dir, needed):
            return False
        if not confirm(f"Download {len(queue)} file(s)?"):
            return False
    done = 0
    for number, (preset, size) in enumerate(queue, 1):
        print(f"\n{C}⬇️  [{number}/{len(queue)}] {preset['name']}{N} {D}({size_text(size)}){N}")
        try:
            log.info("Downloading %s from %s", preset["name"], preset["repo"])
            fetch_preset(preset)
            log.info("Saved %s", preset_target(preset))
            done += 1
        except Exception as error:
            explain(error, repo_url(preset["kind"], preset["repo"]))
            failed.append(preset["name"])
    print(f"\n{BOLD}{done} downloaded, {skipped} already here, {len(failed)} failed{N}")
    for name in failed:
        print(f"   {R}✗ {name}{N}")
    return not failed


# --- Repo download --------------------------------------------------------------

def pick_repo(text=None):
    """Ask for a repo, or search when the text isn't a repo name."""
    while True:
        text = text or ask("Repo (OWNER/NAME or link), or words to search for. Enter to go back")
        if not text:
            raise Back
        found = split_repo(text)
        if found:
            return found
        try:
            results = list(HfApi().list_models(search=text, sort="downloads", limit=15,
                                               token=State.token))
        except Exception as error:
            explain(error)
            results = []
        if not results:
            warn(f"No models found for '{text}'")
        else:
            print()
            for index, model in enumerate(results, 1):
                print(f" {G}{index:>2}){N} {model.id:<60} {D}{model.downloads or 0:,} downloads{N}")
            answer = ask("Pick a number, or Enter to search again")
            if answer:
                try:
                    return "model", results[parse_numbers(answer, len(results))[0]].id
                except ValueError as error:
                    err(f"Didn't understand that: {error}")
        text = None


def do_download(repo_text=None, include=None, folder=None):
    print(f"\n{C}--- DOWNLOAD A REPO ---{N}")
    if repo_text:
        found = split_repo(repo_text)
        if not found:
            err(f"'{repo_text}' doesn't look like OWNER/NAME")
            return False
        kind, repo = found
    else:
        kind, repo = pick_repo()

    info(f"Reading the file list for {repo}")
    try:
        tree = HfApi().list_repo_tree(repo, repo_type=kind, recursive=True, token=State.token)
        files = sorted((item for item in tree if getattr(item, "size", None) is not None
                        and item.path != ".gitattributes"), key=lambda item: item.path)
    except Exception as error:
        explain(error, repo_url(kind, repo))
        return False
    if not files:
        warn("That repo is empty")
        return False

    patterns = include or None
    chosen = list(filter_repo_objects(files, allow_patterns=patterns, key=lambda item: item.path))
    if not repo_text:
        for index, item in enumerate(files[:MAX_LISTED], 1):
            print(f" {G}{index:>3}){N} {item.path:<62} {D}{size_text(item.size):>10}{N}")
        if len(files) > MAX_LISTED:
            print(f"{D}      ...and {len(files) - MAX_LISTED} more. Use a pattern to reach those.{N}")
        print(f"\n{len(files)} files, {size_text(sum(item.size for item in files))} in total")
        print(f"{D}Enter = everything. Or numbers (1,3-5). Or patterns (*.safetensors, *Q4_K_M*).{N}")
        while True:
            text = ask("Which files")
            if not text:
                chosen, patterns = files, None
                break
            if re.fullmatch(r"[\d,\s-]+", text):
                try:
                    chosen = [files[index] for index in parse_numbers(text, len(files))]
                except ValueError as error:
                    err(f"Didn't understand that: {error}")
                    continue
                patterns = [glob.escape(item.path) for item in chosen]
                break
            patterns = [part.strip().strip("'\"") for part in text.split(",") if part.strip()]
            chosen = list(filter_repo_objects(files, allow_patterns=patterns,
                                              key=lambda item: item.path))
            if chosen:
                break
            err("No files match that")
    if not chosen:
        err(f"No files match {', '.join(patterns or [])}")
        return False

    name = repo.split("/")[1]
    if folder is None:
        folder = name if repo_text else ask("Save to (inside the models folder, or a full path)", name)
    target = State.models_dir / Path(folder).expanduser()

    def have(item):
        path = target / item.path
        return path.is_file() and path.stat().st_size == item.size

    needed = sum(item.size for item in chosen if not have(item))
    print(f"\n{BOLD}{len(chosen)} file(s){N} from {repo} to {target}")
    if not enough_space(target, needed) or not confirm("Start?"):
        return False
    try:
        log.info("Downloading %d file(s) from %s to %s", len(chosen), repo, target)
        snapshot_download(repo, repo_type=kind, local_dir=target, token=State.token,
                          allow_patterns=patterns, ignore_patterns=[".gitattributes"])
    except Exception as error:
        explain(error, repo_url(kind, repo))
        info("Run the same download again to carry on. Finished files are kept.")
        return False
    ok(f"Done: {target}")
    return True


# --- Upload ----------------------------------------------------------------------

def do_upload(folder_text=None, repo_text=None, private=None, message=None):
    print(f"\n{C}--- UPLOAD A FOLDER ---{N}")
    if not State.user:
        err("Uploading needs a write token. Set one from the menu, or with HF_TOKEN.")
        return False
    if State.role == "read":
        err(f"Your token is read only. Make a write token at {SITE}/settings/tokens")
        return False

    asking = folder_text is None
    while True:
        text = folder_text or ask("Folder to upload (inside the models folder, or a full path). "
                                  "Enter to go back")
        if not text:
            raise Back
        folder = State.models_dir / Path(text.strip("'\"")).expanduser()
        if not asking and not folder.is_dir():
            folder = Path(text).expanduser().absolute()
        if folder.is_dir():
            break
        err(f"No folder at {folder}")
        if not asking:
            return False

    everything = {path.relative_to(folder).as_posix(): path.stat().st_size
                  for path in folder.rglob("*") if path.is_file()}
    names = list(filter_repo_objects(everything, ignore_patterns=UPLOAD_IGNORE))
    if not names:
        err("There is nothing to upload in that folder")
        return False

    while True:
        text = repo_text or ask("Upload to repo", f"{State.user}/{folder.name}")
        found = split_repo(text if "/" in text else f"{State.user}/{text}")
        if found and found[0] != "space":
            kind, repo = found
            break
        err("Use OWNER/NAME, or datasets/OWNER/NAME for a dataset")
        if repo_text:
            return False

    api = HfApi()
    try:
        is_private, exists = api.repo_info(repo, repo_type=kind, token=State.token).private, True
    except RepositoryNotFoundError:
        exists = False
        if private is None:
            private = not asking or confirm("This is a new repo. Make it private?")
        is_private = private
    except Exception as error:
        explain(error, repo_url(kind, repo))
        return False
    if message is None:
        message = ask("Commit message", "Upload folder") if asking else "Upload folder"

    skipped = sorted(set(everything) - set(names))
    print(f"\n{BOLD}{len(names)} file(s), {size_text(sum(everything[name] for name in names))}{N}"
          f" to {repo_url(kind, repo)}")
    print(f"   {'Existing' if exists else 'New'} repo, "
          + (f"{G}private{N}" if is_private else f"{Y}PUBLIC: anyone can download this{N}"))
    if skipped:
        shown = [name for name in skipped if not re.search(r"(^|/)(\.git|\.cache|__pycache__)/", name)]
        print(f"   {D}Leaving out {len(skipped)} cache, environment or secret file(s)"
              + (f": {', '.join(shown[:5])}{'...' if len(shown) > 5 else ''}" if shown else "") + N)
    if exists:
        print(f"   {D}Files with the same name in the repo will be replaced{N}")
    if not confirm("Upload now?", default=False):
        return False
    try:
        if not exists:
            api.create_repo(repo, repo_type=kind, private=is_private, token=State.token)
        log.info("Uploading %d file(s) from %s to %s", len(names), folder, repo)
        api.upload_folder(repo_id=repo, repo_type=kind, folder_path=folder, token=State.token,
                          commit_message=message, ignore_patterns=UPLOAD_IGNORE)
    except Exception as error:
        explain(error, repo_url(kind, repo))
        info("Run the same upload again to carry on where it stopped.")
        return False
    ok(f"Done: {repo_url(kind, repo)}")
    return True


# --- Menu and command line -------------------------------------------------------

def menu():
    actions = {"1": do_presets, "2": do_download, "3": do_upload,
               "4": choose_models_dir, "5": switch_folders, "6": enter_token}
    while True:
        if COLOUR:
            print("\033[2J\033[H", end="")
        who = f"{State.user} ({State.role} token)" if State.user else (
            "token not checked" if has_token() else "not signed in, public downloads only")
        print(f"""{C}========================================================
   🚀 STOKE'S HUGGING FACE REPO MANAGER ({VERSION})
========================================================{N}
 {BOLD}Models:{N} {State.models_dir} {D}({size_text(free_space(State.models_dir))} free, {'ComfyUI' if State.comfyui else 'Forge'} folders){N}
 {BOLD}User:{N}   {who}
 {BOLD}Log:{N}    {os.environ["HFRM_LOG_FILE"]}
--------------------------------------------------------
 {G}1){N} Download preset models
 {G}2){N} Download a repo, or find one
 {G}3){N} Upload a folder
 {G}4){N} Change models folder
 {G}5){N} Switch to {'Forge' if State.comfyui else 'ComfyUI'} folder names
 {G}6){N} Change token
 {R}q){N} Quit
--------------------------------------------------------""")
        try:
            choice = ask("Selection").lower()
        except (EOFError, KeyboardInterrupt):
            choice = "q"
        if choice == "q":
            print("\nExiting. Stay Creative Trooper!")
            return True
        if choice not in actions:
            continue
        try:
            actions[choice]()
        except Back:
            continue
        except KeyboardInterrupt:
            print()
            warn("Cancelled")
        except EOFError:
            return True
        try:
            input("\nPress Enter to return to the menu...")
        except (EOFError, KeyboardInterrupt):
            pass


def main():
    shared = argparse.ArgumentParser(add_help=False, argument_default=argparse.SUPPRESS)
    shared.add_argument("--dir")
    shared.add_argument("--comfyui", dest="comfyui", action="store_true")
    shared.add_argument("--forge", dest="comfyui", action="store_false")
    shared.add_argument("--yes", "-y", action="store_true")
    parser = argparse.ArgumentParser(prog="hf_repo_manager", parents=[shared], add_help=False)
    commands = parser.add_subparsers(dest="command")
    presets = commands.add_parser("presets", parents=[shared])
    presets.add_argument("names", nargs="*")
    presets.add_argument("--no-extras", action="store_true")
    download = commands.add_parser("download", parents=[shared])
    download.add_argument("repo")
    download.add_argument("--include", action="append", metavar="PATTERN")
    download.add_argument("--to", metavar="FOLDER")
    upload = commands.add_parser("upload", parents=[shared])
    upload.add_argument("folder")
    upload.add_argument("repo")
    upload.add_argument("--public", action="store_true")
    upload.add_argument("--message")
    args = parser.parse_args()

    State.assume_yes = getattr(args, "yes", False)
    if not args.command and not State.interactive:
        err("The menu needs a terminal. See --help for commands you can use in scripts.")
        return False
    State.comfyui = getattr(args, "comfyui", bool(load_settings().get("comfyui")))
    State.gpu = find_gpu()
    given = getattr(args, "dir", None) or shared_models_dir()
    if given or args.command:
        if not use_models_dir(given or default_models_dir()):
            return False
    else:
        choose_models_dir()
    if args.command == "presets" and not args.names:
        return list_presets()
    start_token()

    if args.command == "presets":
        return do_presets(args.names, extras=not args.no_extras)
    if args.command == "download":
        return do_download(args.repo, args.include, args.to)
    if args.command == "upload":
        return do_upload(args.folder, args.repo, not args.public, args.message)
    return menu()


if __name__ == "__main__":
    start_log()
    try:
        sys.exit(0 if main() else 1)
    except (KeyboardInterrupt, EOFError):
        print("\nCancelled")
        sys.exit(130)
    except Exception as error:
        log.error("Crashed", exc_info=error)
        err(f"Something went wrong: {error}\n   Log: {os.environ['HFRM_LOG_FILE']}")
        sys.exit(1)
PYEOF
}

# ------------------------------------------------------------------------------
# 3. Start
# ------------------------------------------------------------------------------

UPDATE=0
REINSTALL=0
RESET_PRESETS=0
ARGS=()
for arg in "$@"; do
    case "$arg" in
        --update)    UPDATE=1 ;;
        --reinstall) REINSTALL=1 ;;
        --reset-presets) RESET_PRESETS=1 ;;
        -h|--help)   sed -n '5,35p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)           ARGS+=("$arg") ;;
    esac
done

start_log
setup_env
write_default_presets
write_app
export HFRM_PRESETS_FILE="$PRESETS_FILE" HFRM_LOG_FILE="$LOG_FILE"
exec "$PY" "$APP" ${ARGS[@]+"${ARGS[@]}"}
