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
import gzip
import json
import statistics
import zlib
from collections import Counter, defaultdict
from dataclasses import dataclass, field

from dumpdata import HASH_OF_ZERO, ROOT, SEXES, load_all, load_meta, load_outfits
from rules import (ALT_VERSION_TAGS, BASE_TOP_OVERRIDES, TOP_AS_ROCKSTAR, BENIGN_TAG_PREFIXES, BENIGN_TAGS, BLOCKING_TAGS,
                   FORMAL_WORDS, GROUP_PRICE_FACTOR, GROUPS, HANDLED_TAGS, MENUS, NECK_CHAIN_TAGS,
                   NECK_CHAIN_WORDS, NECK_NONE, NECK_SCARF_TAGS, NECK_SCARF_WORDS, PENDING_TAGS,
                   SELL_ONLY_BUILD, SLOT_ALLOWED_TAGS, SOLD_SLOTS, STARTER_ITEMS, TIER_BANDS, MASK_TIER, TIER_NAMES, TIER_SPLIT,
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
FLAG_NO_WRIST_ITEMS = 32 # Rockstar's shop greys out watches and bracelets under this top (wrist_<sex>.json)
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
        if item.drawable in TOP_AS_ROCKSTAR[sex.sex]:
            arms, under = TOP_AS_ROCKSTAR[sex.sex][item.drawable]
            return ((arms, 0), under, decal), None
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
    # a top dressed as Rockstar's shop does (TOP_AS_ROCKSTAR: the Fleece Gilets, over bare arms) is tagged for the
    # long sleeves its data put under it; their watch check lets a watch on with it
    sleeves = "LONG_SLEEVE" in entry.item.tags and entry.item.drawable not in TOP_AS_ROCKSTAR[sex.sex]
    if wrists != "bare" or sleeves:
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
      nomix  worn slot  put-on slot  parts | parts     pairs Rockstar's equip check refuses: see mix_rows
      lastmode top drawable texture under|keep|top|clear   what Rockstar's shop controller notes as the last top /
                                                      under-jacket item while this top is worn (last_<sex>.json)
      lastskip under d:t...  lastforget slot d:t...    under-layers it never notes / parts it won't keep
      notop  plain|bare  top d:t  arms d:t  under d:t   their "no top" item (and men's bare chest) with its arms"""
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
    rows += last_rows(sex)
    rows += hat_rows(sex, entries)
    rows += under_rows(sex, entries)
    rows += neck_rows(sex, entries, none_under, counts)
    rows += mix_rows(sex, entries, counts)
    rows += swap_rows(sex, counts)
    rows += none_rows(sex, counts)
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


def last_rows(sex: Sex) -> list:
    """Rockstar's last top / under-jacket note (rockstar.py last): what each top makes it note, and
    the parts it skips or won't keep."""
    path = ROOT / "tools" / "clothing" / f"last_{sex.sex}.json"
    if not path.exists():
        print(f"warning: {path.name} missing (python tools/clothing/rockstar.py last {sex.sex})")
        return []
    data = json.loads(path.read_text(encoding="utf-8"))
    rows = [f"lastmode	{k.replace(':', chr(9))}	{v}" for k, v in sorted(data["tops"].items(), key=lambda kv: tuple(map(int, kv[0].split(":"))))]
    if data["skip"]:
        rows.append("lastskip	" + "	".join(f"{d}:{t}" for d, t in data["skip"]))
    for name in ("plain", "bare"):
        if data.get(name):
            v = data[name]
            rows.append(f"notop	{name}	{v['top'][0]}:{v['top'][1]}	{v['arms'][0]}:{v['arms'][1]}	{v['under'][0]}:{v['under'][1]}")
    for slot in ("c11", "c8"):
        parts = [f"{d}:{t}" for s, d, t in data["forget"] if s == slot]
        if parts:
            rows.append(f"lastforget	{slot[1:]}	" + "	".join(parts))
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
    """nomix  worn slot  put-on slot  worn parts  put-on parts     (parts as ranges: "12:0-3,7 15:2")
    Pairs Rockstar's equip check (CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP, rockstar.py mix) refuses,
    where at least one side is an accessory (neckwear, hats, glasses, earrings, watches, bracelets).
    The first is what is already worn: their equip code takes it off (an accessory) or swaps it (a
    garment) when the second goes on. Parts are drawable:colour, as the menu can put them on."""
    path = ROOT / "tools" / "clothing" / f"mix_{sex.sex}.json"
    if not path.exists():
        return []
    merged = defaultdict(set)      # entries with the same worn parts share one row
    mix = json.loads(path.read_text(encoding="utf-8"))
    for slot_a, parts_a, slot_b, parts_b in mix["refused"] + mix.get("garments", []):
        # Neck items against the top, the under-layer and the arms are the neck tables' business
        # (neck_rows): asked there with the whole outfit on, which their tie check reads (a tucked shirt
        # lets any tie go on). Asked pair by pair, they would refuse more than their shop does.
        if {slot_a, slot_b} & {"c7"} and {slot_a, slot_b} & {"c11", "c8", "c3"}:
            continue
        merged[(slot_a, slot_b, part_ranges(parts_a))] |= set(map(tuple, parts_b))
        stats[f"nomix {slot_a}/{slot_b}"] += len(parts_a) * len(parts_b)
    return [f"nomix\t{slot_a}\t{slot_b}\t{worn}\t{part_ranges(puts)}" for (slot_a, slot_b, worn), puts in sorted(merged.items())]


def part_ranges(parts) -> str:
    """Parts as "12:0-3,7 15:2": each drawable once, its colours as numbers and runs."""
    by = defaultdict(list)
    for d, t in sorted(set(map(tuple, parts))):
        by[d].append(t)
    out = []
    for d, ts in sorted(by.items()):
        runs, start, prev = [], ts[0], ts[0]
        for t in ts[1:] + [None]:
            if t is not None and t == prev + 1:
                prev = t
                continue
            runs.append(f"{start}" if start == prev else f"{start}-{prev}")
            if t is not None:
                start = prev = t
        out.append(f"{d}:{','.join(runs)}")
    return " ".join(out)


def swap_rows(sex: Sex, stats: Counter) -> list:
    """What Rockstar's equip code puts on in place of a worn item that refuses the one going on
    (rockstar.py swaps), and what the menu needs to finish their search through the player's clothes:
      cswap  worn slot  put-on slot  worn parts  put-on parts  sets  altered
             the parts are ranges ("12:0-3,7 15:2"); sets is their own swap, space-separated
             (slot:d:t, or slot:- for the slot emptied; several slots at times), altered the part their
             combo check goes on to re-check against (or -). Pairs not listed: the player's first
             owned item that fits, in the cslot order, else the slot's default. Worn parts with the
             same answer to the same put-on parts share a row (2.6 million worn parts fit in a few
             hundred rows).
      cslot  slot  dummy d:t|-  default d:t|-  order d:t...   the "none" item tried first, the default
             outfit's item, and the order their search goes through owned clothes in."""
    path = ROOT / "tools" / "clothing" / f"swaps_{sex.sex}.json.gz"
    if not path.exists():
        print(f"warning: {path.name} missing (python tools/clothing/rockstar.py swaps {sex.sex})")
        return []
    data = json.loads(gzip.decompress(path.read_bytes()))
    part = lambda p: f"{p[0]}:{p[1]}" if p else "-"
    grouped = defaultdict(set)
    for slot_a, a, slot_b, parts_b, sets, altered in data["swaps"]:
        if not sets:
            continue
        key = (slot_a, tuple(a), slot_b, " ".join(f"{s}:{part(p)}" for s, p in sets),
               f"{altered[0]}:{part(altered[1])}" if altered else "-")
        grouped[key] |= {tuple(p) for p in parts_b}
    rows_by = defaultdict(list)
    for (slot_a, a, slot_b, sets, altered), parts_b in grouped.items():
        rows_by[(slot_a, slot_b, part_ranges(parts_b), sets, altered)].append(a)
    rows = []
    for (slot_a, slot_b, puts, sets, altered), worn in sorted(rows_by.items()):
        rows.append(f"cswap	{slot_a}	{slot_b}	{part_ranges(worn)}	{puts}	{sets}	{altered}")
        stats[f"cswap {slot_a}/{slot_b}"] += len(worn)
    for slot, info in sorted(data.get("slots", {}).items()):
        rows.append(f"cslot	{slot}	{part(info['dummy'])}	{part(info['default'])}" + "".join(f"	{d}:{t}" for d, t in info["order"]))
    return rows


def none_rows(sex: Sex, stats: Counter) -> list:
    """cnone  worn slot  emptied slot  worn parts (ranges)  sets  altered
    Their "none" rows (no hat... no mask) go through their combo check like anything put on: the worn
    parts their equip check refuses with that slot emptied, and what their equip code then puts on
    (sets as in cswap; empty: the player's first owned item that fits, by the cslot order)."""
    path = ROOT / "tools" / "clothing" / f"nones_{sex.sex}.json"
    if not path.exists():
        print(f"warning: {path.name} missing (python tools/clothing/rockstar.py nones {sex.sex})")
        return []
    part = lambda p: f"{p[0]}:{p[1]}" if p else "-"
    grouped = defaultdict(list)
    data = json.loads(path.read_text(encoding="utf-8"))
    # isa  test  slot  parts: what their try-on's extras for "none" rows pick out (hat: comes off with
    # No Hat in any slot; bikermask: the half-masks No Hat takes off; earrings: neck-slot earrings No
    # Earrings takes off).
    flags = [f"isa\t{flag}\t{slot}\t{part_ranges(parts)}" for flag, by in sorted(data.get("flags", {}).items())
             for slot, parts in sorted(by.items()) if parts]
    for slot_a, slot_b, out in data["refused"]:
        for a, sets, altered in out:
            key = (slot_a, slot_b, " ".join(f"{s}:{part(p)}" for s, p in sets), f"{altered[0]}:{part(altered[1])}" if altered else "-")
            grouped[key].append(tuple(a))
            stats[f"cnone {slot_a}/{slot_b}"] += 1
    # fprop  masks (ranges)  props...: what their try-on puts on with a mask whose data forces props
    # (equip.py fprops: a neck gaiter's cap, a bandana's cap and glasses).
    forced = defaultdict(list)
    fpath = ROOT / "tools" / "clothing" / f"fprops_{sex.sex}.json"
    if fpath.exists():
        for key, props in json.loads(fpath.read_text(encoding="utf-8"))["masks"].items():
            d, t = map(int, key.split(":"))
            forced["\t".join(f"{s}:{pd}:{pt}" for s, pd, pt in props)].append((d, t))
    else:
        print(f"warning: {fpath.name} missing (python tools/clothing/equip.py fprops {sex.sex})")
    stats["fprop masks"] = sum(len(v) for v in forced.values())
    # req  slot  parts (ranges)  slot:d:t...: what their equip code puts on with an item whose data
    # forces other components (equip.py reqs: trousers that come with their own boots).
    rpath = ROOT / "tools" / "clothing" / f"reqs_{sex.sex}.json"
    if rpath.exists():
        reqs = defaultdict(list)
        for key, parts in json.loads(rpath.read_text(encoding="utf-8"))["items"].items():
            slot, d, t = key.split(":")
            reqs[(slot, "\t".join(f"{s}:{pd}:{pt}" for s, pd, pt in parts))].append((int(d), int(t)))
        flags += [f"req\t{slot}\t{part_ranges(items)}\t{parts}" for (slot, parts), items in sorted(reqs.items())]
        stats["req items"] = sum(len(v) for v in reqs.values())
    else:
        print(f"warning: {rpath.name} missing (python tools/clothing/equip.py reqs {sex.sex})")
    return flags + [f"fprop\t{part_ranges(masks)}\t{props}" for props, masks in sorted(forced.items())] + \
        [f"cnone\t{a}\t{b}\t{part_ranges(worn)}\t{sets}\t{altered}" for (a, b, sets, altered), worn in sorted(grouped.items())]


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
                m.tier = MASK_TIER if m.item.slot == "c1" else 2 if formal else tier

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

    # What Rockstar's menus list in the slots where that doesn't depend on what is worn
    # (equipcheck.py writes it from their menu builders).
    listed_path = ROOT / "tools" / "clothing" / f"listed_{sex_name}.json"
    listed = None
    if listed_path.exists():
        data = json.loads(listed_path.read_text(encoding="utf-8"))
        listed = {"slots": set(data["slots"]), "parts": {tuple(p) for p in data["listed"]}}
    else:
        print(f"warning: {listed_path.name} missing (python tools/clothing/equipcheck.py {sex_name})")

    # rules.SELL_ONLY_BUILD: how many drawables each slot had on that build (compare_dumps.py --save).
    old_counts = None
    if SELL_ONLY_BUILD is not None:
        old_counts = json.loads((ROOT / "tools" / "clothing" / f"items_{SELL_ONLY_BUILD}.json")
                                .read_text(encoding="utf-8"))["drawables"][sex_name]

    entries = []
    for slot in SOLD_SLOTS:
        for item in sex.slots[slot]:
            stats["seen"] += 1
            if old_counts is not None and item.drawable >= old_counts[slot]:
                excluded[f"newer than build {SELL_ONLY_BUILD}: not measured yet"] += 1
                continue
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
            if item.is_base and not starter and listed and slot in listed["slots"] and \
                    (slot, item.drawable, item.texture) not in listed["parts"]:
                excluded["base-game item no menu of Rockstar's lists (moved to DLC: the DLC copy is sold)"] += 1
                continue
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
                # Rockstar's shop lists a jacket in the state of the one you wear (open or closed, hood
                # down or tucked: GTA Online's interaction menu switches them) and skips the other
                # version. Nobody here wears them open, so only the closed, hood-down one is sold.
                if "OPEN_JACKET" in item.tags and any((sex.decode(link) or ("",))[0] == "c11" for link in item.variants):
                    excluded["open version of a jacket (Rockstar lists the closed one)"] += 1
                    continue
                if "HOOD_TUCKED" in item.tags:
                    excluded["hood-tucked version of a parka (Rockstar lists the hood-down one)"] += 1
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
                # Rockstar's shop lists a jacket in the state of the one you wear (open or closed, hood
                # down or tucked: GTA Online's interaction menu switches them) and skips the other
                # version. Nobody here wears them open, so only the closed, hood-down one is sold.
                if "OPEN_JACKET" in item.tags and any((sex.decode(link) or ("",))[0] == "c11" for link in item.variants):
                    excluded["open version of a jacket (Rockstar lists the closed one)"] += 1
                    continue
                if "HOOD_TUCKED" in item.tags:
                    excluded["hood-tucked version of a parka (Rockstar lists the hood-down one)"] += 1
                    continue
                entry.flags |= top_rules(sex, entry, under_tags, unaudited)
                # Its under-jacket versions, if the game has any (each colour has its own).
                entry.forms = plan.top_forms.get((item.drawable, item.texture)) or None
            entries.append(entry)

    entries[:] = drop_unmatched(sex, entries, excluded)
    layer_entries(sex, plan, entries, excluded, refused, none_under, stats, unaudited)
    glove_entries(sex, entries, excluded, refused, stats)
    neck_entries(sex, entries, excluded, refused, none_under, stats)
    mask_entries(sex, entries, excluded, refused, stats)
    wrist_blocked = rockstar_wrist(sex_name)
    for e in entries:
        if e.item.slot == "c11" and (e.item.drawable, e.item.texture) in wrist_blocked:
            e.flags |= FLAG_NO_WRIST_ITEMS
            stats["no_wrist_items"] += 1
    estimate_prices(entries)
    assign_tiers(entries)
    stats["sellable"] = len(entries)
    stats["real_price"] = sum(1 for e in entries if e.price_is_real)
    stats["unaudited_arms"] = unaudited
    stats["legs"] = legs
    return sex, entries, stats, excluded, unknown_tags, none_under


def mask_entries(sex: Sex, entries: list, excluded: Counter, refused: dict, stats: Counter) -> None:
    """Masks: what Rockstar's mask shop lists (equip.py masks -> masks_<sex>.json), named and
    wearable, sold at the mask shop only (MASK_TIER)."""
    path = ROOT / "tools" / "clothing" / f"masks_{sex.sex}.json"
    if not path.exists():
        print(f"warning: {path.name} missing (python tools/clothing/equip.py masks {sex.sex})")
        return
    at = {(i.drawable, i.texture): i for i in sex.slots["c1"]}
    seen = set()
    for rows in json.loads(path.read_text(encoding="utf-8"))["menus"].values():
        for d, t in rows:
            item = at.get((d, t))
            if item is None or (d, t) in seen or d == 0:
                continue
            seen.add((d, t))
            name, gxt = display_name(item)
            if not name or name in ("NULL", "None"):
                excluded["mask without an official name"] += 1
                continue
            if (d, t) in refused.get("c1", ()):
                excluded["the game refuses to put it on"] += 1
                continue
            entry = Entry(item=item, key=item_key(item), name=name, gxt=gxt, flags=0)
            entry.menu, entry.group = classify("c1", name)
            entries.append(entry)
            stats["masks"] += 1


def rockstar_wrist(sex_name: str) -> set:
    """The tops Rockstar's shop greys out wrist items under (rockstar.py wrist): {(drawable, colour)}."""
    path = ROOT / "tools" / "clothing" / f"wrist_{sex_name}.json"
    if not path.exists():
        print(f"warning: {path.name} missing (python tools/clothing/rockstar.py wrist {sex_name})")
        return set()
    return {tuple(x) for x in json.loads(path.read_text(encoding="utf-8"))["blocked"]}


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


def write_shrinkhead() -> int:
    """data/shrinkhead.tsv: every mask colour tagged SHRINK_HEAD, for client/headshrink.lua. Rockstar's
    SET_PED_COMP_ITEM_CURRENT_MP gives the player the small default head (and no face features) while one is
    worn, so the mask doesn't clip through a wide face. Read from the raw dump (every drawable, not only the
    sold ones: a mask worn from anywhere counts). Rows: sex, drawable, textures (comma list)."""
    meta = load_meta()
    tags = meta["tags"]
    rows = []
    for sex_name in SEXES:
        with gzip.open(ROOT / "tools" / "clothing" / "raw" / f"dump_{sex_name}_c1.json.gz", "rt", encoding="utf-8") as f:
            data = json.load(f)
        for row in data["drawables"]:
            tex = [t["t"] for t in row["tx"] if "SHRINK_HEAD" in (tags[i - 1] for i in t.get("tg") or [])]
            if tex:
                rows.append(f"{sex_name}\t{row['d']}\t{','.join(str(t) for t in tex)}")
    with open(DATA_DIR / "shrinkhead.tsv", "w", encoding="utf-8", newline="\n") as f:
        f.write(f"#v1 build={meta['build']} (written by tools/clothing/build_catalog.py: masks tagged SHRINK_HEAD)\n")
        f.write("\n".join(rows) + "\n")
    return len(rows)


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
    lines.append("| Menu | Group | Cheap | Mid | Expensive | Masks | Price range |")
    lines.append("|---|---|---|---|---|---|---|")
    table = defaultdict(lambda: [0, 0, 0, 0, []])
    for e in entries:
        row = table[(e.menu, e.group)]
        row[e.tier] += 1
        row[4].append(e.price)
    for (menu, group), row in sorted(table.items()):
        prices = [p for p in row[4] if p > 0] or [0]
        lines.append(f"| {menu} | {group} | {row[0]} | {row[1]} | {row[2]} | {row[3]} | ${min(prices):,} to ${max(prices):,} |")
    totals = Counter(e.tier for e in entries)
    lines.append(f"| **All** | | **{totals[0]}** | **{totals[1]}** | **{totals[2]}** | **{totals[3]}** | |\n")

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
    print(f"shrinkhead: {write_shrinkhead()} masks")
    with open(REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"report: {REPORT}")


if __name__ == "__main__":
    main()
