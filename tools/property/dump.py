"""Read from the game what Rockstar's property scripts ask the game about (needs a connected client).

    python tools/property/dump.py elements   every inside position of every apartment shell, as the shipped
                                             game keeps them (GET_BASE_ELEMENT_LOCATION_FROM_METADATA_BLOCK, by
                                             its hash: no name in this runtime) -> raw/elements.json
    python tools/property/dump.py labels     the English text of every label the property data names
                                             -> raw/labels.json

Rockstar's script source keeps the same positions as debug tables (GET_*BASE_ELEMENT_LOCATION_FOR_GENERATING_XML);
their release build reads the metadata instead, so the metadata is what rockstar.py answers with, and the report
compares the two.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402

# The metadata blocks the classic apartments use (ELEMENT_LOC_BLOCK in their commands_misc.sch):
# 0 the high-end base (PROPERTY_HIGH_APT_1), 1 the heists-era high-end (PROPERTY_BUS_HIGH_APT_1),
# 2 and 3 the stilt houses (bases B and A), 4 the custom apartments (PROPERTY_CUSTOM_APT_1_BASE).
BLOCKS = [0, 1, 2, 3, 4]
MAX_ELEMENT = 1013

ELEMENTS = r"""
local block, maxEl = %d, %d
local out = {}
for el = 0, maxEl do
    local found, loc, rot = Citizen.InvokeNative(0x8fbc59b07727a89e, Citizen.PointerValueVector(),
        Citizen.PointerValueVector(), el, block, Citizen.ReturnResultAnyway())
    if found and found ~= 0 then
        out[#out + 1] = { el, loc.x, loc.y, loc.z, rot.x, rot.y, rot.z }
    end
end
return out
"""


def rows_of(value) -> list:
    if isinstance(value, list):
        return value
    if isinstance(value, dict):
        return [value[k] for k in sorted(value, key=int)]
    return []


def cmd_elements() -> None:
    blocks = {}
    for block in BLOCKS:
        rows = rows_of(live.lua(ELEMENTS % (block, MAX_ELEMENT), timeout=60))
        table = {}
        for row in rows:
            row = rows_of(row)
            el = int(row[0])
            table[str(el)] = [round(float(x), 4) for x in row[1:7]]
        blocks[str(block)] = table
        print(f"block {block}: {len(table)} elements")
    out = HERE / "raw" / "elements.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(json.dumps({"blocks": blocks}, indent=1, sort_keys=True).encode("utf-8"))
    print(f"-> {out}")


LABELS = r"""
local out = {}
for _, label in ipairs(json.decode(%s)) do
    if DoesTextLabelExist(label) then out[label] = GetLabelText(label) end
end
return out
"""


def cmd_labels() -> None:
    import rockstar  # noqa: E402  (only for the list of labels the data names)
    names = sorted(rockstar.labels_used())
    found = {}
    for i in range(0, len(names), 300):
        part = names[i:i + 300]
        got = live.lua(LABELS % json.dumps(json.dumps(part)), timeout=60)
        if isinstance(got, dict):
            found.update(got)
    out = HERE / "raw" / "labels.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(json.dumps(found, indent=1, sort_keys=True, ensure_ascii=False).encode("utf-8"))
    print(f"{len(found)} of {len(names)} labels have text -> {out}")


def main() -> None:
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "elements":
        cmd_elements()
    elif cmd == "labels":
        cmd_labels()
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
