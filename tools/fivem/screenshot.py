"""Screenshot the game and print the image path (open it with the Read tool).

    python tools/fivem/screenshot.py                 # in-game frame via screencapture (player `first`)
    python tools/fivem/screenshot.py --target 2      # another player's view
    python tools/fivem/screenshot.py --window        # capture the FiveM window from the desktop

Default (the server's [standalone]/screencapture, via pd_devbridge devshot): the game's own frame,
works fullscreen/minimised/behind other windows, but has NO NUI (qbx_hud icons, ox_lib menus,
inventory, phone, notifications). Use --window when those matter.
--window: exactly what's on the monitor, NUI included, but the FiveM window must be visible.
Images go to pd_devbridge/results/ (gitignored); --keep N prunes older shots (default 20).
"""
import argparse
import base64
import json
import subprocess
import sys
import time
import uuid
from pathlib import Path

from devexec import RESULTS
from rcon import ServerDown, rcon

WINDOW_PS1 = Path(__file__).with_name("window_capture.ps1")


def prune(keep: int) -> None:
    shots = sorted([*RESULTS.glob("*.jpg"), *RESULTS.glob("*.png")], key=lambda p: p.stat().st_mtime)
    for old in shots[:-keep] if keep else []:
        old.unlink(missing_ok=True)


def via_bridge(target: str, fmt: str, timeout: float) -> Path:
    req_id = "shot_" + uuid.uuid4().hex[:10]
    rcon(f"devshot {target} {req_id} {fmt}")
    result_file = RESULTS / f"{req_id}.json"
    deadline = time.time() + timeout
    while time.time() < deadline:
        if result_file.exists():
            try:
                result = json.loads(result_file.read_text(encoding="utf-8"))
            except json.JSONDecodeError:
                time.sleep(0.05)
                continue
            result_file.unlink(missing_ok=True)
            if not result.get("ok"):
                sys.exit(f"screenshot failed: {result.get('error')}")
            datauri = Path(result["file"])
            header, _, payload = datauri.read_text(encoding="ascii").partition(",")
            image = datauri.with_suffix("." + result.get("encoding", "jpg"))
            image.write_bytes(base64.b64decode(payload))
            datauri.unlink(missing_ok=True)
            return image
        time.sleep(0.1)
    sys.exit(f"no screenshot after {timeout}s")


def via_window() -> Path:
    out = RESULTS / f"window_{uuid.uuid4().hex[:10]}.png"
    proc = subprocess.run(
        ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(WINDOW_PS1), str(out)],
        capture_output=True, text=True,
    )
    if proc.returncode != 0:
        sys.exit(f"window capture failed: {(proc.stdout + proc.stderr).strip()}")
    return out


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--target", default="first")
    parser.add_argument("--window", action="store_true")
    parser.add_argument("--png", action="store_true", help="lossless (bigger) instead of jpg")
    parser.add_argument("--timeout", type=float, default=20.0)
    parser.add_argument("--keep", type=int, default=20)
    args = parser.parse_args()

    RESULTS.mkdir(parents=True, exist_ok=True)
    try:
        path = via_window() if args.window else via_bridge(args.target, "png" if args.png else "jpg", args.timeout)
    except ServerDown as e:
        sys.exit(str(e))
    prune(args.keep)
    print(path)


if __name__ == "__main__":
    main()
