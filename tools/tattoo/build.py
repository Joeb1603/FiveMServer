"""Turn what Rockstar's tattoo shop script answered (rs_tattoo.json) and the game's data (raw/dump.json)
into the tattoo parlours' data files, and write tools/tattoo/report.md.

    python tools/tattoo/build.py

Writes txData/.../[custom]/pd_tattoo/data/*.tsv, one tab-separated row per line, a `version` row first in
each (the same in all; the server refuses a client on another version):

  shops.tsv    shop <id> <key> <interior> <name label> <banner> <x y z> <room> <model> <ax ay az aheading>
                    <cx cy cz cheading> <e1x e1y e1z> <e2x e2y e2z> <width> <bx by bz bheading> <door model>
                    <dx dy dz> <outfit> <area>
               (a = the artist's spot in their shop, c = their counter spot, e = their entry box, b = where the
               player is shown while browsing; outfit = component:drawable:texture,...)
  tattoos.tsv  tattoo <key> <sex> <menu row> <order> <label> <collection> <preset> <price> <group> <upgrade>
                      <dlc> <camera> <arm>
               (key = collection:preset as unsigned hashes; menu row 0-8 = their zone rows; order = their
               menu order within the row, newest first; upgrade/dlc 1/0 feed their overlap rule)
  overlap.tsv  overlap <worn group> <new group>,<new group>,...   (their DO_TATTOO_GROUPS_OVERLAP)
               fee <price>                                       (putting a bought tattoo back on)
               menu <row> <label>
  labels.tsv   label <name> <English text>   (fallback when the game's text block isn't loaded)
"""
import hashlib
import json
import re
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rscript  # noqa: E402
import tattrules as rules  # noqa: E402

OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_tattoo" / "data"
ILLENIUM = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[standalone]" / "illenium-appearance" / "shared" / "tattoos.lua"
MENU_ROWS = ["TAT_ZONE_0a", "TAT_ZONE_0b", "TAT_ZONE_0c", "TAT_ZONE_0d", "TAT_ZONE_1", "TAT_ZONE_2", "TAT_ZONE_3",
             "TAT_ZONE_4", "TAT_ZONE_5"]


def rounded(price: float) -> int:
    for limit, step in rules.ROUNDING:
        if price < limit:
            return int(max(step, round(price / step) * step))
    return int(price)


def num(value) -> str:
    if isinstance(value, float):
        text = f"{value:.4f}".rstrip("0").rstrip(".")
        return text if text not in ("-0", "") else "0"
    return str(value)


def family(label: str) -> str:
    return re.sub(r"_(F_|M_)?\d+$", "", label)


class Build:
    def __init__(self):
        self.rs = json.loads((HERE / "rs_tattoo.json").read_text(encoding="utf-8"))
        self.dump = json.loads((HERE / "raw" / "dump.json").read_text(encoding="utf-8"))
        self.labels = self.dump.get("labels", {})
        self.notes = []
        self.sources = Counter()
        self.left_out = []
        # The game's own cost per tattoo, and whether its family's costs are real prices (they differ).
        self.game_cost, family_costs = {}, defaultdict(set)
        for sex, items in self.dump["items"].items():
            for e in items:
                self.game_cost[(sex, f"{e['coll']}:{e['preset']}")] = e["cost"]
                family_costs[family(e["label"])].add(e["cost"])
        self.real_family = {f for f, costs in family_costs.items() if len(costs) > 1}

    def price(self, sex: str, key: str, t: dict, row_median: float) -> int:
        online = t["price"]
        if online > 0:
            self.sources["Online (their tunables)"] += 1
        else:
            cost = self.game_cost.get((sex, key), 0)
            if cost > 0 and family(t["label"]) in self.real_family:
                online = cost
                self.sources["game data's cost"] += 1
            else:
                online = row_median
                self.sources["menu row median"] += 1
        return rounded(online * rules.PRICE_RATIO)

    def rows(self) -> dict:
        text = defaultdict(list)
        for s in self.rs["shops"]:
            if s["key"] in rules.LEFT_OUT_SHOPS:
                continue
            k = s["keeper"]
            outfit = ",".join(f"{c}:{d}:{t}" for c, d, t in k["components"]) or "-"
            # Their artist spot is at floor height in one interior and at standing height (a metre up) in the
            # other (v_tattoo2); the browse spot is always at standing height. Ours is always the floor.
            pos, counter = list(k["pos"]), list(k["counter"])
            if pos[2] > s["browse"]["pos"][2] - 0.5:
                self.notes.append(f"`{s['key']}`: their artist spot is at standing height; put on the floor.")
            for spot in (pos, counter):
                if spot[2] > s["browse"]["pos"][2] - 0.5:
                    spot[2] = round(spot[2] - 1.0, 4)
            text["shops"].append(["shop", s["id"], s["key"], s["interior"], s["name"], s["logo"], *s["coords"], s["room"],
                                  k["model"], *pos, k["heading"], *counter, k["counterHeading"],
                                  *s["entry"]["a"], *s["entry"]["b"], s["entry"]["width"], *s["browse"]["pos"],
                                  s["browse"]["heading"], s["door"]["model"], *s["door"]["pos"], outfit,
                                  rules.SHOP_AREAS.get(s["key"], "-").replace(" ", "_")])
        for sex, body in sorted(self.rs["bodies"].items()):
            by_row = defaultdict(list)
            for t in body["tattoos"].values():
                if t["price"] > 0:
                    by_row[t["menu"]].append(t["price"])
            medians = {row: statistics.median(prices) for row, prices in by_row.items()}
            for key, t in sorted(body["tattoos"].items(), key=lambda kv: (kv[1]["menu"], kv[1]["order"])):
                if not t["unlocked"]:
                    self.left_out.append((sex, t["label"], "a crew emblem (no crews here)"))
                    continue
                price = self.price(sex, key, t, medians.get(t["menu"], 0))
                text["tattoos"].append(["tattoo", key, sex, t["menu"], t["order"], t["label"], t["coll"], t["preset"], price,
                                        t["group"], int(t["upgrade"] != 0), int(t["dlc"]), t["camera"], t["arm"]])
        overlaps = defaultdict(list)
        for worn, new in self.rs["overlaps"]:
            overlaps[worn].append(new)
        for worn in sorted(overlaps):
            text["overlap"].append(["overlap", worn, ",".join(sorted(overlaps[worn]))])
        text["overlap"].append(["fee", rounded(self.rs["fee"] * rules.PRICE_RATIO)])
        for row, label in enumerate(MENU_ROWS):
            text["overlap"].append(["menu", row, label])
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

    def illenium_check(self, text: dict) -> list:
        """Every tattoo in illenium's own list should be one we sell (for the body it names)."""
        if not ILLENIUM.exists():
            return ["illenium's list not found"]
        lua = ILLENIUM.read_text(encoding="utf-8")
        ours = {(row[2], row[1]) for row in text["tattoos"]}
        missing, total = [], 0
        for block in re.findall(r"\{([^{}]*)\}", lua):
            fields = dict(re.findall(r'(\w+)\s*=\s*"([^"]*)"', block))
            if fields.get("zone") == "ZONE_HAIR" or "collection" not in fields:
                continue
            for sex, field in (("m", "hashMale"), ("f", "hashFemale")):
                if fields.get(field):
                    total += 1
                    key = f"{rscript.joaat(fields['collection'])}:{rscript.joaat(fields[field])}"
                    if (sex, key) not in ours:
                        missing.append(f"{sex} {fields.get('name')} ({fields.get('label')})")
        return [f"{total - len(missing)} of illenium's {total} tattoo/body pairs are sold here. The others are "
                f"not in the game's shop list for that body, or their menu doesn't list them."] + missing

    def report(self, text: dict, version: str) -> None:
        lines = ["# Tattoo parlours: build report", "", f"Data version `{version}`. Made by `tools/tattoo/build.py` from "
                 "Rockstar's tattoo shop script (run by `rockstar.py`) and the game's tattoo list (`dump.py`).", "",
                 "## Shops", "", "| id | key | area | name | interior | artist | browse spot |", "|---|---|---|---|---|---|---|"]
        for row in text["shops"]:
            lines.append(f"| {row[1]} | `{row[2]}` | {row[-1].replace('_', ' ')} | {self.labels.get(row[4], row[4])} | {row[3]} | "
                         f"{row[10]} | {row[26]:.2f}, {row[27]:.2f}, {row[28]:.2f} |")
        lines += ["", "## Tattoos per menu row", "", "| row | " + " | ".join(f"{self.labels.get(l, l)}" for l in MENU_ROWS) + " | total |",
                  "|---|" + "---|" * (len(MENU_ROWS) + 1)]
        for sex in ("m", "f"):
            counts = Counter(row[3] for row in text["tattoos"] if row[2] == sex)
            lines.append(f"| {sex} | " + " | ".join(str(counts.get(i, 0)) for i in range(len(MENU_ROWS))) + f" | {sum(counts.values())} |")
        prices = [row[8] for row in text["tattoos"]]
        lines += ["", "## Prices", "", f"Online price × {rules.PRICE_RATIO} (the gun shop's story/Online ratio), rounded "
                  f"like the game's. From ${min(prices):,} to ${max(prices):,}, middle ${int(statistics.median(prices)):,}. "
                  f"Putting a bought tattoo back on: ${next(r[1] for r in text['overlap'] if r[0] == 'fee')}.", "",
                  "Where the Online price came from (both bodies):", ""]
        lines += [f"- {source}: {count}" for source, count in self.sources.most_common()]
        lines += ["", "## Their camera and arm poses", ""]
        for sex in ("m", "f"):
            cams = Counter(row[12] for row in text["tattoos"] if row[2] == sex)
            arms = Counter(row[13] for row in text["tattoos"] if row[2] == sex)
            lines.append(f"- {sex}: camera {dict(cams)}; arm pose {dict(arms)}")
        lines += ["", "## Left out", ""]
        lines += [f"- {sex} `{label}` {self.labels.get(label, '')}: {why}" for sex, label, why in self.left_out]
        lines += [f"- shop `{key}`: the LS Car Meet interior isn't reachable" for key in rules.LEFT_OUT_SHOPS]
        lines += ["", "## Against illenium-appearance's old list", ""]
        check = self.illenium_check(text)
        lines.append(check[0])
        lines += [f"- missing: {m}" for m in check[1:]]
        lines += [""] + [f"- {n}" for n in self.notes]
        (HERE / "report.md").write_bytes("\n".join(lines).rstrip("\n").encode("utf-8") + b"\n")
        print(check[0])


def main() -> None:
    build = Build()
    text = build.rows()
    version = build.write(text)
    build.report(text, version)
    print(f"version {version}: {len(text['shops'])} shops, {len(text['tattoos'])} tattoos, "
          f"{len(text['overlap'])} overlap rows; sources {dict(build.sources)}")


if __name__ == "__main__":
    main()
