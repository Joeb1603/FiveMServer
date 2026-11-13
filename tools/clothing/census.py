"""Describe what the raw clothing dump contains, to decide the catalogue's rules from evidence.

    python tools/clothing/census.py overview            counts per sex and slot
    python tools/clothing/census.py locate m c11        Rockstar's menu groups in a slot, with sample names
    python tools/clothing/census.py tags m c11          tags carried in a slot, with counts and samples
    python tools/clothing/census.py tag m OPEN_JACKET   everything about one tag
    python tools/clothing/census.py prices m c11        where real prices exist, by menu group
    python tools/clothing/census.py links m c11         forced / variant links out of a slot
    python tools/clothing/census.py outfits m           how Rockstar's own outfits combine slots
"""
import statistics
import sys
from collections import Counter, defaultdict

from dumpdata import HASH_OF_ZERO, SEXES, SLOTS, load_all, load_outfits

PLACEHOLDER_COSTS = {0, 9999}


def sellable_name(item) -> str:
    """The item's display name: its shop name, or the base-game label that exists for it."""
    if item.name:
        return item.name
    return item.base[0][1] if item.base else ""


def overview() -> None:
    for sex in SEXES:
        data = load_all(sex)
        print(f"== {sex}")
        print(f"{'slot':5} {'what':14} {'styles':>6} {'items':>6} {'named':>6} {'base':>5} {'priced':>6} {'instore':>7}")
        for slot, what in SLOTS.items():
            items = data[slot]
            styles = len({i.drawable for i in items})
            named = sum(1 for i in items if i.name)
            base = sum(1 for i in items if i.is_base and i.base)
            priced = sum(1 for i in items if i.name and i.cost not in PLACEHOLDER_COSTS)
            instore = sum(1 for i in items if i.name and i.locate not in (-99, -1, 0))
            print(f"{slot:5} {what:14} {styles:6} {len(items):6} {named:6} {base:5} {priced:6} {instore:7}")


def locate(sex: str, slot: str) -> None:
    groups = defaultdict(list)
    for item in load_all(sex)[slot]:
        if item.name:
            groups[item.locate].append(item)
    for loc, items in sorted(groups.items(), key=lambda kv: -len(kv[1])):
        costs = [i.cost for i in items if i.cost not in PLACEHOLDER_COSTS]
        price = f"median ${int(statistics.median(costs))} ({len(costs)} priced)" if costs else "no prices"
        styles = len({i.drawable for i in items})
        tags = Counter(t for i in items for t in i.tags)
        names = []
        for i in items:
            if i.name not in names:
                names.append(i.name)
            if len(names) >= 6:
                break
        print(f"locate {loc:4}: {len(items):4} items, {styles:3} styles, {price}")
        print(f"     tags: {', '.join(f'{t} {n}' for t, n in tags.most_common(8))}")
        print(f"     e.g. {' | '.join(names)}")


def tags(sex: str, slot: str) -> None:
    items = load_all(sex)[slot]
    by_tag = defaultdict(list)
    for item in items:
        for tag in item.tags:
            by_tag[tag].append(item)
    untagged = [i for i in items if i.hash and not i.tags]
    print(f"{len(items)} items, {sum(1 for i in items if i.hash)} with shop data, {len(untagged)} of those untagged")
    for tag, tagged in sorted(by_tag.items(), key=lambda kv: -len(kv[1])):
        styles = len({i.drawable for i in tagged})
        named = [sellable_name(i) for i in tagged if sellable_name(i)]
        sample = " | ".join(dict.fromkeys(named))[:110]
        print(f"{tag:22} {len(tagged):5} items {styles:4} styles  {sample}")


def tag(sex: str, name: str) -> None:
    data = load_all(sex)
    for slot, items in data.items():
        tagged = [i for i in items if name in i.tags]
        if not tagged:
            continue
        styles = sorted({i.drawable for i in tagged})
        co = Counter(t for i in tagged for t in i.tags if t != name)
        print(f"== {slot} {SLOTS[slot]}: {len(tagged)} items, {len(styles)} styles")
        print(f"   with: {', '.join(f'{t} {n}' for t, n in co.most_common(12))}")
        seen = set()
        for i in tagged:
            if i.drawable in seen or len(seen) >= 14:
                continue
            seen.add(i.drawable)
            links = [f"{'c'}{s}:{v if h == HASH_OF_ZERO else hex(h)}" for h, v, s in i.forced]
            print(f"   d{i.drawable:<4} {sellable_name(i) or '(unnamed)':38} forced[{' '.join(links)}] variants={len(i.variants)}")


def prices(sex: str, slot: str) -> None:
    groups = defaultdict(list)
    for item in load_all(sex)[slot]:
        if item.name:
            groups[item.locate].append(item)
    print(f"{'locate':>6} {'items':>5} {'priced':>6} {'min':>7} {'median':>7} {'max':>7}")
    for loc, items in sorted(groups.items(), key=lambda kv: -len(kv[1])):
        costs = sorted(i.cost for i in items if i.cost not in PLACEHOLDER_COSTS)
        if costs:
            print(f"{loc:6} {len(items):5} {len(costs):6} {costs[0]:7} {int(statistics.median(costs)):7} {costs[-1]:7}")
        else:
            print(f"{loc:6} {len(items):5} {0:6}       -       -       -")


def links(sex: str, slot: str) -> None:
    items = [i for i in load_all(sex)[slot] if i.hash]
    forced_slots, variant_slots, forced_counts = Counter(), Counter(), Counter()
    for item in items:
        forced_counts[len(item.forced)] += 1
        for _, _, s in item.forced:
            forced_slots[s] += 1
        for _, _, s in item.variants:
            variant_slots[s] += 1
    print(f"{len(items)} items with shop data")
    print("forced links per item:", dict(sorted(forced_counts.items())))
    print("forced target slots:", dict(forced_slots.most_common()))
    print("variant target slots:", dict(variant_slots.most_common()))
    torso = Counter()
    for item in items:
        targets = [(h, v) for h, v, s in item.forced if s == 3]
        torso[len(targets)] += 1
    print("forced torso links per item:", dict(sorted(torso.items())))
    prop_forced = sum(1 for i in items if i.forced_props)
    prop_variant = sum(1 for i in items if i.variant_props)
    print(f"items with forced props: {prop_forced}, with variant props: {prop_variant}")


def outfits(sex: str) -> None:
    all_outfits = load_outfits(sex)
    named = [o for o in all_outfits if o.get("n")]
    print(f"{len(all_outfits)} outfits, {len(named)} named")
    slots = Counter()
    sizes = Counter()
    for outfit in all_outfits:
        sizes[len(outfit["comps"])] += 1
        for _, _, slot in outfit["comps"]:
            slots[slot] += 1
    print("components per outfit:", dict(sorted(sizes.items())))
    print("component slots used:", dict(sorted(slots.items())))
    for outfit in all_outfits[:5]:
        parts = [f"c{s}:{v if h == HASH_OF_ZERO else hex(h)}" for h, v, s in outfit["comps"]]
        print(f"  {outfit.get('n') or outfit.get('l')}: {' '.join(parts)}")


COMMANDS = {
    "overview": overview, "locate": locate, "tags": tags, "tag": tag,
    "prices": prices, "links": links, "outfits": outfits,
}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    sys.stdout.reconfigure(encoding="utf-8")
    COMMANDS[sys.argv[1]](*sys.argv[2:])
