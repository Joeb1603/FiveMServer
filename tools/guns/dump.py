"""Ask the running game what it knows about weapons (needs a connected client; read-only).

    python tools/guns/dump.py weapons     the game's DLC weapon list (costs, clips, attachments) and the
                                          basic facts of every weapon the scripts name
    python tools/guns/dump.py catalogue   after rockstar.py catalogue: per sold weapon and attachment what
                                          the game says (does it take it, model, stat bars), and the English
                                          text of every label the shop shows

Both write into tools/guns/raw/dump.json (committed: rockstar.py and build.py read it, so a plain
rebuild needs no client). Weapons are keyed by their unsigned hash: names the scripts don't know
(weapons newer than the 2022 source) only exist as a hash here.
"""
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402
import rscript  # noqa: E402

OUT = HERE / "raw" / "dump.json"
BATCH = 40

LUA_HEAD = """
local function int(buf, o) return (string.unpack('<i4', buf, o + 1)) end
local function str(buf, o) return (buf:sub(o + 1, o + 32):match('^[^%%z]*')) end
local function yes(v) return v ~= nil and v ~= false and v ~= 0 end
"""

LUA_DLC = LUA_HEAD + """
local out = {}
for i = %d, %d do
    local buf = string.rep('\\0', 256)
    if yes(Citizen.InvokeNative(0x79923CD21BECE14E, i, buf, Citizen.ReturnResultAnyway())) then
        local e = { i = i, hash = int(buf, 8) & 0xFFFFFFFF, cost = int(buf, 24), ammoCost = int(buf, 32),
            ammoType = int(buf, 40) & 0xFFFFFFFF, clip = int(buf, 48), label = str(buf, 56), desc = str(buf, 88),
            tt = str(buf, 120), upper = str(buf, 152), comps = {} }
        for c = 0, GetNumDlcWeaponComponents(i) - 1 do
            local cb = string.rep('\\0', 256)
            if yes(Citizen.InvokeNative(0x6CF598A2957C2BF8, i, c, cb, Citizen.ReturnResultAnyway())) then
                e.comps['c' .. c] = { hash = int(cb, 24) & 0xFFFFFFFF, modType = int(cb, 0) & 0xFFFFFFFF,
                    isDefault = int(cb, 8), cost = int(cb, 40), label = str(cb, 48), desc = str(cb, 80) }
            end
        end
        out['w' .. i] = e
    end
end
return out
"""

LUA_FACTS = LUA_HEAD + """
local ped = PlayerPedId()
local out = {}
for _, h in ipairs({%s}) do
    local fact = { valid = yes(IsWeaponValid(h)) }
    if fact.valid then
        local hb = string.rep('\\0', 64)
        local hok = yes(Citizen.InvokeNative(0xD92C739EE34C9EBA, h, hb, Citizen.ReturnResultAnyway()))
        local _, maxAmmo = GetMaxAmmo(ped, h)
        fact.group = GetWeapontypeGroup(h) & 0xFFFFFFFF
        fact.clip = GetWeaponClipSize(h)
        fact.model = GetWeapontypeModel(h) & 0xFFFFFFFF
        fact.tints = GetWeaponTintCount(h)
        fact.ammoType = GetPedAmmoTypeFromWeapon(ped, h) & 0xFFFFFFFF
        fact.maxAmmo = maxAmmo
        fact.damageType = GetWeaponDamageType(h)
        if hok then fact.hud = { d = int(hb, 0), s = int(hb, 8), c = int(hb, 16), a = int(hb, 24), r = int(hb, 32) } end
    end
    out['h' .. (h & 0xFFFFFFFF)] = fact
end
return out
"""

LUA_COMPS = LUA_HEAD + """
local out = {}
for _, pair in ipairs({%s}) do
    local w, c = pair[1], pair[2]
    local fact = { takes = yes(DoesWeaponTakeWeaponComponent(w, c)) }
    if fact.takes then
        local hb = string.rep('\\0', 64)
        fact.model = GetWeaponComponentTypeModel(c) & 0xFFFFFFFF
        if yes(Citizen.InvokeNative(0xB3CAF387AE12E9F8, c, hb, Citizen.ReturnResultAnyway())) then
            fact.hud = { d = int(hb, 0), s = int(hb, 8), c = int(hb, 16), a = int(hb, 24), r = int(hb, 32) }
        end
    end
    out[(w & 0xFFFFFFFF) .. ':' .. (c & 0xFFFFFFFF)] = fact
end
return out
"""

LUA_LABELS = """
local slot
for s = 0, 9 do
    if HasThisAdditionalTextLoaded('GUN_MNU', s) then slot = s break end
end
if not slot then
    for s = 0, 9 do
        if not HasAdditionalTextLoaded(s) then slot = s break end
    end
    RequestAdditionalText('GUN_MNU', slot)
    local deadline = GetGameTimer() + 5000
    while not HasThisAdditionalTextLoaded('GUN_MNU', slot) and GetGameTimer() < deadline do Wait(0) end
end
local out = {}
for _, l in ipairs({%s}) do
    if DoesTextLabelExist(l) then out[l] = GetLabelText(l) end
end
return out
"""


def signed(value: int) -> int:
    value &= 0xFFFFFFFF
    return value - (1 << 32) if value >= (1 << 31) else value


def listed(value) -> list:
    """A Lua table that came back as a JSON object or array, as a list in key order."""
    if isinstance(value, list):
        return value
    if not value:
        return []
    return [value[k] for k in sorted(value, key=lambda k: int(re.sub(r"\D", "", k) or 0))]


def load() -> dict:
    return json.loads(OUT.read_text(encoding="utf-8")) if OUT.exists() else {}


def save(data: dict) -> None:
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_bytes(json.dumps(data, indent=1, sort_keys=True).encode("utf-8"))


def known_hashes() -> dict:
    """hash -> game name, for every weapon, attachment and ammo type the script source names."""
    script = rscript.Script([], ["core/game/data/weapon_enums.sch"], {})
    return {h & 0xFFFFFFFF: name for h, name in script.hash_names.items()}


def cmd_weapons() -> None:
    data = load()
    count = int(live.lua("return GetNumDlcWeapons()"))
    dlc = []
    for start in range(0, count, 10):
        got = live.lua(LUA_DLC % (start, min(count, start + 10) - 1))
        for entry in listed(got):
            entry["comps"] = listed(entry.get("comps"))
            dlc.append(entry)
    names = known_hashes()
    weapons = sorted({h for h, name in names.items() if name.startswith(("WEAPON_", "GADGET_"))} | {e["hash"] for e in dlc})
    facts = {}
    for start in range(0, len(weapons), BATCH):
        batch = weapons[start:start + BATCH]
        got = live.lua(LUA_FACTS % ",".join(str(signed(h)) for h in batch))
        for key, fact in (got or {}).items():
            facts[key[1:]] = fact
    data.update({"build": int(live.lua("return GetGameBuildNumber()")), "dlc": dlc, "weapons": facts})
    save(data)
    valid = sum(1 for f in facts.values() if f.get("valid"))
    print(f"{len(dlc)} DLC weapons ({sum(len(e['comps']) for e in dlc)} attachments), {valid} of {len(facts)} named weapons exist in this game")


def cmd_catalogue() -> None:
    data = load()
    catalogue = json.loads((HERE / "rs_catalogue.json").read_text(encoding="utf-8"))
    pairs, labels = [], set(catalogue.get("labels", []))
    for weapon in catalogue["weapons"].values():
        for comp in weapon.get("components", []):
            pairs.append((weapon["hash"], comp["hash"]))
    comps = {}
    for start in range(0, len(pairs), BATCH):
        batch = pairs[start:start + BATCH]
        got = live.lua(LUA_COMPS % ",".join(f"{{{signed(w)},{signed(c)}}}" for w, c in batch))
        comps.update(got or {})
    texts = {}
    wanted = sorted(labels)
    for start in range(0, len(wanted), 60):
        batch = wanted[start:start + 60]
        got = live.lua(LUA_LABELS % ",".join(json.dumps(label) for label in batch))
        texts.update(got or {})
    data.update({"components": comps, "labels": texts})
    save(data)
    taken = sum(1 for f in comps.values() if f.get("takes"))
    print(f"{taken} of {len(comps)} attachments are taken by their weapon; {len(texts)} of {len(wanted)} labels exist")


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "weapons":
        cmd_weapons()
    elif command == "catalogue":
        cmd_catalogue()
    else:
        print(__doc__)
