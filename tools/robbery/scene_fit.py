"""Does the clerk fit where Rockstar's till scene stands him, at each post that runs it on a till of the map
(needs a connected client)? A till by a wall put him inside the wall (the barbers', 2026-11-29: "she disappeared
then came back inside the wall"). Stands the player in front of the post, then tries the post's main till where
the map has it and moved along its counter (up to 0.6 m out towards the customer, up to 0.6 m to either side; never
turned: Joe, 2026-11-29, "rotating the till 90 degrees looks ridiculous"), and for each says whether:

  - the till still sits on the counter top (five points of its foot on a surface at its own height, and nothing
    on the counter in the way of the move);
  - the clerk fits where their hold-up anim starts him (holdup_victim_20s about the till: floor 0.75-1.3 m under
    his root, the till in sight over the counter and at chest height, no wall within 0.3 m behind or beside him);
  - a robber fits where he empties it by hand (the post's reach behind it; their rob_till hands only reach
    0.3-0.4 m in front of the root).

    python tools/robbery/scene_fit.py [posts...]      (default: every post that isn't a store)

Writes tools/robbery/raw/scene_fit.json ({ post: { till, tries: [ { side, out, counter, clerk, robber } ] } });
build.py puts the smallest move that fits all three in stores.tsv (`side`, `out`; nothing where the till fits as
it stands), and pd_robbery stands the till there (client/tills.lua).
"""
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE.parent / "fivem")]
from devexec import devexec  # noqa: E402

TSV = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_robbery" / "data" / "stores.tsv"
OUT = HERE / "raw" / "scene_fit.json"
SIDES = (-0.6, -0.5, -0.4, -0.3, -0.2, -0.1, 0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6)
OUTS = (0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6)

FIT = """
local clerkZ, reach = %f, %f
local sides, outs = { %s }, { %s }
local DICT, ANIM = 'mp_am_hold_up', 'holdup_victim_20s'
RequestAnimDict(DICT)
local deadline = GetGameTimer() + 8000
local m
repeat
    local t = exports.pd_robbery:devTills()
    m = t and t.tills[1]
    if m and m.main and HasAnimDictLoaded(DICT) and IsInteriorReady(GetInteriorAtCoords(m.origin.x, m.origin.y, m.origin.z)) then break end
    m = nil
    Wait(250)
until GetGameTimer() > deadline
if not m then return false end
m.origin = m.mapOrigin or m.origin     -- where the map has it, not where a move of ours (in the data now) put it
Wait(1500)      -- the interior's collision
local me = PlayerPedId()
local function los(a, b)
    local ray = StartExpensiveSynchronousShapeTestLosProbe(a.x, a.y, a.z, b.x, b.y, b.z, 1 | 16, me, 7)
    local _, hit, at = GetShapeTestResult(ray)
    return hit == 1 and at or nil
end
local function flat(v) return vec3(v.x, v.y, 0.0) end
-- Does somebody fit at s (his root, about a metre over the floor), working the till at o? A string says why not.
local function fits(s, o)
    local f = los(s, vec3(s.x, s.y, s.z - 1.6))
    if not f or s.z - f.z < 0.75 or s.z - f.z > 1.3 then return ('floor %%s'):format(f and ('%%.2f'):format(s.z - f.z) or 'none') end
    -- a hit by the till is the counter top it stands on
    for _, z in ipairs({ { o.z + 0.25, o.z + 0.25 }, { s.z + 0.4, o.z + 0.45 } }) do
        local hit = los(vec3(s.x, s.y, z[1]), vec3(o.x, o.y, z[2]))
        if hit and #(flat(hit) - flat(o)) > 0.45 then return ('blocked %%.2f from the till'):format(#(flat(hit) - flat(o))) end
    end
    local d = flat(o) - flat(s)
    d = d / #d
    for _, dir in ipairs({ { -d.x, -d.y }, { d.y, -d.x }, { -d.y, d.x } }) do
        for _, z in ipairs({ -0.3, 0.4 }) do
            local a = vec3(s.x, s.y, s.z + z)
            local hit = los(a, a + vec3(dir[1] * 0.3, dir[2] * 0.3, 0.0))
            if hit then return ('wall %%.2f'):format(#(hit - a)) end
        end
    end
    return true
end
-- Does the till sit on the counter at o (its bottom), facing h (radians), slid there from the map till's spot?
local function onCounter(o, h)
    local fx, fy, rx, ry = -math.sin(h), math.cos(h), math.cos(h), math.sin(h)
    for _, p in ipairs({ { 0, 0 }, { 0.17, 0.13 }, { -0.17, 0.13 }, { 0.17, -0.13 }, { -0.17, -0.13 } }) do
        local x, y = o.x + rx * p[1] + fx * p[2], o.y + ry * p[1] + fy * p[2]
        -- from just over the counter top: a probe from higher up stops on the map till standing there
        local hit = los(vec3(x, y, o.z + 0.06), vec3(x, y, o.z - 0.3))
        if not hit or math.abs(hit.z - o.z) > 0.04 then return ('foot %%s'):format(hit and ('%%.2f'):format(hit.z - o.z) or 'none') end
    end
    -- its body clear of the counter: from its middle out to its front and sides, low down (their scene till moved
    -- 0.2 m out at the salon came through the reception desk's front panel, 2026-11-29)
    for _, z in ipairs({ 0.04, 0.12 }) do
        local mid = vec3(o.x, o.y, o.z + z)
        -- (their scene till runs 0.28 m out in front of its origin and 0.2 m to the sides, rounded low down)
        for _, d in ipairs({ { fx * 0.22, fy * 0.22 }, { rx * 0.16, ry * 0.16 }, { -rx * 0.16, -ry * 0.16 } }) do
            if los(mid, mid + vec3(d[1], d[2], 0.0)) then return 'through the counter' end
        end
    end
    local from = m.origin + vec3(0.0, 0.0, 0.12)
    if #(flat(o) - flat(m.origin)) > 0.01 and los(from, o + vec3(0.0, 0.0, 0.12)) then return 'something on the counter' end
    return true
end
local out = { till = { x = m.origin.x, y = m.origin.y, z = m.origin.z, heading = m.heading, model = m.model }, tries = {} }
local h = math.rad(m.heading)
local fx, fy, rx, ry = -math.sin(h), math.cos(h), math.cos(h), math.sin(h)     -- towards the customer; to its right
for _, side in ipairs(sides) do
    for _, o_ in ipairs(outs) do
        local o = vec3(m.origin.x + rx * side + fx * o_, m.origin.y + ry * side + fy * o_, m.origin.z)
        local s = GetAnimInitialOffsetPosition(DICT, ANIM, o.x, o.y, clerkZ - 0.02, 0.0, 0.0, m.heading - 180.0, 0.0, 2)
        local rob = vec3(o.x - fx * reach, o.y - fy * reach, clerkZ)
        out.tries[#out.tries + 1] = { side = side, out = o_, counter = onCounter(o, h), clerk = fits(s, o), robber = fits(rob, o),
            at = { x = o.x, y = o.y }, start = { x = s.x, y = s.y } }
    end
end
return out
"""


def posts():
    out = {}
    for line in TSV.read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "post":
            reach = float(f[39]) if len(f) > 39 and f[39] not in ("", "-") else 0.5
            out[int(f[1])] = {"kind": f[2], "clerk": tuple(float(v) for v in f[10:14]), "reach": reach}
    return out


def listed(v):
    """The bridge sends a Lua array as { "1": ..., "2": ... }."""
    return [v[k] for k in sorted(v, key=int)] if isinstance(v, dict) else v


def choose(row):
    """The smallest move where the till sits on the counter and the clerk and a robber fit: (side, out). None when
    no try fits."""
    good = [t for t in listed(row["tries"]) if t["counter"] is True and t["clerk"] is True and t["robber"] is True]
    if not good:
        return None
    best = min(good, key=lambda t: (round(t["side"] ** 2 + t["out"] ** 2, 4), abs(t["side"])))
    return best["side"], best["out"]


def main():
    known = posts()
    ids = [int(a) for a in sys.argv[1:]] or [p for p in sorted(known) if known[p]["kind"] not in ("247", "gas", "liquor")]
    result = json.loads(OUT.read_text()) if OUT.exists() else {}
    for post in ids:
        subprocess.run([sys.executable, str(HERE / "drive.py"), "goto", str(post)], capture_output=True, timeout=120)
        c = known[post]["clerk"]
        r = devexec(FIT % (c[2], known[post]["reach"], ", ".join(str(v) for v in SIDES), ", ".join(str(v) for v in OUTS)),
                    timeout=40.0)
        row = r.get("values", [None])[0] if r.get("ok") else None
        if not row:
            print(post, "no till" if r.get("ok") else r, flush=True)
            continue
        row["tries"] = listed(row["tries"])
        result[str(post)] = row
        first = next(t for t in row["tries"] if t["side"] == 0 and t["out"] == 0)
        pick = choose(row)
        print(post, "as it stands:", first["counter"], "|", first["clerk"], "|", first["robber"], "->",
              f"side {pick[0]} out {pick[1]}" if pick else "NOTHING FITS", flush=True)
        OUT.parent.mkdir(exist_ok=True)
        OUT.write_text(json.dumps(result, indent=1, sort_keys=True))


if __name__ == "__main__":
    main()
