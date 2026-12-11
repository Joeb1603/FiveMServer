"""Is the game back to normal? (2026-12-11, Joe: the taxi left its camera on after a change of destination.)

Every feature borrows parts of the game (a script camera, the player's control, freezing or hiding the player, the
HUD and radar, fades) and must hand them back. `snapshot()` reads all of them (snippets/normal_state.lua);
`changed(before, after)` lists what is not as it was. Take one before an interaction and compare once it is over:

    import normal
    base = normal.snapshot()
    ... the interaction ...
    print(normal.changed(base, normal.snapshot(), allow={"inVehicle", "seat"}))

    python tools/playtest/normal.py            prints the state now
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/clothing")]
import live  # noqa: E402

SNIP = (Path(__file__).with_name("snippets") / "normal_state.lua").read_text(encoding="utf-8")

# Fields that change on their own and are only compared when asked for.
VOLATILE = {"wanted", "ragdoll"}


def snapshot():
    return live.lua(SNIP, timeout=15.0)


def changed(before, after, allow=()):
    """[(field, before, after)] for every field that isn't as it was, but those in `allow` and VOLATILE."""
    skip = set(allow) | VOLATILE
    return [(k, before.get(k), after.get(k)) for k in sorted(set(before) | set(after))
            if k not in skip and before.get(k) != after.get(k)]


if __name__ == "__main__":
    print(json.dumps(snapshot(), indent=1))
