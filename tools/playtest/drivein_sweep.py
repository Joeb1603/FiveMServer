"""Drive a car into a garage of each given property, as a player does, and report which drive-in played.

    .venv/Scripts/python.exe tools/playtest/drivein_sweep.py 1 5 7 35 38 40 42 23 29 17 8 73 [--model sultan]
        [--back 15] [--record] [--keep]

For each property: the player owns it for the test (pd_property's devGrant; given back after with devRevoke unless
the player owned it already), a car is put `--back` metres short of its first garage entrance, facing in, and the
virtual pad drives it at the entrance (walk.py: the stick steers, RT drives), so their own check starts the drive-in.
Then it waits for the drive-in to finish and logs pd_property's timeline (devDriveIn: start <kind>, cut, door open,
at A, door closed, faded out) and where the player ended up. With --record the whole sweep is one OBS recording and
every event carries its second in it (pull frames with record.py frames).

A property may carry its own distance back: `17:8`. Every car this run saves (player_vehicles ids above the highest
before it) is deleted again after its test, before the property is given back: otherwise the sale rule moves it into
the character's other garages, which then fill up (2026-12-07: the stilt house's garage refused the next test, full).
"""
import json
import math
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIVEM = ROOT / "tools" / "fivem"
PY = str(ROOT / ".venv" / "Scripts" / "python.exe")
BASE_PY = getattr(sys, "_base_executable", sys.executable)
DATA = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_property" / "data" / "property.json"
T0 = None


def log(event, **kw):
    t = round(time.time() - T0, 2) if T0 else None
    print(json.dumps({"t": t, "event": event, **kw}), flush=True)


def run(*args, timeout=180):
    r = subprocess.run([PY, *map(str, args)], cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    out = (r.stdout + r.stderr).strip().splitlines()
    return r.returncode, out[-1] if out else ""


def dev(code, target=None, timeout=30):
    # The base interpreter, not the venv's launcher: a timed-out launcher is killed but the python it started keeps
    # the pipes open, and the call never returns (seen 2026-12-07). One retry for a request the bridge never saw.
    args = [BASE_PY, str(FIVEM / "devexec.py"), code, "--timeout", str(timeout)]
    if target:
        args += ["--target", str(target)]
    for attempt in range(2):
        try:
            r = subprocess.run(args, cwd=ROOT, capture_output=True, text=True, timeout=timeout + 20)
        except subprocess.TimeoutExpired:
            log("devexec timed out", code=code[:80], attempt=attempt)
            continue
        try:
            return json.loads(r.stdout)["values"][0]
        except Exception:
            return r.stdout.strip()[-300:]
    return None


def srv(code):
    return dev("local src = tonumber(GetPlayers()[1]) " + code, target="server")


def run_db(sql):
    r = subprocess.run([BASE_PY, str(FIVEM / "db.py"), sql], cwd=ROOT, capture_output=True, text=True, timeout=60)
    return r.stdout


def db_max_id():
    out = run_db("SELECT MAX(id) AS m FROM player_vehicles")
    nums = [int(t) for t in out.replace("|", " ").split() if t.isdigit()]
    return nums[-1] if nums else 0


def garage_entrance(prop, n):
    ents = prop["entrance"]
    garages = [ents[k] for k in sorted(ents, key=int) if ents[k].get("itype") == 2]
    return garages[min(n, len(garages) - 1)] if garages else None


CAR_AT = """
local m = joaat(MODEL)
RequestModel(m) local t = GetGameTimer() + 5000 while not HasModelLoaded(m) and GetGameTimer() < t do Wait(0) end
local ped = PlayerPedId()
local old = GetVehiclePedIsIn(ped, false)
if old ~= 0 then SetEntityAsMissionEntity(old, true, true) DeleteVehicle(old) end
SetEntityCoords(ped, X, Y, Z + 1.0, false, false, false, false)
local t2 = GetGameTimer() + 3000
while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < t2 do Wait(0) end
Wait(500)
local v = CreateVehicle(m, X, Y, Z + 0.5, H, true, true)
SetVehicleOnGroundProperly(v)
SetPedIntoVehicle(ped, v, -1)
SetVehicleEngineOn(v, true, true, false)
SetGameplayCamRelativeHeading(0.0)
SetGameplayCamRelativePitch(-5.0, 1.0)
SetEntityProofs(ped, true, true, true, true, true, true, true, true)
return { net = VehToNet(v), at = GetEntityCoords(v) }
"""


def main():
    global T0
    args = sys.argv[1:]
    opts = {"--model": "sultan", "--back": "15", "--entrance": "0"}
    flags = set()
    props = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in opts:
            opts[a] = args[i + 1]
            i += 2
            continue
        if a.startswith("--"):
            flags.add(a)
        else:
            pid, _, back = a.partition(":")
            props.append((int(pid), float(back) if back else None))
        i += 1
    data = json.loads(DATA.read_text(encoding="utf-8"))
    if "--record" in flags:
        run(FIVEM / "record.py", "setup")
        run(FIVEM / "record.py", "start")
    T0 = time.time()
    baseline = db_max_id()
    log("baseline", max_vehicle_id=baseline)
    results = []
    for pid, own_back in props:
        prop = data["properties"][str(pid)]
        ent = garage_entrance(prop, int(opts["--entrance"]))
        if not ent:
            log("no garage entrance", property=pid)
            continue
        owned = srv(f"for _, e in ipairs(Player(src).state.pdOwned or {{}}) do if e.p == {pid} then return true end end return false")
        # Out of any instance first (a garage from the last test): straight out, no walk.
        st = dev("return exports.pd_property:devState()")
        if isinstance(st, dict) and st.get("stage") != "outside":
            srv("exports.pd_property:handOff(src) return 1")
            time.sleep(2)
        if owned is not True:
            ok = srv(f"return exports.pd_property:devGrant(src, {pid})")
            log("granted", property=pid, ok=ok)
            time.sleep(1)
        l = ent["locatedetails"]
        a, b = l["vpos1"], l["vpos2"]
        cx, cy = (a["x"] + b["x"]) / 2, (a["y"] + b["y"]) / 2
        h = l["fenterheading"]
        fx, fy = -math.sin(math.radians(h)), math.cos(math.radians(h))
        back = own_back or float(opts["--back"])
        sx, sy, sz = cx - back * fx, cy - back * fy, min(a["z"], b["z"]) + 0.5
        tx, ty = cx + 3 * fx, cy + 3 * fy
        car = dev(f"MODEL='{opts['--model']}' X,Y,Z,H={sx},{sy},{sz},{h} " + CAR_AT)
        log("car placed", property=pid, building=prop["building"] if "building" in prop else None, car=car)
        time.sleep(3)
        rc, last = run(FIVEM / "walk.py", "to", f"{tx},{ty},1.5", timeout=90)
        log("drove at entrance", property=pid, rc=rc, last=last)
        end = time.time() + 45
        d = None
        while time.time() < end:
            d = dev("local d = exports.pd_property:devDriveIn() local s = exports.pd_property:devState() "
                    "return { log = d.log, active = d.active, stage = s.stage, part = s.part, property = s.property }")
            if isinstance(d, dict) and d.get("stage") == "inside" and not d.get("active"):
                break
            if isinstance(d, dict) and d.get("stage") == "outside" and not d.get("active") and time.time() > end - 35:
                break
            time.sleep(1)
        timeline = []
        if isinstance(d, dict):
            lg = d.get("log") or {}
            rows = [lg[k] for k in sorted(lg, key=int)] if isinstance(lg, dict) else lg
            timeline = [(r["1"], r["2"]) if isinstance(r, dict) else tuple(r) for r in rows]
        res = {"property": pid, "timeline": timeline, "stage": d.get("stage") if isinstance(d, dict) else d,
               "part": d.get("part") if isinstance(d, dict) else None,
               "in": d.get("property") if isinstance(d, dict) else None}
        log("result", **res)
        results.append(res)
        time.sleep(4)
        if "--keep" not in flags:
            srv("exports.pd_property:handOff(src) return 1")
            time.sleep(2)
            run_db(f"DELETE FROM player_vehicles WHERE id > {baseline}")
            log("test cars deleted", above=baseline)
            if owned is not True:
                log("revoked", property=pid, ok=srv(f"return exports.pd_property:devRevoke(src, {pid})"))
    if "--record" in flags:
        rc, last = run(FIVEM / "record.py", "stop")
        log("recording", video=last)
    print(json.dumps(results, indent=1))


if __name__ == "__main__":
    main()
