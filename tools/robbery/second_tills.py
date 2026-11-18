"""Find each hold-up store's other till (needs a connected client). Ours (Joe, 2026-11-17: "if there are
multiple tills make the second one robbable by the player"): the stores' map has a second register next to the
one the clerk empties; this stands the player at each post, lists the till objects (prop_till_01/02/03) within
6 m of the post's till and keeps the ones more than 0.6 m from it. Writes tools/robbery/second_tills.json
({ post: [x, y, z, heading] }), which build.py turns into `till2` rows.

    python tools/robbery/second_tills.py [posts...]      (default: the 20 hold-up stores, 1-20)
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
OUT = HERE / "second_tills.json"

SCAN = """
local tx, ty, tz = %f, %f, %f
local t = vector3(tx, ty, tz)
local wanted = { [joaat('prop_till_01')] = true, [joaat('prop_till_02')] = true, [joaat('prop_till_03')] = true }
local deadline = GetGameTimer() + 6000
local found = {}
repeat
    found = {}
    for _, o in ipairs(GetGamePool('CObject')) do
        if wanted[GetEntityModel(o)] and not NetworkGetEntityIsNetworked(o) then
            local c = GetEntityCoords(o)
            if #(c - t) < 6.0 then found[#found + 1] = { c.x, c.y, c.z, GetEntityHeading(o), #(c - t) } end
        end
    end
    if #found > 0 then break end
    Wait(250)
until GetGameTimer() > deadline
return found
"""


def tills():
    out = {}
    for line in TSV.read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "post":
            out[int(f[1])] = (float(f[18]), float(f[19]), float(f[20]))
    return out


def main():
    posts = [int(a) for a in sys.argv[1:]] or list(range(1, 21))
    known = tills()
    result = json.loads(OUT.read_text()) if OUT.exists() else {}
    for post in posts:
        subprocess.run([sys.executable, str(HERE / "drive.py"), "goto", str(post)], capture_output=True, timeout=120)
        x, y, z = known[post]
        r = devexec(SCAN % (x, y, z), timeout=20.0)
        rows = r.get("values", [[]])[0] if r.get("ok") else []
        rows = [rows[k] for k in sorted(rows, key=int)] if isinstance(rows, dict) else rows
        rows = [[row[str(i)] for i in range(1, 6)] if isinstance(row, dict) else row for row in rows]
        others = [row for row in rows if row[4] > 0.6]
        others.sort(key=lambda o: o[4])
        if others:
            o = others[0]
            result[str(post)] = [round(o[0], 4), round(o[1], 4), round(o[2], 4), round(o[3], 2)]
        else:
            result.pop(str(post), None)
        print(post, "second till:", result.get(str(post)), f"({len(rows)} tills seen)")
    OUT.write_bytes((json.dumps(result, indent=1, sort_keys=True) + chr(10)).encode("utf-8"))


if __name__ == "__main__":
    main()
