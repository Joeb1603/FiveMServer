"""Arm types: what the arms slot (component 3) holds, and which arms each top really needs.

    python tools/clothing/arms.py types m          every arms drawable tops use, with sleeve counts
    python tools/clothing/arms.py disagree m       tops whose forced arms differ from Rockstar's outfits

Freemode arms are one component for the whole upper body skin: drawables 0-15 are the base-game arm
shapes, later ones are DLC shapes, and drawables tagged GLOVES are gloved versions of those shapes. A
top's sleeves are part of the top; the arms fill in the skin it leaves visible, so every top needs one
arm shape ("arm type"). Tops that share an arm type look the same at the shoulders and wrists, which is
what lets a handful of in-game checks per arm type stand in for checking thousands of tops.
"""
import sys
from collections import Counter, defaultdict

from build_catalog import Sex


def outfit_parts(sex: Sex) -> list:
    """Each Rockstar outfit as {slot: (drawable, texture)}."""
    result = []
    for outfit in sex.outfits:
        parts = {}
        for link in outfit["comps"]:
            decoded = sex.decode(tuple(link))
            if decoded:
                parts[decoded[0]] = decoded[1:]
        result.append(parts)
    return result


def forced_arms(sex: Sex, item):
    """The single arms drawable a top's own data forces, or None."""
    arms = [d for d in (sex.decode(link) for link in item.forced) if d and d[0] == "c3"]
    return arms[0][1] if len(arms) == 1 else None


def tops_by_drawable(sex: Sex) -> dict:
    """{top drawable: first hashed item of it} (all colours of a top share arms and tags)."""
    tops = {}
    for item in sex.slots["c11"]:
        if item.hash and item.drawable not in tops:
            tops[item.drawable] = item
    return tops


def glove_types(sex: Sex, outfits: list, tops: dict) -> dict:
    """{glove arms drawable: bare arm type} where Rockstar's outfits show only one type for it."""
    seen = defaultdict(Counter)
    for parts in outfits:
        top, arms = parts.get("c11"), parts.get("c3")
        if not top or not arms or arms[0] not in sex.gloves or top[0] not in tops:
            continue
        bare = forced_arms(sex, tops[top[0]])
        if bare is not None and bare not in sex.gloves:
            seen[arms[0]][bare] += 1
    return {glove: c.most_common(1)[0][0] for glove, c in seen.items() if len(c) == 1}


def outfit_arms(sex: Sex, outfits: list, gloves: dict) -> dict:
    """{top drawable: Counter of the bare arm type Rockstar's outfits wear with it}. Gloves count as
    their bare type when known, and are skipped when not."""
    worn = defaultdict(Counter)
    for parts in outfits:
        top, arms = parts.get("c11"), parts.get("c3")
        if not top or not arms:
            continue
        arm = arms[0]
        if arm in sex.gloves:
            if arm not in gloves:
                continue
            arm = gloves[arm]
        worn[top[0]][arm] += 1
    return worn


def arm_type_table(sex: Sex) -> dict:
    """{arms drawable: {"tops": n, "long": n, "short": n}} over every hashed top colour."""
    table = defaultdict(Counter)
    for item in sex.slots["c11"]:
        if not item.hash:
            continue
        arm = forced_arms(sex, item)
        if arm is None:
            continue
        table[arm]["tops"] += 1
        table[arm]["long" if "LONG_SLEEVE" in item.tags else "short"] += 1
    return table


def disagreements(sex: Sex) -> list:
    """[(top item, forced arm, Counter of outfit arms)] where the outfits never wear the forced arm."""
    outfits = outfit_parts(sex)
    tops = tops_by_drawable(sex)
    worn = outfit_arms(sex, outfits, glove_types(sex, outfits, tops))
    out = []
    for drawable, item in sorted(tops.items()):
        forced = forced_arms(sex, item)
        seen = worn.get(drawable)
        if forced is None or not seen or forced in seen:
            continue
        out.append((item, forced, seen))
    return out


def main() -> None:
    cmd = sys.argv[1] if len(sys.argv) > 1 else "types"
    sex = Sex(sys.argv[2] if len(sys.argv) > 2 else "m")
    if cmd == "types":
        for arm, c in sorted(arm_type_table(sex).items(), key=lambda kv: -kv[1]["tops"]):
            print(f"arms {arm:3}  tops {c['tops']:5}  long {c['long']:5}  short {c['short']:5}"
                  f"{'  GLOVES' if arm in sex.gloves else ''}")
    elif cmd == "disagree":
        rows = disagreements(sex)
        for item, forced, seen in rows:
            long_ = "long" if "LONG_SLEEVE" in item.tags else "short"
            print(f"top {item.drawable:3} {item.name[:34]:34} {long_:5} forced {forced:3} outfits {dict(seen)}")
        print(len(rows), "tops")


if __name__ == "__main__":
    main()
