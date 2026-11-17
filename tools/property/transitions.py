"""Ask Rockstar's GTA Online apartment interior script (AM_MP_PROPERTY_INT.sc) how each on-foot transition of
each apartment plays: GET_TRANS_ANIM_DETAILS(exit), run per property (and per style of a custom apartment)
after the set-up their interior script does first (INIT_PROPERTY_DOORS fills propertyDoorLoc with the
entrance door), with the clone and camera natives recorded.

    python tools/property/transitions.py           -> rs_transitions.json
    python tools/property/transitions.py probe N    what it finds for property N (printed)

Per property and transition: transAnimData after the call (the scene's dictionary, the animations of the
player / door / camera, the scene's position and rotation, where the player walks first, start and end
spots, the camera when the scene has none, the phase the transition counts as done, fade, keep last frame),
and which clones their code would make. The runner of these (DO_TRANSITION_ANIM and the elevator/garage-door
procedures) is followed in Lua by pd_property's client/transitions.lua.

Nothing is copied: tools/clothing/rscript.py runs their code (set-up: activities.py's, GTA Online).
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import activities  # noqa: E402
import rockstar  # noqa: E402
import rscript  # noqa: E402
from rscript import Struct  # noqa: E402

# Their TRAN_ANIM_* exits (PropertyIntVariables.sch) that classic apartments and garages use.
EXITS = ["TRAN_ANIM_WALK_INTO_PROPERTY", "TRAN_ANIM_WALK_INTO_GARAGE", "TRAN_ANIM_APT_TO_GARAGE",
         "TRAN_ANIM_APT_TO_WORLD", "TRAN_ANIM_GARAGE_TO_APT", "TRAN_ANIM_GARAGE_TO_WORLD",
         "TRAN_ANIM_ELEVATOR_TO_GARAGE", "TRAN_ANIM_OUT_APT_EXT_DOOR"]
# The ones their interior script really starts (TRAN_ANIM_GARAGE_TO_WORLD is never assigned; OUT_APT_EXT_DOOR is
# the street side, pd_property's client/scenes.lua).
USED = ["WALK_INTO_PROPERTY", "WALK_INTO_GARAGE", "APT_TO_GARAGE", "APT_TO_WORLD", "GARAGE_TO_APT",
        "ELEVATOR_TO_GARAGE"]
# Literal numbers of their runner in AM_MP_PROPERTY_INT.sc (not in the details function), quoted by line.
RUNNER = {
    # FILL_GARAGE_ELEVATOR_DOOR_DETAILS (26202): the 10-car garage's two lift doors; MAX_ELEVATOR_MOVEMENT 0.4 m/s
    # (PropertyIntVariables.sch 1655, applied with -@ / +@ in MOVE_ELEVATOR_DOOR 33414); INIT_ELEVATOR_AND_MODEL_HIDE
    # (26242) hides the map's lift doors.
    "liftDoors": [{"closed": [239.0922, -1004.0810, -99.99], "open": [239.0922, -1003.3510, -99.99], "rot": [0, 0, -90]},
                  {"closed": [239.0922, -1005.5712, -99.999], "open": [239.0922, -1006.3110, -99.999], "rot": [0, 0, 90]}],
    "liftModel": "v_ilev_garageliftdoor", "liftSpeed": 0.4,
    # MAINTAIN_ELEVATOR_DOORS (50938): FORCE_ROOM_FOR_ENTITY(door, garageInterior, GET_HASH_KEY("GtaMloRoom001")).
    "liftRoom": "GtaMloRoom001",
    "liftHide": {"pos": [239.299789, -1004.821838, -98.666542], "radius": 5.0},
    # TRANS_ANIM_WALK_OUT_OF_GARAGE_ELEVATOR (36747): the clone's start, their camera and its 5.6 s turn, the chime
    # 600 ms in, then the doors open and the clone walks out (10 s at most).
    "liftOut": {"pos": [240.7374, -1004.6613, -99.9999], "heading": 91.1662,
                "cam": [237.5537, -1004.1450, -98.6912], "rotFrom": [26.8708, -0.0044, -113.1065],
                "rotTo": [-0.0720, -0.0044, -106.6933], "fov": 36.9552, "turnMs": 5600, "shake": 0.15,
                "toneMs": 600, "walkMs": 10000},
    # DO_TRANSITION_ANIM, scene playing (42940): the lift doors open from phase 0.22 and close from 0.72.
    "liftScene": {"open": 0.22, "close": 0.72},
    # START_SYNCED_SCENE (41890-41975): the medium / low-end garage door plays its own animation from this spot.
    "garageDoor": {"WALK_INTO_GARAGE:5": [[207.825, -999.671, -98.786], [0, 0, 90]],
                   "WALK_INTO_GARAGE:4": [[179.663, -1004.760, -98.852], [0, 0, 180]],
                   "GARAGE_TO_APT:5": [[207.763, -999.693, -98.833], [0, 0, 90]],
                   "GARAGE_TO_APT:4": [[179.663, -1004.760, -98.852], [0, 0, 180]]},
    # A fixed scene camera shakes (SHAKE_CAM HAND_SHAKE 0.25, 42446); arrivals fade the screen in from phase 0.01
    # (42911, SCREEN_FADE_IN_PROPERTY_WRAP(250)); CREATE_TRANS_ANIM_PROPS hides the map's door within 5 m.
    "sceneShake": 0.25, "fadeInPhase": 0.01, "fadeInMs": 250, "doorHide": 5.0,
}
ELEMENTS = ["SYNC_SCENE_PED_A", "SYNC_SCENE_PED_B", "SYNC_SCENE_PED_C", "SYNC_SCENE_PED_D", "SYNC_SCENE_DOOR",
            "SYNC_SCENE_CAM"]
# What their details function calls besides that touches the world or the session: nothing, while we ask.
QUIET = ["CLEAR_TRANS_ANIM_DETAILS", "ARE_PROPERTY_EXTRA_IPLS_UNLOADED", "INITIALISE_ELEVATOR_FOR_TRANSITION",
         "CREATE_CLONES_FOR_AI_ELEVATOR_WALKOUT", "SET_FOCUS_POS_AND_VEL", "CLEAR_FOCUS", "NEW_LOAD_SCENE_START",
         "NEW_LOAD_SCENE_START_SPHERE", "NEW_LOAD_SCENE_STOP"]


class Transitions(activities.Activities):
    def __init__(self):
        self.clones = []
        super().__init__()

    def natives(self) -> dict:
        natives = super().natives()

        def clone(script, v, c):
            self.clones.append({"slot": v[0], "offset": rockstar.plain(v[2]) if len(v) > 2 else None})
            return 0

        natives["CREATE_CLONE_OF_PLAYER"] = clone
        for name in QUIET:
            natives[name] = lambda s, v, c: 0
        return natives

    def entrance_door(self, prop: int) -> None:
        """INIT_PROPERTY_DOORS / INIT_ELEVATOR_AND_MODEL_HIDE: propertyDoorLoc and propertyDoors of door 0."""
        g, sv = self.script.globals, self.script.script_globals
        loc, door = self.ref(Struct()), self.ref(Struct())
        self.run("GET_PROPERTY_INTERIOR_DOORS", loc, door, prop, 0, -1, g.get("g_iCurrentPropertyVariation") or -1)
        g["propertyDoorLoc"], g["propertyDoors"] = loc.get(), door.get()
        sv.update(("propertyDoorLoc", "propertyDoors"))

    def details(self, exit_name: str) -> dict:
        g, sv = self.script.globals, self.script.script_globals
        g["transAnimData"] = Struct(animName=Struct({i: "" for i in range(10)}), vWalkLoc=Struct({0: rscript.Vec(0, 0, 0), 1: rscript.Vec(0, 0, 0)}),
                                    fWalkHeading=Struct({0: 0.0, 1: 0.0}), iBS=0)
        sv.add("transAnimData")
        self.clones = []
        exit_id = self.script.enums[exit_name]
        g["transAnimData"]["iExitID"] = exit_id
        try:
            self.script.call("GET_TRANS_ANIM_DETAILS", exit_id)
        except rscript.ScriptError as e:
            return {"error": str(e)}
        t = rockstar.plain(g["transAnimData"])
        names = t.get("animname") or {}
        anims = {el: names.get(str(self.script.enums[el])) or "" for el in ELEMENTS}
        bits = t.get("ibs") or 0
        e = self.script.enums
        complete = t.get("fsyncedscenecompletestage")
        if isinstance(complete, str):                      # a CONST_FLOAT of their script (WALK_OUT_END_PHASE)
            complete = const_floats().get(complete.upper(), complete)
        out = {"dict": t.get("animdictionary") or "", "anims": anims,
               "scene": [t.get("vsyncedsceneloc"), t.get("vsyncedscenerot")],
               "walk": [[w, (t.get("fwalkheading") or {}).get(str(i))] for i, w in sorted((t.get("vwalkloc") or {}).items())],
               "start": t.get("vstartloc"), "end": [t.get("vendloc"), t.get("fendheading")],
               "camera": [t.get("vcamerapos"), t.get("vcamerarot"), t.get("fcamerafov")],
               "complete": complete, "fade": bool(t.get("bdofade")),
               "keepLast": bool(t.get("bkeeplastframe")), "clones": self.clones,
               "camInScene": bool(bits & (1 << e["TRAN_ANIM_BS_SCRIPT_CAM_IN_SCENE"])),
               "scriptCam": bool(bits & (1 << e["TRAN_ANIM_BS_HAS_SCRIPT_CAMERA"])),
               "fadeOutPlayer": bool(bits & (1 << e["TRAN_ANIM_BS_FADE_OUT_PLAYER"])),
               "fadeInPlayer": bool(bits & (1 << e["TRAN_ANIM_BS_FADE_IN_PLAYER"]))}
        return out

    def property(self, prop: int, variation: int) -> dict:
        self.setup(prop, variation)
        g, sv = self.script.globals, self.script.script_globals
        g["bUseNewEntryAnims"] = True          # their interior script's start-up sets it (always, in GTA Online)
        sv.add("bUseNewEntryAnims")
        self.entrance_door(prop)
        return {name: self.details(name) for name in EXITS}


def const_floats() -> dict:
    """CONST_FLOAT name value in their interior script (the interpreter keeps such names as text)."""
    import re
    text = (rscript.SOURCE / activities.INT_SC).read_text(encoding="latin-1")
    return {m.group(1).upper(): float(m.group(2)) for m in re.finditer(r"CONST_FLOAT\s+(\w+)\s+(-?[\d.]+)", text)}


def everything(ask: Transitions) -> dict:
    out = {}
    for prop in rockstar.PROPERTIES:
        custom = bool(ask.func("IS_PROPERTY_CUSTOM_APARTMENT", prop))
        for variation in (range(1, 9) if custom else [0]):
            key = f"{prop}:{variation}" if custom else str(prop)
            out[key] = ask.property(prop, variation)
        print(prop, "ok")
    return out


def main() -> None:
    ask = Transitions()
    if len(sys.argv) > 2 and sys.argv[1] == "probe":
        prop = int(sys.argv[2])
        print(json.dumps(ask.property(prop, int(sys.argv[3]) if len(sys.argv) > 3 else 0), indent=1))
        print("unknown:", dict(ask.script.unknown.most_common(20)))
        return
    data = everything(ask)
    (HERE / "rs_transitions.json").write_bytes((json.dumps(data, indent=1, sort_keys=True) + "\n").encode("utf-8"))
    print("wrote rs_transitions.json; unknown natives:", dict(ask.script.unknown.most_common(15)))


if __name__ == "__main__":
    main()
