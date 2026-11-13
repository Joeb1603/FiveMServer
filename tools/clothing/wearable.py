"""Ask the game which clothes it really lets a freemode ped wear, and save the refused ones.

    python tools/clothing/wearable.py        both sexes, every sold slot (needs a connected client)

Some items are "valid" and have shop data and names, yet SetPedComponentVariation / SetPedPropIndex
refuse them on this game build: the ped keeps its old top while the arms change, which looks like the
wrong body. build_catalog.py leaves out everything listed in tools/clothing/wearable.json.
Runs on the hidden audit ped (tools/fivem/snippets/clothing_studio.lua), one sex at a time.
"""
import json
from pathlib import Path

from audit import ROOT, devexec, studio
from rules import SOLD_SLOTS

OUT = Path(__file__).with_name("wearable.json")
SNIPPET = (ROOT / "tools/fivem/snippets/clothing_wearable.lua").read_text(encoding="utf-8")


def main() -> None:
    result = {"note": "drawable:texture pairs the game refuses to put on (tools/clothing/wearable.py)"}
    for sex in ("m", "f"):
        studio("setup", sex=json.dumps(sex))
        try:
            result[sex] = {}
            for slot in (*SOLD_SLOTS, "c3", "c7", "c8"):  # plus the arms, neck and under-layer tops bring
                for _ in range(3):  # the server now and then misses a request; ask again
                    r = devexec(f"WEAR_SLOT={json.dumps(slot)} " + SNIPPET, timeout=120)
                    if r.get("ok") or "no reply" not in str(r.get("error")):
                        break
                if not r.get("ok"):
                    raise SystemExit(f"{sex} {slot}: {r.get('error')}")
                v = r["values"][0]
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
