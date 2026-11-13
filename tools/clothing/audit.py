"""Photograph clothing combinations in-game and tile them into contact sheets to review by eye.

    python tools/clothing/audit.py armtypes m      every arm type with a watch and bracelet (wrists)
    python tools/clothing/audit.py disagree m      tops whose forced arms differ from Rockstar's
                                                   outfits: forced arms vs the outfits' arms, side by side
    python tools/clothing/audit.py tops m 23 28    given tops with their catalogue arms (upper body)
    python tools/clothing/audit.py all m           every sold top once (16 to a sheet), to spot wrong arms

Needs a connected client. Uses tools/fivem/snippets/clothing_studio.lua: a hidden local ped in the
character-creator room, so nothing is visible to other players and the player's ped isn't changed.
Sheets go to tools/clothing/audit/ (gitignored) and their paths are printed.
"""
import json
import shutil
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

import arms as arms_mod
from build_catalog import DATA_DIR, Sex

ROOT = Path(__file__).resolve().parents[2]
PY = sys.executable
STUDIO = (ROOT / "tools/fivem/snippets/clothing_studio.lua").read_text(encoding="utf-8")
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


def devexec(code: str, timeout: int = 40) -> dict:
    out = subprocess.run([PY, str(ROOT / "tools/fivem/devexec.py"), "--timeout", str(timeout), code],
                         capture_output=True, text=True)
    try:
        return json.loads(out.stdout)
    except json.JSONDecodeError:
        return {"ok": False, "error": out.stdout + out.stderr}


def studio(cmd: str, **globals_) -> dict:
    prefix = f"STUDIO_CMD={json.dumps(cmd)} "
    for name, value in globals_.items():
        prefix += f"STUDIO_{name.upper()}={value} "
    r = devexec(prefix + STUDIO)
    for _ in range(3):  # a request now and then gets no reply while the server hitches
        if r.get("ok") or "no reply" not in str(r.get("error")):
            break
        r = devexec(prefix + STUDIO)
    if not r.get("ok"):
        raise SystemExit(f"studio {cmd} failed: {r.get('error')}")
    return r


def lua_parts(parts) -> str:
    return "{" + ",".join(f"{{'{k}',{s},{d},{t}}}" for k, s, d, t in parts) + "}"


def shoot(parts, view: str, orbit: float = 0.0) -> Image.Image:
    studio("dress", parts=lua_parts(parts), view=json.dumps(view), orbit=orbit)
    path = None
    for _ in range(3):  # the capture occasionally times out; just take it again
        out = subprocess.run([PY, str(ROOT / "tools/fivem/screenshot.py"), "--keep", "0"],
                             capture_output=True, text=True)
        lines = [l for l in out.stdout.strip().splitlines() if l.endswith((".jpg", ".png"))]
        if lines:
            path = lines[-1]
            break
        print("  screenshot failed, retrying:", (out.stdout + out.stderr).strip()[-200:], flush=True)
    if not path:
        raise SystemExit("screenshots keep failing")
    image = Image.open(path).convert("RGB")
    image.load()
    Path(path).unlink(missing_ok=True)
    return image.crop(CROPS[view])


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


def main() -> None:
    cmd, sex_name = sys.argv[1], sys.argv[2]
    studio("setup", sex=json.dumps(sex_name))
    try:
        if cmd == "armtypes":
            paths = cmd_armtypes(sex_name)
        elif cmd == "disagree":
            paths = cmd_disagree(sex_name)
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
