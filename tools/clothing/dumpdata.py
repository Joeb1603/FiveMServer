"""Loads the raw clothing dump (tools/clothing/raw/*.json.gz, produced by `pd_clothing_dev dump`
and copied here by collect.py) into plain Python objects.
"""
import gzip
import json
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RAW = ROOT / "tools" / "clothing" / "raw"
DEV_OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_clothing" / "dev_out"

SEXES = ("m", "f")
# Slot key -> what GTA calls it. "c" = ped component, "p" = prop.
SLOTS = {
    "c1": "Masks", "c3": "Torso (arms)", "c4": "Legs", "c5": "Bags", "c6": "Shoes", "c7": "Neck",
    "c8": "Under-layer", "c9": "Armour", "c10": "Decals", "c11": "Tops",
    "p0": "Hats", "p1": "Glasses", "p2": "Ears", "p6": "Watches", "p7": "Bracelets",
}
HASH_OF_ZERO = 0x6E3C5C6B  # joaat("0"): in a forced/variant link it means "use the value as a drawable"


@dataclass
class Item:
    sex: str
    slot: str          # "c11", "p0", ...
    drawable: int
    texture: int
    hash: int = 0      # 0 for base-game items (no shop data)
    label: str = ""
    name: str = ""
    cost: int = 0
    locate: int = 0
    lock: int = 0
    forced: list = field(default_factory=list)         # [(hash, value, component slot)]
    variants: list = field(default_factory=list)
    forced_props: list = field(default_factory=list)
    variant_props: list = field(default_factory=list)
    tags: frozenset = frozenset()
    collection: str = ""
    local_index: int = -1
    base: list = field(default_factory=list)            # [(label, name)] candidates for base-game items

    @property
    def is_base(self) -> bool:
        return self.hash == 0


def _read(name: str):
    path = RAW / f"{name}.json.gz"
    with gzip.open(path, "rt", encoding="utf-8") as f:
        return json.load(f)


def load_meta() -> dict:
    return _read("dump_meta")


def load_outfits(sex: str) -> list:
    return _read(f"dump_{sex}_outfits")["outfits"]


def known_tags():
    """rules.SELL_ONLY_BUILD: the tag names that build's dump asked about (items_<build>.json), else None. A
    newer dump asks about more names; an old garment showing one of them would be judged by rules that were never
    run with it (and left out as "a tag the rules don't understand"), so while only the old build's garments are
    sold, they are read as that build's dump saw them."""
    from rules import SELL_ONLY_BUILD
    if SELL_ONLY_BUILD is None:
        return None
    path = ROOT / "tools" / "clothing" / f"items_{SELL_ONLY_BUILD}.json"
    return set(json.loads(path.read_text(encoding="utf-8"))["tags"]) if path.exists() else None


def load_slot(sex: str, slot: str, tag_names=None) -> list:
    """Every item (drawable x colour) of one slot, in drawable/texture order."""
    tag_names = tag_names or load_meta()["tags"]
    keep = known_tags()
    data = _read(f"dump_{sex}_{slot}")
    out = []
    for row in data["drawables"]:
        for tex in row["tx"]:
            out.append(Item(
                sex=sex, slot=slot, drawable=row["d"], texture=tex["t"],
                hash=tex.get("h", 0), label=tex.get("l") or "", name=tex.get("n") or "",
                cost=tex.get("c", 0), locate=tex.get("loc", 0), lock=tex.get("lk", 0),
                forced=[tuple(x) for x in tex.get("fc") or []],
                variants=[tuple(x) for x in tex.get("vc") or []],
                forced_props=[tuple(x) for x in tex.get("fp") or []],
                variant_props=[tuple(x) for x in tex.get("vp") or []],
                tags=frozenset(n for n in (tag_names[i - 1] for i in tex.get("tg") or [])  # Lua indexes from 1
                               if keep is None or n in keep),
                collection=row.get("col") or "", local_index=row.get("li", -1),
                base=[tuple(x) for x in tex.get("base") or []],
            ))
    return out


def load_all(sex: str) -> dict:
    """{slot: [Item, ...]} for one sex."""
    tags = load_meta()["tags"]
    return {slot: load_slot(sex, slot, tags) for slot in SLOTS}
