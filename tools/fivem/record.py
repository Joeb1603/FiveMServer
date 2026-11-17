"""Record the game window with OBS (Game Capture, over OBS's WebSocket) and pull frames out of a recording.

    python tools/fivem/record.py setup              make our OBS scene: one capture of the game window
    python tools/fivem/record.py start              switch OBS to our scene and start recording
    python tools/fivem/record.py stop               stop, put OBS back on the scene it showed, print the video's path
    python tools/fivem/record.py frames VIDEO 1.5 2 2.5 ...   one JPEG per time (seconds into the video)
    python tools/fivem/record.py frames VIDEO --every 0.5 [--from 2 --to 8]   frames at a fixed step
    python tools/fivem/record.py status             what OBS is doing

Run it with the repo's virtual environment (.venv/Scripts/python.exe): it needs obsws-python and imageio-ffmpeg
(`python -m pip install obsws-python imageio-ffmpeg` in .venv; imageio-ffmpeg brings its own ffmpeg).

The source is a Window Capture with Windows' own capture method (Windows.Graphics.Capture, "Windows 10 (1903 and
up)"): it records the game window even with other windows on top or the game not in front (not minimised).
OBS's Game Capture doesn't work with FiveM: its hook loads and the capture stops at once, every few seconds,
and the recording is black (tried 2026-11-17). Nothing of Joe's OBS set-up is
changed but adding our scene: the game frame is stretched to fill his canvas (same 16:9 shape), the recording
goes to his recording folder, and OBS goes back to the scene it showed when the recording stops.

The connection reads OBS's own WebSocket settings (%APPDATA%/obs-studio/plugin_config/obs-websocket/config.json):
the password is never copied anywhere. Frames go to tools/fivem/frames/ (gitignored); open them with Read.
"""
import argparse
import json
import os
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
FRAMES = HERE / "frames"
STATE = HERE / "frames" / ".obs_state.json"     # the scene OBS showed before a recording
SCENE = "PD Game"
SOURCE = "PD Game Window"
GAME_EXE = "FiveM_b3889_GTAProcess.exe"          # the game process (the build is in its name)
OBS_CONFIG = Path(os.path.expandvars(r"%APPDATA%\obs-studio\plugin_config\obs-websocket\config.json"))


def client():
    try:
        import obsws_python as obs
    except ImportError:
        raise SystemExit("needs obsws-python: run with .venv/Scripts/python.exe (see the docstring)")
    cfg = json.loads(OBS_CONFIG.read_text(encoding="utf-8"))
    if not cfg.get("server_enabled"):
        raise SystemExit("OBS's WebSocket server is off (Tools > WebSocket Server Settings)")
    try:
        return obs.ReqClient(host="localhost", port=cfg.get("server_port", 4455),
                             password=cfg.get("server_password") if cfg.get("auth_required") else None, timeout=10)
    except Exception as e:  # noqa: BLE001 - OBS not running, refused...
        raise SystemExit(f"can't reach OBS ({e}): is OBS open?")


def game_window(c) -> str:
    """OBS's name for the game window ("title:class:exe"), from the list it offers."""
    items = c.get_input_properties_list_property_items(SOURCE, "window").property_items
    for it in items:
        if GAME_EXE.lower() in str(it.get("itemValue", "")).lower():
            return it["itemValue"]
    for it in items:                                   # another game build: any FiveM GTA process
        v = str(it.get("itemValue", ""))
        if "fivem_b" in v.lower() and "gtaprocess" in v.lower():
            return v
    raise SystemExit("the game window isn't open (start the game first)")


def setup() -> None:
    c = client()
    scenes = [s["sceneName"] for s in c.get_scene_list().scenes]
    if SCENE not in scenes:
        c.create_scene(SCENE)
    inputs = [i["inputName"] for i in c.get_input_list().inputs]
    if SOURCE not in inputs:
        c.create_input(SCENE, SOURCE, "window_capture", {"method": 2}, True)
        time.sleep(0.5)
    window = game_window(c)
    # method 2: Windows.Graphics.Capture; priority 2: match the window by its program (the title can change).
    c.set_input_settings(SOURCE, {"method": 2, "window": window, "priority": 2, "cursor": False,
                                  "client_area": True}, True)
    # Fill the canvas, whatever its size, keeping the game frame's shape.
    video = c.get_video_settings()
    item = c.get_scene_item_id(SCENE, SOURCE).scene_item_id
    c.set_scene_item_transform(SCENE, item, {
        "boundsType": "OBS_BOUNDS_SCALE_INNER", "boundsWidth": float(video.base_width),
        "boundsHeight": float(video.base_height), "positionX": 0.0, "positionY": 0.0, "alignment": 5,
        "boundsAlignment": 0})
    print(f"scene '{SCENE}' with '{SOURCE}' on {window}; canvas {video.base_width}x{video.base_height}")


def start() -> None:
    c = client()
    if c.get_record_status().output_active:
        raise SystemExit("OBS is already recording")
    current = c.get_current_program_scene().current_program_scene_name
    FRAMES.mkdir(exist_ok=True)
    if current != SCENE:
        STATE.write_text(json.dumps({"scene": current}), encoding="utf-8")
        c.set_current_program_scene(SCENE)
    c.start_record()
    t = time.time() + 5
    while not c.get_record_status().output_active and time.time() < t:
        time.sleep(0.05)
    print("recording", time.strftime("%H:%M:%S"))


def stop() -> str:
    c = client()
    path = c.stop_record().output_path
    if STATE.exists():
        scene = json.loads(STATE.read_text(encoding="utf-8")).get("scene")
        if scene:
            c.set_current_program_scene(scene)
        STATE.unlink()
    print(path)
    return path


def ffmpeg() -> str:
    try:
        import imageio_ffmpeg
    except ImportError:
        raise SystemExit("needs imageio-ffmpeg: run with .venv/Scripts/python.exe (see the docstring)")
    return imageio_ffmpeg.get_ffmpeg_exe()


def duration(video: str) -> float:
    out = subprocess.run([ffmpeg(), "-i", video], capture_output=True, text=True).stderr
    for line in out.splitlines():
        if "Duration:" in line:
            h, m, s = line.split("Duration:")[1].split(",")[0].strip().split(":")
            return int(h) * 3600 + int(m) * 60 + float(s)
    return 0.0


def frames(video: str, times: list) -> list:
    FRAMES.mkdir(exist_ok=True)
    stem = Path(video).stem
    out = []
    for t in times:
        path = FRAMES / f"{stem}_{t:07.2f}.jpg"
        subprocess.run([ffmpeg(), "-y", "-loglevel", "error", "-ss", f"{t:.3f}", "-i", video, "-frames:v", "1",
                        "-vf", "scale=1280:-2", "-q:v", "3", str(path)], check=True)
        out.append(path)
        print(path)
    return out


def status() -> None:
    c = client()
    r = c.get_record_status()
    print("recording" if r.output_active else "not recording", r.output_timecode,
          "| scene:", c.get_current_program_scene().current_program_scene_name)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["setup", "start", "stop", "frames", "status"])
    ap.add_argument("video", nargs="?")
    ap.add_argument("times", nargs="*", type=float)
    ap.add_argument("--every", type=float)
    ap.add_argument("--from", dest="start", type=float, default=0.0)
    ap.add_argument("--to", dest="end", type=float)
    a = ap.parse_args()
    if a.cmd == "setup":
        setup()
    elif a.cmd == "start":
        start()
    elif a.cmd == "stop":
        stop()
    elif a.cmd == "status":
        status()
    else:
        if not a.video:
            raise SystemExit("frames VIDEO times... | --every S")
        times = list(a.times)
        if a.every:
            end = a.end if a.end is not None else duration(a.video)
            t = a.start
            while t <= end:
                times.append(round(t, 3))
                t += a.every
        if not times:
            raise SystemExit("no times given")
        frames(a.video, times)


if __name__ == "__main__":
    sys.exit(main())
