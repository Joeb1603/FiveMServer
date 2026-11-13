"""Turn the raw clothing dump into the shop catalogue and a report.

    python tools/clothing/build_catalog.py

Reads tools/clothing/raw/ (see collect.py). Writes
  txData/.../[custom]/pd_clothing/data/catalog_m.tsv, catalog_f.tsv   what the shops sell
  tools/clothing/report.md                                            counts, exclusions, samples

Rules (see the plan in CLAUDE.md > pd_clothing): only named items; only items whose restriction tags
are all understood; a top is only sold when the game's own data says which arms and under-layer go
with it; prices are the game's where it has one and estimated from similar items otherwise; each
garment is placed in one shop tier by price rank within its menu group.
"""
import hashlib
import json
import statistics
import zlib
from collections import Counter, defaultdict
from dataclasses import dataclass, field

from dumpdata import HASH_OF_ZERO, ROOT, SEXES, load_all, load_meta, load_outfits
from rules import (BASE_TOP_OVERRIDES, BENIGN_TAG_PREFIXES, BENIGN_TAGS, BLOCKING_TAGS, FORMAL_WORDS,
                   GROUP_PRICE_FACTOR, GROUPS, HANDLED_TAGS, MENUS, NECK_CHAIN_TAGS, NECK_CHAIN_WORDS,
                   NECK_NONE, NECK_SCARF_TAGS, NECK_SCARF_WORDS, PENDING_TAGS, SOLD_SLOTS, STARTER_ITEMS,
                   TIER_BANDS, TIER_NAMES, TIER_SPLIT, WRISTS_BARE_ARMS, WRISTS_COVERED_ARMS)

DATA_DIR = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_clothing" / "data"
REPORT = ROOT / "tools" / "clothing" / "report.md"
WEARABLE = ROOT / "tools" / "clothing" / "wearable.json"  # what the game refuses to put on (wearable.py)

PLACEHOLDER_COSTS = {0, 9999}   # the game holds no real price for these
NOT_IN_SHOPS = {-99, -1}        # Rockstar's menu group for items no shop sells (heist gear, outfit parts)
PRICE_MULTIPLIER = 1.0
FLAG_STARTER = 1
FLAG_BLOCKS_CHAINS = 2   # a top (or its under-layer) that a chain would clip through
FLAG_BLOCKS_SCARVES = 4
FLAG_COVERS_WRISTS = 8   # sleeves cover the wrists: no watch or bracelet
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
    for tag in sorted(tags):
        if tag in BLOCKING_TAGS:
            problems.append(("blocked", tag))
        elif tag in BENIGN_TAGS or tag in HANDLED_TAGS or tag in pending:
            continue
        elif tag.startswith(BENIGN_TAG_PREFIXES) or "_DRAW_" in tag or tag.endswith("_CLOTH"):
            continue
        else:
            problems.append(("unknown", tag))
    return problems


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

    # Base-game top: its arms and under-layer are only known from Rockstar's outfits (or an override).
    seen = evidence.get(item.drawable)
    # Rockstar's outfits often add gloves, which would put gloves on with the top: bare arms only.
    bare = [(combo, n) for combo, n in (seen or {}).items() if combo[1] == none_under and combo[0] not in sex.gloves]
    override = BASE_TOP_OVERRIDES[sex.sex].get(item.drawable)
    if override and not bare:
        return ((override[0], 0), override[1], decal), None
    if not seen:
        return None, "base-game top that no Rockstar outfit uses (arms unknown)"
    if not bare:
        return None, "jacket that needs a chosen under-layer (layering step)"
    torso_d = max(bare, key=lambda kv: kv[1])[0][0]
    return ((torso_d, 0), none_under, decal), None


def top_rules(sex: Sex, entry, under_tags: dict, unaudited: Counter) -> int:
    """Accessory flags for a top, from its tags, its under-layer's tags and its arm type."""
    tags = set(entry.item.tags) | set(under_tags.get(entry.under, ()))
    flags = 0
    if "BLOCK_CHAINS" in tags:
        flags |= FLAG_BLOCKS_CHAINS
    if "BLOCK_SCARFS" in tags or "BLOCK_SCARVES" in tags:
        flags |= FLAG_BLOCKS_SCARVES
    arm = entry.torso[0]
    if arm not in WRISTS_BARE_ARMS[sex.sex] and arm not in WRISTS_COVERED_ARMS[sex.sex]:
        unaudited[arm] += 1
    if arm not in WRISTS_BARE_ARMS[sex.sex] or "LONG_SLEEVE" in entry.item.tags:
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


def write_rules(sex: Sex) -> Counter:
    """data/rules_<sex>.tsv for the menu: each arms drawable's wrist class (bare / covered / glove /
    unchecked) and every neck item that is a chain or scarf. Returns neck counts for the report."""
    rows = [f"none\tneck\t{NECK_NONE[sex.sex]}"]
    for d in sorted({i.drawable for i in sex.slots["c3"]}):
        kind = ("glove" if d in sex.gloves else "bare" if d in WRISTS_BARE_ARMS[sex.sex]
                else "covered" if d in WRISTS_COVERED_ARMS[sex.sex] else "unchecked")
        rows.append(f"arms\t{d}\t{kind}")
    counts = Counter()
    for item in sex.slots["c7"]:
        kind = neck_kind(item)
        if kind:
            rows.append(f"neck\t{item.drawable}\t{item.texture}\t{kind}")
            counts[kind] += 1
    with open(DATA_DIR / f"rules_{sex.sex}.tsv", "w", encoding="utf-8", newline="\n") as f:
        f.write("#v1 kind\tdrawable\t[texture]\tclass (written by tools/clothing/build_catalog.py)\n")
        f.write("\n".join(rows) + "\n")
    return counts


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

    entries = []
    for slot in SOLD_SLOTS:
        for item in sex.slots[slot]:
            stats["seen"] += 1
            name, gxt = display_name(item)
            starter = (slot, item.drawable, item.texture) in starters
            if not name or name in ("NULL", "None", "No Tie"):
                excluded["no official name"] += 1
                continue
            if (item.drawable, item.texture) in refused.get(slot, ()):
                # Valid and named, but SetPedComponentVariation leaves the old item on (probably
                # next-gen-console-only): the arms would change and the top wouldn't.
                excluded["the game refuses to put it on"] += 1
                continue
            if item.hash and item.locate in NOT_IN_SHOPS and not starter:
                excluded["not sold in any GTA Online shop"] += 1
                continue
            problems = tag_problems(slot, item.tags)
            if problems:
                kind = "blocked" if any(k == "blocked" for k, _ in problems) else "unknown"
                excluded["full-body suit, mission gear or outfit-only part" if kind == "blocked"
                         else "carries a tag the rules don't understand yet"] += 1
                if kind == "unknown":
                    for _, tag in problems:
                        unknown_tags[(slot, tag)] += 1
                continue
            pending = [reason for tag, reason in PENDING_TAGS.get(slot, {}).items() if tag in item.tags]
            if pending and not starter:
                excluded[pending[0]] += 1
                continue

            entry = Entry(item=item, key=item_key(item), name=name, gxt=gxt, flags=FLAG_STARTER if starter else 0)
            entry.menu, entry.group = classify(slot, name)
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
            entries.append(entry)

    estimate_prices(entries)
    assign_tiers(entries)
    stats["sellable"] = len(entries)
    stats["real_price"] = sum(1 for e in entries if e.price_is_real)
    stats["unaudited_arms"] = unaudited
    return sex, entries, stats, excluded, unknown_tags, none_under


def write_catalog(sex_name: str, entries: list, build: int) -> str:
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
    version = hashlib.sha1(body.encode("utf-8")).hexdigest()[:12]
    header = f"#v1 build={build} sex={sex_name} rows={len(rows)} version={version}\n#" + "\t".join(COLUMNS) + "\n"
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    with open(DATA_DIR / f"catalog_{sex_name}.tsv", "w", encoding="utf-8", newline="\n") as f:
        f.write(header + body)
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


def main() -> None:
    build = load_meta()["build"]
    lines = ["# Clothing catalogue report", "",
             f"Generated by `tools/clothing/build_catalog.py` from the game dump (build {build}). "
             "Shop tiers: Cheap = Discount Store and Binco, Mid = Suburban, Expensive = Ponsonbys.", ""]
    for sex_name in SEXES:
        sex, entries, stats, excluded, unknown_tags, none_under = build_sex(sex_name)
        version = write_catalog(sex_name, entries, build)
        neck = write_rules(sex)
        report_sex(lines, sex_name, entries, stats, excluded, unknown_tags, none_under)
        print(f"{sex_name}: {stats['sellable']} sellable of {stats['seen']} (version {version}); "
              f"excluded {sum(excluded.values())}; neck {dict(neck)}; unchecked arms {dict(stats['unaudited_arms'])}")
    with open(REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"report: {REPORT}")


if __name__ == "__main__":
    main()
