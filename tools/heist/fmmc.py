"""Rockstar's own mission-file code, run on the heist missions downloaded from their cloud (tools/heist/raw/cloud/missions).

    python tools/heist/fmmc.py load ID|FILE [--out FILE]   run their loader (PRAISE_MISSON_DATA in FMMC_Cloud_loader.sch)
                                                          on one mission file: what it filled in, the file's keys it
                                                          never read, the calls it made that nothing answers
    python tools/heist/fmmc.py roundtrip ID|FILE          then their saver (SAVEOUT_DATA) on what it filled: every
                                                          place the file it writes differs from the download
    python tools/heist/fmmc.py convert --all | ID...      both, for every downloaded mission: missions/<root id>.json.gz
                                                          (what their loader filled in) and report.md (--all only)

IDs are the published content IDs (raw/cloud/list.json); a converted mission is named by its root content ID, the
one Rockstar's code knows it by.

Nothing is copied from their source (stuff-for-claude/GTAV Source, kept out of the repo): tools/clothing/rscript.py runs
their functions where they lie. Every name (function, constant, enum member, struct) is looked up in the source index
tools/clothing/where.py keeps, the first time it is asked for. Their structs get the starting values their declarations
give (`FLOAT fRange = 10.0`); the interpreter alone starts every field at 0. The data-file natives answer from the
mission's JSON (as the game's do from the file it downloaded) and note every key read, so a key their loader never
looks at can't go missing unnoticed.
"""
import gzip
import json
import math
import re
import struct
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "tools" / "clothing"))

import rscript  # noqa: E402
from rscript import Struct, Sym, Vec, Env, as_vec, signed_hash  # noqa: E402
import where  # noqa: E402

MISSIONS = HERE / "raw" / "cloud" / "missions"
WORK = HERE / "work"                     # what `load` writes (gitignored)
LOADER = "multiplayer/include/public/freemode/FMMC_Cloud_loader.sch"
# Where a name defined more than once is taken from first: the loader, then the mission globals, then any include file.
PREFER = [LOADER, "multiplayer/globals/", "multiplayer/include/public/freemode/", "multiplayer/include/public/",
          "shared/", "core/"]
SCALARS_FLOAT = {"FLOAT"}
SCALARS_TEXT = {"STRING"}


def rank(path: str) -> tuple:
    for n, prefix in enumerate(PREFER):
        if path.startswith(prefix):
            return (n, not path.endswith(".sch"), path)
    return (len(PREFER), not path.endswith(".sch"), path)


class Index:
    """Definitions by name (any case), from where.py's index of the whole source."""

    def __init__(self):
        self.db = where.open_index(False)

    def rows(self, name: str, kinds) -> list:
        marks = ",".join("?" * len(kinds))
        rows = self.db.execute(f"SELECT d.kind, f.path, d.first, d.last, d.enum FROM defs d JOIN files f ON f.id = d.file "
                               f"WHERE d.name = ? AND d.kind IN ({marks})", (name, *kinds)).fetchall()
        return sorted(rows, key=lambda r: rank(r[1]))


class Lazy(dict):
    """A case-blind table filled on first ask: `find(name)` puts what it finds in with `setdefault`."""

    def __init__(self, find):
        super().__init__()
        self.find, self.none = find, set()

    @staticmethod
    def fold(key):
        return key.lower() if isinstance(key, str) else key

    def __contains__(self, key):
        k = self.fold(key)
        if dict.__contains__(self, k):
            return True
        if not isinstance(key, str) or k in self.none:
            return False
        self.find(key)
        if dict.__contains__(self, k):
            return True
        self.none.add(k)
        return False

    def __getitem__(self, key):
        if key in self:
            return dict.__getitem__(self, self.fold(key))
        raise KeyError(key)

    def __setitem__(self, key, value):
        dict.__setitem__(self, self.fold(key), value)

    def setdefault(self, key, value=None):
        k = self.fold(key)
        if not dict.__contains__(self, k):
            dict.__setitem__(self, k, value)
        return dict.__getitem__(self, k)

    def get(self, key, default=None):
        return self[key] if key in self else default


class Lines(dict):
    def __missing__(self, rel):
        lines = where.file_lines(rel)
        self[rel] = lines
        return lines


# ---- typed values ----------------------------------------------------------------------------------------------

class Typed(Struct):
    """A struct of a known type: a field not set yet is its declared starting value."""

    def __init__(self, schema, tname, *args, **kwargs):
        self._schema, self._t = schema, tname
        super().__init__(*args, **kwargs)

    def blank(self):
        return Typed(self._schema, self._t)

    def default_of(self, key):
        field = self._schema.field(self._t, key)
        return 0 if field is None else self._schema.default(field[1], field[2], field[3])

    def spelling(self, key):
        """The field's name as their declaration writes it (fields are kept lower-cased)."""
        field = self._schema.field(self._t, key)
        return field[0] if field else str(key)

    def __missing__(self, key):
        value = self.default_of(key)
        if isinstance(value, Struct):            # kept, so a write into it lands (`.vPos.x = ...`)
            dict.__setitem__(self, key, value)
        return value


class TypedArray(Struct):
    """An array of a known element type and size (COUNT_OF)."""

    def __init__(self, schema, elem, sizes, *args, **kwargs):
        self._schema, self._elem, self._sizes = schema, elem, sizes
        super().__init__(*args, **kwargs)

    def blank(self):
        return TypedArray(self._schema, self._elem, self._sizes)

    @property
    def size(self):
        return self._sizes[0]

    def default_of(self, key):
        return self._schema.default(self._elem, self._sizes[1:], None)

    def __missing__(self, key):
        value = self.default_of(key)
        if isinstance(value, Struct):
            dict.__setitem__(self, key, value)
        return value


class Schema:
    """Their STRUCT blocks, read on first use: field -> (name, type, array sizes, starting value text)."""
    DECL = re.compile(r"^\s*([A-Za-z_]\w*)\s+(.+?)\s*$")

    def __init__(self, script, index):
        self.script, self.index = script, index
        self.structs, self.values, self.sizes = {}, {}, {}
        self.unparsed = []

    def fields(self, tname: str):
        key = tname.lower()
        if key not in self.structs:
            rows = self.index.rows(tname, ("STRUCT",))
            self.structs[key] = self.read(rows[0]) if rows else None
        return self.structs[key]

    def field(self, tname: str, name):
        fields = self.fields(tname)
        return fields.get(name.lower()) if fields and isinstance(name, str) else None

    def read(self, row) -> dict:
        _, path, first, last, _ = row
        body = where.blank_comments("\n".join(where.file_lines(path)[first - 1:last]))     # `/* ... */` fields too
        text = rscript.preprocess(body.split("\n"))
        fields = {}
        for line in text.split("\n")[1:-1]:
            line = re.sub(r"//.*", "", line).strip()
            if not line or line.startswith("#") or line.upper().startswith(("CONST_", "ENDSTRUCT", "STRUCT ")):
                continue
            m = self.DECL.match(line)
            if not m:
                self.unparsed.append(f"{path}:{line}")
                continue
            tname, rest = m.group(1), m.group(2)
            for part in self.split(rest):
                pm = re.match(r"([A-Za-z_]\w*)\s*((?:\[[^\]]*\])*)\s*(?:=\s*(.+))?$", part.strip())
                if not pm:
                    self.unparsed.append(f"{path}:{line}")
                    continue
                sizes = re.findall(r"\[([^\]]*)\]", pm.group(2))
                fields[pm.group(1).lower()] = (pm.group(1), tname, sizes, pm.group(3))
        return fields

    @staticmethod
    def split(rest: str) -> list:
        """`a, b[2], c = <<1, 2, 3>>` -> the declarations, split at commas outside brackets."""
        parts, depth, cur = [], 0, ""
        for ch in rest:
            if ch in "[(<":
                depth += 1
            elif ch in "])>":
                depth -= 1
            if ch == "," and depth <= 0:
                parts.append(cur)
                cur = ""
            else:
                cur += ch
        return parts + [cur]

    def value(self, text: str):
        """A starting value or array size written in their source, worked out once."""
        if text not in self.values:
            try:
                tokens = rscript.tokenize(rscript.preprocess([text]))
                node = rscript.Parser(tokens).expression()
                self.values[text] = self.script.value(node, Env())
            except (rscript.ScriptError, IndexError, TypeError):
                self.values[text] = None
        value = self.values[text]
        return rscript.copied(value)

    def size(self, size):
        """An array size: source text, a parsed expression, or a size already worked out (an int)."""
        if size is None or size == "":
            return None
        if isinstance(size, int):
            return size
        value = self.value(size) if isinstance(size, str) else self.script.value(size, Env())
        return int(value) if isinstance(value, (int, float)) and not isinstance(value, bool) else None

    def default(self, tname: str, sizes, init):
        if sizes:
            return TypedArray(self, tname, [self.size(s) for s in sizes])
        upper = tname.upper()
        if init is not None:
            value = self.value(init)
            if isinstance(value, Sym) and str(value).upper() == "DUMMY_MODEL_FOR_SCRIPT":
                return 0
            if upper in SCALARS_FLOAT and isinstance(value, int) and not isinstance(value, bool):
                return float(value)
            if value is not None:
                return value
        if upper in SCALARS_FLOAT:
            return 0.0
        if upper == "BOOL":
            return False
        if upper == "VECTOR":
            return Vec()
        if upper.startswith("TEXT_LABEL") or upper in SCALARS_TEXT:
            return ""
        if self.fields(tname) is not None:
            return Typed(self, tname)
        return 0

    def declared(self, tname: str, sizes):
        """Script.typed: a local's starting value (None leaves it to the interpreter)."""
        if sizes:
            return TypedArray(self, tname, [self.size(s) for s in sizes])
        if tname.upper().startswith("TEXT_LABEL"):
            return ""
        if self.fields(tname) is not None:
            return Typed(self, tname)
        return None


class TypedGlobals(rscript.Globals):
    """Globals with their declared types (`FMMC_GLOBAL_STRUCT g_FMMC_STRUCT`)."""

    def __init__(self, schema, types):
        super().__init__()
        self._schema, self._types = schema, types
        self.touched = set()                      # every global read before anything wrote it

    def default_of(self, key):
        decl = self._types.get(key.lower() if isinstance(key, str) else key)
        return 0 if decl is None else self._schema.default(decl[0], decl[1], None)

    def spelling(self, key):
        decl = self._types.get(key.lower() if isinstance(key, str) else key)
        return decl[2] if decl else str(key)

    def __missing__(self, key):
        self.touched.add(key)
        value = self.default_of(key)
        if isinstance(value, Struct):
            dict.__setitem__(self, key, value)
        return value


def global_types() -> dict:
    """Every `TYPE g_name[size]` declared in a globals file of theirs."""
    found = {}
    decl = re.compile(r"^\s*([A-Za-z_]\w*)\s+(g_\w+)\s*((?:\[[^\]]*\])*)\s*(?://.*)?$", re.M)
    for path in where.source_files():
        rel = path.relative_to(where.SOURCE).as_posix()
        if "globals" not in rel.lower():
            continue
        text = rscript.preprocess(where.file_lines(rel))
        for tname, name, sizes in decl.findall(text):
            found.setdefault(name.lower(), (tname, re.findall(r"\[([^\]]*)\]", sizes), name))
    return found


# ---- the mission file, as the data-file natives see it -------------------------------------------------------------

class Handle:
    """A DATAFILE_DICT / DATAFILE_ARRAY: a dict or list of the JSON, with its path for the read log."""
    __slots__ = ("v", "path")

    def __init__(self, v, path):
        self.v, self.path = v, path

    def __repr__(self):
        return f"<{self.path}>"


def is_vec(v) -> bool:
    return isinstance(v, dict) and bool(v) and set(v) <= {"x", "y", "z"}


class Mission:
    """The data-file natives for one file: reads answered from the JSON (and logged), writes building a new one."""

    def __init__(self, script, data):
        self.script, self.root = script, data
        self.read, self.mismatch = set(), Counter()
        self.readers = {}                         # a dict's path -> every function of theirs that was running when it was read
        self.files = {}                           # DATAFILE_CREATE index -> the new file's root (their savers)
        self.saving = False                       # their saver runs: no file is open until it creates one

    def df(self, name):
        return self.script.enums[name]

    def type_of(self, v):
        if v is None:
            return self.df("DF_NONE")
        if isinstance(v, bool):
            return self.df("DF_BOOL")
        if isinstance(v, int):
            return self.df("DF_INT")
        if isinstance(v, float):
            return self.df("DF_FLOAT")
        if isinstance(v, str):
            return self.df("DF_STRING")
        if is_vec(v):
            return self.df("DF_VEC3")
        if isinstance(v, dict):
            return self.df("DF_DICT")
        if isinstance(v, list):
            return self.df("DF_ARRAY")
        return self.df("DF_NONE")

    def at(self, h, key):
        """(value, path) of a dict key or an array index; None when there is none."""
        if not isinstance(h, Handle):
            return None, None
        if isinstance(h.v, dict) and isinstance(key, str):
            path = f"{h.path}/{key}"
            self.read.add(path)
            if not self.saving:
                self.readers.setdefault(h.path, set()).update(self.script.stack)
            return h.v.get(key), path
        if isinstance(h.v, list) and isinstance(key, int) and not isinstance(key, bool):
            path = f"{h.path}[]"
            return (h.v[key] if 0 <= key < len(h.v) else None), path
        return None, None

    def get(self, kind):
        def answer(script, v, c):
            value, path = self.at(v[0], v[1])
            if value is None:
                return {"int": 0, "float": 0.0, "bool": False, "string": "", "vector": Vec()}.get(kind, 0)
            if kind == "int":
                if isinstance(value, bool) or not isinstance(value, (int, float)):
                    self.mismatch[(kind, type(value).__name__, path)] += 1
                    return int(value) if isinstance(value, bool) else 0
                if isinstance(value, float):
                    self.mismatch[(kind, "float", path)] += 1
                return int(value)
            if kind == "float":
                if isinstance(value, bool) or not isinstance(value, (int, float)):
                    self.mismatch[(kind, type(value).__name__, path)] += 1
                    return 0.0
                return float(value)
            if kind == "bool":
                if not isinstance(value, bool):
                    self.mismatch[(kind, type(value).__name__, path)] += 1
                return bool(value)
            if kind == "string":
                if not isinstance(value, str):
                    self.mismatch[(kind, type(value).__name__, path)] += 1
                    return ""
                return value
            if kind == "vector":
                if not is_vec(value):
                    self.mismatch[(kind, type(value).__name__, path)] += 1
                    return Vec()
                return Vec(float(value.get("x", 0.0)), float(value.get("y", 0.0)), float(value.get("z", 0.0)))
            if kind in ("dict", "array"):
                want = dict if kind == "dict" else list
                if not isinstance(value, want) or (kind == "dict" and is_vec(value)):
                    self.mismatch[(kind, type(value).__name__, path)] += 1
                    return 0
                return Handle(value, path)
            return 0
        return answer

    def type_native(self, script, v, c):
        value, _ = self.at(v[0], v[1])
        return self.type_of(value)

    def count(self, script, v, c):
        return len(v[0].v) if isinstance(v[0], Handle) and isinstance(v[0].v, list) else 0

    # writers (their SAVE / SET_UP functions)
    @staticmethod
    def plain_value(x):
        v = as_vec(x) if isinstance(x, Struct) else None
        if v is not None:
            return {"x": float(v["x"]), "y": float(v["y"]), "z": float(v["z"])}
        if isinstance(x, Sym):
            return str(x)
        return x

    def set_key(self, convert):
        def answer(script, v, c):
            if isinstance(v[0], Handle) and isinstance(v[0].v, dict):
                v[0].v[str(v[1])] = convert(v[2])
            return 0
        return answer

    def add_item(self, convert):
        def answer(script, v, c):
            if isinstance(v[0], Handle) and isinstance(v[0].v, list):
                v[0].v.append(convert(v[1]))
            return 0
        return answer

    def create(self, kind):
        def answer(script, v, c):
            if not isinstance(v[0], Handle):
                return 0
            new = {} if kind == "dict" else []
            if isinstance(v[0].v, dict):
                v[0].v[str(v[1])] = new
                return Handle(new, f"{v[0].path}/{v[1]}")
            v[0].v.append(new)
            return Handle(new, f"{v[0].path}[]")
        return answer

    def natives(self) -> dict:
        def as_int(x):
            return int(x) if isinstance(x, (int, float)) else 0

        def as_float(x):
            return float(x) if isinstance(x, (int, float)) else 0.0

        def file_dict(script, v, c):
            index = v[0] if v and isinstance(v[0], int) else 0
            root = self.files.get(index, self.root if index == 0 and not self.saving else None)
            return Handle(root, "") if root is not None else 0

        def create_file(script, v, c):
            self.files[v[0] if v and isinstance(v[0], int) else 0] = {}
            return 0

        n = {"DATAFILE_GET_FILE_DICT": file_dict, "DATAFILE_CREATE": create_file,
             "DATAFILE_DELETE": lambda s, v, c: self.files.pop(v[0] if v and isinstance(v[0], int) else 0, None) and 0,
             "DATADICT_GET_TYPE": self.type_native, "DATAARRAY_GET_TYPE": self.type_native,
             "DATAARRAY_GET_COUNT": self.count,
             "DATADICT_CREATE_DICT": self.create("dict"), "DATADICT_CREATE_ARRAY": self.create("array"),
             "DATAARRAY_ADD_DICT": self.create("dict"), "DATAARRAY_ADD_ARRAY": self.create("array")}
        for kind in ("int", "float", "bool", "string", "vector", "dict", "array"):
            n[f"DATADICT_GET_{kind.upper()}"] = self.get(kind)
            n[f"DATAARRAY_GET_{kind.upper()}"] = self.get(kind)
        for kind, convert in (("INT", as_int), ("FLOAT", as_float), ("BOOL", bool), ("STRING", str),
                              ("VECTOR", self.plain_value)):
            n[f"DATADICT_SET_{kind}"] = self.set_key(convert)
            n[f"DATAARRAY_ADD_{kind}"] = self.add_item(convert)
        return n

    def unread(self) -> list:
        """Every key of the file their loader never asked for (as path/key)."""
        out = []

        def walk(v, path):
            if isinstance(v, dict) and not is_vec(v):
                for k, x in v.items():
                    p = f"{path}/{k}"
                    if p not in self.read:
                        out.append(p)
                    else:
                        walk(x, p)
            elif isinstance(v, list):
                for x in v:
                    walk(x, f"{path}[]")
        walk(self.root, "")
        return out


# ---- the interpreter, set up for their mission code -----------------------------------------------------------------

class MissionScript(rscript.Script):
    def __init__(self):
        super().__init__([], [], {})
        self.index = Index()
        self.where = Lazy(self.find_function)
        self.lines = Lines()
        self.enums = Lazy(self.find_name)
        self.enums["NULL"] = 0                    # a keyword of theirs: the null handle (their helpers test `dfa = NULL`)
        self.reading = set()
        self.schema = Schema(self, self.index)
        self.typed = self.schema.declared
        self.globals = TypedGlobals(self.schema, global_types())
        self.unknown = Counter()                  # calls nothing answers: name -> count
        self.fallback = self.unanswered
        self.picked = {}                          # names defined in more than one place: which one was used
        self.stack = []                           # their functions being run, innermost last
        self.natives = self.common_natives()

    def unanswered(self, name, args):
        self.unknown[name] += 1
        return 0

    def find_function(self, name: str) -> None:
        rows = self.index.rows(name, ("FUNC", "PROC"))
        if not rows:
            return
        if len(rows) > 1:
            self.picked[name] = [r[1] for r in rows]
        _, path, first, last, _ = rows[0]
        if re.match(r"\s*DEBUGONLY\b", where.file_lines(path)[first - 1], re.I):
            self.where.setdefault(name, None)      # compiled out of the shipped game: a call does nothing
            return
        self.where.setdefault(name, (path, first - 1, last - 1))

    def invoke(self, name, args):
        if name not in self.natives and name in self.where and self.where[name] is None:
            return 0
        if name in self.natives:
            return super().invoke(name, args)
        self.stack.append(name)
        try:
            return super().invoke(name, args)
        finally:
            self.stack.pop()

    def find_name(self, name: str) -> None:
        """A constant or an enum member, the first time it is used."""
        rows = self.index.rows(name, ("CONST", "MEMBER"))
        if not rows:
            return
        if len(rows) > 1:
            self.picked[name] = [r[1] for r in rows]
        kind, path, first, _, _ = rows[0]
        if kind == "MEMBER":
            if path not in self.reading:              # every enum in that file (and its CONST_INTs)
                self.reading.add(path)
                self.read_enums("\n".join(where.file_lines(path)))
            return
        line = re.sub(r"//.*", "", where.file_lines(path)[first - 1]).strip()
        m = re.match(r"(CONST_INT|CONST_FLOAT|TWEAK_INT|TWEAK_FLOAT)\s+(\w+)\s+(.+)$", line, re.I)   # `const_int` too
        if not m:
            return
        given = m.group(3).strip()
        hashed = re.fullmatch(r'HASH\s*\(\s*"([^"]*)"\s*\)', given)
        if hashed:
            value = signed_hash(hashed.group(1))
        else:
            value = self.const_value(given, None)
            if value is None:
                try:
                    value = float(given)
                except ValueError:
                    value = self.schema.value(given)
        if m.group(1).upper().endswith("FLOAT") and isinstance(value, int):
            value = float(value)
        if value is not None and not isinstance(value, Sym):
            self.enums.setdefault(m.group(2), value)

    def common_natives(self) -> dict:
        def bit(script, v, c):
            return isinstance(v[0], int) and isinstance(v[1], int) and bool((v[0] >> v[1]) & 1)

        def set_bit(script, v, c):
            if c[0] is not None:
                c[0].set((v[0] if isinstance(v[0], int) else 0) | (1 << v[1]))
            return 0

        def clear_bit(script, v, c):
            if c[0] is not None:
                c[0].set((v[0] if isinstance(v[0], int) else 0) & ~(1 << v[1]))
            return 0

        def count_of(script, v, c):
            return v[0].size if isinstance(v[0], TypedArray) and v[0].size is not None else 0

        def empty(script, v, c):
            return v[0] in (None, 0, "")

        def same_text(script, v, c):
            return str(v[0] or "").upper() == str(v[1] or "").upper()

        def angled_area(script, v, c):
            """IS_POINT_IN_ANGLED_AREA(point, end 1, end 2, width): a box from one end's face to the other's, the
            width across, the height between the two ends' z."""
            p, a, b = as_vec(v[0]), as_vec(v[1]), as_vec(v[2])
            if p is None or a is None or b is None:
                return False
            dx, dy = b["x"] - a["x"], b["y"] - a["y"]
            length2 = dx * dx + dy * dy
            if length2 == 0:
                return False
            t = ((p["x"] - a["x"]) * dx + (p["y"] - a["y"]) * dy) / length2
            across = abs((p["x"] - a["x"]) * dy - (p["y"] - a["y"]) * dx) / length2 ** 0.5
            low, high = sorted((a["z"], b["z"]))
            return 0 <= t <= 1 and across <= float(v[3]) / 2 and low <= p["z"] <= high

        def const(value):
            return lambda s, v, c: value

        def f32(x) -> float:
            """A FLOAT as the game holds it (32 bits): the value ROUND and FLOOR see."""
            return struct.unpack("f", struct.pack("f", float(x)))[0] if isinstance(x, (int, float)) else 0.0

        def dist(a, b, use_z=True):
            a, b = as_vec(a) or Vec(), as_vec(b) or Vec()
            dz = (a["z"] - b["z"]) if use_z else 0.0
            return math.sqrt((a["x"] - b["x"]) ** 2 + (a["y"] - b["y"]) ** 2 + dz ** 2)

        math_natives = {
            # rage_builtins.sch: ROUND sends x.5 toward positive infinity for both signs.
            "ROUND": lambda s, v, c: math.floor(f32(v[0]) + 0.5), "FLOOR": lambda s, v, c: math.floor(f32(v[0])),
            "CEIL": lambda s, v, c: math.ceil(f32(v[0])), "ABSF": lambda s, v, c: abs(float(v[0])),
            "ABSI": lambda s, v, c: abs(int(v[0])), "SQRT": lambda s, v, c: math.sqrt(max(float(v[0]), 0.0)),
            "SIN": lambda s, v, c: math.sin(math.radians(v[0])), "COS": lambda s, v, c: math.cos(math.radians(v[0])),
            "POW": lambda s, v, c: float(v[0]) ** float(v[1]),
            "VMAG": lambda s, v, c: dist(v[0], Vec()), "VMAG2": lambda s, v, c: dist(v[0], Vec()) ** 2,
            "VDIST": lambda s, v, c: dist(v[0], v[1]), "VDIST2": lambda s, v, c: dist(v[0], v[1]) ** 2,
            "GET_DISTANCE_BETWEEN_COORDS": lambda s, v, c: dist(v[0], v[1], len(v) < 3 or bool(v[2])),
        }

        return {
            **math_natives,
            # A heist on the PC game, in English: every model in the file is one, no blips exist yet.
            "IS_PC_VERSION": const(True), "IS_PS3_VERSION": const(False), "IS_XBOX360_VERSION": const(False),
            "IS_ORBIS_VERSION": const(False), "IS_DURANGO_VERSION": const(False), "IS_PROSPERO_VERSION": const(False),
            "IS_SCARLETT_VERSION": const(False), "IS_DLC_PRESENT": const(True),
            "IS_MODEL_VALID": lambda s, v, c: v[0] not in (0, None, ""),
            "UGC_IS_LANGUAGE_SUPPORTED": const(True), "DOES_BLIP_EXIST": const(False), "PLAYER_ID": const(0),
            "NETWORK_IS_ACTIVITY_SESSION": const(False), "IS_POINT_IN_ANGLED_AREA": angled_area,
            "GET_FILENAME_FOR_AUDIO_CONVERSATION": lambda s, v, c: str(v[0]),
            "GET_LENGTH_OF_LITERAL_STRING_IN_BYTES": lambda s, v, c: len(str(v[0] or "").encode("utf-8")),
            "IS_BIT_SET": bit, "SET_BIT": set_bit, "CLEAR_BIT": clear_bit,
            "GET_HASH_KEY": lambda s, v, c: signed_hash(str(v[0])) if v[0] not in (0, None, "") else 0,
            "HASH": lambda s, v, c: signed_hash(str(v[0])),
            "INT_TO_ENUM": lambda s, v, c: v[1], "ENUM_TO_INT": lambda s, v, c: v[0],
            "INT_TO_NATIVE": lambda s, v, c: v[1], "NATIVE_TO_INT": lambda s, v, c: v[0],
            "TO_FLOAT": lambda s, v, c: float(v[0]), "COUNT_OF": count_of,
            "IS_STRING_NULL_OR_EMPTY": empty, "IS_STRING_NULL": empty, "ARE_STRINGS_EQUAL": same_text,
            "GET_LENGTH_OF_LITERAL_STRING": lambda s, v, c: len(str(v[0] or "")),
        }


# ---- what came out ---------------------------------------------------------------------------------------------------

def plain(value):
    if isinstance(value, Vec) or (isinstance(value, Struct) and value and set(value) <= {"x", "y", "z"}):
        v = as_vec(value)
        return [v["x"], v["y"], v["z"]]
    if isinstance(value, Struct):
        return {str(k): plain(v) for k, v in value.items()}
    if isinstance(value, Sym):
        return str(value)
    if isinstance(value, Handle):
        return repr(value)
    return value


def same(a, b) -> bool:
    empty = (0, "", False, None)
    if a in empty and b in empty and not isinstance(a, float) and not isinstance(b, float):
        return True
    if isinstance(a, (int, float)) and isinstance(b, (int, float)):
        return abs(float(a) - float(b)) < 1e-9
    if isinstance(a, Sym) or isinstance(b, Sym):
        return str(a).upper() == str(b).upper()
    return a == b


def sparse(value, default):
    """Only what differs from the declared starting values (None: nothing does)."""
    va, vb = (as_vec(value) if isinstance(value, Struct) else None), (as_vec(default) if isinstance(default, Struct) else None)
    if isinstance(value, Vec) or (va is not None and (vb is not None or default == 0)):
        vb = vb or Vec()
        return None if all(same(va[k], vb[k]) for k in "xyz") else [va["x"], va["y"], va["z"]]
    if isinstance(value, Struct):
        out = {}
        for k, v in value.items():
            d = value.default_of(k) if hasattr(value, "default_of") else 0
            s = sparse(v, d)
            if s is not None and s != {}:
                out[value.spelling(k) if hasattr(value, "spelling") else str(k)] = s
        return out or None
    return None if same(value, default) else plain(value)


def filled(script) -> dict:
    """Every global their loader changed, by the global's own spelling, only what differs from the declared starts.
    Globals the game had before the loader ran (the tunables) are left out."""
    out = {}
    for name, value in script.globals.items():
        if name in getattr(script, "before_load", ()):
            continue
        s = sparse(value, script.globals.default_of(name))
        if s is not None:
            out[script.globals.spelling(name)] = s
    return out


def mission_path(arg: str) -> Path:
    p = Path(arg)
    return p if p.exists() else MISSIONS / f"{arg}.json"


def root_of(script, published: str) -> str:
    """The root content ID a published copy belongs to: the finale's own (the only one that resolved to it), or for a
    setup the one their planning table returns (GET_ROOT_CONTENT_ID_FOR_PLANNING_MISSION; its comments name other IDs
    that resolve to the same copy)."""
    row = json.loads((HERE / "raw" / "cloud" / "list.json").read_text(encoding="utf-8"))[published]
    candidates = [x for x in row["from"] if x != published]
    if row["type"] == "Heist" and len(candidates) == 1:
        return candidates[0]
    # A later part of a finale (the Pacific Standard Job's getaway) is in no table: the mission before it names it.
    if len(candidates) == 1 and any(f'"{candidates[0]}"'.encode() in f.read_bytes()
                                    for f in MISSIONS.glob("*.json") if f.stem != published):
        return candidates[0]
    table = set()
    for n in range(64):
        rcid = script.call("GET_ROOT_CONTENT_ID_FOR_PLANNING_MISSION", n)
        if rcid:
            table.add(str(rcid))
    found = [x for x in candidates if x in table]
    if len(found) != 1:
        raise SystemExit(f"{published}: no single root content ID among {candidates}")
    return found[0]


MISSION_GLOBALS = {"g_fmmc_struct", "g_fmmc_struct_entities"}


def new_script() -> "MissionScript":
    """An interpreter as the game is before any mission loads: GTA Online's tunables at their script defaults
    (their Reset_All_Tunables_To_Script_Defaults, freemode context), then the game mode."""
    script = MissionScript()
    script.call("Reset_All_Tunables_To_Script_Defaults", script.enums["TUNE_CONTEXT_FM"], False)
    script.globals["g_Private_Gamemode_Current"] = script.enums["GAMEMODE_FM"]     # a heist runs in freemode
    return script


def load(path: Path, script=None):
    """Their loader on one file, set up as the game sets it up from the download first (FMMC_Cloud_loader.sch, where
    the mission file arrives): the root content ID's hash, Rockstar Created, published, the content ID."""
    data = json.loads(path.read_text(encoding="utf-8"))
    script = script or new_script()
    mission = Mission(script, data)
    script.natives.update(mission.natives())
    root = root_of(script, path.stem)
    script.before_load = {k for k in script.globals if k not in MISSION_GLOBALS}     # the game's state, not the mission's
    g = script.globals["g_FMMC_STRUCT"]
    g["iRootContentIDHash"] = signed_hash(root)
    g["tl31LoadedContentID"] = path.stem
    g["sUgcCategory"] = script.enums["UGC_CATEGORY_ROCKSTAR_CREATED"]
    g["bMissionIsPublished"] = True
    script.call("PRAISE_MISSON_DATA", 0)
    script.root = root
    return script, mission


def save(script, mission) -> dict:
    """Their saver (SAVEOUT_DATA) on what the loader filled: the file the game would write for this mission."""
    mission.saving, mission.files = True, {}
    script.call("SAVEOUT_DATA", script.schema.default("STRUCT_DATA_FILE", [], None))
    mission.saving = False
    return mission.files.get(0) or {}


def differences(a, b, path="") -> list:
    """(path, what) for every place the downloaded file (a) and their saver's file (b) don't agree."""
    out = []
    if isinstance(a, dict) and isinstance(b, dict) and not (is_vec(a) and is_vec(b)):
        for k in a:
            if k not in b:
                out.append((f"{path}/{k}", "only in the download"))
            else:
                out += differences(a[k], b[k], f"{path}/{k}")
        for k in b:
            if k not in a:
                out.append((f"{path}/{k}", "only in their save"))
        return out
    if isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            out.append((path, f"length {len(a)} -> {len(b)}"))
        for n, (x, y) in enumerate(zip(a, b)):
            out += differences(x, y, f"{path}[{n}]")
        return out
    if is_vec(a) and is_vec(b):
        if any(abs(float(a.get(k, 0)) - float(b.get(k, 0))) > 1e-4 for k in "xyz"):
            out.append((path, f"{a} -> {b}"))
        return out
    if isinstance(a, (int, float)) and isinstance(b, (int, float)) and not isinstance(a, bool) and not isinstance(b, bool):
        if abs(float(a) - float(b)) > 1e-4:
            out.append((path, f"{a} -> {b}"))
        return out
    if a != b:
        out.append((path, f"{json.dumps(a)[:60]} -> {json.dumps(b)[:60]}"))
    return out


# ---- convert: every mission, with the report ------------------------------------------------------------------------

OUT = HERE / "missions"                  # the converted missions (committed): <root content id>.json.gz
REPORT = HERE / "report.md"
# Values their saver writes differently from the download, each traced to their code (path pattern -> why).
KNOWN_CHANGES = [
    (r"^/mission/gen/num$", "their saver writes the player count plus one for legacy missions "
                            "(GET_CORRECT_MAX_FOR_UGC); the loaded count is the file's"),
    (r"^/mission/gen/numRounds$", "not in the file: rounds start at 1"),
    (r"^/mission/gen/ownerid$", "the uploader's handle, not mission data (their saver writes \"0\")"),
    (r"^/mission/weap/pal$", "the old weapon palette index, converted on load (GET_WEAPONTYPE_FROM_OLD_INDEX)"),
    (r"^/mission/cuts/bits2\[\d+\]$", "their fix for old files whose second cutscene bitset copied the first "
                                      "(\"ClearingFilthyCloudData\")"),
    (r"^/mission/dprop/model\[\d+\]$", "a heist-era prop swapped for its PC model on load (CONVERT_SAVED_MODEL_TO_PROP_MODEL)"),
]
SOURCES = [LOADER, "multiplayer/include/public/freemode/FMMC_header.sch"]


class Mentions:
    """Where their code names a file key: the function and whether it reads or writes there."""
    WRITE = re.compile(r"DATADICT_SET_|DATAARRAY_ADD_|CREATE_ARRAY|CREATE_DICT|SAVE_ARRAY_")
    READ = re.compile(r"DATADICT_GET_|DATAARRAY_GET_|LOAD_ARRAY_")

    def __init__(self):
        self.lines = []
        for rel in SOURCES:
            fn = None
            text = where.blank_comments("\n".join(where.file_lines(rel)))       # commented-out code doesn't count
            for n, line in enumerate(text.split("\n")):
                m = re.match(r"\s*(?:FUNC\s+\w+|PROC)\s+(\w+)", line)
                if m:
                    fn = m.group(1)
                self.lines.append((rel, n + 1, fn or "", line))

    def find(self, key: str) -> list:
        """Their lines naming the key: as written, or its stem where they build it (`"awt"` then `+= i`)."""
        base = re.sub(r"_?\d+$", "", key)
        hits = []
        for rel, n, fn, line in self.lines:
            if f'"{key}"' in line or (base != key and f'"{base}"' in line):
                saver = fn.upper().startswith(("SET_UP_", "SAVE_")) or self.WRITE.search(line)
                hits.append((rel, n, fn, "write" if saver else "read"))
        return hits

    def why(self, key: str, read_here: bool, readers: set) -> str:
        """readers: their functions that read this part of the file on these runs."""
        if read_here:
            return "read; their 2022 saver writes it back in a newer layout, not under this key"
        hits = self.find(key)
        reads = [h for h in hits if h[3] == "read"]
        own = sorted({h[2] for h in reads if h[2] in readers})
        if own:
            return f"read only on a branch these missions don't take ({', '.join(own[:3])})"
        header = [h for h in reads if h[0] != LOADER or re.search(r"HEADER|PLAYLIST|UGC|CAMERA", h[2], re.I)]
        if header:
            return "read only for the job's header or playlist, not by the mission loader"
        if reads:
            return f"not read here (the name is read for another part of the file: {', '.join(sorted({h[2] for h in reads})[:2])})"
        if hits:
            return "only their saver names it: the 2022 loader no longer reads it"
        return "nowhere in their 2022 code"


def convert_one(pub: str) -> dict:
    script, mission = load(mission_path(pub))
    unread = mission.unread()
    saved = save(script, mission)
    diffs = differences(mission.root, saved)
    row = json.loads((HERE / "raw" / "cloud" / "list.json").read_text(encoding="utf-8"))[pub]
    data = filled(script)
    e = data.get("g_FMMC_STRUCT_ENTITIES", {})
    teams = data.get("g_FMMC_STRUCT", {}).get("sFMMCEndConditions", {})
    out = {"root": script.root, "published": pub, "name": row["name"], "type": row["type"], "platform": row["platform"],
           "fmmc": data}
    OUT.mkdir(parents=True, exist_ok=True)
    text = json.dumps(out, separators=(",", ":")).encode("utf-8")
    (OUT / f"{script.root}.json.gz").write_bytes(gzip.compress(text, 9, mtime=0))     # mtime 0: same bytes each build
    return {"pub": pub, "root": script.root, "name": row["name"], "type": row["type"],
            "peds": e.get("iNumberOfPeds", 0), "vehicles": e.get("iNumberOfVehicles", 0),
            "objects": e.get("iNumberOfObjects", 0), "rules": {t: v.get("iNumberOfTeamRules", 0) for t, v in teams.items()},
            "unread": unread, "read": sorted(mission.read), "unknown": dict(script.unknown),
            "readers": {k: sorted(v) for k, v in mission.readers.items()},
            "mismatch": sum(mission.mismatch.values()),
            "only": [p for p, w in diffs if w == "only in the download"],
            "changes": [(p, w) for p, w in diffs if not w.startswith(("only", "length"))]}


def write_report(rows: list) -> None:
    mentions = Mentions()
    lines = ["# Heist missions: Rockstar's loader on their files", "",
             "Written by `python tools/heist/fmmc.py convert --all`. Each mission file from Rockstar's cloud",
             "(`raw/cloud/missions/`) is run through their loader (`PRAISE_MISSON_DATA`) and their saver (`SAVEOUT_DATA`);",
             "`missions/<root id>.json.gz` keeps what the loader filled in (only what differs from the declared starts).", "",
             "| Mission | Root ID | Peds | Vehicles | Objects | Rules per team | File keys not read |",
             "|---|---|---|---|---|---|---|"]
    for r in sorted(rows, key=lambda r: (r["type"] != "Heist", r["name"])):
        rules = " / ".join(str(v) for _, v in sorted(r["rules"].items()))
        lines.append(f"| {r['name']} | `{r['root']}` | {r['peds']} | {r['vehicles']} | {r['objects']} | {rules} | {len(r['unread'])} |")
    problems = [(r["name"], k) for r in rows for k in ("mismatch",) if r[k]]
    unknown = Counter()
    for r in rows:
        unknown.update(r["unknown"])
    lines += ["", f"Type mismatches (a native asked for a type the file doesn't hold): {len(problems)}.",
              "Calls nothing answers (all in their saver: the job page's zone names, the uploader's name): "
              + ", ".join(f"`{k}` {v}" for k, v in sorted(unknown.items())) + ".", "",
              "## Values their saver writes back differently", "",
              "| Where | Missions | Why |", "|---|---|---|"]
    changes, unexplained = Counter(), []
    for r in rows:
        for p, w in r["changes"]:
            why = next((text for pattern, text in KNOWN_CHANGES if re.search(pattern, p)), None)
            if why is None:
                unexplained.append((r["name"], p, w))
            else:
                changes[(re.sub(r"\[\d+\]", "[n]", p), why)] += 1
    for (p, why), n in sorted(changes.items()):
        lines.append(f"| `{p}` | {n} | {why} |")
    lines += ["", f"**Not explained: {len(unexplained)}.**"] + [f"- {n}: `{p}` {w}" for n, p, w in unexplained]
    lines += ["", "## File keys the loader leaves alone", "",
              "Keys of the downloads their loader never reads, or reads and their saver doesn't write back, by why.", "",
              "| Key | Missions | Why |", "|---|---|---|"]
    seen = Counter()
    read_somewhere, readers = set(), {}
    for r in rows:
        keys = {re.sub(r"\[\]", "", p) for p in r["unread"]} | {re.sub(r"\[\d+\]", "", p) for p in r["only"]}
        for p in keys:
            seen[re.sub(r"(?<=[A-Za-z_])\d+$", "#", p)] += 1
        read_somewhere |= {re.sub(r"(?<=[A-Za-z_])\d+$", "#", p) for p in r["read"]}
        for section, fns in r["readers"].items():
            readers.setdefault(section, set()).update(fns)
    for p, n in sorted(seen.items()):
        section, key = p.rsplit("/", 1)
        key = key.replace("#", "0")
        why = "the job page's summary, not mission data" if p == "/meta" else \
            mentions.why(key, p in read_somewhere, readers.get(section, set()))
        lines.append(f"| `{p}` | {n} | {why} |")
    REPORT.write_bytes(("\n".join(lines) + "\n").encode("utf-8"))


def main() -> None:
    if len(sys.argv) >= 2 and sys.argv[1] == "convert":
        from concurrent.futures import ProcessPoolExecutor
        args = sys.argv[2:]
        pubs = sorted(p.stem for p in MISSIONS.glob("*.json")) if args == ["--all"] else args
        with ProcessPoolExecutor(max_workers=8) as pool:
            rows = []
            for row in pool.map(convert_one, pubs):
                rows.append(row)
                print(f"{row['name']:28} {row['root']}: peds {row['peds']}, vehicles {row['vehicles']}, "
                      f"objects {row['objects']}, rules {row['rules']}, unread {len(row['unread'])}", flush=True)
        if args == ["--all"]:
            write_report(rows)
            print("wrote", REPORT.relative_to(ROOT))
        return
    if len(sys.argv) < 3 or sys.argv[1] not in ("load", "roundtrip"):
        sys.exit(__doc__)
    path = mission_path(sys.argv[2])
    script, mission = load(path)
    if sys.argv[1] == "roundtrip":
        saved = save(script, mission)
        WORK.mkdir(parents=True, exist_ok=True)
        (WORK / f"{path.stem}.saved.json").write_bytes((json.dumps(saved, indent=1) + "\n").encode("utf-8"))
        diffs = differences(mission.root, saved)
        kinds = Counter(d[1] if d[1].startswith("only") or d[1].startswith("length") else "value" for d in diffs)
        print(f"{path.stem}: {len(diffs)} differences {dict(kinds)}; unanswered calls: {dict(script.unknown)}")
        for p, what in diffs:
            if not what.startswith("only in their save"):
                print(" ", p, what)
        return
    data = filled(script)
    out = Path(sys.argv[sys.argv.index("--out") + 1]) if "--out" in sys.argv else WORK / f"{path.stem}.loaded.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes((json.dumps(data, indent=1) + "\n").encode("utf-8"))
    unread = mission.unread()
    print(f"{path.stem}: {script.calls} calls; globals filled: {', '.join(sorted(data))}")
    print(f"unread keys ({len(unread)}):", " ".join(unread[:80]))
    print("type mismatches:", sum(mission.mismatch.values()), list(mission.mismatch.items())[:15])
    print("unanswered calls:", len(script.unknown), sorted(script.unknown.items(), key=lambda kv: -kv[1])[:60])
    print("struct lines not understood:", len(script.schema.unparsed), script.schema.unparsed[:5])
    print("globals read before set:", sorted(str(g) for g in script.globals.touched))
    print("wrote", out.relative_to(ROOT) if out.is_relative_to(ROOT) else out)


if __name__ == "__main__":
    main()
