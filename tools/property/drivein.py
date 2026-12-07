"""Ask Rockstar's GTA Online exterior property script (AM_MP_PROPERTY_EXT.sc) how a car is driven into each garage.

    python tools/property/drivein.py           -> rs_drivein.json
    python tools/property/drivein.py probe N    what it finds for property N (printed)

What their code answers, run as it is (tools/clothing/rscript.py, set-up: rockstar.py's, GTA Online):
  * kind: per property, which drive-in DO_GARAGE_CAR_ENTER_CUTSCENE starts for an ordinary car: "real" (their
    scene 3, DO_REAL_GARAGE_CAR_ENTER_CUTSCENE: the building's own cutscene, net_realty_3_scene_public.sch, data in
    rs_scenes.json) or "fake" (DO_FAKE_GARAGE_CAR_ENTER_THIS_CUTSCENE: a clone moved between two cameras,
    GET_MP_FAKE_GARAGE_DRIVE_DATA).
  * faded: the models it sends to RUN_FADED_OUT_GARAGE_CAR_ENTER (a fade, no scene) instead, asked of every model
    of the game (tools/carmod/raw/dump.json.gz) with and without a roof mod: "always" or "roof" (only with one).
  * real: per property, what DO_REAL_GARAGE_CAR_ENTER_CUTSCENE does around the scene, recorded: occlusion off every
    frame, the cover object it makes (model, position, rotation).
  * doors: per building, REGISTER_PROPERTY_DOORS (run as their exterior script starts): each door it adds to the door
    system (hash, model, position, default state, garage door or not) and the automatic rate / distance it sets;
    and the open ratio from which IS_GARAGE_DOOR_OPEN answers yes, the ratio up to which IS_GARAGE_DOOR_CLOSED does.

The runner of the scene (DO_GARAGE_CAR_ENTER_THIS_CUTSCENE's stages: timings, drive tasks, the cover's place during
the cut) is followed in Lua by pd_property's client/drivein.lua; its literal numbers are in RUNNER, quoted by line.

Nothing is copied: their functions answer, our interpreter runs them.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rockstar  # noqa: E402
import rscript  # noqa: E402
from rscript import Struct  # noqa: E402

EXT = "multiplayer/scripts/modes/freemode/Ambient/AM_MP_PROPERTY_EXT.sc"
rockstar.EXTRA_FILES.append(EXT)

KINDS = {"DO_REAL_GARAGE_CAR_ENTER_CUTSCENE": "real", "DO_FAKE_GARAGE_CAR_ENTER_THIS_CUTSCENE": "fake",
         "RUN_FADED_OUT_GARAGE_CAR_ENTER": "faded"}
ORDINARY = "SULTAN"            # any car their chooser has no rule for
MOD_ROOF = 10
STEPS = [round(i * 0.01, 2) for i in range(101)]

# Literal numbers of their runner (AM_MP_PROPERTY_EXT.sc), by line.
RUNNER = {
    # 5481-5483: GARAGE_CUT_SKIP_TIME_SHORT / _LONG / _BEAT (ms): waiting for the door to open, for the car to be
    # inside and for the door to close; the beat after it closed.
    "skipShort": 5000, "skipLong": 10000, "beat": 666,
    # 6635: the car fades out (NETWORK_FADE_OUT_ENTITY(car, TRUE, TRUE)) 250 ms after the cut.
    "fadeDelay": 250,
    # 6761: the clone is made 20 m under the car; 6779: its peds 10 m under theirs.
    "cloneDown": 20.0, "pedDown": 10.0,
    # 6851: up to 5 s for the clone peds' streaming and head blends.
    "pedWait": 5000,
    # 7124 / 7199 / 7341: TASK_VEHICLE_DRIVE_TO_COORD(.., 5.0, DRIVINGSTYLE_STRAIGHTLINE (REVERSING to gotoREVERSE),
    # model, DRIVINGMODE_PLOUGHTHROUGH, 1.0, 100.0).
    "driveSpeed": 5.0, "styleStraight": 0, "styleReverse": 2, "drivingMode": 262144, "targetRadius": 1.0,
    "straightLine": 100.0,
    # 7329-7334: on to gotoB once within 4 m of gotoA (VDIST2 < 16; the VIGILANTE 24).
    "nearA2": 16.0, "nearA2Models": {"vigilante": 24.0},
    # 6511 IS_VEHICLE_ROUGHLY_FACING_THIS_DIRECTION(veh, heading to gotoA) with its default range: 30 degrees.
    "facingRange": 30.0,
    # 6942-6946: the cover object's place while the scene plays (made 72 m under it first, 7552).
    "coverCut": {"pos": [-878.027, -359.452, 38.749], "rot": [0.0, 0.0, 26.88]},
    # 7139: PLAY_SOUND_FROM_ENTITY(-1, "Engine_Revs", the player's car, "DLC_HEISTS_GENERIC_SOUNDS") as it drives in;
    # 6814 / 7518: START_AUDIO_SCENE / STOP_AUDIO_SCENE.
    "revs": ["Engine_Revs", "DLC_HEISTS_GENERIC_SOUNDS"], "audioScene": "DLC_MPHEIST_DRIVE_INTO_GARAGE_SCENE",
    # 3474 FORCE_UNDERMAP_FOR_ENTRY: once the car has faded, within 50 m of an entrance, 10 m under where it is, frozen.
    "underMap": 10.0, "underMapRange": 50.0,
}


class DriveIn(rockstar.Realty):
    def __init__(self):
        self.hit = []
        self.calls = []
        self.state = {"model": ORDINARY, "roof": -1, "ratio": 0.0}
        super().__init__()

    def natives(self) -> dict:
        n = super().natives()
        st = self.state

        def record(name, value=None):
            def f(script, v, c):
                self.calls.append([name] + [rockstar.plain(x) for x in v])
                return value
            return f

        for name, kind in KINDS.items():
            n[name] = (lambda k: (lambda s, v, c: self.hit.append(k) or True))(kind)
        n["IS_PED_IN_ANY_VEHICLE"] = lambda s, v, c: True
        n["GET_VEHICLE_PED_IS_IN"] = lambda s, v, c: 7
        n["GET_ENTITY_MODEL"] = lambda s, v, c: rscript.Sym(st["model"])
        n["GET_VEHICLE_MOD"] = lambda s, v, c: st["roof"] if int(v[1]) == MOD_ROOF else -1
        n["PLAYER_PED_ID"] = lambda s, v, c: 1
        n["DOOR_SYSTEM_GET_OPEN_RATIO"] = lambda s, v, c: st["ratio"]
        for name in ("DISABLE_OCCLUSION_THIS_FRAME", "CREATE_OBJECT", "SET_ENTITY_ROTATION", "FREEZE_ENTITY_POSITION",
                     "SET_ENTITY_COLLISION", "ADD_DOOR_TO_SYSTEM", "DOOR_SYSTEM_SET_AUTOMATIC_RATE",
                     "DOOR_SYSTEM_SET_AUTOMATIC_DISTANCE", "DOOR_SYSTEM_SET_DOOR_STATE", "DOOR_SYSTEM_SET_HOLD_OPEN",
                     "DOOR_SYSTEM_SET_OPEN_RATIO", "DOOR_SYSTEM_SET_DOOR_OPEN_FOR_RACES", "CREATE_MODEL_HIDE"):
            n[name] = record(name, 99 if name == "CREATE_OBJECT" else None)
        n["REQUEST_MODEL"] = lambda s, v, c: None
        n["HAS_MODEL_LOADED"] = lambda s, v, c: True
        n["SET_MODEL_AS_NO_LONGER_NEEDED"] = lambda s, v, c: None
        n["DOES_ENTITY_EXIST"] = lambda s, v, c: False
        n["Private_Get_net_realty_3_scene"] = lambda s, v, c: True
        n["DO_GARAGE_CAR_ENTER_THIS_CUTSCENE"] = lambda s, v, c: False
        return n

    def at(self, prop: int) -> None:
        g, sv = self.script.globals, self.script.script_globals
        g["iCurrentPropertyID"] = prop
        sv.add("iCurrentPropertyID")

    def kind(self, prop: int, model: str = ORDINARY, roof: int = -1) -> str:
        self.at(prop)
        self.state["model"], self.state["roof"] = model, roof
        self.hit.clear()
        self.script.call("DO_GARAGE_CAR_ENTER_CUTSCENE", False)
        return self.hit[0] if self.hit else ""

    def real(self, prop: int) -> dict:
        self.at(prop)
        n = self.script.natives
        saved = n.pop("DO_REAL_GARAGE_CAR_ENTER_CUTSCENE")
        self.calls = []
        try:
            self.script.call("DO_REAL_GARAGE_CAR_ENTER_CUTSCENE", False)
        finally:
            n["DO_REAL_GARAGE_CAR_ENTER_CUTSCENE"] = saved
        out = {"occlusionOff": any(c[0] == "DISABLE_OCCLUSION_THIS_FRAME" for c in self.calls)}
        made = [c for c in self.calls if c[0] == "CREATE_OBJECT"]
        rot = [c for c in self.calls if c[0] == "SET_ENTITY_ROTATION"]
        if made:
            m = made[0]
            out["cover"] = {"model": str(m[1]).lower(), "pos": m[2], "rot": rot[0][2] if rot else None}
        return out

    def doors(self, prop: int) -> dict:
        """REGISTER_PROPERTY_DOORS for the building of `prop`, then their garage door open / closed tests."""
        self.at(prop)
        g, sv = self.script.globals, self.script.script_globals
        g["propertyDoors"] = Struct({i: Struct() for i in range(3)})
        g["bPropertyDoorGarage"] = Struct({i: False for i in range(3)})
        g["tempPropOffset"] = Struct()
        g["bUseNewEntryAnims"] = True
        sv.update(("propertyDoors", "bPropertyDoorGarage", "tempPropOffset", "bUseNewEntryAnims"))
        self.calls = []
        self.script.call("REGISTER_PROPERTY_DOORS")
        calls = self.calls
        doors = []
        for i in range(3):
            d = rockstar.plain(g["propertyDoors"][i])
            h = d.get("idoorhash") or 0
            if not h:
                continue
            doors.append({"i": i, "hash": h, "model": d.get("doormodel"), "pos": d.get("vcoords"),
                          "state": d.get("thedoordefaultstate"), "garage": bool(g["bPropertyDoorGarage"][i]),
                          "rate": next((c[2] for c in calls if c[0] == "DOOR_SYSTEM_SET_AUTOMATIC_RATE" and c[1] == h), None),
                          "distance": next((c[2] for c in calls if c[0] == "DOOR_SYSTEM_SET_AUTOMATIC_DISTANCE" and c[1] == h), None),
                          "detail": d})
        hides = [c[1:] for c in calls if c[0] == "CREATE_MODEL_HIDE"]
        opened = closed = None
        for r in STEPS:
            self.state["ratio"] = r
            if opened is None and self.script.call("IS_GARAGE_DOOR_OPEN"):
                opened = r
            if self.script.call("IS_GARAGE_DOOR_CLOSED"):
                closed = r
        return {"doors": doors, "hides": hides, "openAt": opened, "closedAt": closed}

    def faded(self) -> dict:
        out = {}
        for name in sorted(self.models()):
            plain_kind = self.kind(1, name.upper(), -1)
            roof_kind = self.kind(1, name.upper(), 0)
            if plain_kind == "faded":
                out[name] = "always"
            elif roof_kind == "faded":
                out[name] = "roof"
        return out


def main() -> None:
    d = DriveIn()
    if len(sys.argv) > 2 and sys.argv[1] == "probe":
        p = int(sys.argv[2])
        print(json.dumps({"kind": d.kind(p), "real": d.real(p), "doors": d.doors(p)}, indent=1))
        return
    kinds = {str(p): d.kind(p) for p in rockstar.PROPERTIES}
    real = {str(p): d.real(p) for p in rockstar.PROPERTIES if kinds[str(p)] == "real"}
    buildings = {}
    for p in rockstar.PROPERTIES:
        b = str(d.script.call("GET_PROPERTY_BUILDING", p))
        if b not in buildings:
            buildings[b] = d.doors(p)
    data = {"kind": kinds, "faded": d.faded(), "real": real, "buildings": buildings, "runner": RUNNER}
    rockstar.write("rs_drivein.json", data)
    counts = {}
    for k in kinds.values():
        counts[k] = counts.get(k, 0) + 1
    print("kinds", counts, "faded models", len(data["faded"]), "buildings", len(buildings),
          "unknown natives:", sorted(d.script.unknown)[:40])


if __name__ == "__main__":
    main()
