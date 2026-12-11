"""Holds up posts with the till scene logged every frame (snippets/rob_scenelog.lua) and checks the scene itself, not
only where it ends (2026-12-11, Joe: "the teller not dropping the bag properly and then doing the fill animation a
second time"): the clerk stays in his scene from its start to his hands up, the phase never goes back, and the bag
ends on the floor.

    python tools/playtest/rob_scenecheck.py [post ids]    (default: every post)  -> out/rob_scenecheck.json
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/robbery"), str(ROOT / "tools/clothing"), str(ROOT / "tools/fivem")]
import drive  # noqa: E402
import live  # noqa: E402

OUT = Path(__file__).with_name("out") / "rob_scenecheck.json"
SNIP = (Path(__file__).with_name("snippets") / "rob_scenelog.lua").read_text(encoding="utf-8")
LINE = re.compile(r"\s*(\d+) (\w+) r\S+ sc\S+ loc(-?\d+) run(\d) ph(\S+) anim(\d) t\S+ bag(\d) (\S+),(\S+),(\S+) vis(\d)")

POSTS = {}
for line in drive.TSV.read_text(encoding="utf-8").splitlines():
    f = line.split("\t")
    if f[0] == "post":
        POSTS[int(f[1])] = {"kind": f[2], "area": f[4]}


def check(log):
    """What went wrong in one hold-up's log."""
    rows = [m.groups() for m in map(LINE.match, log.split("\n")) if m]
    problems, started, last, ended = [], False, -1.0, False
    for t, state, loc, run, ph, anim, bag, bx, by, bz, vis in rows:
        ph = float(ph)
        if state == "emptying" and anim == "1":
            started = True
        if started and state == "emptying" and anim == "0":
            problems.append(f"{t} ms: out of his scene while still emptying (last phase {last:.3f})")
            started = False         # report each drop once
        if anim == "1" and ph >= 0:
            if ph < last - 0.02:
                problems.append(f"{t} ms: scene went back from {last:.3f} to {ph:.3f}")
            last = max(last, ph) if state == "emptying" or state == "handsup" else last
        if state == "handsup":
            ended = True
    if not ended:
        problems.append("never got to hands up")
    final = rows[-1] if rows else None
    return problems, last, final


def one(pid):
    kind = POSTS[pid]["kind"]
    drive.run(["goto", str(pid)])
    drive.run(["safe"])
    drive.run(["roll", str(pid), "gives" if kind == "guns" else "unarmed"])
    drive.run(["reopen"])
    live.lua("Wait(4000) return true", timeout=10.0)
    live.lua("SECS = 50\n" + SNIP, timeout=10.0)
    for step in (["arm"], ["armed"], ["aim", "50000"], ["until", "handsup", "55"], ["wait", "4000"]):
        drive.run(step)
    log = live.lua("return table.concat(SCENELOG, '\\n')", timeout=15.0) or ""
    problems, last, final = check(log)
    return {"kind": kind, "area": POSTS[pid]["area"], "problems": problems, "maxPhase": last,
            "bag": final and [float(final[7]), float(final[8]), float(final[9])], "log": log}


def main():
    ids = [int(a) for a in sys.argv[1:]] or sorted(POSTS)
    out = json.loads(OUT.read_text()) if OUT.exists() else {}
    for pid in ids:
        try:
            r = one(pid)
        except Exception as e:  # noqa: BLE001
            r = {"kind": POSTS[pid]["kind"], "area": POSTS[pid]["area"], "problems": [f"error: {e}"]}
        out[str(pid)] = r
        OUT.write_text(json.dumps(out, indent=1))
        print(f"post {pid:2} {r['kind']:7} {r['area'][:20]:20} {'OK' if not r['problems'] else 'FAIL'} "
              f"{'; '.join(r['problems'])}", flush=True)


if __name__ == "__main__":
    main()
