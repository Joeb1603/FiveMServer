"""Where the heist scenes staged in an apartment play, for every apartment with a planning room: their
GET_PLAYER_PROPERTY_HEIST_LOCATION and _ROTATION of MP_PROP_ELEMENT_HEIST_PLANNING_CUTSCENE, asked through
tools/property's interpreter. Writes pd_mission/data/apartments.json: property number -> [x, y, z, heading]. And the drink on a
finished heist there (Celebrations.sc: GET_MOCAP_CUTSCENE_NAME, INITIALISE_APARTMENT_SCENE_DATA and where its Move_Heist_Cutscene_To_
Heist_Apartment calls put it), data/toasts.json: property -> [scene, x, y, z, heading, then where the first of the crew stands]. And where Scope Out's car and
Lester wait outside it (GET_HEIST_PROPERTY_SPAWN_LOCATION and _HEADING), data/starts.json: property -> { vehicles, peds: [x, y, z,
heading] }.

    python tools/heist/apartments.py
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "property"))
import rockstar  # noqa: E402

OUT = ROOT / "txData/Qbox_F38BD9.base/resources/[custom]/pd_mission/data/apartments.json"
TOASTS = OUT.with_name("toasts.json")
STARTS = OUT.with_name("starts.json")


def main() -> None:
    rockstar.EXTRA_FILES.append(f"{rockstar.PUBLIC}freemode/FMMC_Creation.sch")
    realty = rockstar.Realty()
    enums = realty.script.enums
    element = enums["MP_PROP_ELEMENT_HEIST_PLANNING_CUTSCENE"]
    rows, toasts, starts = {}, {}, {}

    def place(number, element):
        at = realty.out("GET_PLAYER_PROPERTY_HEIST_LOCATION", element, number)
        turn = realty.out("GET_PLAYER_PROPERTY_HEIST_ROTATION", element, number)
        return [round(at["x"], 4), round(at["y"], 4), round(at["z"], 4), round((turn or {}).get("z", 0.0), 4)]

    def toast(name, number):
        if "BUS_HIGH_APT" in name:
            return "MPH_FIN_CEL_APT1", "MP_PROP_ELEMENT_HEIST_CELEBRATION_DLC_MPH_FIN_CEL_APT1"
        if "CUSTOM_APT" in name:
            return "APA_FIN_CEL_APT4", "MP_END_HEIST_WINNER_SCENE_CAMERA_COORDS"
        if "STILT_APT" in name:
            return "APA_FIN_CEL_APT" + ("2" if name.endswith("_A") else "3"), "MP_END_HEIST_WINNER_SCENE_CAMERA_COORDS"
        return "MPH_FIN_CEL_APT", "MP_PROP_ELEMENT_HEIST_PLANNING_CUTSCENE"

    def outside(number, car):
        at = realty.func("GET_HEIST_PROPERTY_SPAWN_LOCATION", number, car)
        return [round(at[k], 4) for k in "xyz"] + [round(realty.func("GET_HEIST_PROPERTY_SPAWN_HEADING", number, car), 4)]

    for name, number in enums.items():
        if not name.startswith("PROPERTY_") or not any(k in name for k in ("HIGH_APT", "CUSTOM_APT", "STILT_APT")):
            continue
        at = realty.out("GET_PLAYER_PROPERTY_HEIST_LOCATION", element, number)
        turn = realty.out("GET_PLAYER_PROPERTY_HEIST_ROTATION", element, number)
        if at and any(at.values()):
            rows[number] = [round(at["x"], 4), round(at["y"], 4), round(at["z"], 4), round((turn or {}).get("z", 0.0), 4)]
            scene, where = toast(name, number)
            toasts[number] = [scene] + place(number, enums[where]) + place(number, enums["MP_END_HEIST_WINNER_SCENE_PED_0_COORDS"])[:3]
            starts[number] = {"vehicles": outside(number, True), "peds": outside(number, False)}
    lines = ",\n".join(f'"{n}": {json.dumps(rows[n])}' for n in sorted(rows))
    OUT.write_bytes(("{\n" + lines + "\n}\n").encode())
    lines = ",\n".join(f'"{n}": {json.dumps(toasts[n])}' for n in sorted(toasts))
    TOASTS.write_bytes(("{\n" + lines + "\n}\n").encode())
    lines = ",\n".join(f'"{n}": {json.dumps(starts[n])}' for n in sorted(starts))
    STARTS.write_bytes(("{\n" + lines + "\n}\n").encode())
    print(len(rows), "apartments")


if __name__ == "__main__":
    main()
