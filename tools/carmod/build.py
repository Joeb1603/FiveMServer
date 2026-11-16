"""Build the car mod shop's data files from what Rockstar's script answered (rs_shops.json and
rs_menus.json.gz, made by rockstar.py and crawl.py), what the game said (raw/dump.json.gz, made by
dump.py) and our own rules (carrules.py). No client and no script source needed.

    python tools/carmod/build.py

Writes pd_carmod/data/*.tsv (tab-separated; the first row of each file is `version <v>`, the same in all)
and tools/carmod/report.md.

    shops.tsv   shop <id> <key> <area> <interior> <blip x y z> <name label> <banner> <blip sprite>
                     <entry ax ay az bx by bz width> <keeper model x y z heading>
                cut <id> intro|outro <car x y z heading> <cam1 xyz> <rot1 xyz> <fov1> <cam2 xyz> <rot2 xyz> <fov2> <ms> <route>
                     (no row: the shop has no cutscene, the car is modded where it stopped)
                door <id> <model> <x y z> <automatic rate>    (their garage doors, GET_SHOP_DOOR_NAME / GET_DOOR_DATA)
    menus.tsv   car <model> <root page> <refused reason>       (one row per land vehicle)
                page <id> <menu> <control> <group> <title label> <camera> <angle> <z> <radius> <min z> <max z> <look xyz>
                row <page> <index> <label> <right label> <numbers> <price> <opens> <locked> <camera angle> <z> <effect> <camera>
                     rows come in the order their menu moves through them; <price> is what their menu
                     charged when the row was bought (0: nothing to buy, the row is the current part or
                     opens a page); <effect> is what highlighting the row puts on the car (see below)
    labels.tsv  label <key> <English text>        (the game's own text; the menu asks the game first)

An effect is space-separated `key=value`: m<slot>=<index> (a mod; -1 stock), v<slot>=0|1 (variation:
custom tyres), t<slot>=0|1 (toggle mods: turbo, tyre smoke, xenon), c0/c1=<colour index> (primary,
secondary), x0/x1 (pearlescent, wheel colour), p1=<type>,<base>,<spec> and p2=<type>,<base> (paint
types), tint, n0..n3=0|1 (neons), nc=r,g,b (neon colour), sm=r,g,b (tyre smoke), pl (plate style), wt
(wheel type), lv / lv2 (livery, roof livery), xe (xenon colour), in / da (interior, dashboard colour),
nd=r,g,b (neon layout rows: this colour only when the car's own isn't one of the shop's neon colours),
bp=0|1 (tyres can burst), e<n>=0|1 (extras on), cp / cs=r,g,b|- (custom primary / secondary colour).
"""
import gzip
import hashlib
import json
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import carrules as rules  # noqa: E402

OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_carmod" / "data"
NEON_START = (True, False, False, False)     # crawl.py's car comes in with the left neon strip fitted


def num(value) -> str:
    if isinstance(value, bool):
        return "1" if value else "0"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        text = f"{value:.4f}".rstrip("0").rstrip(".")
        return text if text not in ("", "-0") else "0"
    return str(value)


def field(value) -> str:
    text = "" if value is None else str(value)
    return text.replace("\t", " ").replace("\n", " ") or "-"


def effect_text(effect: dict) -> str:
    parts = []
    for key, value in effect.items():
        if key == "mods":
            parts += [f"m{slot}={num(v if v is not None else -1)}" for slot, v in value.items()]
        elif key == "var":
            parts += [f"v{slot}={num(bool(v))}" for slot, v in value.items()]
        elif key == "toggles":
            parts += [f"t{slot}={num(bool(v))}" for slot, v in value.items()]
        elif key == "colours":
            parts += [f"c{i}={num(v)}" for i, v in value.items()]
        elif key == "extra":
            parts += [f"x{i}={num(v)}" for i, v in value.items()]
        elif key == "mod1":
            parts.append("p1=" + ",".join(num(value.get(str(i), -1)) for i in range(3)))
        elif key == "mod2":
            parts.append("p2=" + ",".join(num(value.get(str(i), -1)) for i in range(2)))
        elif key == "neon":
            parts += [f"n{i}={num(bool(v))}" for i, v in value.items()]
        elif key in ("neonColour", "neonDefault", "smoke", "customPrimary", "customSecondary"):
            short = {"neonColour": "nc", "neonDefault": "nd", "smoke": "sm", "customPrimary": "cp", "customSecondary": "cs"}[key]
            parts.append(f"{short}=" + (",".join(num(x) for x in value) if value else "-"))
        elif key == "extras":
            parts += [f"e{n}={num(bool(v))}" for n, v in value.items()]
        else:
            short = {"tint": "tint", "plate": "pl", "wheelType": "wt", "livery": "lv", "livery2": "lv2", "xenon": "xe",
                     "interior": "in", "dashboard": "da", "burst": "bp"}[key]
            parts.append(f"{short}={num(value)}")
    return " ".join(parts) or "-"


def main() -> None:
    shops = json.loads((HERE / "rs_shops.json").read_text(encoding="utf-8"))["shops"]
    source = HERE / "audit" / "rs_menus.partial.json.gz" if "--partial" in sys.argv else HERE / "rs_menus.json.gz"
    menus = json.loads(gzip.decompress(source.read_bytes()))
    dump = json.loads(gzip.decompress((HERE / "raw" / "dump.json.gz").read_bytes()))
    text = dump.get("text", {})
    pages, cars = menus["pages"], menus["cars"]

    labels = set()
    shop_rows = []
    for index, shop in enumerate(shops, start=1):
        ours = rules.SHOPS[shop["key"]]
        e, k = shop["entry"], shop["keeper"]
        shop_rows.append(["shop", index, shop["key"], ours["area"], shop["interior"], *map(num, shop["coords"]), shop["name"],
                          ours["banner"], ours["blip"], *map(num, e[0]), *map(num, e[1]), num(e[2]),
                          k["model"], *map(num, k["pos"]), num(k["heading"])])
        labels.add(shop["name"])
        for door in shop.get("doors", []):
            shop_rows.append(["door", index, door["model"].lower(), *map(num, door["pos"]), num(door["rate"])])
        for which in ("intro", "outro"):
            cut = shop[which]
            if cut["car"] == [0.0, 0.0, 0.0]:
                continue
            shop_rows.append(["cut", index, which, *map(num, cut["car"]), num(cut["heading"]), *map(num, cut["cam1"]),
                              *map(num, cut["rot1"]), num(cut["fov1"]), *map(num, cut["cam2"]), *map(num, cut["rot2"]),
                              num(cut["fov2"]), cut["ms"], ours.get("routes", {}).get(which, "-")])

    # Only the pages some car's menu reaches.
    reach, stack = set(), [c["root"] for c in cars.values() if c.get("root")]
    while stack:
        pid = stack.pop()
        if pid in reach or pid not in pages:
            continue
        reach.add(pid)
        stack += [r["opens"] for r in pages[pid]["rows"].values() if r.get("opens")]

    menu_rows, missing = [], Counter()
    for model in sorted(cars):
        car = cars[model]
        why = car.get("refused") or ("error" if car.get("error") else "")
        if model in rules.LEFT_OUT:
            why = "ours: " + rules.LEFT_OUT[model]
        menu_rows.append(["car", model, car.get("root") if not why else "-", why or "-"])
    for pid in sorted(reach):
        page = pages[pid]
        cam = page.get("camera") or {}
        look = cam.get("look", [0, 0, 0])
        menu_rows.append(["page", pid, page["menu"], page["control"], page["group"], field(page["title"]), cam.get("cam", "-"),
                          num(cam.get("angle", 0.0)), num(cam.get("z", 0.0)), num(cam.get("r", 4.9225)),
                          num(cam.get("minZ", 0.7)), num(cam.get("maxZ", 4.0)), *map(num, look)])
        labels.add(page["title"])
        # A row that leaves part of what the page changes untouched means "as the car came in" for that
        # part: the crawl's car came in stock, so for mods, toggles and neons that is "none" (the stock
        # row of a mod list has no effect of its own in the crawl). Written out so it undoes a bought part.
        # Neon strips the same way, from how the crawl's car came in (NEON_START): a
        # layout row sets all four. Their layout rows also set the colour, but only to keep it: the car's
        # own colour when it is one of the shop's, else their first (white). That is `nd`, applied by the
        # menu and the server only when the car's colour isn't a shop colour.
        touched = set()
        for row in page["rows"].values():
            for key, value in (row.get("effect") or {}).items():
                if key in ("mods", "var", "toggles", "neon"):
                    touched.update((key, slot) for slot in value)
        layout = page["menu"] == "CMM_LIGHTS_NEON" and page["control"] == 1
        # Their menu lists rows by index; the walk reached them starting from whatever was highlighted.
        page["order"] = sorted(page["order"])
        for index in page["order"]:
            row = page["rows"][str(index)]
            if not row.get("opens") and not row.get("locked"):
                effect = row.setdefault("effect", {})
                for key, slot in touched:
                    start = NEON_START[int(slot)] if key == "neon" else {"mods": -1, "var": False, "toggles": False}[key]
                    effect.setdefault(key, {}).setdefault(slot, start)
                if layout and "neonColour" in effect:
                    effect["neonDefault"] = effect.pop("neonColour")
            # What their menu charged when the row was bought; a row that was already on the car (never
            # bought by the walk) takes the price their menu gave it when it built the page.
            price = row["bought"][0]["cost"] if row.get("bought") else 0
            if not price and not row.get("opens") and not row.get("locked"):
                listed = page.get("costs", {}).get(str(index), 0)
                price = listed if isinstance(listed, int) and listed > 0 else 0
            opens = row.get("opens") or "-"
            if opens != "-" and opens not in pages:
                missing[opens] += 1
                opens = "-"
            rcam = row.get("camera") or {}
            menu_rows.append(["row", pid, index, field(row["label"]), field(row["right"]),
                              ",".join(num(x) if isinstance(x, (int, float)) else str(x) for x in row.get("ints", [])) or "-",
                              price, opens, num(bool(row.get("locked"))), num(rcam.get("angle", 0.0)), num(rcam.get("z", 0.0)),
                              effect_text(row.get("effect") or {}), rcam.get("cam") or "-"])
            labels.update([row["label"], row["right"]])

    labels.discard("")
    label_rows = [["label", key, text.get(key) or rules.LABELS.get(key, "")] for key in sorted(labels)]

    files = {"shops": shop_rows, "menus": menu_rows, "labels": label_rows}
    body = {name: "\n".join("\t".join(str(x) for x in r) for r in rows) for name, rows in files.items()}
    version = hashlib.sha1("".join(body.values()).encode()).hexdigest()[:10]
    OUT.mkdir(parents=True, exist_ok=True)
    for name, text_ in body.items():
        (OUT / f"{name}.tsv").write_bytes(f"version\t{version}\n{text_}\n".encode("utf-8"))

    write_report(shops, cars, pages, reach, missing, label_rows, version)
    sizes = {name: (OUT / f"{name}.tsv").stat().st_size // 1024 for name in files}
    print(f"version {version}: {len(shops)} shops, {sum(1 for r in menu_rows if r[0] == 'car')} cars, "
          f"{len(reach)} pages, {sum(1 for r in menu_rows if r[0] == 'row')} rows, sizes KB {sizes}")


def write_report(shops, cars, pages, reach, missing, label_rows, version) -> None:
    refused = Counter(c.get("refused") or ("error: " + c["error"][:60] if c.get("error") else "") for c in cars.values())
    lines = [f"# Car mod shop data (version {version})", "",
             "Generated by `tools/carmod/build.py` from Rockstar's car mod script (run by `rockstar.py` and `crawl.py`) "
             "and the game's data (`dump.py`). Don't edit by hand.", "", "## Shops", "",
             "| Shop | Interior | Entry box width | Lift (intro end) | Mechanic |", "|---|---|---|---|---|"]
    for shop in shops:
        lift = shop["intro"]["car"] if shop["intro"]["car"] != [0.0, 0.0, 0.0] else "none (modded where it stops)"
        lines.append(f"| {shop['key']} ({rules.SHOPS[shop['key']]['area']}) | {shop['interior']} | {shop['entry'][2]} | {lift} | "
                     f"{shop['keeper']['model']} |")
    lines += ["", "## Cars", "", f"{len(cars)} land vehicles walked.", "", "| Result | Cars |", "|---|---|"]
    for why, n in refused.most_common():
        lines.append(f"| {why or 'modded'} | {n} |")
    menus = Counter()
    for pid in reach:
        menus[pages[pid]["menu"]] += 1
    lines += ["", "## Pages", "", f"{len(reach)} different pages reached.", "", "| Menu | Pages |", "|---|---|"]
    for menu, n in sorted(menus.items()):
        lines.append(f"| {menu} | {n} |")
    if missing:
        lines += ["", f"Rows whose submenu was not walked (left out): {sum(missing.values())}"]
    no_text = [r[1] for r in label_rows if not r[2]]
    lines += ["", f"## Labels", "", f"{len(label_rows)} labels, {len(no_text)} without English text in the dump: "
              + ", ".join(no_text[:60])]
    sample = ["sultan", "adder", "baller", "bati", "blista", "police"]
    lines += ["", "## Sample cars", ""]
    for model in sample:
        car = cars.get(model, {})
        root = pages.get(car.get("root") or "")
        if not root:
            lines.append(f"- **{model}**: {car.get('refused') or car.get('error') or 'not walked'}")
            continue
        names = [root["rows"][str(i)]["label"] for i in root["order"]]
        lines.append(f"- **{model}**: " + ", ".join(names))
    (HERE / "report.md").write_bytes(("\n".join(lines) + "\n").encode("utf-8"))


if __name__ == "__main__":
    main()
