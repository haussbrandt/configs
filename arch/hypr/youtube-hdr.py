"""
Notify on HDR YouTube media in Chrome and hand it off to mpv on request.
A workaround script for watching HDR YouTube until Hyprland fixes it.
"""

import fcntl
import json
import os
import re
import select
import socket
import sqlite3
import subprocess as sp
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPException
from pathlib import Path
from urllib.parse import urljoin
from urllib.request import Request, urlopen

HISTORY = Path.home() / ".config/google-chrome/Default/History"
PREFIX = "https://www.youtube.com/watch?v="
RUNTIME = Path(os.environ["XDG_RUNTIME_DIR"])
FORMAT = "{{playerInstance}}\t{{mpris:trackid}}\t{{title}}"


def output(*args, timeout=5):
    return sp.check_output(args, text=True, timeout=timeout, stderr=sp.DEVNULL).strip()


def notify(message, body=""):
    sp.run(
        ["notify-send", "-a", "YouTube HDR", "-t", "8000", "--", message, body],
        check=False,
    )


def current():
    try:
        fields = output("playerctl", "-p", "chromium", "metadata", "-f", FORMAT).split(
            "\t", 2
        )
        return tuple(fields) if len(fields) == 3 else None
    except sp.SubprocessError:
        return None


def normalize(title):
    # Chrome's history collapses whitespace that survives in media metadata.
    return " ".join(title.split())


def video_url(title):
    # Chrome holds an exclusive lock. Open a fresh, read-only snapshot each time.
    db = sqlite3.connect(HISTORY.as_uri() + "?mode=ro&immutable=1", uri=True)
    try:
        title = normalize(title)
        db.create_function("normalized", 1, lambda s: normalize(s or ""))
        rows = db.execute(
            "SELECT DISTINCT substr(url, ?, 11) FROM urls "
            "WHERE url GLOB 'https://www.youtube.com/watch[?]v=*' "
            "AND normalized(title) IN (?, ?) LIMIT 2",
            (len(PREFIX) + 1, title, title + " - YouTube"),
        ).fetchall()
    finally:
        db.close()
    if len(rows) == 1 and re.fullmatch(r"[a-zA-Z0-9_-]{11}", rows[0][0]):
        return PREFIX + rows[0][0]


def readable(fmt):
    """Check media access, including the first segment behind an HLS playlist."""
    url = fmt["url"]
    headers = {"User-Agent": fmt.get("http_headers", {}).get("User-Agent", "")}
    try:
        if fmt["protocol"].startswith("m3u8"):
            with urlopen(Request(url, headers=headers), timeout=4) as response:
                segment = next(
                    line.strip()
                    for line in response
                    if line.strip() and not line.startswith(b"#")
                )
                url = urljoin(response.url, segment.decode())
        if not url.startswith("https://"):
            return False
        with urlopen(
            Request(url, headers={**headers, "Range": "bytes=0-511"}), timeout=4
        ) as response:
            return bool(response.read(512))
    except (OSError, ValueError, StopIteration, HTTPException):
        return False


def resolve(url):
    data = json.loads(
        output(
            "yt-dlp",
            "--ignore-config",
            "--no-playlist",
            "--skip-download",
            "-J",
            url,
            timeout=30,
        )
    )
    if data.get("is_live"):
        return []
    # yt-dlp lists formats in order of increasing preference. Keep one pair
    # per delivery method, preferring the highest resolution, then direct HTTPS.
    formats = list(reversed(data["formats"]))
    pairs = []
    for protocol in ("https", "m3u8_native"):
        candidates = [f for f in formats if f.get("protocol") == protocol]
        video = next(
            (
                f
                for f in candidates
                if f.get("vcodec") != "none"
                and (f.get("dynamic_range") or "").startswith("HDR")
                and 0 < (f.get("height") or 0) <= 2160
            ),
            None,
        )
        audio = next(
            (
                f
                for f in candidates
                if f.get("vcodec") == "none" and f.get("acodec") != "none"
            ),
            None,
        )
        if video and audio:
            pairs.append((video, audio))
    if not pairs:
        return []
    pairs.sort(key=lambda pair: pair[0]["height"], reverse=True)
    # A listed format may return 403. Validate the first choice before
    # notifying. Keep the alternate for a later failure without another lookup.
    with ThreadPoolExecutor(max_workers=2) as pool:
        while pairs and not all(list(pool.map(readable, pairs[0]))):
            pairs.pop(0)
    if not pairs:
        raise OSError("No playable HDR stream")
    return [
        {
            "height": video["height"],
            "fps": video.get("fps"),
            "dynamic_range": video["dynamic_range"],
            "hls": video["protocol"].startswith("m3u8"),
            "video": video["url"],
            "audio": audio["url"],
            "agent": video.get("http_headers", {}).get("User-Agent", ""),
        }
        for video, audio in pairs
    ]


def hdr_stream(url, *, refresh=False):
    # Keep one private, short-lived entry. Share in-flight lookups with the shortcut.
    with (RUNTIME / "youtube-hdr-stream.json").open("a+") as cache:
        os.fchmod(cache.fileno(), 0o600)
        fcntl.flock(cache, fcntl.LOCK_EX)
        cache.seek(0)
        try:
            item = json.load(cache)
            if (
                not refresh
                and isinstance(item, dict)
                and item.get("version") == 2
                and item["url"] == url
                and isinstance(item["stream"], list)
                and time.time() < item["expires"]
            ):
                return item["stream"]
        except (ValueError, KeyError):
            pass
        stream = resolve(url)
        cache.seek(0)
        cache.truncate()
        json.dump(
            {"version": 2, "url": url, "expires": time.time() + 900, "stream": stream},
            cache,
        )
        return stream


def play_stream(stream, position, title, on_ready):
    # Use a private socket so signed URLs never appear in ps or the shell.
    client, child = socket.socketpair()
    with client, child:
        args = [
            "mpv",
            "--idle=once",
            "--pause",
            "--no-ytdl",
            "--hwdec=vaapi",
            "--no-terminal",
            "--fs",
            "--fs-screen-name=DP-1",
            "--no-resume-playback",
            "--no-save-position-on-quit",
            "--no-input-terminal",
            "--input-ipc-client=fd://" + str(child.fileno()),
            "--start=" + str(position),
            "--force-media-title=" + title,
        ]
        if stream["hls"]:
            args.extend(
                [
                    "--cache-secs=8",
                    "--demuxer-max-bytes=32MiB",
                    "--demuxer-lavf-o=http_seekable=0,max_reload=1,seg_max_retry=0",
                ]
            )
        if stream["agent"]:
            args.append("--user-agent=" + stream["agent"])
        with sp.Popen(args, pass_fds=(child.fileno(),)) as proc:
            child.close()
            try:

                def send(*args):
                    client.sendall((json.dumps({"command": args}) + "\n").encode())

                client.settimeout(20)
                send(
                    "loadfile",
                    stream["video"],
                    "replace",
                    -1,
                    {"audio-files-append": stream["audio"]},
                )
                with client.makefile("rb") as events:
                    for line in events:
                        msg = json.loads(line)
                        if msg.get("event") == "playback-restart":
                            # mpv may start a silent video when only the audio URL failed.
                            send("get_property", "track-list")
                            for reply in events:
                                info = json.loads(reply)
                                if "error" in info:
                                    selected = {
                                        t["type"]
                                        for t in info.get("data") or []
                                        if t.get("selected")
                                    }
                                    if not {"audio", "video"} <= selected:
                                        raise OSError("Missing audio or video")
                                    break
                                if info.get("event") in ("shutdown", "end-file"):
                                    return
                            else:
                                raise OSError("Lost mpv connection")
                            if not on_ready():
                                return
                            # First frame is ready. Let the panel finish its HDR mode switch.
                            try:
                                proc.wait(timeout=2.8)
                            except sp.TimeoutExpired:
                                send("set_property", "pause", False)
                                client.settimeout(None)
                                for update in events:
                                    event = json.loads(update)
                                    if (
                                        event.get("event") == "end-file"
                                        and event.get("reason") == "error"
                                    ):
                                        raise RuntimeError("Playback interrupted")
                                    if event.get("event") == "shutdown":
                                        break
                                proc.wait()
                            return
                        if (
                            msg.get("event") == "end-file"
                            and msg.get("reason") != "error"
                        ):
                            return
                        if (
                            msg.get("error", "success") != "success"
                            or msg.get("event") == "end-file"
                        ):
                            raise OSError("Could not open stream")
                    raise OSError("mpv closed before playback")
            finally:
                if proc.poll() is None:
                    proc.terminate()


def inspect(track, play=False):
    player, _, title = track
    url = None
    # History may not have been committed when the MPRIS event arrives.
    for delay in (0, 0.35, 0.65, *([1] * 10), 2, 2):
        time.sleep(delay)
        if current() != track:
            return
        try:
            url = video_url(title)
        except sqlite3.Error:
            continue
        if url:
            break
    if not url:
        if play:
            notify(
                "Couldn't identify a unique YouTube video",
                "Start playback in Chrome and try again.",
            )
        return
    for attempt in range(2):
        try:
            streams = hdr_stream(url)
            break
        except (sp.SubprocessError, ValueError, KeyError, OSError):
            if current() != track:
                return
            if attempt:
                notify("Could not check HDR availability", "Chrome was left unchanged.")
                return
    if current() != track:
        return
    if not streams:
        if play:
            notify("No HDR stream found", "Continue watching in Chrome.")
        return
    if not play:
        stream = streams[0]
        resolution = "4K" if stream["height"] == 2160 else f"{stream['height']}p"
        fps = f" · {stream['fps']:g} fps" if stream.get("fps") else ""
        notify(
            f"{stream['dynamic_range']} available · {resolution}{fps}",
            "Super + Alt + H to watch in mpv",
        )
        return

    control = ["playerctl", "-p", player]
    paused_by_us = False

    def on_ready():
        nonlocal paused_by_us
        if current() != track:
            return False
        if output(*control, "status") == "Playing":
            output(*control, "pause")
            paused_by_us = True
        return True

    # A playlist may be available even when a later segment is inaccessible.
    # Retry a failed startup with fresh URLs, never a user-initiated quit.
    for attempt in range(2):
        if attempt:
            try:
                streams = hdr_stream(url, refresh=True)
            except (sp.SubprocessError, ValueError, KeyError, OSError):
                break
        for stream in streams:
            if current() != track:
                return
            position = float(output(*control, "position"))
            try:
                play_stream(stream, position, title, on_ready)
                return
            except (sp.SubprocessError, OSError, ValueError, RuntimeError):
                if paused_by_us:
                    break
        if paused_by_us:
            break
    if paused_by_us and current() == track:
        sp.run([*control, "play"], check=False)
    notify(
        "HDR playback unavailable",
        "YouTube couldn't open the streams. Try again in Chrome.",
    )
    cache_path = RUNTIME / "youtube-hdr-stream.json"
    with cache_path.open("a+") as cache:
        fcntl.flock(cache, fcntl.LOCK_EX)
        cache.seek(0)
        try:
            saved = json.load(cache)
            if isinstance(saved, dict) and saved.get("url") == url:
                cache.truncate(0)
        except ValueError:
            cache.truncate(0)


def watch():
    last = None
    while True:
        with sp.Popen(
            ["playerctl", "-p", "chromium", "-F", "metadata", "-f", FORMAT],
            stdout=sp.PIPE,
            text=True,
        ) as events:
            # A Chrome metadata event can arrive before MPRIS exposes the new
            # track. Recheck periodically too, without repeating network requests.
            while events.poll() is None:
                ready, _, _ = select.select([events.stdout], [], [], 3)
                if ready and not events.stdout.readline():
                    break
                track = current()
                if not track:
                    last = None
                    continue
                if track != last:
                    last = track
                    inspect(track)
        time.sleep(3)


if __name__ == "__main__":
    action = sys.argv[1]
    with (RUNTIME / f"youtube-hdr-{action}.lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit(0)
        if action == "watch":
            watch()
        elif action == "play":
            track = current()
            if track:
                try:
                    inspect(track, play=True)
                except (sp.SubprocessError, ValueError):
                    notify(
                        "Chrome playback changed", "Try again after the video starts."
                    )
            else:
                notify("Start a YouTube video in Chrome first")
