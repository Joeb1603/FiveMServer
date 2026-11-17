"""Ask the game which clothes it really lets a freemode ped wear, and save the refused ones.

    python tools/clothing/wearable.py            both sexes, every sold slot (needs a connected client)
    python tools/clothing/wearable.py c1 p0      only these slots, merged into what is there

Some items are "valid" and have shop data and names, yet SetPedComponentVariation / SetPedPropIndex
refuse them on this game build: the ped keeps its old top while the arms change, which looks like the
wrong body. build_catalog.py leaves out everything listed in tools/clothing/wearable.json.
Runs on the hidden audit ped (tools/fivem/snippets/clothing_studio.lua), one sex at a time.
"""
import json
import sys
from pathlib import Path

import live
from audit import studio
from build_catalog import ROOT
from rules import SELL_ONLY_BUILD, SOLD_SLOTS

OUT = Path(__file__).with_name("wearable.json")
SNIPPET = (ROOT / "tools/fivem/snippets/clothing_wearable.lua").read_text(encoding="utf-8")
# Every sold slot, plus the arms, neck and under-layer tops bring, and the masks (the mask shop).
ALL_SLOTS = (*SOLD_SLOTS, "c3", "c7", "c8", "c1")


def main() -> None:
    only = sys.argv[1:]
    result = json.loads(OUT.read_text(encoding="utf-8")) if only and OUT.exists() else {}
    result["note"] = "drawable:texture pairs the game refuses to put on (tools/clothing/wearable.py)"
    # rules.SELL_ONLY_BUILD: only the drawables that build had (a new top crashed the game on build 3889, ERR_GEN_MAP).
    old = None
    if SELL_ONLY_BUILD is not None:
        old = json.loads((OUT.parent / f"items_{SELL_ONLY_BUILD}.json").read_text(encoding="utf-8"))["drawables"]
    for sex in ("m", "f"):
        studio("setup", sex=json.dumps(sex))
        try:
            result.setdefault(sex, {})
            for slot in only or ALL_SLOTS:
                limit = f"WEAR_MAX={old[sex][slot]} " if old else "WEAR_MAX=nil "
                v = live.lua(f"WEAR_SLOT={json.dumps(slot)} " + limit + SNIPPET, timeout=180)
                refused = [x for x in v["refused"].split(",") if x]
                result[sex][slot] = refused
                print(f"{sex} {slot}: {v['tested']} tested, {len(refused)} refused (studio ped: {v['studio']})", flush=True)
        finally:
            studio("teardown")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        json.dump(result, f, indent=1)
    print(OUT)


if __name__ == "__main__":
    main()
