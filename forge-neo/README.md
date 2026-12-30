# Forge Neo

Installs [Stable Diffusion WebUI Forge Neo](https://github.com/Haoming02/sd-webui-forge-classic) the first time you run it, and starts it every time after that. For Vast.ai, RunPod and local Linux machines with an NVIDIA GPU.

Forge Neo is the actively developed fork of Forge. It runs SD1.5, SDXL, FLUX.1, FLUX.2 Klein, Krea 2, Chroma, Z-Image, Qwen-Image and Wan 2.2.

## Quick start

```bash
curl -O https://raw.githubusercontent.com/stokemctoke/Stokes-Scripts/master/forge-neo/forge_neo_cc-v01.sh
bash forge_neo_cc-v01.sh
```

You need about 20 GB of free disk, plus room for models. Over SSH, run it inside `tmux` so it keeps going if you disconnect.

## What you need

| GPU | Driver |
|---|---|
| RTX 50 series and newer | 580 or newer |
| Older RTX cards | 525 or newer, ideally 580 |

With a driver older than 580, the script installs an older PyTorch that still works with it. On Vast.ai, setting the CUDA version to 13.0 or higher in the search avoids this.

## On a rented machine

- It installs to `/workspace/sd-webui-forge-neo`.
- Open port 7860 in your instance's settings.
- The page is protected with a username and password. They show in the terminal when Forge Neo is ready, and you can see them again with `bash forge_neo_cc-v01.sh --show-login`. To set your own, edit `forge_neo_login.txt` in the `sd-webui-forge-neo` folder, keep the `name:password` format, and restart. Without a login, anyone who finds the port could use your GPU and run code on the machine. The connection itself is not encrypted, so don't reuse a password you care about.

On your own computer it installs next to the script, and only that computer can open it. Use `--remote` to change that.

The [HF Repo Manager](../hf-repo-manager/) uses the same models folder by default, so anything you download with it shows up here.

## Options

| Option | What it does |
|---|---|
| `--show-login` | Show the address, username and password |
| `--no-launch` | Install only |
| `--update` | Get the latest Forge Neo, then start |
| `--reinstall` | Rebuild the Python environment. Keeps models, images and settings |
| `--dir PATH` | Where to install Forge Neo |
| `--models-dir PATH` | Your models folder. The default is `MODELS_DIR` if you set it, then `/workspace/models`, or `models` in your home folder if you can't write to `/workspace` |
| `--port NUMBER` | Port for the web page |
| `--remote`, `--local` | Allow other computers to connect with a login, or don't |
| `-- OPTIONS` | Everything after `--` goes to Forge Neo, such as `-- --api` |

## Extensions

The first run creates `forge_neo_extensions.txt` next to the script. Remove the `#` from the ones you want and run the script again. They all start switched off, so you can check Forge Neo works by itself first. ControlNet is already built in.

## If something goes wrong

- Look in the `logs` folder next to the script for the newest `forge_neo_` file. It has the install and everything Forge Neo printed while it ran.
- Running the script again carries on from the steps that finished.
- If Forge Neo stops with no message, the machine probably ran out of memory.
- Some updates need fresh settings. The script does this for you and keeps your old ones as `.before-update` files.

Python and every package go inside the `sd-webui-forge-neo` folder, in `venv` and `python`. Delete the folder to uninstall. Your own images are in there too, in `output`.
