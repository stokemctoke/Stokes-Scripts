#!/usr/bin/env python3
"""
YT Grab (cc-v01): a small local UI for downloading YouTube videos and Shorts.

    python yt_grab_cc-v01.py              set up if needed, then open the UI
    python yt_grab_cc-v01.py --update     force-update all packages, then open the UI
    python yt_grab_cc-v01.py --reinstall  wipe the environment and build it again

Everything is installed into a private folder (yt_grab_env) next to this
script. Nothing goes into your system Python. Delete that folder to uninstall.

Each run has its own log in the logs folder next to this script.

Only needs Python 3.11 or newer. ffmpeg and Deno (yt-dlp needs a JavaScript
runtime for YouTube) are installed automatically.

https://github.com/stokemctoke/Stokes-Scripts
SPDX-License-Identifier: MIT
"""

import os
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

MIN_PYTHON = (3, 11)  # current yt-dlp releases need this
ENV_DIR = Path(__file__).resolve().parent / "yt_grab_env"
STAMP = ENV_DIR / "last_update.txt"
LOG_FILE = None
UPDATE_EVERY_DAYS = 7  # YouTube changes often, and an old yt-dlp stops working
PACKAGES = ["yt-dlp[default,deno]", "imageio-ffmpeg", "gradio>=6,<7"]
IMPORT_CHECK = "import yt_dlp, yt_dlp_ejs, imageio_ffmpeg, gradio"

IS_WINDOWS = os.name == "nt"
ENV_BIN = ENV_DIR / ("Scripts" if IS_WINDOWS else "bin")
ENV_PYTHON = ENV_BIN / ("python.exe" if IS_WINDOWS else "python")
ENV_DENO = ENV_BIN / ("deno.exe" if IS_WINDOWS else "deno")


# ---------------------------------------------------------------------------
# Part 1: environment setup (standard library only)
# ---------------------------------------------------------------------------

def start_log():
    """One file per run. The app is a second process, so it is told which file to use."""
    global LOG_FILE
    if os.environ.get("YT_GRAB_LOG"):
        LOG_FILE = Path(os.environ["YT_GRAB_LOG"])
        return
    folder = Path(__file__).resolve().parent / "logs"
    try:
        folder.mkdir(exist_ok=True)
        LOG_FILE = folder / time.strftime("yt_grab_%Y-%m-%d_%H-%M-%S.log")
        LOG_FILE.touch()
        for old in sorted(folder.glob("yt_grab_[0-9]*.log"))[:-20]:  # keep the newest 20
            old.unlink()
    except OSError as error:
        LOG_FILE = None
        print(f"[log] No log this time: {error}")
        return
    os.environ["YT_GRAB_LOG"] = str(LOG_FILE)
    write_log("YT Grab cc-v01 started")


def write_log(text):
    if LOG_FILE:
        try:
            with LOG_FILE.open("a", encoding="utf-8") as file:
                file.write(f"{time.strftime('%Y-%m-%d %H:%M:%S')} {text.rstrip()}\n")
        except OSError:
            pass


def say(text):
    print(text)
    write_log(text)


def stop_with(text):
    write_log(text)
    sys.exit(text + (f"\n        Log: {LOG_FILE}" if LOG_FILE else ""))


def inside_env():
    return Path(sys.prefix).resolve() == ENV_DIR.resolve()


def env_is_ready():
    if not ENV_PYTHON.exists() or not ENV_DENO.exists():
        return False
    result = subprocess.run([str(ENV_PYTHON), "-c", IMPORT_CHECK], capture_output=True)
    return result.returncode == 0


def update_is_due():
    try:
        return time.time() - float(STAMP.read_text()) > UPDATE_EVERY_DAYS * 86400
    except (OSError, ValueError):
        return True


def pip_install(packages):
    command = [str(ENV_PYTHON), "-m", "pip", "install", "--upgrade",
               "--disable-pip-version-check", *packages]
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               text=True, encoding="utf-8", errors="replace")
    for line in process.stdout:
        say(line.rstrip())
    return process.wait() == 0


def build_env():
    say(f"[setup] Creating environment in {ENV_DIR}")
    shutil.rmtree(ENV_DIR, ignore_errors=True)
    result = subprocess.run([sys.executable, "-m", "venv", str(ENV_DIR)])
    if result.returncode != 0:
        shutil.rmtree(ENV_DIR, ignore_errors=True)
        version = f"{sys.version_info.major}.{sys.version_info.minor}"
        stop_with("[setup] Could not create a virtual environment.\n"
                  "        On Ubuntu/Debian, run this and try again:\n"
                  f"        sudo apt install python{version}-venv")
    say("[setup] Installing packages (first run only, takes a few minutes)")
    if not pip_install(PACKAGES) or not env_is_ready():
        stop_with("[setup] Install failed. Check the messages above and your "
                  "internet connection, then run the script again.")
    STAMP.write_text(str(time.time()))


def bootstrap():
    if sys.version_info < MIN_PYTHON:
        sys.exit(f"Python {MIN_PYTHON[0]}.{MIN_PYTHON[1]} or newer is needed. "
                 f"This is {sys.version.split()[0]}.")

    if "--reinstall" in sys.argv or not env_is_ready():
        build_env()
    elif "--update" in sys.argv or update_is_due():
        say("[setup] Environment found. Checking for updates")
        # A routine check only touches the parts YouTube changes can break.
        packages = PACKAGES if "--update" in sys.argv else PACKAGES[:1]
        if pip_install(packages):
            STAMP.write_text(str(time.time()))
        else:
            say("[setup] Update failed, carrying on with the installed version")
    else:
        say("[setup] Environment found, nothing to install")

    try:
        sys.exit(subprocess.run([str(ENV_PYTHON), str(Path(__file__).resolve())]).returncode)
    except KeyboardInterrupt:
        sys.exit(0)


# ---------------------------------------------------------------------------
# Part 2: downloading
# ---------------------------------------------------------------------------

# "res" in yt-dlp is the SMALLER side of the frame, so 1080p means 1920x1080
# for normal videos and 1080x1920 for Shorts. A height filter would get
# Shorts wrong. YouTube only offers H.264 up to 1080p.
QUALITIES = {
    "1080p MP4 (H.264, plays and edits anywhere)": {"sort": ["vcodec:h264", "res:1080"]},
    "720p MP4 (H.264)": {"sort": ["vcodec:h264", "res:720"]},
    "480p MP4 (H.264)": {"sort": ["vcodec:h264", "res:480"]},
    "Best available (VP9/AV1, some editors dislike it)": {"sort": ["res"]},
    "4K max (VP9/AV1)": {"sort": ["res:2160"]},
    "1440p max (VP9/AV1)": {"sort": ["res:1440"]},
    "Audio only, MP3": {"audio": "mp3"},
    "Audio only, M4A (no re-encode)": {"audio": "m4a"},
}
BROWSERS = ["None", "firefox", "chrome", "chromium", "brave", "edge", "opera", "vivaldi", "safari"]
YOUTUBE_HOSTS = {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
                 "youtu.be", "www.youtu.be", "youtube-nocookie.com", "www.youtube-nocookie.com"}

run_lock = threading.Lock()
stop_event = threading.Event()


def parse_links(text):
    """Return ([(url, is_single, has_list)], [bad entries])."""
    from urllib.parse import parse_qs, urlparse

    good, bad, seen = [], [], set()
    for raw in re.split(r"[\s,]+", text or ""):
        if not raw or raw in seen:
            continue
        seen.add(raw)
        url = raw if "://" in raw else "https://" + raw
        try:
            parts = urlparse(url)
            host = (parts.hostname or "").lower()
        except ValueError:
            host = ""
        if host not in YOUTUBE_HOSTS or parts.scheme not in ("http", "https"):
            bad.append(raw)
            continue
        query = parse_qs(parts.query)
        if host.endswith("youtu.be"):
            is_single = len(parts.path) > 1
        else:
            is_single = "v" in query or bool(
                re.match(r"/(shorts|live|embed|v|clip)/[^/]+", parts.path))
        good.append((url, is_single, "list" in query))
    return good, bad


def find_ffmpeg():
    system = shutil.which("ffmpeg")
    if system:
        return system
    import imageio_ffmpeg
    return imageio_ffmpeg.get_ffmpeg_exe()


def build_options(job, quality, folder, browser, log):
    from yt_dlp.utils import DownloadCancelled

    class Logger:
        def debug(self, message):
            write_log(message)  # only in the log file, it's too much for the page

        info = debug

        def warning(self, message):
            write_log(f"WARNING: {message}")
            log.append(f"WARNING: {message}")

        def error(self, message):
            write_log(message)
            job["errors"] += 1
            log.append(message)

    def on_progress(data):
        if stop_event.is_set():
            raise DownloadCancelled("Stopped")
        info = data.get("info_dict") or {}
        job["title"] = info.get("title") or job["title"]
        if data["status"] == "downloading":
            total = data.get("total_bytes") or data.get("total_bytes_estimate")
            done = data.get("downloaded_bytes") or 0
            job["percent"] = min(100, 100 * done / total) if total else 0
            kind = "audio" if info.get("vcodec") == "none" else "video"
            position = ""
            if info.get("playlist_index") and info.get("n_entries"):
                position = f"{info['playlist_index']} of {info['n_entries']}, "
            speed = data.get("speed")
            job["status"] = f"{position}{kind}" + (f", {speed / 1e6:.1f} MB/s" if speed else "")

    def on_postprocess(data):
        if data["status"] == "started" and data["postprocessor"] in ("Merger", "ExtractAudio"):
            job["percent"] = 100
            job["status"] = "Merging" if data["postprocessor"] == "Merger" else "Converting"

    preset = QUALITIES[quality]
    audio = preset.get("audio")
    # The size is in the name so a second download at another quality isn't
    # mistaken for one you already have.
    name = "%(title).150B [%(id)s]" + ("" if audio else " %(resolution)s") + ".%(ext)s"
    if job["is_list"]:
        name = "%(playlist_title,playlist_id|Playlist).100B/%(playlist_index)03d " + name

    options = {
        "paths": {"home": str(folder)},
        "outtmpl": {"default": name},
        "noplaylist": not job["is_list"],
        "ignoreerrors": "only_download" if job["is_list"] else False,
        "ffmpeg_location": find_ffmpeg(),
        "js_runtimes": {"deno": {"path": str(ENV_DENO)}},
        "concurrent_fragment_downloads": 4,
        "retries": 5,
        "noprogress": True,
        "logger": Logger(),
        "progress_hooks": [on_progress],
        "postprocessor_hooks": [on_postprocess],
        "post_hooks": [job["files"].append],
    }
    if audio:
        options["format"] = "ba[ext=m4a]/ba/b" if audio == "m4a" else "ba/b"
        options["final_ext"] = audio
        options["postprocessors"] = [{"key": "FFmpegExtractAudio",
                                      "preferredcodec": audio, "preferredquality": "0"}]
    else:
        options["format"] = "bv*+ba[ext=m4a]/bv*+ba/b"
        options["format_sort"] = preset["sort"]
        options["merge_output_format"] = "mp4"
    if browser and browser != "None":
        options["cookiesfrombrowser"] = (browser,)
    return options


def run_jobs(jobs, quality, folder, browser, log):
    import yt_dlp
    from yt_dlp.utils import DownloadCancelled, remove_terminal_sequences

    for job in jobs:
        if stop_event.is_set():
            job.update(state="stopped", status="Stopped")
            continue
        job.update(state="running", status="Fetching details")
        write_log(f"Starting {job['url']} as {quality}")
        try:
            with yt_dlp.YoutubeDL(build_options(job, quality, folder, browser, log)) as ydl:
                ydl.download([job["url"]])
            count, failed = len(job["files"]), job["errors"]
            if count == 0:
                job.update(state="failed", status="Nothing was downloaded, see the log")
            else:
                status = Path(job["files"][0]).name if not job["is_list"] else f"{count} saved"
                if failed:
                    status += f", {failed} failed (see the log)"
                job.update(state="done", percent=100, status=status)
                write_log(f"Finished: {status}")
        except DownloadCancelled:
            job.update(state="stopped", status="Stopped")
        except Exception as error:  # show it in the UI and carry on with the queue
            message = remove_terminal_sequences(str(error)).removeprefix("ERROR: ")
            job.update(state="failed", status=message)
            write_log(f"Failed: {message}")
            if not job["errors"]:
                log.append(f"ERROR: {message}")
    log[:] = [remove_terminal_sequences(line) for line in log]


# ---------------------------------------------------------------------------
# Part 3: the UI
# ---------------------------------------------------------------------------

CSS = """
.gradio-container { max-width: 860px !important; margin: 0 auto !important; }
.job { padding: 12px 14px; margin-bottom: 8px; border-radius: 8px;
       background: var(--background-fill-secondary); border: 1px solid var(--border-color-primary); }
.job-title { font-weight: 600; overflow-wrap: anywhere; }
.job-status { font-size: 0.88em; color: var(--body-text-color-subdued); overflow-wrap: anywhere; }
.job-track { height: 6px; margin: 8px 0 6px; border-radius: 3px; overflow: hidden;
             background: var(--border-color-primary); }
.job-fill { height: 100%; background: #14b8a6; }
.job.failed .job-fill { background: #ef4444; }
.job.failed .job-status { color: #ef4444; }
.job.stopped .job-fill { background: #a3a3a3; }
"""


def render(jobs, note=""):
    from html import escape

    parts = [f"<p>{escape(note)}</p>"] if note else []
    for job in jobs:
        percent = "" if job["state"] != "running" else f"{job['percent']:.0f}% "
        parts.append(
            f'<div class="job {job["state"]}"><div class="job-title">{escape(job["title"])}</div>'
            f'<div class="job-track"><div class="job-fill" style="width:{job["percent"]:.0f}%"></div></div>'
            f'<div class="job-status">{percent}{escape(job["status"])}</div></div>')
    return "".join(parts)


def open_folder(folder):
    import gradio as gr

    path = Path(folder).expanduser()
    try:
        path.mkdir(parents=True, exist_ok=True)
        if IS_WINDOWS:
            os.startfile(path)
        else:
            opener = "open" if sys.platform == "darwin" else "xdg-open"
            subprocess.Popen([opener, str(path)],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError as error:
        gr.Warning(f"Could not open {path}: {error}")


def download(links, quality, folder, whole_list, browser):
    """Generator: starts the worker and streams progress to the page."""
    import gradio as gr

    def view(html, log=(), busy=False):
        return (html, "\n".join(log),
                gr.update(interactive=not busy), gr.update(interactive=busy))

    found, bad = parse_links(links)
    notes = []
    if bad:
        notes.append("Skipped, not a YouTube link: " + ", ".join(bad))
    jobs = []
    for url, is_single, has_list in found:
        if not is_single and not whole_list:
            notes.append(f"Skipped {url}: that is a playlist or channel. "
                         "Tick the playlist box to download all of it.")
            continue
        jobs.append({"url": url, "title": url, "state": "queued", "status": "Queued",
                     "percent": 0, "files": [], "errors": 0,
                     "is_list": whole_list and (has_list or not is_single)})
    note = " | ".join(notes)
    if not jobs:
        yield view(render([], note or "Paste at least one YouTube link first."))
        return

    target = Path((folder or "").strip() or DEFAULT_FOLDER).expanduser().resolve()
    try:
        target.mkdir(parents=True, exist_ok=True)
    except OSError as error:
        yield view(render([], f"Can't use that folder: {error}"))
        return

    if not run_lock.acquire(blocking=False):
        yield view(render([], "A download is already running in another tab."))
        return
    stop_event.clear()
    log = []

    def work():
        try:
            run_jobs(jobs, quality, target, browser, log)
        finally:
            run_lock.release()

    worker = threading.Thread(target=work, daemon=True)
    worker.start()
    while worker.is_alive():
        yield view(render(jobs, note), log, busy=True)
        worker.join(0.4)
    yield view(render(jobs, note), log)


def stop():
    import gradio as gr

    stop_event.set()
    gr.Info("Stopping")


DEFAULT_FOLDER = Path.home() / "Downloads" / "YouTube"


def launch_ui():
    os.environ.setdefault("GRADIO_ANALYTICS_ENABLED", "False")
    import gradio as gr
    from yt_dlp.version import __version__ as yt_dlp_version

    with gr.Blocks(title="YT Grab") as app:
        gr.Markdown("# YT Grab\nPaste YouTube video or Shorts links, one per line.")
        links = gr.Textbox(label="Links", lines=4, autofocus=True,
                           placeholder="https://www.youtube.com/watch?v=...\n"
                                       "https://www.youtube.com/shorts/...")
        quality = gr.Dropdown(list(QUALITIES), value=next(iter(QUALITIES)), label="Format")
        with gr.Row(equal_height=True):
            folder = gr.Textbox(label="Save to", value=str(DEFAULT_FOLDER), scale=4)
            open_button = gr.Button("Open folder", scale=1)
        with gr.Accordion("More options", open=False):
            whole_list = gr.Checkbox(label="Download whole playlists and channels",
                                     info="Off: a link with a playlist attached only gets the one video.")
            browser = gr.Dropdown(BROWSERS, value="None", label="Use my sign-in from",
                                  info="For age-restricted videos or your own private ones. "
                                       "Firefox is the most reliable, Chrome on Windows usually fails.")
        with gr.Row():
            start_button = gr.Button("Download", variant="primary", scale=3)
            stop_button = gr.Button("Stop", variant="stop", interactive=False, scale=1)
        progress = gr.HTML()
        with gr.Accordion("Log", open=False):
            log_box = gr.Textbox(show_label=False, lines=6, interactive=False)
        gr.Markdown(f"<small>yt-dlp {yt_dlp_version}. Full log: `{LOG_FILE}`</small>")

        start_button.click(download, [links, quality, folder, whole_list, browser],
                           [progress, log_box, start_button, stop_button],
                           show_progress="hidden")
        stop_button.click(stop)
        open_button.click(open_folder, folder)

    print("[ui] Starting. Press Ctrl+C here to quit.")
    app.launch(server_name="127.0.0.1", inbrowser=True, css=CSS,
               theme=gr.themes.Soft(primary_hue="teal", neutral_hue="zinc"))


if __name__ == "__main__":
    start_log()
    if inside_env():
        launch_ui()
    else:
        bootstrap()
