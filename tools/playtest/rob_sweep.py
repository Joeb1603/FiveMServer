"""Hold up every pd_robbery post and record how the clerk acts it out, then empty every other till of the shop by
hand (2026-11-29: the tills are found on the map, client/tills.lua) and photograph each one's drawer."""
import json
import math
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/robbery"), str(ROOT / "tools/clothing"), str(ROOT / "tools/fivem")]
import drive  # noqa: E402
import live  # noqa: E402

OUT = Path(__file__).with_name("out") / "rob_sweep"
OUT.mkdir(parents=True, exist_ok=True)
TSV = drive.TSV

POSTS = {}
for line in TSV.read_text(encoding="utf-8").splitlines():
    f = line.split("\t")
    if f[0] == "post":
        n = lambda i: float(f[i])  # noqa: E731
        POSTS[int(f[1])] = {"kind": f[2], "area": f[4], "scene": f[6] != "-" and f[2] in ("247", "liquor", "ltd"),
                            "bag": [n(14), n(15), n(16)], "till": [n(18), n(19), n(20), n(21)]}

PROBE = """
local s = exports.pd_robbery:devState() if not s then return false end
local g = GlobalState['pdRob:' .. s.post] local ped = g and g.net and NetworkGetEntityFromNetworkId(g.net) or 0
local me = GetEntityCoords(PlayerPedId())
local r = { state = s.state, phase = s.scenePhase, bagVis = s.bagVisible, tillProp = s.tillProp, ctrl = s.control }
if ped ~= 0 and DoesEntityExist(ped) then
  local c = GetEntityCoords(ped) r.cx, r.cy, r.cz, r.h = c.x, c.y, c.z, GetEntityHeading(ped)
  r.toMe = (math.deg(math.atan(-(me.x - c.x), me.y - c.y)) - r.h + 540) % 360 - 180
  r.scene = IsEntityPlayingAnim(ped, 'mp_am_hold_up', 'holdup_victim_20s', 3) and 1 or 0
  r.tillLoop = IsEntityPlayingAnim(ped, 'oddjobs@shop_robbery@rob_till', 'loop', 3) and 1 or 0
  r.wary = IsEntityPlayingAnim(ped, 'mp_am_hold_up', 'wary_loop', 3) and 1 or 0
  r.handsup = GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_HANDS_UP')) < 2 and 1 or 0
  r.ragdoll = IsPedRagdoll(ped) and 1 or 0
end
if s.bagCoords then r.bx, r.by, r.bz = s.bagCoords.x, s.bagCoords.y, s.bagCoords.z end
r.scene2 = g and g.scene2 or nil
local t = exports.pd_robbery:devTills()
if t and t.tills[1] then r.tills, r.mainStandIn, r.mainHidden = #t.tills, t.tills[1].main and t.tills[1].standIn, t.tills[1].hidden end
r.open = g and g.open
return r
"""


def probe():
    try:
        return live.lua(PROBE, timeout=15.0)
    except Exception as e:  # noqa: BLE001
        return {"err": str(e)}


def one(pid):
    p = POSTS[pid]
    rec = {"post": pid, "kind": p["kind"], "area": p["area"], "samples": []}
    rec["goto"] = drive.run(["goto", str(pid)])
    drive.run(["safe"])
    drive.run(["wanted", "0"])
    cash0 = drive.run(["cash"])
    drive.run(["arm"])
    time.sleep(1.0)
    rec["wary"] = probe()
    drive.run(["aim", "60000"])
    t0 = time.time()
    shot = False
    while time.time() - t0 < 60:
        s = probe()
        s["t"] = round(time.time() - t0, 1)
        rec["samples"].append(s)
        if not shot and s.get("state") == "emptying" and t0 + 6 < time.time():
            try:
                drive.run(["view"])
                time.sleep(0.6)
                path = OUT / f"post{pid:02d}_mid.jpg"
                live.screenshot().save(path, quality=80)
                drive.run(["unview"])
            except Exception as e:  # noqa: BLE001
                rec["shotErr"] = str(e)
            shot = True
        if s.get("state") in ("handsup", "flee", "attack", "dead"):
            break
        time.sleep(1.0)
    time.sleep(2.0)
    rec["end"] = probe()
    try:
        drive.run(["view"])
        time.sleep(0.5)
        live.screenshot().save(OUT / f"post{pid:02d}_end.jpg", quality=80)
        drive.run(["unview"])
    except Exception as e:  # noqa: BLE001
        rec["shotErr2"] = str(e)
    rec["bagReach"] = live.lua(BAG_REACH, timeout=15.0)
    rec["take"] = drive.run(["take"])
    rec["cash"] = [cash0, drive.run(["cash"])]
    rec["wantedAfter"] = drive.run(["wanted"])
    rec["byHand"] = by_hand(pid)
    drive.run(["wanted", "0"])
    drive.run(["unarm"])
    drive.run(["reopen", str(pid)])
    time.sleep(2.0)
    rec["afterReopen"] = live.lua(AFTER, timeout=15.0)
    return rec


# Where the bag ended up: on the floor (not fallen through it, not on a counter), and in reach of the robber where
# he stands (nothing between him and it at knee height). The throw is turned towards him where theirs lands out of
# reach (client/holdup.lua, 2026-11-29).
BAG_REACH = """
local me = PlayerPedId()
local p = GetEntityCoords(me)
local b = GetClosestObjectOfType(p.x, p.y, p.z, 10.0, joaat('p_poly_bag_01_s'), false, false, false)
if b == 0 then return { bag = false } end
local c = GetEntityCoords(b)
local ray = StartExpensiveSynchronousShapeTestLosProbe(p.x, p.y, p.z - 0.6, c.x, c.y, c.z + 0.3, 1 | 16, me, 7)
local _, hit = GetShapeTestResult(ray)
local fz = p.z - 1.0
return { bag = true, x = c.x, y = c.y, z = c.z, aboveFloor = c.z - fz, fromMe = #(vec3(c.x, c.y, 0.0) - vec3(p.x, p.y, 0.0)), blocked = hit == 1 }
"""

TILLS = "local t = exports.pd_robbery:devTills() return t and t.tills or {}"

# Behind the till (half a metre on the clerk's side), E there through the dev hook, the scene, then what is left.
GRAB = """
local i = %d
local t = exports.pd_robbery:devTills().tills[i]
local post = exports.pd_robbery:devTills().post
local h = math.rad(t.heading)
local ped = PlayerPedId()
local x, y = t.origin.x + 0.5 * math.sin(h), t.origin.y - 0.5 * math.cos(h)
SetEntityCoords(ped, x, y, t.origin.z, false, false, false, false)
Wait(800)
local ok = exports.pd_robbery:devTill(i)
Wait(7500)
local g = GlobalState['pdRob:' .. post]
local after = exports.pd_robbery:devTills().tills[i]
return { ok = ok, state = g.tills and g.tills[t.key], open = g.open and g.open[t.key], standIn = after.standIn, hidden = after.hidden }
"""

# Nothing of a robbery left once the shop has reopened: no scene till, every map till shown.
AFTER = """
local t = exports.pd_robbery:devTills()
local left = 0
for _, x in ipairs(t and t.tills or {}) do if x.standIn or x.hidden then left = left + 1 end end
return { leftovers = left }
"""


def by_hand(pid):
    out = []
    tills = live.lua(TILLS, timeout=15.0) or []
    if isinstance(tills, dict):
        tills = [tills[k] for k in sorted(tills, key=int)]
    for i, till in enumerate(tills, start=1):
        if till.get("main"):
            continue
        cash0 = drive.run(["cash"])
        r = live.lua(GRAB % i, timeout=25.0)
        r["key"] = till["key"]
        r["cash"] = [cash0, drive.run(["cash"])]
        o = till["origin"]
        try:
            live.lua(f"OFF=nil X={o['x']} Y={o['y']} Z={o['z'] + 0.1} HEIGHT=1.0\n" + (ROOT / "tools/fivem/snippets/topcam.lua").read_text(), timeout=10.0)
            time.sleep(1.5)
            live.screenshot().save(OUT / f"post{pid:02d}_till{i}.jpg", quality=80)
            live.lua("OFF=true\n" + (ROOT / "tools/fivem/snippets/topcam.lua").read_text(), timeout=10.0)
        except Exception as e:  # noqa: BLE001
            r["shotErr"] = str(e)
        out.append(r)
    return out


def main():
    ids = [int(a) for a in sys.argv[1:]] or sorted(POSTS)
    results = OUT / "results.jsonl"
    for pid in ids:
        try:
            rec = one(pid)
        except Exception as e:  # noqa: BLE001
            rec = {"post": pid, "fatal": str(e)}
        with results.open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec) + "\n")
        print(pid, rec.get("end", rec.get("fatal")), flush=True)


main()
