"""Where the heist scenes staged in an apartment play, for every apartment with a planning room: their
GET_PLAYER_PROPERTY_HEIST_LOCATION and _ROTATION of MP_PROP_ELEMENT_HEIST_PLANNING_CUTSCENE, asked through
tools/property's interpreter. Writes pd_mission/data/apartments.json: property number -> [x, y, z, heading].

    python tools/heist/apartments.py
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "property"))
import rockstar  # noqa: E402

OUT = ROOT / "txData/Qbox_F38BD9.base/resources/[custom]/pd_mission/data/apartments.json"


def main() -> None:
    realty = rockstar.Realty()
    enums = realty.script.enums
    element = enums["MP_PROP_ELEMENT_HEIST_PLANNING_CUTSCENE"]
    rows = {}
    for name, number in enums.items():
        if not name.startswith("PROPERTY_") or not any(k in name for k in ("HIGH_APT", "CUSTOM_APT", "STILT_APT")):
            continue
        at = realty.out("GET_PLAYER_PROPERTY_HEIST_LOCATION", element, number)
        turn = realty.out("GET_PLAYER_PROPERTY_HEIST_ROTATION", element, number)
        if at and any(at.values()):
            rows[number] = [round(at["x"], 4), round(at["y"], 4), round(at["z"], 4), round((turn or {}).get("z", 0.0), 4)]
    lines = ",\n".join(f'"{n}": {json.dumps(rows[n])}' for n in sorted(rows))
    OUT.write_bytes(("{\n" + lines + "\n}\n").encode())
    print(len(rows), "apartments")


if __name__ == "__main__":
    main()
