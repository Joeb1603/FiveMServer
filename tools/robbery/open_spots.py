"""Finds, at every post, a spot out in the open the clerk can be sent to (pd_robbery's "come out" order), by walking a
copy of them there in the game: customer's side of the till, clear floor, in sight of the counter, reached on foot.
Writes tools/robbery/open.json (post -> [x, y, z, heading], or null where nobody can get out), which build.py puts
in stores.tsv. Needs a connected client; about 12 s a post.
    python tools/robbery/open_spots.py [POST...]        only those posts: the others keep their answer"""
import json, sys
from pathlib import Path
HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing"), str(HERE.parent / "fivem")]
import drive, live  # noqa: E402

OUT = HERE / "open.json"
FIND = """
local N = %d
local s = GlobalState['pdRob:'..N]
local clerk = s and s.net and NetworkGetEntityFromNetworkId(s.net) or 0
if clerk == 0 then return { err = 'no clerk' } end
local me = PlayerPedId()
local c, h = vec3(%f, %f, %f), math.rad(%f)
local fx, fy, rx, ry = -math.sin(h), math.cos(h), math.cos(h), math.sin(h)
local list = {}
for f = 14, 40, 2 do for r = -30, 30, 3 do
  local x, y = c.x + fx*f/10 + rx*r/10, c.y + fy*f/10 + ry*r/10
  local ray = StartExpensiveSynchronousShapeTestLosProbe(x, y, c.z + 0.6, x, y, c.z - 1.6, 1|16, me, 7)
  local _, hit, at = GetShapeTestResult(ray)
  if hit == 1 and math.abs(at.z - (c.z - 1.0)) < 0.2 then
    local cap = StartShapeTestCapsule(x, y, at.z + 0.55, x, y, at.z + 1.6, 0.42, 1|16, me, 7)
    local st, chit repeat st, chit = GetShapeTestResult(cap) if st == 1 then Wait(0) end until st ~= 1
    if chit ~= 1 then
      local los = StartExpensiveSynchronousShapeTestLosProbe(x, y, c.z + 0.6, c.x, c.y, c.z + 0.6, 1|16, me, 7)
      local _, lhit = GetShapeTestResult(los)
      -- best: about 2.4 m out and 1.4 m to a side, so not where the robber stands
      if lhit ~= 1 then list[#list+1] = { x = x, y = y, z = at.z + 1.0, d = math.abs(f/10 - 2.4) + math.abs(math.abs(r/10) - 1.4) } end
    end
  end
end end
table.sort(list, function(a, b) return a.d < b.d end)
return { n = #list, list = { list[1], list[8], list[25], list[60], list[90], list[115], list[#list] } }
"""
WALK = """
local N = %d
local s = GlobalState['pdRob:'..N]
local clerk = NetworkGetEntityFromNetworkId(s.net)
local a, h = GetEntityCoords(clerk), GetEntityHeading(clerk)
local ped = ClonePed(clerk, false, false, true)
SetEntityCoordsNoOffset(ped, a.x, a.y, a.z, false, false, false) SetEntityHeading(ped, h)
SetEntityNoCollisionEntity(ped, clerk, false) SetEntityNoCollisionEntity(clerk, ped, false)
SetBlockingOfNonTemporaryEvents(ped, true) Wait(300)
local to = vec3(%f, %f, %f)
TaskFollowNavMeshToCoord(ped, to.x, to.y, to.z, 1.0, -1, 0.25, 0, 0.0)
local t, last, at, len, still = GetGameTimer(), a, a, 0.0, 0
while GetGameTimer() - t < 16000 do
  SetEntityNoCollisionEntity(ped, clerk, true) SetEntityNoCollisionEntity(ped, PlayerPedId(), true)
  Wait(100) at = GetEntityCoords(ped) len = len + #(at - last)
  still = #(at - last) < 0.02 and still + 1 or 0 last = at
  if #(at.xy - to.xy) < 0.5 or still > 25 then break end
end
local off = #(at.xy - to.xy)
DeleteEntity(ped)
return { off = off, len = len, ms = GetGameTimer() - t, dz = math.abs(at.z - to.z) }
"""


def main():
    P, out = drive.posts(), json.loads(OUT.read_text()) if OUT.exists() else {}
    for n in [int(a) for a in sys.argv[1:]] or sorted(P):
        x, y, z, h = P[n]["clerk"]
        import math
        a = math.radians(h)
        live.lua(drive.GOTO % (x - math.sin(a) * 2.7, y + math.cos(a) * 2.7, z, (h + 180) % 360))
        r = live.lua(FIND % (n, x, y, z, h))
        found, tries = None, []
        spots = r.get("list") or []
        for s in [c for c in (spots.values() if isinstance(spots, dict) else spots) if c]:
            w = live.lua(WALK % (n, s["x"], s["y"], s["z"]))
            tries.append((round(w["off"], 2), round(w["len"], 1), w["ms"]))
            if w["off"] < 0.6 and w["dz"] < 0.4 and w["len"] < 16:
                found = [round(s["x"], 2), round(s["y"], 2), round(s["z"], 2), round(math.degrees(math.atan2(-(x - s["x"]), y - s["y"])) % 360, 1)]
                break
        out[str(n)] = found
        print(n, r.get("n"), r.get("err", ""), found, tries, flush=True)
        OUT.write_bytes((json.dumps(dict(sorted(out.items(), key=lambda k: int(k[0]))), indent=0) + "\n").encode())


if __name__ == "__main__":
    main()
