"""Measure in-game which under-layers fit under which jackets, and with which arms.

    python tools/clothing/fit.py run m              every jacket (resumable: finished jackets are skipped)
    python tools/clothing/fit.py run m 23 37        just these jackets (again)
    python tools/clothing/fit.py recheck m          second look at pairs that failed only for want of arms
    python tools/clothing/fit.py show m 23          what was measured for one jacket
    python tools/clothing/fit.py summary m          accepted pairs per jacket
    python tools/clothing/fit.py classes m          are the under-layers of one class really one shape?
    python tools/clothing/fit.py prefer m           where Rockstar's rules name other arms than the ones
                                                    picked, try theirs and take them if they pass too

Needs a connected client (it drives holes.py's grid of test peds). Results are kept in
tools/clothing/fit_<sex>.json, which the catalogue build reads: a jacket is only sold with the
under-layers that passed here.

For each jacket and each class of under-layer (layering.py) one under-layer is put under it, and four
things are measured from photos (see holes.py):
  clip     the under-layer shows through the jacket itself, outside its opening
  bare     skin is left showing below the under-layer (a shirt too short for this jacket)
  hidden   the under-layer doesn't show at all (a closed jacket): nothing to choose there
  arms     the first arms drawable that leaves no see-through gap and no hollow chest or neck. The
           arms Rockstar's own scripts give the pair come first (rockstar.py), then the ones the
           game data names, then the others from least skin to most. The photos only see skin
           that is missing, never skin there is too much of (a bare shoulder showing through a
           sleeve when the ped moves), which is what their choice is good for.
Jackets that share all their tags are one shape: the first is measured against every class, the
others only against what fitted the first.

Only one under-layer of each class is put under the jackets; the rest of the class is taken to be
the same shape. `classes` checks that: it photographs every member of a class on its own and compares
which parts of the body each covers. Members that differ are listed in under_shapes_<sex>.json, and
layering.py then gives them a class of their own (so they get measured too).
"""
import json
import re
import sys
import time
from collections import Counter, defaultdict

import holes
import layering
from build_catalog import Sex, display_name
from layering import BARE_LIMIT, CLIP_LIMIT, HIDDEN_BELOW, verdict
from layering import load_fit as load
from rules import BARE_CHEST_ALLOWED, UNDER_NONE

MAX_ARMS = 4          # arms tried per pair: 95% of the pairs that fit do so with the first or second
_NOISE = re.compile(r"^(JACKET|.*_CLOTH|CASINO_ITEM|CREW_.*|CAR_MEET_ITEM|MUSIC_STUDIO_ITEM|PARA_ALT.*|"
                    r"NO_CREW_EMBLEM|BACK_.*|LIGHT_UP|ANIM_OVERRIDE|\$)$")


def save(sex: str, data: dict) -> None:
    with open(layering.fit_file(sex), "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, indent=1, sort_keys=True)


_RULES = {}


def theirs(sex: Sex, jacket: tuple, under: tuple):
    """The arms Rockstar's scripts put with this jacket over this under-layer, or None (no source
    to ask, nothing said, or gloves)."""
    if sex.sex not in _RULES:
        try:
            import rockstar
            _RULES[sex.sex] = rockstar.Rules(sex.sex, sex)
        except (OSError, KeyError) as e:      # the source isn't on this machine
            print(f"(Rockstar's rules aren't available: {e})")
            _RULES[sex.sex] = None
    rules = _RULES[sex.sex]
    if rules is None:
        return None
    try:
        arms = rules.torso(jacket, under)
    except Exception as e:     # a corner of their script the interpreter can't follow: measure without it
        print(f"(their rules failed for top {jacket} over {under}: {e})")
        return None
    return arms if arms is not None and arms not in sex.gloves else None


def arms_order(sex: Sex) -> list:
    """Arms drawables to try when the game data's own don't work: the base-game shapes, least skin
    first. The full bare torso (15) is left out: it always "fits", and is the most likely to poke
    through sleeves when the ped moves."""
    zones = json.loads(holes.ARMS_FILE.read_text(encoding="utf-8")).get(sex.sex)
    if not zones:
        raise SystemExit(f"run `python tools/clothing/holes.py arms {sex.sex}` first")
    usable = [d for d in range(15) if str(d) in zones and d not in sex.gloves and zones[str(d)]["hand"] >= 0.9]
    return sorted(usable, key=lambda d: (round(sum(zones[str(d)].values()), 2), d))


def covered_arms(sex: Sex, order: list) -> list:
    """`order` without the arms that bare the chest. Under a shirt those can only "fit" by showing
    skin where the shirt should be, so they are only tried when nothing is worn under the jacket."""
    zones = json.loads(holes.ARMS_FILE.read_text(encoding="utf-8"))[sex.sex]
    return [d for d in order if zones[str(d)]["chest"] < 0.5]


def signature(item, arms) -> str:
    if item.is_base:
        return f"base{item.drawable}"
    return "+".join(sorted(t for t in item.tags if not _NOISE.match(t))) + f"@{arms}"


def test_colours(grid: holes.Grid, sex: Sex, data: dict, everything: dict) -> None:
    """Pick, for one under-layer of each class, the colour that stands out most against bare skin
    (a white T-shirt on a pale chest is nearly invisible to the photo comparison). Kept in the data
    file as {"colours": {class: [drawable, texture]}}."""
    import numpy as np
    colours = data.setdefault("colours", {})
    classes = defaultdict(list)
    for under in everything.values():
        if (under.owners or under.names) and not (under.tags & layering.UNDER_BLOCKED):
            classes[under.cls].append(under)
    wanted = []
    for cls, members in sorted(classes.items()):
        if cls in colours:
            continue
        under = members[0]
        textures = sorted(set(under.owners) | set(under.names))[:8] or [0]
        wanted.extend((cls, under.drawable, t) for t in textures)
    bare_top = [p for p in holes.NUDE[sex.sex] if p[1] not in (4, 6, 8)] + holes.BELOW[sex.sex]
    best = {}
    for start in range(0, len(wanted), holes.COLS):
        chunk = wanted[start:start + holes.COLS]
        shot = grid.photo([bare_top + [("c", 8, d, t)] for _, d, t in chunk])
        for col, (cls, d, t) in enumerate(chunk):
            box = grid.wide(0, col)
            seen = int(holes.blobs(holes.changed(shot[box], grid.no_jacket[box])).sum())
            if seen > best.get(cls, (-1,))[0]:
                best[cls] = (seen, d, t)
    for cls, (_, d, t) in best.items():
        colours[cls] = [d, t]


def measure(grid: holes.Grid, sex: Sex, drawable: int, item, arms, classes: dict, order: list, colours: dict,
            bare: bool = True, likely: dict = None) -> dict:
    """Measure one jacket against one under-layer of each class (and, with `bare`, against nothing under it).
    `likely` = {class: [arms, ...]} to try first: what worked for that class under earlier jackets."""
    none = UNDER_NONE[sex.sex]
    names, unders, lists = [], [], []
    covered = covered_arms(sex, order)
    for cls, members in sorted(classes.items()):
        under = members[0]
        names.append(cls)
        unders.append(tuple(colours[cls]))
        first = [a for a in (theirs(sex, (drawable, item.texture), tuple(colours[cls])), under.arms, arms)
                 if a is not None and a not in sex.gloves]
        first += [a for a in (likely or {}).get(cls, ()) if a in covered or a in first]
        lists.append(list(dict.fromkeys(first + covered))[:MAX_ARMS])
    if bare and BARE_CHEST_ALLOWED[sex.sex]:
        names.append("")
        unders.append((none, 0))
        # Nothing under it: the jacket's own arms, then the ones that bare the chest, then the rest.
        chest_first = [a for a in order if a not in covered] + covered
        known = [a for a in (theirs(sex, (drawable, item.texture), (none, 0)), arms) if a is not None]
        lists.append(list(dict.fromkeys(known + chest_first))[:MAX_ARMS + 1])
    # Arms are only worth photographing for under-layers that fit in the first place.
    found = grid.fit((drawable, item.texture), unders, lists, none, order[0], limits=(CLIP_LIMIT, BARE_LIMIT, HIDDEN_BELOW))
    result = {"name": display_name(item)[0], "signature": signature(item, arms), "arms": arms, "classes": {}}
    for cls, under, entry in zip(names, unders, found):
        entry["under"] = None if cls == "" else list(under)
        entry["arms"] = {str(k): v for k, v in entry["arms"].items()}
        if cls == "":
            result["none"] = entry
        else:
            result["classes"][cls] = entry
    return result


def run(sex_name: str, only: list) -> None:
    sex = Sex(sex_name)
    data = load(sex_name)
    order = arms_order(sex)
    everything = layering.unders(sex)
    jackets = layering.jackets(sex)
    todo = [d for d in sorted(jackets) if (d in only if only else str(d) not in data["jackets"])]
    if not todo:
        print("nothing to measure")
        return
    # One jacket of each shape first (it gets the full set of classes), then the rest.
    first_of = {}
    for d in sorted(jackets):
        first_of.setdefault(signature(*jackets[d]), d)
    todo.sort(key=lambda d: (first_of[signature(*jackets[d])] != d, d))
    grid = holes.Grid(sex_name)
    started = time.time()
    worked = defaultdict(Counter)   # {class: Counter of the arms picked for it so far}
    for entry in data["jackets"].values():
        for cls, e in entry["classes"].items():
            if e["pick"] is not None:
                worked[cls][e["pick"]] += 1
    try:
        test_colours(grid, sex, data, everything)
        save(sex_name, data)
        for count, d in enumerate(todo, start=1):
            item, arms = jackets[d]
            classes = layering.candidates(sex, item, everything)
            likely = {cls: [a for a, _ in picks.most_common(2)] for cls, picks in worked.items()}
            lead = data["jackets"].get(str(first_of[signature(item, arms)]))
            if lead and first_of[signature(item, arms)] != d and not only:
                fitted = {cls: e["pick"] for cls, e in lead["classes"].items() if verdict(e) == "ok"}
                classes = {cls: members for cls, members in classes.items() if cls in fitted}
                likely = {cls: [pick] for cls, pick in fitted.items()}   # same shape: what fitted the first
            data["jackets"][str(d)] = measure(grid, sex, d, item, arms, classes, order, data["colours"], likely=likely)
            save(sex_name, data)
            entry = data["jackets"][str(d)]
            for cls, e in entry["classes"].items():
                if e["pick"] is not None:
                    worked[cls][e["pick"]] += 1
            good = sorted(cls for cls, e in entry["classes"].items() if verdict(e) == "ok")
            none = verdict(entry["none"]) if "none" in entry else "-"
            print(f"[{count}/{len(todo)} {time.time() - started:5.0f}s] d{d} {entry['name'][:28]:28} "
                  f"{len(good)}/{len(entry['classes'])} classes fit, nothing-under: {none}", flush=True)
    finally:
        grid.close()


def recheck(sex_name: str) -> None:
    """Photograph again the pairs that failed only for want of arms (so a change to the hollow test,
    or a part that hadn't streamed in, gets a second look), and try the classes a jacket was never
    measured against: new classes on the first jacket of each shape, and on the others whatever
    now fits that first one."""
    sex = Sex(sex_name)
    data = load(sex_name)
    order = arms_order(sex)
    everything = layering.unders(sex)
    jackets = layering.jackets(sex)
    first_of = {}
    for d in sorted(jackets):
        first_of.setdefault(signature(*jackets[d]), d)
    measured = sorted((int(d) for d in data["jackets"] if int(d) in jackets), key=lambda d: (first_of[signature(*jackets[d])] != d, d))
    grid = holes.Grid(sex_name)
    started = time.time()
    try:
        test_colours(grid, sex, data, everything)
        save(sex_name, data)
        for count, d in enumerate(measured, start=1):
            entry = data["jackets"][str(d)]
            item, arms = jackets[d]
            candidates = layering.candidates(sex, item, everything)
            wanted = {cls for cls, e in entry["classes"].items() if verdict(e) == "no arms"}
            lead = data["jackets"].get(str(first_of[signature(item, arms)]))
            if lead is not entry and lead:
                wanted |= {cls for cls, e in lead["classes"].items() if verdict(e) == "ok" and cls not in entry["classes"]}
            else:
                wanted |= {cls for cls in candidates if cls not in entry["classes"]}
            bare = "none" in entry and verdict(entry["none"]) == "no arms"
            classes = {cls: candidates[cls] for cls in wanted if cls in candidates}
            if not classes and not bare:
                continue
            fresh = measure(grid, sex, d, item, arms, classes, order, data["colours"], bare=bare)
            entry["classes"].update(fresh["classes"])
            if "none" in fresh:
                entry["none"] = fresh["none"]
            save(sex_name, data)
            now = sum(1 for cls in classes if verdict(entry["classes"][cls]) == "ok")
            print(f"[{count}/{len(measured)} {time.time() - started:5.0f}s] d{d} {entry['name'][:28]:28} "
                  f"{now}/{len(classes)} rechecked classes fit now, nothing-under: {verdict(entry['none']) if 'none' in entry else '-'}", flush=True)
    finally:
        grid.close()


def prefer(sex_name: str) -> None:
    """Go through the measured pairs: where Rockstar's rules give other arms than the ones picked
    (or none were found), photograph the pair with theirs and take them if they leave no gap and
    no hollow either. The earlier pick is kept in the entry as "measured". Pairs whose under-layer
    doesn't show ("hidden") had no arms tried at all: they get theirs, or the jacket's own."""
    sex = Sex(sex_name)
    data = load(sex_name)
    none = UNDER_NONE[sex_name]
    wanted = []      # (jacket drawable, texture, class or "", under-layer, arms)
    for d, entry in sorted(data["jackets"].items(), key=lambda kv: int(kv[0])):
        item = next(i for i in sex.slots["c11"] if i.drawable == int(d))
        rows = list(entry["classes"].items()) + ([("", entry["none"])] if "none" in entry else [])
        for cls, e in rows:
            if verdict(e) not in ("ok", "no arms", "hidden"):
                continue
            under = tuple(e["under"]) if e.get("under") else (none, 0)
            arms = theirs(sex, (item.drawable, item.texture), under)
            if arms is None and verdict(e) == "hidden" and e["pick"] is None:
                arms = entry.get("arms")
            if arms is not None and arms != e["pick"] and not e["arms"].get(str(arms), {}).get("ok") is False:
                wanted.append((int(d), item.texture, cls, under, arms))
    print(f"{len(wanted)} pairs where their rules name other arms")
    if not wanted:
        return
    grid = holes.Grid(sex_name)
    taken = 0
    try:
        for start in range(0, len(wanted), holes.COLS):
            chunk = wanted[start:start + holes.COLS]
            shot = grid.photo([[("c", 11, d, t), ("c", 8, *under), ("c", 3, arms, 0)] + holes.BELOW[sex_name]
                               for d, t, _, under, arms in chunk])
            for col, (d, _, cls, _, arms) in enumerate(chunk):
                gap, hollow = grid.scores(shot, col)
                entry = data["jackets"][str(d)]
                e = entry["classes"][cls] if cls else entry["none"]
                ok = grid.passes(gap, hollow)
                e["arms"][str(arms)] = {"gap": gap, "hollow": hollow, "ok": ok}
                if ok:
                    e.setdefault("measured", e["pick"])
                    e["pick"] = arms
                    taken += 1
            if (start // holes.COLS) % 25 == 0:
                save(sex_name, data)
                print(f"  {min(start + holes.COLS, len(wanted))}/{len(wanted)}", flush=True)
    finally:
        save(sex_name, data)
        grid.close()
    print(f"their arms passed and were taken for {taken} of {len(wanted)} pairs")


VERIFY_VERSION = 2    # bump when holes.py pokes() changes what it measures
ONE_COLOUR = "one colour"   # in "poked": the pair was told by contrast with the jacket, not by a colour swap


def verify(sex_name: str) -> None:
    """Second check of what the menu really puts together (run after a build; resumable): every
    sold jacket over every under-layer drawable the menu would wear under it, photographed in two
    colours of the under-layer, for under-layer coming through the jacket's cloth (holes.py pokes).
    A pair that fails gets "poke" and "cover" in its entry and stops counting as a fit, so build
    again afterwards, and verify again in case the menu now picks cuts that weren't looked at."""
    import layering
    sex = Sex(sex_name)
    data = load(sex_name)
    wanted = {}      # jacket d -> {under d: (jacket texture, class, arms)}
    menu = layering.menu_layers(sex_name)
    for jacket, garment, cls, under, arms in menu:
        wanted.setdefault(int(jacket[3]), {}).setdefault(under[0], (int(jacket[4]), cls, arms))
    checked = data.setdefault("poked", {})     # "jacket:under" -> {poke, cover}, or None (colours too alike)
    if data.get("verify_version") != VERIFY_VERSION:
        # What "cover" looks at changed (the collar no longer counts): pairs that only failed by it
        # are measured again.
        for key in [k for k, v in checked.items() if v and max(v["poke"]) < layering.POKE_LIMIT
                    and max(v["cover"]) >= layering.COVER_LIMIT]:
            del checked[key]
        for entry in data["jackets"].values():
            for e in entry["classes"].values():
                if "cover" in e:
                    e["cover"] = [0, 0]
        data["verify_version"] = VERIFY_VERSION
    # (None is what an under-layer with one colour got before those were checked by contrast.)
    todo = {j: {u: v for u, v in unders.items() if checked.get(f"{j}:{u}") is None} for j, unders in wanted.items()}
    todo = {j: unders for j, unders in todo.items() if unders}
    print(f"{sum(len(u) for u in wanted.values())} jacket/under-layer pairs in the menu, "
          f"{sum(len(u) for u in todo.values())} to check", flush=True)
    if not todo:
        return
    textures = {}
    for item in sex.slots["c8"]:
        if display_name(item)[0]:       # real colours only (the others draw as a black and white check)
            textures.setdefault(item.drawable, []).append(item.texture)
    order = arms_order(sex)
    grid = holes.Grid(sex_name)
    flagged, started = 0, time.time()
    try:
        swaps = data.setdefault("swaps", {})    # under-layer drawable -> its two most different colours
        need = {d: sorted(textures[d])[::max(1, len(textures[d]) // 8)][:8]
                for d in {u for unders in todo.values() for u in unders} if str(d) not in swaps and d in textures}
        if need:
            found = grid.colours(8, need)
            for d in need:
                swaps[str(d)] = list(found[d]) if d in found else None
            save(sex_name, data)
        for count, (j, unders) in enumerate(sorted(todo.items()), start=1):
            usable = sorted(unders.items())
            texture = next(iter(unders.values()))[0]
            own = {u: next((t for jj, g, c, (ud, t), a in menu if int(jj[3]) == j and ud == u), 0) for u in unders}
            results = grid.pokes((j, texture),
                                 [((u, swaps[str(u)][0]), (u, swaps[str(u)][1]), arms) if swaps.get(str(u)) else ((u, own[u]), None, arms)
                                  for u, (_, _, arms) in usable], UNDER_NONE[sex_name], order[0], save="poke")
            bad = []
            for (u, (_, cls, _)), found in zip(usable, results):
                if not swaps.get(str(u)):
                    found[ONE_COLOUR] = 1
                checked[f"{j}:{u}"] = found
                entry = data["jackets"][str(j)]["classes"].get(cls)
                if entry is not None:
                    for key in ("poke", "cover"):
                        entry[key] = [max(a, b) for a, b in zip(entry.get(key, [0, 0]), found[key])]
                if max(found["poke"]) >= layering.POKE_LIMIT or max(found["cover"]) >= layering.COVER_LIMIT:
                    bad.append((u, cls, found["poke"], found["cover"]))
            flagged += len(bad)
            save(sex_name, data)
            print(f"[{count}/{len(todo)} {time.time() - started:5.0f}s] {j} {data['jackets'][str(j)]['name'][:26]:26} "
                  f"{len(usable)} checked, {len(bad)} come through"
                  + "".join(f"; under-layer {u} ({cls}) poke {p} cover {c}" for u, cls, p, c in bad),
                  flush=True)
    finally:
        save(sex_name, data)
        grid.close()
    print(f"{flagged} pairs come through their jacket; marked-up crops in audit/holes/poke_*")


def show(sex_name: str, drawable: str) -> None:
    entry = load(sex_name)["jackets"].get(drawable)
    if not entry:
        raise SystemExit("not measured")
    print(entry["name"], "| signature", entry["signature"], "| data arms", entry["arms"])
    rows = list(entry["classes"].items()) + ([("(nothing)", entry["none"])] if "none" in entry else [])
    for cls, e in rows:
        tried = " ".join(f"{a}:{'ok' if s['ok'] else 'x'}" for a, s in e["arms"].items())
        print(f"  {verdict(e):8} {cls:52} under {e.get('under')} clip {e['clip']} bare {e['bare']} "
              f"visible {e['visible']} pick {e['pick']}  [{tried}]")


def summary(sex_name: str) -> None:
    data = load(sex_name)
    per_class = defaultdict(int)
    for d, entry in sorted(data["jackets"].items(), key=lambda kv: int(kv[0])):
        good = {cls: e["pick"] for cls, e in entry["classes"].items() if verdict(e) == "ok"}
        for cls in good:
            per_class[cls] += 1
        none = entry.get("none")
        print(f"d{d:>4} {entry['name'][:30]:30} fits {len(good):2}  nothing-under: {verdict(none) + ' arms ' + str(none['pick']) if none else '-':14} "
              + ", ".join(f"{cls}>{a}" for cls, a in sorted(good.items()))[:150])
    print()
    for cls, n in sorted(per_class.items(), key=lambda kv: -kv[1]):
        print(f"{n:4} jackets take {cls}")


SHAPE_ZONES = ("neck", "chest", "belly", "shoulder", "upper_arm", "forearm")
SHAPE_APART = 0.12    # two under-layers whose cover of some body zone differs by more than this aren't one shape


def shapes(sex_name: str) -> None:
    """Photograph every under-layer of the classes that have several, each on its own, and group the
    members of a class by which parts of the body they cover. Writes under_shapes_<sex>.json:
    {drawable: group} for the members that aren't shaped like the first of their class."""
    import numpy as np
    sex = Sex(sex_name)
    groups = defaultdict(list)
    for under in layering.unders(sex, split=False).values():
        if (under.owners or under.names) and not (under.tags & layering.UNDER_BLOCKED):
            groups[under.cls].append(under)
    cells = []
    for cls, members in sorted(groups.items()):
        if len(members) > 1:
            for under in members:
                cells.extend((cls, under.drawable, t) for t in (sorted(set(under.owners) | set(under.names))[:3] or [0]))
    cover = defaultdict(dict)    # {(class, drawable): {zone: most of it any colour covered}}
    grid = holes.Grid(sex_name)
    try:
        bare_top = [p for p in holes.NUDE[sex.sex] if p[1] not in (4, 6, 8)] + holes.BELOW[sex.sex]
        for start in range(0, len(cells), holes.COLS):
            chunk = cells[start:start + holes.COLS]
            shot = grid.photo([bare_top + [("c", 8, d, t)] for _, d, t in chunk])
            for col, (cls, d, t) in enumerate(chunk):
                box, body = grid.cells[0][col]
                cloth = holes.blobs(holes.changed(shot[box], grid.no_jacket[box]))
                height, width = body.shape
                torso = np.zeros_like(body)
                torso[:, int(0.36 * width):int(0.64 * width)] = True
                seen = cover[(cls, d)]
                for zone in SHAPE_ZONES:
                    lo, hi, where = holes.ZONES[zone]
                    area = body.copy()
                    area[:int(lo * height), :] = False
                    area[int(hi * height):, :] = False
                    area &= torso if where == "torso" else ~torso
                    total = int(area.sum())
                    seen[zone] = max(seen.get(zone, 0.0), round(float((cloth & area).sum()) / total, 2) if total else 0.0)
    finally:
        grid.close()

    apart = {}
    for cls, members in sorted(groups.items()):
        if len(members) < 2:
            continue
        leads = []    # one member per shape found in this class; the first is the class itself
        for under in members:
            mine = cover[(cls, under.drawable)]
            match = next((n for n, lead in enumerate(leads)
                          if max(abs(mine[z] - cover[(cls, lead)][z]) for z in SHAPE_ZONES) <= SHAPE_APART), None)
            if match is None:
                leads.append(under.drawable)
                match = len(leads) - 1
            if match:
                apart[str(under.drawable)] = match
            print(f"{cls[:44]:44} d{under.drawable:<4} shape {match}  " + " ".join(f"{z} {mine[z]:.2f}" for z in SHAPE_ZONES))
    layering.shapes_file(sex_name).write_text(json.dumps(apart, indent=1, sort_keys=True), encoding="utf-8")
    print(f"{len(apart)} under-layers aren't shaped like the first of their class (written to {layering.shapes_file(sex_name).name})")


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    cmd, sex_name = sys.argv[1], sys.argv[2]
    if cmd == "run":
        run(sex_name, [int(x) for x in sys.argv[3:]])
    elif cmd == "recheck":
        recheck(sex_name)
    elif cmd == "show":
        show(sex_name, sys.argv[3])
    elif cmd == "summary":
        summary(sex_name)
    elif cmd == "classes":
        shapes(sex_name)
    elif cmd == "prefer":
        prefer(sex_name)
    elif cmd == "verify":
        verify(sex_name)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
