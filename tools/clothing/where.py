"""Find where something is defined in Rockstar's script source, and print just that.

    python tools/clothing/where.py GET_CARMOD_REPAIR_COST          # file:first-last line + signature
    python tools/clothing/where.py GET_CARMOD_REPAIR_COST --body   # ... and the definition itself
    python tools/clothing/where.py CARMOD_SHOP_SUPERMOD            # an enum member: which enum, where
    python tools/clothing/where.py --like "carmod.*repair"         # every definition whose name matches
    python tools/clothing/where.py --like supermod --in multiplayer --kind FUNC,PROC

Finds FUNC / PROC (also DEBUGONLY), NATIVE (with its hash), TYPEDEF, STRUCT, ENUM, CONST_INT /
CONST_FLOAT and enum members. Names compare case-blind, as in their language. Unlike a grep for the
name, call sites are left out, and `--body` prints the definition's exact lines. Variables (globals,
struct fields, locals) aren't indexed: grep for those.

The first run indexes the source (stuff-for-claude/GTAV Source/script/dev_ng; about half a minute on
all cores) into `tools/clothing/.where.sqlite` (gitignored); after that a lookup is instant. The index
is rebuilt by itself when the source's file count or size changes (or with --rebuild). Stdlib only.
"""
import argparse
import functools
import multiprocessing
import os
import re
import sqlite3
import sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[2] / "stuff-for-claude" / "GTAV Source" / "script" / "dev_ng"
INDEX = Path(__file__).resolve().parent / ".where.sqlite"
FORMAT = 3
NAME = r"[A-Za-z_][A-Za-z_0-9]*"

# One alternative per kind; group "<kind>n" is the defined name. Keywords ignore case in their language.
DEFS = re.compile(
    r"^[ \t]*(?:"
    rf"(?P<fp>(?:DEBUGONLY[ \t]+)?(?:FUNC[ \t]+[\w&]+|PROC))[ \t]+(?P<fpn>{NAME})[ \t]*\("
    rf"|(?P<nat>NATIVE[ \t]+(?:FUNC[ \t]+[\w&]+|PROC))[ \t]+(?P<natn>{NAME})[ \t]*\("
    rf"|(?P<td>TYPEDEF[ \t]+(?:FUNC[ \t]+[\w&]+|PROC))[ \t]+(?P<tdn>{NAME})[ \t]*\("
    rf"|(?P<st>STRUCT)[ \t]+(?P<stn>{NAME})\b"
    rf"|(?P<en>(?:STRICT_|HASH_)?ENUM)[ \t]+(?P<enn>{NAME})\b"
    rf"|(?P<co>CONST_INT|CONST_FLOAT)[ \t]+(?P<con>{NAME})\b"
    r")",
    re.M | re.I,
)
ENDS = {
    "fp": re.compile(r"^[ \t]*END(?:FUNC|PROC)\b", re.M | re.I),
    "st": re.compile(r"^[ \t]*ENDSTRUCT\b", re.M | re.I),
    "en": re.compile(r"^[ \t]*ENDENUM\b", re.M | re.I),
}
LABELS = {"nat": "NATIVE", "td": "TYPEDEF", "st": "STRUCT", "en": "ENUM", "co": "CONST"}
# Comments, skipping strings (a "/*" in a string must not hide the code after it).
COMMENTS = re.compile(r'"(?:[^"\\\n]|\\.)*"|//[^\n]*|/\*.*?\*/', re.S)


def blank_comments(text):
    """Comments turned into spaces, newlines kept, so positions and line numbers stay the same."""
    def blank(m):
        g = m.group()
        return g if g.startswith('"') else "\n".join(" " * len(part) for part in g.split("\n"))
    return COMMENTS.sub(blank, text)
# An enum member: a name at the start of a line or after a comma (`,CARMOD_SHOP_SUPERMOD` exists).
MEMBER = re.compile(rf"(?:^|,)[ \t]*({NAME})[ \t]*(?==|,|$)", re.M)
KINDS = ("FUNC", "PROC", "NATIVE", "TYPEDEF", "STRUCT", "ENUM", "CONST", "MEMBER")


def source_files():
    return sorted(p for p in SOURCE.rglob("*") if p.suffix.lower() in (".sc", ".sch") and p.is_file())


def fingerprint(paths):
    return f"{FORMAT}:{len(paths)}:{sum(p.stat().st_size for p in paths)}"


@functools.lru_cache(maxsize=64)
def file_lines(rel):
    return (SOURCE / rel).read_text(encoding="latin-1").split("\n")


def scan(path):
    """Every definition in one file: (file, [(name, kind, first line, last line, enum)])."""
    text = blank_comments(path.read_text(encoding="latin-1"))  # commented-out code isn't a definition
    rel = path.relative_to(SOURCE).as_posix()
    starts = [0] + [m.end() for m in re.finditer("\n", text)]

    def line(pos):
        lo, hi = 0, len(starts)
        while lo + 1 < hi:
            mid = (lo + hi) // 2
            if starts[mid] <= pos:
                lo = mid
            else:
                hi = mid
        return lo + 1

    rows = []
    for m in DEFS.finditer(text):
        key = next(k for k in ("fp", "nat", "td", "st", "en", "co") if m.group(k))
        kind = LABELS.get(key) or ("PROC" if "PROC" in m.group(key).upper() else "FUNC")
        first = last = line(m.start())
        end = ENDS[key].search(text, m.end()) if key in ENDS else None
        if end:
            last = line(end.start())
        rows.append((m.group(key + "n"), kind, first, last, None))
        if key == "en" and end:
            body = text[m.end():end.start()]
            body = re.sub(r"^[ \t]*#[^\n]*", "", body, flags=re.M)  # #IF / #ENDIF lines
            for mm in MEMBER.finditer(body):
                n = line(m.end() + mm.start(1))
                rows.append((mm.group(1), "MEMBER", n, n, f"{m.group(key + 'n')}:{first}"))
    return rel, rows


def build(paths, stamp):
    print(f"indexing {len(paths)} files of Rockstar's source (once) ...", file=sys.stderr)
    tmp = INDEX.with_suffix(".tmp")
    if tmp.exists():
        tmp.unlink()
    db = sqlite3.connect(tmp)
    db.execute("CREATE TABLE files (id INTEGER PRIMARY KEY, path TEXT)")
    db.execute("CREATE TABLE defs (name TEXT COLLATE NOCASE, kind TEXT, file INT, first INT, last INT, enum TEXT)")
    db.execute("CREATE TABLE meta (stamp TEXT)")
    with multiprocessing.Pool(os.cpu_count()) as pool:
        for rel, rows in pool.imap_unordered(scan, paths, chunksize=8):
            fid = db.execute("INSERT INTO files (path) VALUES (?)", (rel,)).lastrowid
            db.executemany("INSERT INTO defs VALUES (?,?,?,?,?,?)", [(r[0], r[1], fid) + r[2:] for r in rows])
    db.execute("CREATE INDEX by_name ON defs (name)")
    db.execute("INSERT INTO meta VALUES (?)", (stamp,))
    db.commit()
    db.close()
    os.replace(tmp, INDEX)


def open_index(rebuild):
    paths = source_files()
    stamp = fingerprint(paths)
    if not rebuild and INDEX.exists():
        db = sqlite3.connect(INDEX)
        try:
            if db.execute("SELECT stamp FROM meta").fetchone()[0] == stamp:
                return db
        except sqlite3.Error:
            pass
        db.close()
    build(paths, stamp)
    return sqlite3.connect(INDEX)


def show(row, body, max_lines):
    name, kind, rel, first, last, enum = row
    lines = file_lines(rel)
    span = f"{first}" if first == last else f"{first}-{last} ({last - first + 1} lines)"
    head = lines[first - 1].strip()
    if enum:
        enum_name, enum_line = enum.rsplit(":", 1)
        head = f"in ENUM {enum_name} (line {enum_line}): {head}"
    print(f"{kind:<7} {rel}:{span}  {head[:220]}")
    if body and last > first:
        stop = last if not max_lines else min(last, first + max_lines - 1)
        for n in range(first, stop + 1):
            print(f"{n:>6}  {lines[n - 1].rstrip()}")
        if stop < last:
            print(f"        ... {last - stop} more lines (--max 0 prints all, or read lines {stop + 1}-{last} of the file)")
        print()


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("names", nargs="*", help="exact names (case-blind)")
    parser.add_argument("--like", help="regex on the name (case-blind): every definition that matches")
    parser.add_argument("--in", dest="within", help="only files whose path contains this (e.g. multiplayer, shops/)")
    parser.add_argument("--kind", help="only these kinds: " + ",".join(KINDS) + " (--like leaves MEMBER out unless asked)")
    parser.add_argument("--body", "-b", action="store_true", help="also print each definition's lines")
    parser.add_argument("--max", type=int, default=300, help="most body lines per definition (0 = all; default 300)")
    parser.add_argument("--cap", type=int, default=60, help="most results (default 60)")
    parser.add_argument("--rebuild", action="store_true", help="index the source again")
    args = parser.parse_args()
    if not SOURCE.is_dir():
        sys.exit(f"Rockstar's source isn't at {SOURCE}")
    if not args.names and not args.like and not args.rebuild:
        parser.error("give a name or --like")
    db = open_index(args.rebuild)
    kinds = {k.strip().upper() for k in args.kind.split(",")} if args.kind else None
    select = "SELECT d.name, d.kind, f.path, d.first, d.last, d.enum FROM defs d JOIN files f ON f.id = d.file"
    if args.like:
        rx = re.compile(args.like, re.I)
        rows = [r for r in db.execute(f"{select} ORDER BY f.path, d.first")
                if rx.search(r[0]) and (r[1] in kinds if kinds else r[1] != "MEMBER")]
    else:
        marks = ",".join("?" * len(args.names))
        rows = [r for r in db.execute(f"{select} WHERE d.name IN ({marks}) ORDER BY d.kind = 'MEMBER', f.path, d.first",
                                      args.names)
                if not kinds or r[1] in kinds]
    if args.within:
        rows = [r for r in rows if args.within.lower() in r[2].lower()]
    for row in rows[:args.cap]:
        show(row, args.body, args.max)
    if len(rows) > args.cap:
        print(f"... and {len(rows) - args.cap} more (narrow it with --in / --kind, or raise --cap)")
    if not rows and (args.names or args.like):
        print("nothing defined by that name" + (" there" if args.within else ""))
        sys.exit(1)


if __name__ == "__main__":
    main()
