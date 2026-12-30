# YT Grab

A small local UI for downloading YouTube videos, Shorts and audio. It is one Python file that sets itself up on first run.

## Quick start

You need Python 3.11 or newer and about 550 MB of disk space.

```bash
curl -O https://raw.githubusercontent.com/stokemctoke/Stokes-Scripts/master/yt-grab/yt_grab_cc-v01.py
python3 yt_grab_cc-v01.py
```

On Windows, use `python` instead of `python3`.

The first run takes a few minutes while it installs [yt-dlp](https://github.com/yt-dlp/yt-dlp), ffmpeg, Deno and Gradio. After that it opens straight away in your browser. Everything goes into a `yt_grab_env` folder next to the script, and nothing touches your system Python. Delete that folder to uninstall.

On Ubuntu or Debian you may be asked to install `python3-venv` first. The script prints the exact command.

## Features

- Paste several links at once, with progress for each one and a Stop button
- 480p, 720p and 1080p as H.264 MP4, which plays and edits almost anywhere
- 1440p, 4K and best available as VP9 or AV1
- Audio only as MP3 or M4A
- Shorts are handled at their proper vertical resolution
- Optional playlist and channel downloads, off by default
- Optional use of your browser sign-in for age-restricted videos or your own private ones

Files are saved to `Downloads/YouTube` in your home folder unless you change it.

## Options

| Command | What it does |
|---|---|
| `python yt_grab_cc-v01.py` | Set up if needed, then open the UI |
| `python yt_grab_cc-v01.py --update` | Update all packages, then open the UI |
| `python yt_grab_cc-v01.py --reinstall` | Rebuild the environment from scratch |

## Troubleshooting

- **Downloads suddenly fail:** YouTube changes often. yt-dlp is updated weekly by itself, but `--update` forces it now.
- **Asked to sign in or confirm your age:** open More options and pick the browser you are signed in to YouTube with. Firefox is the most reliable. Chrome on Windows usually fails.
- **An editor rejects the file:** use one of the H.264 formats.
- **Anything else:** look at the newest `yt_grab_` file in the `logs` folder next to the script, and include the end of it when you raise an issue.

## Use it responsibly

Only download videos you own, have permission to download, or that are licensed for it. YouTube's terms do not allow downloading without permission from YouTube or the rights holder.
