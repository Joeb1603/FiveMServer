"""A small interpreter for the functions in Rockstar's GTA V script source that say which clothes go
together (stuff-for-claude/GTAV Source, kept out of the repo). Nothing is copied from the source:
its functions are read where they lie and run as they are, against our own dump of the game's
items, so the answers (which arms go with this jacket over that shirt, may this tie be worn with
that top) become data of ours. rockstar.py does the asking.

The language is plain: IF/ELIF/ELSE, SWITCH with fall-through, REPEAT, RETURN, assignments, calls,
comparisons on enum values. Enum constants come from the source's own ENUM blocks; anything the
interpreter doesn't know is a symbol that only equals itself, which is all a tag name or a model
name ever needs. Game natives are supplied by the caller as Python functions.
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "stuff-for-claude" / "GTAV Source" / "script" / "dev_ng"
# Preprocessor switches: the shipped PC game. FEATURE_* (content packs) count as present.
DEFINES = {"USE_TU_CHANGES": True, "USE_SP_DLC": False, "IS_DEBUG_BUILD": False, "USE_CLF_DLC": False, "USE_NRM_DLC": False,
           "IS_NEXTGEN_BUILD": True, "IS_JAPANESE_BUILD": False}

TOKEN = re.compile(r'''
    (?P<comment>//[^\n]*|/\*.*?\*/)
  | (?P<str>"(?:[^"\\\n]|\\.)*")
  | (?P<num>0[xX][0-9a-fA-F]+|\d+\.\d*(?:\.\d+)*|\.\d+|\d+)
  | (?P<id>[A-Za-z_][A-Za-z0-9_]*)
  | (?P<op><<|>>|<=|>=|!=|<>|\+@|-@|\+=|-=|\*=|/=|\+\+|--|[()\[\],=<>+\-*/&|^.:%!])
  | (?P<ws>\s+)
''', re.S | re.X)
ONE_LINE_IF = re.compile(r"#IF\s+(NOT\s+)?(\w+)(.*?)#\s*ENDIF", re.I)   # one typo writes `# ENDIF`
TRAILING_ENDIF = re.compile(r"^(.*\S)\s+#ENDIF\s*$", re.I)              # `CPRINTLN(...)   #ENDIF`
TIMESTEP = 0.0  # the frame time their `+@` and `-@` multiply by: no time passes here unless a tool sets it
ECHO = False    # dev: print their PRINTLN / CPRINTLN lines as the script runs (tools/carmod/online_probe.py)
SILENT = {"CPRINTLN", "PRINTLN", "PRINTSTRING", "PRINTINT", "PRINTNL", "CDEBUG1LN", "CDEBUG2LN", "CDEBUG3LN", "CERRORLN",
          "CWARNINGLN", "SCRIPT_ASSERT", "ASSERTLN", "CASSERTLN", "UNUSED_PARAMETER", "NET_PRINT", "NET_NL", "DEBUG_PRINTCALLSTACK"}
KEYWORDS_END = {"ENDIF", "ELIF", "ELSE", "ENDSWITCH", "CASE", "DEFAULT", "ENDREPEAT", "ENDWHILE", "ENDFOR",
                "ENDFUNC", "ENDPROC"}


class Sym(str):
    """A name the interpreter has no value for (a tag, a model, a debug channel): equal only to itself."""
    __slots__ = ()

    def __repr__(self):
        return f"<{str(self)}>"


def _fold(key):
    return key.lower() if isinstance(key, str) else key


class Struct(dict):
    """A script struct or array: fields and elements spring into being as 0. Field names ignore case,
    as every name in their language does (their code writes sData.eMenu and sdata.eMenu)."""

    def __init__(self, *args, **kwargs):
        super().__init__()
        for key, value in dict(*args, **kwargs).items():
            self[key] = value

    def __missing__(self, key):
        return 0

    def __getitem__(self, key):
        return super().__getitem__(_fold(key))

    def __setitem__(self, key, value):
        super().__setitem__(_fold(key), value)

    def __delitem__(self, key):
        super().__delitem__(_fold(key))

    def __contains__(self, key):
        return super().__contains__(_fold(key))

    def get(self, key, default=None):
        return super().get(_fold(key), default)

    def pop(self, key, *default):
        return super().pop(_fold(key), *default)

    def setdefault(self, key, default=None):
        return super().setdefault(_fold(key), default)

    def update(self, *args, **kwargs):
        for key, value in dict(*args, **kwargs).items():
            self[key] = value

    def blank(self):
        """An empty value of the same kind, for `copied` (a typed struct keeps its type: tools/heist/fmmc.py)."""
        return type(self)()


class Vec(Struct):
    """A script VECTOR (<<x, y, z>>). A value: assigning or passing one makes a copy."""

    def __init__(self, x=0.0, y=0.0, z=0.0):
        super().__init__(x=x, y=y, z=z)

    def copy(self):
        return Vec(self["x"], self["y"], self["z"])

    def __repr__(self):
        return f"<<{self['x']}, {self['y']}, {self['z']}>>"


def copied(value):
    """A value as the script language passes it: structs, arrays and vectors are values, so storing
    one (assigning it, returning it into a variable, passing it to a parameter that isn't `&`) makes
    a copy. Without this, two variables filled from the same global (GET_PED_COMP_DATA_FOR_ITEM_MP
    returns g_sTempCompData[0] for every item) would be one struct."""
    if isinstance(value, Vec):
        return value.copy()
    if isinstance(value, Struct):
        out = value.blank()
        for k, v in value.items():
            out[k] = copied(v)
        return out
    return value


def as_vec(value):
    """A Vec for anything that holds a vector: a Vec, a struct whose x/y/z were set one by one, or
    the 0 a vector variable holds before it is first written."""
    if isinstance(value, Vec):
        return value
    if isinstance(value, Struct) and set(value) <= {"x", "y", "z"}:
        return Vec(value["x"], value["y"], value["z"])
    if isinstance(value, (int, float)) and not isinstance(value, bool) and value == 0:
        return Vec()
    return None


class Cell:
    """Somewhere a value lives, so `&` parameters and natives with out-parameters can write to it."""
    __slots__ = ("holder", "key")

    def __init__(self, holder, key):
        self.holder, self.key = holder, key

    def get(self):
        return self.holder[self.key]

    def set(self, value):
        self.holder[self.key] = value


class ScriptError(Exception):
    pass


class _Return(Exception):
    def __init__(self, value):
        self.value = value


class _Break(Exception):
    pass


class _BreakLoop(Exception):
    """BREAKLOOP: out of the REPEAT / FOR / WHILE it is in (their BREAK only leaves a SWITCH)."""


class _Reloop(Exception):
    """RELOOP: on to the loop's next turn."""


def joaat(text: str) -> int:
    """The game's string hash (unsigned)."""
    h = 0
    for ch in text.lower().encode("utf-8"):
        h = (h + ch) & 0xFFFFFFFF
        h = (h + (h << 10)) & 0xFFFFFFFF
        h ^= h >> 6
    h = (h + (h << 3)) & 0xFFFFFFFF
    h ^= h >> 11
    h = (h + (h << 15)) & 0xFFFFFFFF
    return h


def signed_hash(text: str) -> int:
    """The game's string hash as the scripts see it (a signed 32-bit INT)."""
    h = joaat(text)
    return h - (1 << 32) if h >= (1 << 31) else h


def preprocess(lines: list) -> str:
    """Drop the branches of #IF blocks that the shipped game doesn't compile."""
    out, stack = [], []

    def switch(words: list) -> bool:
        negate = bool(words) and words[0].upper() == "NOT"
        name = (words[1] if negate else words[0]).upper() if words else ""
        return bool(DEFINES.get(name, name.startswith("FEATURE_") or name not in DEFINES and True)) != negate

    def inline(m) -> str:
        return m.group(3) if switch(((m.group(1) or "") + m.group(2)).split()) else ""

    expanded = []
    for line in lines:                                   # `code  #ENDIF` (a directive after code): two lines
        m = TRAILING_ENDIF.match(line)
        if m and not line.lstrip().startswith("#") and m.group(1).count('"') % 2 == 0 and "//" not in m.group(1):
            expanded += [m.group(1), "#ENDIF"]
        else:
            expanded.append(line)
    for line in expanded:
        if "#" in line and ONE_LINE_IF.search(line):     # `#IF X  code  #ENDIF` on one line
            line = ONE_LINE_IF.sub(inline, line)
        text = line.strip()
        low = text.lower()
        if low.startswith("#if"):
            words = text[3:].split("//")[0].split()
            negate = bool(words) and words[0].upper() == "NOT"
            name = (words[1] if negate else words[0]).upper() if words else ""
            value = DEFINES.get(name, name.startswith("FEATURE_") or name not in DEFINES and True)
            stack.append(bool(value) != negate)
            out.append("")
        elif low.startswith("#else"):
            stack[-1] = not stack[-1]
            out.append("")
        elif low.startswith("#endif"):
            if stack:                                    # an #ENDIF left over from a commented-out #IF
                stack.pop()
            rest = text[6:].split("//")[0]               # `#ENDIF )`: code after it still counts
            out.append(rest if all(stack) else "")
        else:
            out.append(line if all(stack) else "")
    return "\n".join(out)


def tokenize(text: str) -> list:
    tokens, pos = [], 0
    while pos < len(text):
        m = TOKEN.match(text, pos)
        if not m:
            raise ScriptError(f"can't read {text[pos:pos + 30]!r}")
        pos = m.end()
        kind = m.lastgroup
        if kind in ("comment", "ws"):
            continue
        value = m.group()
        if kind == "num":
            # `120.00.7307` (net_realty_details.sch) reads as 120.0, as a C float read stops at the second dot
            value = (int(value, 16) if value[:2].lower() == "0x"
                     else float(".".join(value.split(".")[:2])) if "." in value else int(value))
        elif kind == "str":
            value = value[1:-1]
        elif kind == "id":
            # their keywords ignore case (`BREAk` in net_realty_details.sch, `case 6` / `return 1.0` in net_MP_TV.sch)
            value = value.upper() if value.upper() in ("IF", "ELIF", "ELSE", "ENDIF", "AND", "OR", "NOT", "TRUE", "FALSE",
                                                       "BREAK", "CASE", "RETURN", "SWITCH", "ENDSWITCH", "DEFAULT",
                                                       "REPEAT", "ENDREPEAT", "WHILE", "ENDWHILE", "FOR", "ENDFOR",
                                                       "EXIT", "BREAKLOOP", "RELOOP", "TO") else value
        tokens.append((kind, value))
    return tokens


class Parser:
    """Tokens of one function -> (name, [(param name, by reference, default expr)], body)."""

    def __init__(self, tokens: list):
        self.t, self.i = tokens, 0

    def peek(self, offset: int = 0):
        return self.t[self.i + offset] if self.i + offset < len(self.t) else ("end", None)

    def take(self):
        token = self.t[self.i]
        self.i += 1
        return token

    def expect(self, value):
        token = self.take()
        if token[1] != value:
            raise ScriptError(f"expected {value!r}, found {token[1]!r} near token {self.i}")

    def at(self, value) -> bool:
        return self.peek()[1] == value and self.peek()[0] != "str"

    def function(self):
        if self.take()[1] == "FUNC":
            self.take()                      # return type
        name = self.take()[1]
        self.expect("(")
        params = []
        while not self.at(")"):
            self.take()                      # type
            by_ref = self.at("&")
            if by_ref:
                self.take()
            pname = self.take()[1]
            while self.at("["):              # array parameter
                while not self.at("]"):
                    self.take()
                self.take()
            default = None
            if self.at("="):
                self.take()
                default = self.expression()
            params.append((pname, by_ref, default))
            if self.at(","):
                self.take()
        self.expect(")")
        body = self.block()
        return name, params, body

    def block(self) -> list:
        statements = []
        while self.peek()[0] != "end" and not (self.peek()[0] == "id" and self.peek()[1] in KEYWORDS_END):
            statements.append(self.statement())
        return statements

    def statement(self):
        kind, value = self.peek()
        if kind == "op" and value in ("++", "--"):      # ++slot
            self.take()
            return ("assign", self.postfix(), "+=" if value == "++" else "-=", ("num", 1))
        if kind != "id":
            raise ScriptError(f"a statement can't start with {value!r}")
        if value in ("CONST_INT", "CONST_FLOAT"):        # a local constant: a variable that is never written
            self.take()
            name = self.take()[1]
            return ("declare", [(name, self.expression(), False)])
        if value == "IF":
            self.take()
            arms = [(self.expression(), self.block())]
            otherwise = []
            while self.at("ELIF"):
                self.take()
                arms.append((self.expression(), self.block()))
            if self.at("ELSE"):
                self.take()
                otherwise = self.block()
            self.expect("ENDIF")
            return ("if", arms, otherwise)
        if value == "SWITCH":
            self.take()
            subject = self.expression()
            parts = []                       # ("case", expr) | ("default",) | ("do", statement)
            while not self.at("ENDSWITCH"):
                if self.at("CASE"):
                    self.take()
                    parts.append(("case", self.expression()))
                elif self.at("DEFAULT"):
                    self.take()
                    parts.append(("default",))
                else:
                    parts.append(("do", self.statement()))
            self.take()
            return ("switch", subject, parts)
        if value == "REPEAT":
            self.take()
            count = self.expression()
            var = self.take()[1]
            body = self.block()
            self.expect("ENDREPEAT")
            return ("repeat", count, var, body)
        if value == "WHILE":
            self.take()
            condition = self.expression()
            body = self.block()
            self.expect("ENDWHILE")
            return ("while", condition, body)
        if value == "FOR":
            self.take()
            var = self.take()[1]
            self.expect("=")
            first = self.expression()
            self.expect("TO")
            last = self.expression()
            body = self.block()
            self.expect("ENDFOR")
            return ("for", var, first, last, body)
        if value == "RETURN":
            self.take()
            return ("return", self.expression())
        if value == "EXIT":
            self.take()
            return ("return", None)
        if value == "BREAK":
            self.take()
            return ("break",)
        if value in ("BREAKLOOP", "RELOOP"):
            self.take()
            return (value.lower(),)
        if value == "FALLTHRU":              # explicit fall-through into the next CASE: what SWITCH does anyway
            self.take()
            return ("do", ("num", 0))
        if value == "CALL":                  # CALL fp(args): through a function pointer held in a variable
            return ("do", self.postfix())
        nxt = self.peek(1)
        if nxt[0] == "id" and nxt[1] not in ("AND", "OR"):      # TYPE name [= expr] [, name ...]
            self.take()
            declared = []
            while True:
                name = self.take()[1]
                dims = []                    # each dimension's size expression (None: not given)
                while self.at("["):
                    self.take()
                    mark, size = self.i, None
                    if not self.at("]"):
                        try:
                            size = self.expression()
                        except (ScriptError, IndexError):
                            self.i = mark
                    while not self.at("]"):
                        self.take()
                    self.take()
                    dims.append(size)
                is_array = bool(dims)
                init = None
                if self.at("="):
                    self.take()
                    init = self.expression()
                # (name, init, kind, declared type, array depth): the last two for Script.typed
                declared.append((name, init, "vec" if value.upper() == "VECTOR" and not is_array else
                                 is_array or value[:1].islower() or "STRUCT" in value.upper(), value, dims))
                if not self.at(","):
                    break
                self.take()
            return ("declare", declared)
        target = self.postfix()
        if self.peek()[1] in ("=", "+=", "-=", "*=", "/="):
            op = self.take()[1]
            return ("assign", target, op, self.expression())
        if self.peek()[1] in ("++", "--") and target[0] != "call":   # after a call it starts the next line
            op = self.take()[1]
            return ("assign", target, "+=" if op == "++" else "-=", ("num", 1))
        return ("do", target)

    # expressions, loosest first
    def expression(self):
        left = self.conjunction()
        while self.at("OR"):
            self.take()
            left = ("or", left, self.conjunction())
        return left

    def conjunction(self):
        left = self.negation()
        while self.at("AND"):
            self.take()
            left = ("and", left, self.negation())
        return left

    def negation(self):
        if self.at("NOT"):
            self.take()
            return ("not", self.negation())
        return self.comparison()

    def comparison(self):
        left = self.sum()
        while self.peek()[0] == "op" and self.peek()[1] in ("=", "!=", "<>", "<", ">", "<=", ">="):
            op = self.take()[1]
            left = ("cmp", op, left, self.sum())
        return left

    def sum(self):
        left = self.product()
        while self.peek()[0] == "op" and self.peek()[1] in ("+", "-", "|", "&", "^", "+@", "-@"):
            op = self.take()[1]
            left = ("math", op, left, self.product())
        return left

    def product(self):
        left = self.unary()
        while self.peek()[0] == "op" and self.peek()[1] in ("*", "/", "%"):
            op = self.take()[1]
            left = ("math", op, left, self.unary())
        return left

    def unary(self):
        if self.peek() == ("op", "-"):
            self.take()
            return ("math", "-", ("num", 0), self.unary())
        if self.peek() == ("op", "!"):
            self.take()
            return ("not", self.unary())
        return self.postfix()

    def postfix(self):
        kind, value = self.take()
        if kind == "num":
            return ("num", value)
        if kind == "str":
            return ("str", value)
        if kind == "op" and value == "(":
            inner = self.expression()
            self.expect(")")
            return inner
        if kind == "op" and value == "<<":
            parts = []
            for closing in (",", ",", ">>"):
                parts.append(self.expression())
                self.expect(closing)
            return ("vec", parts[0], parts[1], parts[2])
        if kind != "id":
            raise ScriptError(f"unexpected {value!r} in an expression")
        if value == "CALL":
            # CALL fp(args) / CALL sData.fpX(args): through a function pointer in a variable or a field
            target = ("name", self.take()[1])
            while self.at("."):
                self.take()
                target = ("field", target, self.take()[1])
            self.expect("(")
            args = []
            while not self.at(")"):
                args.append(self.expression())
                if self.at(","):
                    self.take()
            self.take()
            return ("callptr", target, args)
        if value == "TRUE":
            return ("num", True)
        if value == "FALSE":
            return ("num", False)
        if self.at("("):
            self.take()
            args = []
            while not self.at(")"):
                args.append(self.expression())
                if self.at(","):
                    self.take()
            self.take()
            node = ("call", value, args)
        else:
            node = ("name", value)
        while self.peek()[0] == "op" and self.peek()[1] in (".", "["):
            if self.take()[1] == ".":
                node = ("field", node, self.take()[1])
            else:
                index = self.expression()
                self.expect("]")
                node = ("index", node, index)
        return node


class Env(dict):
    """A function's local variables. The script language ignores case in names, and their code
    relies on it (eCurrentJBIB declared, eCurrentJbib read a few lines on)."""

    def __getitem__(self, key):
        return super().__getitem__(key.lower())

    def __setitem__(self, key, value):
        super().__setitem__(key.lower(), value)

    def __contains__(self, key):
        return isinstance(key, str) and super().__contains__(key.lower())

    def get(self, key, default=None):
        return super().get(key.lower(), default)


class NameSet(set):
    """A set of variable names that ignores case (their code declares sData and writes sdata)."""

    def __init__(self, names=()):
        super().__init__(n.lower() for n in names)

    def add(self, name):
        super().add(name.lower())

    def update(self, *groups):
        for group in groups:
            for name in group:
                self.add(name)

    def __contains__(self, name):
        return isinstance(name, str) and super().__contains__(name.lower())


class Globals(Struct):
    """Global variables, by name in any case (as Env)."""

    def __getitem__(self, key):
        return super().__getitem__(key.lower() if isinstance(key, str) else key)

    def __setitem__(self, key, value):
        super().__setitem__(key.lower() if isinstance(key, str) else key, value)

    def __contains__(self, key):
        return super().__contains__(key.lower() if isinstance(key, str) else key)

    def get(self, key, default=None):
        return super().get(key.lower() if isinstance(key, str) else key, default)


class Script:
    """The source files, their functions found by name, parsed on first use and run on demand."""

    def __init__(self, files: list, enum_files: list, natives: dict):
        self.lines, self.where = {}, {}
        for rel in files:
            lines = (SOURCE / rel).read_text(encoding="latin-1").splitlines()
            self.lines[rel] = lines
            start = None
            for number, line in enumerate(lines):
                m = re.match(r"\s*(?:FUNC\s+\w+|PROC)\s+(\w+)\s*\(", line)
                if m and start is None:
                    start = (m.group(1), number)
                elif start and re.match(r"\s*(ENDFUNC|ENDPROC)\b", line):
                    self.where.setdefault(start[0], (rel, start[1], number))
                    start = None
        self.enums = {}
        self.const_names = {}            # CONST_INT X HASH("name") -> "name" (restriction tags)
        self.hash_names = {}             # hash -> the game name an enum entry was the HASH() of
        for rel in enum_files:
            self.read_enums((SOURCE / rel).read_text(encoding="latin-1"))
        self.natives = natives
        self.parsed = {}
        self.globals = Globals()
        self.script_globals = NameSet()  # names of script-level variables (not g_...) kept between calls
        self.calls = 0
        self.fallback = None             # (name, args) -> value for a call to nothing known (else an error)
        self.typed = None                # (type name, array depth) -> a declared variable's starting value, or None

    def read_enums(self, text: str) -> None:
        """Every ENUM block: names count up from 0, or from wherever an entry says `= n`. And every
        CONST_INT."""
        text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)   # a commented-out block of old constants
        for name, value in re.findall(r"^\s*CONST_INT\s+(\w+)\s+(-?\d+)", text, re.M):
            self.enums.setdefault(name, int(value))
        for name, value in re.findall(r'^\s*CONST_INT\s+(\w+)\s+HASH\s*\(\s*"([^"]*)"\s*\)', text, re.M):
            self.const_names.setdefault(name, value)     # a tag constant: the tag's own name
        blocks = re.findall(r"^\s*((?:STRICT_|HASH_)?ENUM)\s+\w+(.*?)^\s*ENDENUM", preprocess(text.splitlines()), re.S | re.M)
        for kind, block in blocks:
            value = 0
            for entry in re.sub(r"//[^\n]*|/\*.*?\*/", "", block, flags=re.S).split(","):
                entry = entry.strip()
                if not entry:
                    continue
                name, _, given = entry.partition("=")
                name, given = name.strip(), given.strip()
                hashed = re.fullmatch(r'HASH\s*\(\s*"([^"]*)"\s*\)', given)
                if hashed:                       # weapons, attachments, ammo types: the hash of a game name
                    value = signed_hash(hashed.group(1))
                    self.hash_names.setdefault(value, hashed.group(1))
                elif given:
                    value = self.const_value(given, value)
                elif kind == "HASH_ENUM":        # every entry is the hash of its own name
                    value = signed_hash(name)
                    self.hash_names.setdefault(value, name)
                if re.fullmatch(r"\w+", name):
                    self.enums.setdefault(name, value)
                    value += 1

    def const_value(self, text: str, fallback):
        """An enum entry's or constant's given value: a number, another constant, or simple arithmetic
        on those (`TATTOO_MP_FM_MTD_36 +1`, `((MAX_NUMBER_OF_TATTOOS/32) + 1)`). Anything else: fallback."""
        try:
            return int(text, 0)
        except ValueError:
            pass
        if text in self.enums:
            return self.enums[text]
        expr = re.sub(r"\b0[xX][0-9a-fA-F]+\b", lambda m: str(int(m.group(0), 16)), text)
        unknown = []

        def name(m):
            value = self.enums.get(m.group(0))
            if not isinstance(value, int):
                unknown.append(m.group(0))
                return "0"
            return str(value)

        expr = re.sub(r"[A-Za-z_]\w*", name, expr)
        if unknown or not re.fullmatch(r"[\d\s+\-*/()]+", expr):
            return fallback
        try:
            return int(eval(expr.replace("/", "//"), {"__builtins__": {}}))   # digits and + - * / ( ) only
        except (SyntaxError, ZeroDivisionError, TypeError):
            return fallback

    def resolve_consts(self, files: list) -> None:
        """CONST_INTs whose value is an expression on other constants (read_enums takes plain numbers only)."""
        pending = []
        for rel in files:
            text = (SOURCE / rel).read_text(encoding="latin-1")
            pending += re.findall(r"^\s*CONST_INT\s+(\w+)\s+(.*?)\s*(?://.*)?$", text, re.M)
        for _ in range(4):
            for name, given in pending:
                if name not in self.enums:
                    value = self.const_value(given.strip(), None)
                    if value is not None:
                        self.enums[name] = value

    def function(self, name: str):
        if name not in self.parsed:
            rel, start, end = self.where[name]
            tokens = tokenize(preprocess(self.lines[rel][start:end]))
            try:
                self.parsed[name] = Parser(tokens).function()
            except (ScriptError, IndexError) as e:
                raise ScriptError(f"{name} ({rel}:{start + 1}): {e}")
        return self.parsed[name]

    def call(self, name: str, *args):
        """Run a script function (or a native) with Python values."""
        return self.invoke(name, [(a, None) for a in args])

    def invoke(self, name: str, args: list):
        """args: [(value, Cell or None)]."""
        self.calls += 1
        if name in self.natives:
            return self.natives[name](self, [a[0] if a else 0 for a in args], [a[1] if a else None for a in args])
        if name not in self.where:
            if self.fallback is not None:
                return self.fallback(name, args)
            raise ScriptError(f"no function or native called {name}")
        _, params, body = self.function(name)
        env = Env()
        for index, (pname, by_ref, default) in enumerate(params):
            if index < len(args) and args[index] is not None:
                value, cell = args[index]
                if by_ref and cell is not None:
                    env[pname] = cell
                    continue
            elif default is not None:
                value = self.value(default, env)
            else:
                value = 0
            env[pname] = Cell({0: copied(value)}, 0)
        try:
            self.run(body, env)
        except _Return as r:
            return r.value
        return 0

    # ---- running ---------------------------------------------------------------------------------------

    def run(self, statements: list, env: dict) -> None:
        for s in statements:
            kind = s[0]
            if kind == "if":
                for condition, body in s[1]:
                    if self.value(condition, env):
                        self.run(body, env)
                        break
                else:
                    self.run(s[2], env)
            elif kind == "assign":
                cell = self.cell(s[1], env)
                value = self.value(s[3], env)
                if s[2] == "+=" and (isinstance(value, str) or isinstance(cell.get(), str)):
                    cell.set(f"{cell.get() or ''}{value}")
                elif s[2] == "=":
                    cell.set(copied(value))
                else:
                    cell.set(self.arith(s[2][0], cell.get(), value))
            elif kind == "return":
                raise _Return(self.value(s[1], env) if s[1] is not None else None)
            elif kind == "do":
                self.value(s[1], env)
            elif kind == "declare":
                for entry in s[1]:
                    name, init, is_struct = entry[:3]
                    start = None
                    if init is None and self.typed is not None and len(entry) > 3:
                        start = self.typed(entry[3], entry[4])      # the type's own starting value, or None
                    if start is None:
                        start = self.value(init, env) if init is not None else Vec() if is_struct == "vec" else \
                            Struct() if is_struct else 0
                    env[name] = Cell({0: copied(start)}, 0)
            elif kind == "switch":
                subject = self.value(s[1], env)
                running = False
                try:
                    for attempt in ("case", "default"):      # a matching CASE first; DEFAULT only if none
                        for part in s[2]:
                            if part[0] == "do":
                                if running:
                                    self.run([part[1]], env)
                            elif not running:
                                running = (part[0] == "case" and attempt == "case" and self.same(subject, self.value(part[1], env))) \
                                    or (part[0] == "default" and attempt == "default")
                        if running:
                            break
                except _Break:
                    pass
            elif kind == "repeat":
                cell = self.cell(("name", s[2]), env)
                try:
                    for n in range(int(self.value(s[1], env))):
                        cell.set(n)
                        try:
                            self.run(s[3], env)
                        except _Reloop:
                            pass
                except _BreakLoop:
                    pass
            elif kind == "for":
                cell = self.cell(("name", s[1]), env)
                try:
                    for n in range(int(self.value(s[2], env)), int(self.value(s[3], env)) + 1):
                        cell.set(n)
                        try:
                            self.run(s[4], env)
                        except _Reloop:
                            pass
                except _BreakLoop:
                    pass
            elif kind == "while":
                guard = 0
                try:
                    while self.value(s[1], env):
                        try:
                            self.run(s[2], env)
                        except _Reloop:
                            pass
                        guard += 1
                        if guard > 100000:
                            raise ScriptError("a WHILE loop didn't end")
                except _BreakLoop:
                    pass
            elif kind == "break":
                raise _Break()
            elif kind == "breakloop":
                raise _BreakLoop()
            elif kind == "reloop":
                raise _Reloop()

    def cell(self, node, env: dict) -> Cell:
        if node[0] == "name":
            name = node[1]
            if name in env:
                return env[name]
            if name[:2].lower() == "g_" or name in self.script_globals:
                return Cell(self.globals, name)
            env[name] = Cell({0: 0}, 0)      # used before being declared in a branch we skipped
            return env[name]
        if node[0] in ("field", "index"):
            holder = self.cell(node[1], env)
            inner = holder.get()
            if not isinstance(inner, Struct):
                inner = Struct()
                holder.set(inner)
            if node[0] == "field":
                return Cell(inner, node[2].lower() if node[2] in ("X", "Y", "Z") else node[2])
            return Cell(inner, self.value(node[2], env))
        raise ScriptError(f"can't assign to {node[0]}")

    @staticmethod
    def arith(op: str, a, b):
        if isinstance(a, Sym) or isinstance(b, Sym):
            raise ScriptError(f"can't do {a!r} {op} {b!r}")
        if op in ("+@", "-@"):                       # their "per second" operators: b times the frame's time
            return a + (b if op == "+@" else -b) * TIMESTEP
        if isinstance(a, Struct) or isinstance(b, Struct):       # vector maths
            va, vb = as_vec(a), as_vec(b)
            if op in ("+", "-"):                     # a number added to a vector goes on every component
                if va is not None and isinstance(b, (int, float)) and not isinstance(b, bool):
                    vb = Vec(b, b, b)
                elif vb is not None and isinstance(a, (int, float)) and not isinstance(a, bool):
                    va = Vec(a, a, a)
            if op in ("+", "-") and va is not None and vb is not None:
                sign = 1 if op == "+" else -1
                return Vec(va["x"] + sign * vb["x"], va["y"] + sign * vb["y"], va["z"] + sign * vb["z"])
            if op == "*" and isinstance(a, Struct) and isinstance(b, Struct) and va is not None and vb is not None:
                return Vec(*(va[k] * vb[k] for k in "xyz"))      # (component by component)
            if op in ("*", "/") and va is not None and isinstance(b, (int, float)):
                return Vec(*(va[k] * b if op == "*" else va[k] / b for k in "xyz"))
            if op == "*" and vb is not None and isinstance(a, (int, float)):
                return Vec(*(vb[k] * a for k in "xyz"))
            raise ScriptError(f"can't do {a!r} {op} {b!r}")
        if op == "+" and (isinstance(a, str) or isinstance(b, str)):
            return f"{a}{b}"                 # text labels are built by appending numbers
        return a + b if op == "+" else a - b if op == "-" else a * b if op == "*" else a | b if op == "|" else \
            a ^ b if op == "^" else a & b if op == "&" else a % b if op == "%" else (a // b if isinstance(a, int) and isinstance(b, int) else a / b)

    @staticmethod
    def same(a, b) -> bool:
        if isinstance(a, Sym) or isinstance(b, Sym):     # names ignore case in their language (`bifta` = BIFTA)
            return isinstance(a, Sym) and isinstance(b, Sym) and str(a).upper() == str(b).upper()
        return a == b

    def value(self, node, env: dict):
        kind = node[0]
        if kind == "num" or kind == "str":
            return node[1]
        if kind == "name":
            name = node[1]
            if name in env:
                return env[name].get()
            if name in self.enums:
                return self.enums[name]
            if name[:2].lower() == "g_" or name in self.script_globals:
                return self.globals[name]
            return Sym(name)
        if kind == "vec":
            return Vec(*(self.value(part, env) for part in node[1:]))
        if kind == "cmp":
            a, b = self.value(node[2], env), self.value(node[3], env)
            op = node[1]
            if op == "=":
                return self.same(a, b)
            if op in ("!=", "<>"):
                return not self.same(a, b)
            if isinstance(a, Sym) or isinstance(b, Sym):
                raise ScriptError(f"can't order {a!r} {op} {b!r}: an enum the interpreter has no value for")
            return a < b if op == "<" else a > b if op == ">" else a <= b if op == "<=" else a >= b
        if kind == "or":
            return bool(self.value(node[1], env)) or bool(self.value(node[2], env))
        if kind == "and":
            return bool(self.value(node[1], env)) and bool(self.value(node[2], env))
        if kind == "not":
            return not self.value(node[1], env)
        if kind == "callptr":
            target = self.value(node[1], env)
            if node[1][0] == "name" and node[1][1] not in env and not node[1][1].startswith("g_"):
                target = None                # an unknown name evaluates to itself: not a pointer
            if not target or not isinstance(target, str):
                raise ScriptError(f"CALL through {node[1]}, which holds nothing")
            return self.value(("call", str(target), node[2]), env)
        if kind == "call":
            if node[1] in SILENT:
                if ECHO and node[1] in ("PRINTLN", "CPRINTLN"):     # dev: show their debug lines
                    try:
                        print("  [their PRINTLN]", "".join(str(self.value(a, env)) for a in node[2]))
                    except Exception:            # noqa: BLE001 - a debug line that can't be worked out is skipped
                        pass
                return 0                     # debug output: its arguments aren't worth working out
            args = []
            for arg in node[2]:
                if arg == ("name", "DEFAULT"):       # DEFAULT in a call: leave that parameter at its default
                    args.append(None)
                    continue
                cell = None
                base = arg
                while base[0] in ("field", "index"):
                    base = base[1]
                if arg[0] in ("name", "field", "index") and base[0] == "name" and                         (base[1] in env or base[1][:2].lower() == "g_" or base[1] in self.script_globals):
                    cell = self.cell(arg, env)
                args.append((cell.get() if cell else self.value(arg, env), cell))
            return self.invoke(node[1], args)
        if kind == "math":
            a, b = self.value(node[2], env), self.value(node[3], env)
            op = node[1]
            return self.arith(op, a, b)
        if kind in ("field", "index"):
            return self.cell(node, env).get()
        raise ScriptError(f"can't evaluate {kind}")
