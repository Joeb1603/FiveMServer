"""Ask the running game what it knows about tattoos (needs a connected client; read-only).

    python tools/tattoo/dump.py items     the game's tattoo list for both freemode bodies (faction 3 male,
                                          4 female): every item's lock, collection, preset, cost, facing,
                                          update group and label, which body zone it sits on, and whether
                                          its content is locked
    python tools/tattoo/dump.py zones     after `rockstar.py pairs`: the zone of every base-game tattoo's
                                          collection/preset pair (their table names them, the game says
                                          whether the overlay exists and where)
    python tools/tattoo/dump.py labels    after `rockstar.py all`: the English text of every label the shop
                                          shows (tattoo names, zone rows, prompts)

All three write into tools/tattoo/raw/dump.json (committed: rockstar.py and build.py read it, so a plain
rebuild needs no client). Hashes are kept unsigned.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402

OUT = HERE / "raw" / "dump.json"
BATCH = 150

LUA_ITEMS = """
local function int(buf, o) return (string.unpack('<i4', buf, o + 1)) end
local function str(buf, o) return (buf:sub(o + 1, o + 32):match('^[^%%z]*')) end
local function yes(v) return v ~= nil and v ~= false and v ~= 0 end
local out = {}
for i = %d, %d do
    local buf = string.rep('\\0', 256)
    if yes(Citizen.InvokeNative(0xFF56381874F82086, %d, i, buf, Citizen.ReturnResultAnyway())) then
        local lock = int(buf, 0)
        local coll, preset = int(buf, 16), int(buf, 24)
        out['i' .. i] = { i = i, lock = lock & 0xFFFFFFFF, id = int(buf, 8), coll = coll & 0xFFFFFFFF,
            preset = preset & 0xFFFFFFFF, cost = int(buf, 32), facing = int(buf, 40), group = int(buf, 48) & 0xFFFFFFFF,
            label = str(buf, 56), zone = GetPedDecorationZoneFromHashes(coll, preset),
            locked = lock ~= 0 and yes(IsContentItemLocked(lock)) or false }
    end
end
return out
"""

LUA_ZONES = """
local out = {}
for _, p in ipairs({%s}) do
    out[(p[1] & 0xFFFFFFFF) .. ':' .. (p[2] & 0xFFFFFFFF)] = GetPedDecorationZoneFromHashes(p[1], p[2])
end
return out
"""

LUA_LABELS = """
local slot
for s = 0, 9 do
    if HasThisAdditionalTextLoaded('TAT_MNU', s) then slot = s break end
end
if not slot then
    for s = 0, 9 do
        if not HasAdditionalTextLoaded(s) then slot = s break end
    end
    RequestAdditionalText('TAT_MNU', slot)
    local deadline = GetGameTimer() + 5000
    while not HasThisAdditionalTextLoaded('TAT_MNU', slot) and GetGameTimer() < deadline do Wait(0) end
end
local out = {}
for _, l in ipairs({%s}) do
    if DoesTextLabelExist(l) then out[l] = GetLabelText(l) end
end
return out
"""

# The faction numbers of the two freemode bodies (TATTOO_FACTION_ENUM).
FACTIONS = {"m": 3, "f": 4}


def signed(value: int) -> int:
    value &= 0xFFFFFFFF
    return value - (1 << 32) if value >= (1 << 31) else value


def load() -> dict:
    return json.loads(OUT.read_text(encoding="utf-8")) if OUT.exists() else {}


def save(data: dict) -> None:
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_bytes(json.dumps(data, indent=1, sort_keys=True).encode("utf-8"))


def listed(value) -> list:
    if isinstance(value, list):
        return value
    return [value[k] for k in sorted(value or {}, key=lambda k: int(k.lstrip("i")))]


def cmd_items() -> None:
    data = load()
    data["items"] = {}
    for sex, faction in FACTIONS.items():
        count = live.lua(f"return Citizen.InvokeNative(0x278F76C3B0A8F109, {faction}, Citizen.ResultAsInteger())")
        items = []
        for start in range(0, count, BATCH):
            end = min(count, start + BATCH) - 1
            items += listed(live.lua(LUA_ITEMS % (start, end, faction), timeout=60))
        if len(items) != count:
            raise SystemExit(f"{sex}: the game listed {count} items, {len(items)} came back")
        data["items"][sex] = items
        print(f"{sex}: {count} items, {sum(1 for e in items if e['locked'])} locked, "
              f"{sum(1 for e in items if e['zone'] == 7)} without a zone")
    save(data)


def cmd_zones() -> None:
    pairs = json.loads((HERE / "rs_pairs.json").read_text(encoding="utf-8"))
    wanted = sorted({(p["coll"], p["preset"]) for p in pairs})
    data = load()
    zones = {}
    for start in range(0, len(wanted), BATCH):
        chunk = wanted[start:start + BATCH]
        zones.update(live.lua(LUA_ZONES % ",".join(f"{{{signed(c)},{signed(p)}}}" for c, p in chunk)) or {})
    data["zones"] = zones
    save(data)
    print(f"{len(zones)} pairs, {sum(1 for z in zones.values() if z != 7)} exist")


def cmd_labels() -> None:
    wanted = json.loads((HERE / "rs_labels.json").read_text(encoding="utf-8"))
    data = load()
    texts = {}
    for start in range(0, len(wanted), BATCH):
        chunk = wanted[start:start + BATCH]
        texts.update(live.lua(LUA_LABELS % ",".join(json.dumps(l) for l in chunk), timeout=60) or {})
    data["labels"] = texts
    save(data)
    print(f"{len(texts)} of {len(wanted)} labels have text")


if __name__ == "__main__":
    {"items": cmd_items, "zones": cmd_zones, "labels": cmd_labels}[sys.argv[1]]()
