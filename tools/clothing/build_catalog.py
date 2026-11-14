"""Turn the raw clothing dump into the shop catalogue and a report.

    python tools/clothing/build_catalog.py

Reads tools/clothing/raw/ (see collect.py). Writes
  txData/.../[custom]/pd_clothing/data/catalog_m.tsv, catalog_f.tsv   what the shops sell
  tools/clothing/report.md                                            counts, exclusions, samples

Rules (see the plan in CLAUDE.md > pd_clothing): only named items; only items whose restriction tags
are all understood; a top is only sold when the game's own data says which arms and under-layer go
with it; prices are the game's where it has one and estimated from similar items otherwise; each
garment is placed in one shop tier by price rank within its menu group.

Jackets whose under-layer the game leaves open are sold with the under-layers that were measured to
fit them in-game (tools/clothing/fit.py -> fit_<sex>.json; see layering.py). Shirts carry their
under-jacket versions, and under-layers that only exist as such (dress shirts, suit vests) are sold
as garments of their own.
"""
import hashlib
import json
import statistics
import zlib
from collections import Counter, defaultdict
from dataclasses import dataclass, field

from dumpdata import HASH_OF_ZERO, ROOT, SEXES, load_all, load_meta, load_outfits
from rules import (ALT_VERSION_TAGS, BASE_TOP_OVERRIDES, BENIGN_TAG_PREFIXES, BENIGN_TAGS, BLOCKING_TAGS,
                   FORMAL_WORDS, GROUP_PRICE_FACTOR, GROUPS, HANDLED_TAGS, MENUS, NECK_CHAIN_TAGS,
                   NECK_CHAIN_WORDS, NECK_NONE, NECK_SCARF_TAGS, NECK_SCARF_WORDS, PENDING_TAGS,
                   SLOT_ALLOWED_TAGS, SOLD_SLOTS, STARTER_ITEMS, TIER_BANDS, TIER_NAMES, TIER_SPLIT,
                   UNDER_BLANKS, WRISTS_BARE_ARMS, WRISTS_COVERED_ARMS)

DATA_DIR = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_clothing" / "data"
REPORT = ROOT / "tools" / "clothing" / "report.md"
WEARABLE = ROOT / "tools" / "clothing" / "wearable.json"  # what the game refuses to put on (wearable.py)
NECK_GROUPS = {88: "Chains", 91: "Scarves", 92: "Ties", 95: "Necklaces", 244: "Necklaces"}   # by Rockstar's shop menu
GLOVE_ARMS = ROOT / "tools" / "clothing" / "glove_arms.json"  # which arm shape each glove drawable is for (holes.py gloves)

PLACEHOLDER_COSTS = {0, 9999}   # the game holds no real price for these
NOT_IN_SHOPS = {-99, -1}        # Rockstar's menu group for items no shop sells (heist gear, outfit parts)
PRICE_MULTIPLIER = 1.0
FLAG_STARTER = 1
FLAG_BLOCKS_CHAINS = 2   # a top (or its under-layer) that a chain would clip through
FLAG_BLOCKS_SCARVES = 4
FLAG_COVERS_WRISTS = 8   # sleeves cover the wrists: no watch or bracelet
FLAG_JACKET = 16         # takes an under-layer: the `under` column is only its default
FLAG_CLOSED_COLLAR = 64  # (under-layer forms) buttoned to the neck
FLAG_OPEN_COLLAR = 128
COLUMNS = ("key", "kind", "slot", "drawable", "texture", "gxt", "name", "menu", "group", "tier", "price",
           "flags", "torso", "decal", "under", "collection", "localIndex")


@dataclass
class Entry:
    item: object
    key: str
    name: str
    gxt: str
    menu: str = ""
    group: str = ""
    price: int = 0
    price_is_real: bool = False
    tier: int = 0
    flags: int = 0
    torso: tuple = None    # (drawable, texture) of the arms that go with a top
    under: tuple = None    # (drawable, texture) of the under-layer a top needs
    decal: tuple = None
    notes: list = field(default_factory=list)
    layer: dict = None     # a jacket's measured fits: {"classes": {class: (arms, visible)}, "bare": arms}
    forms: list = None     # an under-layer garment's cuts: [(class, c8 drawable, texture, tags)]
    gloves: dict = None    # a glove style's versions: {bare arms drawable: glove drawable}
    neck: list = None      # a neck item's versions (c7 drawables, the sold one first)


class Sex:
    """Everything known about one sex's clothing, with link decoding."""

    def __init__(self, sex: str):
        self.sex = sex
        self.slots = load_all(sex)
        self.by_hash = {i.hash: i for items in self.slots.values() for i in items if i.hash}
        # A link whose hash is joaat("0") carries an index into the slot's base-game items, counted
        # drawable by drawable, colour by colour.
        self.base_index = {}
        for slot, items in self.slots.items():
            self.base_index[slot] = [(i.drawable, i.texture) for i in items if i.is_base]
        self.outfits = load_outfits(sex)
        # Gloves live in the arms slot: these arms drawables are gloved versions of the bare arm shapes.
        self.gloves = {i.drawable for i in self.slots.get("c3", []) if "GLOVES" in i.tags}

    def decode(self, link):
        """(hash, value, component) -> ("c8", drawable, texture), or None if it can't be resolved."""
        item_hash, value, component = link
        slot = f"c{component}"
        if item_hash in (0, HASH_OF_ZERO):
            base = self.base_index.get(slot, [])
            if 0 <= value < len(base):
                return (slot, *base[value])
            return None
        target = self.by_hash.get(item_hash)
        if target is None:
            return None
        return (target.slot, target.drawable, target.texture)


def display_name(item) -> tuple:
    """(name, label). Base-game items use the first base label that exists for them."""
    if item.name:
        return item.name, item.label
    if item.base:
        label, name = item.base[0]
        return name, label
    return "", ""


def item_key(item) -> str:
    if item.hash:
        return f"h{item.hash:08x}"
    return f"b{item.sex}.{item.slot}.{item.drawable}.{item.texture}"


def tag_problems(slot: str, tags) -> list:
    """Tags that stop an item being sold: blocking ones, and any the rules don't know."""
    problems = []
    pending = PENDING_TAGS.get(slot, {})
    allowed = SLOT_ALLOWED_TAGS.get(slot, ())
    for tag in sorted(tags):
        if tag in allowed:
            continue
        if tag in BLOCKING_TAGS:
            problems.append(("blocked", tag))
        elif tag in BENIGN_TAGS or tag in HANDLED_TAGS or tag in pending:
            continue
        elif tag.startswith(BENIGN_TAG_PREFIXES) or "_DRAW_" in tag or tag.endswith("_CLOTH"):
            continue
        else:
            problems.append(("unknown", tag))
    return problems


def eligible(sex, slot: str, item, refused: dict, starter: bool = False):
    """Why an item can't be sold whatever it is worn with (a short reason), or None if it can.
    Slot-specific rules (a top's arms, a jacket's under-layers, boots against trousers) come on top."""
    name = display_name(item)[0]
    if not name or name in ("NULL", "None", "No Tie"):
        return "no official name"
    if (item.drawable, item.texture) in refused.get(slot, ()):
        # Valid and named, but SetPedComponentVariation leaves the old item on (probably
        # next-gen-console-only): the arms would change and the top wouldn't.
        return "the game refuses to put it on"
    if item.hash and item.locate in NOT_IN_SHOPS and not starter:
        return "not sold in any GTA Online shop"
    problems = tag_problems(slot, item.tags)
    if any(kind == "blocked" for kind, _ in problems):
        return "full-body suit, mission gear or outfit-only part"
    if problems:
        return "carries a tag the rules don't understand yet"
    pending = [reason for tag, reason in PENDING_TAGS.get(slot, {}).items() if tag in item.tags]
    if pending and not starter:
        return pending[0]
    return None


def classify(slot: str, name: str) -> tuple:
    """(menu, group) for an item name, from the keyword rules in rules.py."""
    lowered = f" {name.lower()} "
    for group, words in GROUPS[slot]:
        if any(word in lowered for word in words):
            return MENUS[slot], group
    return MENUS[slot], GROUPS[slot][-1][0]


def outfit_evidence(sex: Sex) -> dict:
    """{top drawable: Counter of (torso drawable, under (d, t), decal)} from Rockstar's own outfits."""
    evidence = defaultdict(Counter)
    for outfit in sex.outfits:
        parts = {}
        for link in outfit["comps"]:
            decoded = sex.decode(tuple(link))
            if decoded:
                parts[decoded[0]] = decoded[1:]
        if "c11" in parts and "c3" in parts and "c8" in parts:
            evidence[parts["c11"][0]][(parts["c3"][0], parts["c8"])] += 1
    return evidence


def resolve_top(sex: Sex, item, none_under, evidence, stats) -> tuple:
    """Arms, under-layer and decal for a top, or a reason it can't be sold yet."""
    forced = defaultdict(list)
    for link in item.forced:
        decoded = sex.decode(link)
        if decoded is None:
            return None, "a forced part could not be resolved"
        forced[decoded[0]].append(decoded[1:])

    if any(slot in forced for slot in ("c4", "c6", "c1")):
        return None, "one-piece outfit (forces legs, shoes or a mask)"
    decal = forced["c10"][0] if forced.get("c10") else None

    if item.hash:
        if len(forced.get("c3", [])) != 1:
            return None, "the game does not say which arms go with it"
        torso = forced["c3"][0]
        if torso[0] in sex.gloves:
            return None, "comes with gloves (gloves aren't sold yet)"
        if forced.get("c8"):
            under = forced["c8"][0]
        elif "JACKET" in item.tags:
            return None, "jacket that needs a chosen under-layer (layering step)"
        else:
            return None, "the game does not say what goes under it"
        seen = evidence.get(item.drawable)
        if seen:
            stats["outfit_checked"] += 1
            if any(torso_d == torso[0] for (torso_d, _), _ in seen.items()):
                stats["outfit_agrees"] += 1
        return (torso, under, decal), None

    # Base-game top: its arms and under-layer are what Rockstar's scripts require with it; failing
    # that, what their ready-made outfits pair it with.
    if item.drawable in BASE_TOP_OVERRIDES[sex.sex]:
        arms, under = BASE_TOP_OVERRIDES[sex.sex][item.drawable]
        return ((arms, 0), under, decal), None
    seen = evidence.get(item.drawable)
    # Rockstar's outfits often add gloves, which would put gloves on with the top: bare arms only.
    bare = [(combo, n) for combo, n in (seen or {}).items()
            if combo[1][0] in UNDER_BLANKS[sex.sex] and combo[0] not in sex.gloves]
    override = BASE_TOP_OVERRIDES[sex.sex].get(item.drawable)
    if override and not bare:
        return ((override[0], 0), override[1], decal), None
    if not seen:
        return None, "base-game top that no Rockstar outfit uses (arms unknown)"
    if not bare:
        return None, "jacket that needs a chosen under-layer (layering step)"
    torso_d = max(bare, key=lambda kv: kv[1])[0][0]
    return ((torso_d, 0), none_under, decal), None


def neck_flags(tags) -> int:
    """Which neck items a garment's tags rule out."""
    flags = 0
    if "BLOCK_CHAINS" in tags:
        flags |= FLAG_BLOCKS_CHAINS
    if "BLOCK_SCARFS" in tags or "BLOCK_SCARVES" in tags:
        flags |= FLAG_BLOCKS_SCARVES
    return flags


def arms_wrists(sex_name: str, arm: int) -> str:
    """'bare', 'covered' or 'unchecked': do sleeves worn with this arms drawable cover the wrists?
    From the in-game sheets (rules.py), else from holes.py's measurement of the arms drawable."""
    if arm in WRISTS_BARE_ARMS[sex_name]:
        return "bare"
    if arm in WRISTS_COVERED_ARMS[sex_name]:
        return "covered"
    import layering
    return layering.wrist_class(sex_name, arm) or "unchecked"


def top_rules(sex: Sex, entry, under_tags: dict, unaudited: Counter) -> int:
    """Accessory flags for a top, from its tags, its under-layer's tags and its arm type."""
    flags = neck_flags(set(entry.item.tags) | set(under_tags.get(entry.under, ())))
    arm = entry.torso[0]
    wrists = arms_wrists(sex.sex, arm)
    if wrists == "unchecked":
        unaudited[arm] += 1
    if wrists != "bare" or "LONG_SLEEVE" in entry.item.tags:
        flags |= FLAG_COVERS_WRISTS
    return flags


def neck_kind(item) -> str:
    """'chain', 'scarf' or '' for a neck item (component 7)."""
    if item.tags & NECK_CHAIN_TAGS:
        return "chain"
    if item.tags & NECK_SCARF_TAGS:
        return "scarf"
    name = display_name(item)[0].lower()
    if any(w in name for w in NECK_CHAIN_WORDS):
        return "chain"
    if any(w in name for w in NECK_SCARF_WORDS):
        return "scarf"
    return ""


def rules_rows(sex: Sex, entries: list, none_under: tuple) -> tuple:
    """The lines of data/rules_<sex>.tsv for the menu, and neck counts for the report:
      none   neck|under  drawable                     the empty neck item / under-layer
      blank  under  drawable                          another under-layer that shows nothing
      arms   drawable  bare|covered|glove|unchecked   do sleeves worn with these arms cover the wrists
      neck   drawable  texture  chain|scarf
      jacket top drawable  class  arms  visible       this jacket takes under-layers of this class, with these arms
      bare   top drawable  arms                       this jacket can be worn over nothing, with these arms
      form   under drawable  texture  class  flags  owner key   an under-jacket cut of a sold garment
      glove  style drawable  bare arms drawable  glove drawable   a glove style's version for one arm shape
      ushirt top drawable  shirt:under-layer...       the shirts Rockstar's rules let under this jacket, each
                                                      with the under-layer drawable they use for it (a
                                                      shirt not listed doesn't go under it)
      ucut   top drawable  under-layer drawables...   the under-layers sold on their own that pass their
                                                      check for this jacket
      nolegs top drawable  trousers drawables...       trousers Rockstar's rules don't let this top be worn with
      nohat, bhat, shrink, shrinker                   hats and hair: see hat_rows
      nver, nset, nswap, nsmap, ntop, njacket, nunder, npair   neckwear: see neck_rows
      nomix  worn slot  put-on slot  parts | parts     pairs Rockstar's equip check refuses: see mix_rows"""
    rows = [f"none\tneck\t{NECK_NONE[sex.sex]}", f"none\tunder\t{none_under[0]}"]
    rows += [f"blank\tunder\t{d}" for d in sorted(UNDER_BLANKS[sex.sex] - {none_under[0]})]
    for d in sorted({i.drawable for i in sex.slots["c3"]}):
        rows.append(f"arms\t{d}\t{'glove' if d in sex.gloves else arms_wrists(sex.sex, d)}")
    counts = Counter()
    for item in sex.slots["c7"]:
        kind = neck_kind(item)
        if kind:
            rows.append(f"neck\t{item.drawable}\t{item.texture}\t{kind}")
            counts[kind] += 1
    seen = set()
    for e in sorted(entries, key=lambda e: (e.item.slot, e.item.drawable, e.item.texture)):
        if e.layer and e.item.drawable not in seen:
            seen.add(e.item.drawable)
            for cls, (arms, visible) in sorted(e.layer["classes"].items()):
                rows.append(f"jacket\t{e.item.drawable}\t{cls}\t{arms}\t{visible}")
            if e.layer["bare"] is not None:
                rows.append(f"bare\t{e.item.drawable}\t{e.layer['bare']}")
        for cls, d, t, tags in e.forms or ():
            flags = (neck_flags(tags) | (FLAG_CLOSED_COLLAR if "CLOSED_COLLAR" in tags else 0)
                     | (FLAG_OPEN_COLLAR if "OPEN_COLLAR" in tags else 0))
            rows.append(f"form\t{d}\t{t}\t{cls}\t{flags}\t{e.key}")
        if e.gloves and e.item.texture == 0:
            for arms, glove in sorted(e.gloves.items()):
                rows.append(f"glove\t{e.item.drawable}\t{arms}\t{glove}")
    rows += toplegs_rows(sex, entries)
    rows += hat_rows(sex, entries)
    rows += under_rows(sex, entries)
    rows += neck_rows(sex, entries, none_under, counts)
    rows += mix_rows(sex, entries, counts)
    return rows, counts


def toplegs_data(sex: Sex) -> dict:
    """{top drawable: {trousers drawables}} that Rockstar's rules refuse together (rockstar.py toplegs)."""
    path = ROOT / "tools" / "clothing" / f"toplegs_{sex.sex}.json"
    if not path.exists():
        return {}
    return {int(top): set(legs) for top, legs in json.loads(path.read_text(encoding="utf-8"))["refused"].items()}


def toplegs_rows(sex: Sex, entries: list) -> list:
    refused = toplegs_data(sex)
    legs = {e.item.drawable for e in entries if e.item.slot == "c4"}
    rows = []
    for top in sorted({e.item.drawable for e in entries if e.item.slot == "c11"}):
        bad = sorted(refused.get(top, set()) & legs)
        if bad:
            rows.append(f"nolegs\t{top}" + "".join(f"\t{d}" for d in bad))
    return rows


def hat_rows(sex: Sex, entries: list) -> list:
    """nohat  hair drawable  hat parts...   hats Rockstar's clothes shop greys out for this hairstyle
    bhat   hair drawable  hat parts...   hats their barber takes off when you leave with this hairstyle
    shrink hat drawable  colour           a hat that puts the hair-shrinking mask on while worn
    shrinker drawable  colour             that mask (component 1, tag HAIR_SHRINK)
    (rockstar.py hats; the shrinking hats are the ones the dump finds tagged SHRINK_HAIR)."""
    rows = []
    path = ROOT / "tools" / "clothing" / f"hats_{sex.sex}.json"
    if path.exists():
        data = json.loads(path.read_text(encoding="utf-8"))
        if "shop" not in data:
            raise SystemExit(f"{path.name} is in the old format: run rockstar.py hats {sex.sex}")
        sold = {(e.item.drawable, e.item.texture) for e in entries if e.item.slot == "p0"}
        for hair, hats in sorted(data["shop"].items(), key=lambda kv: int(kv[0])):
            bad = {tuple(h) for h in hats} & sold
            if bad:
                rows.append(f"nohat\t{hair}" + pairs_text(bad))
        for hair, hats in sorted(data["barber"].items(), key=lambda kv: int(kv[0])):
            rows.append(f"bhat\t{hair}" + pairs_text(tuple(h) for h in hats))
    shrinker = next((i for i in sex.slots.get("c1", []) if "HAIR_SHRINK" in i.tags), None)
    shrinking = [i for i in sex.slots.get("p0", []) if "SHRINK_HAIR" in i.tags]
    if shrinker is not None and shrinking:
        rows.append(f"shrinker\t{shrinker.drawable}\t{shrinker.texture}")
        rows += [f"shrink\t{i.drawable}\t{i.texture}" for i in shrinking]
    return rows


def drop_unmatched(sex: Sex, entries: list, excluded: Counter) -> list:
    """Without the tops that go with none of the trousers sold (a pyjama top whose bottoms have no
    name), and the trousers that go with none of the tops."""
    refused = toplegs_data(sex)
    if not refused:
        return entries
    tops = {e.item.drawable for e in entries if e.item.slot == "c11"}
    legs = {e.item.drawable for e in entries if e.item.slot == "c4"}
    lone_tops = {t for t in tops if legs and legs <= refused.get(t, set())}
    lone_legs = {d for d in legs if tops and all(d in refused.get(t, ()) for t in tops)}
    kept = []
    for e in entries:
        if e.item.slot == "c11" and e.item.drawable in lone_tops:
            excluded["goes with none of the trousers sold (Rockstar's rules)"] += 1
        elif e.item.slot == "c4" and e.item.drawable in lone_legs:
            excluded["go with none of the tops sold (Rockstar's rules)"] += 1
        else:
            kept.append(e)
    return kept


_UNDER = {}


def under_data(sex: Sex):
    """Rockstar's say on shirts under jackets (rockstar.py under), or None:
    {"shirts": {jacket: {shirt top drawable: under-layer drawable or None}}, "garments": {jacket: [under-layer drawables]}}."""
    if sex.sex not in _UNDER:
        path = ROOT / "tools" / "clothing" / f"under_{sex.sex}.json"
        _UNDER[sex.sex] = json.loads(path.read_text(encoding="utf-8")) if path.exists() else None
    return _UNDER[sex.sex]


def under_usable(sex: Sex, jacket: int, owner, form: tuple) -> bool:
    """May this cut of this garment go under this jacket by their rules? (Yes when they weren't asked.)"""
    data = under_data(sex)
    if data is None or str(jacket) not in data["shirts"]:
        return True
    if owner.slot == "c11":
        return data["shirts"][str(jacket)].get(str(owner.drawable)) is not None
    return form[1] in data["garments"][str(jacket)]


def under_rows(sex: Sex, entries: list) -> list:
    data = under_data(sex)
    if data is None:
        return []
    shirts = sorted({e.item.drawable for e in entries if e.forms and e.item.slot == "c11"})
    cuts = {f[1] for e in entries if e.forms and e.item.slot == "c8" for f in e.forms}
    rows = []
    for d in sorted({e.item.drawable for e in entries if e.layer}):
        if str(d) not in data["shirts"]:
            continue
        theirs = data["shirts"][str(d)]
        rows.append(f"ushirt\t{d}" + "".join(f"\t{s}:{theirs[str(s)]}" for s in shirts if theirs.get(str(s)) is not None))
        rows.append(f"ucut\t{d}" + "".join(f"\t{c}" for c in sorted(cuts & set(data["garments"][str(d)]))))
    return rows


_NECK = {}


def neck_data(sex: Sex):
    """What Rockstar's shop offers at the neck with every outfit, and what their equip code then keeps
    (rockstar.py neck), or None. Returns (data, proxies, parts_of): base-game neck items aren't in
    their DLC menus, so each takes the answers of the DLC item their data marks as the same shape
    (tag DRAW_<its drawable>); parts_of maps a neck class id to its parts."""
    if sex.sex not in _NECK:
        path = ROOT / "tools" / "clothing" / f"neck_{sex.sex}.json"
        if not path.exists():
            _NECK[sex.sex] = None
        else:
            data = json.loads(path.read_text(encoding="utf-8"))
            if "sets" not in data:
                raise SystemExit(f"{path.name} is in the old format: run rockstar.py neck {sex.sex}")
            listed = set(data["listed"])
            first = {}
            for item in sex.slots["c7"]:
                first.setdefault(item.drawable, item)
            proxies = {}
            for d, item in first.items():
                if item.is_base and display_name(item)[0]:
                    same = sorted(x for x in listed if not first[x].is_base and f"DRAW_{d}" in first[x].tags)
                    if same:
                        proxies[d] = same[0]
            parts_of = [[tuple(p) for p in members] for members in data["necks"]]
            _NECK[sex.sex] = (data, proxies, parts_of)
    return _NECK[sex.sex]


def neck_parts(found, set_id: int) -> set:
    """The neck parts (drawable, colour) of one of the file's sets, with the base-game items that
    stand in for a DLC item of the same shape (in the same colour) added."""
    data, proxies, parts_of = found
    parts = {p for cls in data["sets"][set_id] for p in parts_of[cls]}
    return parts | {(base, t) for base, dlc in proxies.items() for d, t in list(parts) if d == dlc}


def neck_entries(sex: Sex, entries: list, excluded: Counter, refused: dict, none_under: tuple, stats: Counter) -> None:
    """Neckwear: chains, necklaces, scarves and ties. Like gloves, one item exists in several cuts (a
    chain to lie on bare skin and one to lie over cloth, a scarf for under a jacket, a tie for a
    waistcoat), all with the same names and colours: it is sold once, and worn in whichever cut
    Rockstar's own shop would offer with the outfit. An item that shop offers with nothing we sell
    is left out."""
    found = neck_data(sex)
    by_part = {(i.drawable, i.texture): i for i in sex.slots["c7"]}
    colours = defaultdict(list)
    for d, t in sorted(by_part):
        colours[d].append(t)
    if found is None:
        named = sum(1 for i in sex.slots["c7"] if i.locate in NECK_GROUPS and display_name(i)[0])
        stats["seen"] += named
        excluded["neckwear: Rockstar's shop rules not worked out yet (run rockstar.py neck)"] += named
        return
    data, proxies, _ = found
    # The cuts of one item carry the same colours under the same names, give or take a renamed
    # colour or two between the base game and a later pack.
    styles = []      # [(names of the first cut found, [drawables])]
    for d in sorted(set(data["listed"]) | set(proxies)):
        names = tuple(display_name(by_part[(d, t)])[0] for t in colours[d])
        if not all(names):
            continue
        for known, members in styles:
            if len(known) == len(names) and sum(a == b for a, b in zip(known, names)) >= 0.8 * len(names):
                members.append(d)
                break
        else:
            styles.append((names, [d]))
    ever = set()
    for entry in data["tops"] + data["jackets"]:
        ever |= {d for d, _ in neck_parts(found, entry["offered"])}
    bad = refused.get("c7", set())
    for names, drawables in styles:
        stats["seen"] += len(names)
        versions = [d for d in drawables if d in ever and not any((d, t) in bad for t in colours[d])]
        if not versions:
            excluded["neck item Rockstar's shop offers with nothing we sell"] += len(names)
            continue
        menus = [by_part[(d, colours[d][0])].locate for d in drawables + [proxies.get(d, d) for d in drawables]]
        group = next((NECK_GROUPS[m] for m in menus if m in NECK_GROUPS), "Chains")
        for index in range(len(names)):
            item = by_part[(versions[0], colours[versions[0]][index])]
            name, label = display_name(item)
            entry = Entry(item=item, key=item_key(item), name=name, gxt=label, neck=versions)
            entry.menu, entry.group = "Accessories", group
            entries.append(entry)
        stats["neck_styles"] += 1


def pairs_text(parts) -> str:
    return "".join(f"\t{d}:{t}" for d, t in sorted(parts))


def neck_rows(sex: Sex, entries: list, none_under: tuple, stats: Counter) -> list:
    """The neck tables of data/rules_<sex>.tsv, colour by colour:
      nver    sold neck drawable  version drawables...    the other cuts of a neck item
      nset    id  neck parts (drawable:colour)...         a set of neck parts
      nswap   id  free|-  fallback 0|1  owned parts...    what their equip code does to the under-layer when
                                                          a neck item goes on that it refuses: the part it
                                                          puts on for anyone ("-": none), else the first
                                                          of `owned` the player owns, else (fallback 1)
                                                          the neck item can't stay on
      nsmap   id  set:swap...                             which neck parts (a set) take which swap
      ntop    top part  offered set  kept set  swap map   a closed top: what their shop offers at the neck,
                                                          and what their equip code lets stay on
      njacket jacket part  group / nunder  under-layer part  group
      npair   jacket group  under group  offered set  kept set  swap map
    Outfits that allow the same things share a set; jackets and under-layers that behave alike share
    a group, so the jacket-over-under-layer table stays small."""
    found = neck_data(sex)
    styles = [e for e in entries if e.neck and e.item.texture == min(x.item.texture for x in entries
                                                                    if x.neck and x.item.drawable == e.item.drawable)]
    if found is None or not styles:
        return []
    data, proxies, parts_of = found
    rows = [f"nver\t{e.item.drawable}" + "".join(f"\t{d}" for d in e.neck[1:]) for e in styles]
    sold_drawables = {d for e in styles for d in e.neck}
    sold_colours = defaultdict(set)
    for e in entries:
        if e.neck:
            for d in e.neck:
                sold_colours[d].add(e.item.texture)
    sets, swaps, maps = {frozenset(): 0}, {}, {(): 0}

    def set_id(raw_id: int) -> int:
        parts = frozenset(p for p in neck_parts(found, raw_id) if p[0] in sold_drawables and p[1] in sold_colours[p[0]])
        return sets.setdefault(parts, len(sets))

    def swap_map(raw: dict) -> int:
        if not raw:
            return 0
        by_swap = defaultdict(set)
        for cls, v in raw.items():
            key = (tuple(v["free"]) if v["free"] else None, bool(v["fallback"]), tuple(tuple(p) for p in v["owned"]))
            swap = swaps.setdefault(key, len(swaps) + 1)
            parts = {p for p in parts_of[int(cls)] if p[0] in sold_drawables}
            parts |= {(base, t) for base, dlc in proxies.items() for d, t in list(parts) if d == dlc}
            by_swap[swap] |= parts
        entries_ = tuple(sorted((sets.setdefault(frozenset(parts), len(sets)), swap) for swap, parts in by_swap.items()))
        return maps.setdefault(entries_, len(maps))

    sold_tops = {(e.item.drawable, e.item.texture) for e in entries if e.item.slot == "c11"}
    for e in data["tops"]:
        offered, kept, smap = set_id(e["offered"]), set_id(e["strict"]), swap_map(e.get("swap"))
        for d, t in e["top"]:
            if (d, t) in sold_tops and (offered or kept):
                rows.append(f"ntop\t{d}\t{t}\t{offered}\t{kept}\t{smap}")
    # Jacket colour classes x under-layer classes -> (offered, kept, swaps); grouped by identical rows/columns.
    cells = {}
    jackets, unders = {}, {}
    for e in data["jackets"]:
        j, u = tuple(map(tuple, e["top"])), tuple(map(tuple, e["under"]))
        jackets[j[0]], unders[u[0]] = j, u
        cells[(j[0], u[0])] = (set_id(e["offered"]), set_id(e["strict"]), swap_map(e.get("swap")))
        stats["neck_swaps"] += len(e.get("swap", {}))
    u_order = sorted(unders)
    jacket_groups, under_groups = {}, {}
    j_group = {}
    for j in sorted(jackets):
        row = tuple(cells.get((j, u), (0, 0, 0)) for u in u_order)
        j_group[j] = jacket_groups.setdefault(row, len(jacket_groups))
    u_group = {}
    for index, u in enumerate(u_order):
        column = tuple(row[index] for row in jacket_groups)
        u_group[u] = under_groups.setdefault(column, len(under_groups))
    for j, members in sorted(jackets.items()):
        for d, t in members:
            if (d, t) in sold_tops:
                rows.append(f"njacket\t{d}\t{t}\t{j_group[j]}")
    for u, members in sorted(unders.items()):
        for d, t in members:
            rows.append(f"nunder\t{d}\t{t}\t{u_group[u]}")
    for row, jg in jacket_groups.items():
        seen = set()
        for index, u in enumerate(u_order):
            ug = u_group[u]
            if ug in seen or row[index] == (0, 0, 0):
                continue
            seen.add(ug)
            rows.append(f"npair\t{jg}\t{ug}\t" + "\t".join(str(x) for x in row[index]))
    for key, index in sorted(swaps.items(), key=lambda kv: kv[1]):
        free, fallback, owned = key
        rows.append(f"nswap\t{index}\t{'%d:%d' % free if free else '-'}\t{int(fallback)}" + pairs_text(owned))
    for entries_, index in sorted(maps.items(), key=lambda kv: kv[1]):
        if index:
            rows.append(f"nsmap\t{index}" + "".join(f"\t{s}:{w}" for s, w in entries_))
    for members, index in sorted(sets.items(), key=lambda kv: kv[1]):
        if index:
            rows.append(f"nset\t{index}" + pairs_text(members))
    stats["neck_sets"], stats["neck_swap_kinds"] = len(sets) - 1, len(swaps)
    return rows


def mix_rows(sex: Sex, entries: list, stats: Counter) -> list:
    """nomix  worn slot  put-on slot  worn parts  |  put-on parts
    Pairs Rockstar's equip check (CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP, rockstar.py mix) refuses,
    where at least one side is an accessory (neckwear, hats, glasses, earrings, watches, bracelets).
    The first is what is already worn: their equip code takes it off (an accessory) or swaps it (a
    garment) when the second goes on. Parts are drawable:colour, as the menu can put them on."""
    path = ROOT / "tools" / "clothing" / f"mix_{sex.sex}.json"
    if not path.exists():
        return []
    rows = []
    for slot_a, parts_a, slot_b, parts_b in json.loads(path.read_text(encoding="utf-8"))["refused"]:
        # Neck items against the top, the under-layer and the arms are the neck tables' business
        # (neck_rows): asked there with the whole outfit on, which their tie check reads (a tucked shirt
        # lets any tie go on). Asked pair by pair, they would refuse more than their shop does.
        if {slot_a, slot_b} & {"c7"} and {slot_a, slot_b} & {"c11", "c8", "c3"}:
            continue
        rows.append(f"nomix\t{slot_a}\t{slot_b}" + pairs_text(map(tuple, parts_a)) + "\t|" + pairs_text(map(tuple, parts_b)))
        stats[f"nomix {slot_a}/{slot_b}"] += len(parts_a) * len(parts_b)
    return rows


def mix_audit(sex: Sex) -> Counter:
    """Pairs of garments (tops, under-layers, arms, trousers, shoes) Rockstar's equip check refuses:
    our own rules decide those, so these only go into the report."""
    path = ROOT / "tools" / "clothing" / f"mix_{sex.sex}.json"
    if not path.exists():
        return Counter()
    return Counter({tuple(key.split("/")): n for key, n in json.loads(path.read_text(encoding="utf-8"))["audit"].items()})


def estimate_prices(entries: list) -> None:
    """Fill in a price for every entry: the game's own, or the median of similar priced items."""
    by_locate, by_group, by_slot = defaultdict(list), defaultdict(list), defaultdict(list)
    for e in entries:
        if e.item.hash and e.item.cost not in PLACEHOLDER_COSTS:
            by_locate[(e.item.slot, e.item.locate)].append(e.item.cost)
            by_group[(e.item.slot, e.group)].append(e.item.cost)
            by_slot[e.item.slot].append(e.item.cost)

    for e in entries:
        if e.flags & FLAG_STARTER:
            e.price, e.price_is_real = 0, True
            continue
        if e.item.hash and e.item.cost not in PLACEHOLDER_COSTS:
            e.price, e.price_is_real = int(e.item.cost * PRICE_MULTIPLIER), True
            continue
        pool = by_locate.get((e.item.slot, e.item.locate), [])
        if len(pool) < 3 or not e.item.hash:
            pool = by_group.get((e.item.slot, e.group), [])
        if len(pool) < 3:
            pool = by_slot.get(e.item.slot, [])
        base = statistics.median(pool) if pool else 500
        # Base-game clothes are the plain staples: price them at the cheap end of their group.
        if not e.item.hash and pool:
            base = sorted(pool)[len(pool) // 5]
        wobble = 0.85 + (zlib.crc32(e.key.encode()) % 3001) / 10000  # 0.85 .. 1.15, fixed per item
        e.price = max(10, int(round(base * wobble * PRICE_MULTIPLIER / 5.0)) * 5)


def assign_tiers(entries: list) -> None:
    """One tier per garment (all its colours together), by price rank inside its menu group."""
    styles = defaultdict(list)
    for e in entries:
        styles[(e.item.slot, e.item.drawable)].append(e)
    groups = defaultdict(list)
    for style, members in styles.items():
        price = statistics.median(m.price for m in members)
        groups[(members[0].item.slot, members[0].group)].append((price, style))

    for members in groups.values():
        members.sort()
        low_cut, mid_cut = TIER_SPLIT[0] * len(members), (TIER_SPLIT[0] + TIER_SPLIT[1]) * len(members)
        for rank, (_, style) in enumerate(members):
            tier = 0 if rank < low_cut else 1 if rank < mid_cut else 2
            formal = any(any(word in f" {m.name.lower()} " for word in FORMAL_WORDS) for m in styles[style])
            for m in styles[style]:
                m.tier = 2 if formal else tier

    # Shop price: position inside the tier's band follows the garment's rank among the group's
    # garments in the same tier.
    ranked = defaultdict(list)
    for style, members in styles.items():
        first = members[0]
        ranked[(first.item.slot, first.group, first.tier)].append((statistics.median(m.price for m in members), style))
    for (_, group, tier), members in ranked.items():
        members.sort()
        low, high = TIER_BANDS[tier]
        factor = GROUP_PRICE_FACTOR.get(group, 1.0)
        for rank, (_, style) in enumerate(members):
            position = rank / (len(members) - 1) if len(members) > 1 else 0.5
            price = min(high, max(low, low * (high / low) ** position * factor))
            for m in styles[style]:
                m.price = 0 if m.flags & FLAG_STARTER else nice_price(price)


def nice_price(value: float) -> int:
    """Round like a shop would: $5 steps under $100, $10 under $1,000, $50 above."""
    step = 5 if value < 100 else 10 if value < 1000 else 50
    return int(round(value / step)) * step - (0 if value < 100 else 1 if step == 10 else 0)


def refused_items(sex_name: str) -> dict:
    """{slot: {(drawable, texture)}} the game won't let a ped wear (tools/clothing/wearable.py)."""
    if not WEARABLE.exists():
        raise SystemExit(f"{WEARABLE} is missing: run tools/clothing/wearable.py with a client connected")
    data = json.loads(WEARABLE.read_text(encoding="utf-8"))[sex_name]
    return {slot: {tuple(int(x) for x in pair.split(":")) for pair in pairs} for slot, pairs in data.items()}


def layer_entries(sex: Sex, plan, entries: list, excluded: Counter, refused: dict, none_under: tuple,
                  stats: Counter, unaudited: Counter) -> None:
    """The layering half of the build: adds the under-layers sold on their own, drops jackets and
    under-layers nothing fits, and gives every jacket the under-layer it is worn over by default."""
    by_under = {(i.drawable, i.texture): i for i in sex.slots["c8"]}
    bad_under = refused.get("c8", set())

    # Under-layers sold as garments of their own (dress shirts, suit vests).
    for primary, colours in plan.garments():
        for texture, forms in sorted(colours.items()):
            item = by_under[(primary, texture)]
            stats["seen"] += 1
            name, gxt = display_name(item)
            if item.hash and item.locate in NOT_IN_SHOPS:
                excluded["not sold in any GTA Online shop"] += 1
                continue
            forms = [f for f in forms if (f[1], f[2]) not in bad_under]
            if not forms:
                excluded["the game refuses to put it on"] += 1
                continue
            entry = Entry(item=item, key=item_key(item), name=name, gxt=gxt, forms=forms,
                          flags=FLAG_STARTER if ("c8", primary, texture) in STARTER_ITEMS[sex.sex] else 0)
            entry.menu, entry.group = classify("c8", name)
            entries.append(entry)

    # What each jacket really takes: only classes that some sold garment comes in.
    jackets = [e for e in entries if e.layer]
    sold_classes = {f[0] for e in entries for f in e.forms or ()}
    for e in jackets:
        e.layer = {"classes": {c: v for c, v in e.layer["classes"].items() if c in sold_classes}, "bare": e.layer["bare"]}
    taken = {c for e in jackets for c in e.layer["classes"]}
    for e in list(entries):
        if e.forms is None:
            continue
        e.forms = [f for f in e.forms if f[0] in taken and (f[1], f[2]) not in bad_under] or None
        if e.forms is None and e.item.slot == "c8":
            entries.remove(e)
            excluded["under-layer that fits no sold jacket (measured in-game)"] += 1

    # Default under-layer, in order: a starter shirt's version (everyone owns those), the under-layer
    # Rockstar's data dresses the jacket with, the most widely fitting sold one, nothing at all.
    starters = [e for e in entries if e.flags & FLAG_STARTER and e.forms]
    popular = Counter(c for e in jackets for c in e.layer["classes"])
    sold_forms = sorted(((f, e.item) for e in entries if e.forms and not e.layer for f in e.forms),
                        key=lambda fo: (-popular[fo[0][0]], fo[0][2] != 0, fo[0][1], fo[0][2]))
    theirs = under_data(sex)

    def best(forms, classes, jacket=None, owner=None):
        """The cut to wear: one that fits (and that Rockstar's rules allow under this jacket); theirs
        if they name one of these, else the one that shows least of those that show."""
        fitting = [f for f in forms if f[0] in classes and (owner is None or under_usable(sex, jacket, owner, f))]
        if not fitting:
            return None
        named = theirs["shirts"].get(str(jacket), {}).get(str(owner.drawable)) if theirs and owner is not None and owner.slot == "c11" else None
        return min(fitting, key=lambda f: (f[1] != named, classes[f[0]][1] == 0, classes[f[0]][1]))

    for e in jackets:
        classes = e.layer["classes"]
        choice = None
        for starter in starters:
            choice = choice or best(starter.forms, classes, e.item.drawable, starter.item)
        if choice is None:
            worn = [(by_under[u].drawable, by_under[u].texture) for u in plan.jacket_wears.get(e.item.drawable, ()) if u in by_under]
            data_forms = [(plan.unders[d].cls, d, t, plan.unders[d].tags) for d, t in worn if (d, t) not in bad_under]
            choice = best(data_forms, classes)
            for form, owner in sold_forms:
                choice = choice or best([form], classes, e.item.drawable, owner)
        if choice is not None:
            e.under, arms = (choice[1], choice[2]), classes[choice[0]][0]
        elif e.layer["bare"] is not None:
            e.under, arms = none_under, e.layer["bare"]
        else:
            entries.remove(e)
            excluded["jacket that no sold under-layer fits (measured in-game)"] += 1
            continue
        e.torso = (arms, 0)
        wrists = arms_wrists(sex.sex, arms)
        if wrists == "unchecked":
            unaudited[arms] += 1
        if wrists != "bare" or "LONG_SLEEVE" in e.item.tags:
            e.flags |= FLAG_COVERS_WRISTS
        stats["jackets"] += 1


def glove_entries(sex: Sex, entries: list, excluded: Counter, refused: dict, stats: Counter) -> None:
    """Gloves. They live in the arms slot: each style exists once per arm shape (same names and
    colours), so a style is sold as one garment and the menu puts on the version for the arms the
    top needs. Which glove drawable belongs to which arm shape isn't in the game data: Rockstar's
    scripts hold a table of it (rockstar.py gloves -> gloves_<sex>.json), and holes.py measures it
    from photos (glove_arms.json) for the gloves newer than that table. Styles that exist for one
    arm shape only are left out."""
    measured = json.loads(GLOVE_ARMS.read_text(encoding="utf-8")).get(sex.sex) if GLOVE_ARMS.exists() else None
    theirs_file = ROOT / "tools" / "clothing" / f"gloves_{sex.sex}.json"
    if theirs_file.exists():
        measured = {**(measured or {}), **json.loads(theirs_file.read_text(encoding="utf-8"))["versions"]}
    by_part = {(i.drawable, i.texture): i for i in sex.slots["c3"]}
    styles = defaultdict(list)
    for d in sorted(sex.gloves):
        colours = sorted(t for (dd, t) in by_part if dd == d)
        styles[tuple(display_name(by_part[(d, t)])[0] for t in colours)].append(d)
    bad = refused.get("c3", set())
    for names, drawables in styles.items():
        first = by_part[(drawables[0], 0)]
        if len(drawables) < 2 or not all(names) or first.locate in NOT_IN_SHOPS or tag_problems("c3", first.tags):
            continue
        stats["seen"] += len(names)
        if measured is None:
            excluded["gloves not matched to arm shapes yet (run rockstar.py gloves, holes.py gloves)"] += len(names)
            continue
        versions = {}   # bare arms drawable -> glove drawable
        for d in drawables:
            arms = measured.get(str(d))
            if arms is not None and not any((d, t) in bad for t in range(len(names))):
                versions.setdefault(arms, d)
        for texture, name in enumerate(names):
            item = by_part[(drawables[0], texture)]
            entry = Entry(item=item, key=item_key(item), name=name, gxt=item.label, gloves=versions)
            entry.menu, entry.group = classify("c3", name)
            entries.append(entry)


def build_sex(sex_name: str) -> tuple:
    sex = Sex(sex_name)
    refused = refused_items(sex_name)
    stats = Counter()
    excluded = Counter()
    unknown_tags = Counter()
    evidence = outfit_evidence(sex)

    # "No under-layer" for this sex = what the game forces under most closed tops.
    under_votes = Counter()
    for item in sex.slots["c11"]:
        for link in item.forced:
            decoded = sex.decode(link)
            if decoded and decoded[0] == "c8":
                under_votes[decoded[1:]] += 1
    none_under = under_votes.most_common(1)[0][0]
    starters = STARTER_ITEMS[sex_name]
    under_tags = {(i.drawable, i.texture): i.tags for i in sex.slots["c8"]}
    unaudited = Counter()
    import layering   # here, not at the top: layering imports this module
    plan = layering.Plan(sex)
    import legdata
    legs = legdata.LegPlan(sex, eligible, refused)

    entries = []
    for slot in SOLD_SLOTS:
        for item in sex.slots[slot]:
            stats["seen"] += 1
            name, gxt = display_name(item)
            starter = (slot, item.drawable, item.texture) in starters
            reason = eligible(sex, slot, item, refused, starter)
            if reason:
                excluded[reason] += 1
                if reason.startswith("carries a tag"):
                    for kind, tag in tag_problems(slot, item.tags):
                        if kind == "unknown":
                            unknown_tags[(slot, tag)] += 1
                continue
            if ALT_VERSION_TAGS.get(slot) in item.tags:
                continue    # the second version of a garment sold in its first: not an item of its own
            if slot in ("c4", "c6"):
                reason = legs.unmeasured(slot, item.drawable)
                if reason:
                    excluded[reason] += 1
                    continue

            entry = Entry(item=item, key=item_key(item), name=name, gxt=gxt, flags=FLAG_STARTER if starter else 0)
            entry.menu, entry.group = classify(slot, name)
            if slot == "c11" and item.drawable in plan.jackets:
                # A jacket whose under-layer the game leaves open: sold with what was measured to fit.
                if "HOOD_UP" in item.tags:
                    excluded["hood-up version (layering step)"] += 1
                    continue
                entry.layer = plan.jacket(item.drawable)
                if entry.layer is None:
                    excluded["jacket not measured in-game yet (run fit.py)"] += 1
                    continue
                forced = [sex.decode(link) for link in item.forced]
                decals = [f[1:] for f in forced if f and f[0] == "c10"]
                entry.decal = decals[0] if decals else None
                entry.flags |= FLAG_JACKET | neck_flags(item.tags)
                entries.append(entry)
                continue
            if slot == "c11":
                resolved, reason = resolve_top(sex, item, none_under, evidence, stats)
                if resolved is None:
                    excluded[reason] += 1
                    continue
                entry.torso, entry.under, entry.decal = resolved
                if entry.torso in refused.get("c3", ()) or (entry.under and entry.under in refused.get("c8", ())):
                    excluded["its arms or under-layer can't be put on"] += 1
                    continue
                if "HOOD_UP" in item.tags:
                    excluded["hood-up version (layering step)"] += 1
                    continue
                entry.flags |= top_rules(sex, entry, under_tags, unaudited)
                # Its under-jacket versions, if the game has any (each colour has its own).
                entry.forms = plan.top_forms.get((item.drawable, item.texture)) or None
            entries.append(entry)

    entries[:] = drop_unmatched(sex, entries, excluded)
    layer_entries(sex, plan, entries, excluded, refused, none_under, stats, unaudited)
    glove_entries(sex, entries, excluded, refused, stats)
    neck_entries(sex, entries, excluded, refused, none_under, stats)
    estimate_prices(entries)
    assign_tiers(entries)
    stats["sellable"] = len(entries)
    stats["real_price"] = sum(1 for e in entries if e.price_is_real)
    stats["unaudited_arms"] = unaudited
    stats["legs"] = legs
    return sex, entries, stats, excluded, unknown_tags, none_under


def write_catalog(sex_name: str, entries: list, build: int, rules: list) -> str:
    """Writes catalog_<sex>.tsv and rules_<sex>.tsv. Both carry one version: a hash of the two together."""
    def pair(value):
        return f"{value[0]}:{value[1]}" if value else ""

    rows = []
    for e in sorted(entries, key=lambda e: (e.item.slot, e.group, e.tier, e.item.drawable, e.item.texture)):
        i = e.item
        kind = "p" if i.slot.startswith("p") else "c"
        rows.append("\t".join(str(v) for v in (
            e.key, kind, i.slot[1:], i.drawable, i.texture, e.gxt, e.name, e.menu, e.group, e.tier, e.price,
            e.flags, pair(e.torso), pair(e.decal), pair(e.under), i.collection, i.local_index)))
    body = "\n".join(rows) + "\n"
    rules_body = "\n".join(rules) + "\n"
    version = hashlib.sha1((body + rules_body).encode("utf-8")).hexdigest()[:12]
    header = f"#v1 build={build} sex={sex_name} rows={len(rows)} version={version}\n#" + "\t".join(COLUMNS) + "\n"
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    with open(DATA_DIR / f"catalog_{sex_name}.tsv", "w", encoding="utf-8", newline="\n") as f:
        f.write(header + body)
    with open(DATA_DIR / f"rules_{sex_name}.tsv", "w", encoding="utf-8", newline="\n") as f:
        f.write(f"#v1 version={version} (written by tools/clothing/build_catalog.py; rows explained there)\n")
        f.write(rules_body)
    return version


def report_sex(lines: list, sex_name: str, entries, stats, excluded, unknown_tags, none_under) -> None:
    label = "Male" if sex_name == "m" else "Female"
    lines.append(f"## {label}\n")
    lines.append(f"- {stats['seen']} items looked at across the sold slots; **{stats['sellable']} sellable now** "
                 f"({len({(e.item.slot, e.item.drawable) for e in entries})} garments).")
    lines.append(f"- Prices come from each shop's price band; the game's own price ({stats['real_price']} items "
                 f"have one) or an estimate only decides how a garment ranks inside its group.")
    if stats["outfit_checked"]:
        lines.append(f"- Arms check against Rockstar's outfits: {stats['outfit_agrees']} of {stats['outfit_checked']} "
                     f"tops agree.")
    lines.append(f"- \"No under-layer\" for this sex is under-layer {none_under[0]}.")
    tops = [e for e in entries if e.item.slot == "c11"]
    garments = lambda flag: len({e.item.drawable for e in tops if e.flags & flag})
    lines.append(f"- Accessory rules, by top garment: {garments(FLAG_BLOCKS_CHAINS)} take off a chain, "
                 f"{garments(FLAG_BLOCKS_SCARVES)} take off a scarf, {garments(FLAG_COVERS_WRISTS)} cover the "
                 f"wrists (no watch or bracelet), of {len({e.item.drawable for e in tops})}.")
    if stats["unaudited_arms"]:
        lines.append("- **Arm types not checked in-game yet** (treated as covering the wrists): " +
                     ", ".join(f"{a} ({n} items)" for a, n in stats["unaudited_arms"].most_common()) +
                     ". Run `tools/clothing/audit.py armtypes` and add them to `rules.py`.")
    lines.append("")

    lines.append("### Stock by shop tier\n")
    lines.append("| Menu | Group | Cheap | Mid | Expensive | Price range |")
    lines.append("|---|---|---|---|---|---|")
    table = defaultdict(lambda: [0, 0, 0, []])
    for e in entries:
        row = table[(e.menu, e.group)]
        row[e.tier] += 1
        row[3].append(e.price)
    for (menu, group), row in sorted(table.items()):
        prices = [p for p in row[3] if p > 0] or [0]
        lines.append(f"| {menu} | {group} | {row[0]} | {row[1]} | {row[2]} | ${min(prices):,} to ${max(prices):,} |")
    totals = Counter(e.tier for e in entries)
    lines.append(f"| **All** | | **{totals[0]}** | **{totals[1]}** | **{totals[2]}** | |\n")

    lines.append("### Left out, and why\n")
    lines.append("| Reason | Items |")
    lines.append("|---|---|")
    for reason, count in excluded.most_common():
        lines.append(f"| {reason} | {count} |")
    lines.append("")
    if unknown_tags:
        lines.append("Tags not understood yet, by items blocked: " +
                     ", ".join(f"`{tag}` ({slot}, {n})" for (slot, tag), n in unknown_tags.most_common(25)) + "\n")

    lines.append("### Samples\n")
    for tier in range(3):
        picks = [e for e in entries if e.tier == tier]
        step = max(1, len(picks) // 12)
        sample = ", ".join(f"{e.name} (${e.price:,})" for e in picks[::step][:12])
        lines.append(f"- **{TIER_NAMES[tier]}:** {sample}")
    lines.append("")


def report_equip(lines: list, sex: Sex, counts: Counter) -> None:
    """What Rockstar's equip code adds on top of their shop's menus (rockstar.py neck and mix)."""
    lines.append("### Rockstar's equip code\n")
    lines.append(f"- Neck: {counts['neck_sets']} sets of neck parts; {counts['neck_swaps']} outfit and neck-item "
                 f"pairs where their shop offers the item but their equip code changes the shirt under the "
                 f"jacket for it ({counts['neck_swap_kinds']} different swaps).")
    pairs = sorted((k[6:], v) for k, v in counts.items() if k.startswith("nomix "))
    if pairs:
        lines.append("- Refused pairs with an accessory (worn/put on: part pairs): " +
                     ", ".join(f"{k} {v:,}" for k, v in pairs) + ".")
    audit = mix_audit(sex)
    if audit:
        lines.append("- Garment pairs their check refuses, which our own rules decide (worn/put on: part pairs): " +
                     ", ".join(f"{a}/{b} {n:,}" for (a, b), n in sorted(audit.items())) + ".")
    lines.append("")


def main() -> None:
    build = load_meta()["build"]
    lines = ["# Clothing catalogue report", "",
             f"Generated by `tools/clothing/build_catalog.py` from the game dump (build {build}). "
             "Shop tiers: Cheap = Discount Store and Binco, Mid = Suburban, Expensive = Ponsonbys.", ""]
    for sex_name in SEXES:
        sex, entries, stats, excluded, unknown_tags, none_under = build_sex(sex_name)
        rules, neck = rules_rows(sex, entries, none_under)
        leg_rows, stats["leg_swaps"], stats["leg_bad"] = stats["legs"].rows(entries)
        rules += leg_rows
        version = write_catalog(sex_name, entries, build, rules)
        report_sex(lines, sex_name, entries, stats, excluded, unknown_tags, none_under)
        report_equip(lines, sex, neck)
        print(f"{sex_name}: {stats['sellable']} sellable of {stats['seen']} (version {version}); "
              f"excluded {sum(excluded.values())}; neck {dict(neck)}; unchecked arms {dict(stats['unaudited_arms'])}")
    with open(REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"report: {REPORT}")


if __name__ == "__main__":
    main()
