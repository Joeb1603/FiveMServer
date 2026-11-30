"""A shop visit as a player, recorded: from outside the door, walk in (the pad, walk.py) to the shop's entry box,
the context button at its prompt, browse with the real keys, back out with Backspace, walk out. Prints the video
and a timeline; pull frames across each step with record.py.

    .venv/Scripts/python.exe tools/playtest/shop_visit.py barber|tattoo ID [--keys "down right right"] [--no-record]
        [--start X,Y,H --in X,Y]      (outside the door, and the first step through it, where the guess fails)

The shop's door and entry box come from the resource's devShop(id); the walk starts 2.5 m out from the door, on
the far side from the entry box.
"""
import json
import math
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = str(ROOT / ".venv" / "Scripts" / "python.exe")
sys.path[:0] = [str(ROOT / "tools" / "fivem")]
from devexec import devexec  # noqa: E402

SHOP = """
local s = exports['pd_%s']:devShop(%d)
local d = s.door.pos or s.door
local e = s.entry
local cx, cy, cz = (e.a.x + e.b.x) / 2, (e.a.y + e.b.y) / 2, math.min(e.a.z, e.b.z)
local to = vec3(cx, cy, cz)     -- the entry box's middle (a barber's walkTo is out on the pavement)
-- the door's middle and the way through it: the data gives its hinge (the object's origin)
local mid, normal = vec3(d.x, d.y, d.z), nil
local obj = GetClosestObjectOfType(d.x, d.y, d.z, 1.5, s.door.model and joaat(s.door.model) or 0, false, false, false)
if obj == 0 then
    for _, o in ipairs(GetGamePool('CObject')) do
        if #(GetEntityCoords(o) - vec3(d.x, d.y, d.z)) < 0.6 then obj = o break end
    end
end
if obj ~= 0 then
    local lo, hi = GetModelDimensions(GetEntityModel(obj))
    mid = GetOffsetFromEntityInWorldCoords(obj, (lo.x + hi.x) / 2, 0.0, 0.0)
    local f = GetOffsetFromEntityInWorldCoords(obj, (lo.x + hi.x) / 2, 1.0, 0.0) - mid
    normal = vec3(f.x, f.y, 0.0)
end
if not normal then normal = vec3(d.x - cx, d.y - cy, 0.0) end
normal = normal / #normal
-- outward: the side with no interior (the entry box's middle can lie either side of the door's line)
local probe = mid + normal * 1.5
if GetInteriorAtCoords(probe.x, probe.y, d.z) ~= 0 then normal = -normal end
return { door = { mid.x, mid.y, d.z }, out = { normal.x, normal.y }, entry = { cx, cy, cz }, to = { to.x, to.y, to.z } }
"""

TIMELINE, T0 = [], [0.0]


def mark(what):
    t = round(time.time() - T0[0], 1)
    TIMELINE.append((t, what))
    print(f"{t:6.1f}  {what}", flush=True)


def lua(code, timeout=20.0):
    r = devexec(code, timeout=timeout)
    v = r.get("values", [None])[0] if r.get("ok") else None
    if isinstance(v, dict) and all(k.isdigit() for k in v):
        v = [v[k] for k in sorted(v, key=int)]
    return v


def listed(v):
    return [v[k] for k in sorted(v, key=int)] if isinstance(v, dict) else v


def walk(x, y, pace="walk"):
    r = subprocess.run([PY, str(ROOT / "tools/fivem/walk.py"), "to", f"{x},{y},0.45", "--pace", pace],
                       capture_output=True, text=True, timeout=90)
    if r.returncode != 0:
        mark(f"walk to {x:.2f},{y:.2f} failed")


def keys(*steps):
    subprocess.run([PY, str(ROOT / "tools/fivem/input.py"), *steps, "--back"], capture_output=True, timeout=120)


def main():
    kind, sid = sys.argv[1], int(sys.argv[2])
    record = "--no-record" not in sys.argv
    browse = sys.argv[sys.argv.index("--keys") + 1].split() if "--keys" in sys.argv else ["down", "wait:600", "down", "wait:600", "enter", "wait:1500", "down", "wait:800", "right", "wait:800", "right", "wait:1200"]
    shop = lua(SHOP % (kind, sid))
    door, entry, to = listed(shop["door"]), listed(shop["entry"]), listed(shop["to"])
    dx, dy = listed(shop["out"])
    out = (door[0] + dx * 2.5, door[1] + dy * 2.5)
    inside = (door[0] - dx * 1.2, door[1] - dy * 1.2)
    heading = math.degrees(math.atan2(dx, -dy)) % 360.0     # facing the door (-out)
    # --start X,Y,H --in X,Y: where the guess from the door object fails (the barbers' glass door)
    if "--start" in sys.argv:
        x, y, h = (float(v) for v in sys.argv[sys.argv.index("--start") + 1].split(","))
        out, heading = (x, y), h
    if "--in" in sys.argv:
        inside = tuple(float(v) for v in sys.argv[sys.argv.index("--in") + 1].split(","))
    lua(f"local p = PlayerPedId() ClearPlayerWantedLevel(PlayerId()) SetCurrentPedWeapon(p, `WEAPON_UNARMED`, true) "
        f"SetEntityCoords(p, {out[0]}, {out[1]}, {door[2]} - 1.0, false, false, false, false) SetEntityHeading(p, {heading}) "
        "Wait(2500) SetGameplayCamRelativeHeading(0.0) SetGameplayCamRelativePitch(0.0, 1.0) return true", timeout=30)
    if record:
        subprocess.run([PY, str(ROOT / "tools/fivem/record.py"), "start"], capture_output=True)
    T0[0] = time.time()
    mark("recording")
    time.sleep(1.0)
    mark("walk in")
    walk(*inside)
    walk(to[0], to[1])
    mark("at the entry: context (d-pad right)")
    subprocess.run([PY, str(ROOT / "tools/fivem/pad.py"), "wait:800", "right:300", "wait:300"], capture_output=True, timeout=60)
    time.sleep(5.0)
    mark("browse: " + " ".join(browse))
    keys(*browse)
    mark("back out")
    keys("backspace", "wait:900", "backspace", "wait:900", "backspace", "wait:900", "backspace")
    time.sleep(6.0)
    mark("walk out")
    walk(*inside)
    walk(*out)
    time.sleep(1.5)
    mark("end")
    if record:
        r = subprocess.run([PY, str(ROOT / "tools/fivem/record.py"), "stop"], capture_output=True, text=True)
        print(r.stdout.strip().splitlines()[-1] if r.stdout.strip() else r.stderr[-300:])
    print(json.dumps(TIMELINE))


if __name__ == "__main__":
    main()
