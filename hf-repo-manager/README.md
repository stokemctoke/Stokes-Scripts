# HF Repo Manager

A terminal menu for getting models from Hugging Face and putting your own up there. It is one bash file that sets itself up on first run. Made for Vast.ai and other rented GPUs, and works just as well on a local Linux machine.

## Quick start

You need Linux and Python 3.10 or newer.

```bash
curl -O https://raw.githubusercontent.com/stokemctoke/Stokes-Scripts/master/hf-repo-manager/hf_repo_manager_cc-v01.sh
bash hf_repo_manager_cc-v01.sh
```

It asks where your models should go and for a Hugging Face token, then opens the menu. You can skip the token if you only want public files.

## Features

- **Presets:** over 100 models ready to pick from, covering every model type on Forge Neo's download page, in several sizes, with the ones that fit your GPU marked
- **Nothing forgotten:** pick a model and it offers the text encoders and VAE that model needs
- **Forge or ComfyUI:** files go in the folder names your app expects
- **Repo downloads:** see every file and its size, then take everything, pick by number, or use a pattern such as `*Q4_K_M*`
- **Search:** type a few words instead of a repo name to find models
- **Uploads:** new repos are private unless you say otherwise, and you see what will be uploaded before anything is sent
- **Checks first:** free disk space, gated repos and read-only tokens are caught before a transfer starts
- **Skips what you have:** finished files are not downloaded again

## Your token

Never write your token in the script. It looks for one in this order:

1. The `HF_TOKEN` environment variable
2. A saved Hugging Face login
3. It asks you, without showing it on screen, and offers to save it

Get one at [huggingface.co/settings/tokens](https://huggingface.co/settings/tokens). A read token is enough for downloads. Uploads need a write token. On a rented machine, use a token limited to the repos you need, don't save it, and revoke it when you are done.

## The model list

| Group | Runs in |
|---|---|
| MOSS-Image | Forge Neo, ComfyUI |
| FLUX.1 dev, Krea dev, schnell and Kontext | Forge Neo, ComfyUI |
| FLUX.2 Klein 4B and 9B | Forge Neo, ComfyUI |
| Krea 2, Chroma1-HD, Z-Image | Forge Neo, ComfyUI |
| Qwen-Image 2.1, 2512 and Edit | Forge Neo, ComfyUI |
| Anima, Lumina 2, SDXL, SD 1.5 | Forge Neo, ComfyUI |
| Wan 2.2 video, from text or an image | Forge Neo, ComfyUI |
| Image upscalers, PiD | Forge Neo, ComfyUI |
| FLUX.1 Fill, FLUX.2 dev, FLUX.3 Image Klein | ComfyUI |
| SeedVR2 upscaler | ComfyUI |
| LoRAs, ControlNet, text encoders, VAEs, face fixing, background removal | See the note next to each one |

The original Forge runs FLUX.1 dev, Krea dev, schnell, Chroma1-HD, SDXL and SD 1.5, but not the newer models. Forge Neo is the actively developed fork, and the [Forge Neo script](../forge-neo/) installs it.

In Forge Neo, pick a `.safetensors` file if one fits your GPU. Its author doesn't recommend `.gguf` files, though they help on small GPUs.

Wan 2.2 comes in two halves. Pick the "high noise" file and say yes to the extras, and you get both.

The GPU sizes are a rough guide: the size of the model plus 1.5 GB. A smaller GPU can often still run a model, but slower. Files ending in `.gguf` need the ComfyUI-GGUF add-on in ComfyUI.

Models marked "accept licence first" need a token, and you have to agree to the licence on the model's page. Check each model's licence before you use it commercially. FLUX dev models and UltraSharpV2 are non-commercial, for example.

### Make it your own

The first run creates `hf_repo_manager_presets.conf` next to the script. Edit it in any text editor:

```
[My models]
https://huggingface.co/OWNER/REPO/resolve/main/model.safetensors | Stable-diffusion/Flux1 | my favourite, 12 GB | 16
+ https://huggingface.co/OWNER/REPO/resolve/main/vae.safetensors | VAE | needed by the model above
```

Each line is the link, the folder, a note and the GPU size in GB. Only the link and folder are required. A `+` marks a file that every model in the section needs. Use the Forge folder names. The script changes them if you switch to ComfyUI.

Your list is kept when you move to a newer version of the script. If you have never edited it, new versions update it for you. If you have, run the script with `--reset-presets` to get the latest built-in list. Your old one is backed up first.

## Without the menu

| Command | What it does |
|---|---|
| `... presets` | List the presets |
| `... presets flux1-dev-Q5_K_S` | Download a preset by its filename, plus the files it needs |
| `... presets "4x*"` | Download every preset that matches |
| `... download OWNER/REPO` | Download a whole repo |
| `... download OWNER/REPO --include "*.safetensors"` | Download matching files. Repeat `--include` for more patterns |
| `... upload FOLDER OWNER/REPO` | Upload a folder. A new repo is private unless you add `--public` |

Replace `...` with `bash hf_repo_manager_cc-v01.sh`.

| Option | What it does |
|---|---|
| `--dir PATH` | Models folder to use. The default is `MODELS_DIR` if you set it, then the last one you used, then `/workspace/models`, or `models` in your home folder if you can't write to `/workspace` |
| `--comfyui`, `--forge` | Which folder names to use. It remembers your choice |
| `--yes` | Don't ask for confirmation, for use in startup scripts |
| `--no-extras` | With `presets`, leave out the text encoders and VAE |
| `--to FOLDER` | With `download`, the folder to save in |
| `--message TEXT` | With `upload`, the commit message |
| `--update` | Update the Python packages first |
| `--reinstall` | Rebuild the environment first |
| `--reset-presets` | Back up your preset list and get the latest one |

## Good to know

- If your connection drops, the download carries on by itself. If you cancel it, the file it was on starts again next time, so use `tmux` for big downloads over SSH.
- Uploads leave out `.git`, caches, Python environments, `.env` files and private keys.
- Python environments don't work on exFAT or FAT32 drives. Keep the script on a Linux drive. Your models can still go on the other one.
- If something fails, the full details are in the newest `hf_repo_manager_` file in the `logs` folder next to the script. Your token is never written to it.
- Everything is installed in `hf_repo_manager_env` next to the script. Delete that folder to uninstall.
