"""Ask Rockstar's own GTA Online property scripts where everything is, for the apartments and garages.

    python tools/property/rockstar.py all        every command below
    python tools/property/rockstar.py data       Online's property table (mpProperties, as their start-up fills
                                                 it) and every property data function their property scripts
                                                 call, tabulated for every argument they use -> rs_property.json
    python tools/property/rockstar.py scenes     their six property cutscenes (walk in, on foot into the garage,
                                                 drive in, walk out, on foot out, drive out) per building and
                                                 entrance -> rs_scenes.json
    python tools/property/rockstar.py vehicles   what the car websites sell: per site and vehicle, the colour each
                                                 button picks, and per colour the model, price and vehicle set-up
                                                 their purchase path makes -> rs_vehicles.json.gz
    python tools/property/rockstar.py values     every vehicle model's value data (insurance premium, sell value...)
                                                 and their garage rules for it -> rs_values.json.gz
    python tools/property/rockstar.py probe NAME [args]   call one of their functions and print what it gives

Nothing is copied from the source (stuff-for-claude/GTAV Source, not part of the repo): tools/clothing/rscript.py
runs their functions as they are. The set-up is the phone tool's (tools/phone/rockstar.py: GTA Online, the
tunables' defaults, everything unlocked), with their property files added.

The inside positions of the apartments live in game metadata in the shipped game
(GET_BASE_ELEMENT_LOCATION_FROM_METADATA_BLOCK); that native is answered from raw/elements.json, which
dump.py elements reads from the game.
"""
import gzip
import importlib.util
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rscript  # noqa: E402
from rscript import Struct, Sym, as_vec  # noqa: E402


def _load(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


phone = _load("phone_rockstar", HERE.parent / "phone" / "rockstar.py")

PUBLIC = "multiplayer/include/public/"
SCENE_FILES = [f"{PUBLIC}net_realty_{n}_scene_public.sch" for n in range(1, 7)]
EXTRA_FILES = SCENE_FILES + ["singleplayer/include/public/SceneTool_public.sch", f"{PUBLIC}net_saved_vehicles.sch"]

PROPERTIES = range(1, 86)          # the classic apartments, stilt houses, garages and custom apartments
ENTRANCES = range(0, 3)            # MAX_ENTRANCES
GARAGE_SIZES = (2, 6, 10)          # PROP_GARAGE_SIZE_2 / _6 / _10
VARIATIONS = range(0, 9)           # custom apartment styles (GET_MAX_INTERIOR_VARIATIONS_FOR_PROPERTY)
BUTTONS = range(0, 64)             # button indexes asked of their colour pickers (g_iLastSelectedWebIndex)
PICK_NONE = -99                    # "no colour picked" while asking them
MOD_SLOTS = 49                     # MAX_VEHICLE_MOD_SLOTS
EXTRA_BITS = 0x0700_01FF           # VEHICLE_SETUP_FLAG_EXTRA_0..8 and _9..11 (bits 24-26)
GAMEPLAY_CAM = -9999               # stands in for the live gameplay camera's position / rotation / FOV
# Their six cutscene functions (net_realty_n_scene_public.sch); only the first takes the entrance.
SCENES = {1: "Private_Get_NET_REALTY_1_SCENE", 2: "Private_Get_net_realty_2_scene",
          3: "Private_Get_net_realty_3_scene", 4: "Private_Get_NET_REALTY_4_SCENE",
          5: "Private_Get_NET_REALTY_5_SCENE", 6: "Private_Get_NET_REALTY_6_SCENE"}


def plain(value):
    """Their values as JSON: structs and arrays as objects keyed by field / index, vectors as [x, y, z],
    model and enum symbols by name."""
    if isinstance(value, Struct):
        return {str(k): plain(v) for k, v in value.items()}
    if isinstance(value, dict):
        return {str(k): plain(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [plain(v) for v in value]
    v = as_vec(value) if not isinstance(value, (int, float, str, bool)) else None
    if v is not None:
        return [round(v["x"], 4), round(v["y"], 4), round(v["z"], 4)]
    if isinstance(value, Sym):
        return str(value)
    if isinstance(value, float):
        return round(value, 5)
    if isinstance(value, (int, str, bool)) or value is None:
        return value
    return str(value)


def empty(value) -> bool:
    """Nothing set: every number zero, every string empty (their functions leave an unknown case untouched)."""
    if isinstance(value, dict):
        return all(empty(v) for v in value.values())
    if isinstance(value, list):
        return all(empty(v) for v in value)
    return value in (0, 0.0, "", None, False, "DUMMY_MODEL_FOR_SCRIPT")


class Realty(phone.Phone):
    def __init__(self):
        path = HERE / "raw" / "elements.json"
        self.elements = json.loads(path.read_text(encoding="utf-8"))["blocks"] if path.exists() else {}
        super().__init__(EXTRA_FILES)
        self.fill_properties()

    def natives(self) -> dict:
        natives = super().natives()

        def metadata(script, v, c):
            """GET_BASE_ELEMENT_LOCATION_FROM_METADATA_BLOCK(&loc, &rot, element, block), as the game answers."""
            row = self.elements.get(str(int(v[3])), {}).get(str(int(v[2])))
            if row is None:
                return False
            if c[0] is not None:
                c[0].set(rscript.Vec(row[0], row[1], row[2]))
            if c[1] is not None:
                c[1].set(rscript.Vec(row[3], row[4], row[5]))
            return True

        natives["GET_BASE_ELEMENT_LOCATION_FROM_METADATA_BLOCK"] = metadata

        # What kind of vehicle a model is, from the car mod tool's dump of every model (their vehicle rules ask).
        def kind(flag):
            def answer(script, v, c):
                row = self.models().get(str(v[0]).lower())
                return bool(row and row.get(flag))
            return answer

        for native, flag in (("IS_THIS_MODEL_A_CAR", "car"), ("IS_THIS_MODEL_A_BIKE", "bike"),
                             ("IS_THIS_MODEL_A_QUADBIKE", "quad"), ("IS_THIS_MODEL_A_BICYCLE", "bicycle"),
                             ("IS_THIS_MODEL_A_BOAT", "boat"), ("IS_THIS_MODEL_A_HELI", "heli"),
                             ("IS_THIS_MODEL_A_PLANE", "plane"), ("IS_THIS_MODEL_A_TRAIN", "train"),
                             ("IS_THIS_MODEL_A_JETSKI", "jetski"), ("IS_THIS_MODEL_AN_AMPHIBIOUS_CAR", "amphib")):
            natives[native] = kind(flag)
        # Scenes without a shot of their own start from wherever the gameplay camera is: GAMEPLAY_CAM marks it
        # (the client puts the live camera in its place).
        natives["GET_GAMEPLAY_CAM_COORD"] = lambda s, v, c: rscript.Vec(GAMEPLAY_CAM, GAMEPLAY_CAM, GAMEPLAY_CAM)
        natives["GET_GAMEPLAY_CAM_ROT"] = lambda s, v, c: rscript.Vec(GAMEPLAY_CAM, GAMEPLAY_CAM, GAMEPLAY_CAM)
        natives["GET_GAMEPLAY_CAM_FOV"] = lambda s, v, c: float(GAMEPLAY_CAM)
        return natives

    # ---- calling their data functions ----------------------------------------------------------------------

    def func(self, name: str, *args):
        """A FUNC's return value."""
        return plain(self.script.call(name, *args))

    def out(self, name: str, *args, value=None):
        """A PROC whose first argument is filled in: that argument."""
        cell = self.ref(value)
        self.run(name, cell, *args)
        return plain(cell.get())

    def outs(self, name: str, kinds: list, *args):
        """A FUNC or PROC with several out arguments first (kinds: initial values), then args:
        [return value, out1, out2, ...]."""
        cells = [self.ref(k) for k in kinds]
        result = self.run(name, *cells, *args)
        return [plain(result)] + [plain(c.get()) for c in cells]

    # ---- the property data -------------------------------------------------------------------------------

    def properties(self) -> dict:
        table = self.script.globals["mpProperties"]
        return {str(i): plain(table[i]) for i in PROPERTIES}

    def buildings(self) -> list:
        return sorted({self.script.call("GET_PROPERTY_BUILDING", i) for i in PROPERTIES} - {0})

    def tables(self) -> dict:
        t = {}

        def put(name, key, value, keep_empty=False):
            if keep_empty or not empty(value):
                t.setdefault(name, {})[str(key)] = value

        buildings = self.buildings()
        e = self.enums
        # Per property.
        for p in PROPERTIES:
            for name in ("GET_PROPERTY_BUILDING", "GET_PROPERTY_SIZE_TYPE", "GET_PROPERTY_GARAGE_SIZE",
                         "GET_PROPERTY_LOCATION_TYPE", "GET_BASE_PROPERTY_FROM_PROPERTY", "GET_MP_PROPERTY_VALUE",
                         "GET_MP_PROPERTY_ORIGINAL_VALUE", "GET_MAX_INTERIOR_VARIATIONS_FOR_PROPERTY",
                         "IS_PROPERTY_CUSTOM_APARTMENT", "IS_PROPERTY_STILT_APARTMENT",
                         "IS_PROPERTY_ORIGINAL_HIGH_END_APT", "IS_PROPERTY_ONLY_A_GARAGE",
                         "GET_PROPERTY_NAME", "GET_PROPERTY_DESCRIPTION", "GET_PROPERTY_ADDRESS",
                         "GET_PROPERTY_GARAGE_DESCRIPTION", "GET_MP_HOUSE_INTERIOR_MIDPOINT",
                         "GET_MP_GARAGE_INTERIOR_MIDPOINT", "IS_PROPERTY_IN_CITY_BOUNDS"):
                put(name, p, self.func(name, p), keep_empty=True)
            put("GET_BASE_INTERIOR_LOCATION", p, self.func("GET_BASE_INTERIOR_LOCATION", p))
            spawns = self.ref()
            self.run("GET_HOUSE_RESPAWN_COORDS", p, spawns, -1)
            put("GET_HOUSE_RESPAWN_COORDS", p, plain(spawns.get()))
            loc, heading = self.ref(rscript.Vec(0, 0, 0)), self.ref(0.0)
            self.run("GET_PROPERTY_WARDROBE_LOCATION", p, loc, heading, -1)
            put("GET_PROPERTY_WARDROBE_LOCATION", p, [plain(loc.get()), plain(heading.get())])
            for garage in (False, True):
                locs, heads = self.ref(Struct()), self.ref(Struct())
                ok = self.run("GET_PLAYER_PROPERTY_WARP_IN_LOCATION", locs, heads, p, garage)
                if ok:
                    put("GET_PLAYER_PROPERTY_WARP_IN_LOCATION", f"{p}:{int(garage)}", [plain(locs.get()), plain(heads.get())])
            for i in range(0, 16):
                cam = self.ref()
                self.run("GET_CAR_MANAGEMENT_CAMERAS", p, i, cam)
                put("GET_CAR_MANAGEMENT_CAMERAS", f"{p}:{i}", plain(cam.get()))
                put("GET_PROPERTY_CAMERA_DETAILS", f"{p}:{i}", self.out("GET_PROPERTY_CAMERA_DETAILS", p, i))
                put("GET_APARTMENT_ENTRY_CUSTOM_SPAWN_LOCATIONS", f"{p}:{i}",
                    self.func("GET_APARTMENT_ENTRY_CUSTOM_SPAWN_LOCATIONS", p, i))
                put("GET_GARAGE_ENTRY_CUSTOM_SPAWN_LOCATIONS", f"{p}:{i}",
                    self.func("GET_GARAGE_ENTRY_CUSTOM_SPAWN_LOCATIONS", p, i))
                put("GET_APARTMENT_TO_GARAGE_ENTRY_CUSTOM_SPAWN_LOCATIONS", f"{p}:{i}",
                    self.func("GET_APARTMENT_TO_GARAGE_ENTRY_CUSTOM_SPAWN_LOCATIONS", p, i))
            for el in range(0, 40):
                put("GET_INTERIOR_SYNC_SCENE_LOCATION", f"{p}:{el}", self.func("GET_INTERIOR_SYNC_SCENE_LOCATION", p, el, -1))
            for door in range(0, 12):
                for var in ([-1] + list(range(1, 9)) if self.script.call("IS_PROPERTY_CUSTOM_APARTMENT", p) else [-1]):
                    # [location, door, their return value]. FALSE still fills a door: the high-end entrance,
                    # which INIT_PROPERTY_DOORS doesn't add to the door system (SERVER_CREATE_DOORS puts a frozen
                    # copy of it in its place instead).
                    r = self.outs("GET_PROPERTY_INTERIOR_DOORS", [Struct(), Struct()], p, door, -1, var)
                    if not empty(r[2].get("doormodel") if isinstance(r[2], dict) else None):
                        put("GET_PROPERTY_INTERIOR_DOORS", f"{p}:{door}:{var}", r[1:] + [bool(r[0])])
            for var in VARIATIONS:
                put("GET_PROPERTY_INTERIOR_NAME", f"{var}:{p}", self.func("GET_PROPERTY_INTERIOR_NAME", var, p))
                put("GET_MP_PROPERTY_INTERIOR_VALUE", f"{var}:{p}", self.func("GET_MP_PROPERTY_INTERIOR_VALUE", var, p))
                put("DISABLE_INTERIOR_VARIATION", f"{var}:{p}", self.func("DISABLE_INTERIOR_VARIATION", var, p), keep_empty=True)
        # Per building.
        for b in buildings:
            put("GET_MP_PROPERTY_BUILDING_WORLD_POINT", b, self.func("GET_MP_PROPERTY_BUILDING_WORLD_POINT", b))
            put("GET_BUILDING_PROPERTIES", b, self.out("GET_BUILDING_PROPERTIES", b))
            put("GET_BUILDING_EXTERIOR_DETAILS_FULL", b, self.out("GET_BUILDING_EXTERIOR_DETAILS_FULL", b))
            put("GET_FOR_SALE_DETAILS", b, self.out("GET_FOR_SALE_DETAILS", b))
            put("GET_MP_FAKE_GARAGE_DRIVE_DATA", b, self.out("GET_MP_FAKE_GARAGE_DRIVE_DATA", b))
            put("GET_BUILDING_LOBBY_DETAILS", b, self.out("GET_BUILDING_LOBBY_DETAILS", b))
            put("GET_BUILDING_EXTENDED_GARAGE_LOCATE", b, self.out("GET_BUILDING_EXTENDED_GARAGE_LOCATE", b))
            put("GET_MP_PROP_BLOCKING_OBJECT_DETAILS", b, self.out("GET_MP_PROP_BLOCKING_OBJECT_DETAILS", b))
            for el in range(0, 8):
                put("GET_EXTERIOR_SYNC_SCENE_LOCATION", f"{b}:{el}", self.func("GET_EXTERIOR_SYNC_SCENE_LOCATION", b, el))
            for door in range(0, 12):
                r = self.outs("GET_BUILDING_DOOR_DETAILS", [Struct(), Struct(), False], b, door)
                if r[0]:
                    put("GET_BUILDING_DOOR_DETAILS", f"{b}:{door}", r[1:])
            for i in range(0, 12):
                put("GET_INTERIOR_TRANSITION_SPAWN_COORDS", f"{b}:{i}", self.func("GET_INTERIOR_TRANSITION_SPAWN_COORDS", b, i))
            for ent in ENTRANCES:
                put("GET_BUILDING_EXT_ENTRANCE_AREA", f"{b}:{ent}", self.func("GET_BUILDING_EXT_ENTRANCE_AREA", b, ent))
                for walk in (False, True):
                    cam = self.ref()
                    self.run("GET_PROPERTY_TRANSITION_CAM_DETAILS", b, ent, walk, cam)
                    put("GET_PROPERTY_TRANSITION_CAM_DETAILS", f"{b}:{ent}:{int(walk)}", plain(cam.get()))
                for name in ("GET_TRANSITION_BUZZ_SCENE_DETAILS", "GET_TRANSITION_ENTER_SCENE_DETAILS",
                             "GET_TRANSITION_EXIT_SCENE_DETAILS", "GET_TRANSITION_BUZZ_CAM_DETAILS"):
                    cell = self.ref()
                    self.run(name, b, cell, ent)
                    put(name, f"{b}:{ent}", plain(cell.get()))
                put("GET_TRANSITION_EXIT_SCENE_ANIM_DICT", f"{b}:{ent}", self.func("GET_TRANSITION_EXIT_SCENE_ANIM_DICT", b, ent))
                for var in range(0, 3):
                    put("GET_SPECIAL_PROPERTY_DOOR_FOR_ANIMATION", f"{b}:{ent}:{var}",
                        self.func("GET_SPECIAL_PROPERTY_DOOR_FOR_ANIMATION", b, ent, var))
                for i in range(0, 12):
                    cell = self.ref()
                    self.run("GET_TRANSITION_ANIM_CUSTOM_EXIT_SPAWN_COORDS", b, ent, i, cell)
                    put("GET_TRANSITION_ANIM_CUSTOM_EXIT_SPAWN_COORDS", f"{b}:{ent}:{i}", plain(cell.get()))
        # Per garage size.
        for size in GARAGE_SIZES:
            put("GET_GARAGE_DETAILS_FOR_SIZE", size, self.out("GET_GARAGE_DETAILS_FOR_SIZE", size))
            put("GET_GARAGE_EXIT_WALK_TO_LOCATIONS", size, self.out("GET_GARAGE_EXIT_WALK_TO_LOCATIONS", size))
            for i in range(0, 4):
                put("GET_GARAGE_SYNC_SCENE_LOCATION", f"{i}:{size}", self.out("GET_GARAGE_SYNC_SCENE_LOCATION", i, size))
                put("GET_GARAGE_BIKE_BRACKET_LOCATION", f"{size}:{i}", self.out("GET_GARAGE_BIKE_BRACKET_LOCATION", size, i))
                put("GET_BIKE_SELECTION_LOCATE", f"{size}:{i}", self.out("GET_BIKE_SELECTION_LOCATE", size, i))
            for i in range(0, 12):
                put("GET_CUSTOM_WARP_TO_LOCATION", f"{size}:{i}", self.func("GET_CUSTOM_WARP_TO_LOCATION", size, i))
        # Saved vehicles: each owned slot's display slots, how many vehicles a property holds, and back.
        for slot in range(0, 30):
            for name in ("GET_PROPERTY_SLOT_DISPLAY_START_INDEX", "GET_PROPERTY_SLOT_DISPLAY_END_INDEX"):
                put(name, slot, self.func(name, slot), keep_empty=True)
        for p in PROPERTIES:
            put("GET_MAX_NUMBER_OF_VEHICLES_IN_PROPERTY", f"-1:{p}", self.func("GET_MAX_NUMBER_OF_VEHICLES_IN_PROPERTY", -1, p), keep_empty=True)
            put("DOES_PROPERTY_STORE_BICYCLES", p, self.func("DOES_PROPERTY_STORE_BICYCLES", p), keep_empty=True)
        for d in range(0, 363):
            put("GET_PROPERTY_SLOT_FROM_DISPLAY_SLOT", d, self.func("GET_PROPERTY_SLOT_FROM_DISPLAY_SLOT", d), keep_empty=True)
        # The high-end garage's elevator.
        put("GET_HIGH_END_GARAGE_ELEVATOR_BOUNDS", 0, self.out("GET_HIGH_END_GARAGE_ELEVATOR_BOUNDS"))
        r = self.outs("GET_HIGH_END_GARAGE_ELEVATOR_CAMERA_DETAILS", [Struct(), 0.0])
        put("GET_HIGH_END_GARAGE_ELEVATOR_CAMERA_DETAILS", 0, r[1:])
        for i in range(0, 4):
            r = self.outs("GET_HIGH_END_GARAGE_ELEVATOR_EXIT_CAMERAS_DETAILS", [Struct(), 0.0], i)
            put("GET_HIGH_END_GARAGE_ELEVATOR_EXIT_CAMERAS_DETAILS", i, r[1:])
        # Their CULL_MODEL_NAMES_OF_BUILDING (net_realty_new.sch): the building's own exterior models culled every
        # frame while inside (AM_MP_PROPERTY_INT), occlusion off. Recorded per property: [models culled,
        # models shadow-culled, occlusion off].
        natives = self.script.natives
        saved = {n: natives.get(n) for n in ("ENABLE_EXTERIOR_CULL_MODEL_THIS_FRAME", "ENABLE_SHADOW_CULL_MODEL_THIS_FRAME",
                                              "DISABLE_OCCLUSION_THIS_FRAME", "SET_DISABLE_DECAL_RENDERING_THIS_FRAME")}
        def model(x):  # a hash from GET_HASH_KEY, or a model name their enum gives
            return x & 0xFFFFFFFF if isinstance(x, int) else str(x).lower()

        for p in PROPERTIES:
            rec = {"cull": [], "shadow": [], "occlusion": False}
            natives["ENABLE_EXTERIOR_CULL_MODEL_THIS_FRAME"] = lambda s, v, c, r=rec: r["cull"].append(model(v[0]))
            natives["ENABLE_SHADOW_CULL_MODEL_THIS_FRAME"] = lambda s, v, c, r=rec: r["shadow"].append(model(v[0]))
            natives["DISABLE_OCCLUSION_THIS_FRAME"] = lambda s, v, c, r=rec: r.__setitem__("occlusion", True)
            natives["SET_DISABLE_DECAL_RENDERING_THIS_FRAME"] = lambda s, v, c: None
            self.run("CULL_MODEL_NAMES_OF_BUILDING", p)
            if rec["cull"] or rec["shadow"]:
                put("CULL_MODEL_NAMES_OF_BUILDING", p, [rec["cull"], rec["shadow"], rec["occlusion"]])
        for n, f in saved.items():
            if f is None:
                natives.pop(n, None)
            else:
                natives[n] = f
        _ = e
        return t

    def scenes(self) -> dict:
        """Scene n per building (scene 1 per building and entrance): {"ok": what their function returned,
        "scene": what it filled in}. A building without a scene of its own still gets their default placers."""
        out = {}
        for n, proc in SCENES.items():
            for b in self.buildings():
                for ent in (ENTRANCES if n == 1 else [None]):
                    cell = self.ref()
                    ok = self.run(proc, b, cell, ent) if ent is not None else self.run(proc, b, cell)
                    key = str(b) if ent is None else f"{b}:{ent}"
                    out.setdefault(str(n), {})[key] = {"ok": bool(ok), "scene": plain(cell.get())}
        return out

    # ---- the car websites ---------------------------------------------------------------------------------

    def models(self) -> dict:
        """Every vehicle model of the game by name (tools/carmod/raw/dump.json.gz, dump.py cars)."""
        if not hasattr(self, "_models"):
            path = HERE.parent / "carmod" / "raw" / "dump.json.gz"
            self._models = json.loads(gzip.open(path).read())["cars"] if path.exists() else {}
        return self._models

    def picks(self, sbv: int, site: int) -> dict:
        """The colour (and armour) each button of a vehicle's page picks: their click handler's choice of
        picker (appInternet.sc, bColourPickingMode), asked for every button index."""
        g, e = self.script.globals, self.enums
        out = {}
        for idx in BUTTONS:
            g["g_eLastBuyableVehicleColourSelected"] = PICK_NONE
            g["g_bLastBuyableVehicleArmourSelected"] = False
            buy = self.ref(False)
            if sbv == e.get("BV_NG_MARSHALL"):
                self.run("PICK_VEHICLE_COUNTRY_FROM_BUTTON_INT", idx, buy)
            elif self.call("IS_SBV_A_VEHICLE_WITH_ARMOUR_OPTION", sbv):
                self.run("PICK_VEHICLE_COLOUR_AND_ARMOUR_FROM_BUTTON_INT", site, idx, buy)
            elif sbv in (e.get("BV_BB_BLIMP3"), e.get("BV_BB_PBUS2")):
                self.run("PICK_VEHICLE_LIVERY_FROM_BUTTON_INT", sbv, idx, buy)
            else:
                self.run("PICK_VEHICLE_COLOUR_FROM_BUTTON_INT", sbv, site, idx, buy)
            colour = plain(g["g_eLastBuyableVehicleColourSelected"])
            if colour != PICK_NONE:
                out[str(idx)] = [colour, bool(g["g_bLastBuyableVehicleArmourSelected"])]
        return out

    def vehicle(self, site: int, sbv: int, colour: int, armour: bool) -> dict:
        """What their purchase path makes of one vehicle in one colour: the alternate version, the model, the
        price (GET_BUYABLE_VEHICLE_PRICE_MP; the website tunable multipliers are 1.0) and the vehicle set-up
        (CONFIGURE_STRUCT_FOR_BUYABLE_VEHICLE in MP mode)."""
        g = self.script.globals
        g["g_eLastBuyableVehicleColourSelected"] = colour
        g["g_bLastBuyableVehicleArmourSelected"] = armour
        alt = bool(self.call("IS_SBV_AN_ALTERNATE_VEHICLE", sbv, site, colour))
        # Their purchase resets the struct first (RESET_VEHICLE_SETUP_STRUCT_MP, Transition_Saving.sch, not
        # loaded here: its values).
        base = Struct(eModel=0, iFlags=0, iWindowTintColour=0, iPlateIndex=0, tlPlateText="", iColour1=0, iColour2=0,
                      iColourExtra1=0, iColourExtra2=0, iModIndex=Struct({i: 0 for i in range(MOD_SLOTS)}),
                      iLivery=0, iWheelType=0)
        cell = self.ref(Struct(VehicleSetup=base, iColour5=1, iColour6=132, iLivery2=0, fEnveffScale=0.0))
        self.run("CONFIGURE_STRUCT_FOR_BUYABLE_VEHICLE", sbv, cell, True, self.enums["NO_CHARACTER"], 1 if alt else -1, site)
        setup = plain(cell.get())
        # The car keeps the extras its model comes with; their own extras for this vehicle go on top
        # (CREATE_AND_POPULATE_VEHICLE_DETAILS_FOR_MP_WEBSITE_VEHICLE_BUY): which they switch on, and off.
        on, off = self.ref(0), self.ref(EXTRA_BITS)
        self.run("SET_CUSTOM_VEHICLE_EXTRAS_FOR_BUYABLE_VEHICLE", sbv, on)
        self.run("SET_CUSTOM_VEHICLE_EXTRAS_FOR_BUYABLE_VEHICLE", sbv, off)
        extras = {}
        for n in range(1, 13):
            flag = 1 << self.call("GET_VEHICLE_EXTRA_FLAG_FOR_EXTRA_INDEX", n)
            if on.get() & flag:
                extras[str(n)] = True
            elif not off.get() & flag:
                extras[str(n)] = False
        setup["extras"] = extras
        model = self.call("GET_MODEL_FOR_BUYABLE_VEHICLE", sbv, 1 if alt else -1)    # their model symbol
        storage = {"svm": self.call("GET_SVM_VEHICLE_INDEX", model) != -1,
                   "wvm": self.call("GET_WVM_VEHICLE_SLOT", model) != -1,
                   "fds": self.call("GET_FDS_VEHICLE_DISPLAY_SLOT", model) != -1,
                   "wam": (self.call("WAM_GET_STEAL_MISSION_UNLOCK_COUNT_FROM_VEHICLE_MODEL", model) or 0) > 0,
                   "hangar": bool(self.call("IS_THIS_MODEL_ALLOWED_IN_HANGAR", model))}
        return {"alt": alt, "model": str(plain(model)),
                "price": plain(self.call("GET_BUYABLE_VEHICLE_PRICE_MP", site, sbv, alt)),
                "setup": setup, "special": [k for k, v in storage.items() if v],
                "apt": bool(self.call("IS_VEHICLE_SUITABLE_FOR_PROPERTY_SLOT", model, 0)),
                "cycle": bool(self.call("IS_VEHICLE_A_CYCLE", model))}

    def model_values(self) -> dict:
        """Every vehicle model's value data (GET_VEHICLE_VALUE: standard price, sell value, insurance cost, the
        insurance premium Mors Mutual charges, street price) and their garage rules for it
        (IS_VEHICLE_SUITABLE_FOR_PROPERTY_SLOT for an apartment garage, IS_VEHICLE_A_CYCLE)."""
        out = {}
        for name in sorted(self.models()):
            model = Sym(name.upper())
            cell = self.ref()
            if not self.run("GET_VEHICLE_VALUE", cell, model):
                continue
            row = plain(cell.get())
            row["apt"] = bool(self.call("IS_VEHICLE_SUITABLE_FOR_PROPERTY_SLOT", model, 0))
            row["cycle"] = bool(self.call("IS_VEHICLE_A_CYCLE", model))
            out[name] = row
        return out

    def vehicle_sites(self) -> dict:
        """Every vehicle the car websites sell (the pages tools/phone recorded): per site, its pages, their
        colour picks, and per vehicle and colour what their purchase path would buy; their success page."""
        web = json.loads((HERE.parent / "phone" / "rs_web.json").read_text(encoding="utf-8"))
        sites = {}
        for s in web["vehicleSites"]:
            site = s["site"]
            vehicles = {}
            for name in sorted(set(s["pages"].values())):
                sbv = self.enums[name]
                picks = self.picks(sbv, site)
                armourable = bool(self.call("IS_SBV_A_VEHICLE_WITH_ARMOUR_OPTION", sbv))
                colours = sorted({p[0] for p in picks.values()} | {0})
                buys = {}
                for colour in colours:
                    for armour in ((False, True) if armourable else (False,)):
                        buys[f"{colour}:{int(armour)}"] = self.vehicle(site, sbv, colour, armour)
                # Arriving on its page (DO_STATIC_SITE_CHANGE_TRIGGERS): their default colour, and whether the
                # page's buttons pick colours at all (bColourPickingMode).
                picking, colour, armour = self.ref(True), self.ref(0), self.ref(False)
                self.run("SET_VEHICLE_DEFAULT_COLOUR", sbv, site, picking, colour, armour)
                default = [plain(colour.get()), bool(armour.get())]
                if f"{default[0]}:{int(default[1])}" not in buys:
                    buys[f"{default[0]}:{int(default[1])}"] = self.vehicle(site, sbv, default[0], default[1])
                vehicles[name] = {"sbv": sbv, "garage": bool(self.call("IS_BUYABLE_VEHICLE_SUITABLE_FOR_GARAGE", sbv)),
                                  "picks": picks, "buys": buys, "default": default, "picking": bool(picking.get()),
                                  "success": plain(self.call("GET_VEHICLE_PURCHASE_SUCCESS_PAGE", site, sbv)),
                                  "label": plain(self.call("GET_LABEL_BUYABLE_VEHICLE", sbv))}
            sites[s["key"]] = {"site": site, "pages": s["pages"], "purchase": s["purchase"], "vehicles": vehicles}
            print(f"{s['key']}: {len(vehicles)} vehicles")
        return sites


def labels_used() -> set:
    """Every text label the data names (for dump.py labels)."""
    found = set()

    def walk(x):
        if isinstance(x, dict):
            for v in x.values():
                walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
        elif isinstance(x, str) and x[:1].isalpha() and x.upper() == x and len(x) <= 15 and " " not in x:
            found.add(x)

    for name in ("rs_property.json",):
        path = HERE / name
        if path.exists():
            walk(json.loads(path.read_text(encoding="utf-8")))
    return found


def write(name: str, data) -> None:
    path = HERE / name
    if name.endswith(".gz"):        # the big ones, compact and gzipped (mtime 0: the same answers, the same bytes)
        body = json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8")
        path.write_bytes(gzip.compress(body, mtime=0))
    else:
        path.write_bytes(json.dumps(data, indent=1, sort_keys=True).encode("utf-8"))
    print(f"-> {path}")


def main() -> None:
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd not in ("all", "data", "scenes", "vehicles", "values", "probe"):
        raise SystemExit(__doc__)
    r = Realty()
    if cmd == "probe":
        args = [int(a) if a.lstrip("-").isdigit() else (a == "true" if a in ("true", "false") else a) for a in sys.argv[3:]]
        print(json.dumps(plain(r.script.call(sys.argv[2], *args)), indent=1))
        return
    if cmd in ("all", "data"):
        data = {"properties": r.properties(), "buildings": r.buildings(), "tables": r.tables()}
        write("rs_property.json", data)
        print("properties", len(data["properties"]), "buildings", len(data["buildings"]),
              "tables", len(data["tables"]), "unknown natives:", sorted(r.script.unknown)[:40])
    if cmd in ("all", "scenes"):
        write("rs_scenes.json", r.scenes())
    if cmd in ("all", "vehicles"):
        write("rs_vehicles.json.gz", {"sites": r.vehicle_sites()})
        print("unknown natives:", sorted(r.script.unknown)[:40])
    if cmd in ("all", "values"):
        values = r.model_values()
        write("rs_values.json.gz", values)
        print(len(values), "models; unknown natives:", sorted(r.script.unknown)[:40])


if __name__ == "__main__":
    main()
