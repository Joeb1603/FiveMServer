"""Ask Rockstar's clothes shop script where each shop's assistant stands.

    python tools/robbery/rockstar_clothes.py     -> rs_clothes.json

Their GET_CLOTHES_SHOP_DATA holds the assistant's model and spot for one shop of each interior and turns
it to every other shop of that kind (ALIGN_SHOP_COORD). It is run here for all 14 clothes shops through
the gun tooling's set-up of the same shop scripts (tools/guns/rockstar.py: same interpreter, same
natives), so nothing is copied from the source.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "guns"), str(HERE.parent / "clothing")]

import rockstar as gunscript  # noqa: E402  (tools/guns/rockstar.py)

CLOTHES = "singleplayer/include/private/shops/clothes_shop_private.sch"
KINDS = {"CLO_SHOP_LOW": "low", "CLO_SHOP_MID": "mid", "CLO_SHOP_HIGH": "high"}


def main():
    gunscript.FILES.append(CLOTHES)
    gunscript.ENUM_FILES.extend([CLOTHES, "core/common/native/commands_extrametadata.sch"])
    ask = gunscript.Guns()
    kinds = {ask.enums[name]: kind for name, kind in KINDS.items()}
    shops = []
    for name, value in sorted(ask.enums.items(), key=lambda item: item[1]):
        if not name.startswith("CLOTHES_SHOP_"):
            continue
        kind = kinds.get(ask.call("GET_CLOTHES_SHOP_INTERIOR_TYPE", value))
        if not kind:
            continue
        info = ask.ref()
        ask.run("GET_CLOTHES_SHOP_DATA", info, value)
        keeper = info.get()["sShopKeeper"]
        shops.append({"key": name, "kind": kind, "coords": gunscript.vec(ask.call("GET_SHOP_COORDS", value)),
                      "room": info.get()["iRoomKey"] & 0xFFFFFFFF, "model": str(keeper["model"]),
                      "pos": gunscript.vec(keeper["vPosIdle"]), "heading": round(float(keeper["fHeadIdle"]) % 360.0, 3)})
    (HERE / "rs_clothes.json").write_text(json.dumps({"shops": shops}, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    print(f"wrote rs_clothes.json: {len(shops)} shops")
    for shop in shops:
        print(f"  {shop['key']:22} {shop['kind']:5} {shop['model']:16} {shop['pos']} {shop['heading']}")


if __name__ == "__main__":
    main()
