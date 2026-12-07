"""Walk or drive the player through checkpoints with the virtual pad, the way a player would.

Teleporting is only for the start. From there the left stick steers (on foot: relative to the gameplay camera,
as a player pushes it; in a car: the stick steers, RT drives, LT brakes), reading the player's position back
several times a second through the dev bridge, until the player is within each checkpoint's radius. At a
checkpoint its `then` steps run on the same pad (pad.py's steps: `a`, `a:800`, `wait:2000`, `rstick:1,0:500`...).

    python tools/fivem/walk.py run ROUTE [--record] [--no-start] [--from N] [--back]
    python tools/fivem/walk.py to X,Y[,RADIUS] [--pace walk|run|sprint] [--record]
    python tools/fivem/walk.py here ROUTE [NAME] [--start] [--radius R] [--pace P] [--then "a wait:1500"]

--target ID reads that player's position (devexec's target; default the lowest player id online): with two game
copies, the player whose game has the pad (input.py focuses the main copy; --copy=2 the second).

ROUTE is a name in tools/playtest/routes/ (NAME.json) or a path:

    {"start": {"x": .., "y": .., "z": .., "h": ..},          optional: where the test begins (teleported)
     "points": [{"name": "door", "x": .., "y": .., "radius": 0.6, "pace": "walk", "speed": 8,
                 "then": ["a", "wait:3000"]}, ...]}

`here` appends where the player stands now (or, with --start, sets the start), so a route can be laid out by
standing at each point. `pace` is on foot (walk is the default); `speed` (m/s) is the target in a vehicle.

--record records the whole run with OBS (record.py) and prints the video and a timeline: each checkpoint's
time from the recording's start, to pull frames at (`record.py frames VIDEO t1 t2 ...`).

Every run prints a timeline and exits 1 if the player got stuck (moved under 0.3 m in 3 s) or a checkpoint
took over its timeout (60 s on foot, 120 s driving).
"""
import json
import math
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import input as kbm  # noqa: E402
import pad as padmod  # noqa: E402  (its step runner; importing it needs vgamepad)
from devexec import devexec as _devexec  # noqa: E402
from rcon import ROOT  # noqa: E402

ROUTES = ROOT / "tools" / "playtest" / "routes"
TARGET = "first"        # --target: whose position is read (devexec's target)


def devexec(code, **kw):
    return _devexec(code, target=TARGET, **kw)

# Left-stick magnitude per pace, measured on 2026-11-28: 0.35 and 0.5 only turn the ped on the spot, 0.7 walks
# (1.5-1.9 m/s), 1.0 runs (about 3 m/s). Sprint taps A as a player does.
PACE = {"walk": 0.75, "run": 1.0, "sprint": 1.0}

INSTALL = r"""
WALK = function()
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    local e = veh ~= 0 and veh or ped
    local c = GetEntityCoords(e)
    return { x = c.x, y = c.y, z = c.z, h = GetEntityHeading(e), cam = GetGameplayCamRot(2).z,
             spd = GetEntitySpeed(e), veh = veh ~= 0, driver = veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped }
end
return WALK()
"""


def state(quick=True):
    r = devexec("return WALK()", quick=quick, timeout=5)
    if not r.get("ok"):
        raise SystemExit(f"walk: no state from the client: {r.get('error') or r}")
    return r["values"][0]


def wrap(a):
    return (a + 180.0) % 360.0 - 180.0


def bearing(s, p):
    """GTA heading (0 = north, counter-clockwise) from the player to point p."""
    return math.degrees(math.atan2(-(p["x"] - s["x"]), p["y"] - s["y"]))


def dist(s, p):
    return math.hypot(p["x"] - s["x"], p["y"] - s["y"])


def teleport(start):
    code = f"""
local ped = PlayerPedId()
local veh = GetVehiclePedIsIn(ped, false)
local e = veh ~= 0 and veh or ped
RequestCollisionAtCoord({start['x']} + 0.0, {start['y']} + 0.0, {start['z']} + 0.0)
SetEntityCoords(e, {start['x']} + 0.0, {start['y']} + 0.0, {start['z']} + 0.0, false, false, false, false)
SetEntityHeading(e, {start.get('h', 0.0)} + 0.0)
if veh ~= 0 then SetVehicleOnGroundProperly(veh) end
local t = GetGameTimer()
while not HasCollisionLoadedAroundEntity(e) and GetGameTimer() - t < 5000 do Wait(0) end
Wait(500)
SetGameplayCamRelativeHeading(0.0)
SetGameplayCamRelativePitch(0.0, 1.0)
return true
"""
    r = devexec(code, timeout=15)
    if not r.get("ok"):
        raise SystemExit(f"walk: teleport failed: {r}")


class Walker:
    def __init__(self, pad, t0):
        self.pad = pad
        self.t0 = t0
        self.timeline = []

    def log(self, event, **kw):
        row = {"t": round(time.time() - self.t0, 2), "event": event, **kw}
        self.timeline.append(row)
        print(json.dumps(row), flush=True)

    def stick(self, x, y):
        self.pad.left_joystick_float(max(-1.0, min(1.0, x)), max(-1.0, min(1.0, y)))
        self.pad.update()

    def triggers(self, lt, rt):
        self.pad.left_trigger_float(max(0.0, min(1.0, lt)))
        self.pad.right_trigger_float(max(0.0, min(1.0, rt)))
        self.pad.update()

    def release(self):
        self.stick(0.0, 0.0)
        self.triggers(0.0, 0.0)

    def go(self, p):
        """Steer to point p. Returns True on arrival, False if stuck or out of time."""
        radius = float(p.get("radius", 0.6))
        s = state()
        driving = s["veh"] and s["driver"]
        timeout = float(p.get("timeout", 120 if driving else 60))
        pace = p.get("pace", "walk")
        speed = float(p.get("speed", 8.0))
        start = time.time()
        trail = []          # (time, x, y) for the stuck test
        sprint_tap = 0.0
        while True:
            s = state()
            d = dist(s, p)
            if d <= radius:
                self.release()
                if driving:  # brake to a stop
                    while state()["spd"] > 0.5 and time.time() - start < timeout:
                        self.triggers(1.0, 0.0)
                        time.sleep(0.1)
                    self.release()
                return True
            now = time.time()
            trail.append((now, s["x"], s["y"]))
            trail = [r for r in trail if now - r[0] <= 3.0]
            if now - start > 3.0 and trail and math.hypot(s["x"] - trail[0][1], s["y"] - trail[0][2]) < 0.3:
                self.release()
                self.log("stuck", point=p.get("name"), dist=round(d, 2), x=round(s["x"], 2), y=round(s["y"], 2))
                return False
            if now - start > timeout:
                self.release()
                self.log("timeout", point=p.get("name"), dist=round(d, 2))
                return False
            if driving:
                rel = wrap(bearing(s, p) - s["h"])
                want = speed if d > 15 else max(2.0, speed * d / 15)
                if abs(rel) > 60:
                    want = min(want, 4.0)
                gas = 0.35 + 0.15 * (want - s["spd"])
                brake = 0.5 if s["spd"] > want + 3 else 0.0
                self.stick(-rel / 35.0, 0.0)
                self.triggers(brake, 0.0 if brake else gas)
            else:
                rel = math.radians(wrap(bearing(s, p) - s["cam"]))
                mag = PACE.get(pace, PACE["walk"])
                if pace != "walk" and d < 2.0:   # no overshoot at a run
                    mag = PACE["walk"]
                self.stick(-math.sin(rel) * mag, math.cos(rel) * mag)
                if pace == "sprint" and d >= 2.0 and now - sprint_tap > 0.25:
                    sprint_tap = now
                    self.pad.press_button(padmod.BUTTONS["a"])
                    self.pad.update()
                    time.sleep(0.06)
                    self.pad.release_button(padmod.BUTTONS["a"])
                    self.pad.update()
            time.sleep(0.03)

    def route(self, points, first=0):
        for i, p in enumerate(points[first:], first):
            name = p.get("name", str(i))
            self.log("go", point=name, x=p["x"], y=p["y"])
            if not self.go(p):
                return False
            s = state()
            self.log("arrived", point=name, x=round(s["x"], 2), y=round(s["y"], 2), z=round(s["z"], 2),
                     h=round(s["h"], 1))
            for step in p.get("then", []):
                self.log("step", point=name, step=step)
                padmod.run(self.pad, step)
        return True


def route_path(name):
    p = Path(name)
    if p.suffix == ".json" or p.parent != Path("."):
        return p
    return ROUTES / f"{name}.json"


def opt(argv, name, default=None):
    if name in argv:
        i = argv.index(name)
        return argv[i + 1]
    return default


def run(points, start=None, first=0, record=False, back=False):
    previous = __import__("ctypes").windll.user32.GetForegroundWindow()
    r = devexec(INSTALL, timeout=10)
    if not r.get("ok"):
        raise SystemExit(f"walk: couldn't install the state reader: {r}")
    if start:
        teleport(start)
    hwnd = kbm.game_window()
    if hwnd:
        kbm.focus(hwnd)
    rec = None
    t0 = time.time()  # the timeline counts from here: the recording's start when recording
    if record:
        import record as rec  # noqa: F811  (needs obsws-python: the repo's .venv)
        rec.start()
        t0 = time.time()
    pad = padmod.vg.VX360Gamepad()
    pad.update()
    time.sleep(1.5)
    w = Walker(pad, t0)
    ok = False
    try:
        # Wake the pad (a button, not a trigger; not `up`, the phone): GTA only switches to it on a button or stick.
        padmod.run(pad, "down")
        w.log("start")
        ok = w.route(points, first)
        w.log("done" if ok else "failed")
    finally:
        pad.reset()
        pad.update()
        time.sleep(0.2)
        del pad
        if rec:
            video = rec.stop()
            print(json.dumps({"video": video, "note": "timeline t is seconds since recording started"}))
        if back and previous:
            kbm.focus(previous)
    return ok


def main(argv):
    if not argv:
        sys.exit(__doc__)
    cmd, args = argv[0], argv[1:]
    global TARGET
    TARGET = opt(args, "--target", TARGET)
    if cmd == "here":
        path = route_path(args[0])
        name = args[1] if len(args) > 1 and not args[1].startswith("--") else None
        data = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {"points": []}
        r = devexec(INSTALL, timeout=10)
        if not r.get("ok"):
            sys.exit(f"walk: {r}")
        s = r["values"][0]
        if "--start" in args:
            data["start"] = {"x": round(s["x"], 3), "y": round(s["y"], 3), "z": round(s["z"], 3), "h": round(s["h"], 1)}
        else:
            p = {"name": name or str(len(data["points"])), "x": round(s["x"], 3), "y": round(s["y"], 3)}
            if opt(args, "--radius"):
                p["radius"] = float(opt(args, "--radius"))
            if opt(args, "--pace"):
                p["pace"] = opt(args, "--pace")
            if opt(args, "--then"):
                p["then"] = opt(args, "--then").split()
            data["points"].append(p)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes((json.dumps(data, indent=2) + "\n").encode("utf-8"))
        print(f"{path}: {json.dumps(data.get('start') if '--start' in args else data['points'][-1])}")
        return
    record = "--record" in args
    back = "--back" in args
    if cmd == "to":
        xy = [float(v) for v in args[0].split(",")]
        p = {"name": "to", "x": xy[0], "y": xy[1], "pace": opt(args, "--pace", "walk")}
        if len(xy) > 2:
            p["radius"] = xy[2]
        ok = run([p], record=record, back=back)
    elif cmd == "run":
        data = json.loads(route_path(args[0]).read_text(encoding="utf-8"))
        start = None if "--no-start" in args else data.get("start")
        ok = run(data["points"], start, int(opt(args, "--from", 0)), record, back)
    else:
        sys.exit(__doc__)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main(sys.argv[1:])
