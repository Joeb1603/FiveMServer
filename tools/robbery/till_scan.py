"""List what stands at each post's till (needs a connected client): stands the player in front of the post,
then lists every object within RADIUS of the post's till spot (model name, position, heading, interior) and
the floor under the clerk's spot. For finding each shop's till model and where its scene goes.

    python tools/robbery/till_scan.py [posts...] [--radius 3.5]     (default: every post)

Writes tools/robbery/raw/till_scan.json ({ post: { floor, objects: [...] } }).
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
OUT = HERE / "raw" / "till_scan.json"

SCAN = """
local t = vector3(%f, %f, %f)
local clerk = vector3(%f, %f, %f)
local radius = %f
local deadline = GetGameTimer() + 8000
local found
repeat
    found = {}
    for _, o in ipairs(GetGamePool('CObject')) do
        local c = GetEntityCoords(o)
        if #(c - t) < radius then
            local h = GetEntityHeading(o)
            found[#found + 1] = { name = GetEntityArchetypeName(o), model = GetEntityModel(o) & 0xFFFFFFFF,
                x = c.x, y = c.y, z = c.z, h = h, dist = #(c - t), net = NetworkGetEntityIsNetworked(o) and true or false,
                interior = GetInteriorFromEntity(o) }
        end
    end
    if #found > 0 then break end
    Wait(250)
until GetGameTimer() > deadline
local ok, ground = GetGroundZFor_3dCoord(clerk.x, clerk.y, clerk.z + 0.5, false)
table.sort(found, function(a, b) return a.dist < b.dist end)
return { floor = ok and ground or false, objects = found, interior = GetInteriorAtCoords(t.x, t.y, t.z) }
"""


def posts():
    out = {}
    for line in TSV.read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "post":
            out[int(f[1])] = {"till": tuple(float(v) for v in f[18:22]), "clerk": tuple(float(v) for v in f[10:14])}
    return out


def main():
    args = sys.argv[1:]
    radius = 3.5
    if "--radius" in args:
        i = args.index("--radius")
        radius = float(args[i + 1])
        del args[i:i + 2]
    known = posts()
    ids = [int(a) for a in args] or sorted(known)
    result = json.loads(OUT.read_text()) if OUT.exists() else {}
    for post in ids:
        subprocess.run([sys.executable, str(HERE / "drive.py"), "goto", str(post)], capture_output=True, timeout=120)
        t, c = known[post]["till"], known[post]["clerk"]
        r = devexec(SCAN % (t[0], t[1], t[2], c[0], c[1], c[2], radius), timeout=25.0)
        row = r.get("values", [None])[0] if r.get("ok") else None
        if not row:
            print(post, "failed", r)
            continue
        objects = row.get("objects") or []
        if isinstance(objects, dict):   # the bridge sends a Lua array as { "1": ..., "2": ... }
            objects = [objects[k] for k in sorted(objects, key=int)]
        row["objects"] = objects
        result[str(post)] = row
        names = sorted({o["name"] or hex(o["model"]) for o in row["objects"]})
        print(post, "floor", row["floor"], "|", ", ".join(names))
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_text(json.dumps(result, indent=1, sort_keys=True))


if __name__ == "__main__":
    main()
