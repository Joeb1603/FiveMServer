"""Jackets and what goes under them.

A freemode top is one of two things. A closed top brings its own fixed under-layer (usually none).
A jacket (open or closed) shows whatever is in the under-layer slot (component 8), and the game has
"under-jacket versions" of its shirts there: the same shirt and colour as a top, cut to sit under a
jacket. Some shirts have several versions (for open jackets, leather jackets, biker cuts...), and a
few under-layers exist only as under-layers (business shirts, suit vests).

This module reads those links out of the dump and lists the candidates. Which under-layer really
fits which jacket, and with which arms, is then measured in-game by `fit.py` (no hole, nothing
poking through, nothing left bare), and the build only sells what passed.

    python tools/clothing/layering.py classes m     under-layer classes, with counts and examples
    python tools/clothing/layering.py jackets m     jackets that take an under-layer
"""
import json
import re
import sys
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

from build_catalog import Sex, display_name, refused_items, tag_problems
from rules import (BARE_CHEST_ALLOWED, BASE_JACKETS, BASE_UNDER_FORMS, BASE_UNDER_TWINS, BLOCKING_TAGS,
                   UNDER_BLANKS, UNDER_NONE, WAISTCOAT_SHIRTS, WAISTCOATS)

ROOT = Path(__file__).resolve().parents[2]
# Limits applied to fit.py's measurements (pixels in its photos).
CLIP_LIMIT = 120      # under-layer showing through the jacket itself (a shirt collar over a lapel is 20 to 45)
BARE_LIMIT = 150      # bare skin left below the under-layer
HIDDEN_BELOW = 150    # fewer visible under-layer pixels than this: it doesn't show under this jacket
POKE_LIMIT = 30       # under-layer surrounded by jacket (fit.py verify): a shirt poking through the cloth
COVER_LIMIT = 60      # under-layer lying on the jacket's cloth away from its opening (a collar over a lapel is 20 to 45)
ARMS_ZONES = ROOT / "tools" / "clothing" / "arms_zones.json"   # holes.py arms: what each arms drawable covers

# Under-layers that are never sold as one: mission gear, and vests made to go over a jacket.
UNDER_BLOCKED = BLOCKING_TAGS | {"OVER_JACKET", "OVERCOAT_ACCS"}

# Tags that say nothing about an under-layer's shape (updates, logos, shop flags).
_NOISE = re.compile(r"^(UNDER_JACKET|MULTI_DECAL|TAT_DECL.*|.*_CLOTH|CASINO_ITEM|LIGHT_UP|CREW_.*|OUTFIT_CHECKS|"
                    r"CAR_MEET_ITEM|MUSIC_STUDIO_ITEM|PARA_ALT.*|ANIM_OVERRIDE|\$|HIGH_ROLLER_SHIRT|BLOCK_.*|"
                    r"NO_CREW_EMBLEM|BACK_.*|ACCS_DECL|LOOSE_FIT|ALLOW_TIES)$")
_VEST_FORM = ("ALT_SPECIAL_4", "ALT_SPECIAL_5", "ALT_SPECIAL_6")


def waistcoat_tags(sex_name: str) -> set:
    """Tags of tops that are waistcoats: worn over a shirt of their own kind (a "vest shirt"). DLC
    waistcoats shaped like a base-game one only carry its DRAW_<drawable> tag."""
    return {"VEST", "SWEAT_VEST"} | {f"DRAW_{d}" for d in WAISTCOATS[sex_name]}


@dataclass
class Under:
    """One under-layer drawable (all its colours share a shape)."""
    drawable: int
    cls: str                                   # shape class: under-layers of one class fit the same jackets
    tags: frozenset
    arms: int = None                           # the arms the game data forces with it, if any
    owners: dict = field(default_factory=dict)  # {texture: [(c11 drawable, texture), ...]} shirts it is a version of
    names: dict = field(default_factory=dict)   # {texture: (name, label)} for under-layers sold on their own
    locate: int = 0


def under_class(item, base_kind: str = "") -> str:
    """A name for an under-layer's shape, from what the game data says about it."""
    if item.is_base:
        return f"base{item.drawable}"
    tags = sorted(t for t in item.tags if not _NOISE.match(t))
    return "+".join(tags) or "plain"


def shapes_file(sex_name: str) -> Path:
    return ROOT / "tools" / "clothing" / f"under_shapes_{sex_name}.json"


def unders(sex: Sex, split: bool = True) -> dict:
    """{c8 drawable: Under} for every under-layer that could be sold or is a version of a shirt.
    `split`: members of a class that fit.py found to be shaped differently from its first member
    (under_shapes_<sex>.json) get a class of their own, "<class>~<n>"."""
    tops = {(i.drawable, i.texture): i for i in sex.slots["c11"]}
    apart = json.loads(shapes_file(sex.sex).read_text(encoding="utf-8")) if split and shapes_file(sex.sex).exists() else {}
    result = {}
    for item in sex.slots["c8"]:
        under = result.get(item.drawable)
        if under is None:
            arms = [d for d in (sex.decode(link) for link in item.forced) if d and d[0] == "c3"]
            cls = under_class(item) + (f"~{apart[str(item.drawable)]}" if str(item.drawable) in apart else "")
            under = result[item.drawable] = Under(item.drawable, cls, item.tags,
                                                  arms[0][1] if len(arms) == 1 else None, locate=item.locate)
        name, label = display_name(item)
        if name:
            under.names[item.texture] = (name, label)
        for link in item.variants:
            decoded = sex.decode(link)
            if decoded and decoded[0] == "c11" and decoded[1:] in tops:
                under.owners.setdefault(item.texture, []).append(decoded[1:])
    # The same links, from the shirt's side (a few only exist in one direction).
    for (d, t), top in tops.items():
        for link in top.variants:
            decoded = sex.decode(link)
            if decoded and decoded[0] == "c8" and decoded[1] in result:
                owners = result[decoded[1]].owners.setdefault(decoded[2], [])
                if (d, t) not in owners:
                    owners.append((d, t))
    # Base-game shirts have no link data: their under-jacket versions are a fixed table, colour for colour.
    for top_d, kinds in BASE_UNDER_FORMS[sex.sex].items():
        for under_d in kinds:
            under = result.get(under_d)
            if under is None:
                continue
            for item in sex.slots["c8"]:
                if item.drawable == under_d and (top_d, item.texture) in tops:
                    owners = under.owners.setdefault(item.texture, [])
                    if (top_d, item.texture) not in owners:
                        owners.append((top_d, item.texture))
    return result


def jackets(sex: Sex) -> dict:
    """{c11 drawable: (item, forced arms or None)} for jackets whose under-layer the game leaves open."""
    refused = refused_items(sex.sex)
    result = {}
    for item in sex.slots["c11"]:
        if item.drawable in result or (item.drawable, item.texture) in refused.get("c11", ()):
            continue
        if not display_name(item)[0]:
            continue
        if item.is_base:
            if item.drawable in BASE_JACKETS[sex.sex]:
                result[item.drawable] = (item, BASE_JACKETS[sex.sex][item.drawable])
            continue
        if "JACKET" not in item.tags and not (item.tags & waistcoat_tags(sex.sex)):
            continue
        if tag_problems("c11", item.tags):
            continue
        forced = [sex.decode(link) for link in item.forced]
        if any(f is None or f[0] in ("c8", "c4", "c6", "c1") for f in forced):
            continue    # the game fixes its under-layer (closed top), or it's a one-piece
        arms = [f[1] for f in forced if f[0] == "c3"]
        if len(arms) > 1:
            continue
        # Arms that come with gloves built in (some biker cuts) say nothing: the measurement picks.
        result[item.drawable] = (item, arms[0] if arms and arms[0] not in sex.gloves else None)
    return result


def suits(sex_name: str, jacket_item, under) -> bool:
    """Could this under-layer go under this jacket at all, before anything is measured?

    Under-jacket versions of shirts are sleeveless bibs: the jacket's sleeves are meant to hide that.
    The photos (front and back) can't see a hollow armhole from the side, so jackets without sleeves
    only get the under-layers the game made for them, which have sleeves of their own: biker cuts
    their own versions of T-shirts, waistcoats and sweater vests the "vest shirts". And those
    versions are for nothing else."""
    cut = "BIKER_VEST" in jacket_item.tags
    waistcoat = (jacket_item.is_base and jacket_item.drawable in WAISTCOATS[sex_name]) or \
        bool(jacket_item.tags & waistcoat_tags(sex_name))
    for_cut = any(t in under.tags for t in _VEST_FORM)
    for_waistcoat = bool(under.tags & {"VEST_SHIRT", "SWEAT_VEST"}) or \
        (under.cls.startswith("base") and under.drawable in WAISTCOAT_SHIRTS[sex_name])
    if cut or for_cut:
        return cut and for_cut
    if waistcoat or for_waistcoat:
        return waistcoat and for_waistcoat
    return True


def candidates(sex: Sex, jacket_item, all_unders: dict) -> list:
    """Under-layer classes worth trying under a jacket: {class: [Under, ...]}. What fits is then
    left to the measurement."""
    by_class = defaultdict(list)
    for under in all_unders.values():
        if under.drawable in UNDER_BLANKS[sex.sex]:
            continue
        if not under.owners and not under.names:
            continue                # neither a version of a shirt nor sellable on its own
        if under.tags & UNDER_BLOCKED or not suits(sex.sex, jacket_item, under):
            continue
        by_class[under.cls].append(under)
    return by_class


def fit_file(sex_name: str) -> Path:
    return ROOT / "tools" / "clothing" / f"fit_{sex_name}.json"


def load_fit(sex_name: str) -> dict:
    path = fit_file(sex_name)
    return json.loads(path.read_text(encoding="utf-8")) if path.exists() else {"jackets": {}}


def verdict(entry: dict) -> str:
    """'ok', or why a measured jacket/under-layer pair isn't sold."""
    if max(entry["clip"]) >= CLIP_LIMIT or max(entry.get("poke", [0])) >= POKE_LIMIT             or max(entry.get("cover", [0])) >= COVER_LIMIT:
        return "clips"
    if entry["bare"] >= BARE_LIMIT:
        return "bare"
    if entry.get("under") is not None and entry["visible"] < HIDDEN_BELOW:
        return "hidden"
    if entry["pick"] is None:
        return "no arms"
    return "ok"


def menu_layers(sex_name: str) -> list:
    """What the shop menu would put under each sold jacket, worked out from the two built data files
    the way the menu does (Catalog.FormFor): [(jacket row, garment row, class, (under d, t), arms)],
    rows being the catalogue's fields."""
    from build_catalog import DATA_DIR
    rows = [line.split("\t") for line in (DATA_DIR / f"catalog_{sex_name}.tsv").read_text(encoding="utf-8").splitlines()
            if not line.startswith("#")]
    by_key = {f[0]: f for f in rows}
    forms, fits, shirts, cuts = {}, {}, {}, {}
    for line in (DATA_DIR / f"rules_{sex_name}.tsv").read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "form":
            forms.setdefault(f[5], []).append((int(f[1]), int(f[2]), f[3]))
        elif f[0] == "jacket":
            fits.setdefault(int(f[1]), {})[f[2]] = (int(f[3]), int(f[4]))
        elif f[0] == "ushirt":
            shirts[int(f[1])] = {int(x.split(":")[0]): int(x.split(":")[1]) for x in f[2:] if x}
        elif f[0] == "ucut":
            cuts[int(f[1])] = {int(x) for x in f[2:] if x}
    result, seen = [], set()
    for jacket in rows:
        if jacket[1] != "c" or jacket[2] != "11" or not int(jacket[11]) & 16 or int(jacket[3]) in seen:
            continue
        j = int(jacket[3])
        seen.add(j)
        done = set()
        for key, options in forms.items():
            garment = by_key.get(key)
            if garment is None or (garment[2], garment[3]) in done:
                continue
            theirs = -1
            if garment[2] == "11" and j in shirts:
                if int(garment[3]) not in shirts[j]:
                    continue
                theirs = shirts[j][int(garment[3])]
            best = None
            for d, t, cls in options:
                if cls not in fits.get(j, {}) or (garment[2] == "8" and j in cuts and d not in cuts[j]):
                    continue
                arms, visible = fits[j][cls]
                rank = -1 if d == theirs else visible if visible > 0 else 1 << 30
                if best is None or rank < best[0]:
                    best = (rank, cls, (d, t), arms)
            if best:
                done.add((garment[2], garment[3]))
                result.append((jacket, garment, best[1], best[2], best[3]))
    return result


def under_garments(sex: Sex, all_unders: dict) -> list:
    """Under-layers sold as garments of their own (business shirts, suit vests): [[drawable, ...]],
    each list one garment in its different cuts (open and closed collar, for open and closed
    jackets), the one it is sold as first. The game links the cuts to each other."""
    solo = {d for d, u in all_unders.items() if u.names and not u.owners and not (u.tags & UNDER_BLOCKED)}
    linked = defaultdict(set)
    for item in sex.slots["c8"]:
        for link in item.variants:
            decoded = sex.decode(link)
            if decoded and decoded[0] == "c8" and decoded[1] != item.drawable:
                linked[item.drawable].add(decoded[1])
                linked[decoded[1]].add(item.drawable)
    for d, twins in BASE_UNDER_TWINS[sex.sex].items():
        for twin in twins:
            linked[d].add(twin)
            linked[twin].add(d)
    groups, seen = [], set()
    for d in sorted(solo):
        if d in seen:
            continue
        group, stack = [], [d]
        while stack:
            current = stack.pop()
            if current in seen or current not in all_unders or all_unders[current].owners:
                continue
            if all_unders[current].tags & UNDER_BLOCKED:
                continue
            seen.add(current)
            group.append(current)
            stack.extend(linked[current])
        # Sold as the cut that has names; plain cuts before the "alternate" ones.
        group.sort(key=lambda g: (not all_unders[g].names, any(t.startswith("ALT_") for t in all_unders[g].tags), g))
        groups.append(group)
    return groups


class Plan:
    """What the catalogue build needs to know about one sex's jackets and under-layers."""

    def __init__(self, sex: Sex):
        self.sex = sex
        self.fit = load_fit(sex.sex)
        self.unders = unders(sex)
        self.jackets = jackets(sex)
        # A link from a jacket to an under-layer isn't "this is the jacket's under-jacket version":
        # it is the under-layer Rockstar dresses that jacket with.
        self.jacket_wears = defaultdict(list)       # {jacket drawable: [(c8 drawable, texture)]}
        self.top_forms = defaultdict(list)          # {(c11 d, t): [(class, c8 d, c8 t, tags)]}
        for under in self.unders.values():
            if under.tags & UNDER_BLOCKED:
                continue
            for texture, owners in under.owners.items():
                for owner in owners:
                    if owner[0] in self.jackets:
                        self.jacket_wears[owner[0]].append((under.drawable, texture))
                    else:
                        self.top_forms[owner].append((under.cls, under.drawable, texture, under.tags))
        for under in self.unders.values():          # an under-layer only jackets link to is sold on its own
            under.owners = {t: [o for o in owners if o[0] not in self.jackets] for t, owners in under.owners.items()}
            under.owners = {t: owners for t, owners in under.owners.items() if owners}
        self.links = defaultdict(set)               # {(c8 d, t): {(c8 d, t)}} the same garment in another cut
        for item in sex.slots["c8"]:
            for link in item.variants:
                decoded = sex.decode(link)
                if decoded and decoded[0] == "c8":
                    self.links[(item.drawable, item.texture)].add(decoded[1:])
                    self.links[decoded[1:]].add((item.drawable, item.texture))

    def jacket(self, drawable: int):
        """{"classes": {class: (arms, visible)}, "bare": arms or None} from the measurements, or None
        if this jacket hasn't been measured yet."""
        entry = self.fit["jackets"].get(str(drawable))
        if entry is None:
            return None
        wanted = candidates(self.sex, self.jackets[drawable][0], self.unders)
        # A class that doesn't show under this jacket still fits it once arms were found for the
        # pair (fit.py prefer): its "visible" is 0, and the menu only uses it when their rules name
        # that cut or nothing that shows will do.
        classes = {cls: (e["pick"], e["visible"] if verdict(e) == "ok" else 0) for cls, e in entry["classes"].items()
                   if cls in wanted and (verdict(e) == "ok" or (verdict(e) == "hidden" and e["pick"] is not None))}
        none = entry.get("none")
        bare = none["pick"] if none and BARE_CHEST_ALLOWED[self.sex.sex] and verdict(none) == "ok" else None
        return {"classes": classes, "bare": bare}

    def garments(self) -> list:
        """Under-layers sold on their own: [(primary drawable, {texture: [(class, c8 d, c8 t, tags)]})]."""
        result = []
        textures = defaultdict(set)
        for item in self.sex.slots["c8"]:
            textures[item.drawable].add(item.texture)
        for group in under_garments(self.sex, self.unders):
            primary = self.unders[group[0]]
            colours = {}
            for texture in sorted(primary.names):
                forms = [(primary.cls, primary.drawable, texture, primary.tags)]
                for other in group[1:]:
                    linked = [t for d, t in self.links[(primary.drawable, texture)] if d == other]
                    same = linked[0] if linked else (texture if texture in textures[other] else None)
                    if same is not None:
                        forms.append((self.unders[other].cls, other, same, self.unders[other].tags))
                colours[texture] = forms
            if colours:
                result.append((primary.drawable, colours))
        return result


def wrist_class(sex_name: str, drawable: int):
    """'bare' or 'covered' for an arms drawable from holes.py's measurement, or None if not measured."""
    if not ARMS_ZONES.exists():
        return None
    zones = json.loads(ARMS_ZONES.read_text(encoding="utf-8")).get(sex_name, {}).get(str(drawable))
    if zones is None:
        return None
    return "bare" if zones["forearm"] >= 0.5 else "covered"


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    cmd, sex = sys.argv[1], Sex(sys.argv[2])
    everything = unders(sex)
    if cmd == "classes":
        classes = defaultdict(list)
        for under in everything.values():
            if under.owners or under.names:
                classes[under.cls].append(under)
        for cls, members in sorted(classes.items(), key=lambda kv: -len(kv[1])):
            blocked = "  BLOCKED" if members[0].tags & UNDER_BLOCKED else ""
            example = next(iter(members[0].names.values()), ("",))[0]
            owned = sum(1 for m in members if m.owners)
            print(f"{len(members):3} drawables ({owned} shirt versions)  {cls:60} e.g. d{members[0].drawable} {example}{blocked}")
        print(len(classes), "classes")
    elif cmd == "jackets":
        found = jackets(sex)
        for d, (item, arms) in sorted(found.items()):
            print(f"d{d:<4} arms {arms}  {display_name(item)[0]:34} {len(candidates(sex, item, everything))} classes to try")
        print(len(found), "jackets")


if __name__ == "__main__":
    main()
