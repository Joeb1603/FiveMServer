"""Checks the clothing menu's rules against Rockstar's own shop code, choice by choice.

    python tools/clothing/equipcheck.py m [cases] [--workers N] [--seed S]

Walks through outfits at random: from a starter outfit, one menu choice after another (any item the
menu sells, or one of its "none" rows), each put on by Rockstar's shop try-on (equip.py, their code
run by the interpreter) and, from the same outfit, by our menu's Look (src/ClothingShop, built into
lookcheck/LookCheck.exe). The walk goes on from Rockstar's result, so every outfit is one their shop
can reach. The player owns the starter clothes plus a random share of the rest, the same for both.

Every difference is counted by kind (what was chosen, which slots came out differently, or that
ours refused) and a few examples of each are kept: printed, and written to
tools/clothing/audit/equipcheck_<sex>.json (gitignored).

Build LookCheck first: dotnet msbuild tools/clothing/lookcheck/LookCheck.csproj -p:Configuration=Release
"""
import json
import multiprocessing
import random
import subprocess
import sys
import time
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
RESOURCE = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_clothing"
EXE = HERE / "lookcheck" / "bin" / "Release" / "LookCheck.exe"
# What the menu's Look keeps track of; the other slots (head, hair, bags, armour) aren't compared.
COMPARED = ["c1", "c3", "c4", "c6", "c7", "c8", "c10", "c11", "p0", "p1", "p2", "p6", "p7"]
STEPS = 12          # choices per walk before starting again from a starter outfit
EXAMPLES = 6


def catalogue(sex: str) -> list:
    """The menu's items: [(slot, drawable, texture, flags)]."""
    rows = []
    for line in (RESOURCE / "data" / f"catalog_{sex}.tsv").read_text(encoding="utf-8").splitlines():
        if line.startswith("#"):
            continue
        f = line.split("\t")
        rows.append((("p" if f[1] == "p" else "c") + f[2], int(f[3]), int(f[4]), int(f[11])))
    return rows


def text(outfit: dict) -> str:
    return " ".join(f"{k}={v[0]}:{v[1]}" for k, v in sorted(outfit.items(), key=lambda kv: (kv[0][0], int(kv[0][1:]))))


def parse(line: str) -> dict:
    out = {}
    for word in line.split():
        k, _, v = word.partition("=")
        d, t = v.split(":")
        out[k] = (int(d), int(t))
    return out


def norm(outfit: dict, slot: str):
    part = outfit.get(slot)
    if slot[0] == "p":
        return None if part is None or part[0] < 0 else part
    return part or (0, 0)


class Ours:
    """LookCheck.exe, one request per line."""

    def __init__(self, sex: str):
        self.proc = subprocess.Popen([str(EXE)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        assert self.ask(f"load {sex} {RESOURCE}") == "ok"

    def ask(self, line: str) -> str:
        self.proc.stdin.write(line + "\n")
        self.proc.stdin.flush()
        return self.proc.stdout.readline().strip()

    def own(self, keys):
        assert self.ask("own " + (" ".join(f"{s}:{d}:{t}" for s, d, t in keys) if keys is not None else "*")) == "ok"

    def try_on(self, outfit: dict, choice: str, note=None):
        answer = self.ask(f"try {text(outfit)} | {choice} | {note_text(note)}")
        if answer.startswith("ok "):
            look, _, after = answer[3:].partition(" | ")
            self.note = None if after.strip() in ("", "-") else tuple(int(x) for x in after.split(":"))
            return parse(look), None
        if answer.startswith("lock"):
            return None, answer[5:]
        raise RuntimeError(answer)


def note_text(note) -> str:
    return "-" if note is None else f"{note[0]}:{note[1]}:{note[2]}"


def our_note(equip, last):
    """The oracle's last-item note (their type, enum value, texture) as ours: (11|8, drawable, texture)."""
    if last is None:
        return None
    kind, value, texture = last
    slot = "c11" if kind == equip.script.enums["COMP_TYPE_JBIB"] else "c8"
    part = equip.part(slot, value)
    return None if part is None else (int(slot[1:]), part[0], texture)


def rockstar_choice(equip, outfit: dict, choice: str):
    """A menu choice as their shop's menu row: (slot, part, label)."""
    if choice.startswith("none:p"):
        return choice[5:], None, "CLO_LBL_NONE"
    if choice == "none:c7":
        return "c7", (0, 0), "CLO_LBL_NONE"
    if choice == "none:c1":
        return "c1", (0, 0), "CLO_LBL_NONE"
    if choice == "noshirt":
        return "c8", (equip.under_none, 0), "CLO_LBL_NO_TOP"
    if choice == "nojacket":
        return "c11", outfit.get("c11", (0, 0)), "CLO_LBL_NO_JACKET"
    if choice == "nogloves":
        return "c3", equip.no_gloves(outfit), "CLO_LBL_NO_GLOVES"
    slot, d, t = choice.split(":")
    return slot, (int(d), int(t)), "CLO_LBL_NONE"


def styles(sex: str) -> dict:
    """Which sold item a glove or neck drawable is a version of: {("c3"|"c7", drawable): style drawable}."""
    out = {}
    for line in (RESOURCE / "data" / f"rules_{sex}.tsv").read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "glove":
            out[("c3", int(f[3]))] = int(f[1])
        elif f[0] == "nver":
            for d in f[1:]:
                out[("c7", int(d))] = int(f[1])
    return out


def row_part(equip, kind, value, styles_of):
    """A row of their menu as one of our items: (slot, (style drawable, colour)) or None."""
    slot = "p" if kind == equip.props_type else equip.type_slot.get(kind)
    if slot is None:
        return None
    if slot == "p":
        item = equip.prop_items.get(value)
        return (item.slot, (item.drawable, item.texture)) if item else None
    part = equip.part(slot, value)
    if part is None:
        return None
    return slot, (styles_of.get((slot, part[0]), part[0]), part[1])


def menu_index(sex: str, equip, styles_of) -> dict:
    """Which of their submenus lists each of our items, from every builder run over a few outfits:
    {(slot, drawable, colour): [menus]} (gloves and neck items by their style). Cached in audit/."""
    cache = HERE / "audit" / f"equipmenus_{sex}.json"
    if cache.exists():
        index = {tuple(json.loads(k)): v for k, v in json.loads(cache.read_text(encoding="utf-8")).items()}
        write_listed(sex, index)
        return index
    items = catalogue(sex)
    starters = [(s, d, t) for s, d, t, f in items if f & 1]
    contexts, outfit, last = [], {}, None
    own = lambda key: True
    for slot in ("c11", "c4", "c6"):
        pick = next(p for p in starters if p[0] == slot)
        outfit, last = equip.step(outfit, slot, (pick[1], pick[2]), "CLO_LBL_NONE", own, last)
    contexts.append(outfit)
    # Every starter top, and each with every under-layer garment sold on its own (a dress shirt under
    # the suit jacket: ties and dress shirts only show with one), and with something in every
    # accessory slot.
    unders = [(s, d, t) for s, d, t, f in items if s == "c8"][:12]
    for pick in [p for p in starters if p[0] == "c11"]:
        top = equip.step(contexts[0], "c11", (pick[1], pick[2]), "CLO_LBL_NONE", own, last)[0]
        contexts.append(top)
        for under in unders:
            contexts.append(equip.step(top, "c8", (under[1], under[2]), "CLO_LBL_NONE", own, last)[0])
    dressed = contexts[0]
    for slot in ("p0", "p1", "p2", "p6", "p7", "c7", "c3", "c1"):
        pick = next(((s, d, t) for s, d, t, f in items if s == slot), None)
        if pick:
            dressed = equip.step(dressed, slot, (pick[1], pick[2]), "CLO_LBL_NONE", own, last)[0]
    contexts.append(dressed)
    contexts = [dict(c) for c in {tuple(sorted(c.items())) for c in contexts}]
    index = defaultdict(set)
    import multiprocessing
    with multiprocessing.Pool(max(1, multiprocessing.cpu_count() - 1)) as pool:
        for found in pool.imap_unordered(_index_context, [(sex, c) for c in contexts]):
            for key, menu in found:
                index[tuple(key)].add(menu)
    cache.parent.mkdir(exist_ok=True)
    cache.write_text(json.dumps({json.dumps(list(k)): sorted(v) for k, v in index.items()}), encoding="utf-8")
    write_listed(sex, index)
    return {k: sorted(v) for k, v in index.items()}


# Slots whose menus list the same items whatever is worn (greyed out or not): there, a base-game item
# their menus never list isn't sold (their data moved it to DLC: the DLC copy is listed instead).
LISTED_SLOTS = ("c6", "p0", "p1", "p2", "p6", "p7")


def write_listed(sex: str, index: dict) -> None:
    """listed_<sex>.json (committed, read by build_catalog.py): our items in LISTED_SLOTS that some
    menu of theirs lists."""
    listed = sorted([s, d, t] for s, d, t in index if s in LISTED_SLOTS)
    (HERE / f"listed_{sex}.json").write_text(json.dumps({"slots": list(LISTED_SLOTS), "listed": listed}), encoding="utf-8")


# Our "none" rows and the label of the row their menus have for each.
NONE_LABELS = {"none:p0": ("CLO_LBL_NO_HAT", "CLO_LBL_NO_HELMET"), "none:p1": ("CLO_LBL_NO_GLASSES",),
               "none:p2": ("CLO_LBL_NO_EARRINGS",), "none:p6": ("CLO_LBL_NO_WATCH",),
               "none:p7": ("CLO_LBL_NO_BANGLES", "CLO_LBL_NO_ACCESSORY", "CLO_LBL_NO_CUFFS"),
               "none:c7": ("CLO_LBL_NO_CHAIN", "CLO_LBL_NO_TIE", "CLO_LBL_NO_SCARF", "CLO_LBL_NO_NECKLACE"),
               "none:c1": ("CLO_LBL_NO_MASK",),
               "nojacket": ("CLO_LBL_NO_JACKET",), "noshirt": ("CLO_LBL_NO_TOP",), "nogloves": ("CLO_LBL_NO_GLOVES",)}


def none_menus(sex: str, equip) -> dict:
    """Which of their submenus have a row with each "none" label: {label value: [menus]}. Every menu
    a builder fills, asked once with a jacket on (most "none" rows only show with something to take
    off). Cached in audit/."""
    cache = HERE / "audit" / f"equipnone_{sex}.json"
    if cache.exists():
        return {int(k): v for k, v in json.loads(cache.read_text(encoding="utf-8")).items()}
    items = catalogue(sex)
    starters = [(s, d, t) for s, d, t, f in items if f & 1]
    own = lambda key: True
    outfit, last = {}, None
    for slot in ("c11", "c4", "c6"):
        pick = [p for p in starters if p[0] == slot][-1]
        outfit, last = equip.step(outfit, slot, (pick[1], pick[2]), "CLO_LBL_NONE", own, last)
    # Something in every accessory slot, so each "none" row has a reason to be there.
    for slot in ("p0", "p1", "p2", "p6", "p7", "c7", "c3", "c1"):
        pick = next(((s, d, t) for s, d, t, f in items if s == slot), None)
        if pick:
            outfit, last = equip.step(outfit, slot, (pick[1], pick[2]), "CLO_LBL_NONE", own, last)
    found = defaultdict(set)
    for menu in equip.menus():
        for kind, value, label, enabled in equip.offered(outfit, menu):
            if label:
                found[label].add(menu)
    cache.parent.mkdir(exist_ok=True)
    cache.write_text(json.dumps({str(k): sorted(v) for k, v in found.items()}), encoding="utf-8")
    return {k: sorted(v) for k, v in found.items()}


def their_none(equip, outfit, choice, menus_of):
    """Their menu's row for one of our "none" rows with this outfit on: (their part or None, enabled,
    label name), or None when no submenu has it now."""
    best = None
    for name in NONE_LABELS[choice]:
        label = equip.script.enums[name]
        for menu in menus_of.get(label, []):
            for kind, value, lab, enabled in equip.offered(outfit, menu):
                if lab == label:
                    slot = "p" if kind == equip.props_type else equip.type_slot.get(kind)
                    part = None if slot in (None, "p") else equip.part(slot, value)
                    if enabled:
                        return part, True, name
                    best = (part, False, name)
    return best


_INDEX_EQUIP = {}


def _index_context(job):
    """One outfit for menu_index: [(item key, menu)] for every row of every submenu."""
    sex, context = job
    sys.path.insert(0, str(HERE))
    from equip import Equip
    equip = _INDEX_EQUIP.get(sex) or _INDEX_EQUIP.setdefault(sex, Equip(sex))
    styles_of = styles(sex)
    found = []
    for menu in equip.menus():
        for kind, value, label, enabled in equip.offered(context, menu):
            row = row_part(equip, kind, value, styles_of)
            if row:
                found.append(((row[0], *row[1]), menu))
    return found


def their_row(equip, outfit, slot, part, index, styles_of):
    """Their menu's row for one of our items with this outfit on: (their part, enabled), or None when
    no submenu lists it. "unchecked" for items their menu can't be asked about here (printed T-shirts
    whose print is a tattoo preset)."""
    item = equip.at.get((slot, *part))
    if item is not None and "MULTI_DECAL" in item.tags:
        return "unchecked"
    menus = set(index.get((slot, *part), []))
    if item is not None and item.locate:
        if not menus and not equip.builder_for(item.locate):
            return "newer"      # a menu their 2022 source doesn't know: it can't say
        menus.add(item.locate)
    best = None
    for menu in sorted(menus):
        for kind, value, label, enabled in equip.offered(outfit, menu):
            found = row_part(equip, kind, value, styles_of)
            if found == (slot, part):
                their = equip.part(found[0], value) if found[0][0] == "c" else part
                if enabled:
                    return their, True
                best = (their, False)
    return best


def worker(job):
    sex, seed, cases = job
    sys.path.insert(0, str(HERE))
    from equip import Equip
    rng = random.Random(seed)
    equip = Equip(sex)
    ours = Ours(sex)
    items = catalogue(sex)
    styles_of = styles(sex)
    index = menu_index(sex, equip, styles_of)
    menus_of = none_menus(sex, equip)
    by_slot = defaultdict(list)
    for slot, d, t, flags in items:
        by_slot[slot].append((d, t, flags))
    starters = [(s, d, t) for s, d, t, f in items if f & 1]
    nones = ["none:p0", "none:p1", "none:p2", "none:p6", "none:p7", "none:c7", "none:c1", "nojacket", "nogloves"]
    kinds = sorted(by_slot) + nones + (["noshirt"] if sex == "m" else [])
    counts, examples, done, errors = Counter(), defaultdict(list), 0, Counter()
    # Jackets our photos found clean over a bare chest ("bare" rows): "No Top" is ours only there.
    bare_tops = {int(f[1]) for f in (line.split("\t") for line in
                 (RESOURCE / "data" / f"rules_{sex}.tsv").read_text(encoding="utf-8").splitlines()) if f[0] == "bare"}

    def note(key, example):
        counts[key] += 1
        if len(examples[key]) < EXAMPLES:
            examples[key].append(example)

    while done < cases:
        share = rng.choice((0.0, 0.05, 0.2, 0.5))
        owned = set(starters) | {(s, d, t) for s, d, t, f in items if rng.random() < share}
        ours.own(owned)
        own = lambda key: tuple(key) in owned
        outfit, last = {}, None
        for slot in ("c11", "c4", "c6"):
            pick = rng.choice([p for p in starters if p[0] == slot])
            outfit, last = equip.step(outfit, pick[0], (pick[1], pick[2]), "CLO_LBL_NONE", own, last)
        for _ in range(STEPS):
            if done >= cases:
                break
            kind = rng.choice(kinds)
            if kind in by_slot:
                d, t, _ = rng.choice(by_slot[kind])
                choice = f"{kind}:{d}:{t}"
            else:
                choice = kind
            group = kind
            try:
                slot, part, label = rockstar_choice(equip, outfit, choice)
                if kind in by_slot:
                    row = their_row(equip, outfit, slot, part, index, styles_of)
                else:
                    none = their_none(equip, outfit, choice, menus_of)
                    row = None if none is None else ((part if choice.startswith("none:p") else none[0] or part), none[1])
                    if none is not None:
                        label = none[2] if not choice.startswith("none:") else label
                offered = row in ("unchecked", "newer") or (row is not None and row[1])
                theirs, new_last = None, last
                if offered:
                    if row not in ("unchecked", "newer"):
                        part = row[0]
                    theirs, new_last = equip.step(outfit, slot, part, label, own, last)
                mine, why = ours.try_on(outfit, choice, our_note(equip, last))
            except Exception as e:      # noqa: BLE001 - an interpreter gap is itself worth counting
                errors[f"{type(e).__name__}: {str(e)[:160]}"] += 1
                continue
            example = {"before": text(outfit), "choice": choice, "last": last,
                       "rockstar": text(theirs) if theirs else ("greyed out" if row else "not offered"),
                       "ours": text(mine) if mine else f"refused: {why}"}
            if not offered:
                done += 1
                note(f"{group}: theirs doesn't offer, ours does" if mine is not None else f"{group}: same", example)
                continue
            if mine is None and kind not in by_slot and all(norm(theirs, s) == norm(outfit, s) for s in COMPARED):
                continue        # a "none" row with nothing to take off: our menu doesn't show one
            done += 1
            if row == "newer":
                group = f"{kind} (newer than their source)"
            if mine is None:
                if choice == "noshirt" and norm(outfit, "c11")[0] not in bare_tops:
                    note(f"{group}: ours (deliberate): the jacket wasn't measured clean over a bare chest", example)
                else:
                    note(f"{group}: theirs offers, ours refuses", example)
            else:
                diff = [s for s in COMPARED if norm(theirs, s) != norm(mine, s)]
                if diff and set(diff) <= {"p6", "p7"} and all(norm(mine, s) is None and norm(theirs, s) is not None for s in diff):
                    note(f"{group}: ours (deliberate): the sleeves cover the wrists in our photos", example)
                elif diff == ["c3"] and choice == "noshirt":
                    note(f"{group}: ours (deliberate): the arms measured over a bare chest", example)
                else:
                    note(f"{group}: {' '.join(diff)}" if diff else f"{group}: same", example)
            outfit, last = theirs, new_last
    return counts, dict(examples), errors


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) for a in sys.argv[1:] if a.startswith("--") and "=" in a)
    if not args or args[0] not in ("m", "f"):
        print(__doc__)
        return
    sex = args[0]
    total = int(args[1]) if len(args) > 1 else 2000
    workers = int(opts.get("workers", max(1, multiprocessing.cpu_count() - 1)))
    seed = int(opts.get("seed", 1))
    per = -(-total // workers)
    started = time.time()
    sys.path.insert(0, str(HERE))
    from equip import Equip
    equip = Equip(sex)
    menu_index(sex, equip, styles(sex))        # once, before the workers share it
    none_menus(sex, equip)
    print(f"menu index ready ({time.time() - started:.0f}s)", flush=True)
    with multiprocessing.Pool(workers) as pool:
        results = pool.map(worker, [(sex, seed * 1000 + i, per) for i in range(workers)])
    counts, examples, errors = Counter(), defaultdict(list), Counter()
    for c, e, err in results:
        counts.update(c)
        errors.update(err)
        for k, v in e.items():
            examples[k].extend(v[:EXAMPLES - len(examples[k])])
    same = sum(v for k, v in counts.items() if k.endswith(": same"))
    deliberate = sum(v for k, v in counts.items() if "(deliberate)" in k)
    cases = sum(counts.values())
    print(f"{cases} choices in {time.time() - started:.0f}s: {same} the same ({100 * same / max(cases, 1):.1f}%), "
          f"{deliberate} our photo checks on purpose; the same or on purpose: {100 * (same + deliberate) / max(cases, 1):.1f}%")
    for key, n in sorted(((k, v) for k, v in counts.items() if not k.endswith(": same")), key=lambda kv: ("(deliberate)" in kv[0], -kv[1])):
        ex = examples[key][0]
        print(f"  {n:6}  {key}\n          e.g. {ex['choice']} on [{ex['before']}]\n               rockstar [{ex['rockstar']}]\n               ours     [{ex['ours']}]")
    if errors:
        print("interpreter errors:")
        for e, n in errors.most_common(10):
            print(f"  {n:6}  {e}")
    out = HERE / "audit" / f"equipcheck_{sex}.json"
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps({"counts": counts, "examples": examples, "errors": errors}, indent=1), encoding="utf-8")
    print("written", out)


if __name__ == "__main__":
    main()
