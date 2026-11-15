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

    python tools/carmod/crawl.py <model> [--depth N]    print the tree for one car
"""
import copy
import gzip
import hashlib
import json
import math
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rockstar  # noqa: E402
from rscript import Struct, Sym, Vec, as_vec  # noqa: E402

VEH = rockstar.VEH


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


class Crawler:
    def __init__(self, model: str):
        self.cm = rockstar.CarMod()
        self.cm.use(model)
        self.row = self.cm.car
        self.car = Car(self.row)
        self.enums = self.cm.enums
        self.pressed = None
        self.menu_log = []            # what the menu natives were asked this frame
        self.cams = []                # camera calls this frame
        self.bought = []              # purchases this frame
        self.frames = 0
        self.pages, self.cache = {}, {}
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
        return (copy.deepcopy(self.cm.script.globals), self.car.snapshot())

    def restore(self, snap) -> None:
        self.cm.script.globals.clear()
        self.cm.script.globals.update(copy.deepcopy(snap[0]))
        self.car.s = copy.deepcopy(snap[1])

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
        that page: its rows aren't walked again, for this car or the next."""
        page = self.page_rows()
        page["menu"] = self.cm.enum_name("CMM_", self.sd["eMenu"])
        page["control"] = int(self.sd["sBrowseInfo"]["iControl"] or 0)
        page["group"] = int(self.sd["iColourGroupControl"] or 0)
        key = self.key()
        sign = json.dumps([key, page["title"], sorted((k, r["label"], r["right"], r["ints"]) for k, r in page["rows"].items())],
                          default=str)
        if sign in self.cache:
            return self.cache[sign]
        self.cache[sign] = None                       # being walked: a loop back to it stays unresolved
        # What their menu priced each row at when it built the page (sData.iOptionCost), fitted rows too:
        # a row that is already on the car is never bought by the walk, so this is its price.
        costs = self.sd["iOptionCost"]
        page["costs"] = {str(k): v for k, v in costs.items() if isinstance(k, int) and isinstance(v, int)}             if isinstance(costs, Struct) else {}
        self.frame()                                  # their preview loads a part one frame and fits it the next
        page["camera"] = self.camera()
        current = self.sd["sBrowseInfo"]["iCurrentItem"]
        items, order = {}, []
        for _ in range(len(page["rows"]) + 2):
            if current in items or not isinstance(current, int) or current < 0:
                break
            order.append(current)
            here = self.state()
            info = {"effect": Car.diff(self.initial, self.car.s), "camera": self.camera()}
            if depth > 0 and not page["rows"].get(current, {}).get("locked"):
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
        for row, info in items.items():
            page["rows"].setdefault(row, {"label": "", "right": "", "ints": [], "icons": []}).update(info)
        page["rows"] = {str(k): v for k, v in page["rows"].items()}
        pid = hashlib.sha1(json.dumps(page, sort_keys=True, default=str).encode()).hexdigest()[:12]
        self.pages[pid] = page
        self.cache[sign] = pid
        return pid

    def refusal(self) -> str:
        """Why their shop turns this car away at the door, if it does (CAN_WE_USE_THIS_VEHICLE)."""
        reason = self.cm.ref(0)
        if self.cm.run("CAN_WE_USE_THIS_VEHICLE", VEH, False, reason):
            return ""
        return self.cm.enum_name("VEH_MODEL_FAIL_", reason.get())

    def run(self, depth: int = 6) -> str:
        self.frame()
        return self.walk(depth)


_PAGES, _CACHE = {}, {}         # a worker process keeps the pages it has walked from one batch to the next


def crawl_models(models: list, depth: int = 6) -> dict:
    """Walk several cars in one process, sharing pages between them (and with earlier batches)."""
    pages, cache, cars = _PAGES, _CACHE, {}
    known = set(pages)
    for model in models:
        t = time.time()
        try:
            crawler = Crawler(model)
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


def land_models() -> list:
    """Every model a player can drive into the shop: cars, bikes and quads (their script decides the rest)."""
    cars = rockstar.load_dump().get("cars", {})
    return sorted(name for name, row in cars.items()
                  if (row.get("car") or row.get("bike") or row.get("quad")) and not row.get("bicycle")
                  and not any(row.get(k) for k in ("boat", "plane", "heli", "train", "jetski")))


def crawl_all(workers: int) -> None:
    """Every land vehicle, split over worker processes; pages are merged by content (same id = same page)."""
    from multiprocessing import Pool
    models = land_models()
    partial = HERE / "audit" / "rs_menus.partial.json.gz"      # resumable: what earlier (stopped) runs finished
    pages, cars = {}, {}
    if not partial.exists() and "--retry" in sys.argv and (HERE / "rs_menus.json.gz").exists():
        partial = HERE / "rs_menus.json.gz"                  # the last full run: walk again only the cars that failed
    if partial.exists() and "--fresh" not in sys.argv:
        done = json.loads(gzip.decompress(partial.read_bytes()))
        pages, cars = done["pages"], {m: c for m, c in done["cars"].items() if not c.get("error")}
        print(f"resuming: {len(cars)} cars already walked")
    todo = [m for m in models if m not in cars]
    chunks = [todo[i:i + 4] for i in range(0, len(todo), 4)]
    t = time.time()
    with Pool(workers) as pool:
        for n, result in enumerate(pool.imap_unordered(crawl_models, chunks)):
            pages.update(result["pages"])
            cars.update(result["cars"])
            if n % 10 == 0 and partial.name != "rs_menus.json.gz":
                partial.parent.mkdir(exist_ok=True)
                partial.write_bytes(gzip.compress(json.dumps({"pages": pages, "cars": cars}).encode(), mtime=0))
                print(f"  {len(cars)}/{len(models)} cars, {len(pages)} pages, {time.time() - t:.0f}s", flush=True)
    rockstar.write("rs_menus.json.gz", {"pages": pages, "cars": cars}, zipped=True)
    if partial.name != "rs_menus.json.gz":
        partial.unlink(missing_ok=True)
    bad = {m: c.get("error") for m, c in cars.items() if c.get("error")}
    refused = {m: c["refused"] for m, c in cars.items() if c.get("refused")}
    print(f"{len(cars)} cars, {len(pages)} pages, {len(refused)} refused, {len(bad)} failed, {time.time() - t:.0f}s")
    for model, error in list(bad.items())[:20]:
        print("  FAILED", model, error)


if __name__ == "__main__" and len(sys.argv) > 1 and sys.argv[1] == "all":
    crawl_all(int(sys.argv[sys.argv.index("--workers") + 1]) if "--workers" in sys.argv else 14)
elif __name__ == "__main__":
    model = sys.argv[1] if len(sys.argv) > 1 else "sultan"
    depth = int(sys.argv[sys.argv.index("--depth") + 1]) if "--depth" in sys.argv else 6
    t = time.time()
    result = crawl_models([model], depth)
    car = result["cars"][model]
    print(car)
    if car.get("root"):
        show(result["pages"], car["root"])
    print(f"{len(result['pages'])} pages, {time.time() - t:.0f}s")
