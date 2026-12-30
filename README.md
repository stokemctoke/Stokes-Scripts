# Stokes-Scripts
Making life a little easier one script at a time.

Each script lives in its own folder with its own README.

| Script | What it does | Run it |
|---|---|---|
| [YT Grab](yt-grab/) | Local web UI for downloading YouTube videos, Shorts and audio. Installs everything it needs on first run. | `python yt_grab_cc-v01.py` |
| [HF Repo Manager](hf-repo-manager/) | Terminal menu for downloading models and repos from Hugging Face, and uploading folders to it. Built for Vast.ai and local Linux. | `bash hf_repo_manager_cc-v01.sh` |
| [Forge Neo](forge-neo/) | Installs and starts Stable Diffusion WebUI Forge Neo on Vast.ai, RunPod or local Linux. | `bash forge_neo_cc-v01.sh` |

## How things are named

`script_name_cc-v01`: `cc` means it was built with Claude Code, and `v01` is the version. Each folder holds only the latest version. Older ones are in the git history.

Scripts install what they need into a visible `script_name_env` folder next to themselves. Delete that folder to uninstall.

Every run saves a log in a `logs` folder next to the script, named `script_name_date_time.log`. The newest 20 for each script are kept.

## One models folder for everything

HF Repo Manager and Forge Neo both use `/workspace/models`, so models you download with one show up in the other. There is nothing to set up. If you can't write to `/workspace`, they use `models` in your home folder.

To use another folder, such as a Vast.ai volume mounted at `/data`, set `MODELS_DIR` once and every script follows it:

- **On Vast.ai:** add `MODELS_DIR` with the value `/data/models` to the environment variables in your template. The scripts find it over SSH too.
- **Anywhere else:** run `export MODELS_DIR=/data/models` before starting a script.

## Licence

[MIT](LICENSE)
