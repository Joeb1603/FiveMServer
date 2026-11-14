"""Ask Rockstar's own hold-up scripts about the stores that can be robbed.

    python tools/robbery/rockstar.py holdups          the 20 stores of GTA Online's hold-ups -> rs_holdups.json
    python tools/robbery/rockstar.py probe NAME [args]   call one of their functions and print what it gives

Nothing is copied from the source (stuff-for-claude/GTAV Source, not part of the repo):
tools/clothing/rscript.py runs their functions as they are, and this module supplies the natives they
call. The answers are stored as our own JSON next to this file, which build.py turns into the
resource's data.

What is asked: where each store's till scene sits, how its clerk looks and sounds by day and by night,
where he runs to cower, how likely he is to fight, the store / behind-the-counter / back-room boxes,
the doors, what he is armed with when he fights, and the Online tunables for cash and cooldown.
"""
import json
import math
import re
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rscript  # noqa: E402
from rscript import Script, Struct, Sym, Vec, as_vec, signed_hash  # noqa: E402

HOLD_UP = "multiplayer/scripts/modes/freemode/Ambient/AM_HOLD_UP.sc"
FILES = [HOLD_UP, "multiplayer/include/public/net_hold_ups.sch"]
ENUM_FILES = ["multiplayer/globals/MP_globals_ambience_definitions.sch", "core/game/data/weapon_enums.sch", HOLD_UP,
              "multiplayer/include/public/net_hold_ups.sch"]
TUNABLES = "multiplayer/globals/MP_globals_Tunables.sch"
TUNABLE_NAMES = ("fearnings_Low_Hold_Ups_modifier", "fearnings_High_Hold_Ups_modifier", "iHoldUpCashRewardCap",
                 "igb_smashandgrab_store_cooldown", "fAiHealthModifier")
# Variables their script keeps at script level (not g_...), which its functions read and write.
SCRIPT_VARS = ("scenePosition", "sceneRotation", "StaffModel", "vRegStaff", "vBackRoomCower", "fBackRoomCowerHeading",
               "iRegStaffAttackChance", "iStaffDraw", "iStaffTexture", "vCashBagPos", "fCashBagHeading", "vTillPos",
               "fTillHeading", "ArtTill", "interiorID", "iRoomHashMain", "iRoomHashMain2", "iRoomHashBack",
               "vStoreBlipLocation", "vDoorCoord", "vStoreMin", "vStoreMax", "fStoreWidth", "vBackRoomMin",
               "vBackRoomMax", "fBackRoomWidth", "serverBD", "shopSnacks", "playerBD", "MPGlobalsAmbience")
KINDS = {"SHOP247": "247", "LIQUOR": "liquor", "GAS": "gas"}


class HoldUpScript(Script):
    """Their script, with anything it calls that we have no answer for counted and answered 0."""

    def __init__(self, *args):
        super().__init__(*args)
        self.unknown = Counter()

    def invoke(self, name, args):
        if name not in self.natives and name not in self.where:
            self.unknown[name] += 1
            return 0
        return super().invoke(name, args)


def vec(value) -> list:
    v = as_vec(value)
    return [round(v["x"], 4), round(v["y"], 4), round(v["z"], 4)] if v is not None else [0.0, 0.0, 0.0]


def unsigned(value) -> int:
    return int(value) & 0xFFFFFFFF


class HoldUps:
    def __init__(self):
        self.day = True
        self.hours = None            # the hours their script calls daytime for the store being asked about
        self.interior = None         # the interior type it looked the store up by
        self.hides = []              # map objects it hides (the till the scene replaces)
        self.random = []             # answers queued for GET_RANDOM_INT_IN_RANGE
        self.ranges = []             # the ranges it rolled in while we watched
        self.given = []              # weapons it handed out while we watched
        self.script = HoldUpScript(FILES, ENUM_FILES, self.natives())
        self.script.enums["NULL"] = 0
        self.script.script_globals.update(SCRIPT_VARS)
        self.enums = self.script.enums
        self.points = sorted((v, k) for k, v in self.enums.items() if k.startswith("eCRIM_HUP_") and v >= 0
                             and k.split("_")[2] in KINDS)
        self.tunables = self.load_tunables()
        self.initialisers()

    # ---- the game's online tunables: their defaults are in the source ------------------------------------

    def load_tunables(self) -> Struct:
        text = (rscript.SOURCE / TUNABLES).read_text(encoding="latin-1")
        body = text[text.index("STRUCT g_structMPScriptTunables"):]
        tunables = Struct()
        pattern = re.compile(r"^\s*(INT|FLOAT|BOOL)\s+(\w+)\s*=\s*([^\s/]+)", re.M)
        for kind, name, value in pattern.findall(rscript.preprocess(body.splitlines())):
            if kind == "BOOL":
                tunables[name] = value.upper() == "TRUE"
            else:
                try:
                    tunables[name] = float(value) if kind == "FLOAT" else int(value, 0)
                except ValueError:
                    tunables[name] = self.enums.get(value, 0)
        self.script.globals["g_sMPTunables"] = tunables
        return tunables

    def initialisers(self) -> None:
        """The values their script gives its own variables where it declares them (`MODEL_NAMES ArtTill = x`)."""
        lines = self.script.lines[HOLD_UP]
        first = min(start for rel, start, _ in self.script.where.values() if rel == HOLD_UP)
        pattern = re.compile(r"^(?:INT|FLOAT|MODEL_NAMES)\s+(\w+)\s*=\s*([\w.\-]+)\s*(?://.*)?$")
        for line in lines[:first]:
            m = pattern.match(line.strip())
            if m and m.group(1) in SCRIPT_VARS:
                text = m.group(2)
                try:
                    value = float(text) if "." in text else int(text)
                except ValueError:
                    value = self.enums.get(text, Sym(text))
                self.script.globals[m.group(1)] = value

    # ---- natives -----------------------------------------------------------------------------------------

    def natives(self) -> dict:
        def const(value):
            return lambda script, v, c: value

        def first(script, v, c):
            return v[0]

        def second(script, v, c):
            return v[1]

        def offset(script, v, c):
            origin, heading, off = as_vec(v[0]), math.radians(v[1]), as_vec(v[2])
            cos, sin = math.cos(heading), math.sin(heading)
            return Vec(origin["x"] + off["x"] * cos - off["y"] * sin, origin["y"] + off["x"] * sin + off["y"] * cos,
                       origin["z"] + off["z"])

        def daytime(script, v, c):
            self.hours = [int(v[0]), int(v[1])]
            return self.day

        def interior(script, v, c):
            self.interior = str(v[1])
            return 1

        def hide(script, v, c):
            self.hides.append({"pos": vec(v[0]), "radius": round(float(v[1]), 3), "model": str(v[2])})
            return 0

        def rand(script, v, c):
            self.ranges.append([int(v[0]), int(v[1])])
            return self.random.pop(0) if self.random else int(v[0])

        def give(script, v, c):
            self.given.append(v[1])
            return 0

        def hashed(script, v, c):
            return signed_hash(str(v[0]))

        return {
            "GET_NEAREST_HOLD_UP_AREA_LOOP": const(True),       # the store is the one we set
            "IS_TIME_BETWEEN_THESE_HOURS": daytime,
            "GET_OFFSET_FROM_COORD_AND_HEADING_IN_WORLD_COORDS": offset,
            # Where the scene's animations start is only known to the game: dump.py asks it.
            "GET_ANIM_INITIAL_OFFSET_POSITION": const(Vec()), "GET_ANIM_INITIAL_OFFSET_ROTATION": const(Vec()),
            "GET_INTERIOR_AT_COORDS_WITH_TYPE": interior,
            "NETWORK_IS_HOST_OF_THIS_SCRIPT": const(True),
            "IS_BIT_SET": const(False), "CREATE_MODEL_HIDE": hide,
            "GET_RANDOM_INT_IN_RANGE": rand, "GIVE_DELAYED_WEAPON_TO_PED": give,
            "HASH": hashed, "GET_HASH_KEY": hashed,
            "ENUM_TO_INT": first, "INT_TO_ENUM": second, "NET_TO_PED": first, "TO_FLOAT": first,
            "ROUND": lambda script, v, c: int(math.floor(v[0] + 0.5)),
        }

    # ---- helpers -----------------------------------------------------------------------------------------

    def run(self, name, *args):
        """Call a function; a Cell among the arguments is passed by reference (`&` parameters)."""
        return self.script.invoke(name, [(a.get(), a) if isinstance(a, rscript.Cell) else (a, None) for a in args])

    @staticmethod
    def ref(value=None):
        return rscript.Cell({0: Struct() if value is None else value}, 0)

    def weapon_name(self, value) -> str:
        if isinstance(value, Sym):
            return str(value)
        return self.script.hash_names.get(value) or f"0x{unsigned(value):08X}"

    def box(self, function: str, point: int):
        """One of their angled areas (two points and a width), or None where the store has none."""
        low, high, width = self.ref(Vec()), self.ref(Vec()), self.ref(0.0)
        self.run(function, point, low, high, width)
        if not width.get():
            return None
        return {"a": vec(low.get()), "b": vec(high.get()), "width": round(float(width.get()), 3)}

    # ---- what the tool asks ------------------------------------------------------------------------------

    def look(self, point: int, day: bool) -> dict:
        """Their store set-up for one store at one time of day."""
        g = self.script.globals
        self.day, self.hours, self.interior, self.hides = day, None, None, []
        for name in SCRIPT_VARS:
            if name not in ("StaffModel", "ArtTill", "iRegStaffAttackChance"):
                g[name] = Struct() if name in ("iStaffDraw", "iStaffTexture", "serverBD", "shopSnacks", "playerBD",
                                               "MPGlobalsAmbience") else 0
        g["shopSnacks"]["NearestHoldUpPoint"] = point
        if not self.script.call("GOT_NEAREST_STORE_DATA"):
            raise SystemExit(f"their store set-up refused point {point}")
        server = g["serverBD"]
        return {
            "scenePos": vec(g["scenePosition"]), "sceneRot": vec(g["sceneRotation"]),
            "model": str(g["StaffModel"]), "attackChance": int(g["iRegStaffAttackChance"]),
            "cower": vec(g["vBackRoomCower"]) + [round(float(g["fBackRoomCowerHeading"]), 3)],
            "look": [[int(g["iStaffDraw"][i]), int(g["iStaffTexture"][i])] for i in range(5)],
            "voice": str(server["tlStaffAmbientVoice"]), "speaker": str(server["tlStaffVoice"]),
            "hours": self.hours, "interior": self.interior,
            "rooms": [unsigned(g[name]) if g[name] != -1 else 0 for name in ("iRoomHashMain", "iRoomHashMain2", "iRoomHashBack")],
            "blip": vec(g["vStoreBlipLocation"]), "door": vec(g["vDoorCoord"]),
            "store": {"a": vec(g["vStoreMin"]), "b": vec(g["vStoreMax"]), "width": round(float(g["fStoreWidth"]), 3)},
            "backRoom": {"a": vec(g["vBackRoomMin"]), "b": vec(g["vBackRoomMax"]), "width": round(float(g["fBackRoomWidth"]), 3)},
            "hides": self.hides,
        }

    def store(self, point: int, key: str) -> dict:
        day, night = self.look(point, True), self.look(point, False)
        shared = {k: v for k, v in day.items() if k not in ("look", "voice", "speaker")}
        for name, value in shared.items():
            if night[name] != value:
                raise SystemExit(f"{key}: {name} differs between day and night")
        doors = []
        hashes, models, coords = self.ref(), self.ref(), self.ref()
        self.run("HOLD_UP_DOOR_DETAILS", point, hashes, models, coords)
        for index in sorted(models.get()):
            doors.append({"model": str(models.get()[index]), "pos": vec(coords.get()[index])})
        return {
            "key": key, "kind": KINDS[key.split("_")[2]], **shared,
            "day": {k: day[k] for k in ("look", "voice", "speaker")},
            "night": {k: night[k] for k in ("look", "voice", "speaker")},
            "extraArea": self.box("HOLD_UP_DETAILS_EXTRA_AREA", point),
            "counter": self.box("HOLD_UP_DETAILS_BEHIND_COUNTER", point),
            "doors": doors,
        }

    def weapons(self) -> list:
        """What the clerk is armed with for every value of their roll, and the accuracy range that goes with it."""
        g = self.script.globals
        rolls = []
        probe = 0
        while True:
            self.random, self.ranges, self.given = [probe], [], []
            g["serverBD"], g["shopSnacks"] = Struct(), Struct()
            self.script.call("SETUP_STAFF_TO_ATTACK")
            sides = self.ranges[0][1]
            rolls.append({"weapon": self.weapon_name(self.given[0]), "accuracy": self.ranges[1]})
            probe += 1
            if probe >= sides:
                return rolls

    def models(self) -> dict:
        return {name: str(self.script.call("GET_HOLD_UP_MODEL", self.enums[enum]))
                for name, enum in (("staff", "HUP_MODEL_STAFF"), ("bag", "HUP_MODEL_CASH_BAG"), ("till", "HUP_MODEL_TILL"))}


def write(name: str, data) -> None:
    (HERE / name).write_text(json.dumps(data, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    print(f"wrote {name}")


def cmd_holdups():
    ask = HoldUps()
    stores = [ask.store(point, key) for point, key in ask.points]
    data = {
        "stores": stores,
        "models": ask.models(),
        "weapons": ask.weapons(),
        "tunables": {name: ask.tunables[name] for name in TUNABLE_NAMES},
        "constants": {name: ask.enums[name] for name in ("ATTACK_CHANCE_SHOP_247", "ATTACK_CHANCE_LIQUOR",
                                                           "ATTACK_CHANCE_GAS_STATION", "SHOUT_DECREASE_DELAY")},
    }
    write("rs_holdups.json", data)
    print(f"{len(stores)} stores, {len(data['weapons'])} weapon rolls")
    quiet = {"NET_PRINT_TIME", "NET_PRINT_INT", "NET_PRINT_STRINGS", "NET_PRINT_FLOAT", "NET_SCRIPT_ASSERT"}
    unknown = {k: n for k, n in ask.script.unknown.items() if k not in quiet}
    if unknown:
        print("answered 0:", ", ".join(f"{k} x{n}" for k, n in sorted(unknown.items())))


def cmd_probe(args):
    ask = HoldUps()
    values = []
    for a in args[1:]:
        try:
            values.append(int(a))
        except ValueError:
            values.append(ask.enums.get(a, a))
    print(repr(ask.script.call(args[0], *values)))


def main(argv):
    if not argv or argv[0] not in ("holdups", "probe"):
        raise SystemExit(__doc__)
    if not rscript.SOURCE.exists():
        raise SystemExit(f"the script source is missing: {rscript.SOURCE}")
    if argv[0] == "holdups":
        cmd_holdups()
    else:
        cmd_probe(argv[1:])


if __name__ == "__main__":
    main(sys.argv[1:])
