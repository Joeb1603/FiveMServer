"""M0 probes for the heists, run in the connected client through pd_devbridge.

    python tools/heist/probe.py ids          # print every candidate heist mission ID found in Rockstar's source
    python tools/heist/probe.py ugc          # try loading each one from the game's offline copies (DATAFILE_LOAD_OFFLINE_UGC)
    python tools/heist/probe.py run SNIPPET [--server] [--timeout S] [PREFIX]
                                             # run tools/fivem/snippets/SNIPPET.lua with PREFIX (Lua) in front of it

`ugc` writes tools/heist/probe_ugc.json (committed: the answer, so the plan's Data outcome table can be rebuilt).
FiveM blocks every DATAFILE_* / DATADICT_* / DATAARRAY_* native ("native is blocked", 2026-11-20), so `ugc`
can't load anything there: it's kept to record the answer.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "fivem"))
from devexec import devexec  # noqa: E402

SRC = ROOT / "stuff-for-claude" / "GTAV Source" / "script" / "dev_ng" / "multiplayer" / "include"
SNIPPET = ROOT / "tools" / "fivem" / "snippets" / "heist_ugc_probe.lua"
OUT = Path(__file__).with_name("probe_ugc.json")

# Where Rockstar's source names heist missions by content ID (file, first line, last line).
PLACES = [
    ("debug/net_activity_selector_debug.sch", 975, 990),     # the five finales
    ("debug/net_activity_selector_debug.sch", 1140, 1260),   # setups per strand (live and commented copies)
    ("public/freemode/FMMC_Cloud_loader.sch", 51515, 51570),  # GET_ROOT_CONTENT_ID_FOR_PLANNING_MISSION, with a second ID per line in its comments
    ("public/net_heists_hardcoded.sch", 1040, 1080),         # finale IDs again
]
ID = re.compile(r"(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{21,23}(?![A-Za-z0-9_-])")


def candidates() -> dict:
    """Content IDs with the text of the line each was found on (its mission name is in the code or a comment)."""
    found = {}
    for rel, a, b in PLACES:
        lines = (SRC / rel).read_text(encoding="latin-1").splitlines()
        for n in range(a - 1, min(b, len(lines))):
            line = lines[n]
            for tok in ID.findall(line):
                # IDs mix upper and lower case letters; skip identifiers like HEIST_STRAND_HASH_...
                if not (re.search(r"[a-z]", tok) and re.search(r"[A-Z]", tok)) or "_HASH_" in tok or tok.startswith(("ci_", "g_", "tl")):
                    continue
                found.setdefault(tok, f"{rel}:{n + 1}: {line.strip()[:140]}")
    return found


def main() -> None:
    cmd = sys.argv[1] if len(sys.argv) > 1 else "ids"
    ids = candidates()
    if cmd == "ids":
        for k, v in sorted(ids.items()):
            print(k, "|", v)
        print(len(ids), "IDs")
        return
    if cmd == "ugc":
        lua = "IDS = " + json.dumps(sorted(ids)).replace("[", "{").replace("]", "}") + "\n" + SNIPPET.read_text(encoding="utf-8")
        res = devexec(lua, "first", 60.0)
        if not res.get("ok"):
            sys.exit(json.dumps(res, indent=2))
        result = res.get("result")
        if isinstance(result, list):  # devexec wraps a single return value in a list
            result = result[0]
        for mid, row in result.get("missions", {}).items():
            row["where"] = ids.get(mid, "")
        OUT.write_bytes((json.dumps(result, indent=2, sort_keys=True) + "\n").encode("utf-8"))
        print(json.dumps(result.get("controls"), indent=2))
        loaded = [k for k, v in result.get("missions", {}).items() if v.get("loaded") == 1]
        print(f"{len(loaded)} of {len(result.get('missions', {}))} heist IDs loaded offline:", loaded)
        print("wrote", OUT.relative_to(ROOT))
        return
    if cmd == "run":
        args = list(sys.argv[2:])
        snippet = args.pop(0)
        target, timeout, prefix = "first", 30.0, []
        while args:
            a = args.pop(0)
            if a == "--server":
                target = "server"
            elif a == "--target":                # a player id: which client runs it (two game copies)
                target = args.pop(0)
            elif a == "--timeout":
                timeout = float(args.pop(0))
            else:
                prefix.append(a)
        lua = " ".join(prefix) + "\n" + (ROOT / "tools" / "fivem" / "snippets" / f"{snippet}.lua").read_text(encoding="utf-8")
        print(json.dumps(devexec(lua, target, timeout), indent=2))
        return
    sys.exit(__doc__)


if __name__ == "__main__":
    main()
