"""Photograph every robbable counter with its clerk, to check by eye that he stands where he should.

    python tools/robbery/shopcheck.py            all posts
    python tools/robbery/shopcheck.py 3 7        some

Needs a connected client. Stands the player in front of each counter, waits for the clerk and tiles the
shots into tools/robbery/audit/posts_<n>.jpg (gitignored), twelve to a sheet, each labelled with its id.
Prints what the client reported for each post (state, whether the clerk is there, his heading).
"""
import json
import math
import sys
import time
from pathlib import Path

from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402

OUT = HERE / "audit"
TSV = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_robbery" / "data" / "stores.tsv"
STAND_BACK = 2.7     # metres in front of the clerk
PER_SHEET, COLUMNS = 12, 4

GOTO = """
local spot = vec4(%f, %f, %f, %f)
local ped = PlayerPedId()
FreezeEntityPosition(ped, true)
SetEntityCoordsNoOffset(ped, spot.x, spot.y, spot.z, false, false, false)
SetEntityHeading(ped, spot.w)
local deadline = GetGameTimer() + 8000
while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < deadline do
    RequestCollisionAtCoord(spot.x, spot.y, spot.z)
    Wait(50)
end
Wait(300)
FreezeEntityPosition(ped, false)
SetGameplayCamRelativeHeading(0.0)
SetGameplayCamRelativePitch(0.0, 1.0)
local state
deadline = GetGameTimer() + 9000
repeat
    Wait(250)
    state = exports.pd_robbery:devState()
until (state and state.clerk) or GetGameTimer() > deadline
Wait(1200)
return exports.pd_robbery:devState()
"""


def posts() -> dict:
    found = {}
    for line in TSV.read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "post":
            found[int(f[1])] = {"key": f[3], "area": f[4], "clerk": [float(v) for v in f[10:14]]}
    return found


def visit(post_id: int, post: dict):
    x, y, z, heading = post["clerk"]
    rad = math.radians(heading)
    spot = (x - math.sin(rad) * STAND_BACK, y + math.cos(rad) * STAND_BACK, z, (heading + 180.0) % 360.0)
    state = live.lua(GOTO % spot, timeout=30.0)
    shot = live.screenshot()
    return state, shot


def main(argv):
    all_posts = posts()
    ids = [int(a) for a in argv] or sorted(all_posts)
    live.keep_fed()
    OUT.mkdir(parents=True, exist_ok=True)
    shots = []
    for post_id in ids:
        state, shot = visit(post_id, all_posts[post_id])
        print(post_id, all_posts[post_id]["key"], json.dumps(state))
        small = shot.resize((shot.size[0] // 3, shot.size[1] // 3))
        ImageDraw.Draw(small).text((8, 6), f"{post_id} {all_posts[post_id]['key'][10:]} {all_posts[post_id]['area']}", fill=(255, 255, 0))
        shots.append(small)
        time.sleep(0.2)
    for sheet_index in range(0, len(shots), PER_SHEET):
        part = shots[sheet_index:sheet_index + PER_SHEET]
        width, height = part[0].size
        rows = (len(part) + COLUMNS - 1) // COLUMNS
        sheet = Image.new("RGB", (width * COLUMNS, height * rows))
        for index, small in enumerate(part):
            sheet.paste(small, ((index % COLUMNS) * width, (index // COLUMNS) * height))
        path = OUT / f"posts_{sheet_index // PER_SHEET + 1}.jpg"
        sheet.save(path, quality=88)
        print(path)


if __name__ == "__main__":
    main(sys.argv[1:])
