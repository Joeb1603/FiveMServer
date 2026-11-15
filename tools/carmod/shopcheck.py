"""Drive a car into every car mod shop and photograph it on the lift with the menu open, then drive out.

    python tools/carmod/shopcheck.py [shop ids] [--model sultan]

Screenshots go to tools/carmod/audit/shops/ (gitignored). Prints what each visit reported.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402
import menu  # noqa: E402

OUT = HERE / "audit" / "shops"


def main() -> None:
    args = sys.argv[1:]
    model = "sultan"
    if "--model" in args:
        at = args.index("--model")
        model = args[at + 1]
        del args[at:at + 2]
    ids = [int(a) for a in args] or [1, 2, 3, 4, 5]
    OUT.mkdir(parents=True, exist_ok=True)
    for shop in ids:
        spawned = json.loads(menu.run("car", [str(shop), model, f"PDSHOP{shop:02d}"]))
        state = json.loads(menu.run("enter", [str(shop)]))
        opened = (state.get("menu") or {}).get("open")
        path = OUT / f"shop{shop}_{model}.jpg"
        live.screenshot().save(path, quality=90)
        raw = (state.get("menu") or {}).get("rows") or []
        if isinstance(raw, dict):              # a Lua array comes back keyed "1", "2"...
            raw = [raw[k] for k in sorted(raw, key=int)]
        rows = [r.get("text") for r in raw]
        print(f"shop {shop}: in car {spawned.get('inside')}, menu open {opened}, rows {len(rows)}: {', '.join(rows[:6])}...")
        print(f"   {path}")
        if not opened:
            print("   notice:", (state.get("session") or {}).get("notice"))
        menu.run("leave", [])


if __name__ == "__main__":
    main()
