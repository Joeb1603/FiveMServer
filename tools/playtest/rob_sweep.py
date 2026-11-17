"""Hold up every pd_robbery post and record how the clerk acts it out."""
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
    rec["take"] = drive.run(["take"])
    rec["cash"] = [cash0, drive.run(["cash"])]
    rec["wantedAfter"] = drive.run(["wanted"])
    drive.run(["wanted", "0"])
    drive.run(["unarm"])
    drive.run(["reopen", str(pid)])
    return rec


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
