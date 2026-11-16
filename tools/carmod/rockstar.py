"""Ask Rockstar's own car mod shop script about Los Santos Customs.

    python tools/carmod/rockstar.py shops     the five story-mode shops: where, which interior, the entry
                                              box, where the car stands, the mechanic, the cameras' offsets
    python tools/carmod/rockstar.py cars      per car model: which menus their shop offers, which menu each
                                              mod slot goes in, the camera for each menu
    python tools/carmod/rockstar.py prices    every menu's prices in story mode (and Online, for what story
                                              mode never sold), per price class
    python tools/carmod/rockstar.py all       the three above
    python tools/carmod/rockstar.py probe NAME [args]   call one of their functions for a sultan

The answers are written as our own JSON files next to this one (rs_shops.json, rs_cars.json.gz,
rs_prices.json), which build.py turns into the shop's data. Nothing is copied from the source
(stuff-for-claude/GTAV Source, not part of the repo): tools/clothing/rscript.py runs their functions as
they are, and this module answers the game natives they call from our dump of the game's cars
(raw/dump.json.gz, made by dump.py with a client connected). The car a function asks about is a
stand-in: entity 1, whose answers come from one model's row of the dump.

Their script is run as story mode runs it (NETWORK_IS_GAME_IN_PROGRESS false), apart from the Online
prices asked for on purpose.
"""
import gzip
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

rscript.DEFINES.update({"FEATURE_COPS_N_CROOKS": False, "FEATURE_GEN9_EXCLUSIVE": False, "USE_SP_DLC": False,
                        "USE_FINAL_PRINTS": False, "IS_DEBUG_BUILD": False, "FEATURE_GEN9_STANDALONE": False})

FILES = ["singleplayer/scripts/shops/carmod_shop_core.sch",
         "singleplayer/include/private/shops/carmod_shop_private.sch",
         "multiplayer/include/public/net_mod_value.sch",
         "multiplayer/include/public/net_vehicle_setup.sch",
         "shared/include/public/vehicle_public.sch",
         "singleplayer/include/public/shop_public.sch",
         "singleplayer/include/private/shops/shop_private.sch",
         "singleplayer/include/private/building_control_private.sch",
         "core/common/script_maths.sch"]
# Enums and constants: every global header (their values are needed far from where they are declared).
ENUM_FILES = sorted(str(p.relative_to(rscript.SOURCE)).replace("\\", "/")
                    for folder in ("core/common/native", "shared/include/globals", "singleplayer/include/globals",
                                   "multiplayer/globals")
                    for p in (rscript.SOURCE / folder).glob("*.sch")) + [
              "shared/include/globals/shared_global_definitions.sch",
              "shared/include/public/vehicle_public.sch",
              "singleplayer/include/private/shops/carmod_shop_private.sch",
              "singleplayer/scripts/shops/carmod_shop_core.sch",
              "singleplayer/include/globals/shop_globals.sch",
              "singleplayer/include/globals/shop_globals_TU.sch",
              "multiplayer/globals/MP_globals_ambience.sch",
              "multiplayer/include/public/net_mod_value.sch",
              "multiplayer/globals/MP_globals_FM.sch"]
TUNABLES = "multiplayer/globals/MP_globals_Tunables.sch"
SHOPS = ["CARMOD_SHOP_01_AP", "CARMOD_SHOP_05_ID2", "CARMOD_SHOP_06_BT1", "CARMOD_SHOP_07_CS1", "CARMOD_SHOP_08_CS6"]
CAMS = ["MOD_CAM_FRONT", "MOD_CAM_REAR", "MOD_CAM_SIDE_L", "MOD_CAM_SIDE_R", "MOD_CAM_REAR_L", "MOD_CAM_REAR_R", "MOD_CAM_FULL"]
PRICE_CLASSES = ["MPV_STANDARD", "MPV_SPORT", "MPV_SUV", "MPV_SPECIAL", "MPV_BIKE"]
MOD_SLOTS = 50
VEH = 1                 # the stand-in car's entity id
PLAYER_HASH = 1234567   # the player's network hash (Online): the "Player_Vehicle" decorator on the car holds it
# Where the stand-in car stands while their camera code looks at it (high above the sea, facing north).
CAR_AT = (0.0, 0.0, 1000.0)


def load_dump() -> dict:
    path = HERE / "raw" / "dump.json.gz"
    return json.loads(gzip.decompress(path.read_bytes())) if path.exists() else {}


def vec(value) -> list:
    v = as_vec(value)
    return [round(v["x"], 4), round(v["y"], 4), round(v["z"], 4)] if v is not None else [0.0, 0.0, 0.0]


class CarScript(Script):
    """Their script, with anything it calls that we have no answer for counted and answered 0."""

    def __init__(self, *args):
        super().__init__(*args)
        self.unknown = Counter()

    def invoke(self, name, args):
        if name not in self.natives and name.upper() in self.natives:
            name = name.upper()                 # names ignore case in their language
        # IS_MP_LOWRIDER_PACK_PRESENT and the like (script_MISC.sch, not loaded): IS_DLC_PRESENT of that
        # pack. Every DLC is in the game.
        if name not in self.natives and name not in self.where and re.fullmatch(r"IS_\w+_PACK_PRESENT", name.upper()):
            return True
        if name not in self.natives and name not in self.where:
            self.unknown[name] += 1
            return 0
        return super().invoke(name, args)


def script_level_names(rel: str) -> set:
    """Variables declared at the top level of a script file (outside every FUNC/PROC/STRUCT): they live
    between calls, as their script's own globals do."""
    names, depth = set(), 0
    for line in (rscript.SOURCE / rel).read_text(encoding="latin-1").splitlines():
        text = line.split("//")[0].strip()
        if re.match(r"(FUNC|PROC|STRUCT|ENUM|DEBUGONLY\s+(FUNC|PROC))\b", text):
            depth += 1
            continue
        if re.match(r"(ENDFUNC|ENDPROC|ENDSTRUCT|ENDENUM)\b", text):
            depth = max(0, depth - 1)
            continue
        if depth == 0 and not text.startswith(("USING", "#", "CONST_INT", "CONST_FLOAT", "TWEAK_", "SCRIPT", "GLOBALS")):
            m = re.match(r"[A-Z_][A-Z0-9_]*\s+([A-Za-z_]\w*(?:\s*\[[^\]]*\])?(?:\s*=[^,]*)?(?:\s*,\s*[A-Za-z_]\w*(?:\s*\[[^\]]*\])?(?:\s*=[^,]*)?)*)\s*$", text)
            if m:                                # `FLOAT a, b = 0.0` declares a and b
                for part in m.group(1).split(","):
                    names.add(re.match(r"\s*([A-Za-z_]\w*)", part).group(1))
    return names


def enum_counts(files: list) -> dict:
    """ENUM name -> how many entries it has (COUNT_OF(SOME_ENUM) in their loops)."""
    counts = {}
    for rel in files:
        text = rscript.preprocess((rscript.SOURCE / rel).read_text(encoding="latin-1").splitlines())
        for name, block in re.findall(r"^\s*(?:STRICT_|HASH_)?ENUM\s+(\w+)(.*?)^\s*ENDENUM", text, re.S | re.M):
            entries = [e for e in re.sub(r"//[^\n]*|/\*.*?\*/", "", block, flags=re.S).split(",") if e.strip()]
            counts.setdefault(name, len(entries))
    return counts


class CarMod:
    def __init__(self, online: bool = False):
        self.online = online
        self.dump = load_dump()
        self.cars = self.dump.get("cars", {})
        self.car = {}                      # the stand-in's dump row
        self.model = Sym("SULTAN")
        self.recorded = None               # camera calls their camera code made while we watched
        self.script = CarScript(FILES, ENUM_FILES + FILES, self.natives())
        self.enums = self.script.enums
        self.script.script_globals.update(script_level_names(FILES[0]))
        self.script.script_globals.update(script_level_names("singleplayer/include/globals/shop_globals.sch"))
        # Online's global structs (not named g_...): the personal vehicle, the script host's and players'
        # broadcast data.
        self.script.script_globals.update({"MPGlobalsAmbience", "MPGlobals", "MPGlobalsInteractions", "GlobalplayerBD",
                                           "GlobalplayerBD_FM", "GlobalServerBD", "serverBD", "playerBD"})
        self.enum_counts = enum_counts(ENUM_FILES + FILES)
        for rel in ENUM_FILES + FILES:          # CONST_FLOAT too (the interpreter's enum reader takes CONST_INT only)
            text = (rscript.SOURCE / rel).read_text(encoding="latin-1")
            for name, value in re.findall(r"^\s*(?:CONST_FLOAT|TWEAK_FLOAT)\s+(\w+)\s+(-?\d*\.?\d+)", text, re.M):
                self.enums.setdefault(name, float(value))
            for name, value in re.findall(r"^\s*TWEAK_INT\s+(\w+)\s+(-?\d+)", text, re.M):
                self.enums.setdefault(name, int(value))
        # Constants defined as another constant (`CONST_INT NUMBER_OF_CARMOD_UNLOCKS (MAX_CARMOD_UNLOCKS)`).
        aliases = []
        for rel in ENUM_FILES + FILES:
            text = (rscript.SOURCE / rel).read_text(encoding="latin-1")
            aliases += re.findall(r"^\s*CONST_INT\s+(\w+)\s+\(?\s*([A-Za-z_]\w*)\s*\)?\s*(?://.*)?$", text, re.M)
        for _ in range(3):
            for name, other in aliases:
                if name not in self.enums and isinstance(self.enums.get(other), int):
                    self.enums[name] = self.enums[other]
        self.load_tunables()
        # The car mod shop's globals declared with a starting value (FLOAT g_fFORCED_CarModCamera_MaxHRadius
        # = -1.0, "not forced"): the interpreter would start them at 0, which their camera takes as a limit.
        self.declared = {}
        text = (rscript.SOURCE / "singleplayer/include/globals/shop_globals.sch").read_text(encoding="latin-1")
        for kind, name, value in re.findall(r"^\s*(FLOAT|INT|BOOL)\s+(g_\w+)\s*=\s*([-\w.]+)", text, re.M):
            if kind == "BOOL":
                self.declared[name] = value.upper() == "TRUE"
            elif re.fullmatch(r"-?\d+(\.\d*)?", value):
                self.declared[name] = float(value) if kind == "FLOAT" else int(value)
            else:
                self.declared[name] = self.enums.get(value, 0)

    TUNABLE_STRUCTS = {"g_structMPScriptTunables": "g_sMPTunables", "g_structMPScriptTunableGroups": "g_sMPTunableGroups"}

    def load_tunables(self) -> None:
        """The tunables' defaults, one global per struct of MP_globals_Tunables.sch (g_sMPTunables, and the
        group modifiers in g_sMPTunableGroups that Online's prices multiply by)."""
        text = (rscript.SOURCE / TUNABLES).read_text(encoding="latin-1")
        pattern = re.compile(r"^\s*(INT|FLOAT|BOOL)\s+(\w+)\s*=\s*([^\s/]+)", re.M)
        self.tunable_globals = []
        for struct, name in self.TUNABLE_STRUCTS.items():
            start = re.search(r"^STRUCT\s+" + struct + r"\b", text, re.M).start()
            body = text[start:text.index("ENDSTRUCT", start)]
            tunables = Struct()
            for kind, field, value in pattern.findall(rscript.preprocess(body.splitlines())):
                if kind == "BOOL":
                    tunables[field] = value.upper() == "TRUE"
                else:
                    try:
                        tunables[field] = float(value) if kind == "FLOAT" else int(value, 0)
                    except ValueError:
                        tunables[field] = self.enums.get(value, 0)
            self.script.globals[name] = tunables
            self.tunable_globals.append(name.lower())

    # ---- the stand-in car ----------------------------------------------------------------------------

    def use(self, name: str, shop: str = "CARMOD_SHOP_06_BT1") -> None:
        """Make the stand-in car one model of the dump, sitting in a fresh session of a shop."""
        self.car = self.cars.get(name.lower(), {})
        self.model = Sym(name.upper())
        self.shop = shop
        g = self.script.globals
        for key in list(g.keys()):
            if key not in self.tunable_globals:
                del g[key]
        g.update(self.declared)                    # the shop globals' starting values (e.g. no forced camera: -1)
        g["sData"] = Struct(vehMod=VEH, eMenu=self.enums["CMM_MAIN"], sShopInfo=Struct(eShop=self.enums[shop]),
                            sBrowseInfo=Struct(), iPersonalCarModVar=0, eModSlot=-1)
        g["g_ModVehicle"] = VEH
        g["g_eModShopName"] = self.enums[shop]
        g["g_bInMultiplayer"] = self.online
        if self.online:
            # The car is the player's current personal vehicle, saved in slot 0 of their garage records
            # with its own model (IS_VEHICLE_MODEL_MATCHES_SAVE_DATA_VEH_MODEL).
            g["MPGlobalsAmbience"] = Struct(vehPersonalVehicle=VEH)
            g["g_MpSavedVehicles"] = Struct({0: Struct(iVehicleBS=0, vehicleSetupMP=Struct(VehicleSetup=Struct(eModel=self.model)))})
        # Their price class: Online works it out per model (GET_PRICE_VARIATION_FOR_CATALOGUE, as their
        # shop does on entering); story mode goes by the mod kit's type.
        g["g_eModPriceVariation"] = self.call("GET_PRICE_VARIATION_FOR_CATALOGUE") if self.online else self.price_class()

    def price_class(self) -> int:
        """Their story-mode price class: from the mod kit's type (GET_PRICE_VARIATION_FOR_CATALOGUE)."""
        kit = self.car.get("kitType", 0)
        name = {1: "MPV_SPORT", 2: "MPV_SUV", 3: "MPV_SPECIAL"}.get(kit, "MPV_BIKE" if self.car.get("bike") else "MPV_STANDARD")
        return self.enums[name]

    def slot(self, slot) -> dict:
        return (self.car.get("slots") or {}).get(f"s{int(slot)}", {})

    def model_fact(self, value, key) -> bool:
        if isinstance(value, Sym):
            row = self.cars.get(str(value).lower(), {})
        elif value == self.model or value == VEH:
            row = self.car
        else:
            row = {}
        return bool(row.get(key, False))

    # ---- natives -------------------------------------------------------------------------------------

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

        def entity_offset(script, v, c):
            return offset(script, [Vec(*CAR_AT), 0.0, v[1]], c)

        def string_empty(script, v, c):
            return v[0] in (0, "", None) or isinstance(v[0], Sym)

        def strings_equal(script, v, c):
            return str(v[0]) == str(v[1])

        def bit(script, v, c):
            if not all(isinstance(x, int) for x in v[:2]):
                return False                    # a bit set nobody filled (mission options, stats)
            return bool(int(v[0]) & (1 << int(v[1])))

        def set_bit(script, v, c):
            if c[0] is not None and isinstance(v[0], int) and isinstance(v[1], int):
                c[0].set(v[0] | (1 << v[1]))
            return 0

        def clear_bit(script, v, c):
            if c[0] is not None and isinstance(v[0], int) and isinstance(v[1], int):
                c[0].set(v[0] & ~(1 << v[1]))
            return 0

        def count_of(script, v, c):
            what = v[0]
            if isinstance(what, Struct):            # an array: as far as anything was ever written
                keys = [k for k in what if isinstance(k, int)]
                return max(keys) + 1 if keys else 0
            if isinstance(what, Sym):
                return self.enum_counts.get(str(what), 0)
            return 0

        def clamp(script, v, c):
            return max(v[1], min(v[2], v[0]))

        def num_mods(script, v, c):
            return self.slot(v[1]).get("n", 0)

        def mod_label(script, v, c):
            labels = self.slot(v[1]).get("labels", [])
            return labels[v[2]] if 0 <= v[2] < len(labels) else ""

        def mod_id(script, v, c):             # the game's hash for a mod (only horns are dumped: their menu sorts them by it)
            ids = self.slot(v[1]).get("ids", [])
            return ids[v[2]] if 0 <= v[2] < len(ids) else 0

        def slot_name(script, v, c):
            return self.slot(v[1]).get("name", "")

        def is_model(key):
            return lambda script, v, c: self.model_fact(v[0], key)

        def police(script, v, c):
            row = self.cars.get(str(v[0]).lower(), {}) if isinstance(v[0], Sym) else self.car
            return row.get("class") == 18

        def extra(script, v, c):
            return v[1] in self.car.get("extras", [])

        def dims(script, v, c):
            size = self.car.get("size", [-1, -2, -0.5, 1, 2, 1])
            if c[1] is not None:
                c[1].set(Vec(*size[:3]))
            if c[2] is not None:
                c[2].set(Vec(*size[3:]))
            return 0

        def record(kind):
            def answer(script, v, c):
                if self.recorded is not None:
                    self.recorded.append((kind, [vec(x) if as_vec(x) is not None and not isinstance(x, (int, float)) else x for x in v]))
                return 0
            return answer

        def stat_name(value) -> str:
            return str(value) if isinstance(value, Sym) else self.enum_name("MP_STAT_", value)

        def mp_int_stat(script, v, c):
            # A shop's flags (SHOP_S_FLAG_*): only "available" set (Benny's is unlocked).
            if stat_name(v[0]).startswith("MP_STAT_SHOPFM_"):
                return 1 << int(self.enums.get("SHOP_S_FLAG_SHOP_AVAILABLE", 0))
            return 0

        def mp_bool_stat(script, v, c):
            return stat_name(v[0]) == "MP_STAT_HAS_WATCHED_BENNY_CUTSCE"

        def decor_exists(script, v, c):
            return v[0] == VEH and str(v[1]) == "Player_Vehicle"

        def decor_int(script, v, c):
            return PLAYER_HASH if v[0] == VEH and str(v[1]) == "Player_Vehicle" else 0

        def ground(script, v, c):
            if len(c) > 1 and c[1] is not None:
                c[1].set(CAR_AT[2] - 0.6)
            return True

        return {
            "NETWORK_IS_GAME_IN_PROGRESS": lambda script, v, c: self.online,
            "GET_HASH_KEY": lambda script, v, c: signed_hash(str(v[0])) if v[0] not in (0, None) else 0,
            "HASH": lambda script, v, c: signed_hash(str(v[0])),
            "INT_TO_ENUM": second, "ENUM_TO_INT": first, "INT_TO_NATIVE": second, "NATIVE_TO_INT": first,
            "TO_FLOAT": lambda script, v, c: float(v[0]), "FLOOR": lambda script, v, c: math.floor(v[0]),
            "CEIL": lambda script, v, c: math.ceil(v[0]), "ROUND": lambda script, v, c: int(round(v[0])),
            "ABSF": lambda script, v, c: abs(v[0]), "ABSI": lambda script, v, c: abs(v[0]),
            "SIN": lambda script, v, c: math.sin(math.radians(v[0])), "COS": lambda script, v, c: math.cos(math.radians(v[0])),
            "SQRT": lambda script, v, c: math.sqrt(v[0]), "CLAMP": clamp, "CLAMP_INT": clamp,
            "GET_OFFSET_FROM_COORD_AND_HEADING_IN_WORLD_COORDS": offset,
            "GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS": entity_offset,
            "COUNT_OF": count_of,
            # Everything is unlocked (no story progress, races or rank needed).
            "IS_CARMOD_ITEM_UNLOCKED": const(True), "IS_VEHICLE_SPRAYABLE": const(True),
            "IS_BIT_SET": bit, "SET_BIT": set_bit, "CLEAR_BIT": clear_bit, "GET_GAME_TIMER": const(1000000), "IS_STRING_NULL_OR_EMPTY": string_empty, "IS_STRING_NULL": string_empty,
            "ARE_STRINGS_EQUAL": strings_equal, "TEXT_LABEL_TO_STRING": first, "GET_STRING_FROM_TEXT_FILE": first,
            "ARE_VECTORS_EQUAL": lambda script, v, c: vec(v[0]) == vec(v[1]),
            "IS_VECTOR_ZERO": lambda script, v, c: vec(v[0]) == [0.0, 0.0, 0.0],
            # The stand-in car.
            "DOES_ENTITY_EXIST": lambda script, v, c: v[0] == VEH, "IS_VEHICLE_DRIVEABLE": lambda script, v, c: v[0] == VEH,
            "IS_ENTITY_DEAD": const(False), "IS_ENTITY_A_VEHICLE": lambda script, v, c: v[0] == VEH,
            "GET_ENTITY_MODEL": lambda script, v, c: self.model if v[0] == VEH else Sym("MP_M_FREEMODE_01"),
            "GET_ENTITY_COORDS": lambda script, v, c: Vec(*CAR_AT), "GET_ENTITY_HEADING": const(0.0),
            "GET_GROUND_Z_FOR_3D_COORD": ground, "GET_MODEL_DIMENSIONS": dims,
            "GET_NUM_MOD_KITS": lambda script, v, c: self.car.get("kits", 0),
            "GET_VEHICLE_MOD_KIT": lambda script, v, c: 0 if self.car.get("kits", 0) else -1,
            "GET_VEHICLE_MOD_KIT_TYPE": lambda script, v, c: self.car.get("kitType", 0),
            "GET_VEHICLE_WHEEL_TYPE": lambda script, v, c: self.car.get("wheelType", 0),
            "GET_NUM_VEHICLE_MODS": num_mods, "GET_MOD_TEXT_LABEL": mod_label, "GET_MOD_SLOT_NAME": slot_name,
            "GET_VEHICLE_MOD_IDENTIFIER_HASH": mod_id,
            "GET_VEHICLE_MOD": const(-1), "GET_VEHICLE_MOD_VARIATION": const(False), "IS_TOGGLE_MOD_ON": const(False),
            "GET_VEHICLE_LIVERY_COUNT": lambda script, v, c: self.car.get("livery", -1),
            "GET_VEHICLE_LIVERY2_COUNT": lambda script, v, c: self.car.get("livery2", 0),
            "GET_VEHICLE_LIVERY": const(-1), "GET_VEHICLE_LIVERY2": const(-1),
            "DOES_EXTRA_EXIST": extra, "IS_VEHICLE_EXTRA_TURNED_ON": const(False),
            "IS_VEHICLE_A_CONVERTIBLE": lambda script, v, c: self.car.get("convertible", False),
            "GET_VEHICLE_CLASS": lambda script, v, c: self.car.get("class", 0),
            "GET_VEHICLE_MODEL_NUMBER_OF_SEATS": lambda script, v, c: self.car.get("seats", 2),
            "GET_VEHICLE_WINDOW_TINT": const(-1), "GET_VEHICLE_NUMBER_PLATE_TEXT_INDEX": lambda script, v, c: self.car.get("plateType", 0),
            "IS_THIS_MODEL_A_CAR": is_model("car"), "IS_THIS_MODEL_A_BIKE": is_model("bike"),
            "IS_THIS_MODEL_A_QUADBIKE": is_model("quad"), "IS_THIS_MODEL_A_BICYCLE": is_model("bicycle"),
            "IS_THIS_MODEL_A_BOAT": is_model("boat"), "IS_THIS_MODEL_A_HELI": is_model("heli"),
            "IS_THIS_MODEL_A_PLANE": is_model("plane"), "IS_THIS_MODEL_A_TRAIN": is_model("train"),
            "IS_THIS_MODEL_A_JETSKI": is_model("jetski"), "IS_THIS_MODEL_AN_AMPHIBIOUS_CAR": is_model("amphib"),
            "IS_MODEL_POLICE_VEHICLE": police, "IS_MODEL_A_VEHICLE": const(True),
            "IS_VEHICLE_MODEL": lambda script, v, c: v[1] == self.model, "INVALID_PLAYER_INDEX": const(-1), "IS_MODEL_VALID": const(True), "IS_MODEL_IN_CDIMAGE": const(True),
            "GET_ENTITY_BONE_INDEX_BY_NAME": const(-1),
            # The game's own lists (dump.py colours).
            "GET_NUMBER_OF_VEHICLE_NUMBER_PLATES": lambda script, v, c: self.dump.get("consts", {}).get("plates", 5),
            "GET_NUM_VEHICLE_WINDOW_TINTS": lambda script, v, c: self.dump.get("consts", {}).get("tints", 5),
            "GET_NUM_MOD_COLORS": lambda script, v, c: len(self.dump.get("paints", {}).get(f"p{int(v[0])}", [])),
            "GET_VEHICLE_COLOURS_WHICH_CAN_BE_SET": lambda script, v, c: self.car.get("colourBits", 0),
            "GET_LIVERY_NAME": lambda script, v, c: (self.car.get("liveries") or [""] * (v[1] + 1))[v[1]] if v[1] < len(self.car.get("liveries") or []) else "",
            "IS_VEHICLE_STOLEN": const(False), "CAN_PLAYER_AFFORD_ITEM_COST": const(True),
            "IS_VEHICLE_MOD_COLOUR_UNLOCKED": const(True),
            # Undamaged and clean (a damaged car only gets the repair row).
            "GET_VEHICLE_ENGINE_HEALTH": const(1000.0), "GET_VEHICLE_PETROL_TANK_HEALTH": const(1000.0),
            "GET_VEHICLE_BODY_HEALTH": const(1000.0), "GET_ENTITY_HEALTH": const(1000), "GET_ENTITY_MAX_HEALTH": const(1000),
            "GET_VEHICLE_DIRT_LEVEL": const(0.0), "IS_VEHICLE_WINDOW_INTACT": const(True),
            "ARE_ALL_VEHICLE_WINDOWS_INTACT": const(True), "IS_VEHICLE_TYRE_BURST": const(False),
            "IS_VEHICLE_DOOR_DAMAGED": const(False), "IS_VEHICLE_BUMPER_BROKEN_OFF": const(False),
            "IS_VEHICLE_BUMPER_BOUNCING": const(False), "GET_DOES_VEHICLE_HAVE_DAMAGE_DECALS": const(False),
            "GET_IS_LEFT_VEHICLE_HEADLIGHT_DAMAGED": const(False), "GET_IS_RIGHT_VEHICLE_HEADLIGHT_DAMAGED": const(False),
            "IS_VEHICLE_AUDIBLY_DAMAGED": const(False), "IS_ENTITY_ON_FIRE": const(False),
            # The player: on foot in story mode, driving the stand-in car, nothing bought.
            "PLAYER_ID": const(0), "PLAYER_PED_ID": const(2), "IS_PED_INJURED": const(False),
            "IS_PED_IN_ANY_VEHICLE": const(True), "GET_VEHICLE_PED_IS_IN": const(VEH),
            "IS_PED_SITTING_IN_VEHICLE_SEAT": const(True), "IS_PC_VERSION": const(True),
            "GET_CURRENT_PLAYER_PED_ENUM": const(0), "GET_CURRENT_PROPERTY_OWNER": const(-1),
            # Their camera: recorded.
            "SET_CAM_COORD": record("coord"), "POINT_CAM_AT_COORD": record("at"), "SET_CAM_FOV": record("fov"),
            "SET_CAM_ROT": record("rot"), "POINT_CAM_AT_ENTITY": record("atEntity"),
            # GTA Online (only asked when NETWORK_IS_GAME_IN_PROGRESS is true): freemode, every DLC in the
            # game present, the shops unlocked (Benny's first opens after Lamar's mission), Benny's first-
            # visit cutscene already seen (the menu walk starts after it), and the car the player's own
            # current personal vehicle (theirs asks for that before an upgrade).
            "GET_CURRENT_GAMEMODE": lambda script, v, c: self.enums.get("GAMEMODE_FM", 0),
            "IS_DLC_PRESENT": const(True),
            "GET_MP_INT_CHARACTER_STAT": mp_int_stat, "GET_MP_BOOL_CHARACTER_STAT": mp_bool_stat,
            "DECOR_IS_REGISTERED_AS_TYPE": const(True), "DECOR_EXIST_ON": decor_exists, "DECOR_GET_INT": decor_int,
            "NETWORK_HASH_FROM_PLAYER_HANDLE": const(PLAYER_HASH), "NETWORK_HANDLE_FROM_PLAYER": const(0),
            "GET_VEHICLE_NUMBER_PLATE_TEXT": const("PDTEST01"),
            "GET_PED_IN_VEHICLE_SEAT": lambda script, v, c: 2 if v[1] == -1 else 0,
            "IS_VEHICLE_SEAT_FREE": lambda script, v, c: v[1] != -1,
            # The network: the car is a networked entity this client controls; this client hosts the shop
            # script; it is the only player (player 0).
            "NETWORK_GET_ENTITY_IS_NETWORKED": lambda script, v, c: v[0] == VEH,
            "NETWORK_HAS_CONTROL_OF_ENTITY": lambda script, v, c: v[0] == VEH,
            "NETWORK_REQUEST_CONTROL_OF_ENTITY": const(True), "NETWORK_IS_HOST_OF_THIS_SCRIPT": const(True),
            "INT_TO_PLAYERINDEX": first, "IS_NET_PLAYER_OK": lambda script, v, c: v[0] == 0,
            "NETWORK_GET_NUM_CONNECTED_PLAYERS": const(1), "NETWORK_IS_PLAYER_ACTIVE": lambda script, v, c: v[0] == 0,
            # Online asks for a garage space before an upgrade (the custom car becomes a saved vehicle);
            # here every character can keep any car.
            "DOES_PLAYER_OWN_VEHICLE_STORAGE_FOR_VEHICLE_MODEL": const(True),
        }

    # ---- helpers -------------------------------------------------------------------------------------

    def call(self, name, *args):
        return self.script.call(name, *args)

    def run(self, name, *args):
        """Call a function; a Cell among the arguments is passed by reference (`&` parameters)."""
        return self.script.invoke(name, [(a.get(), a) if isinstance(a, rscript.Cell) else (a, None) for a in args])

    @staticmethod
    def ref(value=None):
        return rscript.Cell({0: Struct() if value is None else value}, 0)

    def enum_name(self, prefix: str, value) -> str:
        for name, v in self.enums.items():
            if v == value and name.startswith(prefix):
                return name
        return str(value)


def write(name: str, data, zipped: bool = False) -> None:
    raw = json.dumps(data, indent=1, sort_keys=True).encode("utf-8")
    (HERE / name).write_bytes(gzip.compress(raw, mtime=0) if zipped else raw)


def bennys_cutscene(cm: "CarMod") -> list:
    """Their first-visit Benny cutscene (PROCESS_CUTSCENE_BENNYS_GARAGE), run to its end with the network
    clock stepped and the camera calls recorded, in order: [(call, args)]."""
    clock = {"t": 0}
    calls = []

    def rec(kind):
        def answer(script, v, c):
            calls.append([kind, [vec(x) if isinstance(x, (Struct, Vec)) else x for x in v]])
            return len(calls) + 100 if kind == "createWithParams" else 0
        return answer

    def now(script, v, c):
        clock["t"] += 100
        return clock["t"]

    n = cm.script.natives
    keep = {k: n.get(k) for k in ("GET_NETWORK_TIME_ACCURATE", "GET_TIME_DIFFERENCE", "SET_CAM_PARAMS", "CREATE_CAM",
                                  "CREATE_CAM_WITH_PARAMS", "ADD_CAM_SPLINE_NODE_USING_CAMERA", "SHAKE_CAM",
                                  "SET_CAM_SPLINE_SMOOTHING_STYLE", "DOES_CAM_EXIST")}
    n.update({"GET_NETWORK_TIME_ACCURATE": now, "GET_TIME_DIFFERENCE": lambda script, v, c: v[0] - v[1],
              "SET_CAM_PARAMS": rec("params"), "CREATE_CAM": rec("create"), "CREATE_CAM_WITH_PARAMS": rec("createWithParams"),
              "ADD_CAM_SPLINE_NODE_USING_CAMERA": rec("splineNode"), "SHAKE_CAM": rec("shake"),
              "SET_CAM_SPLINE_SMOOTHING_STYLE": rec("smoothing"), "DOES_CAM_EXIST": lambda script, v, c: False})
    g = cm.script.globals
    g["MPGlobalsInteractions"] = Struct(iPreCutsceneState=0, SyncedInteractionStartTime=0)
    g["sData"]["sEntryInfo"] = Struct(camID=7)
    for _ in range(2000):
        if g["MPGlobalsInteractions"]["iPreCutsceneState"] == 99:
            break
        cm.call("PROCESS_CUTSCENE_BENNYS_GARAGE")
    for k, fn in keep.items():
        if fn is None:
            n.pop(k, None)
        else:
            n[k] = fn
    return calls


def cmd_shops() -> list:
    """The five story-mode shops and Benny's (GTA Online only, asked as Online runs it), as their script
    places them (base layouts moved to each shop)."""
    shops = []
    for key in SHOPS + ["CARMOD_SHOP_SUPERMOD"]:
        cm = CarMod(online=key == "CARMOD_SHOP_SUPERMOD")
        cm.use("sultan", key)
        shop = cm.enums[key]
        cm.script.globals["sData"]["sShopInfo"]["eShop"] = shop
        info = cm.ref(Struct(sShopInfo=Struct(eShop=shop), iPersonalCarModVar=0))
        cm.run("GET_CARMOD_SHOP_DATA", info, shop)
        keeper = info.get()["sShopInfo"]["sShopKeeper"]
        a, b, w = cm.ref(Vec()), cm.ref(Vec()), cm.ref(0.0)
        cm.run("GET_CARMOD_ENTRY_COORDS", shop, a, b, w)
        entry = [vec(a.get()), vec(b.get()), round(w.get(), 4)]
        a2, b2, w2 = cm.ref(Vec()), cm.ref(Vec()), cm.ref(0.0)
        cm.run("GET_CARMOD_SPRAY_ROOM_COORDS", shop, a2, b2, w2, 0)
        cut = {}
        for which in ("INTRO", "OUTRO"):
            cells = [cm.ref(Vec()), cm.ref(0.0), cm.ref(Vec()), cm.ref(Vec()), cm.ref(0.0), cm.ref(Vec()), cm.ref(Vec()),
                     cm.ref(0.0), cm.ref(0), cm.ref(Vec() if which == "OUTRO" else 0)]
            cm.run(f"GET_CARMOD_SHOP_{which}_CUT_DATA", VEH, shop, *cells, 0, 0)
            v = [c.get() for c in cells]
            cut[which.lower()] = {"car": vec(v[0]), "heading": round(v[1], 4), "cam1": vec(v[2]), "rot1": vec(v[3]),
                                  "fov1": round(v[4], 3), "cam2": vec(v[5]), "rot2": vec(v[6]), "fov2": round(v[7], 3),
                                  "ms": v[8], "clear" if which == "OUTRO" else "graph": vec(v[9]) if which == "OUTRO" else v[9]}
        spots = []
        for slot in range(16):
            c, h, wgt = cm.ref(Vec()), cm.ref(0.0), cm.ref(1.0)
            if cm.run("GET_CARMOD_WARP_POSITION", shop, slot, c, h, wgt, 0) and vec(c.get()) != [0.0, 0.0, 0.0]:
                spots.append({"pos": vec(c.get()), "heading": round(h.get(), 4)})
        doors = []
        for i in range(2):
            name = cm.call("GET_SHOP_DOOR_NAME", shop, i)
            if name == cm.enums.get("DUMMY_DOORNAME"):
                continue
            door = cm.call("GET_DOOR_DATA", name)
            doors.append({"model": str(door["model"]), "pos": vec(door["coords"]),
                          "rate": round(door["automaticRate"] or 0.0, 3)})
        pos, rot = cm.ref(Vec()), cm.ref(Vec())
        lamp = None
        if cm.run("GET_CARMOD_SHOP_LAMP_ORIENTATION", shop, pos, rot):
            lamp = {"model": str(cm.call("GET_CARMOD_SHOP_LAMP_MODEL", shop)), "pos": vec(pos.get()),
                    "heading": round(as_vec(rot.get())["z"], 4) if as_vec(rot.get()) else 0.0,
                    "hideMap": key == "CARMOD_SHOP_SUPERMOD"}       # their CREATE_MODEL_HIDE: Benny's only
        extra = {}
        if key == "CARMOD_SHOP_SUPERMOD":
            extra["cutscene"] = bennys_cutscene(cm)
        shops.append({"key": key, "doors": doors, "lamp": lamp, **extra, "interior": cm.call("GET_SHOP_INTERIOR_TYPE", shop), "coords": vec(cm.call("GET_SHOP_COORDS", shop)),
                      "name": cm.call("GET_SHOP_NAME", shop), "entry": entry,
                      "spray": [vec(a2.get()), vec(b2.get()), round(w2.get(), 4)],
                      "keeper": {"model": str(keeper["model"]), "pos": vec(keeper["vPosIdle"]), "heading": round(keeper["fHeadIdle"] or 0.0, 4)},
                      "intro": cut["intro"], "outro": cut["outro"], "warps": spots})
    write("rs_shops.json", {"shops": shops})
    for shop in shops:
        print(f"{shop['key']:20} {shop['interior']:16} entry {shop['entry'][2]:6}  lift {shop['intro']['car']}  out {shop['outro']['car']}")
    print("no answer for:", dict(cm.script.unknown.most_common(20)))
    return shops


def cmd_probe(args):
    cm = CarMod()
    cm.use(args[1] if len(args) > 1 and args[1].islower() else "sultan")
    parsed = []
    for a in args[1:]:
        if a.islower():
            continue
        parsed.append(cm.enums[a] if a in cm.enums else float(a) if re.fullmatch(r"-?\d+\.\d*", a) else
                      int(a) if re.fullmatch(r"-?\d+", a) else a)
    print(cm.call(args[0], *parsed))
    print("unknown:", dict(cm.script.unknown))


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "probe":
        cmd_probe(sys.argv[2:])
    elif command == "shops":
        cmd_shops()
    else:
        print(__doc__)
