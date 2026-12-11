"""The taxi as a player who doesn't do the expected thing (2026-12-11; Joe found two bugs this way: "clicking f next
to taxi drivers door makes you steal it", and after "selecting different destination, you seem to get stuck in that
camera until you click v"). Real keys throughout (input.py); each case ends with the game checked back to normal
(normal.py: camera, control, HUD, radar, fades, freezing...).

    python tools/playtest/taxi_wrong.py [case ...]     cases: jack, change, keys, all (default)
    -> prints PASS / FAIL per check, and out/taxi_wrong.json
"""
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/clothing"), str(Path(__file__).parent)]
import live  # noqa: E402
import normal  # noqa: E402

PY = sys.executable
OUT = Path(__file__).with_name("out") / "taxi_wrong.json"
SPOT = (215.9, -810.2, 30.7, 160.0)          # the test menu's spot in Legion Square
RESULTS = []
FP = False


def lua(code, timeout=20.0):
    return live.lua(code, timeout=timeout)


def keys(*steps):
    subprocess.run([PY, str(ROOT / "tools/fivem/input.py"), "wait:300", *steps], capture_output=True, timeout=120)


def check(name, ok, detail=""):
    RESULTS.append({"check": name, "ok": bool(ok), "detail": detail})
    print(f"{'PASS' if ok else 'FAIL'}  {name}  {detail}", flush=True)


def mine():
    """The cab reserved for or carrying the local player: (slot, state name, its entities' facts)."""
    return lua("""
local s = exports.pd_taxi:devState() local me = s.me
for i, t in pairs(s.taxis or {}) do
  if t.r == me or t.c == me or s.L.taxiNum == i then
    local veh = t.t and NetworkDoesNetworkIdExist(t.t) and NetworkGetEntityFromNetworkId(t.t) or 0
    local drv = t.d and NetworkDoesNetworkIdExist(t.d) and NetworkGetEntityFromNetworkId(t.d) or 0
    local ped = PlayerPedId()
    return { slot = i, s = t.s, veh = veh, drv = drv,
      driverIn = veh ~= 0 and drv ~= 0 and GetPedInVehicleSeat(veh, -1) == drv,
      meDriver = veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped,
      meIn = veh ~= 0 and IsPedInVehicle(ped, veh, false),
      dist = veh ~= 0 and #(GetEntityCoords(veh) - GetEntityCoords(ped)) or -1,
      speed = veh ~= 0 and GetEntitySpeed(veh) or -1,
      M = s.M }
  end
end
return { none = true, L = s.L }
""")


def wait_for(pred, secs, what):
    end = time.time() + secs
    r = None
    while time.time() < end:
        r = mine()
        if r and pred(r):
            return r
        time.sleep(1.0)
    print(f"  (timed out waiting for {what}: {json.dumps(r)[:300]})")
    return None


def fresh():
    """No cabs about, the player on foot at the spot with money, nothing borrowed; returns the baseline."""
    lua(open(ROOT / "tools/fivem/snippets/taxi_clean.lua", encoding="utf-8").read())
    x, y, z, h = SPOT
    lua(f"local p = PlayerPedId() ClearPedTasksImmediately(p) SetEntityCoords(p, {x}, {y}, {z} - 1.0, false, false, false, false) "
        f"SetEntityHeading(p, {h}) ClearPlayerWantedLevel(PlayerId()) SetFollowPedCamViewMode(1) SetFollowVehicleCamViewMode(1) "
        f"SetFollowVehicleCamZoomLevel(1) Wait(2500) return true", timeout=30)
    subprocess.run([PY, str(ROOT / "tools/robbery/drive.py"), "money", "5000", "+", "unarm"], capture_output=True)
    time.sleep(1.0)
    return normal.snapshot()


def call_cab():
    subprocess.run([PY, str(ROOT / "tools/taxi/call.py")], capture_output=True, timeout=120)
    keys("wait:6000", "backspace", "wait:300", "backspace")     # the call over, the phone away
    return wait_for(lambda r: not r.get("none") and r["veh"] != 0 and r["dist"] < 30 and r["s"] == "STOP_IN_PLACE" and r["speed"] < 0.3,
                    120, "the cab to pull over")


def to_entry(door):
    """Walk to the game's own entry point of a door (GET_ENTRY_POSITION_OF_DOOR: 0 driver, 1 front passenger...)."""
    spot = lua(f"""
local s = exports.pd_taxi:devState()
for _, t in pairs(s.taxis or {{}}) do if (t.r == s.me or t.c == s.me) and t.t and NetworkDoesNetworkIdExist(t.t) then
  local e = GetEntryPositionOfDoor(NetworkGetEntityFromNetworkId(t.t), {door}) return {{ e.x, e.y }} end end
return false""")
    if not spot:
        return False
    spot = [spot[k] for k in sorted(spot, key=int)] if isinstance(spot, dict) else spot
    for _ in range(2):
        r = subprocess.run([str(ROOT / ".venv/Scripts/python.exe"), str(ROOT / "tools/fivem/walk.py"), "to", f"{spot[0]},{spot[1]},0.35",
                            "--pace", "walk"], capture_output=True, text=True, timeout=90)
        if r.returncode == 0:
            return True
        # stopped short against the cab: within 3 m is still well inside the carjack's 6 m reach
        left = lua(f"local p = GetEntityCoords(PlayerPedId()) return #(vector2(p.x, p.y) - vector2({spot[0]}, {spot[1]}))")
        if left < 3.0:
            print(f"  (stopped {left:.1f} m from the entry point)")
            return True
    print("  walk:", (r.stdout + r.stderr).strip()[-400:])
    return False


def to_door(veh_bone):
    """Walk (the pad, walk.py) to a door of the cab: veh_bone is the door's bone name."""
    spot = lua(f"""
local s = exports.pd_taxi:devState()
for _, t in pairs(s.taxis or {{}}) do if (t.r == s.me or t.c == s.me) and t.t and NetworkDoesNetworkIdExist(t.t) then
  local v = NetworkGetEntityFromNetworkId(t.t) local b = GetEntityBoneIndexByName(v, '{veh_bone}')
  local c = GetWorldPositionOfEntityBone(v, b) local side = GetOffsetFromEntityGivenWorldCoords(v, c.x, c.y, c.z)
  local out = GetOffsetFromEntityInWorldCoords(v, side.x + (side.x < 0 and -0.9 or 0.9), side.y, 0.0)
  return {{ out.x, out.y, GetEntityHeading(v) }} end end
return false""")
    if not spot:
        return False
    spot = [spot[k] for k in sorted(spot, key=int)] if isinstance(spot, dict) else spot
    for _ in range(2):                       # the pad sometimes isn't taken on the first try
        r = subprocess.run([str(ROOT / ".venv/Scripts/python.exe"), str(ROOT / "tools/fivem/walk.py"), "to", f"{spot[0]},{spot[1]},0.4",
                            "--pace", "walk"], capture_output=True, text=True, timeout=90)
        if r.returncode == 0:
            break
    if r.returncode != 0:
        print("  walk:", (r.stdout + r.stderr).strip()[-400:])
    return r.returncode == 0


JACKLOG = """
JACK_LOG = {} local t0 = GetGameTimer()
CreateThread(function()
  local veh, drv, ped = VEH, DRV, PlayerPedId()
  while GetGameTimer() - t0 < 10000 do
    local seat = GetPedInVehicleSeat(veh, -1)
    local who = seat == ped and 'ME' or (seat == drv and 'driver' or (seat == 0 and 'empty' or 'other'))
    local dc = GetEntityCoords(drv) local vc = GetOffsetFromEntityGivenWorldCoords(veh, dc.x, dc.y, dc.z)
    JACK_LOG[#JACK_LOG + 1] = string.format('%5d seat=%s jacking=%s beingJacked=%s enterTask=%s driverHP=%d driverOff=%.1f,%.1f owner=%s locks=%d',
      GetGameTimer() - t0, who, tostring(IsPedJacking(ped)), tostring(IsPedBeingJacked(drv)), tostring(GetIsTaskActive(ped, 160)),
      GetEntityHealth(drv), vc.x, vc.y, tostring(NetworkHasControlOfEntity(drv)), GetVehicleDoorLockStatus(veh))
    Wait(100)
  end
end)
return true
"""


def dedupe(lines):
    out, last = [], None
    for ln in lines:
        key = ln[6:]
        if key != last:
            out.append(ln)
        last = key
    return out


def case_jack():
    """Tap F at the driver's door: theirs makes the driver one that can't be dragged out."""
    base = fresh()
    cab = call_cab()
    check("jack: the cab came", cab is not None)
    if not cab:
        return
    check("jack: walked to the driver's door", to_entry(0))
    lua(JACKLOG.replace("VEH", str(cab["veh"])).replace("DRV", str(cab["drv"])))
    keys("f:150", "wait:9000")
    log = lua("return table.concat(JACK_LOG or {}, '\\n')")
    print("  " + "\n  ".join(dedupe(log.split("\n"))))
    r = mine()
    check("jack: the driver is still at the wheel", r and r.get("driverIn"), json.dumps(r)[:200])
    check("jack: the player isn't in the driver's seat", r and not r.get("meDriver"))
    lua("local p = PlayerPedId() if IsPedInAnyVehicle(p, false) then TaskLeaveAnyVehicle(p, 0, 16) end Wait(2500) return true")
    diff = normal.changed(base, normal.snapshot())
    check("jack: back to normal afterwards", not diff, json.dumps(diff))


def ride():
    """Call a cab, hold F at the back door, wait in the back seat with the meter up. Returns the baseline."""
    base = fresh()
    cab = call_cab()
    if not cab:
        check("ride: the cab came", False)
        return None
    to_entry(2)
    keys("f:1500", "wait:6000")
    r = wait_for(lambda r: r.get("meIn"), 15, "the player in the back")
    check("ride: in the back seat", r is not None, json.dumps(r and r.get("M"))[:200])
    return base if r else None


def cam_state():
    s = normal.snapshot()
    m = lua("return exports.pd_taxi:devState().M")
    return s, m


def case_change(fp=False):
    """Choose a destination, ride, then change it mid-ride: the meter camera must hand back to the game camera."""
    base = ride()
    if base is None:
        return
    global FP
    FP = fp
    if fp:      # first person in the car: the view V cycles to (vehicle zoom level 4, their VEHICLE_ZOOM_LEVEL_BONNET)
        lua("SetFollowVehicleCamViewMode(4) return true")
        s, m = cam_state()
        print(f"  first person: vehView={s['vehView']} vehZoom={s['vehZoom']} M.cam={m.get('cam')}")
    keys("a:150", "wait:800", "a:150", "wait:800", "enter:150", "wait:3000")       # the first press is the camera, the second steps
    s, m = cam_state()
    check("change: first choice made", m and m.get("selected"), json.dumps(m)[:200])
    check("change: game camera back after the first choice", not s["scriptCam"], f"scriptCam={s['scriptCam']} zoom={s['vehZoom']} M.cam={m.get('cam')}")
    if fp:      # their first choice puts the view back to what it stored (1): back into first person with V
        for _ in range(5):
            if normal.snapshot()["vehView"] == 4:
                break
            keys("v:150", "wait:1000")
        print(f"  V back to first person: vehView={normal.snapshot()['vehView']}")
    keys("wait:6000", "d:150", "wait:800", "d:150", "wait:800")
    s, m = cam_state()
    check("change: the meter camera shows while choosing", s["scriptCam"], f"scriptCam={s['scriptCam']} zoom={s['vehZoom']}")
    keys("enter:150", "wait:3000")
    s, m = cam_state()
    check("change: game camera back after changing destination", not s["scriptCam"], f"scriptCam={s['scriptCam']} zoom={s['vehZoom']} M.cam={m.get('cam')} stored={m.get('stored')}")
    keys("wait:6000")                                                              # past their 5 s choice timer
    s, m = cam_state()
    check("change: still the game camera 6 s later", not s["scriptCam"], f"scriptCam={s['scriptCam']} zoom={s['vehZoom']}")
    # A change started and left to time out (no Enter): their timer puts the camera back.
    keys("d:150", "wait:800", "d:150", "wait:7000")
    s, m = cam_state()
    check("change: game camera back after a change left to time out", not s["scriptCam"], f"scriptCam={s['scriptCam']} zoom={s['vehZoom']} M.cam={m.get('cam')}")
    out_of_cab(base)


def out_of_cab(base):
    keys("backspace:150", "wait:6000", "f:150", "wait:5000")      # Stop, then out
    r = mine()
    check("out: the player is out of the cab", r and not r.get("meIn"), json.dumps(r)[:150])
    time.sleep(2.0)
    # The player's own view choice (V) is theirs to keep: only the first-person case changes it.
    diff = normal.changed(base, normal.snapshot(), allow={"footView", "vehView", "vehZoom"} if FP else ())
    check("out: back to normal after the ride", not diff, json.dumps(diff))


def case_keys():
    """Keys a player presses in the back for no reason: each must leave the ride as it was."""
    base = ride()
    if base is None:
        return
    keys("a:150", "wait:800", "a:150", "wait:800", "enter:150", "wait:4000")
    for name, steps in (("V (camera)", ("v:150", "wait:1500", "v:150", "wait:1500", "v:150", "wait:1500", "v:150", "wait:1500")),
                        ("M (interaction menu)", ("m:150", "wait:1500", "backspace:150", "wait:1500")),
                        ("Up (phone)", ("up:150", "wait:2000", "backspace:150", "wait:1500")),
                        ("E", ("e:150", "wait:2000")),
                        ("G", ("g:150", "wait:2000")),
                        ("Tab (weapon wheel)", ("tab:600", "wait:1500"))):
        before = normal.snapshot()
        keys(*steps)
        after = normal.snapshot()
        r = mine()
        diff = normal.changed(before, after, allow={"vehView", "vehZoom"} if name.startswith("V") else ())
        check(f"keys: {name} leaves the ride as it was", r and r.get("meIn") and not diff, json.dumps(diff))
    out_of_cab(base)


def case_change_fp():
    """The same change of destination, riding in first person (the vehicle view V cycles to, zoom level 4)."""
    try:
        case_change(fp=True)
    finally:
        lua("SetFollowVehicleCamViewMode(1) SetFollowVehicleCamZoomLevel(1) return true")


CASES = {"jack": case_jack, "change": case_change, "change_fp": case_change_fp, "keys": case_keys}

if __name__ == "__main__":
    names = [a for a in sys.argv[1:] if a in CASES] or list(CASES)
    for n in names:
        print(f"== {n}", flush=True)
        try:
            CASES[n]()
        except Exception as e:  # noqa: BLE001
            check(f"{n}: ran without error", False, repr(e))
    OUT.write_text(json.dumps(RESULTS, indent=1))
    print(f"{sum(r['ok'] for r in RESULTS)}/{len(RESULTS)} passed")
