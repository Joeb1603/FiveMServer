"""Play-test of vehicle damage that persists (ROADMAP item 1), recorded, the way a player does it.

    .venv/Scripts/python.exe tools/playtest/damage_run.py out    [--vid 30] [--slot 1] [--no-record]
    .venv/Scripts/python.exe tools/playtest/damage_run.py back   [--vid 30] [--slot 1] [--no-record]

`out`: walk into Eclipse Towers' garage (property 1), look at the car (stills from fixed cameras), get in and drive
it out (accelerate), stills outside, damage it with the F6 test menu's Vehicle damage tool through the real
keyboard (smash the front right window, burst the front left tyre, break off the boot), stills, drive back into
the garage entrance (the drive-in scene), stills inside, walk out through the big door.
`back` (after a reconnect or a server restart): walk in, stills, drive it out, stills outside.

Every step is timed from the recording's start (printed as JSON lines, with the video's path at the end), so the
frames to read can be pulled with `record.py frames VIDEO t...`. The stills are `snippets/vdmg_view.lua` cameras
held 1.6 s each. The car is found by its saved id (`--vid`, player_vehicles.id) and its spot (`--slot`, the
display slot within the garage: walk to it and press Y).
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
T0 = None


def log(event, **kw):
    t = round(time.time() - T0, 2) if T0 else None
    print(json.dumps({"t": t, "event": event, **kw}), flush=True)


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
        return r.stdout.strip()[-300:]


def pad(*steps):
    return run(FIVEM / "pad.py", *steps)


def keys(*steps):
    return run(FIVEM / "input.py", *steps, "--back")


def find_car(vid):
    return f"local V for _, v in ipairs(GetGamePool('CVehicle')) do if Entity(v).state.vehicleid == {vid} then V = v end end"


def stills(vid, sides, dist=4.6, height=1.1, tag=""):
    for side in sides:
        r = run(FIVEM / "devexec.py", f"{find_car(vid)} ENT = V SIDE = '{side}' DIST = {dist} HEIGHT = {height} PAIR = nil PAIRMID = nil",
                "--file", FIVEM / "snippets" / "vdmg_view.lua")
        log("still", side=side, tag=tag, ok=r[0] == 0)
        time.sleep(1.6)
    run(FIVEM / "devexec.py", "OFF=true", "--file", FIVEM / "snippets" / "vdmg_view.lua")


def state(vid, tag):
    r = subprocess.run([PY, str(FIVEM / "devexec.py"), f"VID={vid}", "--file", str(FIVEM / "snippets" / "vdmg_state.lua")],
                       cwd=ROOT, capture_output=True, text=True, timeout=60)
    try:
        s = json.loads(r.stdout)["values"][0]
    except Exception:
        s = r.stdout.strip()[-300:]
    log("state", tag=tag, state=s)


def walk_in():
    rc, last = run(FIVEM / "walk.py", "run", "damage_garage_walkin")
    log("walked to door", rc=rc)
    pad("right", "wait:9000")
    log("inside")


def get_in_and_drive_out(slot):
    spot = {0: (226.3, -980.9), 1: (226.3, -986.4), 2: (226.3, -991.7), 3: (226.3, -997.3), 4: (226.3, -1002.8)}[slot]
    rc, _ = run(FIVEM / "walk.py", "to", f"{spot[0]},{spot[1]},0.8")
    log("at car", rc=rc)
    pad("y", "wait:3500")
    log("in car")
    pad("down", "rt:1500", "wait:9000")
    log("driven out")


def damage_with_tool():
    # F6 > Tools (row 7) > Vehicle damage (row 5); the main menu and Tools remember their rows (devTestMenu).
    menu = dev("return exports.pd_core:devTestMenu()")
    rem = (menu or {}).get("remembered") or {}
    main_row = rem.get("main", 1) if isinstance(rem, dict) else 1
    tools_row = rem.get("tools", 1) if isinstance(rem, dict) else 1
    keys("f6", "wait:700", *(["down"] * ((7 - main_row) % 30)), "enter", "wait:500",
         *(["down"] * ((5 - tools_row) % 30)), "enter", "wait:600")
    log("damage tool open", menu=dev("return exports.pd_core:devTestMenu()"))
    # The menu reopens on the row last chosen. Row 1 Dent a side: Front. Row 3 Smash a window: right once = Front
    # right. Row 4 Burst a tyre: Front left. Row 5 Shoot holes: right twice = Left. Row 2 Break off: right x5 = Boot.
    row = (menu or {}).get("damageRow") or 1
    keys(*(["up"] * (row - 1)), "enter", "wait:900")
    log("dented the front")
    keys("down", "down", "right", "enter", "wait:900")
    log("smashed front right window")
    keys("down", "enter", "wait:900")
    log("burst front left tyre")
    keys("down", "right", "right", "enter", "wait:1500")
    log("shot holes in the left side")
    keys("up", "up", "up", "right", "right", "right", "right", "right", "enter", "wait:900")
    log("broke off boot")
    keys("esc", "wait:600")


def drive_back_in():
    rc, last = run(FIVEM / "walk.py", "run", "damage_drive_loop", timeout=240)
    log("drive-in route", rc=rc, last=last)
    if rc != 0 and dev("return exports.pd_property:devState().stage") == "outside":
        # The forecourt loop failed: the car goes back to the approach's start (logged), the rest is driven. Not
        # once the car is in: moved out from under the drive-in, the player stood outside with the garage's state.
        dev("local v = GetVehiclePedIsIn(PlayerPedId(), false) SetEntityCoords(v, -796.2, 284.0, 85.8) "
            "SetEntityHeading(v, 0.0) SetVehicleOnGroundProperly(v) SetGameplayCamRelativeHeading(0.0) return 1")
        log("car put at the approach start")
        rc, last = run(FIVEM / "walk.py", "run", "damage_drive_in", "--from", "1", timeout=240)
        log("drive-in route (from approach)", rc=rc, last=last)
    time.sleep(12)
    log("in garage after drive-in")


def walk_out():
    # Into the big door's locate (their autoExitLoc: x 228.4, y -1006 .. -1011.4), then E (the pad's right).
    for attempt in range(3):
        rc, _ = run(FIVEM / "walk.py", "to", "228.4,-1007.2,0.8")
        log("at big door", rc=rc, attempt=attempt)
        pad("right", "wait:7000")
        stage = dev("return exports.pd_property:devState().stage")
        log("stage", stage=stage)
        if stage == "outside":
            return



def main():
    global T0
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=["out", "back"])
    ap.add_argument("--vid", type=int, default=30)
    ap.add_argument("--slot", type=int, default=1)
    ap.add_argument("--no-record", action="store_true")
    a = ap.parse_args()
    if not a.no_record:
        run(FIVEM / "record.py", "start")
    T0 = time.time()
    log("start", what=a.what, vid=a.vid)
    try:
        walk_in()
        stills(a.vid, ["fl", "fr", "f"], dist=4.2, tag="garage before")
        state(a.vid, "garage before")
        get_in_and_drive_out(a.slot)
        stills(a.vid, ["f", "fl", "l", "rl", "b", "rr", "r", "fr"], tag="outside")
        state(a.vid, "outside")
        if a.what == "out":
            damage_with_tool()
            stills(a.vid, ["fr", "b", "fl"], tag="after tool")
            state(a.vid, "after tool")
            drive_back_in()
            stills(a.vid, ["fl", "fr", "b"], dist=4.2, tag="garage after drive-in")
            state(a.vid, "garage after drive-in")
            walk_out()
    finally:
        if not a.no_record:
            rc, last = run(FIVEM / "record.py", "stop")
            log("recording stopped", video=last)


if __name__ == "__main__":
    sys.exit(main())
