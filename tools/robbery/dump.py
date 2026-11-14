"""Ask the running game what only it knows about the hold-up scenes (needs a connected client; read-only).

    python tools/robbery/dump.py scenes    where the clerk, the cash bag and the till drawer start in each
                                           store's till scene, how long the animations run, and the name of
                                           the part of town each store is in

Writes tools/robbery/raw/dump.json (committed: build.py reads it, so a plain rebuild needs no client).
Run rockstar.py holdups first: the scene positions asked about come from rs_holdups.json.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "fivem")]

from devexec import devexec  # noqa: E402

OUT = HERE / "raw" / "dump.json"
SCENE_DICT = "mp_am_hold_up"
# Animations whose length the server's clock or the client's timing needs: dictionary -> names.
DURATIONS = {
    "mp_am_hold_up": ["holdup_victim_20s", "handsup_enter", "handsup_base", "cower_intro", "cower_loop", "wary_loop"],
    "oddjobs@shop_robbery@rob_till": ["enter", "loop", "exit"],
}

LUA = """
local function load(dict)
    RequestAnimDict(dict)
    local deadline = GetGameTimer() + 8000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < deadline do Wait(50) end
    return HasAnimDictLoaded(dict)
end
local out = { scenes = {}, durations = {}, missing = {} }
for dict, names in pairs(%s) do
    if load(dict) then
        out.durations[dict] = {}
        for _, name in ipairs(names) do out.durations[dict][name] = GetAnimDuration(dict, name) end
    else
        out.missing[#out.missing + 1] = dict
    end
end
local dict = '%s'
for _, s in ipairs(%s) do
    local function at(anim)
        local p = GetAnimInitialOffsetPosition(dict, anim, s[2], s[3], s[4], 0.0, 0.0, s[5], 0.0, 2)
        local r = GetAnimInitialOffsetRotation(dict, anim, s[2], s[3], s[4], 0.0, 0.0, s[5], 0.0, 2)
        return { p.x, p.y, p.z, r.z }
    end
    out.scenes[s[1]] = { clerk = at('holdup_victim_20s'), bag = at('holdup_victim_20s_bag'), till = at('holdup_victim_20s_till'),
        zone = GetLabelText(GetNameOfZone(s[2], s[3], s[4])) }
end
return out
"""


def lua_table(value) -> str:
    if isinstance(value, dict):
        return "{" + ", ".join(f"['{k}'] = {lua_table(v)}" for k, v in value.items()) + "}"
    if isinstance(value, (list, tuple)):
        return "{" + ", ".join(lua_table(v) for v in value) + "}"
    if isinstance(value, str):
        return f"'{value}'"
    return repr(float(value))


def cmd_scenes():
    stores = json.loads((HERE / "rs_holdups.json").read_text(encoding="utf-8"))["stores"]
    rows = [[s["key"], *s["scenePos"], s["sceneRot"][2]] for s in stores]
    result = devexec(LUA % (lua_table(DURATIONS), SCENE_DICT, lua_table(rows)), timeout=30.0)
    if not result.get("ok"):
        raise SystemExit(f"the game didn't answer: {result.get('error')}")
    data = result["values"][0]
    if data.get("missing"):
        raise SystemExit(f"animation dictionaries that didn't load: {data['missing']}")
    scenes = {}
    for key, scene in data["scenes"].items():       # the bridge sends Lua arrays as {"1": .., "2": ..}
        scenes[key] = {part: [round(values[str(i)], 4) for i in range(1, 5)] for part, values in scene.items()
                       if part != "zone"}
        scenes[key]["zone"] = scene["zone"]
    durations = {d: {n: round(v, 4) for n, v in names.items()} for d, names in data["durations"].items()}
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_text(json.dumps({"scenes": scenes, "durations": durations}, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    print(f"wrote {OUT.relative_to(HERE.parents[1])}: {len(scenes)} scenes")


if __name__ == "__main__":
    if sys.argv[1:] != ["scenes"]:
        raise SystemExit(__doc__)
    cmd_scenes()
