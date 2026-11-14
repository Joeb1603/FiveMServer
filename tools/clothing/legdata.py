"""What legfit.py measured about shoes against trousers, and how the catalogue build uses it.

Many boots and some trousers exist in two versions: a boot "cut down" to sit under a trouser leg, or
trousers "tucked" to sit inside a boot. Only the first version is sold; which version is worn depends
on the pairing, and legfit.py photographs the pairings to find out (see there).
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TALL = 0.075          # a shoe reaching higher than this fraction of the ped's height is tested (ankle = 0.05)
GAP_LIMIT = 30        # see-through pixels from which a pair fails
CLIP_LIMIT = 40       # boot pixels showing through trousers from which a pair fails
POKE_LIMIT = 40       # trouser pixels showing through a boot from which a pair fails
ALT_TAGS = {"c4": "ALT_LEGS", "c6": "ALT_FEET"}


def data_file(sex_name: str) -> Path:
    return ROOT / "tools" / "clothing" / f"legfit_{sex_name}.json"


def load(sex_name: str) -> dict:
    path = data_file(sex_name)
    data = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
    # shoe heights, shoe sizes in pixels, {trousers: {shoe: scores}}, {slot: {drawable: colour tested in}}
    for key in ("shoes", "sizes", "pairs", "colours"):
        data.setdefault(key, {})
    return data


def save(sex_name: str, data: dict) -> None:
    with open(data_file(sex_name), "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, indent=1, sort_keys=True)


def ok(entry: dict) -> bool:
    """Did a pair photograph clean? (A "weak" entry is of trousers with one colour only, where boot
    and cloth can't be told apart: only its see-through gap was measured.)"""
    return max(entry["gap"]) < GAP_LIMIT and max(entry["clip"]) < CLIP_LIMIT and max(entry["poke"]) < POKE_LIMIT


def versions(sex, slot: str, eligible, refused: dict) -> tuple:
    """(garments, twins) of a slot: {drawable: first sellable item} for what can be sold, and
    {(drawable, texture): (second version's drawable, texture)} for the colours that have one."""
    alt_tag = ALT_TAGS[slot]
    items = {(i.drawable, i.texture): i for i in sex.slots[slot]}
    garments, twins = {}, {}
    for item in sex.slots[slot]:
        if alt_tag in item.tags or eligible(sex, slot, item, refused):
            continue
        garments.setdefault(item.drawable, item)
        for link in item.variants:
            decoded = sex.decode(link)
            if decoded and decoded[0] == slot and decoded[1:] in items and alt_tag in items[decoded[1:]].tags \
                    and decoded[1:] not in refused.get(slot, ()):
                twins[(item.drawable, item.texture)] = decoded[1:]
    return garments, twins


class LegPlan:
    """What the catalogue build needs to know about one sex's trousers and shoes."""

    def __init__(self, sex, eligible, refused: dict):
        self.sex = sex
        self.data = load(sex.sex)
        # Rockstar's own answer for every pair, where it has been worked out (rockstar.py legs).
        theirs = ROOT / "tools" / "clothing" / f"legs_{sex.sex}.json"
        self.theirs = json.loads(theirs.read_text(encoding="utf-8"))["pairs"] if theirs.exists() else {}
        self.heels = {i.drawable for i in sex.slots["c6"] if "HIGH_HEELS" in i.tags}
        self.twins = {}                        # {slot: {(drawable, texture): (drawable, texture)}}
        self.second = {"c4": {}, "c6": {}}     # {slot: {drawable: its second version's drawable}}
        for slot in ("c4", "c6"):
            _, self.twins[slot] = versions(sex, slot, eligible, refused)
            for (d, _), (alt, _) in self.twins[slot].items():
                self.second[slot][d] = alt

    def tested(self, shoe: int) -> bool:
        """Is this a shoe that has to be measured against trousers (a boot, a heel, one with two versions)?"""
        height = self.data["shoes"].get(str(shoe))
        return height is None or height >= TALL or shoe in self.heels or shoe in self.second["c6"] \
            or shoe in self.second["c6"].values()

    def unmeasured(self, slot: str, drawable: int):
        """A reason not to sell a garment yet (no measurements), or None. Before legfit.py has run at
        all, plain shoes and trousers are sold as they always were, and only the kinds that need
        measuring (heels, boots with two versions) wait."""
        if not self.data["pairs"]:
            if slot == "c6" and (drawable in self.heels or drawable in self.second["c6"]):
                return "boots and heels not measured against trousers in-game yet (run legfit.py)"
            return None
        if slot == "c6" and str(drawable) not in self.data["shoes"]:
            return "shoes not measured against trousers in-game yet (run legfit.py)"
        if slot == "c4" and str(drawable) not in self.data["pairs"]:
            return "trousers not measured against boots in-game yet (run legfit.py)"
        return None

    def resolve(self, legs: int, shoe: int):
        """Which versions to wear for a pair of sold garments: 0 = both as sold, 1 = the shoe's second
        version, 2 = the trousers' second version, 3 = both; None = they can't be worn together.
        Rockstar's rules go first: a pair they refuse is refused, and the versions they would wear
        are the first tried. Whatever is chosen still has to have photographed clean."""
        theirs = self.theirs.get(str(legs), {}).get(str(shoe))
        if theirs == "x":
            return None
        options = [(0, legs, shoe)]
        shoe2, legs2 = self.second["c6"].get(shoe), self.second["c4"].get(legs)
        if shoe2 is not None:
            options.append((1, legs, shoe2))
        if legs2 is not None:
            options.append((2, legs2, shoe))
        if legs2 is not None and shoe2 is not None:
            options.append((3, legs2, shoe2))
        options.sort(key=lambda option: option[0] != theirs)
        for code, l, s in options:
            entry = self.data["pairs"].get(str(l), {}).get(str(s))
            if entry is None:
                if not self.tested(s):
                    return code     # a low shoe: goes with anything
                continue
            if ok(entry):
                return code
        return None

    def rows(self, entries: list) -> tuple:
        """Lines for data/rules_<sex>.tsv, and (pairs needing a second version, pairs that don't go):
          alt     slot  drawable  texture  second drawable  second texture
          legfit  trousers drawable  shoe drawable  1|2|3|x   (pairs worn exactly as sold aren't listed)"""
        sold = {slot: sorted({e.item.drawable for e in entries if e.item.slot == slot}) for slot in ("c4", "c6")}
        lines, swapped, bad = [], 0, 0
        for slot in ("c4", "c6"):
            keep = set(sold[slot])
            for (d, t), (alt_d, alt_t) in sorted(self.twins[slot].items()):
                if d in keep:
                    lines.append(f"alt\t{slot[1:]}\t{d}\t{t}\t{alt_d}\t{alt_t}")
        for legs in sold["c4"]:
            for shoe in sold["c6"]:
                code = self.resolve(legs, shoe)
                if code == 0:
                    continue
                lines.append(f"legfit\t{legs}\t{shoe}\t{'x' if code is None else code}")
                if code is None:
                    bad += 1
                else:
                    swapped += 1
        return lines, swapped, bad
