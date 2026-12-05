"""Garage restore side effects (ROADMAP: floor marks and the smash sound), measured as a player meets them.

    .venv/Scripts/python.exe tools/playtest/garage_marks.py walkin [--block on|off] [--skip smash,fix,...] [--no-record] [--tag T]
    .venv/Scripts/python.exe tools/playtest/garage_marks.py shots [--tag T]
    .venv/Scripts/python.exe tools/playtest/garage_marks.py drive [--tag T]
    .venv/Scripts/python.exe tools/playtest/garage_marks.py fx

`walkin`: from outside Eclipse Towers' garage door (property 1, the route's start), the pad walks into the door's
locate and presses E (the pad's right), recorded with sound; then the restore's effect log (`devDamage('fx')`,
client/damage.lua) and the sounds played (`devSounds`). `--block` switches our BLOCK_SCENARIOS_FOR_INTERIOR port
(client/block.lua) for the test, `--skip` skips kinds of restore effect (smash, fix, lights, holes, scrapes, dents).
`shots`: a camera 4.2 m over each of the garage's ten car spots looking down, the cars hidden from this game for
the moment (local only), one screenshot each (paths printed). `drive`: the walk-in unrecorded, then recorded: into
the Rhapsody (spot 1), out by the throttle, round the forecourt and in again (damage_run.py's helpers), then the
checks. Start it outside (`devGoto(1, 1)`): from inside, a failed walk-out left `walk.py run` teleporting the
player to the route's start with pd_property still inside, and every later step failed. The drive runs changed
saved records (2026-12-05: the Dominator and Baller gained dents, most likely bumped as the Rhapsody left; the
Rhapsody lost its broken glass in a stretch of harness failures): dump the DB first and put the records back after.
`fx`: just the log.
Each line printed is JSON, timed from the recording's start.
"""
import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = str(ROOT / ".venv" / "Scripts" / "python.exe")
FIVEM = ROOT / "tools" / "fivem"
T0 = time.time()

SPOTS = [(224.3354, -980.8477), (224.3354, -986.3477), (224.3354, -991.8477), (224.3354, -997.3477),
         (224.3354, -1002.8477), (232.6471, -980.8477), (232.6471, -986.3477), (232.6471, -991.8477),
         (232.6471, -997.3477), (232.6471, -1002.8477)]
FLOOR = -99.9999


def log(event, **kw):
    print(json.dumps({"t": round(time.time() - T0, 2), "event": event, **kw}), flush=True)


def run(*args, timeout=180):
    r = subprocess.run([PY, *map(str, args)], cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    out = (r.stdout + r.stderr).strip().splitlines()
    return r.returncode, out[-1] if out else ""


def dev(code, timeout=30):
    r = subprocess.run([PY, str(FIVEM / "devexec.py"), code, "--timeout", str(timeout)], cwd=ROOT,
                       capture_output=True, text=True, timeout=timeout + 20)
    try:
        return json.loads(r.stdout)["values"][0]
    except Exception:
        return r.stdout.strip()[-400:]


def walkout():
    for attempt in range(3):
        if dev("return IsPedInAnyVehicle(PlayerPedId(), false)"):
            run(FIVEM / "pad.py", "y:600", "wait:3000")      # a drive run ends seated (in the garage or out): get out
        if dev("return exports.pd_property:devState().stage") == "outside":
            return
        rc, _ = run(FIVEM / "walk.py", "to", "228.4,-1007.2,0.8")
        run(FIVEM / "pad.py", "right", "wait:7000")
        log("walked out", attempt=attempt, stage=dev("return exports.pd_property:devState().stage"))


def walkin(a):
    walkout()
    on = a.block != "off"
    dev(f"return exports.pd_property:devBlock({'true' if on else 'false'})")
    skip = {k: True for k in (a.skip.split(",") if a.skip else [])}
    dev("return exports.pd_property:devDamage('skip', nil, json.decode('" + json.dumps(skip) + "'))")
    dev("return exports.pd_property:devDamage('fxclear')")
    since = dev("return GetGameTimer()")
    log("set", block=on, skip=skip, game_ms=since)
    if not a.no_record:
        run(FIVEM / "record.py", "start")
    global T0
    T0 = time.time()
    rec_ms = dev("return GetGameTimer()")
    rec_t = round(time.time() - T0, 2)
    log("recording", game_ms=rec_ms)
    rc, last = run(FIVEM / "walk.py", "run", "damage_garage_walkin")
    log("walked to door", rc=rc, last=last)
    run(FIVEM / "pad.py", "right", "wait:12000")
    log("inside", stage=dev("return exports.pd_property:devState().stage"))
    video = None
    if not a.no_record:
        rc, video = run(FIVEM / "record.py", "stop")
        log("recording stopped", video=video)
    lines = fx()
    log("sounds", sounds=dev(f"return exports.pd_property:devSounds({since})"))
    check(lines, video, rec_ms, rec_t)


def check(lines, video=None, rec_ms=None, rec_t=None):
    """The pass checks: no bullet fired that misses the car, every sweep's rubber 0.2 m over the floor, no window
    smashed, the world muted from the dressing until the cover is down and silent under the black (the recording's
    loudest moment then), every car as its record (snippets/garage_check.lua)."""
    import re
    fired_miss = [l for l in lines if (" hole " in l or " light " in l) and "OTHER" in l and "NOT FIRED" not in l]
    lows = [float(m.group(1)) for l in lines for m in [re.search(r"lowest (-?[0-9.]+)m", l)] if m]
    smashes = [l for l in lines if " smash " in l and "removed" not in l]
    # The muted spans: "<ms> L0 mute <key> on|off".
    spans, opened = [], {}
    for l in lines:
        w = l.split()
        if len(w) >= 5 and w[2] == "mute":
            if w[4] == "on":
                opened.setdefault(w[3], int(w[0]))
            elif w[3] in opened:
                spans.append((w[3], opened.pop(w[3]), int(w[0])))
    log("check", bullets_fired_off_car=len(fired_miss), not_fired=sum("NOT FIRED" in l for l in lines),
        sweeps=len(lows), lowest_sweep=min(lows) if lows else None, smashes=len(smashes),
        muted=[(k, b - a) for k, a, b in spans], left_on=list(opened))
    for key, a0, a1 in spans:
        if not (video and rec_ms is not None):
            break
        # The video starts about 1 s before rec_ms (read right after record.py start): video t = (game - rec_ms)
        # / 1000 + 1 (measured 0.8 s on 2026-12-05: the silence of the mute began and ended there).
        t0 = (a0 - rec_ms) / 1000 + 1.0
        t1 = (a1 - rec_ms) / 1000 + 1.0
        r = subprocess.run([PY, str(FIVEM / "audiolevels.py"), video, "--step", "0.1", "--from", str(t0),
                            "--to", str(t1 - 0.3)], cwd=ROOT, capture_output=True, text=True)
        levels = [float(x.split()[1]) for x in r.stdout.splitlines() if len(x.split()) >= 2]
        log("audio while muted", key=key, window=[round(t0, 1), round(t1 - 0.3, 1)],
            loudest_db=max(levels) if levels else None)
    rr = subprocess.run([PY, str(FIVEM / "devexec.py"), "--file", str(FIVEM / "snippets" / "garage_check.lua")],
                        cwd=ROOT, capture_output=True, text=True, timeout=60)
    try:
        cars = json.loads(rr.stdout)["values"][0]
        cars = [cars[k] for k in sorted(cars, key=int)] if isinstance(cars, dict) else cars
    except Exception:
        cars = [rr.stdout[-300:]]
    for c in cars:
        log("car", line=c)


def drive(a):
    """In on foot (the walk-in above, unrecorded), then recorded: into the Rhapsody (spot 1), accelerate (the
    drive-out), round the forecourt and back into the garage entrance (the drive-in), then the checks."""
    import damage_run as dr
    a.no_record = True
    walkin(a)
    dev("return exports.pd_property:devDamage('fxclear')")
    run(FIVEM / "record.py", "start")
    rec_ms = dev("return GetGameTimer()")      # after the start, as in walkin (before it, the windows were 3 s late)
    global T0
    T0 = time.time()
    rec_t = 0.0
    dr.T0 = T0
    dr.get_in_and_drive_out(1)
    log("out", stage=dev("return exports.pd_property:devState().stage"))
    dr.drive_back_in()
    log("back in", stage=dev("return exports.pd_property:devState().stage"))
    rc, video = run(FIVEM / "record.py", "stop")
    log("recording stopped", video=video)
    lines = fx()
    check(lines, video, rec_ms, rec_t)


def fx():
    r = dev("return exports.pd_property:devDamage('fx')") or []
    if isinstance(r, dict):
        r = [r[k] for k in sorted(r, key=int)]
    for line in r:
        print(line, flush=True)
    return r


def shots(a):
    hide = ("for _, v in ipairs(GetGamePool('CVehicle')) do if Entity(v).state.pdGarageCar then "
            "SetEntityLocallyInvisible(v) end end")
    # A thread keeps the cars locally invisible (every frame) while the shots are taken.
    dev("SHOTHIDE = true CreateThread(function() while SHOTHIDE do " + hide + " Wait(0) end end) return 1")
    try:
        for i, (x, y) in enumerate(SPOTS):
            run(FIVEM / "devexec.py", f"OFF=nil X={x} Y={y} Z={FLOOR} HEIGHT=4.2", "--file", FIVEM / "snippets" / "topcam.lua")
            time.sleep(1.8)
            rc, path = run(FIVEM / "screenshot.py")
            log("shot", spot=i, tag=a.tag, path=path)
    finally:
        run(FIVEM / "devexec.py", "OFF=true", "--file", FIVEM / "snippets" / "topcam.lua")
        dev("SHOTHIDE = false return 1")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=["walkin", "drive", "shots", "fx"])
    ap.add_argument("--block", default="on")
    ap.add_argument("--skip", default="")
    ap.add_argument("--no-record", action="store_true")
    ap.add_argument("--tag", default="")
    a = ap.parse_args()
    if a.what == "walkin":
        walkin(a)
    elif a.what == "drive":
        sys.path.insert(0, str(ROOT / "tools" / "playtest"))
        drive(a)
    elif a.what == "shots":
        shots(a)
    else:
        fx()


if __name__ == "__main__":
    sys.exit(main())
