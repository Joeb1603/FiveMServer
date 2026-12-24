"""How far above its wheels each vehicle model's middle is, from the running game: `python tools/heist/heights.py` with a client
connected writes vehicle_heights.json (hash -> metres). The game's own CREATE_VEHICLE raises a vehicle by this (its bounding
box's lowest point); one the server makes stands with its middle at the height given, half in the floor. build.py reads it."""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "fivem")]
from devexec import devexec  # noqa: E402

MISSIONS = HERE.parents[1] / "txData/Qbox_F38BD9.base/resources/[custom]/pd_mission/data/missions"


def main():
    models, names = set(), set()
    for path in sorted(MISSIONS.iterdir()):
        m = json.loads(path.read_text(encoding="utf-8"))
        models |= {v["model"] for v in m["vehicles"]}
        names |= {c["vehicle"] for t in m["teams"] for c in t["chase"] if c}
    out, todo = {}, sorted(models) + [f"joaat('{n}')" for n in sorted(names)]
    for i in range(0, len(todo), 12):
        code = "local o={} for _,m in ipairs({%s}) do RequestModel(m) local t=GetGameTimer() while not HasModelLoaded(m) and " \
               "GetGameTimer()-t<3000 do Wait(0) end local lo=GetModelDimensions(m) o[tostring(m)]=HasModelLoaded(m) and -lo.z or false " \
               "SetModelAsNoLongerNeeded(m) end return json.encode(o)" % ",".join(map(str, todo[i:i + 12]))
        got = json.loads(devexec(code, timeout=30)["values"][0])
        missing = [k for k, v in got.items() if not v]
        if missing:
            sys.exit(f"not loaded: {missing}")
        out.update({k: round(v, 3) for k, v in got.items()})
    (HERE / "vehicle_heights.json").write_bytes((json.dumps(dict(sorted(out.items())), indent=0) + "\n").encode())
    print(len(out), "models")


if __name__ == "__main__":
    main()
