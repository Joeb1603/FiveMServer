"""Drive a barber shop in-game through its dev hooks (no game window in front needed; tools/fivem/input.py
sends real keys) and print its state, optionally with a screenshot.

    python tools/barber/menu.py enter 2          teleport into shop 2's box by the chair and sit down
    python tools/barber/menu.py open Beards      open a list by its text or their menu name (HME_NGMP_BEARD)
    python tools/barber/menu.py down 3 | up | row 5 | find "buzz"
    python tools/barber/menu.py colour 1 | colour -1 | highlight 2 | opacity -3     their LT/RT, X+LB/RB, LB/RB
    python tools/barber/menu.py select | back    (select on a row buys it; the cut takes ~10 s)
    python tools/barber/menu.py turn 45          turn the browse camera
    python tools/barber/menu.py leave            get up
    python tools/barber/menu.py state            the menu's state (C#)
    python tools/barber/menu.py session          the Lua session (clone, scenes, look, last notice)
    python tools/barber/menu.py look             what the player's own ped has (hair, overlays, eyes)
    python tools/barber/menu.py money 5000       set the first player's cash (server side), for tests
Several commands can be chained with "+":  open Beards + down 3 + select + state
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

SHOTS = ROOT / "tools" / "barber" / "audit" / "menu"
STATE = "return exports.pd_barber:csState()"


def run(cmd: str, args: list) -> str:
    arg = args[0] if args else None
    if cmd == "enter":
        return live.lua(
            f"local s=exports.pd_barber:devShop({arg}) local a,b=s.entry.a,s.entry.b local p=PlayerPedId() "
            f"local m=(a+b)/2 local c=s.anim.pos "
            f"SetEntityCoords(p,(m.x+c.x)/2,(m.y+c.y)/2,c.z,false,false,false,false) Wait(3500) "
            f"TriggerEvent('pd_barber:client:devEnter',{arg}) Wait(12000) {STATE}", timeout=60)
    if cmd == "leave":
        return live.lua(f"TriggerEvent('pd_barber:client:devLeave') Wait(9000) {STATE}", timeout=40)
    if cmd == "state":
        return live.lua(STATE)
    if cmd == "session":
        return json.dumps(live.lua("return exports.pd_barber:devState()"), indent=1, sort_keys=True)
    if cmd == "look":
        return json.dumps(live.lua("return exports.pd_barber:devLook()"), indent=1, sort_keys=True)
    if cmd == "money":
        return str(live.lua(f"local id=tonumber(GetPlayers()[1]) exports.qbx_core:SetMoney(id,'cash',{int(arg)},'test') "
                            f"return exports.qbx_core:GetMoney(id,'cash')", target="server"))
    wait = 14000 if cmd == "select" else 900
    lua_arg = "nil" if arg is None else json.dumps(" ".join(args))
    return live.lua(f"TriggerEvent('pd_barber:client:devMenu', {json.dumps(cmd)}, {lua_arg}) Wait({wait}) {STATE}",
                    timeout=45)


def main() -> None:
    argv = sys.argv[1:]
    shot = "--shot" in argv
    wait = 0.0
    if "--wait" in argv:
        at = argv.index("--wait")
        wait = float(argv[at + 1])
        del argv[at:at + 2]
    argv = [a for a in argv if a != "--shot"]
    commands, current = [], []
    for word in argv:
        if word == "+":
            commands.append(current)
            current = []
        else:
            current.append(word)
    if current:
        commands.append(current)
    result = None
    for c in commands:
        result = run(c[0], c[1:])
    if isinstance(result, str):
        try:
            result = json.dumps(json.loads(result), indent=1)
        except ValueError:
            pass
    print(result)
    if shot:
        time.sleep(wait or 1.0)
        SHOTS.mkdir(parents=True, exist_ok=True)
        image = live.screenshot()
        path = SHOTS / f"shot_{int(time.time())}.jpg"
        image.save(path, quality=90)
        print(path)


if __name__ == "__main__":
    main()
