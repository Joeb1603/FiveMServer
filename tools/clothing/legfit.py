"""Measure in-game which shoes go with which trousers.

    python tools/clothing/legfit.py run m          every pair worth testing (resumable)
    python tools/clothing/legfit.py run m 0,4,10   only these trousers, measured afresh, with marked-up
                                                   crops of every pair saved in audit/holes/
    python tools/clothing/legfit.py summary m      what was found

Needs a connected client (it drives holes.py's grid of test peds). Results are kept in
tools/clothing/legfit_<sex>.json, which the catalogue build reads through legdata.py.

Boots (and heels) don't go with everything: a wide trouser leg has to go over the boot, a narrow one
inside it, and the game has two versions of many boots and some trousers for exactly that (a boot
"cut down" to sit under a trouser leg, trousers "tucked" to sit inside a boot). So each pair of
trousers is photographed with every shoe that reaches above the ankle, in each version, and three
things are measured (holes.py): a see-through gap between hem and shoe, boot showing through the
trouser leg, and trouser leg showing through the boot. The build then picks, per pair, the first
combination of versions that is clean, and marks pairs with none as not wearable together.

Low shoes go with nearly anything, so they aren't all tried on everything: each pair of trousers is
tried with the bulkiest few (the tallest and the biggest of the low shoes). Only trousers that fail
with one of those (a tight hem that a trainer's tongue pokes through) get every low shoe.

A boot can't be told from a trouser leg by its colour (brown boots under dark jeans), so every pair
is photographed twice, in two very different colours of the trousers: what changes colour is trouser
(holes.py legs_fit). The two colours are chosen here, once per pair of trousers, and kept in the
data file ("c4" and "c4b"; -1 = no second colour, and then only see-through gaps are measured).
Shoes are tested in the colour furthest from both dark cloth and bare skin, which is what their
height is read from (all colours of a garment share one shape).
"""
import sys
import time

import numpy as np

import holes
from build_catalog import Sex, display_name, eligible, refused_items
from legdata import TALL, load, ok, save, versions

PROBES = 4    # how many of the tallest, and of the biggest, low shoes every pair of trousers is tried with


def first_item(sex: Sex, slot: str, drawable: int):
    return next(i for i in sex.slots[slot] if i.drawable == drawable)


MAX_COLOURS = {"c4": 16, "c6": 6}    # colours of a garment looked at when choosing what to test with
                                     # (trousers: all of them, to find two that differ everywhere)
DARK = np.array([25.0, 25.0, 25.0])
APART = 25.0          # how far apart (mean colour) two colours of trousers have to be to try telling cloth by
                      # swapping them (holes.py then checks that they differ nearly everywhere)


def pick_colours(grid: holes.Grid, sex: Sex, data: dict, slot: str, garments: dict, twins: dict, refused: dict) -> None:
    """Choose the colour each garment of a slot is tested in (kept in the data file under "colours")."""
    chosen = data["colours"].setdefault(slot, {})
    cells = []
    for d in sorted(garments):
        if str(d) in chosen:
            continue
        # Shoes: the colours that are sold. Trousers: any real colour will do for telling cloth from
        # boot (a base-game garment lists 16 colours whatever it has: the ones without a name draw
        # as a black and white check).
        textures = sorted(i.texture for i in sex.slots[slot] if i.drawable == d
                          and (not eligible(sex, slot, i, refused) if slot == "c6"
                               else (d, i.texture) not in refused.get(slot, ()) and bool(display_name(i)[0]))
                          and (not any(key[0] == d for key in twins) or (d, i.texture) in twins))
        step = max(1, -(-len(textures) // MAX_COLOURS[slot]))
        cells.extend((d, t) for t in textures[::step][:MAX_COLOURS[slot]])
    if not cells:
        return
    top, other = holes.ABOVE[sex.sex], [p for p in holes.NUDE[sex.sex] if p[1] == (6 if slot == "c4" else 4)]
    box = grid.lower(0, 0)
    skin = grid.bare_legs[box][grid.leg_body[(0, 0)]].mean(axis=0)
    best, seen = {}, {}
    for start in range(0, len(cells), holes.COLS):
        chunk = cells[start:start + holes.COLS]
        shot = grid.photo([top + other + [("c", int(slot[1:]), d, t)] for d, t in chunk])
        for col, (d, t) in enumerate(chunk):
            box = grid.lower(0, col)
            height, _ = grid.sole(0, col)
            shift = grid.lift(shot[box], grid.bare_legs[box], height)
            cloth = holes.blobs(holes.changed(shot[box], grid.lifted(grid.bare_legs[box], shift)))
            if slot == "c6":
                cloth = grid.shoe_part(cloth, 0, col, shift)
            if not cloth.any():
                continue
            colour = shot[box][cloth].mean(axis=0)
            seen.setdefault(d, []).append((t, colour, float(shot[box][cloth].std(axis=0).mean())))
            # Trousers: the darkest. Shoes: the furthest from both dark cloth and bare skin.
            score = -float(colour.mean()) if slot == "c4" else float(min(np.linalg.norm(colour - DARK), np.linalg.norm(colour - skin)))
            if d not in best or score > best[d][0]:
                best[d] = (score, t)
    for d in sorted(garments):
        if str(d) in chosen:
            continue
        chosen[str(d)] = best[d][1] if d in best else garments[d].texture
        if slot == "c4":
            # The two colours furthest apart: the darker one is the main colour, the other its swap.
            # Plain colours, not patterns (a black-and-white check is black half the time, like the
            # black pair): a colour's spread counts against it.
            pairs = [(float(np.linalg.norm(a - b)) - 1.5 * (sa + sb), *((ta, tb) if a.mean() <= b.mean() else (tb, ta)))
                     for i, (ta, a, sa) in enumerate(seen.get(d, [])) for tb, b, sb in seen[d][i + 1:]]
            apart, first, swap = max(pairs, default=(0.0, chosen[str(d)], -1))
            chosen[str(d)] = first
            data["colours"].setdefault("c4b", {})[str(d)] = swap if apart >= APART else -1


def run(sex_name: str, only: list = None) -> None:
    sex = Sex(sex_name)
    data = load(sex_name)
    refused = refused_items(sex_name)
    legs, leg_twins = versions(sex, "c4", eligible, refused)
    shoes, shoe_twins = versions(sex, "c6", eligible, refused)
    grid = holes.Grid(sex_name)
    started = time.time()
    try:
        grid.legs_reference()
        pick_colours(grid, sex, data, "c4", legs, leg_twins, refused)
        pick_colours(grid, sex, data, "c6", shoes, shoe_twins, refused)
        save(sex_name, data)
        # One colour per drawable to test with, and that colour's second version.
        leg_forms = {d: (d, data["colours"]["c4"][str(d)]) for d in legs}
        leg_swaps = {d: (d, data["colours"]["c4b"][str(d)]) for d in legs if data["colours"]["c4b"][str(d)] >= 0}
        shoe_forms = {d: (d, data["colours"]["c6"][str(d)]) for d in shoes}
        for forms, twins in ((leg_forms, leg_twins), (leg_swaps, leg_twins), (shoe_forms, shoe_twins)):
            for form in list(forms.values()):
                twin = twins.get(form)
                if twin:
                    forms[twin[0]] = twin
        leg_swaps = {d: form for d, form in leg_swaps.items() if d in leg_forms}
        missing = [d for d in sorted(shoe_forms) if str(d) not in data["shoes"]]
        for d, (height, size) in zip(missing, grid.shoe_heights([shoe_forms[d] for d in missing])):
            data["shoes"][str(d)] = height
            data["sizes"][str(d)] = size
        save(sex_name, data)
        heels = {i.drawable for i in sex.slots["c6"] if "HIGH_HEELS" in i.tags}
        twin_shoes = {d for d, _ in shoe_twins} | {alt[0] for alt in shoe_twins.values()}
        tall = [d for d in sorted(shoe_forms) if data["shoes"][str(d)] >= TALL or d in heels or d in twin_shoes]
        low = [d for d in sorted(shoe_forms) if d not in tall]
        probes = sorted(set(sorted(low, key=lambda d: -data["shoes"][str(d)])[:PROBES])
                        | set(sorted(low, key=lambda d: -data["sizes"][str(d)])[:PROBES]))
        print(f"{len(leg_forms)} trousers x {len(tall)} tall shoes of {len(shoe_forms)}; low shoes tried on all: {probes}", flush=True)
        for count, d in enumerate(sorted(leg_forms), start=1):
            if only and d not in only:
                continue
            if only:
                data["pairs"].pop(str(d), None)
            done = data["pairs"].setdefault(str(d), {})

            def measure(wanted: list) -> None:
                todo = [s for s in wanted if str(s) not in done]
                found = grid.legs_fit(leg_forms[d], [shoe_forms[s] for s in todo], second=leg_swaps.get(d),
                                      heights=[data["shoes"][str(s)] for s in todo], save="legfit" if only else None) if todo else []
                for s, entry in zip(todo, found):
                    done[str(s)] = entry

            before = len(done)
            measure(tall + probes)
            if any(not ok(done[str(s)]) for s in probes):
                measure(low)    # a hem that even a low shoe doesn't suit: try them all
            if len(done) == before:
                continue
            save(sex_name, data)
            bad = sum(1 for e in done.values() if not ok(e))
            weak = "  (one colour: gaps only)" if any(e.get("weak") for e in done.values()) else ""
            print(f"[{count}/{len(leg_forms)} {time.time() - started:5.0f}s] legs {d} "
                  f"{display_name(first_item(sex, 'c4', d))[0][:28]:28} {bad}/{len(done)} shoes don't fit{weak}", flush=True)
    finally:
        grid.close()


def summary(sex_name: str) -> None:
    sex = Sex(sex_name)
    data = load(sex_name)
    print("shoe heights:", ", ".join(f"{d}:{h}" for d, h in sorted(data["shoes"].items(), key=lambda kv: -kv[1])[:40]))
    for d, pairs in sorted(data["pairs"].items(), key=lambda kv: int(kv[0])):
        bad = sorted(int(s) for s, e in pairs.items() if not ok(e))
        print(f"legs {d:>4} {display_name(first_item(sex, 'c4', int(d)))[0][:26]:26} {len(bad):3}/{len(pairs)} bad: {bad[:30]}")


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    cmd, sex_name = sys.argv[1], sys.argv[2]
    if cmd == "run":
        run(sex_name, [int(d) for d in sys.argv[3].split(",")] if len(sys.argv) > 3 else None)
    elif cmd == "summary":
        summary(sex_name)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
