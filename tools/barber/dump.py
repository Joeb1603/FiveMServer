"""Ask the running game what the barber needs to know (needs a connected client; read-only).

    python tools/fivem/rcon.py "pd_clothing_dev hair"     (wait for "hair complete" in the server log)
    python tools/barber/dump.py hair      store the hair slot of the clothing dump (dump_<sex>_c2) in
                                          tools/clothing/raw, gzipped, where tools/clothing's loaders read it
    python tools/barber/dump.py tints     the game's hair and makeup colours: how many, their RGB, which the
                                          barber offers (the game's own IS_PED_*_TINT_FOR_BARBER lists) and
                                          the highlight it pairs with each hair colour
    python tools/barber/dump.py labels    after `rockstar.py all`: the English text of every label the shop
                                          shows (their HAR_MNU text block)

tints and labels write tools/barber/raw/dump.json (committed: rockstar.py and build.py read it, so a plain
rebuild needs no client).
"""
import gzip
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402

OUT = HERE / "raw" / "dump.json"
DEV_OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_clothing" / "dev_out"
CLOTHING_RAW = ROOT / "tools" / "clothing" / "raw"
BATCH = 150

# The barber's colour rules are game natives (commands_ped.sch names them; FiveM knows them by these hashes).
LUA_TINTS = """
local function yes(v) return v ~= nil and v ~= false and v ~= 0 end
local function list(hash, count)
    local out = {}
    for i = 0, count - 1 do
        if yes(Citizen.InvokeNative(hash, i, Citizen.ReturnResultAnyway())) then out[#out + 1] = i end
    end
    return out
end
local hair, makeup = GetNumHairColors(), GetNumMakeupColors()
local out = { hair = hair, makeup = makeup, hairRgb = {}, makeupRgb = {}, secondary = {} }
for i = 0, hair - 1 do
    local r, g, b = GetPedHairRgbColor(i)
    out.hairRgb[#out.hairRgb + 1] = { r, g, b }
    out.secondary[#out.secondary + 1] = Citizen.InvokeNative(0xAAA6A3698A69E048, i, Citizen.ResultAsInteger())
end
for i = 0, makeup - 1 do
    local r, g, b = GetPedMakeupRgbColor(i)
    out.makeupRgb[#out.makeupRgb + 1] = { r, g, b }
end
out.barber = {
    hair = list(0xE0D36E5D9E99CC21, hair),          -- IS_PED_HAIR_TINT_FOR_BARBER
    lipstick = list(0x0525A2C2562F3CD4, makeup),    -- IS_PED_LIPSTICK_TINT_FOR_BARBER
    blush = list(0x604E810189EE3A59, makeup),       -- IS_PED_BLUSH_TINT_FOR_BARBER
    facepaint = list(0x09E7ECA981D9B210, makeup),   -- IS_PED_BLUSH_FACEPAINT_TINT_FOR_BARBER
}
out.overlays = {}
for slot = 0, 12 do out.overlays[#out.overlays + 1] = GetPedHeadOverlayNum(slot) end
return out
"""

LUA_LABELS = """
local slot
for s = 0, 9 do
    if HasThisAdditionalTextLoaded('HAR_MNU', s) then slot = s break end
end
if not slot then
    for s = 0, 9 do
        if not HasAdditionalTextLoaded(s) then slot = s break end
    end
    RequestAdditionalText('HAR_MNU', slot)
    local deadline = GetGameTimer() + 5000
    while not HasThisAdditionalTextLoaded('HAR_MNU', slot) and GetGameTimer() < deadline do Wait(0) end
end
local out = {}
for _, l in ipairs({%s}) do
    if DoesTextLabelExist(l) then out[l] = GetLabelText(l) end
end
return out
"""


def load() -> dict:
    return json.loads(OUT.read_text(encoding="utf-8")) if OUT.exists() else {}


def save(data: dict) -> None:
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_bytes(json.dumps(data, indent=1, sort_keys=True).encode("utf-8"))


def cmd_hair() -> None:
    for sex in ("m", "f"):
        source = DEV_OUT / f"dump_{sex}_c2.json"
        if not source.exists():
            raise SystemExit(f"{source} missing: run `pd_clothing_dev hair` first")
        text = source.read_text(encoding="utf-8")
        data = json.loads(text)          # refuse a file cut off mid-transfer
        with gzip.open(CLOTHING_RAW / f"dump_{sex}_c2.json.gz", "wt", encoding="utf-8", compresslevel=9) as f:
            f.write(text)
        items = sum(len(r["tx"]) for r in data["drawables"])
        print(f"{sex}: {len(data['drawables'])} hairstyles, {items} items")


def listed(value) -> list:
    if isinstance(value, list):
        return value
    return [value[k] for k in sorted(value or {}, key=int)]


def cmd_tints() -> None:
    data = load()
    tints = live.lua(LUA_TINTS, timeout=30)
    for key in ("hairRgb", "makeupRgb", "secondary", "overlays"):
        tints[key] = listed(tints[key])
    for key in ("hairRgb", "makeupRgb"):        # each colour comes back as {"1": r, "2": g, "3": b}
        tints[key] = [listed(rgb) for rgb in tints[key]]
    for key in tints["barber"]:
        tints["barber"][key] = listed(tints["barber"][key])
    data["tints"] = tints
    save(data)
    print(f"{tints['hair']} hair and {tints['makeup']} makeup colours;",
          {k: len(v) for k, v in tints["barber"].items()}, "for the barber")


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
    {"hair": cmd_hair, "tints": cmd_tints, "labels": cmd_labels}[sys.argv[1]]()
