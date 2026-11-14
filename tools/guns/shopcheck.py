"""Photograph every Ammu-Nation with the wall open, to check by eye that the guns sit where they should
in each shop (their positions are worked out from one base shop per interior and turned to the others).

    python tools/guns/shopcheck.py            all 11 shops
    python tools/guns/shopcheck.py 3 7        some

Needs a connected client. Per shop: the pistol cabinet, a rifle on the main wall, a gun on the DLC wall,
the grenade cabinet and the armour rack, tiled into tools/guns/audit/shops/shop<id>.jpg (gitignored).
"""
import sys
import time
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402
import menu  # noqa: E402

OUT = HERE / "audit" / "shops"
VIEWS = [("WEAPON_PISTOL", 0), ("WEAPON_CARBINERIFLE", 0), ("WEAPON_SPECIALCARBINE", 0), ("WEAPON_GRENADE", 0), ("WEAPON_KNIFE", 0),
         (None, 1)]


def shoot() -> Image.Image:
    time.sleep(1.6)   # let the picked gun glide out and the camera settle
    return live.screenshot()


def check(shop: int) -> Path:
    shots = []
    state = menu.run("enter", [str(shop), "0"])
    if not str(state).startswith("menu=wall"):
        raise SystemExit(f"shop {shop}: could not start browsing ({state}); " + str(live.lua("return exports.pd_guns:devState().notice")))
    for key, locate in VIEWS:
        if locate == 1:
            menu.run("leave", [])
            state = menu.run("enter", [str(shop), "1"])
            if not str(state).startswith("menu=wall"):
                raise SystemExit(f"shop {shop}: could not open the armour rack ({state})")
        else:
            menu.run("goto", [key])
        shots.append(shoot())
    menu.run("leave", [])
    width, height = shots[0].size[0] // 2, shots[0].size[1] // 2
    sheet = Image.new("RGB", (width * 3, height * 2))
    for index, shot in enumerate(shots):
        sheet.paste(shot.resize((width, height)), ((index % 3) * width, (index // 3) * height))
    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / f"shop{shop}.jpg"
    sheet.save(path, quality=88)
    return path


if __name__ == "__main__":
    ids = [int(a) for a in sys.argv[1:]] or list(range(1, 12))
    live.keep_fed()
    for shop_id in ids:
        print(check(shop_id), flush=True)
