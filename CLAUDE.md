# House rules for Stokes-Scripts

Scripts that people download one at a time and run with a single command. Follow these rules for every new script, and when changing an old one.

## Files and names

- One folder per script, lowercase with hyphens: `hf-repo-manager/`.
- The script has the same name with underscores, plus the version: `hf_repo_manager_cc-v01.sh`. `cc` means it was built with Claude Code. Small changes and fixes overwrite the same version. Only go up a version (`cc-v02`) for a big change, or when Stoke asks.
- Each folder holds only the latest version. Use `git mv` when the version changes, then update the links and commands in both READMEs, the script's header and its `VERSION`.
- Everything the script needs is in that one file. It must work when downloaded by itself.
- Every script has a `README.md` in its folder and a row in the main `README.md`.

## How scripts behave

- Running it with no options does the whole job: check what is installed, install what is missing, then start. Running it again skips finished steps.
- Python packages go in a visible `script_name_env` folder next to the script, never a hidden one and never the system Python. If the software being installed expects its own name, such as Forge's `venv`, use that.
- Models go in one folder shared by every script. The order is: the script's own option, `MODELS_DIR`, `MODELS_DIR` from `/proc/1/environ` (Vast.ai hides template variables from SSH sessions), `/workspace/models`, then `~/models` if that can't be written to.
- Inside it, use Forge's folder names: `Stable-diffusion` (with a subfolder per family, such as `Flux1`), `Lora`, `VAE`, `text_encoder`, `ControlNet`, `ESRGAN`. Software with its own names, such as ComfyUI, gets pointed at these through its settings file.
- Look for a model in the shared folder, subfolders included, before downloading it. Never delete a model that the script didn't download.
- Fluxxen is separate. It has its own repo and keeps its own models folder.
- Settings that people edit go in their own file next to the script, so a new version doesn't overwrite them. Add that file to `.gitignore`.
- Offer `--help`, `--update` and `--reinstall`. `--reinstall` never deletes models, images or settings.
- Scripts must run as root without `sudo` (Vast.ai) and as a normal user with it (local Linux).

## Logs

- One file per run in a `logs` folder next to the script: `logs/script_name_YYYY-MM-DD_HH-MM-SS.log`. Keep the newest 20 for each script.
- When something fails, show a short, plain message and the path of the log. Full details go in the log.
- Never write tokens or passwords to a log.

## Web pages on rented machines

- On Vast.ai and RunPod, always start with a login. Use a random password made on first run and kept in a file only the owner can read. Pass it through a file, not on the command line.
- On a local computer, listen on `127.0.0.1` only, with no login.
- When the page is ready, print a box with the address, username, password and where they are saved. Print it after the software's own start-up text, so it isn't buried.
- Offer `--show-login` to see them again.

## Security

- No tokens, keys, private repo names or personal paths in any file. Check before every commit.
- Read tokens from the environment first, then a saved login, then ask without showing what is typed.
- Uploads create private repos unless the person asks for public.

## Writing

- UK English, plain words, no em dashes.
- Each script's header has a one-line description, usage examples, the repo link and `SPDX-License-Identifier: MIT`.

## Before committing

- Bash: `shellcheck` gives no warnings. Python: it compiles and runs.
- Every command and option in the README works in the script.
- Say plainly what has not been tested.
