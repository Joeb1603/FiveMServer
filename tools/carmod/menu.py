"""Drive the car mod shop in-game through the shop's dev hooks, which
need no game window in front; tools/fivem/input.py sends real keys) and print the menu's state, optionally with a screenshot.

    python tools/carmod/menu.py car 3 [sultan] [PLATE] [x,y,z,heading]   a fresh networked car at shop 3's
                                                          entry (or there, to drive in with real keys), player driving
    python tools/carmod/menu.py enter 3                   bring the car in (the server's checks apply)
    python tools/carmod/menu.py start 6                   the same without waiting (Benny's first visit runs ~50 s)
    python tools/carmod/menu.py down | up [n] | row 4 | find engine | select | back
    python tools/carmod/menu.py orbit 45                  turn the camera round the car
    python tools/carmod/menu.py leave                     drive out
    python tools/carmod/menu.py state                     the menu's state
    python tools/carmod/menu.py mods                      what is on the car now (mods, colours, neons...)
    python tools/carmod/menu.py money 50000               set the first player's cash (server side), for tests
Chain with "+":  car 3 + enter 3 + find engine + select + state
Add --shot to save a screenshot after the last command and print its path; --wait N to pause N seconds first.
"""
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402

SHOTS = HERE / "audit" / "menu"
STATE = "local s = exports.pd_carmod:csState() return { menu = json.decode(s), session = exports.pd_carmod:devState() }"
SPAWN = (ROOT / "tools" / "fivem" / "snippets" / "carmod_spawn.lua").read_text(encoding="utf-8")
MODS = """
local veh = GetVehiclePedIsIn(PlayerPedId(), false)
if veh == 0 then return { error = 'not in a car' } end
local mods = {}
for slot = 0, 49 do local m = GetVehicleMod(veh, slot) if m >= 0 then mods['m' .. slot] = m end end
local c1, c2 = GetVehicleColours(veh)
local p, w = GetVehicleExtraColours(veh)
local t1, b1, s1 = GetVehicleModColor_1(veh)
local neon = {}
for i = 0, 3 do neon[#neon + 1] = IsVehicleNeonLightEnabled(veh, i) and 1 or 0 end
return { model = GetDisplayNameFromVehicleModel(GetEntityModel(veh)), mods = mods, colours = { c1, c2, p, w }, paint1 = { t1, b1, s1 },
    tint = GetVehicleWindowTint(veh), plate = GetVehicleNumberPlateTextIndex(veh), wheelType = GetVehicleWheelType(veh),
    turbo = IsToggleModOn(veh, 18), xenon = IsToggleModOn(veh, 22), neon = neon, plateText = GetVehicleNumberPlateText(veh) }
"""


def run(cmd: str, args: list) -> str:
    arg = args[0] if args else None
    if cmd == "car":
        model = args[1] if len(args) > 1 else "sultan"
        plate = args[2] if len(args) > 2 else "PDTEST01"
        prefix = f"MODEL = {json.dumps(model)} SHOP = {int(arg or 3)} PLATE = {json.dumps(plate)}\n"
        if len(args) > 3:
            prefix += f"AT = vector4({args[3]})\n"
        return json.dumps(live.lua(prefix + SPAWN, timeout=60))
    if cmd == "enter":
        return json.dumps(live.lua(f"TriggerEvent('pd_carmod:client:devEnter', {int(arg)}) Wait(17000) {STATE}", timeout=60), indent=1)
    if cmd == "start":
        return json.dumps(live.lua(f"TriggerEvent('pd_carmod:client:devEnter', {int(arg)}) return true"))
    if cmd == "leave":
        return json.dumps(live.lua(f"TriggerEvent('pd_carmod:client:devLeave') Wait(8000) {STATE}", timeout=60), indent=1)
    if cmd == "state":
        return json.dumps(live.lua(STATE), indent=1)
    if cmd == "mods":
        return json.dumps(live.lua(MODS), indent=1, sort_keys=True)
    if cmd == "money":
        return str(live.lua(f"local id=tonumber(GetPlayers()[1]) exports.qbx_core:SetMoney(id,'cash',{int(arg)},'test') "
                            f"return exports.qbx_core:GetMoney(id,'cash')", target="server"))
    lua_arg = "nil" if arg is None else json.dumps(" ".join(args))
    return json.dumps(live.lua(f"exports.pd_carmod:devMenu({json.dumps(cmd)}, {lua_arg}) Wait(900) {STATE}"), indent=1)


def main() -> None:
    argv = sys.argv[1:]
    shot = "--shot" in argv
    wait = 0.0
    if "--wait" in argv:
        at = argv.index("--wait")
        wait = float(argv[at + 1])
        del argv[at:at + 2]
    argv = [a for a in argv if a != "--shot"]
    if not argv:
        sys.exit(__doc__)
    commands, current = [], []
    for a in argv:
        if a == "+":
            commands.append(current)
            current = []
        else:
            current.append(a)
    commands.append(current)
    out = ""
    for command in commands:
        if command:
            out = run(command[0], command[1:])
    print(out)
    if shot:
        if wait:
            time.sleep(wait)
        SHOTS.mkdir(parents=True, exist_ok=True)
        name = "_".join(a for a in argv if a != "+")[:60].replace("/", "-").replace(" ", "_").replace(":", "")
        path = SHOTS / f"{name}.jpg"
        live.screenshot().save(path, quality=90)
        print(path)


if __name__ == "__main__":
    main()
