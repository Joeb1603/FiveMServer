"""Native calls of ours whose last arguments FiveM's own wrapper leaves out (a client must be connected).

    python tools/fivem/dropped.py natives.json [resource ...]

natives.json is alloc8or's native database (github.com/alloc8or/gta5-nativedb-data). For every native our Lua calls by
name this compares how many parameters the wrapper in the running client takes with how many the game takes. The game reads
0 for one that is left out: harmless when that is what we want, wrong when it isn't (a walk's warp time of -1 became
"put there at once", an effect's colour black, 2026-12-24). Call those by hash with Citizen.InvokeNative.
"""
import json
import re
import sys
from pathlib import Path

from devexec import devexec
from rcon import ROOT

CUSTOM = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]"
CALL = re.compile(r"(?<![\w.:])([A-Z][A-Za-z0-9]+)\s*\(")
ASK = ("local o={} for _,n in ipairs({%s}) do local f=_G[n] if type(f)=='function' then local i=debug.getinfo(f,'u') "
       "o[n]=i.isvararg and -1 or i.nparams else o[n]=-2 end end return json.encode(o)")


def camel(name):
    return "".join(w[:1].upper() + w[1:].lower() for w in name.lstrip("_").split("_"))


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    natives = {}
    for space in json.loads(Path(sys.argv[1]).read_text(encoding="utf8")).values():
        for h, x in space.items():
            for name in [x["name"], *x.get("old_names", [])]:
                natives.setdefault(camel(name), (h, x["params"]))
    used = {}
    for r in sys.argv[2:] or [p.name for p in CUSTOM.iterdir() if p.is_dir()]:
        for f in (CUSTOM / r).rglob("*.lua"):
            for n in CALL.findall(f.read_text(encoding="utf8")):
                if n in natives:
                    used.setdefault(n, set()).add(f"{r}/{f.name}")
    names = sorted(used)
    for k in range(0, len(names), 150):
        part = names[k:k + 150]
        has = json.loads(devexec(ASK % ",".join(f"'{n}'" for n in part))["values"][0])
        for n in part:
            h, params = natives[n]
            takes = [p for p in params if not p["type"].endswith("*") or p["type"] == "const char*"]
            if has[n] == -2:
                print(f"{n}: not there by name ({h}): {', '.join(sorted(used[n]))}")
            elif has[n] != -1 and has[n] < len(takes):
                left = ", ".join(f"{p['type']} {p['name']}" for p in takes[has[n]:])
                print(f"{n} ({h}) leaves out {left}: {', '.join(sorted(used[n]))}")


if __name__ == "__main__":
    main()
