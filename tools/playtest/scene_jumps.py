"""Hold up posts as a player (rob_visit.py, not recorded) with the clerk logged every frame, and report every frame
he jumps (more than 6 cm or 8 degrees between frames) while he walks to the till and starts their scene: the pop
Joe would see (2026-11-30: the Hawick barber snapped 0.22 m and 62 degrees onto the scene's start).

    .venv/Scripts/python.exe tools/playtest/scene_jumps.py POST [POST ...] [--context]

The clerk's roll is fixed to "gives" (an armed clerk would fight instead). --context prints the frames around a jump.
"""
import math
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = str(ROOT / ".venv" / "Scripts" / "python.exe")
sys.path[:0] = [str(ROOT / "tools" / "fivem")]
from devexec import devexec  # noqa: E402

TRACK = (ROOT / "tools/fivem/snippets/clerk_track.lua").read_text(encoding="utf-8")


def lines():
    r = devexec("READ=true STEP=1\n" + TRACK, timeout=20)
    v = r.get("values", [None])[0] or []
    return [v[k] for k in sorted(v, key=int)] if isinstance(v, dict) else v


def main():
    for post in [int(a) for a in sys.argv[1:] if a.isdigit()]:
        visit = subprocess.Popen([PY, str(ROOT / "tools/playtest/rob_visit.py"), f"post:{post}", "--no-record", "--roll=gives"],
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        out = []
        for line in visit.stdout:
            out.append(line)
            if "recording" in line:
                devexec(f"READ=nil POST={post} SECS=60\n" + TRACK, timeout=10)
                break
        out += visit.stdout.readlines()
        visit.wait()
        states = [l.split("state ")[1].strip() for l in out if " state " in l]
        jumps, last, walked = [], None, 0.0
        log = lines()
        for i, l in enumerate(log):
            f = l.split()
            if len(f) < 6 or f[1] == "no" or "emptying" not in l:
                continue
            p, h = (float(f[1]), float(f[2])), float(f[4][2:])
            if last:
                d = math.hypot(p[0] - last[0][0], p[1] - last[0][1])
                turn = abs((h - last[1] + 540) % 360 - 180)
                walked += d
                if d > 0.06 or turn > 8:
                    jumps.append(f"{f[0]} ms: {d:.2f} m, {turn:.0f} deg")
                    if "--context" in sys.argv:
                        print("\n".join("    " + x[:60] for x in log[max(0, i - 6):i + 3]))
            last = (p, h)
        took = any("E (take)" in l for l in out)
        print(post, "states", "/".join(states), f"walked {walked:.1f} m", "jumps:", jumps or "none", "| bag taken" if took else "| bag NOT reached",
              flush=True)


if __name__ == "__main__":
    main()
