"""Kill-flash bisect: run snippets/killfx_try.lua with a TRY prefix, recorded, and print the brightness per 0.1 s.

    .venv/Scripts/python.exe tools/fivem/killfx.py "TRY = function() AnimpostfxStopAll() end"
"""
import json
import subprocess
import sys
import time
from pathlib import Path

from PIL import Image, ImageStat

ROOT = Path(__file__).resolve().parents[2]
PY = str(ROOT / ".venv" / "Scripts" / "python.exe")


def run(*args):
    return subprocess.run(args, cwd=ROOT, capture_output=True, text=True).stdout


def main():
    prefix = sys.argv[1] if len(sys.argv) > 1 else "TRY = nil"
    run("python", "tools/fivem/devexec.py", prefix + " return 1")
    run(PY, "tools/fivem/record.py", "start")
    run("python", "tools/fivem/devexec.py", "--file", "tools/fivem/snippets/killfx_try.lua")
    time.sleep(7)
    out = run(PY, "tools/fivem/record.py", "stop")
    video = [l for l in out.splitlines() if l.strip().endswith(".mp4")][-1].strip()
    info = run("python", "tools/fivem/devexec.py", "return { KILLTRY.shotAt, KILLTRY.deadAt }")
    print(video, " ".join(info.split()))
    frames = run(PY, "tools/fivem/record.py", "frames", video, "--every", "0.1")
    base = None
    for line in frames.splitlines():
        p = line.strip()
        if not p.endswith(".jpg"):
            continue
        t = float(p[-11:-4])
        if 1.5 <= t <= 5.5:
            m = ImageStat.Stat(Image.open(p).convert("L")).mean[0]
            base = base or m
            print(f"{t:.1f} {m:6.1f} {'#' * int(max(0, m - base + 1))}")


if __name__ == "__main__":
    main()
