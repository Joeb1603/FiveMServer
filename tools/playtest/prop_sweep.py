"""Walk into and out of every pd_property building (front door and garage on foot) with real keys."""
import json
import math
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/clothing"), str(ROOT / "tools/fivem")]
import live  # noqa: E402

OUT = Path(__file__).with_name("out") / "prop_sweep"
OUT.mkdir(parents=True, exist_ok=True)
DATA = json.loads((ROOT / "txData/Qbox_F38BD9.base/resources/[custom]/pd_property/data/property.json").read_text(encoding="utf-8"))
PROPS = DATA["properties"]


def keys(*steps):
    subprocess.run([sys.executable, str(ROOT / "tools/fivem/input.py"), *steps], capture_output=True, timeout=60)


def lua(code, target="first", timeout=30.0):
    return live.lua(code, target=target, timeout=timeout)


def v(d):
    return d["x"], d["y"], d["z"]


OBJS = """
local cx, cy, cz = %f, %f, %f local out = {}
for _, o in ipairs(GetGamePool('CObject')) do
  local c = GetEntityCoords(o)
  if #(c - vector3(cx, cy, cz)) < 6.0 then
    local m = GetEntityModel(o)
    out[#out + 1] = string.format('%%d@%%.1f,%%.1f,%%.1f h%%.0f v%%d', m, c.x, c.y, c.z, GetEntityHeading(o), IsEntityVisible(o) and 1 or 0)
  end
end
table.sort(out) return out
"""

STATE = "local s = exports.pd_property:devState() return {stage = s.stage, part = s.part, interior = s.interior, menu = s.menu and s.menu.title or false, rows = s.menu and s.menu.index or false}"

GROUND = """local p = PlayerPedId() local c = GetEntityCoords(p)
local h = StartExpensiveSynchronousShapeTestLosProbe(c.x, c.y, c.z, c.x, c.y, c.z - 3.0, 1, p, 0) local _, hit, pos = GetShapeTestResult(h)
return {x = c.x, y = c.y, z = c.z, below = hit == 1 and (c.z - pos.z) or -1, dead = IsEntityDead(p), vis = IsEntityVisible(p), frozen = IsEntityPositionFrozen(p),
 cam = IsCamRendering(GetRenderingCam()) and 1 or 0, faded = IsScreenFadedOut() and 1 or 0}"""


def wait_stage(want, secs):
    t = time.time()
    while time.time() - t < secs:
        s = lua(STATE)
        if s and s.get("stage") == want:
            return s, round(time.time() - t, 1)
        time.sleep(0.5)
    return lua(STATE), None


_wait_stage = wait_stage


def wait_stage(want, secs):  # noqa: F811
    """'busy' also counts once the player is already inside (a garage on foot is only a fade); 'inside' waits
    for the interior too."""
    t = time.time()
    while time.time() - t < secs:
        s = lua(STATE)
        st = s and s.get("stage")
        ok = {"busy": st in ("busy", "inside"), "inside": st == "inside" and bool(s.get("interior"))}.get(want, st == want)
        if ok:
            return s, round(time.time() - t, 1)
        time.sleep(0.4)
    return lua(STATE), None


def place(x, y, z, heading):
    lua(f"""local p = PlayerPedId() SetEntityCoordsNoOffset(p, {x}, {y}, {z} + 1.0, false, false, false) SetEntityHeading(p, {heading} + 0.0)
        local t = GetGameTimer() + 6000 while not HasCollisionLoadedAroundEntity(p) and GetGameTimer() < t do RequestCollisionAtCoord({x}, {y}, {z}) Wait(50) end
        local ok, gz = GetGroundZFor_3dCoord({x}, {y}, {z} + 1.5, false) if ok then SetEntityCoordsNoOffset(p, {x}, {y}, gz, false, false, false) end
        SetGameplayCamRelativeHeading(0.0) Wait(800) return true""")


def walk_into(locate, back=3.5):
    a, b = v(locate["vpos1"]), v(locate["vpos2"])
    cx, cy, cz = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2, min(a[2], b[2])
    hd = locate["fenterheading"]
    r = math.radians(hd)
    fx, fy = -math.sin(r), math.cos(r)
    place(cx - fx * back, cy - fy * back, cz, hd)
    return cx, cy, cz


def one(building, pid):
    p = PROPS[str(pid)]
    st = lua(STATE)
    if st and st.get("stage") != "outside":
        lua("exports.pd_property:devMenu('back') return true")
        lua("SetEntityHealth(PlayerPedId(), 0) return true")
        time.sleep(8)
    rec = {"building": building, "property": pid, "name": p["tl_propertyname"], "runs": []}
    lua("local id = tonumber(GetPlayers()[1]) exports.pd_property:devClear(id) Wait(500) return exports.pd_property:devGrant(id, %d)" % pid, target="server")
    time.sleep(1.5)
    ents = p["entrance"]
    for ei in sorted(k for k in ents if "locatedetails" in ents[k]):
        ent = ents[ei]
        part = "garage" if ent["itype"] == 2 else "house"
        run = {"entrance": int(ei), "part": part}
        cx, cy, cz = walk_into(ent["locatedetails"])
        before = lua(OBJS % (cx, cy, cz))
        keys("w:2500")
        s, t = wait_stage("busy", 4)
        run["walkTriggered"] = t is not None
        if t is None:
            # Their blue buzzer circle instead.
            lua(f"return exports.pd_property:devGoto({pid}, {ei})")
            s, t = wait_stage("busy", 6)
            run["buzzerTriggered"] = t is not None
        time.sleep(2.5)
        try:
            live.screenshot().save(OUT / f"b{building:02d}_e{ei}_in.jpg", quality=70)
        except Exception as e:  # noqa: BLE001
            run["shotErr"] = str(e)
        s, t = wait_stage("inside", 30)
        run["inside"] = s
        run["inTime"] = t
        time.sleep(1.5)
        run["inGround"] = lua(GROUND)
        if t is None:
            rec["runs"].append(run)
            continue
        # Walk to the exit (house: exits['0']; garage: the door to the apartment).
        loc = p["house"]["exits"]["0"]["autoexitloc"] if (s.get("part") == "house" and p.get("house", {}).get("exits")) else p["garage"]["autoexittoapart"]
        walk_into(loc, back=2.5)
        keys("w:1500")
        time.sleep(1.0)
        m = lua(STATE)
        run["exitMenu"] = m
        if not m.get("menu"):
            run["exitMenuByWalk"] = False
            lua("return exports.pd_property:devExitMenu()")
            time.sleep(0.8)
            m = lua(STATE)
        run["menuRows"] = lua("return exports.pd_property:devMenu('state')")
        # Exit Apartment is row 1; in the garage of a house the street is row 2.
        if s.get("part") == "garage" and p.get("house", {}).get("exits") and not DATA["tables"]["IS_PROPERTY_ONLY_A_GARAGE"].get(str(pid)):
            keys("down")
        keys("enter")
        s2, t2 = wait_stage("outside", 30)
        run["outTime"] = t2
        time.sleep(3.0)
        try:
            live.screenshot().save(OUT / f"b{building:02d}_e{ei}_out.jpg", quality=70)
        except Exception:  # noqa: BLE001
            pass
        run["outGround"] = lua(GROUND)
        after = lua(OBJS % (cx, cy, cz))
        run["objsMissing"] = sorted(set(before or []) - set(after or []))
        run["objsNew"] = sorted(set(after or []) - set(before or []))
        rec["runs"].append(run)
    return rec


def main():
    bymin = {}
    for k, e in PROPS.items():
        b = e["ibuildingid"]
        bymin[b] = min(bymin.get(b, 999), int(k))
    wanted = [int(a) for a in sys.argv[1:]] or sorted(bymin)
    res = OUT / "results.jsonl"
    for b in wanted:
        try:
            rec = one(b, bymin[b])
        except Exception as e:  # noqa: BLE001
            rec = {"building": b, "fatal": str(e)}
        with res.open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec) + "\n")
        print(b, json.dumps(rec)[:300], flush=True)
    lua("local id = tonumber(GetPlayers()[1]) exports.pd_property:devClear(id) return true", target="server")


main()
