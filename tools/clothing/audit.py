"""Photograph clothing combinations in-game and tile them into contact sheets to review by eye.

    python tools/clothing/audit.py armtypes m      every arm type with a watch and bracelet (wrists)
    python tools/clothing/audit.py disagree m      tops whose forced arms differ from Rockstar's
                                                   outfits: forced arms vs the outfits' arms, side by side
    python tools/clothing/audit.py tops m 23 28    given tops with their catalogue arms (upper body)
    python tools/clothing/audit.py all m           every sold top once (16 to a sheet), to spot wrong arms
    python tools/clothing/audit.py layers m        jackets over the under-layers fit.py measured to fit:
                                                   one jacket of each shape with one under-layer of each
                                                   class (--per N limits the classes per jacket)
    python tools/clothing/audit.py jackets m       every sold jacket once, over its default under-layer
    python tools/clothing/audit.py forms m         base-game shirts next to their under-jacket versions

Needs a connected client. Uses tools/fivem/snippets/clothing_studio.lua: a hidden local ped in the
character-creator room, so nothing is visible to other players and the player's ped isn't changed.
Sheets go to tools/clothing/audit/ (gitignored) and their paths are printed.
"""
import json
import sys
from collections import defaultdict
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

import arms as arms_mod
import live
from build_catalog import DATA_DIR, Sex, display_name

ROOT = Path(__file__).resolve().parents[2]
STUDIO = live.snippet("clothing_studio.lua")
OUT = ROOT / "tools/clothing/audit"
WATCH = {"m": (6, 30, 0), "f": (6, 19, 0)}       # Gold Enduring Watch (left wrist)
BRACELET = {"m": (7, 14, 0), "f": (7, 0, 0)}     # Thick Silver Chain Bracelet (R) / Gold Snake Cuff
CROPS = {  # region of the 1920x1080 frame worth keeping, per camera view
    "wrists": (380, 180, 1540, 920),
    "upper": (420, 0, 1500, 1080),
    "full": (560, 0, 1360, 1080),
}
TILE_WIDTH = 520
COLUMNS = 3
PER_SHEET = 9


def studio(cmd: str, **globals_):
    prefix = f"STUDIO_CMD={json.dumps(cmd)} "
    for name, value in globals_.items():
        prefix += f"STUDIO_{name.upper()}={value} "
    try:
        return live.lua(prefix + STUDIO, timeout=40)
    except live.LiveError as e:
        raise SystemExit(f"studio {cmd} failed: {e}")


SHOTS = [0]


def shoot(parts, view: str, orbit: float = 0.0) -> Image.Image:
    SHOTS[0] += 1
    if SHOTS[0] % 60 == 1:
        live.keep_fed()     # a starving player dies and respawns in the middle of a long sheet
    studio("dress", parts=live.lua_parts(parts), view=json.dumps(view), orbit=orbit, settle=350)
    return live.photo().crop(CROPS[view])


def label(image: Image.Image, text: str, width: int = TILE_WIDTH) -> Image.Image:
    scale = width / image.width
    tile = image.resize((width, int(image.height * scale)))
    canvas = Image.new("RGB", (tile.width, tile.height + 34), "black")
    canvas.paste(tile, (0, 34))
    draw = ImageDraw.Draw(canvas)
    try:
        font = ImageFont.truetype("arial.ttf", 20)
    except OSError:
        font = ImageFont.load_default()
    draw.text((6, 6), text[:52], fill="white", font=font)
    return canvas


def sheets(name: str, tiles: list, columns: int = COLUMNS, per_sheet: int = PER_SHEET) -> list:
    OUT.mkdir(parents=True, exist_ok=True)
    paths = []
    for start in range(0, len(tiles), per_sheet):
        chunk = tiles[start:start + per_sheet]
        w, h = chunk[0].width, max(t.height for t in chunk)
        rows = (len(chunk) + columns - 1) // columns
        sheet = Image.new("RGB", (w * min(columns, len(chunk)), h * rows), "black")
        for i, tile in enumerate(chunk):
            sheet.paste(tile, ((i % columns) * w, (i // columns) * h))
        path = OUT / f"{name}_{start // per_sheet + 1:02d}.jpg"
        sheet.save(path, quality=88)
        paths.append(path)
    return paths


def catalogue_tops(sex_name: str) -> dict:
    """{top drawable: (name, torso (d, t), under (d, t))} from the shop catalogue (colour 0 or first)."""
    tops = {}
    for line in (DATA_DIR / f"catalog_{sex_name}.tsv").read_text(encoding="utf-8").splitlines():
        if line.startswith("#"):
            continue
        f = line.split("\t")
        if f[1] != "c" or f[2] != "11":
            continue
        drawable = int(f[3])
        if drawable in tops and int(f[4]) != 0:
            continue
        pair = lambda s: tuple(int(x) for x in s.split(":")) if s else None
        tops[drawable] = (f[6], pair(f[12]), pair(f[14]), int(f[4]))
    return tops


def top_parts(drawable, texture, torso, under):
    parts = [("c", 11, drawable, texture), ("c", 3, torso[0], torso[1])]
    if under:
        parts.append(("c", 8, under[0], under[1]))
    return parts


def cmd_armtypes(sex_name: str) -> list:
    sex = Sex(sex_name)
    long_tags = {i.drawable: "LONG_SLEEVE" in i.tags for i in sex.slots["c11"]}
    by_arm = defaultdict(list)
    for drawable, (name, torso, under, texture) in sorted(catalogue_tops(sex_name).items()):
        by_arm[torso[0]].append((drawable, name, torso, under, texture))
    tiles = []
    for arm, tops in sorted(by_arm.items(), key=lambda kv: -len(kv[1])):
        # One top of each sleeve kind the arm type is used with.
        picks = {}
        for top in tops:
            picks.setdefault(long_tags.get(top[0], False), top)
        for is_long, (drawable, name, torso, under, texture) in sorted(picks.items()):
            parts = top_parts(drawable, texture, torso, under) + [("p", *WATCH[sex_name]), ("p", *BRACELET[sex_name])]
            text = f"arms {arm} ({len(tops)} tops) {'long' if is_long else 'short'}: {name}"
            tiles.append(label(shoot(parts, "wrists"), text))
            print(text, flush=True)
    return sheets(f"armtypes_{sex_name}", tiles)


def cmd_disagree(sex_name: str) -> list:
    sex = Sex(sex_name)
    catalogue = catalogue_tops(sex_name)
    tiles = []
    for item, forced, seen in arms_mod.disagreements(sex):
        if item.drawable not in catalogue:
            continue  # not sold anyway
        name, torso, under, texture = catalogue[item.drawable]
        outfit_arm = seen.most_common(1)[0][0]
        for arm, why in ((forced, "forced"), (outfit_arm, "outfits")):
            parts = top_parts(item.drawable, texture, (arm, 0), under)
            tiles.append(label(shoot(parts, "upper", 25.0), f"top {item.drawable} {name[:22]}: {why} arms {arm}"))
        print(item.drawable, name, forced, dict(seen), flush=True)
    return sheets(f"disagree_{sex_name}", tiles)


def cmd_tops(sex_name: str, drawables: list) -> list:
    catalogue = catalogue_tops(sex_name)
    tiles = []
    for d in drawables:
        name, torso, under, texture = catalogue[d]
        tiles.append(label(shoot(top_parts(d, texture, torso, under), "upper", 25.0), f"top {d} {name} arms {torso[0]}"))
    return sheets(f"tops_{sex_name}", tiles)


def cmd_all(sex_name: str) -> list:
    """Every sold top once (first colour), front three-quarter view, 16 to a sheet."""
    catalogue = catalogue_tops(sex_name)
    tiles = []
    for d, (name, torso, under, texture) in sorted(catalogue.items()):
        image = shoot(top_parts(d, texture, torso, under), "upper", 25.0)
        tiles.append(label(image, f"{d} {name[:20]} a{torso[0]} u{under[0] if under else '-'}", 390))
        print(d, name, flush=True)
    return sheets(f"all_{sex_name}", tiles, columns=4, per_sheet=16)


def catalogue_rows(sex_name: str) -> list:
    """The shop catalogue's rows as lists of fields."""
    text = (DATA_DIR / f"catalog_{sex_name}.tsv").read_text(encoding="utf-8")
    return [line.split("\t") for line in text.splitlines() if not line.startswith("#")]


def cmd_layers(sex_name: str, per_jacket: int) -> list:
    """One jacket of each shape over one under-layer of each class that fit.py found to fit it, with
    the arms it picked. `per_jacket` classes at most, spread over the list (0 = all)."""
    import layering
    fit = layering.load_fit(sex_name)
    colours = fit.get("colours", {})
    sold = {int(f[3]): int(f[4]) for f in reversed(catalogue_rows(sex_name)) if f[1] == "c" and f[2] == "11"}
    seen, tiles = set(), []
    for d, entry in sorted(fit["jackets"].items(), key=lambda kv: int(kv[0])):
        if entry["signature"] in seen or int(d) not in sold:
            continue
        seen.add(entry["signature"])
        good = sorted((cls, e) for cls, e in entry["classes"].items() if layering.verdict(e) == "ok")
        if per_jacket and len(good) > per_jacket:
            step = len(good) / per_jacket
            good = [good[int(i * step)] for i in range(per_jacket)]
        for cls, e in good:
            under = colours.get(cls, e["under"])
            parts = [("c", 11, int(d), sold[int(d)]), ("c", 8, under[0], under[1]), ("c", 3, e["pick"], 0)]
            tiles.append(label(shoot(parts, "upper", 25.0), f"{d} {entry['name'][:18]} + {cls[:20]} a{e['pick']}", 390))
        none = entry.get("none")
        if none and layering.verdict(none) == "ok":
            parts = [("c", 11, int(d), sold[int(d)]), ("c", 3, none["pick"], 0)]
            tiles.append(label(shoot(parts, "upper", 25.0), f"{d} {entry['name'][:18]} + nothing a{none['pick']}", 390))
        print(d, entry["name"], len(good), flush=True)
    return sheets(f"layers_{sex_name}", tiles, columns=4, per_sheet=16)


def cmd_worn(sex_name: str, per_jacket: int) -> list:
    """Every sold jacket over `per_jacket` of the garments the menu lets under it (spread over the
    list), in the cut and with the arms the menu would use: the sheet to judge the layering by."""
    by_jacket = {}
    import layering
    for jacket, garment, _, under, arms in layering.menu_layers(sex_name):
        by_jacket.setdefault(int(jacket[3]), []).append((jacket, garment, under, arms))
    tiles = []
    for j, combos in sorted(by_jacket.items()):
        step = max(1, len(combos) // per_jacket)
        for jacket, garment, under, arms in combos[::step][:per_jacket]:
            parts = [("c", 11, j, int(jacket[4])), ("c", 8, *under), ("c", 3, arms, 0)]
            tiles.append(label(shoot(parts, "upper", 25.0),
                               f"{j} {jacket[6][:15]} + {garment[6][:14]} u{under[0]} a{arms}", 390))
        print(j, jacket[6], len(combos), flush=True)
    return sheets(f"worn_{sex_name}", tiles, columns=4, per_sheet=16)


def cmd_jackets(sex_name: str) -> list:
    """Every sold jacket once, over its default under-layer (front and back three-quarter views)."""
    tiles, seen = [], set()
    for f in catalogue_rows(sex_name):
        if f[1] != "c" or f[2] != "11" or not int(f[11]) & 16 or int(f[3]) in seen:
            continue
        seen.add(int(f[3]))
        pair = lambda s: tuple(int(x) for x in s.split(":"))
        parts = [("c", 11, int(f[3]), int(f[4])), ("c", 3, *pair(f[12])), ("c", 8, *pair(f[14]))]
        tiles.append(label(shoot(parts, "upper", 25.0), f"{f[3]} {f[6][:22]} u{f[14]} a{f[12]}", 390))
        print(f[3], f[6], flush=True)
    return sheets(f"jackets_{sex_name}", tiles, columns=4, per_sheet=16)


def neck_rules(sex_name: str) -> dict:
    """The neck tables of data/rules_<sex>.tsv, read the way the menu reads them: parts are
    (drawable, colour); ntop/npair give (offered set, kept set, swap map)."""
    rules = {"nver": {}, "ntop": {}, "njacket": {}, "nunder": {}, "npair": {}, "nset": {}}
    pair = lambda text: tuple(int(x) for x in text.split(":"))
    for line in (DATA_DIR / f"rules_{sex_name}.tsv").read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "nver":
            rules["nver"][int(f[1])] = [int(f[1])] + [int(x) for x in f[2:]]
        elif f[0] == "ntop":
            rules["ntop"][(int(f[1]), int(f[2]))] = tuple(int(x) for x in f[3:6])
        elif f[0] in ("njacket", "nunder"):
            rules[f[0]][(int(f[1]), int(f[2]))] = int(f[3])
        elif f[0] == "npair":
            rules["npair"][(int(f[1]), int(f[2]))] = tuple(int(x) for x in f[3:6])
        elif f[0] == "nset":
            rules["nset"][int(f[1])] = {pair(x) for x in f[2:]}
    return rules


def cmd_neck(sex_name: str, per_style: int) -> list:
    """Every sold neck item (first colour) in the cut the rules pick, over closed tops and over
    jackets it is allowed with: `per_style` of each, spread over the outfits that allow it."""
    rules = neck_rules(sex_name)
    rows = catalogue_rows(sex_name)
    pair = lambda text: tuple(int(x) for x in text.split(":"))
    closed, jackets = [], []
    seen = set()
    for f in rows:
        if f[1] != "c" or f[2] != "11" or int(f[3]) in seen or not f[12]:
            continue
        seen.add(int(f[3]))
        (jackets if int(f[11]) & 16 else closed).append(f)
    styles, done = [], set()
    for f in rows:
        if f[1] == "c" and f[2] == "7" and int(f[3]) not in done:
            done.add(int(f[3]))
            styles.append(f)
    tiles = []
    for f in styles:
        versions = rules["nver"].get(int(f[3]), [int(f[3])])

        def cut(allowed: set):
            return next((d for d in versions if (d, int(f[4])) in allowed), None)

        def kept(rule):
            return rules["nset"].get(rule[1], set()) if rule else set()

        picks = []
        fits = [t for t in closed if cut(kept(rules["ntop"].get((int(t[3]), int(t[4]))))) is not None]
        for t in fits[::max(1, len(fits) // per_style)][:per_style]:
            d = cut(kept(rules["ntop"][(int(t[3]), int(t[4]))]))
            picks.append((t, d, [("c", 11, int(t[3]), int(t[4])), ("c", 3, *pair(t[12]))] + ([("c", 8, *pair(t[14]))] if t[14] else [])))
        over = []
        for j in jackets:
            if not j[14]:
                continue
            group = (rules["njacket"].get((int(j[3]), int(j[4]))), rules["nunder"].get(pair(j[14])))
            d = cut(kept(rules["npair"].get(group)))
            if d is not None:
                over.append((j, d))
        for j, d in over[::max(1, len(over) // per_style)][:per_style]:
            picks.append((j, d, [("c", 11, int(j[3]), int(j[4])), ("c", 3, *pair(j[12])), ("c", 8, *pair(j[14]))]))
        if not picks:
            print(f"{f[3]} {f[6]}: no sold outfit allows it", flush=True)
        for top, d, parts in picks:
            tiles.append(label(shoot(parts + [("c", 7, d, int(f[4]))], "upper", 20.0),
                               f"{f[8][:6]} {f[3]}>{d} {f[6][:16]} on {top[3]} {top[6][:14]}", 390))
        print(f[3], f[6], len(picks), flush=True)
    return sheets(f"neck_{sex_name}", tiles, columns=4, per_sheet=16)


def cmd_forms(sex_name: str) -> list:
    """Base-game shirts alone and as their under-jacket versions (rules.BASE_UNDER_FORMS), to check
    by eye that drawable and colour really are the same shirt."""
    from rules import BASE_JACKETS, BASE_UNDER_FORMS, UNDER_BLANKS
    sex = Sex(sex_name)
    jacket = sorted(BASE_JACKETS[sex_name])[1]
    tops = {int(f[3]): f for f in reversed(catalogue_rows(sex_name)) if f[1] == "c" and f[2] == "11"}
    pair = lambda s: tuple(int(x) for x in s.split(":"))

    def alone(top: int, texture: int) -> list:
        f = tops.get(top)
        if f is None:      # not sold: full bare torso under it, so nothing is missing
            return [("c", 11, top, texture), ("c", 3, 15, 0), ("c", 8, min(UNDER_BLANKS[sex_name]), 0)]
        return [("c", 11, top, texture), ("c", 3, *pair(f[12]))] + ([("c", 8, *pair(f[14]))] if f[14] else [])

    tiles = []
    for top, unders in sorted(BASE_UNDER_FORMS[sex_name].items()):
        # Real colours only: a base-game garment lists 16, and the ones without a name draw as a check.
        named = sorted(i.texture for i in sex.slots["c11"] if i.drawable == top and display_name(i)[0])
        for texture in (named[::max(1, len(named) // 3)][:3] or [0]):
            tiles.append(label(shoot(alone(top, texture), "upper", 0.0), f"top {top}:{texture} alone", 390))
            for under in unders:
                parts = [("c", 11, jacket, 0), ("c", 8, under, texture), ("c", 3, 15, 0)]
                tiles.append(label(shoot(parts, "upper", 0.0), f"top {top}:{texture} as under {under}", 390))
    # Base-game under-layers and tops the table doesn't pair up yet, to match by eye.
    colours = lambda slot, base: sorted({i.drawable for i in sex.slots[slot] if i.is_base and i.texture >= 1} - base)
    for under in colours("c8", {u for unders in BASE_UNDER_FORMS[sex_name].values() for u in unders}):
        for texture in (0, 1):
            parts = [("c", 11, jacket, 0), ("c", 8, under, texture), ("c", 3, 15, 0)]
            tiles.append(label(shoot(parts, "upper", 0.0), f"under {under}:{texture} (whose?)", 390))
    for top in colours("c11", set(BASE_UNDER_FORMS[sex_name]) | set(BASE_JACKETS[sex_name])):
        for texture in (0, 1):
            tiles.append(label(shoot(alone(top, texture), "upper", 0.0), f"top {top}:{texture} (no version yet)", 390))
    return sheets(f"forms_{sex_name}", tiles, columns=4, per_sheet=16)


def main() -> None:
    cmd, sex_name = sys.argv[1], sys.argv[2]
    studio("setup", sex=json.dumps(sex_name))
    try:
        if cmd == "armtypes":
            paths = cmd_armtypes(sex_name)
        elif cmd == "disagree":
            paths = cmd_disagree(sex_name)
        elif cmd == "layers":
            per = int(sys.argv[sys.argv.index("--per") + 1]) if "--per" in sys.argv else 0
            paths = cmd_layers(sex_name, per)
        elif cmd == "jackets":
            paths = cmd_jackets(sex_name)
        elif cmd == "worn":
            paths = cmd_worn(sex_name, int(sys.argv[sys.argv.index("--per") + 1]) if "--per" in sys.argv else 3)
        elif cmd == "neck":
            paths = cmd_neck(sex_name, int(sys.argv[sys.argv.index("--per") + 1]) if "--per" in sys.argv else 2)
        elif cmd == "forms":
            paths = cmd_forms(sex_name)
        elif cmd == "all":
            paths = cmd_all(sex_name)
        elif cmd == "tops":
            paths = cmd_tops(sex_name, [int(x) for x in sys.argv[3:]])
        else:
            raise SystemExit(__doc__)
    finally:
        if "--stay" not in sys.argv:
            studio("teardown")
    for p in paths:
        print(p)


if __name__ == "__main__":
    main()
