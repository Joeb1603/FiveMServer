"""Ask Rockstar's own gun shop script about the Ammu-Nations.

    python tools/guns/rockstar.py shops       the 11 shops: where, which interior, the clerk, the browse spots
    python tools/guns/rockstar.py wall        every slot on every shop's wall, its neighbours and cameras
    python tools/guns/rockstar.py catalogue   prices, ammo, attachments, tints and text labels per weapon
    python tools/guns/rockstar.py all         the three above
    python tools/guns/rockstar.py probe NAME [args]   call one of their functions and print what it gives

The answers are written as our own JSON files next to this one (rs_shops.json, rs_wall.json,
rs_catalogue.json), which tools/guns/build.py turns into the shop's data. Nothing is copied from the
source (stuff-for-claude/GTAV Source, not part of the repo): tools/clothing/rscript.py runs their
functions as they are, and this module supplies the game natives they call, answered from our dump of
the game's weapons (tools/guns/raw/dump.json, made by dump.py with a client connected).

Their script is run as GTA Online runs it (the fuller wall) and, for prices, a second time as story
mode does. The source is from 2022 and the game is newer: weapons added since reach the wall through
the game's own DLC weapon list, which the script walks without knowing them by name.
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
import gunrules as rules  # noqa: E402
from rscript import Script, Struct, Sym, Vec, as_vec, signed_hash  # noqa: E402

# The shipped PC game: Cops 'n' Crooks never came out, and "gen 9 exclusive" means the newer consoles.
rscript.DEFINES.update({"FEATURE_COPS_N_CROOKS": False, "FEATURE_GEN9_EXCLUSIVE": False, "USE_SP_DLC": False,
                        "USE_FINAL_PRINTS": False})

FILES = ["singleplayer/scripts/shops/gunclub_shop.sc",
         "singleplayer/include/private/shops/gunclub_shop_private.sch",
         "singleplayer/include/public/shop_public.sch",
         "singleplayer/include/private/shops/shop_private.sch",
         "shared/include/public/weapons_public.sch",
         "shared/include/public/weapons_names_public.sch",
         "core/common/script_maths.sch"]
ENUM_FILES = ["core/game/data/weapon_enums.sch",
              "singleplayer/include/globals/shop_globals.sch",
              "singleplayer/include/globals/shop_globals_TU.sch",
              "singleplayer/include/private/shops/gunclub_shop_private.sch",
              "singleplayer/include/private/shops/shop_private.sch",
              "core/common/native/commands_weapon.sch"]
TUNABLES = "multiplayer/globals/MP_globals_Tunables.sch"
SHOPS = ["GUN_SHOP_01_DT", "GUN_SHOP_02_SS", "GUN_SHOP_03_HW", "GUN_SHOP_04_ELS", "GUN_SHOP_05_PB", "GUN_SHOP_06_LS",
         "GUN_SHOP_07_MW", "GUN_SHOP_08_CS", "GUN_SHOP_09_GOH", "GUN_SHOP_10_VWH", "GUN_SHOP_11_ID1"]
GROUPS, SLOTS = 22, 5
# Weapons and attachments added to the game after the source we have (their names, to hash).
NEWER_NAMES = ("WEAPON_PISTOLXM3", "WEAPON_CANDYCANE", "WEAPON_RAILGUNXM3", "WEAPON_TECPISTOL", "WEAPON_BATTLERIFLE",
               "WEAPON_SNOWLAUNCHER", "WEAPON_STUNROD", "WEAPON_HACKINGDEVICE", "WEAPON_ACIDPACKAGE")
DIRECTIONS = ("up", "down", "left", "right")
# Map models the script names by hash only.
MODEL_HASHES = {signed_hash(name): name for name in ("v_7_wallhooks", "v_22_wallhooks", "v_7_wallguns", "v_22_wallguns",
                                                      "ch_prop_board_wpnwall_01a", "ch_prop_board_wpnwall_02a")}
# Text the menu itself shows (the shop's own text block).
MENU_LABELS = ("GS_TITLE_0", "GS_TITLE_1", "GS_TITLE_2", "GS_TITLE_3", "GS_BROWSE_W", "GS_BROWSE_A", "GS_COST", "GS_FULL",
               "GS_FREE", "GS_EQUIP", "GS_NOEQUIP", "GS_BUY_A", "GS_BUY_AF", "GS_NONE", "ITEM_BUY", "ITEM_SELECT", "ITEM_BACK",
               "ITEM_MOVE", "ITEM_INSPECT", "ITEM_ZOOM", "ITEM_REM", "ITEM_VIEW_COMP", "ITEM_AMMO", "ITEM_SCROLL",
               "WCT_SUB_TINT", "WCT_SUB_TINTc", "S_G_01", "BLIP_110")
# Online switches the game's servers hold: content that was once an event or a returning-player reward
# and is on general sale today.
TUNABLE_ON = ("bENABLE_RETURNING_CONTENT_WEAPON", "bENABLE_PIPEBOMB", "bENABLE_DOUBLE_ACTION_REVOLVER",
              "bturnonvalentinesevent", "bTURN_ON_VALENTINE_WEAPON", "btoggleactivateIndependencepack")


class GunScript(Script):
    """Their script, with anything it calls that we have no answer for counted and answered 0."""

    def __init__(self, *args):
        super().__init__(*args)
        self.unknown = Counter()

    def invoke(self, name, args):
        if name not in self.natives and name not in self.where:
            self.unknown[name] += 1
            return 0
        return super().invoke(name, args)


class Ones(Struct):
    """A struct of multipliers nobody has changed."""

    def __missing__(self, key):
        return 1.0


def vec(value) -> list:
    v = as_vec(value)
    return [round(v["x"], 4), round(v["y"], 4), round(v["z"], 4)] if v is not None else [0.0, 0.0, 0.0]


class Guns:
    def __init__(self, online: bool = True):
        self.online = online
        self.dump = json.loads((HERE / "raw" / "dump.json").read_text(encoding="utf-8")) if (HERE / "raw" / "dump.json").exists() else {}
        names = {signed_hash(name) for name in rules.LEFT_OUT}
        self.dlc = [entry for entry in self.dump.get("dlc", []) if signed(entry["hash"]) not in names]
        self.facts = {signed(int(h)): fact for h, fact in self.dump.get("weapons", {}).items()}
        self.script = GunScript(FILES, ENUM_FILES, self.natives())
        self.enums = self.script.enums
        self.names = dict(self.script.hash_names)       # hash -> WEAPON_X / COMPONENT_X / AMMO_X
        for extra in NEWER_NAMES:                         # names the 2022 source doesn't have
            self.names.setdefault(signed_hash(extra), extra)
        self.mod_types = {v for k, v in self.enums.items() if k.startswith(("WAP", "gun_"))}
        self.script.script_globals.update(("sData", "mGrenadeCabinet", "mWeaponWallBackboard", "bMapObjectsHidden",
                                           "objGrenadesProp", "objWeaponBackboard", "fModelHideRadius"))
        self.recorded = None             # model hides and props their script made while we watched
        self.load_tunables()

    # ---- the game's online tunables: their defaults are in the source ------------------------------------

    def load_tunables(self) -> None:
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
        for name in TUNABLE_ON:
            tunables[name] = True
        self.script.globals["g_sMPTunables"] = tunables
        self.script.globals["g_sMPTunableGroups"] = Ones()       # per-group price multipliers: all 1.0
        self.script.globals["g_bInMultiplayer"] = self.online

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

        def vectors_equal(script, v, c):
            a, b = as_vec(v[0]), as_vec(v[1])
            return all(a[k] == b[k] for k in "xyz")

        def almost_equal(script, v, c):
            a, b = as_vec(v[0]), as_vec(v[1])
            tolerance = v[2] if len(v) > 2 and v[2] else 0.5
            return all(abs(a[k] - b[k]) <= tolerance for k in "xyz")

        def dlc_data(script, v, c):
            if not 0 <= v[0] < len(self.dlc) or c[1] is None:
                return False
            entry = self.dlc[v[0]]
            c[1].set(Struct(m_lockHash=0, m_nameHash=signed(entry["hash"]), Id=v[0], Cost=entry["cost"],
                            AmmoCost=entry["ammoCost"], AmmoType=signed(entry["ammoType"]), DefaultClipSize=entry["clip"],
                            Label=entry["label"], weaponDesc=entry["desc"], weaponTT=entry["tt"], weaponUppercase=entry["upper"]))
            return True

        def dlc_comp_count(script, v, c):
            return len(self.dlc[v[0]].get("comps", [])) if 0 <= v[0] < len(self.dlc) else 0

        def dlc_comp(script, v, c):
            comps = self.dlc[v[0]].get("comps", []) if 0 <= v[0] < len(self.dlc) else []
            if not 0 <= v[1] < len(comps) or c[2] is None:
                return False
            comp = comps[v[1]]
            c[2].set(Struct(ModType=signed(comp["modType"]), IsDefault=bool(comp["isDefault"]), m_lockHash=0,
                            m_componentName=signed(comp["hash"]), Id=v[1], Cost=comp["cost"], Label=comp["label"],
                            m_componentDesc=comp["desc"]))
            return True

        def fact(key, default=0, hashed=False):
            def answer(script, v, c):
                value = self.facts.get(v[0], {}).get(key, default)
                return signed(value) if hashed else value
            return answer

        def weapon_valid(script, v, c):
            return bool(self.facts.get(v[0], {}).get("valid", False)) if self.facts else True

        def bit(script, v, c):
            return bool(int(v[0]) & (1 << int(v[1])))

        def string_empty(script, v, c):
            return v[0] in (0, "", None) or isinstance(v[0], Sym)

        def strings_equal(script, v, c):
            return str(v[0]) == str(v[1])

        def text_label(script, v, c):       # TEXT_LABEL helpers: the label itself
            return v[0]

        def clamp(script, v, c):
            return max(v[1], min(v[2], v[0]))

        def model_name(value) -> str:
            if isinstance(value, Sym):
                return str(value).lower()
            return MODEL_HASHES.get(value) or f"0x{value & 0xFFFFFFFF:08X}"

        def model_hide(script, v, c):     # CREATE_MODEL_HIDE(pos, radius, model, ...)
            if self.recorded is not None and not (isinstance(v[2], int) and v[2] == 0):
                self.recorded["hides"].append({"pos": vec(v[0]), "radius": v[1], "model": model_name(v[2])})
            return 0

        def create_object(script, v, c):  # CREATE_OBJECT_NO_OFFSET(model, pos, ...)
            if self.recorded is None:
                return 0
            self.recorded["props"].append({"model": model_name(v[0]), "pos": vec(v[1]), "rot": [0.0, 0.0, 0.0]})
            return len(self.recorded["props"])

        def set_rotation(script, v, c):
            if self.recorded is not None and isinstance(v[0], int) and 0 < v[0] <= len(self.recorded["props"]):
                self.recorded["props"][v[0] - 1]["rot"] = vec(v[1])
            return 0

        def magnitude(a) -> float:
            return math.sqrt(a["x"] ** 2 + a["y"] ** 2 + a["z"] ** 2)

        def normalise(script, v, c):
            a = as_vec(v[0])
            size = magnitude(a)
            return Vec(a["x"] / size, a["y"] / size, a["z"] / size) if size else Vec()

        def cross(script, v, c):
            a, b = as_vec(v[0]), as_vec(v[1])
            return Vec(a["y"] * b["z"] - a["z"] * b["y"], a["z"] * b["x"] - a["x"] * b["z"], a["x"] * b["y"] - a["y"] * b["x"])

        def angle_2d(script, v, c):       # degrees between two flat vectors, never negative
            size = math.hypot(v[0], v[1]) * math.hypot(v[2], v[3])
            if not size:
                return 0.0
            return math.degrees(math.acos(max(-1.0, min(1.0, (v[0] * v[2] + v[1] * v[3]) / size))))

        return {
            "NETWORK_IS_GAME_IN_PROGRESS": lambda script, v, c: self.online,
            "GET_HASH_KEY": lambda script, v, c: signed_hash(str(v[0])) if v[0] not in (0, None) else 0,
            "HASH": lambda script, v, c: signed_hash(str(v[0])),
            "INT_TO_ENUM": second, "ENUM_TO_INT": first, "INT_TO_NATIVE": second, "NATIVE_TO_INT": first,
            "TO_FLOAT": lambda script, v, c: float(v[0]), "FLOOR": lambda script, v, c: math.floor(v[0]),
            "CEIL": lambda script, v, c: math.ceil(v[0]), "ROUND": lambda script, v, c: int(round(v[0])),
            "ABSF": lambda script, v, c: abs(v[0]), "ABSI": lambda script, v, c: abs(v[0]),
            "SIN": lambda script, v, c: math.sin(math.radians(v[0])), "COS": lambda script, v, c: math.cos(math.radians(v[0])),
            "RAD_TO_DEG": lambda script, v, c: math.degrees(v[0]), "DEG_TO_RAD": lambda script, v, c: math.radians(v[0]),
            "CLAMP": clamp, "CLAMP_INT": clamp,
            "CREATE_MODEL_HIDE": model_hide, "CREATE_OBJECT_NO_OFFSET": create_object, "SET_ENTITY_ROTATION": set_rotation,
            "HAS_MODEL_LOADED": const(True), "DOES_ENTITY_EXIST": const(False),
            "VMAG": lambda script, v, c: magnitude(as_vec(v[0])), "NORMALISE_VECTOR": normalise, "CROSS_PRODUCT": cross,
            "ATAN2": lambda script, v, c: math.degrees(math.atan2(v[0], v[1])), "SQRT": lambda script, v, c: math.sqrt(v[0]),
            "GET_ANGLE_BETWEEN_2D_VECTORS": angle_2d,
            "GET_OFFSET_FROM_COORD_AND_HEADING_IN_WORLD_COORDS": offset,
            "ARE_VECTORS_EQUAL": vectors_equal, "ARE_VECTORS_ALMOST_EQUAL": almost_equal,
            "IS_VECTOR_ZERO": lambda script, v, c: all(as_vec(v[0])[k] == 0 for k in "xyz"),
            "IS_BIT_SET": bit, "IS_STRING_NULL_OR_EMPTY": string_empty, "IS_STRING_NULL": string_empty,
            "ARE_STRINGS_EQUAL": strings_equal,
            "GET_NUM_DLC_WEAPONS": lambda script, v, c: len(self.dlc), "GET_DLC_WEAPON_DATA": dlc_data,
            "GET_NUM_DLC_WEAPON_COMPONENTS": dlc_comp_count, "GET_DLC_WEAPON_COMPONENT_DATA": dlc_comp,
            "IS_WEAPON_VALID": weapon_valid, "GET_WEAPONTYPE_GROUP": fact("group", hashed=True),
            "GET_WEAPON_CLIP_SIZE": fact("clip"), "GET_WEAPONTYPE_MODEL": fact("model", hashed=True),
            "GET_WEAPON_TINT_COUNT": fact("tints"),
            # The player: on PC, not a returning console player, nothing bought yet, nothing locked.
            "IS_LAST_GEN_PLAYER": const(False), "HAS_LAST_GEN_PLAYER_GOT_SPECIAL_EDITION": const(False),
            "HAS_LAST_GEN_PLAYER_GOT_COLLECTORS_EDITION": const(False), "IS_PC_VERSION": const(True),
            "IS_PS3_VERSION": const(False), "IS_XBOX360_VERSION": const(False), "IS_PLAYSTATION_PLATFORM": const(False),
            "IS_XBOX_PLATFORM": const(False), "GET_CLOUD_TIME_AS_INT": const(2 ** 31 - 1),
            "HAS_PLAYER_FOUND_DOUBLE_ACTION_REVOLVER": const(True), "IS_DLC_WEAPON_LOCKED_BY_SCRIPT": const(False),
            "IS_GAME_LINKED_TO_SOCIAL_CLUB": const(True),
            "GET_CURRENT_GAMEMODE": lambda script, v, c: script.enums.get("GAMEMODE_FM", Sym("GAMEMODE_FM")),
            "IS_MP_INDEPENDENCE_PACK_PRESENT": const(True), "NETWORK_IS_SIGNED_ONLINE": const(True),
            "PLAYER_ID": const(0), "PLAYER_PED_ID": const(0), "GET_ENTITY_MODEL": const(Sym("MP_M_FREEMODE_01")),
            "TEXT_LABEL_TO_STRING": text_label, "GET_STRING_FROM_TEXT_FILE": text_label, "CONVERT_TEXT_LABEL_TO_STRING": text_label,
        }

    # ---- helpers -----------------------------------------------------------------------------------------

    def name(self, value):
        """A weapon / attachment / ammo type as its game name."""
        if isinstance(value, Sym):
            return str(value)
        return self.names.get(value) or (f"0x{value & 0xFFFFFFFF:08X}" if value else "")

    def call(self, name, *args):
        return self.script.call(name, *args)

    def run(self, name, *args):
        """Call a function; a Cell among the arguments is passed by reference (`&` parameters)."""
        return self.script.invoke(name, [(a.get(), a) if isinstance(a, rscript.Cell) else (a, None) for a in args])

    @staticmethod
    def ref(value=None):
        return rscript.Cell({0: Struct() if value is None else value}, 0)

    def dlc_wall(self):
        """Their list of DLC weapons for the wall, built once from the game's own weapon list."""
        if "g_sDLCWeapons" not in self.script.globals:
            self.script.globals["g_sDLCWeapons"] = Struct()
            self.run("INITIALISE_GUNSHOP_DLC_WEAPONS", rscript.Cell(self.script.globals, "g_sDLCWeapons"))
        return rscript.Cell(self.script.globals, "g_sDLCWeapons")

    def enum_name(self, prefix: str, value) -> str:
        for name, v in self.enums.items():
            if v == value and name.startswith(prefix):
                return name
        return str(value)

    # ---- what the tool asks ------------------------------------------------------------------------------

    def slot(self, shop: int, group: int, slot: int):
        """One place on the wall of a shop, or None when nothing hangs there."""
        weapon = self.ref()
        if not self.run("GET_GUNCLUB_WEAPON_DATA_FOR_GROUP_SLOT", shop, self.dlc_wall(), weapon, group, slot, False):
            return None
        data = weapon.get()
        if not self.run("IS_GUNSHOP_WEAPON_SAFE_TO_CREATE", data["eWeapon"], data["eType"], False):
            return None
        return data

    def shop(self, key: str) -> dict:
        shop = self.enums[key]
        info = self.ref()
        self.run("GET_GUNCLUB_SHOP_DATA", info, shop)
        info = info.get()
        keeper = info["sShopKeeper"]
        result = {"key": key, "interior": self.call("GET_SHOP_INTERIOR_TYPE", shop), "coords": vec(self.call("GET_SHOP_COORDS", shop)),
                  "room": info["iRoomKey"] & 0xFFFFFFFF,
                  "keeper": {"model": str(keeper["model"]), "pos": vec(keeper["vPosIdle"]), "heading": round(keeper["fHeadIdle"], 3)},
                  "locates": [], "groups": {}, "slots": [], "hides": [], "props": []}
        for index in range(info["iLocateCount"]):
            locate = self.ref()
            self.run("GET_GUNCLUB_SHOP_LOCATE_DATA", locate, shop, index)
            locate = locate.get()
            entries = []
            for i in (0, 1):
                a, b, size = locate["vEntryPos"][i * 2], locate["vEntryPos"][i * 2 + 1], locate["fEntrySize"][i]
                if size:
                    entries.append([vec(a), vec(b), round(size, 4)])
            result["locates"].append({"type": self.enum_name("LOCATE_TYPE_", locate["eType"]), "label": locate["sLabel"] or "",
                                      "pos": vec(locate["vLocatePos"]), "entries": entries,
                                      "browsePos": vec(locate["vPlayerBrowsePos"]), "browseHead": round(locate["fPlayerBrowseHead"], 3)})
        # What the script hides of the map and puts in its place when browsing starts.
        self.dlc_wall()
        self.recorded = {"hides": [], "props": []}
        self.script.globals["sData"] = Struct(sShopInfo=info)
        self.script.globals["bMapObjectsHidden"] = False
        self.script.globals["fModelHideRadius"] = 0.001
        self.run("REQUEST_GUNSHOP_CABINET_PROPS")
        self.run("SET_GUNSHOP_WEAPON_VISIBILITY", True, False)
        seen = set()
        for hide in self.recorded["hides"]:
            mark = json.dumps(hide, sort_keys=True)
            if mark not in seen and not hide["model"].startswith("0x"):
                seen.add(mark)
                result["hides"].append(hide)
        result["props"] = self.recorded["props"]
        self.recorded = None
        found = {}
        for group in range(GROUPS):
            for slot in range(SLOTS):
                data = self.slot(shop, group, slot)
                # WEAPON_OBJECT marks a hook kept for a weapon sold in the console stores.
                if data is not None and self.name(data["eWeapon"]) != "OBJECT":
                    found[(group, slot)] = data
        for (group, slot), data in found.items():
            if str(group) not in result["groups"]:
                g = self.ref()
                self.run("GET_GUNCLUB_SHOP_GROUP_DATA", shop, g, group)
                result["groups"][str(group)] = {"label": g.get()["sLabel"] or "", "pos": vec(g.get()["vGroupPos"])}
            entry = {"group": group, "slot": slot, "weapon": self.name(data["eWeapon"]), "hash": data["eWeapon"] & 0xFFFFFFFF,
                     "type": self.enum_name("ITEM_TYPE_", data["eType"]), "ammoType": self.name(data["eAmmoType"]),
                     "clip": data["iDefaultClipSize"], "pos": vec(data["vDefaultPos"]), "rot": vec(data["vDefaultRot"]),
                     "selPos": vec(data["vSelectedPosOffset"]), "selRot": vec(data["vSelectedRotOffset"]), "nav": {}}
            for close in (False, True):
                info_cell, browse = self.ref(), self.ref()
                info_cell.get()["eShop"] = shop
                browse.get().update(iCurrentCam=0, iCurrentGroup=group, iCurrentItem=slot)
                self.run("GET_GUNCLUB_SHOP_BROWSE_CAM_DATA_WITH_WEAPON_HINT", info_cell, browse, self.ref(data), close)
                cam = info_cell.get()["sCameras"][0]
                entry["camClose" if close else "cam"] = {"pos": vec(cam["vPos"]), "rot": vec(cam["vRot"]), "fov": round(cam["fFOV"], 3)}
            for direction, enum in zip(DIRECTIONS, ("STICK_DIR_N", "STICK_DIR_S", "STICK_DIR_W", "STICK_DIR_E")):
                weapon, ngroup, nslot = self.ref(0), self.ref(0), self.ref(0)
                if not self.run("GET_GUNSHOP_WEAPON_IN_THIS_DIRECTION", self.enums[enum], data["eWeapon"], group, slot, shop,
                                weapon, ngroup, nslot):
                    continue
                target = None       # their caller scans every slot and the last match wins
                for (g2, s2), other in found.items():
                    if other["eWeapon"] == weapon.get() and weapon.get() != 0 or (g2, s2) == (ngroup.get(), nslot.get()):
                        target = [g2, s2]
                if target and target != [group, slot]:
                    entry["nav"][direction] = target
            name, desc = self.ref(""), self.ref("")
            self.run("GET_GUNCLUB_WEAPON_TEXT", self.dlc_wall(), group, slot, name, desc, shop)
            entry["label"], entry["desc"] = str(name.get() or ""), str(desc.get() or "")
            result["slots"].append(entry)
        return result

    def prices(self, weapon: int, level: int = 0) -> dict:
        cost, ammo, per_unit = self.ref(0), self.ref(0), self.ref(False)
        self.run("GET_GUNSHOP_WEAPON_COST", weapon, cost, ammo, per_unit, level)
        return {"cost": cost.get(), "ammo": ammo.get()}

    def components(self, weapon: int) -> list:
        """The attachments their shop lists for a weapon, in their order."""
        found = []
        for index in range(64):
            comp = self.ref()
            if not self.run("GET_GUNCLUB_WEAPON_COMP_DATA", comp, weapon, index, True):
                break
            data = comp.get()
            name, desc = self.ref(""), self.ref("")
            self.run("GET_GUNCLUB_WEAPON_COMP_TEXT", weapon, index, name, desc)
            found.append({"component": self.name(data["eWeaponComp"]), "hash": data["eWeaponComp"] & 0xFFFFFFFF,
                          "modType": self.enum_name("", data["eModType"]) if data["eModType"] in self.mod_types else str(data["eModType"]),
                          "count": data["iModTypeCount"], "default": bool(data["bDefault"]), "cost": data["iCost"],
                          "label": str(name.get() or ""), "desc": str(desc.get() or "")})
        return found

    def tints(self, weapon: int) -> list:
        found = []
        for index in range(64):
            tint = self.ref()
            self.run("GET_GUNCLUB_WEAPON_TINT_DATA", tint, weapon, index, True)
            data = tint.get()
            if data["iTintIndex"] in (-1, 0) and not data["sLabel"]:
                break
            found.append({"index": data["iTintIndex"], "label": str(data["sLabel"]), "desc": str(data["sDesc"] or ""),
                          "cost": data["iCost"], "type": self.enum_name("GUNSHOP_TINT_", data["eTintType"])})
        return found

    def ammo_count(self, weapon: int, kind: str, clip: int) -> int:
        """Rounds one ammo purchase gives: their rule in the menu builder (a clip, doubled for most guns)."""
        count = clip
        if kind == "ITEM_TYPE_GUN" and self.name(weapon) != "WEAPON_RAILGUN" \
                and not self.run("HAS_WEAPON_GOT_GUNRUNNING_AMMO_TYPE", weapon) \
                and not self.run("DOES_DLC_PISTOL_BELONG_IN_CABINET", weapon):
            count *= 2
        if self.name(weapon) == "WEAPON_MACHINEPISTOL":
            count += count // 2
        return count


def signed(value: int) -> int:
    value &= 0xFFFFFFFF
    return value - (1 << 32) if value >= (1 << 31) else value


def cmd_probe(args):
    guns = Guns()
    parsed = []
    for a in args[1:]:
        parsed.append(guns.enums[a] if a in guns.enums else float(a) if re.fullmatch(r"-?\d+\.\d*", a) else
                      int(a) if re.fullmatch(r"-?\d+", a) else a)
    print(guns.call(args[0], *parsed))
    print("unknown:", dict(guns.script.unknown))


def write(name: str, data) -> None:
    (HERE / name).write_bytes(json.dumps(data, indent=1).encode("utf-8"))


def cmd_wall():
    guns = Guns()
    shops = [guns.shop(key) for key in SHOPS]
    write("rs_wall.json", {"shops": shops})
    for shop in shops:
        print(f"{shop['key']:16} {shop['interior']:7} {len(shop['slots'])} slots, {len(shop['locates'])} browse spots, clerk {shop['keeper']['model']}")
    print("no answer for:", dict(guns.script.unknown))


def cmd_catalogue():
    """Everything sold, from the first shop's wall (every shop sells the same): prices as story mode
    and as Online, attachments, tints, text labels."""
    wall = json.loads((HERE / "rs_wall.json").read_text(encoding="utf-8"))["shops"][0]
    online, story = Guns(online=True), Guns(online=False)
    weapons, labels = {}, set()
    for slot in wall["slots"]:
        weapon = signed(slot["hash"])
        kind = slot["type"]
        level = slot["slot"] if kind == "ITEM_TYPE_ARMOUR" else 0
        key = f"ARMOUR_{level}" if kind == "ITEM_TYPE_ARMOUR" else slot["weapon"]
        entry = {"weapon": slot["weapon"], "hash": slot["hash"], "type": kind, "label": slot["label"], "desc": slot["desc"],
                 "clip": slot["clip"], "level": level,
                 "story": story.prices(weapon, level), "online": online.prices(weapon, level),
                 "inStory": bool(story.run("IS_WEAPON_FOR_SINGLE_PLAYER", weapon, online.enums[kind])),
                 "ammoCount": story.ammo_count(weapon, kind, slot["clip"]),
                 "components": [], "tints": []}
        if kind in ("ITEM_TYPE_GUN", "ITEM_TYPE_MELEE"):
            by_hash = {c["hash"]: c for c in online.components(weapon)}
            for comp in story.components(weapon):          # story prices where story mode sells the attachment
                if comp["hash"] in by_hash:
                    by_hash[comp["hash"]]["storyCost"] = comp["cost"]
            entry["components"] = list(by_hash.values())
            online_tints = {t["index"]: t for t in online.tints(weapon)}
            for tint in story.tints(weapon):
                if tint["index"] in online_tints:
                    online_tints[tint["index"]]["storyCost"] = tint["cost"]
            entry["tints"] = list(online_tints.values())
        weapons[key] = entry
        labels.update([entry["label"], entry["desc"]])
        for part in entry["components"] + entry["tints"]:
            labels.update([part["label"], part["desc"]])
    for shop in json.loads((HERE / "rs_wall.json").read_text(encoding="utf-8"))["shops"]:
        labels.update(group["label"] for group in shop["groups"].values())
        labels.update(locate["label"] for locate in shop["locates"])
    labels.update(MENU_LABELS)
    labels.discard("")
    write("rs_catalogue.json", {"weapons": weapons, "labels": sorted(labels)})
    parts = sum(len(w["components"]) for w in weapons.values())
    tints = sum(len(w["tints"]) for w in weapons.values())
    print(f"{len(weapons)} things sold, {parts} attachments, {tints} tints, {len(labels)} text labels")
    print("no answer for (online):", dict(online.script.unknown))
    print("no answer for (story):", dict(story.script.unknown))


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "probe":
        cmd_probe(sys.argv[2:])
    elif command == "wall":
        cmd_wall()
    elif command == "catalogue":
        cmd_catalogue()
    elif command == "all":
        cmd_wall()
        cmd_catalogue()
    else:
        print(__doc__)
