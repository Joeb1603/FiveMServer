"""Read from the game what Rockstar's website code asks the game about (needs a connected client).

    python tools/phone/dump.py vehicles    the game's DLC vehicle list (GET_NUM_DLC_VEHICLES, GET_DLC_VEHICLE_DATA:
                                           model, lock hash, name hash, cost, label, locked) -> raw/vehicles.json
    python tools/phone/dump.py labels      the English text of every label the phone and browser data name
                                           -> raw/labels.json (for the report)

The DLC vehicle data struct (scrShopVehicleData) is read from Lua by passing string.rep('\\0', 256):
lock hash @0, name hash @8, cost @16, text label @24.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402

VEHICLES = r"""
local out, n = {}, GetNumDlcVehicles()
for i = 0, n - 1 do
    local model = GetDlcVehicleModel(i)
    local buf = string.rep('\0', 256)
    local ok = Citizen.InvokeNative(0x33468EDC08E371F6, i, buf, Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger())
    local lock = string.unpack('<i4', buf, 1)
    local name = string.unpack('<i4', buf, 9)
    local cost = string.unpack('<i4', buf, 17)
    local label = buf:sub(25, 56):match('^[^%z]*')
    out[#out + 1] = { index = i, hash = model, model = GetDisplayNameFromVehicleModel(model), lock = lock, name = name,
                      cost = cost, label = label, locked = lock ~= 0 and IsContentItemLocked(lock) == 1 }
end
return out
"""


def cmd_vehicles() -> None:
    rows = live.lua(VEHICLES, timeout=60)
    if not isinstance(rows, list):
        rows = [rows[k] for k in sorted(rows, key=int)] if isinstance(rows, dict) else []
    out = HERE / "raw" / "vehicles.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(json.dumps({"dlc": rows}, indent=1, sort_keys=True).encode("utf-8"))
    print(f"{len(rows)} DLC vehicles -> {out}")


def labels_used() -> list:
    found = set()

    def walk(x):
        if isinstance(x, list):
            if len(x) >= 2 and x[0] == "l" and isinstance(x[1], str):
                found.add(x[1])
            for y in x:
                walk(y)
        elif isinstance(x, dict):
            for y in x.values():
                walk(y)

    data = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_phone" / "data"
    for name in ("phone.json", "web.json"):
        walk(json.loads((data / name).read_text(encoding="utf-8")))
    return sorted(l for l in found if l and l != "PD_ZONE")


def cmd_labels() -> None:
    labels = labels_used()
    text = {}
    for start in range(0, len(labels), 150):
        part = labels[start:start + 150]
        lua = ("local out = {} for _, l in ipairs(" + json.dumps(part).replace("[", "{").replace("]", "}") +
               ") do out[l] = DoesTextLabelExist(l) and GetLabelText(l) or false end return out")
        text.update(live.lua(lua, timeout=60))
    out = HERE / "raw" / "labels.json"
    out.write_bytes(json.dumps(text, indent=1, sort_keys=True, ensure_ascii=False).encode("utf-8"))
    print(f"{len(text)} labels, {sum(1 for v in text.values() if v is False)} not in the game's text -> {out}")


if __name__ == "__main__":
    {"vehicles": cmd_vehicles, "labels": cmd_labels}[sys.argv[1]]()
