"""Lint our Lua with luacheck (tools/bin/luacheck.exe, config .luacheckrc).

    python tools/fivem/lint.py                         # [custom] resources + snippets
    python tools/fivem/lint.py path/to/file.lua ...    # specific files/dirs (e.g. an edited Qbox file)

CfxLua allows compound assignment (a += b), which stock luacheck rejects as a syntax error.
This copies the files to a temp dir, rewrites `x op= y` to `x = x op y` on the same line
(so line numbers stay correct), runs luacheck there and maps paths back.
"""
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from rcon import ROOT

LUACHECK = ROOT / "tools" / "bin" / "luacheck.exe"
DEFAULT = [ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]", ROOT / "tools" / "fivem" / "snippets"]
SKIP = ("CharacterCreator",)
# `x += 1` anywhere on a line (also `if c then n += 1 end`). Only the target is repeated; precedence of the
# right-hand side doesn't matter to luacheck.
COMPOUND = re.compile(r"([\w.\[\]'\"]+)\s*(\.\.|[-+*/%^])=(?!=)")


def lua_files(paths):
    for p in paths:
        p = Path(p).resolve()
        if p.is_file():
            yield p
        else:
            for f in sorted(p.rglob("*.lua")):
                if not any(s in f.parts for s in SKIP):
                    yield f


# Lua refuses a file with more than 200 local names at its top level, which luacheck doesn't say: the client then has
# no such script at all (found 2026-12-24, client/bots.lua: the bots stood still for a whole run).
MAX_LOCALS, WARN_LOCALS = 200, 195
LOCAL = re.compile(r"local (function )?([^=]+)")


def top_locals(lines) -> int:
    n = 0
    for l in lines:
        m = LOCAL.match(l)
        if m:
            n += 1 if m.group(1) else len(m.group(2).split("--")[0].split(","))
    return n


def main() -> None:
    if not LUACHECK.exists():
        sys.exit(f"{LUACHECK} missing: download luacheck.exe from github.com/lunarmodules/luacheck/releases")
    files = list(lua_files(sys.argv[1:] or DEFAULT))
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        mapping = {}
        crowded = []
        for f in files:
            try:
                rel = f.relative_to(ROOT)
                dest = tmp / rel
            except ValueError:  # file outside the repo
                rel = f
                dest = tmp / "_external" / f.name
            dest.parent.mkdir(parents=True, exist_ok=True)
            lines = f.read_text(encoding="utf-8", errors="replace").split("\n")
            n = top_locals(lines)
            if n > WARN_LOCALS:
                crowded.append(f"{rel}: {n} local names at the top level (Lua allows {MAX_LOCALS}): move some to another file")
            lines = [COMPOUND.sub(r"\1 = \1 \2", l) for l in lines]
            dest.write_text("\n".join(lines), encoding="utf-8")
            # Relative to the temp dir (luacheck runs there): absolute paths made the command line too long
            # for Windows (WinError 206) once there were enough files.
            mapping[str(dest.relative_to(tmp))] = str(rel)
        shutil.copy(ROOT / ".luacheckrc", tmp / ".luacheckrc")
        proc = subprocess.run(
            [str(LUACHECK), "--config", str(tmp / ".luacheckrc"), "--no-color", *mapping.keys()],
            cwd=tmp, capture_output=True, text=True,
        )
        out = proc.stdout + proc.stderr
        for tmp_path, rel in sorted(mapping.items(), key=lambda kv: -len(kv[0])):
            out = out.replace(tmp_path, rel)
        print(out.rstrip())
        for line in crowded:
            print(line)
        sys.exit(proc.returncode or bool(crowded))


if __name__ == "__main__":
    main()
