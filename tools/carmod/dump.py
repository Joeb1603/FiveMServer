"""Ask the running game what it knows about cars and their mods (needs a connected client; read-only).

    python tools/carmod/dump.py cars       every vehicle model: class and kind, mod kit and its type,
                                           every mod slot with its options and their labels, wheel type,
                                           liveries, extras, size
    python tools/carmod/dump.py colours    the game's paint lists (per paint type: name and colour index),
                                           wheel rims per wheel type, and the English text of every label
                                           the dump found
    python tools/carmod/dump.py labels L1 L2...   the English text of extra labels (added to the dump)
    python tools/carmod/dump.py menus      the English text of every label the walked menus use (after crawl.py all)

Writes tools/carmod/raw/dump.json.gz (committed: rockstar.py and build.py read it, so a rebuild needs no
client). Each car is made as a hidden, frozen, local vehicle high above the sea and deleted again.
"""
import gzip
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402

OUT = HERE / "raw" / "dump.json.gz"
SLOTS = 50          # mod slots 0..49 (11-16 performance, 17-22 toggles, 23/24 wheels, 25-49 newer body slots)
BATCH = 6

LUA_CAR = """
local out = {}
local function make(name)
    local h = joaat(name)
    if not IsModelInCdimage(h) or not IsModelAVehicle(h) then return { missing = true } end
    RequestModel(h)
    local t = 0
    while not HasModelLoaded(h) and t < 400 do Wait(10); t = t + 1 end
    if not HasModelLoaded(h) then return { noload = true } end
    local v = CreateVehicle(h, -2400.0, -2400.0, 1200.0, 0.0, false, false)
    local t2 = 0
    while not DoesEntityExist(v) and t2 < 100 do Wait(10); t2 = t2 + 1 end
    if not DoesEntityExist(v) then SetModelAsNoLongerNeeded(h); return { nocreate = true } end
    FreezeEntityPosition(v, true)
    SetEntityVisible(v, false, false)
    SetEntityCollision(v, false, false)
    local e = { hash = h & 0xFFFFFFFF, class = GetVehicleClass(v), display = GetDisplayNameFromVehicleModel(h),
        make = GetMakeNameFromVehicleModel and GetMakeNameFromVehicleModel(h) or '',
        car = IsThisModelACar(h) and true or false, bike = IsThisModelABike(h) and true or false,
        quad = IsThisModelAQuadbike(h) and true or false, bicycle = IsThisModelABicycle(h) and true or false,
        boat = IsThisModelABoat(h) and true or false, heli = IsThisModelAHeli(h) and true or false,
        plane = IsThisModelAPlane(h) and true or false, train = IsThisModelATrain(h) and true or false,
        jetski = IsThisModelAJetski(h) and true or false, amphib = (IsThisModelAnAmphibiousCar and IsThisModelAnAmphibiousCar(h)) and true or false,
        convertible = IsVehicleAConvertible(v, false) and true or false,
        seats = GetVehicleModelNumberOfSeats(h), kits = GetNumModKits(v), slots = {}, extras = {} }
    local mn, mx = GetModelDimensions(h)
    e.size = { mn.x, mn.y, mn.z, mx.x, mx.y, mx.z }
    if e.kits > 0 then SetVehicleModKit(v, 0) end
    e.kitType = GetVehicleModKitType(v)
    e.wheelType = GetVehicleWheelType(v)
    e.livery = GetVehicleLiveryCount(v)
    e.livery2 = GetVehicleRoofLiveryCount(v)
    e.windowTint = GetVehicleWindowTint(v)
    e.colourBits = GetVehicleColoursWhichCanBeSet(v)
    e.roofLivery = GetVehicleRoofLiveryCount(v)
    e.neonOk = true
    e.plateType = GetVehicleNumberPlateTextIndex(v)
    for x = 0, 14 do if DoesExtraExist(v, x) then e.extras[#e.extras + 1] = x end end
    for s = 0, %d - 1 do
        local n = e.kits > 0 and GetNumVehicleMods(v, s) or 0
        if n > 0 then
            local labels = {}
            for i = 0, n - 1 do labels[#labels + 1] = GetModTextLabel(v, s, i) or '' end
            e.slots['s' .. s] = { n = n, name = GetModSlotName(v, s) or '', labels = labels }
            if s == 14 then           -- horns: their menu sorts them by the mod's identifier hash
                local ids = {}
                for i = 0, n - 1 do ids[#ids + 1] = GetVehicleModIdentifierHash(v, s, i) end
                e.slots['s' .. s].ids = ids
            end
        end
    end
    if e.livery > 0 then
        e.liveries = {}
        for i = 0, e.livery - 1 do e.liveries[#e.liveries + 1] = GetLiveryName(v, i) or '' end
    end
    local _, c2 = GetVehicleColours(v)
    e.colours = { GetVehicleColours(v) }
    DeleteEntity(v)
    SetModelAsNoLongerNeeded(h)
    return e
end
for _, name in ipairs({%s}) do out[name] = make(name) end
return out
"""

LUA_COLOURS = """
local h = joaat('sultan')
RequestModel(h)
local t = 0
while not HasModelLoaded(h) and t < 400 do Wait(10); t = t + 1 end
local v = CreateVehicle(h, -2400.0, -2400.0, 1200.0, 0.0, false, false)
FreezeEntityPosition(v, true); SetEntityVisible(v, false, false); SetEntityCollision(v, false, false)
SetVehicleModKit(v, 0)
local out = { paints = {} }
for kind = 0, 6 do
    local list = {}
    for i = 0, GetNumModColors(kind, true) - 1 do
        SetVehicleModColor_1(v, kind, i, 0)
        local c1 = GetVehicleColours(v)
        list[#list + 1] = { name = GetVehicleModColor_1Name(v, false) or '', index = c1 }
    end
    out.paints['p' .. kind] = list
end
DeleteEntity(v)
SetModelAsNoLongerNeeded(h)
return out
"""

LUA_WHEELS = """
local out = {}
for _, name in ipairs({'sultan', 'bati'}) do
    local h = joaat(name)
    RequestModel(h)
    local t = 0
    while not HasModelLoaded(h) and t < 400 do Wait(10); t = t + 1 end
    local v = CreateVehicle(h, -2400.0, -2400.0, 1200.0, 0.0, false, false)
    FreezeEntityPosition(v, true); SetEntityVisible(v, false, false); SetEntityCollision(v, false, false)
    SetVehicleModKit(v, 0)
    local types = {}
    for wt = 0, 13 do
        SetVehicleWheelType(v, wt)
        local n = GetNumVehicleMods(v, 23)
        local labels = {}
        for i = 0, n - 1 do labels[#labels + 1] = GetModTextLabel(v, 23, i) or '' end
        local rear = {}
        if name == 'bati' then
            for i = 0, GetNumVehicleMods(v, 24) - 1 do rear[#rear + 1] = GetModTextLabel(v, 24, i) or '' end
        end
        types['t' .. wt] = { n = n, labels = labels, rear = rear }
    end
    out[name] = types
    DeleteEntity(v)
    SetModelAsNoLongerNeeded(h)
end
return out
"""

LUA_TEXT = """
local slot = 9
if not HasThisAdditionalTextLoaded('MOD_MNU', slot) then      -- the shop menu's own words
    RequestAdditionalText('MOD_MNU', slot)
    local t = 0
    while not HasThisAdditionalTextLoaded('MOD_MNU', slot) and t < 300 do Wait(10); t = t + 1 end
end
local out = {}
for _, l in ipairs({%s}) do
    if l ~= '' and DoesTextLabelExist(l) then out[l] = GetLabelText(l) end
end
return out
"""


def load() -> dict:
    return json.loads(gzip.decompress(OUT.read_bytes())) if OUT.exists() else {}


def save(data: dict) -> None:
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_bytes(gzip.compress(json.dumps(data, indent=0, sort_keys=True).encode("utf-8"), mtime=0))


def listed(value):
    """Lua arrays come back as {"1": a, "2": b}: put them back in order as lists (nested too)."""
    if isinstance(value, dict):
        if value and all(k.isdigit() for k in value):
            return [listed(value[k]) for k in sorted(value, key=int)]
        return {k: listed(v) for k, v in value.items()}
    if isinstance(value, list):
        return [listed(v) for v in value]
    return value


def quote(names) -> str:
    return ",".join(json.dumps(n) for n in names)


def cmd_cars() -> None:
    data = load()
    names = live.lua("local out = {} for i, n in ipairs(GetAllVehicleModels()) do out[i] = n end return out")
    names = sorted(set(names.values() if isinstance(names, dict) else names), key=str.lower)
    cars = data.get("cars", {})
    todo = [n for n in names if n.lower() not in cars or "colourBits" not in cars[n.lower()]
            or ("s14" in (cars[n.lower()].get("slots") or {}) and "ids" not in cars[n.lower()]["slots"]["s14"])]
    print(f"{len(names)} models, {len(todo)} to read")
    start = time.time()
    for i in range(0, len(todo), BATCH):
        batch = todo[i:i + BATCH]
        got = live.lua(LUA_CAR % (SLOTS, quote(batch)), timeout=60)
        for name in batch:
            cars[name.lower()] = listed(got.get(name, {"error": True}))
        if i // BATCH % 10 == 0:
            data["cars"] = cars
            save(data)
            print(f"  {i + len(batch)}/{len(todo)}  {time.time() - start:.0f}s")
    data["cars"] = cars
    data["build"] = int(live.lua("return GetGameBuildNumber()"))
    save(data)
    print(f"done: {len(cars)} cars")


def cmd_colours() -> None:
    data = load()
    data["paints"] = listed(live.lua(LUA_COLOURS, timeout=60)["paints"])
    data["wheels"] = listed(live.lua(LUA_WHEELS, timeout=60))
    data["consts"] = live.lua("return { plates = GetNumberOfVehicleNumberPlates(), tints = GetNumVehicleWindowTints() }")
    save(data)
    labels = set()
    for car in data.get("cars", {}).values():
        for slot in (car.get("slots") or {}).values():
            labels.update(slot["labels"])
            labels.add(slot["name"])
        labels.update(car.get("liveries", []))
        labels.add(car.get("display", ""))
        labels.add(car.get("make", ""))
    for kind in data["paints"].values():
        labels.update(p["name"] for p in kind)
    for car in data["wheels"].values():
        for wt in car.values():
            labels.update(wt["labels"])
            labels.update(wt["rear"])
    text(sorted(l for l in labels if l))


def text(labels) -> None:
    data = load()
    found = data.get("text", {})
    labels = [l for l in labels if l not in found]
    for i in range(0, len(labels), 300):
        found.update(live.lua(LUA_TEXT % quote(labels[i:i + 300]), timeout=60) or {})
    data["text"] = found
    save(data)
    print(f"{len(found)} labels with text")


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "cars":
        cmd_cars()
    elif command == "colours":
        cmd_colours()
    elif command == "labels":
        text(sys.argv[2:])
    elif command == "menus":                    # every label the walked menus use (after crawl.py all)
        found = set()
        for name in ("rs_menus.json.gz", "rs_menus_bennys.json.gz"):
            if not (HERE / name).exists():
                continue
            menus = json.loads(gzip.decompress((HERE / name).read_bytes()))
            for page in menus["pages"].values():
                found.add(page["title"] or "")
                for row in page["rows"].values():
                    found.update([row["label"], row["right"]])
        found.update(["ITEM_FREE", "ITEM_COST", "S_MO_01", "S_MO_05", "S_MO_06", "S_MO_07", "S_MO_08", "S_MO_09",
                      # Benny's: their confirmation, refusals and messages
                      "CMOD_SMOD_CONF", "CMOD_AFF_SM", "CMOD_HAVE", "CMOD_SUPERMOD2", "CMOD_FTRIG_S", "CMOD_FTRIG_WEB",
                      "CMOD_LOCK_SM", "CMOD_MOD_99_D", "CMOD_MOD_100_D", "SMOD_HYD_1"])
        text(sorted(l for l in found if l))
    else:
        print(__doc__)
