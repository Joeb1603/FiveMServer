"""Every till of every shop, from the game itself, against what pd_robbery finds (2026-12-11).

Joe found a checkout that couldn't be robbed, and the sweeps never could have: they only empty the tills our own
code finds (client/tills.lua: the models of Regions.TILLS inside the post's region). This goes to every post and
lists every object within 30 m whose model is any till-like model of the game's archives (found by name with
tools/fivem/gamefile.ps1, not our list), then what the post's own code found. A till the game has that the post
doesn't list is a checkout that can't be robbed.

    python tools/playtest/till_audit.py [post ids]     -> tools/playtest/out/till_audit.json, and a summary
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/robbery"), str(ROOT / "tools/clothing"), str(ROOT / "tools/fivem")]
import drive  # noqa: E402
import live  # noqa: E402

OUT = Path(__file__).with_name("out") / "till_audit.json"

# Every drawable in the game's archives whose name looks like a till, a register or a card reader
# (gamefile.ps1 -Find over .ydr/.yft/.ydd, 2026-12-11), not only the five of Regions.TILLS.
MODELS = ["prop_till_01", "prop_till_01_dam", "prop_till_02", "prop_till_03", "p_till_01_s", "v_53_shop_till",
          "v_53_till", "v_ret_gc_cashreg", "ch_prop_casino_till_01a", "vw_prop_casino_till", "po1_07_cardreader01",
          "po1_07_cardreader02"]

POSTS = {}
for line in drive.TSV.read_text(encoding="utf-8").splitlines():
    f = line.split("\t")
    if f[0] == "post":
        POSTS[int(f[1])] = {"kind": f[2], "area": f[4], "till": [float(f[18]), float(f[19]), float(f[20])]}

SCAN = """
local models = %s
local byHash = {} for _, m in ipairs(models) do byHash[joaat(m)] = m end
local tx, ty, tz = %f, %f, %f
local found = {}
for _, obj in ipairs(GetGamePool('CObject')) do
  local name = byHash[GetEntityModel(obj)]
  if name then
    local c = GetEntityCoords(obj)
    local d = #(c - vector3(tx, ty, tz))
    if d < 30.0 then
      found[#found + 1] = { model = name, x = c.x, y = c.y, z = c.z, d = d, heading = GetEntityHeading(obj),
        interior = GetInteriorFromEntity(obj), room = GetRoomKeyFromEntity(obj), visible = IsEntityVisible(obj),
        networked = NetworkGetEntityIsNetworked(obj) and true or false, mission = IsEntityAMissionEntity(obj) and true or false }
    end
  end
end
local t = exports.pd_robbery:devTills()
return { found = found, post = t and t.post or false, tills = t and t.tills or {} }
"""


def scan(pid):
    p = POSTS[pid]
    drive.run(["goto", str(pid)])
    drive.run(["safe"])
    best = None
    for _ in range(4):                       # the interior streams in late after a teleport: take the fullest look
        live.lua("Wait(1500) return true", timeout=10.0)
        r = live.lua(SCAN % (json.dumps(MODELS).replace("[", "{").replace("]", "}"), *p["till"]), timeout=20.0)
        for k in ("found", "tills"):         # Lua lists come back as {"1": ...} objects
            if r and isinstance(r.get(k), dict):
                r[k] = [r[k][i] for i in sorted(r[k], key=int)]
        if r and (best is None or len(r["found"]) >= len(best["found"])):
            best = r
    return best


def main():
    ids = [int(a) for a in sys.argv[1:]] or sorted(POSTS)
    old = json.loads(OUT.read_text()) if OUT.exists() else {}
    for pid in ids:
        r = scan(pid)
        old[str(pid)] = {"kind": POSTS[pid]["kind"], "area": POSTS[pid]["area"], **(r or {"err": "no answer"})}
        OUT.write_text(json.dumps(old, indent=1))
        rep = old[str(pid)]
        listed = [(t.get("mapOrigin") or t.get("origin")) for t in rep.get("tills", [])]
        print(f"post {pid:2} {rep['kind']:7} {rep['area'][:22]:22} near={rep.get('post')} game={len(rep.get('found', []))} "
              f"ours={len(listed)} models={sorted({f['model'] for f in rep.get('found', [])})}", flush=True)


if __name__ == "__main__":
    main()
