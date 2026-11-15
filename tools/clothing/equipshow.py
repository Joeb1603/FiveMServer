"""Prints the examples equipcheck.py kept for one kind of difference, with the items named.

    python tools/clothing/equipshow.py m "p6: theirs doesn't offer, ours does"
    python tools/clothing/equipshow.py m            (lists the kinds)
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def main() -> None:
    sex = sys.argv[1]
    data = json.loads((HERE / "audit" / f"equipcheck_{sex}.json").read_text(encoding="utf-8"))
    if len(sys.argv) < 3:
        for key, n in sorted(data["counts"].items(), key=lambda kv: -kv[1]):
            if not key.endswith(": same"):
                print(f"{n:6}  {key}")
        return
    from build_catalog import Sex
    items = {(i.slot, i.drawable, i.texture): i for slot in Sex(sex).slots.values() for i in slot}

    def named(outfit_text):
        if not outfit_text or "=" not in outfit_text:
            return outfit_text
        words = []
        for word in outfit_text.split():
            slot, _, part = word.partition("=")
            d, t = map(int, part.split(":"))
            if (slot, d, t) == (slot, 0, 0) and slot in ("c0", "c2", "c5", "c9"):
                continue
            item = items.get((slot, d, t))
            words.append(f"{slot}={d}:{t}" + (f"({item.name[:22]})" if item and item.name else ""))
        return " ".join(words)

    for ex in data["examples"].get(sys.argv[2], []):
        print("choice  ", ex["choice"], (lambda i: f"({i.name})" if i and i.name else "")(items.get(tuple([ex["choice"].split(":")[0]] + [int(x) for x in ex["choice"].split(":")[1:]])) if ex["choice"].count(":") == 2 else None))
        print("before  ", named(ex["before"]))
        print("rockstar", named(ex["rockstar"]))
        print("ours    ", named(ex["ours"]))
        print("last    ", ex.get("last"))
        print()


if __name__ == "__main__":
    main()
