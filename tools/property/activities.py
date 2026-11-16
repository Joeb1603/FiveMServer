"""Ask Rockstar's GTA Online apartment interior script (AM_MP_PROPERTY_INT.sc) about its drink and bong
activities, for every apartment:

    python tools/property/activities.py          -> rs_activities.json
    python tools/property/activities.py probe N   what it finds for property N (printed)

What is asked, per property (and per style of a custom apartment):
  * which activities their per-frame manager runs there (MANAGE_SAFEHOUSE_ACTIVITIES, run with every
    activity procedure answered by a recorder, for each value of their iActivityStagger);
  * per activity, what its procedure sets up before their shared runner takes over: the trigger box, the
    scene's position and rotation, the animation dictionary, the prompt (ActivityStruct after the call), and
    the activity and column count it hands the runner (initSyncActivity's arguments);
  * the scene's animations and models per drunk stage and column (GET_ACTIVITY_SCENE_DETAILS), and their
    exit / base animations per stage (GET_EXIT_ANIM_FOR_PED and friends);
  * the props their host makes (LOAD_NEW_ACTIVITY_PROPS) and the map props they hide (HIDE_OLD_ACTIVITY_PROPS),
    run with the object natives recorded: model, where (a fixed point, or an animation's starting offset from
    the scene, which only the game can work out: recorded as dictionary, clip, scene position and rotation),
    rotation, visibility, which of their server variables holds it.

Nothing is copied: tools/clothing/rscript.py runs their code. The set-up is rockstar.py's (GTA Online, every
property's data filled as their start-up does).
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rockstar  # noqa: E402
import rscript  # noqa: E402
from rscript import Struct  # noqa: E402

# Content switches their feature table (shared/include/globals_tu/mp_globals_new_features_TU.sch) has at 0 in the
# shipped game, which touch the apartment interior: the interpreter counts an unknown FEATURE_* as on.
for _flag in ("FEATURE_BATHROOM_ACTIVITIES", "FEATURE_BENCH_RELATIONSHIPS", "FEATURE_NEW_GYM_ACTIVITIES",
              "FEATURE_APARTMENT_FURNITURE"):
    rscript.DEFINES[_flag] = False

INT_SC = "multiplayer/scripts/modes/freemode/Ambient/AM_MP_PROPERTY_INT.sc"
INT_VARS = "multiplayer/include/public/Property/PropertyIntVariables.sch"     # its script-level variables
rockstar.EXTRA_FILES.extend([INT_SC, "multiplayer/include/public/net_MP_TV.sch", "multiplayer/include/public/net_MP_Radio.sch"])

# Their activity procedures (what MANAGE_SAFEHOUSE_ACTIVITIES may call for an apartment).
ACTIVITY_PROCS = ["OLD_BEER_DRINKING_ACTIVITY", "NEW_BONG_HIT_ACTIVITY", "WHISKEY_DRINK_SCENE", "WINE_ACTIVITY",
                  "NEW_WINE_ACTIVITY", "WHEATGRASS_OLD_HOUSE_ACTIVITY", "WHEATGRASS_NEW_HOUSE_ACTIVITY",
                  "NEW_WHISKY_DRINK_ACTIVITY", "NEW_WHISKY_DRINK_ACTIVITY2", "NEW_WHISKY_DRINK_ACTIVITY3",
                  "BONG_OLD_HOUSE_ACTIVITY", "TEETH_BRUSH_ACTIVITY", "MAKEUP_ACTIVITY", "WASH_HANDS_ACTIVITY",
                  "WASH_FACE_ACTIVITY", "STYLE_HAIR_ACTIVITY"]
# What the manager does besides (seats, celebrations, the bathroom...): nothing, while we ask.
QUIET = ["INIT_ACTIVITY_LAUNCH_SCRIPT_CHECK", "MAINTAIN_APARTMENT_ACTIVITIES_CREATOR", "FIX_BUS_WINE_BOTTLE_ROTATION",
         "SET_OBJECT_TO_BE_INVISIBLE_IN_MIRROR", "CLIENT_ACTIVITY_PROPS_CULL_CHECK_PLAYER_STATES",
         "SERVER_ACTIVITY_PROPS_CULL_CHECK_PLAYERS_STATE", "CHECK_FAKE_CELEB_HANDOVER", "RUN_OFFICE_SEAT_ACTIVITY",
         "HEIST_CELEBRATION_LOGIC", "FORCE_WHISKEY_PROPS", "CLEANUP_ACTIVITY_CONTEXTS", "CLEANUP_TV_PROP",
         "SIT_UP_MOVE_NET_SCENE", "PUSH_UP_MOVE_NET_SCENE", "CROSS_TRAINER_MOVE_NET_SCENE",
         "TREADMILL_MOVE_NET_SCENE", "BENCH_PRESS_MOVE_NET_SCENE", "DRAW_GENERIC_METER", "DRAW_GENERIC_CHECKPOINT",
         "CHECK_TO_LAUNCH_ACTIVITY_CREATOR_UI_SCRIPT", "DEBUG_RUN_CONTEXT_TEST", "DISABLE_INTERACTION_MENU",
         "ENABLE_INTERACTION_MENU", "IS_PLAYER_IN_ACTIVITY_TRIGGER_AREA"]
STAGES = 5                     # their NETWORK_SYNC_STRUCT [5][4]: drunk stage x column
COLUMNS = 4
SENTINEL = -770000.0           # GET_ANIM_INITIAL_OFFSET_*: a marker vector, looked up when an object is made


class Activities(rockstar.Realty):
    def __init__(self):
        self.called = []
        self.runner = []
        self.objects = {}
        self.hides = []
        self.offsets = []
        super().__init__()
        self.script.script_globals.update(rockstar_names())
        for rel in (INT_VARS, INT_SC):                 # their CONST_INTs (bit indexes) and enums
            self.script.read_enums((rscript.SOURCE / rel).read_text(encoding="latin-1"))

    def natives(self) -> dict:
        natives = super().natives()

        def recorder(name):
            def record(script, v, c):
                self.called.append(name)
                return 0
            return record

        for name in ACTIVITY_PROCS:
            natives[name] = recorder(name)
        for name in QUIET:
            natives[name] = lambda s, v, c: 0

        def runner(kind):
            def record(script, v, c):
                # initSyncActivity(activity, sync, enum, stage, cols) / idleActivity(activity, enum, sync)
                self.runner.append([kind] + [x for x in v if isinstance(x, (int, float, str))])
                return True
            return record

        for name in ("initSyncActivity", "idleActivity", "runSyncActivity", "idleActivityAlternative"):
            natives[name] = runner(name)

        def offset(kind):
            def answer(script, v, c):
                self.offsets.append({"kind": kind, "dict": str(v[0]), "clip": str(v[1]),
                                     "pos": rockstar.plain(v[2]), "rot": rockstar.plain(v[3])})
                n = len(self.offsets)
                return rscript.Vec(SENTINEL - n, SENTINEL - n, SENTINEL - n)
            return answer

        natives["GET_ANIM_INITIAL_OFFSET_POSITION"] = offset("pos")
        natives["GET_ANIM_INITIAL_OFFSET_ROTATION"] = offset("rot")

        def create(script, v, c):
            n = 100000 + len(self.objects)
            self.objects[n] = {"model": str(v[0]), "pos": self.where(v[1]), "visible": True}
            return n

        natives["CREATE_OBJECT_NO_OFFSET"] = create
        natives["CREATE_OBJECT"] = create
        natives["OBJ_TO_NET"] = lambda s, v, c: v[0]
        natives["NET_TO_OBJ"] = lambda s, v, c: v[0]
        natives["NETWORK_GET_ENTITY_FROM_NETWORK_ID"] = lambda s, v, c: v[0]
        natives["NETWORK_DOES_ENTITY_EXIST_WITH_NETWORK_ID"] = lambda s, v, c: v[0] in self.objects
        natives["DOES_ENTITY_EXIST"] = lambda s, v, c: v[0] in self.objects

        def set_rot(script, v, c):
            if v[0] in self.objects:
                self.objects[v[0]]["rot"] = self.where(v[1])
            return 0

        def set_visible(script, v, c):
            if v[0] in self.objects:
                self.objects[v[0]]["visible"] = bool(v[1])
            return 0

        def play(script, v, c):
            if v[0] in self.objects:
                self.objects[v[0]]["anim"] = [str(v[2]), str(v[1])]
            return 0

        natives["SET_ENTITY_ROTATION"] = set_rot
        natives["SET_ENTITY_VISIBLE"] = set_visible
        natives["PLAY_ENTITY_ANIM"] = play

        def hide(script, v, c):
            self.hides.append({"pos": rockstar.plain(v[0]), "radius": v[1], "model": str(v[2])})
            return 0

        natives["CREATE_MODEL_HIDE"] = hide
        for name in ("REQUEST_LOAD_MODEL", "CAN_RESERVE_NETWORK_OBJECTS_FOR_THIS_SCRIPT", "CAN_REGISTER_MISSION_ENTITIES",
                     "HAS_ANIM_DICT_LOADED", "HAS_MODEL_LOADED", "NETWORK_IS_HOST_OF_THIS_SCRIPT", "DO_ACTIVITY_PROPS_EXIST",
                     "SHOULD_PLAYER_BE_ALLOWED_TO_DO_ANIM_ACTIVITYIES", "IS_ENTITY_ALIVE", "IS_NET_PLAYER_OK"):
            natives[name] = lambda s, v, c: True
        return natives

    def where(self, value):
        """A position or rotation: a plain vector, or the marker of an animation's starting offset."""
        p = rockstar.plain(value)
        if isinstance(p, dict) and p.get("x", 0) <= SENTINEL:
            n = int(round(SENTINEL - p["x"]))
            o = self.offsets[n - 1]
            return {"anim": [o["dict"], o["clip"]], "of": o["kind"], "scene": o["pos"], "sceneRot": o["rot"]}
        return p

    # ---- asking ----------------------------------------------------------------------------------------

    def setup(self, prop: int, variation: int) -> None:
        g = self.script.globals
        g["InteriorPropStruct"] = rscript.copied(g["mpProperties"][prop])
        sv = self.script.script_globals
        sv.add("InteriorPropStruct")          # a global block of theirs, not g_-named
        for name, value in (("iCurrentProperty", prop), ("g_iCurrentPropertyVariation", variation),
                            ("activeActivity", self.script.enums["ACTIVITY_NONE"])):
            g[name] = value
            sv.add(name)

    def which(self) -> list:
        """The activity procedures their manager runs here, over every stagger value."""
        found = []
        for stagger in range(6):
            self.called = []
            self.script.globals["iActivityStagger"] = stagger
            self.script.globals["iActivityStaggerDelimiter"] = 10
            try:
                self.script.call("MANAGE_SAFEHOUSE_ACTIVITIES")
            except rscript.ScriptError as e:
                print("  manager:", e)
                break
            for name in self.called:
                if name not in found:
                    found.append(name)
        return found


    def activity(self, proc: str) -> dict:
        """One activity procedure, run for real: what it hands their runner."""
        natives = self.script.natives
        saved = natives.pop(proc)
        self.runner = []
        g = self.script.globals
        g["activeActivity"] = self.script.enums["ACTIVITY_NONE"]
        act, sync = self.ref(Struct()), self.ref(Struct())
        try:
            self.run(proc, act, sync)
        finally:
            natives[proc] = saved
        a = rockstar.plain(act.get())
        init = next((r for r in self.runner if r[0] == "initSyncActivity"), None)
        enum = init[1] if init else None
        out = {"proc": proc, "dict": a.get("sanimdictname"), "prompt": a.get("spromptmessage"),
               "trigger": a.get("vtriggerpos"), "triggerHead": a.get("ftriggerhead"),
               "scene": a.get("vscenepos"), "sceneRot": a.get("vscenehead"),
               "areaA": a.get("vareaapos"), "areaB": a.get("vareabpos"),
               "enum": enum, "enumName": self.enum_name("", enum) if enum is not None else None,
               "cols": init[-1] if init else None}
        if enum is not None:
            out["anims"] = self.scene_details(enum)
        return out

    # Their mess tiers (net_realty_new.sch TIER_1..3_DRINKING / _SMOKING): a count above each shows a set.
    MESS_DRINK = (2, 4, 7)
    MESS_SMOKE = (2, 5, 8)

    def entity_sets(self, drank: int, smoked: int) -> dict:
        """PRE_SET_INTERIOR_ENTITY_SETS with the owner's counts: what it switches on (and CLEAR_APT_MUCK off)."""
        on, off = [], []
        natives = self.script.natives
        saved = {k: natives.get(k) for k in ("ACTIVATE_INTERIOR_ENTITY_SET", "DEACTIVATE_INTERIOR_ENTITY_SET",
                                              "IS_INTERIOR_ENTITY_SET_ACTIVE", "IS_VALID_INTERIOR")}
        natives["ACTIVATE_INTERIOR_ENTITY_SET"] = lambda s, v, c: on.append(str(v[1])) or 0
        natives["DEACTIVATE_INTERIOR_ENTITY_SET"] = lambda s, v, c: off.append(str(v[1])) or 0
        natives["IS_INTERIOR_ENTITY_SET_ACTIVE"] = lambda s, v, c: str(v[1]) in off and False or True
        natives["IS_VALID_INTERIOR"] = lambda s, v, c: True
        house = self.script.enums.get("ENTRANCE_TYPE_HOUSE", 1)
        ents = rockstar.plain(self.script.globals["InteriorPropStruct"]).get("entrance") or {}
        door = next((int(k) for k, e in sorted(ents.items(), key=lambda kv: int(kv[0]))
                     if isinstance(e, dict) and e.get("itype") == house), 0)
        saved["GET_PLAYER_ENTRANCE_TYPE"] = natives.get("GET_PLAYER_ENTRANCE_TYPE")
        natives["GET_PLAYER_ENTRANCE_TYPE"] = lambda s, v, c: door      # walked in through the house door
        g = self.script.globals
        g["serverBD"] = Struct()
        self.script.script_globals.add("serverBD")
        self.run_mess(drank, smoked)
        try:
            natives["IS_INTERIOR_ENTITY_SET_ACTIVE"] = lambda s, v, c: False
            on.clear()
            off.clear()
            self.script.call("PRE_SET_INTERIOR_ENTITY_SETS")
        except rscript.ScriptError as e:
            print("  entity sets:", e)
        finally:
            for k, f in saved.items():
                if f is None:
                    natives.pop(k, None)
                else:
                    natives[k] = f
        return {"on": on, "off": sorted(set(off))}

    def run_mess(self, drank: int, smoked: int) -> None:
        mess = Struct()
        mess["iMess_NumDrank"] = drank
        mess["iMess_NumSmoked"] = smoked
        mess["iMess_NumStrippers"] = 0
        self.script.globals["serverBD"]["serverMess"] = mess

    def mess(self) -> dict:
        """The sets per tier: drink tiers 1-3, smoke tiers 1-3, and every set their clean-up switches off."""
        out = {"drink": [], "smoke": [], "off": []}
        base = self.entity_sets(0, 0)
        out["base"] = base["on"]
        out["off"] = base["off"]
        for n in self.MESS_DRINK:
            out["drink"].append([x for x in self.entity_sets(n, 0)["on"] if x not in base["on"]])
        for n in self.MESS_SMOKE:
            out["smoke"].append([x for x in self.entity_sets(0, n)["on"] if x not in base["on"]])
        return out

    TV_CHANNELS = ["MP_TV_CHANNEL_CCTV_0", "MP_TV_CHANNEL_CCTV_1", "MP_TV_CHANNEL_CCTV_2", "MP_TV_CHANNEL_CCTV_GARAGE",
                   "MP_TV_CHANNEL_SPECTATE", "MP_TV_CHANNEL_NEWS", "MP_TV_CHANNEL_CNT", "MP_TV_CHANNEL_WEAZEL",
                   "MP_TV_CHANNEL_ARCADE"]

    def tv(self) -> dict:
        """net_MP_TV.sch's data for the apartment (not the garage): the TV, its seats, cameras and channels."""
        prop = self.script.globals["InteriorPropStruct"]
        local, client = self.ref(Struct()), self.ref(Struct())
        cell = self.ref(prop)
        coord, rot = self.ref(rscript.Vec(0, 0, 0)), self.ref(rscript.Vec(0, 0, 0))
        self.run("GET_MP_TV_COORD_AND_ROT", local, client, cell, coord, rot)
        out = {"coord": rockstar.plain(coord.get()), "rot": rockstar.plain(rot.get()),
               "model": rockstar.plain(self.run("GET_MP_TV_MODEL", local, cell, client)),
               "overlay": rockstar.plain(self.run("GET_MP_TV_OVERLAY_MODEL", local, cell)),
               "rendertarget": rockstar.plain(self.run("GET_RENDERTARGET_NAME", local, cell)),
               "seats": [], "cameras": [], "channels": []}
        self.run("STORE_SEAT_POSITIONS", local, cell)            # fills MPTVLocal's seat positions, as CLIENT_INIT does
        for i in range(int(self.run("GET_MP_TV_NUMBER_OF_SEATS", local, cell) or 0)):
            out["seats"].append({
                "scenario": rockstar.plain(self.run("GET_MP_TV_SEAT_SCENARIO_VECTOR", cell, i, local)),
                "a": rockstar.plain(self.run("GET_MP_TV_SEAT_LOCATE0", cell, i, local)),
                "b": rockstar.plain(self.run("GET_MP_TV_SEAT_LOCATE1", cell, i, local)),
                "width": rockstar.plain(self.run("GET_MP_TV_SEAT_LOCATE_WIDTH", local, cell, i)),
            })
        for cam in range(6):
            pos, crot, fov = self.ref(rscript.Vec(0, 0, 0)), self.ref(rscript.Vec(0, 0, 0)), self.ref(0.0)
            ok = self.run("GET_MP_TV_ROOM_CAMERA_INFO", local, client, cell, pos, crot, fov, cam)
            if ok:
                out["cameras"].append({"id": cam, "pos": rockstar.plain(pos.get()), "rot": rockstar.plain(crot.get()),
                                       "fov": rockstar.plain(fov.get())})
        for name in self.TV_CHANNELS:
            if name in self.script.enums and self.run("CAN_SWITCH_TO_THIS_MP_TV_CHANNEL", local, self.script.enums[name], cell):
                out["channels"].append(name)
        return out

    def radio(self) -> dict:
        """net_MP_Radio.sch's data for the apartment and its garage: each radio unit's box and animation
        (IS_PLAYER_IN_ANGLED_AREA_TO_ACTIVATE, its box test answered yes), the emitters the station plays on
        (their ambient radio, SET_MP_RADIO_LOCAL_STATION), their sounds."""
        prop = self.script.globals["InteriorPropStruct"]
        cell = self.ref(prop)
        natives = self.script.natives
        out = {}
        saved = {k: natives.get(k) for k in ("IS_ENTITY_IN_ANGLED_AREA", "SET_STATIC_EMITTER_ENABLED", "SET_EMITTER_RADIO_STATION",
                                              "GET_RADIO_STATION_NAME")}
        boxes = []

        def box(script, v, c):
            boxes.append({"a": rockstar.plain(v[1]), "b": rockstar.plain(v[2]), "width": rockstar.plain(v[3])})
            return True

        size = rockstar.plain(prop).get("igaragesize") if isinstance(rockstar.plain(prop), dict) else 0
        index = rockstar.plain(prop).get("iindex")
        stilt_or_custom = bool(self.run("IS_PROPERTY_STILT_APARTMENT", index) or self.run("IS_PROPERTY_CUSTOM_APARTMENT", index))
        natives["IS_ENTITY_IN_ANGLED_AREA"] = box
        # The player is in an apartment: their warehouse test reads a global the Online set-up leaves pointing at one.
        saved["IS_PLAYER_IN_WAREHOUSE"] = natives.get("IS_PLAYER_IN_WAREHOUSE")
        natives["IS_PLAYER_IN_WAREHOUSE"] = lambda s, v, c: False
        try:
            for part, bit in (("apartment", 0), ("garage", 1)):
                local, client = self.ref(Struct()), self.ref(Struct())
                client.get()["ibitset"] = bit
                entry = {"units": [], "emitters": []}
                self.run("CALCULATE_LOCATE_COORDS", client, local, cell)
                units = int(self.run("GET_MP_RADIO_NUMBER_OF_UNITS", local, client, cell) or 0)
                seen = set()
                # their stagger runs 0..units; the heist radio (size 10 study) is checked as unit 2
                for unit in sorted(set(range(units + 1)) | ({2} if size == 10 and not bit else set())):
                    boxes.clear()
                    hit = self.run("IS_PLAYER_IN_ANGLED_AREA_TO_ACTIVATE", client, cell, unit, local)
                    loc = rockstar.plain(local.get())
                    if not hit or not boxes or not loc.get("sradioanimdictname"):
                        continue
                    key = json.dumps(boxes[-1], sort_keys=True)
                    if key in seen:
                        continue
                    seen.add(key)
                    entry["units"].append({
                        "unit": unit, "box": boxes[-1],
                        "heist": bool(size == 10 and not bit and unit == 2 and not stilt_or_custom),
                        "animPos": loc.get("vradioanimposition"), "animHeading": loc.get("iradioanimheading"),
                        "dict": loc.get("sradioanimdictname"), "clip": loc.get("sradioanimclip"),
                        "enter": loc.get("sradioanimclipenter"), "idle": loc.get("sradioanimclipidle"),
                        "button": loc.get("sradioanimclipbutton"), "exit": loc.get("sradioanimclipexit"),
                    })
                emitters = []
                natives["SET_STATIC_EMITTER_ENABLED"] = lambda s, v, c: emitters.append(str(v[0])) or 0
                natives["SET_EMITTER_RADIO_STATION"] = lambda s, v, c: 0
                natives["GET_RADIO_STATION_NAME"] = lambda s, v, c: "RADIO_01_CLASS_ROCK"
                self.run("SET_MP_RADIO_LOCAL_STATION", client, local, cell, True, 0)
                entry["emitters"] = [e for e in dict.fromkeys(emitters) if e]
                heist = []
                natives["SET_STATIC_EMITTER_ENABLED"] = lambda s, v, c: heist.append(str(v[0])) or 0
                self.run("SET_MP_RADIO_LOCAL_STATION", client, local, cell, True, 0, True)
                entry["heistEmitters"] = [e for e in dict.fromkeys(heist) if e and e not in entry["emitters"]]
                for kind, fn in (("on", "MP_RADIO_GET_TURN_ON_SOUND"), ("off", "MP_RADIO_GET_TURN_OFF_SOUND"),
                                 ("retune", "MP_RADIO_GET_RETUNE_SOUND")):
                    entry.setdefault("sounds", {})[kind] = rockstar.plain(self.run(fn, client, size))
                out[part] = entry
            # Stilt houses and custom apartments: their emitters follow invisible boomboxes put at the property's
            # own emitter elements (CREATE_STATIC_EMITTER_PROPS).
            if stilt_or_custom:
                e = self.script.enums
                linked = []
                base = self.run("GET_BASE_PROPERTY_FROM_PROPERTY", index)
                for room, element in ((1, "MP_PROP_ELEMENT_LIVINGROOM_STATIC_EMITTER"), (2, "MP_PROP_ELEMENT_BEDROOM_STATIC_EMITTER"),
                                      (3, "MP_PROP_ELEMENT_HEIST_STATIC_EMITTER")):
                    offset = self.ref(Struct())
                    self.run("GET_POSITION_AS_OFFSET_FOR_PROPERTY", index, e[element], offset, base)
                    local = self.ref(Struct())
                    name = rockstar.plain(self.run("GET_STATIC_EMITTER_NAME_FROM_PROPERTY", local, index, room))
                    linked.append({"emitter": name, "pos": rockstar.plain(offset.get()).get("vloc"),
                                   "model": "PROP_BOOMBOX_01"})
                out["linked"] = linked
        except rscript.ScriptError as e:
            print("  radio:", e)
        finally:
            for k, f in saved.items():
                if f is None:
                    natives.pop(k, None)
                else:
                    natives[k] = f
        return out

    # ob_mp_bed_low.sc / ob_mp_bed_med.sc: one bed each, at their literal coordinates in the shared shells.
    LITERAL_BEDS = {
        "small": {"a": [262.9207, -1002.9797, -100.0086], "b": [261.0173, -1002.9797, -98.0086], "width": 2.0,
                  "scene": [262.740, -1004.344, -99.575], "rot": [0.0, 0.0, -162.360]},
        "medium": {"a": [349.0000, -997.3587, -100.5000], "b": [351.7400, -997.3587, -97.0000], "width": 2.0,
                   "scene": [349.660, -996.183, -99.764], "rot": [0.0, 0.0, -3.960]},
    }

    def offset(self, prop: int, element: str) -> dict:
        """GET_POSITION_AS_OFFSET_FOR_PROPERTY(prop, element, offset, base)."""
        cell = self.ref(Struct())
        self.run("GET_POSITION_AS_OFFSET_FOR_PROPERTY", prop, self.script.enums[element], cell,
                 self.run("GET_BASE_PROPERTY_FROM_PROPERTY", prop))
        out = rockstar.plain(cell.get())
        return {"pos": out.get("vloc"), "rot": out.get("vrot")}

    def interior_offset(self, prop: int, base: int, loc, rot) -> dict:
        """GET_OFFSET_LOCATION_FOR_INTERIOR_VECTOR(prop, base, loc, rot): their literal base-shell vector on this property."""
        out = rockstar.plain(self.run("GET_OFFSET_LOCATION_FOR_INTERIOR_VECTOR", prop, base, rscript.Vec(*loc), rscript.Vec(*rot)))
        return {"pos": out.get("vloc"), "rot": out.get("vrot")}

    def bed(self, prop: int) -> dict:
        """The bed (ob_mp_bed_low / _med / _high.sc): its sides (box, scene) and animation dictionaries."""
        size = self.kind(prop)["sizeName"]
        if size in self.LITERAL_BEDS:
            b = self.LITERAL_BEDS[size]
            v = lambda x: {"x": x[0], "y": x[1], "z": x[2]}
            return {"script": size, "sides": [{"a": v(b["a"]), "b": v(b["b"]), "width": b["width"], "scene": v(b["scene"]),
                                                "rot": v(b["rot"]), "right": False, "dicts": ["mp_bedmid"]}]}
        e = self.script.enums
        house = rockstar.plain(self.script.globals["mpProperties"][prop]).get("house") or {}
        bed = (house.get("activity") or {}).get(str(e["SAFEACT_BED"])) or {}
        base = self.run("GET_BASE_PROPERTY_FROM_PROPERTY", prop)
        width = 2.0
        if base == e.get("PROPERTY_STILT_APT_5_BASE_A"):
            width = 1.75
        a, b, scene = (self.offset(prop, n) for n in ("MP_PROP_ELEMENT_BED_TRIGGER_AREA_A_R", "MP_PROP_ELEMENT_BED_TRIGGER_AREA_B_R",
                                                         "MP_PROP_ELEMENT_BED_SCENE_R"))
        return {"script": "high", "sides": [
            {"a": bed.get("vareabvec"), "b": bed.get("vareaavec"), "width": width, "scene": bed.get("vscenevec"),
             "rot": bed.get("vscenerot"), "right": False, "dicts": [f"anim@mp_bedmid@left_var_0{i}" for i in range(1, 5)]},
            {"a": a["pos"], "b": b["pos"], "width": width, "scene": scene["pos"], "rot": scene["rot"], "right": True,
             "dicts": [f"anim@mp_bedmid@right_var_0{i}" for i in range(1, 5)]},
        ]}

    # ob_mp_shower_med.sc's literal base-shell vectors for the stilt houses' different scene, and the exit camera
    # each base shell switches to after the shower (GET_OFFSET_LOCATION_FOR_INTERIOR_VECTOR on the property).
    SHOWER_STILT = {
        "PROPERTY_STILT_APT_5_BASE_A": {"scene": ([122.499, 551.150, 179.706], [0.0, 0.0, -143.500]),
                                        "exit": ([121.346, 551.242, 179.769], [0.0, 0.0, -109.500])},
        "PROPERTY_STILT_APT_1_BASE_B": {"scene": ([-167.322, 490.492, 133.015], [0.0, 0.0, -107.000]),
                                        "exit": ([-168.235, 490.142, 133.040], [0.0, 0.0, -107.000])},
    }
    SHOWER_EXIT_CAM = {
        "PROPERTY_STILT_APT_1_BASE_B": ([-166.5047, 495.4067, 134.3412], [-0.8419, 0.0, 152.6515]),
        "PROPERTY_STILT_APT_5_BASE_A": ([123.8405, 555.7748, 181.1385], [-7.5952, 0.0, 142.9223]),
        "PROPERTY_CUSTOM_APT_1_BASE": ([-806.3640, 332.1782, 191.4045], [-5.8699, 0.0, -34.4544]),
        "PROPERTY_HIGH_APT_1": ([-785.8720, 333.6375, 201.9363], [-5.6634, 0.0138, 137.4976]),
        "PROPERTY_MEDIUM_APT_1": ([346.7920, -993.2576, -97.8206], [-32.4215, 0.0966, -149.9743]),
        "PROPERTY_LOW_APT_1": ([257.0706, -999.8622, -98.1861], [-12.4860, -0.0615, 118.1023]),
    }

    def shower(self, prop: int) -> dict:
        """The shower (ob_mp_shower_med.sc): mpProperties[prop].house.activity[SAFEACT_SHOWER] and their special cases."""
        e = self.script.enums
        house = rockstar.plain(self.script.globals["mpProperties"][prop]).get("house") or {}
        data = dict((house.get("activity") or {}).get(str(e["SAFEACT_SHOWER"])) or {})
        if not data.get("vscenevec"):
            return {}
        base = self.run("GET_BASE_PROPERTY_FROM_PROPERTY", prop)
        name = next((n for n in list(self.SHOWER_STILT) + list(self.SHOWER_EXIT_CAM) if e.get(n) == base), None)
        if name in self.SHOWER_STILT:
            data["stiltScene"] = self.interior_offset(prop, base, *self.SHOWER_STILT[name]["scene"])
            data["stiltExit"] = self.interior_offset(prop, base, *self.SHOWER_STILT[name]["exit"])
        if name in self.SHOWER_EXIT_CAM:
            data["exitTimerCam"] = self.interior_offset(prop, base, *self.SHOWER_EXIT_CAM[name])
        data["plastic"] = self.kind(prop)["sizeName"] in ("small", "medium")
        return data

    def wardrobe(self, prop: int) -> dict:
        """The wardrobe (wardrobe_mp.sc launched by the interior): their GET_PROPERTY_WARDROBE_LOCATION, kept in
        mpProperties[prop].house."""
        house = rockstar.plain(self.script.globals["mpProperties"][prop]).get("house") or {}
        return {"pos": house.get("vwardrobeloc"), "heading": house.get("fwardrobeheading")}

    def kind(self, prop: int) -> dict:
        """The property tests their activity code branches on."""
        e = self.script.enums
        return {
            "size": self.func("GET_PROPERTY_SIZE_TYPE", prop),
            "sizeName": {e.get("PROP_SIZE_TYPE_SMALL_APT"): "small", e.get("PROP_SIZE_TYPE_MED_APT"): "medium",
                         e.get("PROP_SIZE_TYPE_LARGE_APT"): "large"}.get(self.func("GET_PROPERTY_SIZE_TYPE", prop)),
            "custom": bool(self.func("IS_PROPERTY_CUSTOM_APARTMENT", prop)),
            "stilt": bool(self.func("IS_PROPERTY_STILT_APARTMENT", prop)),
            "business": bool(self.func("IS_PROPERTY_BUSINESS_APARTMENT", prop)),
            "highApt": e["PROPERTY_HIGH_APT_1"] <= prop <= e["PROPERTY_HIGH_APT_7"],
            "navMesh": bool(self.func("DOES_PROPERTY_HAVE_NAV_MESH", prop)),
            "whiskeyUnderStairs": not bool(self.func("SHOULD_PLAYER_HIDE_WHISKEY_PROPS_UNDER_STAIRS")),
        }

    def enum_name(self, prefix: str, value) -> str:
        for name, v in self.script.enums.items():
            if v == value and name.endswith("_ENUM") and name.startswith(prefix):
                return name
        return str(value)

    def scene_details(self, enum: int) -> list:
        """GET_ACTIVITY_SCENE_DETAILS: [stage][column] = {anim, model}."""
        cell = self.ref(Struct())
        self.run("GET_ACTIVITY_SCENE_DETAILS", cell, enum)
        table = rockstar.plain(cell.get())
        rows = []
        for stage in range(STAGES):
            row = []
            for col in range(COLUMNS):
                entry = (table.get(str(stage)) or table.get(stage) or {}) if isinstance(table, dict) else {}
                entry = (entry.get(str(col)) or entry.get(col) or {}) if isinstance(entry, dict) else {}
                row.append({"anim": entry.get("animname") or "", "model": entry.get("modelname") or ""})
            rows.append(row)
        return rows

    def props(self) -> dict:
        """LOAD_NEW_ACTIVITY_PROPS and HIDE_OLD_ACTIVITY_PROPS with the object natives recorded."""
        self.objects, self.hides, self.offsets = {}, [], []
        g = self.script.globals
        g["serverBD"] = Struct()
        self.script.script_globals.add("serverBD")
        g["EMPTY_GLASS_LOGIC_BS"] = 0
        self.script.script_globals.add("EMPTY_GLASS_LOGIC_BS")
        for _ in range(3):                      # their script calls these every frame until everything exists
            for proc in ("HIDE_OLD_ACTIVITY_PROPS", "LOAD_NEW_ACTIVITY_PROPS"):
                try:
                    self.script.call(proc)
                except rscript.ScriptError as e:
                    print("  ", proc, e)
        names = {}
        for key, value in (rockstar.plain(g["serverBD"]) or {}).items():
            if isinstance(value, int) and value in self.objects:
                names[value] = key
        objects = []
        for n, o in self.objects.items():
            o = dict(o)
            o["name"] = names.get(n)
            objects.append(o)
        hides = []
        for h in self.hides:
            if h not in hides:
                hides.append(h)
        return {"objects": objects, "hides": hides}


def rockstar_names() -> set:
    import importlib.util
    spec = importlib.util.spec_from_file_location("carmod_rockstar", HERE.parent / "carmod" / "rockstar.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.script_level_names(INT_SC) | module.script_level_names(INT_VARS)


# Their per-stage animation pickers (drunk stage 0..4).
STAGE_FUNCS = ["GET_BASE_ANIM_FOR_FIRST_ENTITY", "GET_BASE_ANIM_FOR_SECOND_ENTITY", "GET_BASE_ANIM_FOR_PED",
               "GET_EXIT_ANIM_FOR_PED", "GET_EXIT_ANIM_FOR_FIRST_ENTITY", "GET_EXIT_ANIM_FOR_SECOND_ENTITY",
               "GET_EXIT_ANIM_FOR_BEER_PED", "GET_EXIT_ANIM_FOR_BEER_BOTTLE", "GET_EXIT_ANIM_FOR_PED_WINE",
               "GET_EXIT_ANIM_FOR_BOTTLE_WINE", "GET_EXIT_ANIM_FOR_GLASS_WINE"]


def everything(ask: "Activities") -> dict:
    out = {"properties": {}, "stageAnims": {}, "enums": {}}
    for name in STAGE_FUNCS:
        out["stageAnims"][name] = [rockstar.plain(ask.script.call(name, stage)) for stage in range(STAGES)]
    for prop in rockstar.PROPERTIES:
        custom = bool(ask.func("IS_PROPERTY_CUSTOM_APARTMENT", prop))
        for variation in (range(1, 9) if custom else [0]):
            ask.setup(prop, variation)
            found = ask.which()
            entry = {"activities": [ask.activity(proc) for proc in found], "kind": ask.kind(prop), "mess": ask.mess(), "tv": ask.tv(), "radio": ask.radio(), "bed": ask.bed(prop), "shower": ask.shower(prop), "wardrobe": ask.wardrobe(prop)}
            entry.update(ask.props())
            key = f"{prop}:{variation}" if custom else str(prop)
            out["properties"][key] = entry
            for a in entry["activities"]:
                if a["enumName"]:
                    out["enums"][a["enumName"]] = a["enum"]
        print(prop, "custom" if custom else "", [a["proc"] for a in entry["activities"]], len(entry["objects"]), "props")
    return out


def main() -> None:
    ask = Activities()
    if len(sys.argv) == 1:
        data = everything(ask)
        text = json.dumps(data, indent=1, sort_keys=True) + "\n"
        (HERE / "rs_activities.json").write_bytes(text.encode("utf-8"))
        print("wrote rs_activities.json; unknown natives:", dict(ask.script.unknown.most_common(15)))
        return
    if len(sys.argv) > 2 and sys.argv[1] == "probe":
        prop = int(sys.argv[2])
        ask.setup(prop, int(sys.argv[3]) if len(sys.argv) > 3 else 0)
        h = rockstar.plain(ask.script.globals["InteriorPropStruct"])
        print("house.activity keys:", list((h.get("house") or {}).get("activity", {}).keys()) if isinstance(h, dict) else h)
        print("activity 6:", (h.get("house") or {}).get("activity", {}).get("6"))
        found = ask.which()
        print("activities:", found)
        print("mess:", json.dumps(ask.mess()))
        print("tv:", json.dumps(ask.tv()))
        print("radio:", json.dumps(ask.radio()))
        print("bed:", json.dumps(ask.bed(prop)))
        print("shower:", json.dumps(ask.shower(prop)))
        print("wardrobe:", json.dumps(ask.wardrobe(prop)))
        for proc in found:
            print(json.dumps(ask.activity(proc), indent=None)[:1500])
        print(json.dumps(ask.props(), indent=None)[:4000])
        print("unknown:", dict(ask.script.unknown.most_common(20)) if hasattr(ask.script, "unknown") else "")
        return


if __name__ == "__main__":
    main()
