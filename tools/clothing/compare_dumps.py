"""Compare a new clothing dump (pd_clothing/dev_out, before collect.py) with the one committed in git
(tools/clothing/raw at HEAD), after a game-build change.

    python tools/clothing/compare_dumps.py           compare, print unchanged / changed / new per slot
    python tools/clothing/compare_dumps.py --save    also write items_<oldbuild>.json: how many drawables each
                                                     slot had in the old build and the tag names its dump asked
                                                     about (rules.SELL_ONLY_BUILD reads it)

A garment is a drawable number in the game's list for its slot, in the catalogue and in every saved look. A new
build must keep every old drawable where it was (same name hash and label per colour) and only add drawables at
the end: a moved drawable is an error. Drawables changed in place (a renamed colour, a tag Rockstar added or took
off) are listed: their measurements and Rockstar's answers were made with the old data.
"""
import gzip
import json
import subprocess
import sys
from pathlib import Path

from dumpdata import DEV_OUT, SEXES, SLOTS

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def old(name: str):
    blob = subprocess.run(["git", "show", f"HEAD:tools/clothing/raw/{name}.json.gz"], cwd=ROOT,
                          capture_output=True, check=True).stdout
    return json.loads(gzip.decompress(blob))


def new(name: str):
    return json.loads((DEV_OUT / f"{name}.json").read_text(encoding="utf-8"))


def named(drawable: dict, names: list, keep: set) -> dict:
    """A drawable with its tags as names (the dump stores places in its tag list, 1-based, and the list grows),
    only the names in `keep` (the old list): a tag the old dump never asked about can't count as a change."""
    out = dict(drawable)
    out["tx"] = []
    for tex in drawable["tx"]:
        tex = dict(tex)
        tex["tg"] = sorted(n for n in (names[i - 1] for i in tex.get("tg") or []) if n in keep)
        out["tx"].append(tex)
    return out


def identity(drawable: dict) -> list:
    """What makes a drawable the same garment: each colour's name hash and label."""
    return [(tex.get("t"), tex.get("h"), tex.get("l")) for tex in drawable["tx"]]


def main() -> None:
    save = "--save" in sys.argv
    old_meta, new_meta = old("dump_meta"), new("dump_meta")
    old_build, new_build = old_meta["build"], new_meta["build"]
    old_tags, new_tags = old_meta["tags"], new_meta["tags"]
    keep = set(old_tags)
    print(f"tag list: {len(old_tags)} names then, {len(new_tags)} now")
    print(f"old build {old_build}, new build {new_build}")
    counts, bad = {}, 0
    for sex in SEXES:
        for slot in SLOTS:
            name = f"dump_{sex}_{slot}"
            a = [named(d, old_tags, keep) for d in old(name)["drawables"]]
            b = [named(d, new_tags, keep) for d in new(name)["drawables"]]
            moved = [i for i, d in enumerate(a) if i >= len(b) or identity(d) != identity(b[i])]
            changed = [i for i, d in enumerate(a) if i not in moved and d != b[i]]
            counts.setdefault(sex, {})[slot] = len(a)
            print(f"{sex} {slot:>3}: {len(a) - len(changed) - len(moved):4d} unchanged, {len(changed):3d} changed in place, "
                  f"{len(moved):3d} moved, {max(0, len(b) - len(a)):3d} new")
            for i in moved[:5]:
                print(f"    MOVED drawable {i}: {identity(a[i])[:2]} now {identity(b[i])[:2] if i < len(b) else 'missing'}")
            for i in changed:
                diff = sorted({k for ta, tb in zip(a[i]["tx"], b[i]["tx"]) for k in set(ta) | set(tb) if ta.get(k) != tb.get(k)})
                tags = sorted({tg for ta, tb in zip(a[i]["tx"], b[i]["tx"]) for tg in set(ta.get("tg", [])) ^ set(tb.get("tg", []))})
                name = (a[i]["tx"][0].get("n") or a[i]["tx"][0].get("l") or "")
                print(f"    changed {slot} {i} {name!r}: {', '.join(diff)}" + (f" (tags {', '.join(tags)})" if tags else ""))
            bad += len(moved)
    if save:
        out = HERE / f"items_{old_build}.json"
        out.write_bytes((json.dumps({"build": old_build, "drawables": counts, "tags": old_tags}, indent=1, sort_keys=True) + "\n").encode())
        print(f"wrote {out}")
    if bad:
        sys.exit(f"{bad} old drawables moved: the catalogue's numbers no longer point at the same garments")


if __name__ == "__main__":
    main()
