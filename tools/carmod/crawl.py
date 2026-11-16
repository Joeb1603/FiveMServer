"""Walk Rockstar's Los Santos Customs menu like a player, in our interpreter.

Their shop runs one procedure per frame (UPDATE_CARMOD_SELECTION_AND_DRAW_HUD): it reads the pad, moves
the camera, and runs the stage of the menu that is open (DO_STAGE_ENGINE, DO_STAGE_PAINTJOB...), which
builds its rows, previews the highlighted one on the car and buys on select. Here that procedure is run
frame by frame for a stand-in car (rockstar.CarMod) with:

- the pad answered by us (down, select), so every row of every page is reached the way a player does;
- the car simulated (Car): what their code sets with SET_VEHICLE_MOD, SET_VEHICLE_COLOURS... it reads
  back with GET_VEHICLE_MOD... A row's effect is what highlighting it changed on the car;
- the menu natives recorded (ADD_MENU_ITEM_TEXT: the rows' labels and prices as their menu draws them);
- the camera natives recorded (where their camera sits for each page, relative to the car);
- buying answered yes and recorded (PURCHASE_CARMOD_ITEM with its price).

Selecting a row is tried on a copy of the whole state (their globals and the car), so the walk never has
to come back out of a submenu or undo a purchase.

    python tools/carmod/crawl.py <model> [--depth N] [--shop SUPERMOD]    print the tree for one car
    python tools/carmod/crawl.py all [--shop SUPERMOD] [--workers N] [--fresh] [--retry]
    python tools/carmod/crawl.py upgrades [--workers N]     Benny's conversions, field by field (rs_upgrades.json.gz)

--shop SUPERMOD walks Benny's (CARMOD_SHOP_SUPERMOD), which only exists in GTA Online: their script runs
as Online runs it (NETWORK_IS_GAME_IN_PROGRESS true, Online prices); the output is rs_menus_bennys.json.gz.
"""
import copy
import gzip
import hashlib
import json
import math
import sys
import time
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rockstar  # noqa: E402
from rscript import Struct, Sym, Vec, as_vec  # noqa: E402

VEH = rockstar.VEH


def sp_priced_menus() -> set:
    """The menus their story-mode prices know (the CASEs of GET_SP_CARMOD_MENU_OPTION_COST); any other
    falls through to its RETURN 350, a placeholder: story mode never sold those parts."""
    text = (rockstar.rscript.SOURCE / "multiplayer/include/public/net_mod_value.sch").read_text(encoding="latin-1")
    body = text[text.index("FUNC INT GET_SP_CARMOD_MENU_OPTION_COST"):]
    body = body[:body.index("ENDFUNC")]
    import re
    return set(re.findall(r"CASE\s+(CMM_\w+)", body))


SP_PRICED = sp_priced_menus()


class Car:
    """The stand-in car's appearance, as the natives see it."""

    PARTS = ("colours", "extra", "mod1", "mod2", "neon")    # lists whose places are set one at a time

    def __init__(self, row: dict):
        colours = row.get("colours") or [0, 0]
        self.s = {
            "mods": {}, "var": {}, "toggles": {}, "colours": list(colours[:2]), "extra": [0, 0],
            "mod1": [0, 0, 0], "mod2": [0, 0], "tint": max(0, row.get("windowTint", 0)), "neon": [False, False, False, False],
            "neonColour": [255, 0, 255], "smoke": [255, 255, 255], "plate": row.get("plateType", 0),
            "wheelType": row.get("wheelType", 0), "livery": -1, "livery2": -1, "xenon": 255,
            "interior": 0, "dashboard": 0, "burst": True, "extras": {x: True for x in row.get("extras", [])},
            "customPrimary": None, "customSecondary": None,
        }

    def snapshot(self):
        return copy.deepcopy(self.s)

    @staticmethod
    def diff(before: dict, after: dict) -> dict:
        out = {}
        for key, value in after.items():
            if before.get(key) != value:
                if isinstance(value, dict):
                    blank = {"mods": -1, "var": False, "toggles": False}.get(key, None)
                    sub = {k: v for k, v in value.items() if before.get(key, {}).get(k, blank) != v}
                    gone = [k for k in before.get(key, {}) if k not in value and before[key][k] != blank]
                    if not sub and not gone:
                        continue
                    out[key] = {str(k): v for k, v in sub.items()}
                    for k in gone:
                        out[key][str(k)] = None
                elif key in Car.PARTS and isinstance(value, list) and isinstance(before.get(key), list):
                    # colours, neons, mod colours: only the places that changed (a secondary colour row
                    # must not put the primary back to how the car came in)
                    out[key] = {str(i): v for i, v in enumerate(value) if i >= len(before[key]) or before[key][i] != v}
                else:
                    out[key] = value
        return out


FILLED = ("colours", "extra", "mod1", "mod2", "neon", "extras", "tint", "plate", "livery", "livery2", "xenon",
          "interior", "dashboard", "smoke", "neonColour", "burst")


def complete(items: dict, snaps: dict) -> None:
    """A row's effect is measured against the car the walk drove in, and a page is shared with every car
    that sees the same page. So a row that sets something to the value that car already had (its colour,
    the page's wheel type) would lose it for every other car. Put back what the row sets:
    - a row that fits a rim (mod 23/24) carries the wheel type its page set;
    - a key (or a place of a colour list) that most of the page's rows set is set by the others too, to
      the value they left on the car. Mod slots are left to the build ("stock" rows get the slot's none)."""
    rows = {r: i for r, i in items.items() if "opens" not in i and not i.get("upgrade") and r in snaps}
    for r, info in rows.items():
        mods = info["effect"].get("mods") or {}
        if ("23" in mods or "24" in mods) and "wheelType" not in info["effect"]:
            info["effect"]["wheelType"] = snaps[r]["wheelType"]
    if len(rows) < 3:
        return
    counts = Counter()
    for info in rows.values():
        for key, value in info["effect"].items():
            if key not in FILLED:
                continue
            if isinstance(value, dict):
                counts.update((key, sub) for sub in value)
            else:
                counts[(key, None)] += 1
    for (key, sub), n in counts.items():
        if n * 2 < len(rows) or n == len(rows):
            continue
        for r, info in rows.items():
            effect, now = info["effect"], snaps[r][key]
            if sub is None:
                effect.setdefault(key, now)
            elif key in Car.PARTS:
                place = int(sub)
                if place < len(now):
                    effect.setdefault(key, {}).setdefault(sub, now[place])
            elif isinstance(now, dict):
                value = now.get(sub, now.get(int(sub)) if sub.lstrip("-").isdigit() else None)
                effect.setdefault(key, {}).setdefault(sub, value)


class Crawler:
    def __init__(self, model: str, shop: str = "CARMOD_SHOP_06_BT1", online: bool = False):
        self.cm = rockstar.CarMod(online=online)
        self.cm.use(model, shop)
        self.name = model
        self.row = self.cm.car
        self.car = Car(self.row)
        self.enums = self.cm.enums
        self.pressed = None
        self.menu_log = []            # what the menu natives were asked this frame
        self.cams = []                # camera calls this frame
        self.bought = []              # purchases this frame
        self.frames = 0
        self.pages, self.cache = {}, {}
        # What their code does to the car while a page is open, apart from the parts (Benny's opens the
        # boot for the trunk and hydraulics, the bonnet for the engine bay, raises the rear...): kept apart
        # from the car's state, so it never counts as part of a row's effect.
        self.pose = {"doors": {}, "raise": {}, "scenes": []}
        self.install()
        g = self.cm.script.globals
        g["iTransactionState"] = self.enums.get("VEHICLE_MOD_TRANSACTION_INVALID", 0)
        # The car comes in with one neon strip (the left) fitted: their neon colour page only opens on a car
        # that has a neon kit (CMOD_NOKIT), and with no full layout fitted every layout row gets bought
        # (a fitted row is never bought, so its price would be missing). build.py knows this (NEON_START).
        self.car.s["neon"] = [True, False, False, False]
        self.cm.call("STORE_DEFAULT_VEHICLE_STATE", VEH)
        self.initial = self.car.snapshot()     # the car as it drove in: every effect is measured against it
        sd = g["sData"]
        sd["eMenu"] = self.enums["CMM_MOD"]
        sd["bMenuInitialised"] = False
        sd["iMenuDepth"] = 1
        sd["sShopInfo"]["sCameras"] = Struct({0: Struct(camID=7)})   # the browse camera their intro made
        sd["sBrowseInfo"]["eStage"] = self.enums.get("SHOP_BROWSE_STAGE_BROWSING", 0)   # past their intro
        if shop == "CARMOD_SHOP_SUPERMOD":
            # What their shop does on entry (carmod_shop_core 78860): the custom models this car can become.
            models = Struct()
            for i in range(int(self.cm.call("GET_NUM_SUPERMOD_VARIATION", self.cm.model) or 0)):
                models[i] = self.cm.call("GET_VEHICLE_SUPERMOD_MODEL", self.cm.model, i)
            g["eSupermodModel"] = models

    # ---- natives -------------------------------------------------------------------------------------

    def install(self) -> None:
        n = self.cm.script.natives
        s = lambda: self.car.s  # noqa: E731

        def out(c, i, value):
            if i < len(c) and c[i] is not None:
                c[i].set(value)

        def setter(fn):
            def answer(script, v, c):
                if v and v[0] == VEH:
                    fn(v)
                return 0
            return answer

        def set_mod(v):
            s()["mods"][int(v[1])] = int(v[2])
            s()["var"][int(v[1])] = bool(v[3]) if len(v) > 3 else False

        def remove_mod(v):
            s()["mods"].pop(int(v[1]), None)

        def get_colours(script, v, c):
            out(c, 1, s()["colours"][0])
            out(c, 2, s()["colours"][1])
            return 0

        def get_extra(script, v, c):
            out(c, 1, s()["extra"][0])
            out(c, 2, s()["extra"][1])
            return 0

        def get_mod1(script, v, c):
            for i, value in enumerate(s()["mod1"]):
                out(c, i + 1, value)
            return 0

        paints = self.cm.dump.get("paints", {})

        def paint(kind, index) -> dict:
            """The game's paint list entry (name, colour index) for a paint type and a place in its list."""
            entries = paints.get(f"p{int(kind)}", [])
            return entries[int(index)] if isinstance(index, int) and 0 <= index < len(entries) else {}

        def set_mod1(v):                       # the game also sets the primary colour index from its list
            s()["mod1"] = [v[1], v[2], v[3]]
            if "index" in paint(v[1], v[2]):
                s()["colours"][0] = paint(v[1], v[2])["index"]

        def set_mod2(v):
            s()["mod2"] = [v[1], v[2]]
            if "index" in paint(v[1], v[2]):
                s()["colours"][1] = paint(v[1], v[2])["index"]

        def get_mod2(script, v, c):
            for i, value in enumerate(s()["mod2"]):
                out(c, i + 1, value)
            return 0

        def get_rgb(key):
            def answer(script, v, c):
                for i, value in enumerate(s()[key]):
                    out(c, i + 1, value)
                return 0
            return answer

        def neon(v):
            s()["neon"][int(v[1])] = bool(v[2])

        def extra(v):
            s()["extras"][int(v[1])] = not bool(v[2])

        def pressed(script, v, c):
            return self.pressed is not None and v[1] == self.pressed

        def menu(kind):
            def answer(script, v, c):
                self.menu_log.append((kind, list(v)))
                return 0
            return answer

        def cam(kind):
            def answer(script, v, c):
                self.cams.append((kind, [rockstar.vec(x) if isinstance(x, Struct) else x for x in v[1:]]))
                return 0
            return answer

        def purchase(script, v, c):
            self.bought.append({"cost": v[0], "type": self.cm.enum_name("ITEM_TYPE_", v[1]) if len(v) > 1 else ""})
            return True

        wheels = self.cm.dump.get("wheels", {}).get("bati" if self.row.get("bike") else "sultan", {})
        base_mods, base_label = n["GET_NUM_VEHICLE_MODS"], n["GET_MOD_TEXT_LABEL"]

        def wheel_list(slot):
            kind = wheels.get(f"t{s()['wheelType']}", {})
            return kind.get("labels", []) if slot == 23 else kind.get("rear", [])

        def num_mods(script, v, c):          # rims depend on the wheel type the car has now
            if int(v[1]) in (23, 24) and wheels:
                return len(wheel_list(int(v[1])))
            return base_mods(script, v, c)

        def mod_label(script, v, c):
            if int(v[1]) in (23, 24) and wheels:
                rims = wheel_list(int(v[1]))
                return rims[v[2]] if 0 <= v[2] < len(rims) else ""
            return base_label(script, v, c)

        n.update({
            "GET_NUM_VEHICLE_MODS": num_mods, "GET_MOD_TEXT_LABEL": mod_label,
            "SET_VEHICLE_MOD": setter(set_mod), "REMOVE_VEHICLE_MOD": setter(remove_mod),
            "GET_VEHICLE_MOD": lambda script, v, c: s()["mods"].get(int(v[1]), -1),
            "GET_VEHICLE_MOD_VARIATION": lambda script, v, c: s()["var"].get(int(v[1]), False),
            "TOGGLE_VEHICLE_MOD": setter(lambda v: s()["toggles"].__setitem__(int(v[1]), bool(v[2]))),
            "IS_TOGGLE_MOD_ON": lambda script, v, c: s()["toggles"].get(int(v[1]), False),
            "SET_VEHICLE_COLOURS": setter(lambda v: s().__setitem__("colours", [v[1], v[2]])),
            "GET_VEHICLE_COLOURS": get_colours,
            "SET_VEHICLE_EXTRA_COLOURS": setter(lambda v: s().__setitem__("extra", [v[1], v[2]])),
            "GET_VEHICLE_EXTRA_COLOURS": get_extra,
            "SET_VEHICLE_MOD_COLOR_1": setter(set_mod1), "SET_VEHICLE_MOD_COLOR_2": setter(set_mod2),
            "GET_VEHICLE_MOD_COLOR_1": get_mod1, "GET_VEHICLE_MOD_COLOR_2": get_mod2,
            "GET_VEHICLE_MOD_COLOR_1_NAME": lambda script, v, c: paint(s()["mod1"][0], s()["mod1"][1]).get("name", ""),
            "GET_VEHICLE_MOD_COLOR_2_NAME": lambda script, v, c: paint(s()["mod2"][0], s()["mod2"][1]).get("name", ""),
            "SET_VEHICLE_WINDOW_TINT": setter(lambda v: s().__setitem__("tint", v[1])),
            "GET_VEHICLE_WINDOW_TINT": lambda script, v, c: s()["tint"],
            "SET_VEHICLE_NEON_ENABLED": setter(neon),
            "GET_VEHICLE_NEON_ENABLED": lambda script, v, c: s()["neon"][int(v[1])],
            "SET_VEHICLE_NEON_COLOUR": setter(lambda v: s().__setitem__("neonColour", [v[1], v[2], v[3]])),
            "GET_VEHICLE_NEON_COLOUR": get_rgb("neonColour"),
            "SET_VEHICLE_TYRE_SMOKE_COLOR": setter(lambda v: s().__setitem__("smoke", [v[1], v[2], v[3]])),
            "GET_VEHICLE_TYRE_SMOKE_COLOR": get_rgb("smoke"),
            "SET_VEHICLE_NUMBER_PLATE_TEXT_INDEX": setter(lambda v: s().__setitem__("plate", v[1])),
            "GET_VEHICLE_NUMBER_PLATE_TEXT_INDEX": lambda script, v, c: s()["plate"],
            "SET_VEHICLE_WHEEL_TYPE": setter(lambda v: s().__setitem__("wheelType", v[1])),
            "GET_VEHICLE_WHEEL_TYPE": lambda script, v, c: s()["wheelType"],
            "SET_VEHICLE_LIVERY": setter(lambda v: s().__setitem__("livery", v[1])),
            "GET_VEHICLE_LIVERY": lambda script, v, c: s()["livery"],
            "SET_VEHICLE_LIVERY2": setter(lambda v: s().__setitem__("livery2", v[1])),
            "GET_VEHICLE_LIVERY2": lambda script, v, c: s()["livery2"],
            "SET_VEHICLE_XENON_LIGHT_COLOR_INDEX": setter(lambda v: s().__setitem__("xenon", v[1])),
            "GET_VEHICLE_XENON_LIGHT_COLOR_INDEX": lambda script, v, c: s()["xenon"],
            "SET_VEHICLE_EXTRA_COLOUR_5": setter(lambda v: s().__setitem__("interior", v[1])),
            "SET_VEHICLE_EXTRA_COLOUR_6": setter(lambda v: s().__setitem__("dashboard", v[1])),
            "GET_VEHICLE_EXTRA_COLOUR_5": lambda script, v, c: (out(c, 1, s()["interior"]), 0)[1],
            "GET_VEHICLE_EXTRA_COLOUR_6": lambda script, v, c: (out(c, 1, s()["dashboard"]), 0)[1],
            "SET_VEHICLE_TYRES_CAN_BURST": setter(lambda v: s().__setitem__("burst", bool(v[1]))),
            "GET_VEHICLE_TYRES_CAN_BURST": lambda script, v, c: s()["burst"],
            "SET_VEHICLE_EXTRA": setter(extra),
            "IS_VEHICLE_EXTRA_TURNED_ON": lambda script, v, c: s()["extras"].get(int(v[1]), False),
            "SET_VEHICLE_CUSTOM_PRIMARY_COLOUR": setter(lambda v: s().__setitem__("customPrimary", [v[1], v[2], v[3]])),
            "SET_VEHICLE_CUSTOM_SECONDARY_COLOUR": setter(lambda v: s().__setitem__("customSecondary", [v[1], v[2], v[3]])),
            "CLEAR_VEHICLE_CUSTOM_PRIMARY_COLOUR": setter(lambda v: s().__setitem__("customPrimary", None)),
            "CLEAR_VEHICLE_CUSTOM_SECONDARY_COLOUR": setter(lambda v: s().__setitem__("customSecondary", None)),
            "GET_IS_VEHICLE_PRIMARY_COLOUR_CUSTOM": lambda script, v, c: s()["customPrimary"] is not None,
            "GET_IS_VEHICLE_SECONDARY_COLOUR_CUSTOM": lambda script, v, c: s()["customSecondary"] is not None,
            # The car's doors, its hydraulics' raise and the audio scenes, while a page is open.
            "SET_VEHICLE_DOOR_OPEN": setter(lambda v: self.pose["doors"].__setitem__(int(v[1]), True)),
            "SET_VEHICLE_DOOR_SHUT": setter(lambda v: self.pose["doors"].__setitem__(int(v[1]), False)),
            "SET_VEHICLE_DOORS_SHUT": setter(lambda v: [self.pose["doors"].__setitem__(d, False) for d in list(self.pose["doors"])]),
            "GET_VEHICLE_DOOR_ANGLE_RATIO": lambda script, v, c: 1.0 if self.pose["doors"].get(int(v[1])) else 0.0,
            "IS_VEHICLE_DOOR_FULLY_OPEN": lambda script, v, c: bool(self.pose["doors"].get(int(v[1]))),
            "SET_HYDRAULIC_SUSPENSION_RAISE_FACTOR": setter(lambda v: self.pose["raise"].__setitem__(int(v[1]), round(float(v[2]), 3))),
            "START_AUDIO_SCENE": lambda script, v, c: (self.pose["scenes"].append(str(v[0])) if str(v[0]) not in self.pose["scenes"] else None, True)[1],
            "STOP_AUDIO_SCENE": lambda script, v, c: (self.pose["scenes"].remove(str(v[0])) if str(v[0]) in self.pose["scenes"] else None, 0)[1],
            "IS_AUDIO_SCENE_ACTIVE": lambda script, v, c: str(v[0]) in self.pose["scenes"],
            # The pad.
            "IS_CONTROL_JUST_PRESSED": pressed, "IS_CONTROL_PRESSED": pressed,
            "IS_DISABLED_CONTROL_JUST_PRESSED": pressed, "IS_DISABLED_CONTROL_PRESSED": pressed,
            "IS_USING_KEYBOARD_AND_MOUSE": lambda script, v, c: False,
            # The menu.
            "CLEAR_MENU_DATA": menu("clear"), "SET_MENU_TITLE": menu("title"), "ADD_MENU_ITEM_TEXT": menu("text"),
            "ADD_MENU_ITEM_TEXT_COMPONENT_INT": menu("int"), "ADD_MENU_ITEM_TEXT_COMPONENT_ICON": menu("icon"),
            "ADD_MENU_ITEM_TEXT_COMPONENT_LITERAL_STRING": menu("literal"),
            "ADD_MENU_ITEM_TEXT_COMPONENT_STRING": menu("string"),
            "SET_CURRENT_MENU_ITEM_DESCRIPTION": menu("desc"),
            # Their camera.
            "SET_CAM_COORD": cam("coord"), "POINT_CAM_AT_COORD": cam("at"), "SET_CAM_FOV": cam("fov"),
            "SET_CAM_PARAMS": cam("params"), "POINT_CAM_AT_ENTITY": cam("atEntity"),
            # Mods stream in at once; cameras exist once made.
            "HAS_PRELOAD_MODS_FINISHED": lambda script, v, c: True, "PRELOAD_VEHICLE_MOD": lambda script, v, c: 0,
            "RELEASE_PRELOAD_MODS": lambda script, v, c: 0, "IS_VEHICLE_MOD_GEN9_EXCLUSIVE": lambda script, v, c: False,
            "CREATE_CAM": lambda script, v, c: 7, "CREATE_CAM_WITH_PARAMS": lambda script, v, c: 7,
            "CREATE_CAMERA": lambda script, v, c: 7, "DOES_CAM_EXIST": lambda script, v, c: v[0] == 7,
            # The shop.
            "PURCHASE_CARMOD_ITEM": purchase, "IS_CAR_APP_ORDER_PENDING": lambda script, v, c: False, "IS_SHOP_PED_OK": lambda script, v, c: True,
            # A model's name in the game's text (Benny's upgrade rows): the dump's display label.
            "GET_DISPLAY_NAME_FROM_VEHICLE_MODEL": lambda script, v, c: self.cm.cars.get(str(v[0]).lower(), {}).get("display", "CARNOTFOUND"),
            "PLAY_CARMOD_PED_AMBIENT_SPEECH": lambda script, v, c: 0, "WAIT": lambda script, v, c: 0,
        })

    # ---- frames --------------------------------------------------------------------------------------

    def frame(self, press: str = None) -> None:
        self.pressed = self.enums[press] if press else None
        self.menu_log, self.cams, self.bought = [], [], []
        self.frames += 1
        self.cm.call("UPDATE_CARMOD_SELECTION_AND_DRAW_HUD")
        self.pressed = None
        # The end of their DO_BROWSE_STAGE: once the parts asked for have streamed in (at once here),
        # every slot is fitted with what the menu chose.
        g = self.cm.script.globals
        if g["bPreloadMods"]:
            for slot in range(int(self.enums.get("MAX_VEHICLE_MOD_SLOTS", 50))):
                self.cm.call("SET_CURRENT_VEHICLE_MOD", slot, True)
            g["bPreloadMods"] = False

    @property
    def sd(self):
        return self.cm.script.globals["sData"]

    def state(self):
        return (copy.deepcopy(self.cm.script.globals), self.car.snapshot(), copy.deepcopy(self.pose))

    def restore(self, snap) -> None:
        self.cm.script.globals.clear()
        self.cm.script.globals.update(copy.deepcopy(snap[0]))
        self.car.s = copy.deepcopy(snap[1])
        self.pose = copy.deepcopy(snap[2])

    def posed(self) -> dict:
        """The pose now, without what is closed / not raised (empty when the car is as it came in)."""
        out = {}
        doors = sorted(d for d, opened in self.pose["doors"].items() if opened)
        if doors:
            out["doors"] = doors
        lifted = {str(w): f for w, f in self.pose["raise"].items() if f}
        if lifted:
            out["raise"] = lifted
        if self.pose["scenes"]:
            out["scenes"] = sorted(self.pose["scenes"])
        return out

    def page_rows(self) -> dict:
        """The rows the last menu build drew: {row: {"label", "right", "ints", "icons"}}."""
        rows, last = {}, None
        title = None
        for kind, v in self.menu_log:
            if kind == "title":
                title = v[0]
            elif kind == "text":            # (row, label, number of components, selectable): left column, then right
                row = rows.setdefault(v[0], {"label": "", "right": "", "ints": [], "icons": []})
                if not row["label"] and "_left" not in row:
                    row["label"] = str(v[1])
                    row["_left"] = True
                else:
                    row["right"] = str(v[1])
                if len(v) > 3 and not v[3]:
                    row["locked"] = True
                last = row
            elif kind in ("int", "literal", "string") and last is not None:
                last["ints"].append(v[0])
            elif kind == "icon" and last is not None:
                last["icons"].append(self.cm.enum_name("MENU_ICON_", v[0]))
        for row in rows.values():
            row.pop("_left", None)
        return {"title": title, "rows": rows}

    def camera(self) -> dict:
        """Where their orbit camera is aimed for what is highlighted: their own numbers (the angle round
        the car, the height above the ground, the distance, the look-at offset), read after the frame."""
        g = self.cm.script.globals
        cam = g["sCarModCamera"] if isinstance(g["sCarModCamera"], Struct) else Struct()
        look = as_vec(g["vLastDefaultLookAtOffset"]) or Vec()
        return {"cam": self.cm.enum_name("MOD_CAM_", g["eCurrentBrowseCam"]),
                "angle": round(float(g["fLastDefaultYOffset"] or 0), 3), "z": round(float(g["fLastDefaultZOffset"] or 0), 3),
                "r": round(float(cam["fMaxHRadius"] or 4.9225), 4), "minZ": round(float(cam["fMinGndHeight"] or 0.7), 3),
                "maxZ": round(float(cam["fMaxGndHeight"] or 4.0), 3),
                "look": [round(look["x"], 3), round(look["y"], 3), round(look["z"], 3)]}

    # ---- the walk ------------------------------------------------------------------------------------

    def key(self) -> tuple:
        sd = self.sd
        return (int(sd["eMenu"]), int(sd["sBrowseInfo"]["iControl"] or 0), int(sd["iColourGroupControl"] or 0),
                int(self.car.s["wheelType"]))

    def walk(self, depth: int = 6) -> str:
        """The page open now (built this frame): all its rows and each row's submenu. Returns the page id
        in self.pages. A page that looks exactly like one walked before (same menu, rows and prices) is
        that page: its rows aren't walked again. A list (no row opens a submenu) is shared with every car;
        a page with submenus only within the car that walked it: two cars' category pages look the same,
        but what their rows open doesn't (a car used to get the spoilers of the car walked before it)."""
        page = self.page_rows()
        page["menu"] = self.cm.enum_name("CMM_", self.sd["eMenu"])
        page["control"] = int(self.sd["sBrowseInfo"]["iControl"] or 0)
        page["group"] = int(self.sd["iColourGroupControl"] or 0)
        key = self.key()
        sign = json.dumps([key, page["title"], sorted((k, r["label"], r["right"], r["ints"]) for k, r in page["rows"].items())],
                          default=str)
        entry = self.cache.setdefault(sign, {})
        if "*" in entry:
            return entry["*"]
        if self.name in entry:
            return entry[self.name]
        entry[self.name] = None                       # being walked: a loop back to it stays unresolved
        # What their menu priced each row at when it built the page (sData.iOptionCost), fitted rows too:
        # a row that is already on the car is never bought by the walk, so this is its price.
        costs = self.sd["iOptionCost"]
        page["costs"] = {str(k): v for k, v in costs.items() if isinstance(k, int) and isinstance(v, int)}             if isinstance(costs, Struct) else {}
        self.frame()                                  # their preview loads a part one frame and fits it the next
        page["camera"] = self.camera()
        page["pose"] = self.posed()
        if not self.cm.online and page["menu"] not in SP_PRICED:
            page["online"] = self.online_costs(page)
        current = self.sd["sBrowseInfo"]["iCurrentItem"]
        items, order, snaps = {}, [], {}
        upgrades = page["menu"] in ("CMM_SUPERMOD", "CMM_SUPERMOD_TWO")
        for _ in range(len(page["rows"]) + 2):
            if current in items or not isinstance(current, int) or current < 0:
                break
            order.append(current)
            here = self.state()
            info = {"effect": Car.diff(self.initial, self.car.s), "camera": self.camera()}
            snaps[current] = self.car.snapshot()
            if self.posed() != page["pose"]:
                info["pose"] = self.posed()           # a row that poses the car otherwise (a trunk with speakers)
            if upgrades:
                # Benny's upgrade: the row's custom model is their eSupermodModel[row]. Selecting it asks
                # for confirmation and then replaces the car (PROCCESS_SUPERMOD_VEHICLE_UPGRADE): that is
                # the shop's own code (pd_carmod), not walked here.
                target = (self.cm.script.globals["eSupermodModel"] or Struct()).get(current)
                info["upgrade"] = str(target).lower() if target not in (None, 0) else None
            if depth > 0 and not upgrades and not page["rows"].get(current, {}).get("locked"):
                self.frame("INPUT_FRONTEND_ACCEPT")
                info["bought"] = self.bought[:]
                opened = None
                if not self.sd["bMenuInitialised"] or self.key()[:3] != key[:3]:
                    self.frame()
                    if self.page_rows()["rows"]:
                        opened = self.walk(depth - 1)
                elif self.menu_log and any(k == "clear" for k, _ in self.menu_log) and self.page_rows()["rows"]:
                    opened = self.walk(depth - 1)
                if opened:
                    info["opens"] = opened
                self.restore(here)
            items[current] = info
            self.frame("INPUT_FRONTEND_DOWN")
            self.frame()
            nxt = self.sd["sBrowseInfo"]["iCurrentItem"]
            if nxt == current:
                break
            current = nxt
        page["order"] = order
        complete(items, snaps)
        for row, info in items.items():
            page["rows"].setdefault(row, {"label": "", "right": "", "ints": [], "icons": []}).update(info)
        page["rows"] = {str(k): v for k, v in page["rows"].items()}
        pid = hashlib.sha1(json.dumps(page, sort_keys=True, default=str).encode()).hexdigest()[:12]
        self.pages[pid] = page
        entry.pop(self.name, None)
        entry["*" if not any(info.get("opens") for info in items.values()) else self.name] = pid
        return pid

    def online_costs(self, page: dict) -> dict:
        """What GTA Online charges for each row of a page story mode has no price for (their
        GET_CARMOD_MENU_OPTION_COST as Online runs it, with Online's price class for this car)."""
        cm, g = self.cm, self.cm.script.globals
        keep = (cm.online, g["g_bInMultiplayer"], g["g_eModPriceVariation"])
        menu = self.sd["eMenu"]
        out = {}
        try:
            cm.online = True
            g["g_bInMultiplayer"] = True
            g["g_eModPriceVariation"] = cm.call("GET_PRICE_VARIATION_FOR_CATALOGUE")
            for row in page["rows"]:
                if isinstance(row, int):
                    cost = cm.call("GET_CARMOD_MENU_OPTION_COST", menu, row)
                    if isinstance(cost, (int, float)):
                        out[str(row)] = int(cost)
        finally:
            cm.online, g["g_bInMultiplayer"], g["g_eModPriceVariation"] = keep
        return out

    def refusal(self) -> str:
        """Why their shop turns this car away at the door, if it does (CAN_WE_USE_THIS_VEHICLE)."""
        reason = self.cm.ref(0)
        if self.cm.run("CAN_WE_USE_THIS_VEHICLE", VEH, False, reason):
            return ""
        return self.cm.enum_name("VEH_MODEL_FAIL_", reason.get())

    def run(self, depth: int = 6) -> str:
        self.frame()
        return self.walk(depth)


# A worker process keeps the pages it has walked from one batch to the next, per shop: their camera and
# prices differ between shops, so a page walked at one is never reused at another.
_PAGES, _CACHE = {}, {}

# The two kinds of shop: Los Santos Customs as story mode runs it, Benny's as GTA Online runs it.
SHOPS = {"LSC": ("CARMOD_SHOP_06_BT1", False, "rs_menus.json.gz"),
         "SUPERMOD": ("CARMOD_SHOP_SUPERMOD", True, "rs_menus_bennys.json.gz")}


def shop_arg() -> str:
    return sys.argv[sys.argv.index("--shop") + 1].upper() if "--shop" in sys.argv else "LSC"


def crawl_models(models: list, depth: int = 6, kind: str = "LSC") -> dict:
    """Walk several cars in one process, sharing pages between them (and with earlier batches)."""
    shop, online, _ = SHOPS[kind]
    pages, cache, cars = _PAGES.setdefault(kind, {}), _CACHE.setdefault(kind, {}), {}
    known = set(pages)
    for model in models:
        t = time.time()
        try:
            crawler = Crawler(model, shop, online)
            crawler.pages, crawler.cache = pages, cache
            why = crawler.refusal()
            root = None if why else crawler.run(depth)
            cars[model] = {"root": root, "refused": why, "frames": crawler.frames, "s": round(time.time() - t, 1)}
        except Exception as e:                      # noqa: BLE001 - one car failing is reported, not fatal
            cars[model] = {"root": None, "error": repr(e)[:300]}
    return {"pages": {pid: page for pid, page in pages.items() if pid not in known}, "cars": cars}


def show(pages: dict, pid: str, indent: int = 0, seen=None) -> None:
    seen = set() if seen is None else seen
    pad = "  " * indent
    page = pages.get(pid)
    if page is None or pid in seen:
        print(f"{pad}(page {pid} {'again' if page else 'unresolved'})")
        return
    seen.add(pid)
    print(f"{pad}[{page['menu']} c{page['control']} g{page['group']}] {page['title']}  {pid}  cam {page.get('camera', {}).get('cam')}")
    for row in page.get("order", []):
        r = page["rows"][str(row)]
        bought = ",".join(str(b["cost"]) for b in r.get("bought", []))
        print(f"{pad}  {row:3} {r['label']:14} {r['right']:10} {r['ints']} {json.dumps(r.get('effect'))[:80]} {('BUY ' + bought) if bought else ''}")
        if r.get("opens"):
            show(pages, r["opens"], indent + 2, seen)


# ---- Benny's upgrade: what their conversion puts on the new car -----------------------------------------

NEW = 5                         # the custom car their CONFIGURE_SUPERMOD_VEHICLE creates (entity id)


class Converter:
    """Their CONFIGURE_SUPERMOD_VEHICLE for one base car and one of its custom models, run on demand: give
    it the old car's state, get back the new car's state (Car.s of the custom model)."""

    def __init__(self, base: str, variant: int):
        self.c = c = Crawler(base, "CARMOD_SHOP_SUPERMOD", True)
        self.variant = variant
        self.target = c.cm.call("GET_VEHICLE_SUPERMOD_MODEL", c.cm.model, variant)
        self.custom_row = c.cm.cars.get(str(self.target).lower(), {})
        self.base_row, self.base_model = c.cm.car, c.cm.model
        self.old_stock = c.car.snapshot()
        self.globals = copy.deepcopy(c.cm.script.globals)
        self.new = None
        n = c.cm.script.natives

        def route(fn):                          # a native asked about the new car answers for it
            def answer(script, v, cells):
                if v and v[0] == NEW:
                    keep = c.car
                    c.cm.car, c.cm.model, c.car = self.custom_row, self.target, self.new
                    try:
                        return fn(script, [rockstar.VEH] + list(v[1:]), cells)
                    finally:
                        c.cm.car, c.cm.model, c.car = self.base_row, self.base_model, keep
                return fn(script, v, cells)
            return answer

        for name in list(n):
            n[name] = route(n[name])

        def create(script, v, cells):           # CREATE_NET_VEHICLE(&net, model, coords, heading, ...)
            if cells and cells[0] is not None:
                cells[0].set(NEW)
            return True

        n.update({"CREATE_NET_VEHICLE": create, "CREATE_VEHICLE": lambda script, v, cells: NEW,
                  "NET_TO_VEH": lambda script, v, cells: v[0], "VEH_TO_NET": lambda script, v, cells: v[0],
                  "DOES_ENTITY_EXIST": lambda script, v, cells: v[0] in (rockstar.VEH, NEW),
                  "IS_VEHICLE_DRIVEABLE": lambda script, v, cells: v[0] in (rockstar.VEH, NEW),
                  "IS_ENTITY_DEAD": lambda script, v, cells: False,
                  "HAS_MODEL_LOADED": lambda script, v, cells: True, "REQUEST_MODEL": lambda script, v, cells: 0,
                  "HAS_PRELOAD_MODS_FINISHED": lambda script, v, cells: True, "PRELOAD_VEHICLE_MOD": lambda script, v, cells: 0})

    def run(self, old: dict) -> dict:
        c = self.c
        g = c.cm.script.globals
        g.clear()
        g.update(copy.deepcopy(self.globals))
        c.car.s = copy.deepcopy(old)
        # Their snapshot loops over COUNT_OF(iModIndex): give the arrays their declared size (the
        # interpreter counts an array by what was written to it).
        slots, var_slots = int(c.enums.get("MAX_VEHICLE_MOD_SLOTS", 50)), int(c.enums.get("MAX_VEHICLE_MOD_VAR_SLOTS", 2))
        g["sDefaultVehState"] = Struct(VehicleSetup=Struct(iModIndex=Struct({i: 0 for i in range(slots)}),
                                                           iModVariation=Struct({i: 0 for i in range(var_slots)})))
        c.cm.call("STORE_DEFAULT_VEHICLE_STATE", rockstar.VEH)
        self.new = Car(self.custom_row)
        g["vehSupermod"] = 0
        for _ in range(20):
            if c.cm.call("CONFIGURE_SUPERMOD_VEHICLE", self.variant):
                break
        return self.new.s


def probe_values(row: dict, key: str) -> list:
    """The values one field of the old car is asked with (each alone, the rest stock)."""
    if key.startswith("mods."):
        n = (row.get("slots") or {}).get(f"s{key[5:]}", {}).get("n", 0)
        return list(range(min(n, 80)))
    return {"toggles.18": [True], "toggles.20": [True], "toggles.22": [True], "xenon": list(range(14)) + [255],
            "colours": [[37, 12]], "extra": [[5, 88]], "mod1": [[1, 4, 6]], "mod2": [[1, 9]], "tint": [1, 2, 3, 4, 5],
            "neonColour": [[11, 22, 33]], "smoke": [[44, 55, 66]], "plate": [1, 2, 3, 4, 5], "wheelType": list(range(13)),
            "livery": [0, 1, 2], "neon": [[True, False, False, False], [False, True, False, False], [False, False, True, False], [False, False, False, True]],
            "burst": [False], "customPrimary": [[1, 2, 3]], "customSecondary": [[4, 5, 6]]}.get(key, [])


def put(state: dict, key: str, value) -> None:
    if "." in key:
        group, sub = key.split(".")
        state[group][int(sub)] = value
    else:
        state[key] = copy.deepcopy(value)


def upgrade_table(base: str, variant: int) -> dict:
    """What their conversion does, field by field: the new car's state from a stock old car ("stock"), and
    for each field of the old car and each value it can have, what that changes on the new car compared
    with the stock result ("when": {"mods.11": {"2": {...}}}). Their rules are per field (a mod is copied,
    xenons only in their default colour, a Tornado's wings become chassis...), so the client rebuilds their
    result from these: stock, then each of the old car's non-stock fields."""
    conv = Converter(base, variant)
    row = conv.base_row
    stock_old = conv.old_stock
    stock_old["mods"], stock_old["toggles"] = {}, {}
    stock_old["neon"] = [False, False, False, False]      # (the crawl's own car comes in with one strip)
    stock_new = copy.deepcopy(conv.run(stock_old))
    keys = [f"mods.{s}" for s in range(50) if (row.get("slots") or {}).get(f"s{s}", {}).get("n")]
    keys += ["toggles.18", "toggles.20", "toggles.22", "xenon", "colours", "extra", "mod1", "mod2", "tint", "neonColour",
             "smoke", "plate", "wheelType", "livery", "neon", "burst", "customPrimary", "customSecondary"]
    when = {}
    for key in keys:
        for value in probe_values(row, key):
            old = copy.deepcopy(stock_old)
            if key == "xenon":
                old["toggles"][22] = True
            put(old, key, value)
            changed = Car.diff(stock_new, conv.run(old))
            if changed:
                when.setdefault(key, {})[json.dumps(value)] = changed
    # A field whose every value arrives unchanged in the same place is simply copied.
    copied = []
    for key, table in list(when.items()):
        group, _, sub = key.partition(".")
        same = True
        for value, changed in table.items():
            v = json.loads(value)
            got = changed.get(group, {}).get(sub) if sub else changed.get(group)
            if isinstance(got, dict) and isinstance(v, list):      # a list diff comes as {place: value}
                got = [got.get(str(i), stock_new[group][i]) for i in range(len(v))]
            if got != v or len(changed) != 1 or (sub and len(changed[group]) != 1):
                same = False
                break
        if same:
            copied.append(key)
            del when[key]
    return {"base": base, "variant": variant, "model": str(conv.target).lower(),
            "stock": Car.diff(Car(conv.custom_row).s, stock_new), "copied": sorted(copied), "when": when}


def upgrade_pairs() -> list:
    """(base, variant) for every car of the dump their Benny's turns into a custom model."""
    cm = rockstar.CarMod(online=True)
    cm.use("sultan", "CARMOD_SHOP_SUPERMOD")
    pairs = []
    for model in land_models():
        for variant in range(int(cm.call("GET_NUM_SUPERMOD_VARIATION", Sym(model.upper())) or 0)):
            target = cm.call("GET_VEHICLE_SUPERMOD_MODEL", Sym(model.upper()), variant)
            if target not in (0, None) and str(target).lower() in cm.cars:
                pairs.append((model, variant))
    return pairs


def _upgrade(pair):
    try:
        return upgrade_table(*pair)
    except Exception as e:                      # noqa: BLE001 - reported, not fatal
        return {"base": pair[0], "variant": pair[1], "error": repr(e)[:300]}


def upgrades_all(workers: int) -> None:
    from multiprocessing import Pool
    pairs = upgrade_pairs()
    t = time.time()
    with Pool(workers) as pool:
        tables = list(pool.imap_unordered(_upgrade, pairs))
    tables.sort(key=lambda r: (r["base"], r["variant"]))
    rockstar.write("rs_upgrades.json.gz", {"upgrades": tables}, zipped=True)
    bad = [r for r in tables if r.get("error")]
    print(f"{len(tables)} upgrades, {len(bad)} failed, {time.time() - t:.0f}s")
    for r in tables:
        print(f"  {r['base']:12} -> {r.get('model', '?'):12} copied {len(r.get('copied', []))}, rules {len(r.get('when', {}))}" + (f"  FAILED {r['error']}" if r.get("error") else ""))


def land_models() -> list:
    """Every model a player can drive into the shop: cars, bikes and quads (their script decides the rest)."""
    cars = rockstar.load_dump().get("cars", {})
    return sorted(name for name, row in cars.items()
                  if (row.get("car") or row.get("bike") or row.get("quad")) and not row.get("bicycle")
                  and not any(row.get(k) for k in ("boat", "plane", "heli", "train", "jetski")))


def crawl_all(workers: int, kind: str = "LSC") -> None:
    """Every land vehicle, split over worker processes; pages are merged by content (same id = same page)."""
    from functools import partial as bind
    from multiprocessing import Pool
    output = SHOPS[kind][2]
    models = land_models()
    partial = HERE / "audit" / output.replace(".json.gz", ".partial.json.gz")   # resumable: what earlier (stopped) runs finished
    pages, cars = {}, {}
    if not partial.exists() and "--retry" in sys.argv and (HERE / output).exists():
        partial = HERE / output                              # the last full run: walk again only the cars that failed
    if partial.exists() and "--fresh" not in sys.argv:
        done = json.loads(gzip.decompress(partial.read_bytes()))
        pages, cars = done["pages"], {m: c for m, c in done["cars"].items() if not c.get("error")}
        print(f"resuming: {len(cars)} cars already walked")
    todo = [m for m in models if m not in cars]
    chunks = [todo[i:i + 4] for i in range(0, len(todo), 4)]
    t = time.time()
    with Pool(workers) as pool:
        for n, result in enumerate(pool.imap_unordered(bind(crawl_models, depth=6, kind=kind), chunks)):
            pages.update(result["pages"])
            cars.update(result["cars"])
            if n % 10 == 0 and partial.name != output:
                partial.parent.mkdir(exist_ok=True)
                partial.write_bytes(gzip.compress(json.dumps({"pages": pages, "cars": cars}).encode(), mtime=0))
                print(f"  {len(cars)}/{len(models)} cars, {len(pages)} pages, {time.time() - t:.0f}s", flush=True)
    rockstar.write(output, {"pages": pages, "cars": cars}, zipped=True)
    if partial.name != output:
        partial.unlink(missing_ok=True)
    bad = {m: c.get("error") for m, c in cars.items() if c.get("error")}
    refused = {m: c["refused"] for m, c in cars.items() if c.get("refused")}
    print(f"{len(cars)} cars, {len(pages)} pages, {len(refused)} refused, {len(bad)} failed, {time.time() - t:.0f}s")
    for model, error in list(bad.items())[:20]:
        print("  FAILED", model, error)


if __name__ == "__main__" and len(sys.argv) > 1 and sys.argv[1] == "upgrades":
    upgrades_all(int(sys.argv[sys.argv.index("--workers") + 1]) if "--workers" in sys.argv else 14)
elif __name__ == "__main__" and len(sys.argv) > 1 and sys.argv[1] == "all":
    crawl_all(int(sys.argv[sys.argv.index("--workers") + 1]) if "--workers" in sys.argv else 14, shop_arg())
elif __name__ == "__main__":
    model = sys.argv[1] if len(sys.argv) > 1 else "sultan"
    depth = int(sys.argv[sys.argv.index("--depth") + 1]) if "--depth" in sys.argv else 6
    t = time.time()
    result = crawl_models([model], depth, shop_arg())
    car = result["cars"][model]
    print(car)
    if car.get("root"):
        show(result["pages"], car["root"])
    print(f"{len(result['pages'])} pages, {time.time() - t:.0f}s")
