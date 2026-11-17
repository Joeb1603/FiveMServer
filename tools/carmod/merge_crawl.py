"""Keep the crawl of the cars walked before, add only the new cars from a fresh crawl.

    python tools/carmod/merge_crawl.py <git revision> [--shop SUPERMOD]

A fresh `crawl.py all` walks every car again, and pages shared between cars carry a few values of whichever car
walked them first (the pearlescent of a paint row, the wheel type of a stock-wheels row: see "Pages are shared
between cars" in CLAUDE.md). Which car is first depends on the workers, so old cars' rows come out slightly
different on every full crawl. After a game-build change (2026-11-17, 3258 -> 3889) the old cars' menus are kept as
they were tested: this takes rs_menus(.bennys).json.gz at <git revision> and adds the cars it doesn't have, with
the pages they reach, from the file on disk (the fresh crawl), then writes the result back to disk.
Page ids are hashes of their content: an id in both with different content is reported and the old one kept.
"""
import gzip
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def reach(pages: dict, root: str) -> set:
    seen, stack = set(), [root]
    while stack:
        pid = stack.pop()
        if pid in seen or pid not in pages:
            continue
        seen.add(pid)
        rows = pages[pid].get("rows", {})
        for row in (rows.values() if isinstance(rows, dict) else rows):
            if row.get("opens"):
                stack.append(row["opens"])
    return seen


def main() -> None:
    rev = sys.argv[1]
    name = "rs_menus_bennys.json.gz" if "SUPERMOD" in sys.argv else "rs_menus.json.gz"
    path = HERE / name
    old = json.loads(gzip.decompress(subprocess.run(["git", "show", f"{rev}:tools/carmod/{name}"], cwd=ROOT,
                                                    capture_output=True, check=True).stdout))
    new = json.loads(gzip.decompress(path.read_bytes()))
    added, pages_added, clashes = [], 0, 0
    for model, car in new["cars"].items():
        if model in old["cars"]:
            continue
        old["cars"][model] = car
        added.append(model)
        if car.get("root"):
            for pid in reach(new["pages"], car["root"]):
                if pid not in old["pages"]:
                    old["pages"][pid] = new["pages"][pid]
                    pages_added += 1
                elif old["pages"][pid] != new["pages"][pid]:
                    clashes += 1
    with gzip.open(path, "wt", encoding="utf-8", compresslevel=9) as f:
        json.dump(old, f, sort_keys=True, separators=(",", ":"))
    print(f"{name}: kept {len(old['cars']) - len(added)} cars from {rev}, added {len(added)} cars and "
          f"{pages_added} pages; {clashes} page ids with other content (old kept)")


if __name__ == "__main__":
    main()
