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


def pose_text(pose: dict) -> str:
    """What their code does to the car while a page (or row) is open: doors=4,5 raise=2:0.5 scenes=A,B."""
    if not pose:
        return "-"
    parts = []
    if pose.get("doors"):
        parts.append("doors=" + ",".join(str(d) for d in pose["doors"]))
    if pose.get("raise"):
        parts.append("raise=" + ",".join(f"{w}:{num(f)}" for w, f in pose["raise"].items()))
    if pose.get("scenes"):
        parts.append("scenes=" + ",".join(pose["scenes"]))
    return " ".join(parts) or "-"


# What only some pages may change. The crawl measures a row against the car as it drove in, so what their code
# had done to that one car on the way (an arena car's armour, a Formula's extra 9, the Slamtruck's wheels) came
# out on every row that car was the first to walk. {effect key: {slot or None: menus whose rows really set it}}
ONLY_ON = {
    "mods": {"16": {"CMM_ARMOUR"}, "24": {"CMM_WHEELS"}},
    "wheelType": {None: {"CMM_WHEELS"}},
    "dashboard": {None: {"CMM_LIGHT_COLOUR", "CMM_TRIM"}},
    "extras": {None: {"CMM_ROOF"}, "9": set()},
}
# Their neon colour page also lights the dashboard of the cars whose gauges glow in the neon's colour (the
# future-shock Deathbike): that is real, and different on every row.
GLOW = ("CMM_LIGHTS_NEON", 2)


def strip_stray(page: dict) -> None:
    """Takes off a page's rows what they don't set themselves (ONLY_ON)."""
    menu = page["menu"]
    for row in page["rows"].values():
        effect = row.get("effect") or {}
        for key, slots in ONLY_ON.items():
            if key not in effect:
                continue
            if None in slots:
                glow = key == "dashboard" and (menu, page["control"]) == GLOW
                if menu not in slots[None] and not glow:
                    del effect[key]
                    continue
            for slot, menus in slots.items():
                if slot is not None and menu not in menus:
                    effect[key].pop(slot, None)
            if isinstance(effect[key], dict) and not effect[key]:
                del effect[key]


# The tyre pages (CMM_WHEEL_ACCS) only change the car once a row is bought, and theirs never previews them, so
# the crawl has nothing for them. What their purchase does, by the row's label (carrules.py has the colours).
def tyre_effect(label: str):
    """The effect of a tyre row (tyre design, bulletproof tyres, smoke), or None for a row that isn't one."""
    if label in rules.TYRE_SMOKE:
        return {"toggles": {"20": True}, "smoke": list(rules.TYRE_SMOKE[label])}
    if label in rules.TYRES_BURST:
        return {"burst": rules.TYRES_BURST[label]}
    if label in rules.TYRE_DESIGN:
        return {"var": {"23": rules.TYRE_DESIGN[label], "24": rules.TYRE_DESIGN[label]}}
    if label in rules.HEADLIGHTS:
        return {"toggles": {"22": rules.HEADLIGHTS[label]}}
    return None


def sp_priced() -> set:
    """The menus story mode prices (crawl.SP_PRICED: the CASEs of their GET_SP_CARMOD_MENU_OPTION_COST)."""
    import crawl
    return crawl.SP_PRICED


def menu_rows_for(menus: dict, labels: set, missing: Counter, online_fill: bool) -> tuple:
    """car / page / row rows of one shop kind's crawl. online_fill: a row story mode leaves at its $350
    placeholder (a menu GET_SP_CARMOD_MENU_OPTION_COST has no case for) takes GTA Online's price."""
    pages, cars = menus["pages"], menus["cars"]
    priced = sp_priced() if online_fill else set()
    reach, stack = set(), [c["root"] for c in cars.values() if c.get("root")]
    while stack:
        pid = stack.pop()
        if pid in reach or pid not in pages:
            continue
        reach.add(pid)
        stack += [r["opens"] for r in pages[pid]["rows"].values() if r.get("opens")]
    rows, filled = [], 0
    for model in sorted(cars):
        car = cars[model]
        why = car.get("refused") or ("error" if car.get("error") else "")
        if model in rules.LEFT_OUT:
            why = "ours: " + rules.LEFT_OUT[model]
        rows.append(["car", model, car.get("root") if not why else "-", why or "-"])
    for pid in sorted(reach):
        page = pages[pid]
        cam = page.get("camera") or {}
        look = cam.get("look", [0, 0, 0])
        rows.append(["page", pid, page["menu"], page["control"], page["group"], field(page["title"]), cam.get("cam", "-"),
                     num(cam.get("angle", 0.0)), num(cam.get("z", 0.0)), num(cam.get("r", 4.9225)),
                     num(cam.get("minZ", 0.7)), num(cam.get("maxZ", 4.0)), *map(num, look), pose_text(page.get("pose"))])
        labels.add(page["title"])
        # A row that leaves part of what the page changes untouched means "as the car came in" for that
        # part: the crawl's car came in stock, so for mods, toggles and neons that is "none" (the stock
        # row of a mod list has no effect of its own in the crawl). Written out so it undoes a bought part.
        # Neon strips the same way, from how the crawl's car came in (NEON_START): a
        # layout row sets all four. Their layout rows also set the colour, but only to keep it: the car's
        # own colour when it is one of the shop's, else their first (white). That is `nd`, applied by the
        # menu and the server only when the car's colour isn't a shop colour.
        strip_stray(page)
        for row in page["rows"].values():
            tyre = tyre_effect(row["label"])
            if tyre is not None:
                row["effect"] = tyre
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
            if row["label"] in rules.LEFT_OUT_ROWS:
                continue
            effect = row.setdefault("effect", {})
            if not row.get("opens") and not row.get("locked") and not row.get("upgrade"):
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
            if online_fill and price == 350 and page["menu"] not in priced:
                online = page.get("online", {}).get(str(index))
                if isinstance(online, int) and online > 0:
                    price, filled = online, filled + 1
            text = effect_text(effect)
            if row.get("upgrade"):                    # Benny's: this row turns the car into its custom model
                first = (row.get("ints") or [0])[0]
                price = first if isinstance(first, int) else 0
                text = f"up={row['upgrade']}"
            opens = row.get("opens") or "-"
            if opens != "-" and opens not in pages:
                missing[opens] += 1
                opens = "-"
            # A row that changes nothing here can't be bought (Benny's explosives, a lone "stock" row): locked.
            # Wheel Color and Tire Design open a shared page once custom wheels are on (the menu and server do it).
            locked = bool(row.get("locked")) or (text == "-" and opens == "-" and row["label"] not in rules.OPENS_WITH_RIMS)
            rcam = row.get("camera") or {}
            rows.append(["row", pid, index, field(row["label"]), field(row["right"]),
                         ",".join(num(x) if isinstance(x, (int, float)) else str(x) for x in row.get("ints", [])) or "-",
                         price, opens, num(locked), num(rcam.get("angle", 0.0)), num(rcam.get("z", 0.0)),
                         text, rcam.get("cam") or "-", pose_text(row.get("pose")) if "pose" in row else "="])
            labels.update([row["label"], row["right"]])
    return rows, reach, filled


def upgrade_rows(menus: dict) -> list:
    """Benny's conversions their menu offers (upgrade rows of the crawl), with what their
    CONFIGURE_SUPERMOD_VEHICLE puts on the new car (rs_upgrades.json.gz, crawl.py upgrades):
        upgrade <base> <custom> <stock effect> <copied fields>
        when <base> <custom> <old field> <old value> <effect>"""
    bases = {model: upgrades_of(menus, model) for model in menus["cars"]}   # which base car offers which custom
    tables = json.loads(gzip.decompress((HERE / "rs_upgrades.json.gz").read_bytes()))["upgrades"]
    out = []
    for t in tables:
        if t.get("error") or t["model"] not in bases.get(t["base"], set()):
            continue
        out.append(["upgrade", t["base"], t["model"], effect_text(t["stock"]), ",".join(t["copied"]) or "-"])
        for key, table in sorted(t["when"].items()):
            for value, changed in table.items():
                out.append(["when", t["base"], t["model"], key, value.replace(" ", ""), effect_text(changed)])
    return out


def upgrades_of(menus: dict, model: str) -> set:
    """The custom models a car's Benny's menu offers to turn it into."""
    out, stack, seen = set(), [menus["cars"][model].get("root")], set()
    while stack:
        pid = stack.pop()
        if not pid or pid in seen or pid not in menus["pages"]:
            continue
        seen.add(pid)
        for row in menus["pages"][pid]["rows"].values():
            if row.get("upgrade"):
                out.add(row["upgrade"])
            if row.get("opens"):
                stack.append(row["opens"])
    return out


def shot_rows(index: int, shop: dict) -> list:
    """Benny's first-visit cutscene (PROCESS_CUTSCENE_BENNYS_GARAGE, recorded by rockstar.py): a move from
    where the intro's camera ended, then spline shots between two cameras, with their hand-held shake.
        shot <id> <n> <from xyz> <from rot> <from fov> <to xyz> <to rot> <to fov> <ms> <shake>"""
    shots, cams, nodes = [], {}, []
    for i, (kind, args) in enumerate(shop.get("cutscene") or []):
        if kind == "params":
            intro = shop["intro"]
            shots.append([intro["cam2"], intro["rot2"], intro["fov2"], args[1], args[2], args[3], args[4], 0.0])
        elif kind == "createWithParams":
            cams[100 + i + 1] = args[1:4]           # the recorder answered each new camera with 100 + its call number
        elif kind == "splineNode":
            nodes.append((cams.get(args[1]), args[2]))
        elif kind == "shake" and nodes:
            (a, _), (b, ms) = nodes[0], nodes[-1]
            shots.append([a[0], a[1], a[2], b[0], b[1], b[2], ms, args[2]])
            nodes = []
    return [["shot", index, n, *map(num, s[0]), *map(num, s[1]), num(s[2]), *map(num, s[3]), *map(num, s[4]), num(s[5]),
             s[6], num(s[7])] for n, s in enumerate(shots, start=1)]


def main() -> None:
    shops = json.loads((HERE / "rs_shops.json").read_text(encoding="utf-8"))["shops"]
    source = HERE / "audit" / "rs_menus.partial.json.gz" if "--partial" in sys.argv else HERE / "rs_menus.json.gz"
    menus = json.loads(gzip.decompress(source.read_bytes()))
    bennys = json.loads(gzip.decompress((HERE / "rs_menus_bennys.json.gz").read_bytes()))
    dump = json.loads(gzip.decompress((HERE / "raw" / "dump.json.gz").read_bytes()))
    text = dump.get("text", {})

    labels = set()
    shop_rows = []
    for index, shop in enumerate(shops, start=1):
        ours = rules.SHOPS[shop["key"]]
        e, k = shop["entry"], shop["keeper"]
        shop_rows.append(["shop", index, shop["key"], ours["area"], shop["interior"], *map(num, shop["coords"]), shop["name"],
                          ours["banner"], ours["blip"], *map(num, e[0]), *map(num, e[1]), num(e[2]),
                          k["model"], *map(num, k["pos"]), num(k["heading"]), ours.get("kind", "lsc"),
                          *map(num, ours.get("facing", (0.0, 360.0)))])
        labels.add(shop["name"])
        for door in shop.get("doors", []):
            shop_rows.append(["door", index, door["model"].lower(), *map(num, door["pos"]), num(door["rate"])])
        if shop.get("lamp"):
            lamp = shop["lamp"]
            shop_rows.append(["lamp", index, lamp["model"].lower(), *map(num, lamp["pos"]), num(lamp["heading"]),
                              num(lamp["hideMap"])])
        for which in ("intro", "outro"):
            cut = shop[which]
            if cut["car"] == [0.0, 0.0, 0.0]:
                continue
            shop_rows.append(["cut", index, which, *map(num, cut["car"]), num(cut["heading"]), *map(num, cut["cam1"]),
                              *map(num, cut["rot1"]), num(cut["fov1"]), *map(num, cut["cam2"]), *map(num, cut["rot2"]),
                              num(cut["fov2"]), cut["ms"], ours.get("routes", {}).get(which, "-")])
        shop_rows += shot_rows(index, shop)

    missing = Counter()
    menu_rows, reach, filled = menu_rows_for(menus, labels, missing, online_fill=True)
    bennys_rows, bennys_reach, _ = menu_rows_for(bennys, labels, missing, online_fill=False)
    bennys_rows += upgrade_rows(bennys)

    labels.discard("")
    label_rows = [["label", key, text.get(key) or rules.LABELS.get(key, "")] for key in sorted(labels)]

    files = {"shops": shop_rows, "menus": menu_rows, "menus_bennys": bennys_rows, "labels": label_rows}
    body = {name: "\n".join("\t".join(str(x) for x in r) for r in rows) for name, rows in files.items()}
    version = hashlib.sha1("".join(body.values()).encode()).hexdigest()[:10]
    OUT.mkdir(parents=True, exist_ok=True)
    for name, text_ in body.items():
        (OUT / f"{name}.tsv").write_bytes(f"version\t{version}\n{text_}\n".encode("utf-8"))

    write_report(shops, menus["cars"], menus["pages"], reach, missing, label_rows, version, bennys, bennys_reach, filled)
    sizes = {name: (OUT / f"{name}.tsv").stat().st_size // 1024 for name in files}
    print(f"version {version}: {len(shops)} shops, {sum(1 for r in menu_rows if r[0] == 'car')} cars, "
          f"{len(reach)} pages, {sum(1 for r in menu_rows if r[0] == 'row')} rows (LSC; {filled} story-mode $350 rows "
          f"priced as Online); Benny's {len(bennys_reach)} pages, {sum(1 for r in bennys_rows if r[0] == 'upgrade')} upgrades; "
          f"sizes KB {sizes}")


def write_report(shops, cars, pages, reach, missing, label_rows, version, bennys=None, bennys_reach=(), filled=0) -> None:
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
    if filled:
        lines += ["", f"{filled} LSC rows story mode leaves at its $350 placeholder take GTA Online's price."]
    if bennys:
        b_cars = bennys["cars"]
        accepted = sorted(m for m, c in b_cars.items() if c.get("root"))
        ups = []
        for page in bennys["pages"].values():
            for row in page["rows"].values():
                if row.get("upgrade"):
                    ups.append((row["upgrade"], (row.get("ints") or [0])[0]))
        lines += ["", "## Benny's (GTA Online)", "", f"{len(accepted)} of {len(b_cars)} land vehicles accepted, "
                  f"{len(bennys_reach)} pages.", "", "Accepted: " + ", ".join(accepted), "", "| Upgrade to | Price |", "|---|---|"]
        for model, price in sorted(set(ups)):
            lines.append(f"| {model} | {price:,} |" if isinstance(price, int) else f"| {model} | {price} |")
        # The custom models Benny's makes out of another car (the car websites don't sell them either).
        made = sorted({u for m, c in b_cars.items() if c.get("root") for u in upgrades_of(bennys, m) if u != m})
        lines += ["", "Made only at Benny's: " + ", ".join(f"'{m}'" for m in made)]
        refused_b = Counter(c.get("refused") for c in b_cars.values() if c.get("refused"))
        lines += ["", "| Benny's refusal | Cars |", "|---|---|"] + [f"| {w} | {n} |" for w, n in refused_b.most_common()]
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
