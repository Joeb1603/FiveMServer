"""Build the gun shop's data files from what Rockstar's script answered (rs_wall.json, rs_catalogue.json,
made by rockstar.py), what the game itself said (raw/dump.json, made by dump.py) and our own rules
(gunrules.py). No client and no script source needed.

    python tools/guns/build.py

Writes pd_guns/data/*.tsv (tab-separated; the first row of each file is `version <v>`, the same in all)
and tools/guns/report.md.

    shops.tsv        shop <id> <key> <interior> <area> <x y z> <room> <clerk model> <x y z heading>
                     locate <shop> <index> <weapons|armour> <label> <x y z> <start group> <start slot>
                     area <shop> <locate> <ax ay az> <bx by bz> <width>      (a box between two points)
                     hide <shop> <x y z> <radius> <model>     map props hidden while browsing (their script's list)
                     prop <shop> <model> <x y z> <rot xyz>    props put in their place (backboard, grenade cabinet)
    wall.tsv         slot <shop> <group> <slot> <key> <locate> <pos xyz> <rot xyz> <selected offset xyz>
                          <selected rot xyz> <cam pos xyz> <cam rot xyz> <fov> <close-up pos xyz>
                          <close-up rot xyz> <close-up fov> <up> <down> <left> <right>   (neighbours "g.s" or -)
    weapons.tsv      weapon <key> <hash> <kind> <price> <name label> <description label> <ammo type hash>
                            <ammo price> <rounds per purchase> <rounds with the weapon> <max ammo> <prop model>
                            <armour value> <damage> <fire rate> <accuracy> <range> <English name>
    components.tsv   comp <weapon key> <component> <hash> <mod type> <default 0|1> <price> <name label>
                          <description label> <damage> <fire rate> <accuracy> <range> <English name>
    tints.tsv        tint <weapon key> <index> <price> <label> <English name>
    labels.tsv       label <key> <English text>          (fallback when the game has no such label)
"""
import hashlib
import json
import statistics
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import gunrules as rules  # noqa: E402

OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_guns" / "data"
KINDS = {"ITEM_TYPE_GUN": "gun", "ITEM_TYPE_MELEE": "melee", "ITEM_TYPE_NADE": "nade", "ITEM_TYPE_ARMOUR": "armour",
         "ITEM_TYPE_PARACHUTE": "parachute", "ITEM_TYPE_PETROLTANK": "petrol"}
# Things that hang on the wall as an ordinary prop instead of a weapon object (their script's own list).
PROPS = {"ARMOUR_0": "prop_armour_pickup", "ARMOUR_1": "prop_bodyarmour_02", "ARMOUR_2": "prop_bodyarmour_03",
         "ARMOUR_3": "prop_bodyarmour_04", "ARMOUR_4": "prop_bodyarmour_05", "GADGET_PARACHUTE": "p_parachute_s_shop",
         "WEAPON_KNIFE": "prop_w_me_knife_01", "WEAPON_BOTTLE": "prop_w_me_bottle", "WEAPON_DAGGER": "prop_w_me_dagger",
         "WEAPON_HATCHET": "prop_w_me_hatchet"}
LOCATES = {"LOCATE_TYPE_WEAPONS": "weapons", "LOCATE_TYPE_BODYARMOUR": "armour"}
ARMOUR_GROUP = 16
START = {"weapons": "WEAPON_PISTOL", "armour": "ARMOUR_0"}


def num(value) -> str:
    if isinstance(value, bool):
        return "1" if value else "0"
    if isinstance(value, int):
        return str(value)
    text = f"{value:.4f}".rstrip("0").rstrip(".")
    return text if text not in ("", "-0") else "0"


def rounded(price: float) -> int:
    for limit, step in rules.ROUNDING:
        if price < limit:
            return max(step, int(round(price / step)) * step)
    return int(price)


class Build:
    def __init__(self):
        self.wall = json.loads((HERE / "rs_wall.json").read_text(encoding="utf-8"))["shops"]
        self.catalogue = json.loads((HERE / "rs_catalogue.json").read_text(encoding="utf-8"))["weapons"]
        self.dump = json.loads((HERE / "raw" / "dump.json").read_text(encoding="utf-8"))
        self.texts = self.dump["labels"]
        self.notes = []          # lines for the report
        self.price_source = {}
        self.ratio = self.price_ratio()
        self.per_round = self.ammo_prices()

    # ---- prices ------------------------------------------------------------------------------------------

    def price_ratio(self) -> float:
        """Story price over Online price, for the weapons that have their own story price."""
        ratios = [w["story"]["cost"] / w["online"]["cost"] for w in self.catalogue.values()
                  if w["inStory"] and w["type"] != "ITEM_TYPE_ARMOUR" and w["story"]["cost"] > 0 and w["online"]["cost"] > 0
                  and w["story"]["cost"] != w["online"]["cost"]]
        return round(statistics.median(ratios), 3)

    def price(self, key: str) -> int:
        w = self.catalogue[key]
        if w["weapon"] in rules.PRICE_OVERRIDES:
            self.price_source[key] = "ours"
            return rules.PRICE_OVERRIDES[w["weapon"]]
        if w["inStory"] and w["story"]["cost"] > 0:
            self.price_source[key] = "story"
            return w["story"]["cost"]
        if w["online"]["cost"] > 0:
            self.price_source[key] = "online x ratio"
            return rounded(w["online"]["cost"] * self.ratio)
        self.price_source[key] = "game data"
        return w["story"]["cost"]

    def fact(self, key: str) -> dict:
        return self.dump["weapons"].get(str(self.catalogue[key]["hash"]), {})

    def ammo_prices(self) -> dict:
        """Price of one round per ammo type: the cheapest story-mode weapon that takes it (ammo is shared
        between the weapons of a type, so it has to cost the same whichever gun you buy it through)."""
        best = {}
        for key, w in self.catalogue.items():
            ammo = self.fact(key).get("ammoType", 0)
            if KINDS[w["type"]] not in ("gun", "petrol") or not ammo or not w["ammoCount"]:
                continue
            if w["weapon"] in rules.AMMO_PRICE_OVERRIDES:
                continue
            if w["inStory"] and w["story"]["ammo"] > 0:
                cost, rank = w["story"]["ammo"] / w["ammoCount"], 0
            elif w["online"]["ammo"] > 0:
                cost, rank = w["online"]["ammo"] * self.ratio / w["ammoCount"], 1
            else:
                continue
            if ammo not in best or (rank, cost) < best[ammo]:
                best[ammo] = (rank, cost)
        return {ammo: cost for ammo, (rank, cost) in best.items()}

    def ammo_price(self, key: str) -> int:
        w = self.catalogue[key]
        ammo = self.fact(key).get("ammoType", 0)
        if not ammo or not w["ammoCount"]:
            return 0
        if ammo in self.per_round:
            return max(1, int(round(self.per_round[ammo] * w["ammoCount"])))
        return rules.AMMO_PRICE_OVERRIDES.get(w["weapon"], 0)

    def part_price(self, part: dict, default: bool = False) -> int:
        if default:
            return 0
        if part.get("storyCost", -1) > 0:
            return part["storyCost"]
        if part["cost"] > 0:
            return rounded(part["cost"] * self.ratio)
        return max(0, part.get("storyCost", 0))

    # ---- rows --------------------------------------------------------------------------------------------

    def slot_key(self, slot: dict) -> str:
        return f"ARMOUR_{slot['slot']}" if slot["type"] == "ITEM_TYPE_ARMOUR" else slot["weapon"]

    def reachable(self, shop: dict) -> dict:
        """The slots of each browse spot that can be reached with the arrow keys, by their neighbour table."""
        slots = {(s["group"], s["slot"]): s for s in shop["slots"]}
        result = {}
        for locate, start_key in START.items():
            mine = {k: s for k, s in slots.items() if (k[0] == ARMOUR_GROUP) == (locate == "armour")}
            start = next(k for k, s in mine.items() if self.slot_key(s) == start_key)
            seen, todo = {start}, [start]
            while todo:
                for target in slots[todo.pop()]["nav"].values():
                    target = tuple(target)
                    if target in mine and target not in seen:
                        seen.add(target)
                        todo.append(target)
            for k in mine:
                if k not in seen:
                    self.notes.append(f"{shop['key']}: {self.slot_key(mine[k])} ({k[0]}.{k[1]}) can't be reached from the start and is left out")
            result[locate] = (start, seen)
        return result

    def rows(self) -> dict:
        shops, wall = [], []
        sold = set()
        for shop_id, shop in enumerate(self.wall, 1):
            keeper = shop["keeper"]
            shops.append(["shop", shop_id, shop["key"], shop["interior"], rules.SHOP_AREAS[shop["key"]], *shop["coords"],
                          shop["room"], keeper["model"].lower(), *keeper["pos"], keeper["heading"]])
            reach = self.reachable(shop)
            locate_index = {}
            for locate in shop["locates"]:
                kind = LOCATES.get(locate["type"])
                if not kind:
                    continue                      # the outfit rack: clothes, not ours
                index = len(locate_index)
                locate_index[kind] = index
                start = reach[kind][0]
                shops.append(["locate", shop_id, index, kind, locate["label"], *locate["pos"], start[0], start[1]])
                for a, b, width in locate["entries"]:
                    shops.append(["area", shop_id, index, *a, *b, width])
            for hide in shop["hides"]:
                shops.append(["hide", shop_id, *hide["pos"], hide["radius"], hide["model"]])
            for prop in shop["props"]:
                shops.append(["prop", shop_id, prop["model"], *prop["pos"], *prop["rot"]])
            for slot in shop["slots"]:
                kind = "armour" if slot["group"] == ARMOUR_GROUP else "weapons"
                here = (slot["group"], slot["slot"])
                if here not in reach[kind][1]:
                    continue
                nav = []
                for direction in ("up", "down", "left", "right"):
                    target = slot["nav"].get(direction)
                    nav.append(f"{target[0]}.{target[1]}" if target and tuple(target) in reach[kind][1] else "-")
                key = self.slot_key(slot)
                sold.add(key)
                wall.append(["slot", shop_id, slot["group"], slot["slot"], key, locate_index[kind], *slot["pos"], *slot["rot"],
                             *slot["selPos"], *slot["selRot"], *slot["cam"]["pos"], *slot["cam"]["rot"], slot["cam"]["fov"],
                             *slot["camClose"]["pos"], *slot["camClose"]["rot"], slot["camClose"]["fov"], *nav])
        weapons, comps, tints, labels = [], [], [], {}

        def label(key: str) -> str:
            if key and key in self.texts:
                labels[key] = self.texts[key]
                return key
            return "-"

        for key, w in self.catalogue.items():
            if key not in sold:
                continue
            fact = self.fact(key)
            kind = KINDS[w["type"]]
            ammo = fact.get("ammoType", 0) if kind in ("gun", "nade", "petrol") else 0
            hud = fact.get("hud") or {}
            max_ammo = fact.get("maxAmmo", 0) or 0
            price = self.price(key)
            if kind == "nade":
                per_buy, given, ammo_price = 1, 1, price
            elif kind == "petrol":
                per_buy, given, ammo_price = max_ammo, max_ammo, self.catalogue[key]["story"]["ammo"]
            elif kind == "gun" and ammo:
                per_buy, given, ammo_price = w["ammoCount"], min(max_ammo or 9999, w["clip"] * 4), self.ammo_price(key)
            else:
                per_buy, given, ammo_price, ammo = 0, 0, 0, 0
            name = self.texts.get(w["label"]) or key
            weapons.append(["weapon", key, w["hash"], kind, price, label(w["label"]), label(w["desc"]), ammo, ammo_price, per_buy,
                            given, max_ammo, PROPS.get(key, "-"), rules.ARMOUR_LEVELS[w["level"]] if kind == "armour" else 0,
                            hud.get("d", 0), hud.get("s", 0), hud.get("a", 0), hud.get("r", 0), name])
            # A free part in a group with no standard part is the standard one (the plain knuckle duster).
            groups = {}
            for part in w["components"]:
                groups.setdefault(part["modType"], []).append(part)
            for group in groups.values():
                free = [part for part in group if self.part_price(part) == 0]
                if not any(part["default"] for part in group) and len(free) == 1:
                    free[0]["default"] = True
            for part in w["components"]:
                if part["label"] not in self.texts:
                    self.notes.append(f"{key}: attachment {part['component']} has no name in the game and is left out")
                    continue
                part_fact = self.dump["components"].get(f"{w['hash']}:{part['hash']}", {})
                part_hud = part_fact.get("hud") or {}
                comps.append(["comp", key, part["component"], part["hash"], part["modType"], part["default"],
                              self.part_price(part, part["default"]), label(part["label"]), label(part["desc"]),
                              part_hud.get("d", 0), part_hud.get("s", 0), part_hud.get("a", 0), part_hud.get("r", 0),
                              self.texts[part["label"]]])
            count = fact.get("tints", 0)
            for tint in w["tints"]:
                if tint["type"] != "GUNSHOP_TINT_WEAPON" or tint["label"] not in self.texts or not 0 <= tint["index"] < count:
                    continue
                tints.append(["tint", key, tint["index"], 0 if tint["index"] == 0 else self.part_price(tint), label(tint["label"]),
                              self.texts[tint["label"]]])
        for key in self.texts:           # the menu's own words
            if key.startswith(("GS_", "ITEM_", "WCT_SUB", "S_G_", "BLIP_")):
                labels[key] = self.texts[key]
        label_rows = [["label", key, text.replace("\t", " ").replace("\n", " ")] for key, text in sorted(labels.items())]
        return {"shops": shops, "wall": wall, "weapons": weapons, "components": comps, "tints": tints, "labels": label_rows}

    # ---- output ------------------------------------------------------------------------------------------

    def write(self) -> None:
        tables = self.rows()
        text = {name: "\n".join("\t".join(num(c) if not isinstance(c, str) else c for c in row) for row in rows)
                for name, rows in tables.items()}
        version = hashlib.sha1("\n".join(text[name] for name in sorted(text)).encode("utf-8")).hexdigest()[:10]
        OUT.mkdir(parents=True, exist_ok=True)
        for name, body in text.items():
            (OUT / f"{name}.tsv").write_bytes(f"version\t{version}\n{body}\n".encode("utf-8"))
        self.report(tables, version)
        print(f"version {version}: " + ", ".join(f"{len(rows)} {name} rows" for name, rows in tables.items()))
        print(f"story/Online price ratio {self.ratio}; {len(self.notes)} notes in tools/guns/report.md")

    def report(self, tables: dict, version: str) -> None:
        lines = [f"# Gun shop data report (version {version}, game build {self.dump.get('build')})", "",
                 f"Story price over Online price, middle value: **{self.ratio}** (used for weapons and parts story mode never sold).", ""]
        lines += ["## Notes", ""] + ([f"- {note}" for note in sorted(set(self.notes))] or ["- none"]) + [""]
        lines += ["## Left out by our rules", ""] + [f"- {name}: {why}" for name, why in rules.LEFT_OUT.items()] + [""]
        lines += ["## What is sold", "", "| Item | Kind | Price | From | Ammo | Parts | Tints |", "|---|---|---|---|---|---|---|"]
        parts = {}
        for row in tables["components"]:
            parts.setdefault(row[1], []).append(row)
        tint_count = {}
        for row in tables["tints"]:
            tint_count[row[1]] = tint_count.get(row[1], 0) + 1
        for row in tables["weapons"]:
            key, kind, price, ammo_price, per_buy = row[1], row[3], row[4], row[8], row[9]
            ammo = f"${ammo_price} x{per_buy}" if per_buy and kind != "nade" else ""
            lines.append(f"| {row[18]} (`{key}`) | {kind} | ${price:,} | {self.price_source.get(key, '')} | {ammo} | "
                         f"{len(parts.get(key, []))} | {tint_count.get(key, 0)} |")
        lines += ["", "## Attachments", "", "| Weapon | Part | Type | Price |", "|---|---|---|---|"]
        for key, rows in parts.items():
            for row in rows:
                lines.append(f"| `{key}` | {row[13]} | {row[4]} | {'default' if row[5] else '$' + format(row[6], ',')} |")
        for shop_id in (1, 2):
            shop = self.wall[shop_id - 1]
            lines += ["", f"## Wall of a `{shop['interior']}` shop ({shop['key']})", "", "| Slot | Item | Up | Down | Left | Right |", "|---|---|---|---|---|---|"]
            for row in tables["wall"]:
                if row[1] == shop_id:
                    lines.append(f"| {row[2]}.{row[3]} | `{row[4]}` | " + " | ".join(str(c) for c in row[-4:]) + " |")
        (HERE / "report.md").write_bytes(("\n".join(lines) + "\n").encode("utf-8"))


if __name__ == "__main__":
    Build().write()
