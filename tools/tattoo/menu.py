"""Drive a tattoo parlour in-game through its dev hooks (no game window in front needed; tools/fivem/input.py
sends real keys) and print its state, optionally with a screenshot.

    python tools/tattoo/menu.py enter 1          teleport into parlour 1's browse box and start browsing
    python tools/tattoo/menu.py open "Left Arm"  open a zone page by its text (or their row number 0-8)
    python tools/tattoo/menu.py down 3 | up | row 5 | find "skull"
    python tools/tattoo/menu.py select | back
    python tools/tattoo/menu.py zoom on | zoom off | turn 45
    python tools/tattoo/menu.py leave            stop browsing
    python tools/tattoo/menu.py state            the menu's state
    python tools/tattoo/menu.py worn             what the client puts on the player's own ped
    python tools/tattoo/menu.py session          the Lua session (clone, arm pose, last notice)
    python tools/tattoo/menu.py money 5000       set the first player's cash (server side), for tests
Several commands can be chained with "+":  open "Left Arm" + down 3 + select + state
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

SHOTS = ROOT / "tools" / "tattoo" / "audit" / "menu"
STATE = "return exports.pd_tattoo:csState()"


def run(cmd: str, args: list) -> str:
    arg = args[0] if args else None
    if cmd == "enter":
        return live.lua(
            f"local s=exports.pd_tattoo:devShop({arg}) local a,b=s.entry.a,s.entry.b local p=PlayerPedId() "
            f"SetEntityCoords(p,s.browse.x,s.browse.y,s.browse.z-0.9) SetEntityHeading(p,s.browse.w) Wait(3500) "
            f"TriggerEvent('pd_tattoo:client:devEnter',{arg}) Wait(6000) {STATE}", timeout=60)
    if cmd == "leave":
        return live.lua(f"TriggerEvent('pd_tattoo:client:devLeave') Wait(1500) {STATE}")
    if cmd == "state":
        return live.lua(STATE)
    if cmd == "worn":
        return json.dumps(live.lua("return exports.pd_tattoo:devWorn()"), indent=1, sort_keys=True)
    if cmd == "session":
        return json.dumps(live.lua("return exports.pd_tattoo:devState()"), indent=1, sort_keys=True)
    if cmd == "money":
        return str(live.lua(f"local id=tonumber(GetPlayers()[1]) exports.qbx_core:SetMoney(id,'cash',{int(arg)},'test') "
                            f"return exports.qbx_core:GetMoney(id,'cash')", target="server"))
    lua_arg = "nil" if arg is None else json.dumps(" ".join(args))
    return live.lua(f"TriggerEvent('pd_tattoo:client:devMenu', {json.dumps(cmd)}, {lua_arg}) Wait(900) {STATE}")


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
