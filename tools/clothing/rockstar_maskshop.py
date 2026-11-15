"""Ask Rockstar's clothes shop script about their mask shop (Vespucci Beach, interior type CLO_SHOP_AMB).

    python tools/clothing/rockstar_maskshop.py     -> maskshop.json

The same set-up as tools/robbery/rockstar_clothes.py (their GET_CLOTHES_SHOP_DATA through the gun
tooling's interpreter), for the shop kind that one leaves out: its shop coordinates, room, the
assistant's model and spot, and where the mask stand is (their GET_CLOTHES_SHOP_LOCATE_DATA, locate 0;
the hat and T-shirt stands there aren't used in GTA Online). Nothing is copied from the source.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "guns"), str(HERE)]
import rockstar as gunscript  # noqa: E402  (tools/guns/rockstar.py)

CLOTHES = "singleplayer/include/private/shops/clothes_shop_private.sch"


def main():
    gunscript.FILES.append(CLOTHES)
    gunscript.ENUM_FILES.extend([CLOTHES, "core/common/native/commands_extrametadata.sch"])
    ask = gunscript.Guns()
    amb = ask.enums["CLO_SHOP_AMB"]
    shops = []
    for name, value in sorted(ask.enums.items(), key=lambda item: item[1]):
        if not name.startswith("CLOTHES_SHOP_") or ask.call("GET_CLOTHES_SHOP_INTERIOR_TYPE", value) != amb:
            continue
        info = ask.ref()
        ask.run("GET_CLOTHES_SHOP_DATA", info, value)
        keeper = info.get()["sShopKeeper"]
        shops.append({"key": name, "coords": gunscript.vec(ask.call("GET_SHOP_COORDS", value)),
                      "room": info.get()["iRoomKey"] & 0xFFFFFFFF, "model": str(keeper["model"]),
                      "pos": gunscript.vec(keeper["vPosIdle"]), "heading": round(float(keeper["fHeadIdle"]) % 360.0, 3),
                      "stand": {"pos": [-1335.80, -1278.68, 4.85],
                                "box": [[-1336.664307, -1277.935181, 3.870959], [-1335.913574, -1279.899536, 5.841509]],
                                "width": 2.0}})
    (HERE / "maskshop.json").write_text(json.dumps({"shops": shops}, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(shops, indent=1))


if __name__ == "__main__":
    main()
