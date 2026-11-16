"""Ask Rockstar's own tattoo shop script about the tattoo parlours, as GTA Online runs it.

    python tools/tattoo/rockstar.py pairs     the base-game tattoos' collection/preset pairs (their table
                                              builds the names; dump.py zones then asks the game where each
                                              sits), written to rs_pairs.json
    python tools/tattoo/rockstar.py all       the six parlours and, per body, every tattoo their menu lists:
                                              its menu group, order, price, overlap group, the side their
                                              camera turns to and the arm pose; the overlap table; the labels
                                              the shop shows. Written to rs_tattoo.json and rs_labels.json
    python tools/tattoo/rockstar.py probe NAME [args]   call one of their functions and print what it gives

Nothing is copied from the source (stuff-for-claude/GTAV Source, not part of the repo):
tools/clothing/rscript.py runs their functions as they are, and this module answers the game natives they
call from our dump of the game's tattoo list (raw/dump.json, made by dump.py with a client connected).
Run as Online (NETWORK_IS_GAME_IN_PROGRESS), everything unlocked, no crew (so no crew emblems), prices
from their tunable table (the PC game server's catalogue is not asked: no basket system).
"""
import importlib.util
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


def _carmod():
    """The car mod tool's helpers for reading their files (script-level variables, enum sizes)."""
    spec = importlib.util.spec_from_file_location("carmod_rockstar", HERE.parent / "carmod" / "rockstar.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


carmod = _carmod()

SHOP_SC = "singleplayer/scripts/shops/tattoo_shop.sc"
FILES = [SHOP_SC,
         "singleplayer/include/private/shops/tattoo_shop_private.sch",
         "singleplayer/include/private/tattoo_private.sch",
         "singleplayer/include/public/shop_public.sch",
         "singleplayer/include/private/shops/shop_private.sch",
         "core/common/script_maths.sch"]
ENUM_FILES = carmod.ENUM_FILES + ["singleplayer/include/globals/tattoo_globals.sch"]
TUNABLES = "multiplayer/globals/MP_globals_Tunables.sch"
TUNABLE_RESETS = ["multiplayer/include/public/net_script_tunables.sch",
                  "multiplayer/include/public/net_script_tunables_new.sch",
                  "multiplayer/include/public/net_script_tunables_new_2.sch"]
SHOPS = ["TATTOO_PARLOUR_01_HW", "TATTOO_PARLOUR_02_SS", "TATTOO_PARLOUR_03_PB", "TATTOO_PARLOUR_04_VC",
         "TATTOO_PARLOUR_05_ELS", "TATTOO_PARLOUR_06_GOH"]
BODIES = {"m": ("MP_M_FREEMODE_01", "TATTOO_MP_FM"), "f": ("MP_F_FREEMODE_01", "TATTOO_MP_FM_F")}
MENU_GROUPS = 9                     # their zone rows: back, back full, chest, stomach, head, arms, legs
PED = 1                             # the player's (and the clone's) entity id
# Text the shop shows besides the tattoo names (their menu's own labels).
MENU_LABELS = ("TAT_TITLE_0", "TAT_TITLE_1_0", "TAT_ZONE_0", "TAT_ZONE_0a", "TAT_ZONE_0b", "TAT_ZONE_0c", "TAT_ZONE_0d",
               "TAT_ZONE_1", "TAT_ZONE_2", "TAT_ZONE_3", "TAT_ZONE_4", "TAT_ZONE_5", "TAT_TRY_TAT", "TAT_NONE",
               "TAT_NONE_OUT", "TAT_BUY", "TAT_BUYDLC", "TAT_REM", "TAT_REMDLC", "TAT_AFF", "TAT_LOCK", "ITEM_SELECT",
               "ITEM_BUY", "ITEM_REM", "ITEM_BACK", "ITEM_MOV_CAM", "ITEM_ZOOM", "ITEM_COST", "ITEM_FREE", "SHOP_COPS",
               "SB_TAT", "S_T_01", "S_T_02", "S_T_03", "S_T_04", "S_T_05", "S_T_06")
# fStoredBackZ their camera aims for, with the clone at heading 0 -> the side it shows.
CAMERA_SIDES = {0.0: "front", -190.0: "back", -310.0: "left", -70.0: "right"}
NO_TURN = 9999.0


def vec(value) -> list:
    v = as_vec(value)
    return [round(v["x"], 4), round(v["y"], 4), round(v["z"], 4)] if v is not None else [0.0, 0.0, 0.0]


def unsigned(value: int) -> int:
    return value & 0xFFFFFFFF


def signed(value: int) -> int:
    value &= 0xFFFFFFFF
    return value - (1 << 32) if value >= (1 << 31) else value


class TattooScript(Script):
    """Their script, with anything it calls that we have no answer for counted and answered 0."""

    def __init__(self, *args):
        super().__init__(*args)
        self.unknown = Counter()

    def invoke(self, name, args):
        if name not in self.natives and name.upper() in self.natives:
            name = name.upper()
        if name not in self.natives and name not in self.where and re.fullmatch(r"IS_\w+_PACK_PRESENT", name.upper()):
            return True
        if name not in self.natives and name not in self.where:
            self.unknown[name] += 1
            return 0
        return super().invoke(name, args)


class Tattoos:
    def __init__(self):
        path = HERE / "raw" / "dump.json"
        self.dump = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        self.items = {sex: self.dump.get("items", {}).get(sex, []) for sex in BODIES}
        self.zones = {}                  # (collection, preset) unsigned -> PED_DECORATION_ZONE
        for key, zone in self.dump.get("zones", {}).items():
            c, p = key.split(":")
            self.zones[(int(c), int(p))] = zone
        for items in self.items.values():
            for e in items:
                self.zones[(e["coll"], e["preset"])] = e["zone"]
        self.asked = set()               # pairs their code asked a zone for that the dump doesn't have
        self.sex = "m"
        self.recorded = None             # what their code did to the ped while we watched
        self.script = TattooScript(FILES, ENUM_FILES + FILES, self.natives())
        self.enums = self.script.enums
        self.script.resolve_consts(ENUM_FILES + FILES)
        for rel in ENUM_FILES + FILES:   # CONST_FLOAT too
            text = (rscript.SOURCE / rel).read_text(encoding="latin-1")
            for name, value in re.findall(r"^\s*(?:CONST_FLOAT|TWEAK_FLOAT)\s+(\w+)\s+(-?\d*\.?\d+)", text, re.M):
                self.enums.setdefault(name, float(value))
        self.enum_counts = carmod.enum_counts(ENUM_FILES + FILES)
        self.script.script_globals.update(carmod.script_level_names(SHOP_SC))
        self.script.script_globals.update(carmod.script_level_names("singleplayer/include/globals/tattoo_globals.sch"))
        self.load_tunables()
        self.script.globals["g_bInMultiplayer"] = True

    # ---- the game's online tunables ---------------------------------------------------------------------

    def load_tunables(self) -> None:
        """Their declared defaults (MP_globals_Tunables.sch), and for fields declared without one the value
        their reset-to-defaults procedures set."""
        text = (rscript.SOURCE / TUNABLES).read_text(encoding="latin-1")
        pattern = re.compile(r"^\s*(INT|FLOAT|BOOL)\s+(\w+)\s*=\s*([^\s/]+)", re.M)
        for struct, name in carmod.CarMod.TUNABLE_STRUCTS.items():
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
        tunables = self.script.globals["g_sMPTunables"]
        for rel in TUNABLE_RESETS:
            body = (rscript.SOURCE / rel).read_text(encoding="latin-1")
            for field, value in re.findall(r"^\s*g_sMPTunables\.(\w+)\s*=\s*(-?\d+\.?\d*|TRUE|FALSE)\b", body, re.M):
                if field not in tunables:
                    tunables[field] = (value == "TRUE") if value in ("TRUE", "FALSE") else (
                        float(value) if "." in value else int(value))

    # ---- natives ----------------------------------------------------------------------------------------

    def natives(self) -> dict:
        def const(value):
            return lambda script, v, c: value

        def first(script, v, c):
            return v[0]

        def second(script, v, c):
            return v[1]

        def string_empty(script, v, c):
            return v[0] in (0, "", None) or isinstance(v[0], Sym)

        def strings_equal(script, v, c):
            return str(v[0]) == str(v[1])

        def bit(script, v, c):
            if not all(isinstance(x, int) for x in v[:2]):
                return False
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
            if isinstance(what, Struct):
                keys = [k for k in what if isinstance(k, int)]
                return max(keys) + 1 if keys else 0
            if isinstance(what, Sym):
                return self.enum_counts.get(str(what), 0)
            return 0

        def offset(script, v, c):
            origin, heading, off = as_vec(v[0]), math.radians(v[1]), as_vec(v[2])
            cos, sin = math.cos(heading), math.sin(heading)
            return Vec(origin["x"] + off["x"] * cos - off["y"] * sin, origin["y"] + off["x"] * sin + off["y"] * cos,
                       origin["z"] + off["z"])

        def vectors_equal(script, v, c):
            a, b = as_vec(v[0]), as_vec(v[1])
            return all(a[k] == b[k] for k in "xyz")

        def zone(script, v, c):           # GET_PED_DECORATION_ZONE_FROM_HASHES(collection, preset)
            key = (unsigned(v[0]), unsigned(v[1]))
            if key not in self.zones:
                self.asked.add(key)
                return 0
            return self.zones[key]

        def dlc_count(script, v, c):
            return len(self.items[self.sex_of(v[0])])

        def dlc_item(script, v, c):        # GET_TATTOO_SHOP_DLC_ITEM_DATA(faction, index, &out)
            items = self.items[self.sex_of(v[0])]
            if not 0 <= v[1] < len(items) or c[2] is None:
                return False
            e = items[v[1]]
            c[2].set(Struct(m_lockHash=signed(e["lock"]), Id=e["id"], Collection=signed(e["coll"]),
                            Preset=signed(e["preset"]), Cost=e["cost"], Facing=e["facing"],
                            UpdateGroup=signed(e["group"]), Label=e["label"]))
            return True

        def dlc_index(script, v, c):       # GET_TATTOO_SHOP_DLC_ITEM_INDEX(faction, collection or -1, preset)
            for i, e in enumerate(self.items[self.sex_of(v[0])]):
                if signed(e["preset"]) == v[2] and (v[1] == -1 or signed(e["coll"]) == v[1]):
                    return i
            return -1

        def locked(script, v, c):          # IS_CONTENT_ITEM_LOCKED
            return any(e["locked"] and signed(e["lock"]) == v[0] for e in self.items[self.sex])

        def model(script, v, c):
            return Sym(BODIES[self.sex][0])

        def record(kind):
            def answer(script, v, c):
                if self.recorded is not None:
                    self.recorded.append((kind, [x if isinstance(x, (int, float, str)) else str(x) for x in v]))
                return 0
            return answer

        def text_label(script, v, c):
            return v[0]

        return {
            "NETWORK_IS_GAME_IN_PROGRESS": const(True),
            "GET_HASH_KEY": lambda script, v, c: signed_hash(str(v[0])) if v[0] not in (0, None, "") else 0,
            "HASH": lambda script, v, c: signed_hash(str(v[0])),
            "INT_TO_ENUM": second, "ENUM_TO_INT": first, "INT_TO_NATIVE": second, "NATIVE_TO_INT": first,
            "TO_FLOAT": lambda script, v, c: float(v[0]), "FLOOR": lambda script, v, c: math.floor(v[0]),
            "CEIL": lambda script, v, c: math.ceil(v[0]), "ROUND": lambda script, v, c: int(math.floor(v[0] + 0.5)),
            "ABSF": lambda script, v, c: abs(v[0]), "ABSI": lambda script, v, c: abs(v[0]),
            "SIN": lambda script, v, c: math.sin(math.radians(v[0])), "COS": lambda script, v, c: math.cos(math.radians(v[0])),
            "RAD_TO_DEG": lambda script, v, c: math.degrees(v[0]), "DEG_TO_RAD": lambda script, v, c: math.radians(v[0]),
            "SQRT": lambda script, v, c: math.sqrt(v[0]),
            "IS_BIT_SET": bit, "SET_BIT": set_bit, "CLEAR_BIT": clear_bit, "COUNT_OF": count_of,
            "IS_STRING_NULL_OR_EMPTY": string_empty, "IS_STRING_NULL": string_empty, "ARE_STRINGS_EQUAL": strings_equal,
            "TEXT_LABEL_TO_STRING": text_label, "GET_STRING_FROM_TEXT_FILE": text_label,
            "GET_OFFSET_FROM_COORD_AND_HEADING_IN_WORLD_COORDS": offset, "ARE_VECTORS_EQUAL": vectors_equal,
            # The ped their code asks about: the player (or the clone), alive, at heading 0.
            "PLAYER_PED_ID": const(PED), "PLAYER_ID": const(0), "GET_ENTITY_MODEL": model,
            "DOES_ENTITY_EXIST": const(True), "IS_PED_INJURED": const(False), "IS_ENTITY_DEAD": const(False),
            "IS_ENTITY_ALIVE": const(True), "GET_ENTITY_HEADING": const(0.0), "GET_ENTITY_COORDS": lambda s, v, c: Vec(),
            # The game's tattoo list (dump.py).
            "GET_PED_DECORATION_ZONE_FROM_HASHES": zone, "GET_NUM_TATTOO_SHOP_DLC_ITEMS": dlc_count,
            "GET_TATTOO_SHOP_DLC_ITEM_DATA": dlc_item, "GET_TATTOO_SHOP_DLC_ITEM_INDEX": dlc_index,
            "IS_CONTENT_ITEM_LOCKED": locked, "IS_DLC_OVERLAY_LOCKED_BY_SCRIPT": const(False),
            # Everything unlocked, nothing worn or bought yet, no crew, no sales, no game-server catalogue.
            "IS_MP_TATTOO_UNLOCKED": const(True), "IS_MP_TATTOO_CURRENT": const(False),
            "IS_MP_TATTOO_PURCHASED": const(False), "IS_MP_TATTOO_VIEWED": const(True),
            "IS_LOCAL_PLAYER_IN_ACTIVE_CLAN": const(False), "SHOULD_GIVE_SHOP_DISCOUNT": const(False),
            "SHOULD_SHOP_SCRIPT_USE_BASKET_SYSTEM": const(False), "SHOULD_TATTOO_BE_FREE_FOR_PLAYER": const(False),
            "GET_CURRENT_GAMEMODE": lambda script, v, c: script.enums.get("GAMEMODE_FM", Sym("GAMEMODE_FM")),
            "IS_PC_VERSION": const(True), "IS_LAST_GEN_PLAYER": const(False),
            # Their camera and animation code: the camera exists and is running; what they play is recorded.
            "DOES_CAM_EXIST": const(True), "IS_CAM_ACTIVE": const(True), "IS_LOOK_INVERTED": const(False),
            "DOES_ANIM_DICT_EXIST": const(True), "HAS_ANIM_DICT_LOADED": const(True),
            "IS_ENTITY_PLAYING_ANIM": const(False),
            "TASK_PLAY_ANIM": record("anim"), "SET_PED_COMPONENT_VARIATION": record("component"),
            "SET_PED_PROP_INDEX": record("prop"),
        }

    def sex_of(self, faction) -> str:
        return "f" if faction == self.enums["TATTOO_MP_FM_F"] else "m"

    # ---- helpers ----------------------------------------------------------------------------------------

    def call(self, name, *args):
        return self.script.call(name, *args)

    def run(self, name, *args):
        return self.script.invoke(name, [(a.get(), a) if isinstance(a, rscript.Cell) else (a, None) for a in args])

    @staticmethod
    def ref(value=None):
        return rscript.Cell({0: Struct() if value is None else value}, 0)

    def enum_name(self, prefix: str, value) -> str:
        for name, v in self.enums.items():
            if v == value and name.startswith(prefix):
                return name
        return str(value)

    def fragment(self, rel: str, first: str, follow: str):
        """One IF ... ENDIF block of their file, parsed: the first `IF` line matching `first` whose next
        line matches `follow` (code inside a procedure too big to run as a whole)."""
        lines = (rscript.SOURCE / rel).read_text(encoding="latin-1").splitlines()
        for i, line in enumerate(lines):
            if re.search(first, line) and i + 1 < len(lines) and re.search(follow, lines[i + 1]):
                depth = 0
                for j in range(i, len(lines)):
                    text = lines[j].split("//")[0].strip()
                    if re.match(r"IF\b", text):
                        depth += 1
                    elif re.match(r"ENDIF\b", text):
                        depth -= 1
                        if depth == 0:
                            tokens = rscript.tokenize(rscript.preprocess(lines[i:j + 1]))
                            return rscript.Parser(tokens).statement()
        raise SystemExit(f"no block in {rel} starting {first!r}")

    # ---- what the tool asks -----------------------------------------------------------------------------

    def shop(self, key: str, outfit) -> dict:
        shop = self.enums[key]
        info = self.ref()
        self.run("GET_TATTOO_SHOP_DATA", info, shop)
        info = info.get()
        keeper = info["sShopKeeper"]
        base = self.call("GET_BASE_SHOP_TYPE", shop)
        counter, counter_heading = self.ref(Vec(**as_vec(keeper["vPosCounter"]))), self.ref(float(keeper["fHeadCounter"]))
        self.run("ALIGN_SHOP_COORD", base, shop, counter)       # their data leaves the counter spot unaligned
        self.run("ALIGN_SHOP_HEADING", base, shop, counter_heading)
        locate = self.ref()
        self.run("GET_TATTOO_SHOP_LOCATE_DATA", shop, locate)
        locate = locate.get()
        # The artist's clothes for this shop: the block of their set-up that dresses him.
        self.script.globals.setdefault("sData", Struct())
        sdata = self.script.globals["sData"]
        sdata["sShopInfo"] = Struct(eShop=shop, sShopKeeper=Struct(pedID=PED))
        self.recorded = []
        self.script.run([outfit], rscript.Env())
        dressed, self.recorded = self.recorded, None
        return {
            "key": key, "id": SHOPS.index(key) + 1, "interior": self.call("GET_SHOP_INTERIOR_TYPE", shop),
            "base": self.enum_name("TATTOO_PARLOUR_", base), "coords": vec(self.call("GET_SHOP_COORDS", shop)),
            "name": self.call("GET_SHOP_NAME", shop), "logo": self.call("GET_SHOP_LOGO_TEXTURE", shop),
            "room": info["iRoomKey"] & 0xFFFFFFFF,
            "keeper": {"model": str(keeper["model"]), "pos": vec(keeper["vPosIdle"]), "heading": round(keeper["fHeadIdle"], 3),
                       "counter": vec(counter.get()), "counterHeading": round(counter_heading.get(), 3),
                       "components": [args[1:4] for kind, args in dressed if kind == "component"],
                       "props": [args[1:3] for kind, args in dressed if kind == "prop"]},
            "entry": {"a": vec(locate["vEntryPos"][0]), "b": vec(locate["vEntryPos"][1]),
                      "width": round(locate["fEntrySize"][0], 4)},
            "browse": {"pos": vec(locate["vPlayerBrowsePos"]), "heading": round(locate["fPlayerBrowseHead"], 3)},
            "door": {"pos": vec(self.call("GET_TATTOO_DOOR_POS", base, shop)),
                     "model": str(self.call("GET_TATTOO_DOOR_MODEL", base))},
        }

    def data(self, enum: int, faction: int):
        out = self.ref()
        self.run("GET_TATTOO_DATA", out, enum, faction, PED)
        return out.get()

    def listed(self, faction: int) -> list:
        """Their menu, group by group: (group, zone, subzone, [enums in their order])."""
        groups = []
        for group in range(MENU_GROUPS):
            zone, sub = self.ref(0), self.ref(0)
            if not self.run("GET_PED_DECORATION_ZONE_FROM_INT", group, zone, sub, True):
                continue
            bits = self.ref(Struct({i: 0 for i in range(self.enums["MAX_NUMBER_OF_TATTOO_BITSETS"])}))
            dlc_bits = self.ref(Struct({i: 0 for i in range(self.enums["MAX_NUMBER_OF_DLC_TATTOO_BITSETS"])}))
            self.run("BUILD_AVAILABLE_TATTOO_ITEMS", faction, bits, dlc_bits, zone.get(), sub.get())
            order = []
            dlc = self.enums["TATTOO_MP_FM_DLC"]
            for i in range(self.enums["MAX_DLC_TATTOOS_IN_SHOP"] - 1, -1, -1):      # their sorted order: newest first
                if dlc_bits.get()[i // 32] & (1 << (i % 32)):
                    order.append(dlc + i)
            for i in range(self.enums["MAX_TATTOOS_IN_SHOP"] - 1, -1, -1):
                if bits.get()[i // 32] & (1 << (i % 32)):
                    order.append(self.call("GET_TATTOO_NAME_FROM_BITSET_INDEX", i // 32, i % 32))
            groups.append((group, zone.get(), sub.get(), order))
        return groups

    def camera_side(self, enum: int, group: int) -> str:
        """Where their browse camera turns for this tattoo: one frame of their camera code from the front,
        reading the heading it then eases to (the clone faces heading 0)."""
        g = self.script.globals
        sdata = g.setdefault("sData", Struct())
        sdata["eCurrentTattoo"] = enum
        sdata["sBrowseInfo"] = Struct(iCurrentGroup=group, eStage=0)
        sdata["sShopInfo"] = Struct(eShop=self.enums["TATTOO_PARLOUR_01_HW"],
                                    sCameras=Struct({0: Struct(vRot=Vec(), vPos=Vec())}))
        g["sCutsceneData"] = Struct(pedID=PED)
        for name in ("vStoredBrowseCamLookAt", "vCurrentBrowseCamLookAt", "vStoredPlayerCoords"):
            g[name] = Vec()
        g["fCamRotAlpha"], g["eBackTat"], g["eStored_eFace"] = 0.0, self.enums["TATTOO_FRONT"], self.enums["TATTOO_FRONT"]
        g["bResetCamRotAlpha"], g["bBackTat"], g["fStoredFrontZ"], g["fStoredBackZ"] = False, False, 0.0, NO_TURN
        self.call("UPDATE_TATTOO_BROWSE_CAM")
        back = round(g["fStoredBackZ"], 3)
        return "none" if back == NO_TURN else CAMERA_SIDES.get(back, str(back))

    def arm_pose(self, enum: int, group: int) -> str:
        """The arm pose their browse code starts for this tattoo on the clone (from no pose)."""
        g = self.script.globals
        g["sData"]["eCurrentTattoo"] = enum
        g["sData"]["sBrowseInfo"] = Struct(iCurrentGroup=group)
        g["iPreviousArmAnim"], g["sArmAnimClip"] = 0, ""
        self.recorded = []
        self.call("UPDATE_TATTOO_BROWSE_ANIM")
        played, self.recorded = self.recorded, None
        clips = [args[2] for kind, args in played if kind == "anim"]
        if not clips:
            return "-"
        return "left" if clips[0].upper().startswith("LEFT") else "right"

    def catalogue(self, sex: str) -> dict:
        self.sex = sex
        faction = self.enums[BODIES[sex][1]]
        menu = self.listed(faction)
        tattoos, order = {}, 0
        for group, zone, sub, enums in menu:
            for enum in enums:
                d = self.data(enum, faction)
                if d["eEnum"] == self.enums.get("INVALID_TATTOO", -1):
                    continue
                label = str(d["sLabel"])
                unlocked = self.call("IS_THIS_TATTOO_UNLOCKED", enum, label)
                price = self.call("GET_TATTOO_DISPLAY_PRICE", d["iCost"], label)
                tgroup = self.call("GET_TATTOO_GROUP_FROM_LABEL", Sym(BODIES[sex][0]), label, d["iUpgradeGroup"])
                key = f"{unsigned(d['iCollection'])}:{unsigned(d['iPreset'])}"
                if key in tattoos:            # listed in two rows (never seen; kept in the first)
                    continue
                tattoos[key] = {
                    "enum": enum, "dlc": enum >= self.enums["TATTOO_MP_FM_DLC"], "label": label,
                    "coll": unsigned(d["iCollection"]), "preset": unsigned(d["iPreset"]), "menu": group,
                    "zone": zone, "order": order, "cost": d["iCost"], "price": price, "unlocked": bool(unlocked),
                    "upgrade": unsigned(d["iUpgradeGroup"]), "group": self.enum_name("TG_", tgroup), "groupValue": tgroup,
                    "facing": self.enum_name("TATTOO_", d["eFace"]) if not isinstance(d["eFace"], Sym) else str(d["eFace"]),
                    "camera": self.camera_side(enum, group), "arm": self.arm_pose(enum, group),
                }
                order += 1
        return {"menu": [{"group": g, "zone": z, "sub": s, "count": len(e)} for g, z, s, e in menu], "tattoos": tattoos}

    def overlaps(self, catalogues: dict) -> list:
        """Every pair of overlap groups their check says overlap (worn group, new group)."""
        groups = sorted({t["groupValue"] for cat in catalogues.values() for t in cat["tattoos"].values()})
        pairs = []
        for a in groups:
            for b in groups:
                if self.call("DO_TATTOO_GROUPS_OVERLAP", a, b):
                    pairs.append([self.enum_name("TG_", a), self.enum_name("TG_", b)])
        return pairs


def write(path: Path, data) -> None:
    path.write_bytes(json.dumps(data, indent=1, sort_keys=True).encode("utf-8"))


def cmd_pairs() -> None:
    ask = Tattoos()
    pairs = []
    for sex, (model, faction_name) in BODIES.items():
        ask.sex = sex
        faction = ask.enums[faction_name]
        for enum in range(ask.enums["TATTOO_MP_FM_DLC"]):
            d = ask.data(enum, faction)
            if d["iCollection"]:
                pairs.append({"sex": sex, "enum": enum, "label": str(d["sLabel"]), "coll": unsigned(d["iCollection"]),
                              "preset": unsigned(d["iPreset"])})
    write(HERE / "rs_pairs.json", pairs)
    print(f"{len(pairs)} base tattoo pairs")


def cmd_all() -> None:
    ask = Tattoos()
    outfit = ask.fragment(SHOP_SC, r"IF sData\.sShopInfo\.eShop = TATTOO_PARLOUR_01_HW\s*$", r"SET_PED_COMPONENT_VARIATION")
    shops = [ask.shop(key, outfit) for key in SHOPS]
    catalogues = {sex: ask.catalogue(sex) for sex in BODIES}
    result = {"shops": shops, "bodies": catalogues, "overlaps": ask.overlaps(catalogues),
              "fee": ask.script.globals["g_sMPTunables"]["iPURCHASED_TATTOO_APPLICATION_FEE"],
              "factions": {sex: ask.enums[f] for sex, (_, f) in BODIES.items()}}
    write(HERE / "rs_tattoo.json", result)
    labels = set(MENU_LABELS) | {t["label"] for cat in catalogues.values() for t in cat["tattoos"].values()}
    write(HERE / "rs_labels.json", sorted(labels))
    for sex, cat in catalogues.items():
        print(f"{sex}: {len(cat['tattoos'])} tattoos in", {m["group"]: m["count"] for m in cat["menu"]})
    print("zones asked that the dump doesn't have:", len(ask.asked))
    print("unknown natives:", dict(ask.script.unknown.most_common(25)))


def cmd_probe(name: str, *args) -> None:
    ask = Tattoos()
    values = [ask.enums.get(a, a) if not re.fullmatch(r"-?\d+", a) else int(a) for a in args]
    print(ask.call(name, *values))
    print("unknown natives:", dict(ask.script.unknown))


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else "all"
    if command == "probe":
        cmd_probe(*sys.argv[2:])
    else:
        {"pairs": cmd_pairs, "all": cmd_all}[command]()
