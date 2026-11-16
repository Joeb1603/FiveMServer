"""Turn what Rockstar's barber script answered (rs_barber.json) and the game's data (raw/dump.json, the hair
slot of the clothing dump) into the barber shops' data files, and write tools/barber/report.md.

    python tools/barber/build.py

Writes txData/.../[custom]/pd_barber/data/*.tsv, one tab-separated row per line, a `version` row first in
each (the same in all; the server refuses a client on another version):

  shops.tsv    shop <id> <key> <interior> <salon 1|0> <name label> <banner> <blip> <x y z> <room>
                    <keeper model> <kx ky kz kheading> <outfit> <ax ay az> <arx ary arz>
                    <e1x e1y e1z> <e2x e2y e2z> <width> <bx by bz> <gx gy gz>
                    <camx camy camz> <cam heading> <offx offy offz> <door x y z> <area>
               (k = the keeper's idle spot; a / ar = the chair scene's origin and rotation; e = their entry box;
               b = their browse spot; g = where the player walks to after the cut; cam = what their browse
               camera looks at, its heading and offset; outfit = component:drawable:texture,... or -)
  menus.tsv    menu <name> <title label> <option label> <parent> <order>
               row <sex> <menu> <option> <label> <kind> <a> <b> <blend> <price> <colour> <opacity> <ramp> <clears>
                   (kind hair: a/b = drawable/texture; overlay: a = head overlay slot, b = index (-1 none);
                   eyes: a = eye colour. colour 0 none, 1 colour, 2 colour and highlight; ramp 1 hair, 2 makeup,
                   0 none; clears = other overlay slots it takes off, comma-separated, or -)
               palette <sex> <menu> <game colours, comma-separated>
  looks.tsv    overlay <sex> <drawable> <texture> <collection> <preset>   (the hairstyle's own hair overlay)
               hairrgb / makeuprgb <colour> <r> <g> <b>
               highlight <hair colour> <their default highlight for it>
  labels.tsv   label <name> <English text>
"""
import hashlib
import json
import math
import re
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import barbrules as rules  # noqa: E402
from dumpdata import load_slot  # noqa: E402

OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_barber" / "data"
# illenium's barber stores as they were (pd_barber replaced them; the live config no longer has them).
ILLENIUM = ROOT / "backups" / "pre-pd-changes" / "resources" / "[standalone]" / "illenium-appearance" / "shared" / "config.lua"
CREATOR = ROOT / "src" / "CharacterCreator" / "CharacterCreator" / "Main.cs"
HAIR_SLOT = 2


def rounded(price: float) -> int:
    if price <= 0:
        return 0
    for limit, step in rules.ROUNDING:
        if price < limit:
            return int(max(step, round(price / step) * step))
    return int(price)


def num(value) -> str:
    if isinstance(value, bool):
        return "1" if value else "0"
    if isinstance(value, float):
        text = f"{value:.4f}".rstrip("0").rstrip(".")
        return text if text not in ("-0", "") else "0"
    return str(value)


class Build:
    def __init__(self):
        self.rs = json.loads((HERE / "rs_barber.json").read_text(encoding="utf-8"))
        self.dump = json.loads((HERE / "raw" / "dump.json").read_text(encoding="utf-8"))
        self.labels = dict(self.dump.get("labels", {}))
        self.labels.update(rules.TEXT_FIXES)
        self.slots = self.rs["slots"]
        self.notes = []
        self.newer = defaultdict(list)
        self.no_overlay = defaultdict(list)

    # ---- rows -------------------------------------------------------------------------------------------

    def effect(self, menu: str, r: dict) -> tuple:
        """kind, a, b, ramp, clears from their try-on as recorded."""
        records = r["tryOn"]
        if r["type"] == 0:
            return "hair", r["hair"][0], r["hair"][1], 1, []
        if r["type"] == 2:
            return "eyes", r["index"], 0, 0, []
        main, ramp, clears = None, 0, []
        for kind, args in records:
            if kind == "overlay" and args[1] == r["slot"] and args[2] == r["index"] and main is None:
                main = args
            elif kind == "overlay" and args[2] == -1 and args[1] != r["slot"]:
                clears.append(args[1])
            elif kind == "tint" and args[1] == r["slot"]:
                ramp = args[2]
        if main is None:
            raise SystemExit(f"{menu} {r['label']}: their try-on didn't set the overlay")
        return "overlay", r["slot"], r["index"], ramp, sorted(set(clears))

    def bars(self, menu: str, r: dict) -> tuple:
        """Their colour bar's lines for this row (BUILD_NGMP_TINT_MENU): colour 0/1/2 (2 = with highlight)
        and whether the opacity bar shows."""
        first = r["option"] == 0
        if menu == "HME_NGMP_HAIR":
            return (2 if r["tint"] else 0), 0
        if menu == "HME_NGMP_CONTACTS":
            return 0, 0
        if menu == "HME_NGMP_MAKEUP_EYE":
            return 0, int(not first)
        if menu == "HME_NGMP_FACEPAINT":
            colour = 1 if r["tint"] and r["slot"] == self.slots["HOS_BLUSHER"] else 0
            return colour, int(not first)
        return (1, 1) if r["tint"] else (0, 0)

    def rows(self) -> dict:
        text = defaultdict(list)
        for s in self.rs["shops"]:
            if s["key"] in rules.LEFT_OUT_SHOPS:
                continue
            k, cam = s["keeper"], s["camera"]
            outfit = ",".join(f"{c}:{d}:{t}" for c, d, t in k["components"]) or "-"
            name = s["name"]
            text["shops"].append(["shop", s["id"], s["key"], s["interior"], s["salon"], name, s["logo"], s["blip"],
                                  *s["coords"], s["room"], k["model"], *k["pos"], k["heading"], outfit,
                                  *s["anim"]["pos"], *s["anim"]["rot"], *s["entry"]["a"], *s["entry"]["b"],
                                  s["entry"]["width"], *s["browse"], *s["goto"], *cam["lookAt"], cam["heading"],
                                  *cam["offset"], *s["door"], rules.SHOP_AREAS.get(s["key"], "-").replace(" ", "_")])
        order = 0
        for name in ["HME_NGMP_MAIN"] + self.rs["main"] + self.rs["makeup"]:
            m = self.rs["menus"][name]
            parent = "-" if name == "HME_NGMP_MAIN" else "HME_NGMP_MAKEUP" if name in self.rs["makeup"] else "HME_NGMP_MAIN"
            text["menus"].append(["menu", name, m["title"], m["option"], parent, order])
            order += 1
        for sex, body in sorted(self.rs["bodies"].items()):
            hair = load_slot(sex, f"c{HAIR_SLOT}")
            for name, m in body["menus"].items():
                for r in m["rows"]:
                    kind, a, b, ramp, clears = self.effect(name, r)
                    colour, opacity = self.bars(name, r)
                    text["menus"].append(["row", sex, name, r["option"], r["label"], kind, a, b, r.get("blend", 1.0),
                                          rounded(r["cost"] * rules.PRICE_RATIO), colour, opacity, ramp,
                                          ",".join(map(str, clears)) or "-"])
                if m["palette"]:
                    text["menus"].append(["palette", sex, name, ",".join(map(str, m["palette"]))])
            # Hairstyles newer than their table: after their rows, at the middle of their hair prices.
            rows = body["menus"]["HME_NGMP_HAIR"]["rows"]
            used = {r["hair"][0] for r in rows}
            top = max(used)
            median = statistics.median([r["cost"] for r in rows if r["cost"] > 0])
            option = len(rows)
            for item in hair:
                if item.drawable > top and item.texture == 0 and item.hash and item.label and item.drawable not in used:
                    self.newer[sex].append((item.label, self.labels.get(item.label, item.name), item.drawable))
                    text["menus"].append(["row", sex, "HME_NGMP_HAIR", option, item.label, "hair", item.drawable, 0, 1.0,
                                          rounded(median * rules.PRICE_RATIO), 2, 0, 1, "-"])
                    option += 1
            for key, o in sorted(body["overlays"].items(), key=lambda kv: tuple(map(int, kv[0].split(":")))):
                d, t = map(int, key.split(":"))
                if o and o["coll"]:
                    text["looks"].append(["overlay", sex, d, t, o["coll"], o["preset"]])
                else:
                    self.no_overlay[sex].append(key)
        tints = self.dump["tints"]
        for i, (r, g, b) in enumerate(tints["hairRgb"]):
            text["looks"].append(["hairrgb", i, r, g, b])
        for i, (r, g, b) in enumerate(tints["makeupRgb"]):
            text["looks"].append(["makeuprgb", i, r, g, b])
        for i, h in enumerate(tints["secondary"]):
            text["looks"].append(["highlight", i, h])
        for name in sorted(self.labels):
            text["labels"].append(["label", name, self.labels[name].replace("\t", " ").replace("\n", " ")])
        return text

    def write(self, text: dict) -> str:
        bodies = {name: "\n".join("\t".join(num(c) for c in row) for row in rows) for name, rows in text.items()}
        version = hashlib.sha1("\n".join(bodies[name] for name in sorted(bodies)).encode("utf-8")).hexdigest()[:10]
        OUT.mkdir(parents=True, exist_ok=True)
        for name, body in bodies.items():
            (OUT / f"{name}.tsv").write_bytes(f"version\t{version}\n{body}\n".encode("utf-8"))
        return version

    # ---- report -----------------------------------------------------------------------------------------

    def illenium_stores(self) -> list:
        text = ILLENIUM.read_text(encoding="utf-8")
        return [tuple(map(float, m)) for m in re.findall(
            r'type\s*=\s*"barber".*?coords\s*=\s*vector4\(([-\d.]+),\s*([-\d.]+),\s*([-\d.]+)', text, re.S)]

    def creator_hairs(self) -> dict:
        if not CREATOR.exists():
            return {}
        text = CREATOR.read_text(encoding="utf-8")
        out = {}
        for sex, name in (("m", "maleHair"), ("f", "femaleHair")):
            m = re.search(name + r"\s*=\s*new\s+List<dynamic>\s*\{(.*?)\}", text, re.S) or \
                re.search(name + r"\s*=\s*new[^{]*\{(.*?)\}", text, re.S)
            out[sex] = len(re.findall(r'"[^"]*"', m.group(1))) if m else 0
        return out

    def report(self, text: dict, version: str) -> None:
        lines = ["# Barber shops: build report", "",
                 f"Data version `{version}`, made by `tools/barber/build.py` from `rs_barber.json` (Rockstar's "
                 "barber script, run by `rockstar.py`) and the game dumps.", ""]
        lines += ["## Shops", "", "| Id | Shop | Name | Area | Interior | Banner |", "|---|---|---|---|---|---|"]
        for row in text["shops"]:
            lines.append(f"| {row[1]} | `{row[2]}` | {self.labels.get(row[5], row[5])} | {row[-1].replace('_', ' ')} | "
                         f"{row[3]} | {row[6]} |")
        lines += ["", "Left out: " + ", ".join(f"`{k}`" for k in rules.LEFT_OUT_SHOPS) + " (no casino penthouse).", ""]
        stores = self.illenium_stores()
        if stores:
            lines += ["illenium-appearance's barber stores against ours (nearest shop):", ""]
            ours = [(row[2], (row[8], row[9], row[10])) for row in text["shops"]]
            for x, y, z in stores:
                key, d = min(((k, math.dist((x, y, z), c)) for k, c in ours), key=lambda kv: kv[1])
                lines.append(f"- ({x:.1f}, {y:.1f}, {z:.1f}): `{key}`, {d:.1f} m")
            lines.append("")
        lines += ["## Menus", "", "| Menu | Men | Women | Price range |", "|---|---|---|---|"]
        rows = [r for r in text["menus"] if r[0] == "row"]
        for name in self.rs["main"] + self.rs["makeup"]:
            mine = [r for r in rows if r[2] == name]
            if not mine:
                continue
            counts = Counter(r[1] for r in mine)
            prices = [r[9] for r in mine]
            lines.append(f"| {self.labels.get(self.rs['menus'][name]['option'], name)} | {counts.get('m', 0)} | "
                         f"{counts.get('f', 0)} | ${min(prices):,} - ${max(prices):,} |")
        lines += ["", f"Prices: Online price x {rules.PRICE_RATIO}, rounded (5 below $1,000, 50 below $10,000, else 250); "
                      "free rows stay free.", ""]
        lines += ["## Hairstyles newer than their source", ""]
        for sex in ("m", "f"):
            for label, name, drawable in self.newer[sex]:
                lines.append(f"- {sex}: {name} (`{label}`, drawable {drawable})")
        lines += ["", f"Priced at the {rules.NEWER_HAIR_PRICE}.", "", "## Hair overlays", ""]
        for sex in ("m", "f"):
            have = sum(1 for r in text["looks"] if r[0] == "overlay" and r[1] == sex)
            lines.append(f"- {sex}: {have} hair items with an overlay; none by their code: "
                         + (", ".join(self.no_overlay[sex]) or "none"))
        creator = self.creator_hairs()
        if creator:
            lines += ["", "Creator hairstyles (drawables 0 to n-1) without an overlay:"]
            for sex, count in creator.items():
                missing = [d for d in range(count) if f"{d}:0" in self.no_overlay[sex]]
                lines.append(f"- {sex}: {count} hairstyles, without: {missing or 'none'}")
        lines += ["", "## Notes", ""] + [f"- {n}" for n in self.notes] if self.notes else []
        (HERE / "report.md").write_bytes(("\n".join(lines) + "\n").encode("utf-8"))


def main() -> None:
    b = Build()
    text = b.rows()
    version = b.write(text)
    b.report(text, version)
    rows = [r for r in text["menus"] if r[0] == "row"]
    print(f"version {version}: {len(text['shops'])} shops, {len(rows)} rows "
          f"({sum(1 for r in rows if r[1] == 'm')} m, {sum(1 for r in rows if r[1] == 'f')} f), "
          f"{sum(1 for r in text['looks'] if r[0] == 'overlay')} hair overlays")


if __name__ == "__main__":
    main()
