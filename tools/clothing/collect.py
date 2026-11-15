"""Copy a finished clothing dump out of the pd_clothing resource into tools/clothing/raw/ (gzipped),
so the catalogue can be rebuilt without the game running.

    python tools/fivem/rcon.py "pd_clothing_dev dump"     (wait for "dump complete" in the server log)
    python tools/clothing/collect.py
"""
import gzip
import json
import sys

from dumpdata import DEV_OUT, RAW, SEXES, SLOTS


def main() -> None:
    expected = ["dump_meta"]
    for sex in SEXES:
        expected += [f"dump_{sex}_{slot}" for slot in SLOTS] + [f"dump_{sex}_outfits", f"prop_order_{sex}"]

    missing = [name for name in expected if not (DEV_OUT / f"{name}.json").exists()]
    if missing:
        sys.exit(f"dump is incomplete, missing: {', '.join(missing)}")

    RAW.mkdir(parents=True, exist_ok=True)
    total = 0
    for name in expected:
        text = (DEV_OUT / f"{name}.json").read_text(encoding="utf-8")
        json.loads(text)  # refuse to store a file that was cut off mid-transfer
        with gzip.open(RAW / f"{name}.json.gz", "wt", encoding="utf-8", compresslevel=9) as f:
            f.write(text)
        total += len(text)
    print(f"stored {len(expected)} files ({total / 1e6:.1f} MB of JSON) in {RAW}")


if __name__ == "__main__":
    main()
