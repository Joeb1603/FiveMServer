"""Drive the clothing shop menu in-game through the menu's dev hook, which needs
no game window in front; tools/fivem/input.py sends real keys) and print its state, optionally with a screenshot.

    python tools/clothing/menu.py enter 4               teleport to shop 4's till and open the menu
    python tools/clothing/menu.py open Tops/Shirts      select items by text from the visible menu
    python tools/clothing/menu.py find "sports coat"    highlight the row (and colour) whose name contains this
    python tools/clothing/menu.py down 3 | up | left 2 | right | row 5 | select | back
    python tools/clothing/menu.py leave                 close the shop (the look is saved if it changed)
    python tools/clothing/menu.py state
    python tools/clothing/menu.py wear c:11:4:0 c:3:4:0 c:8:15:0 p:6:3:0
                                                        dress the player directly (outside a shop), to test
                                                        what entering a shop or loading in repairs
    python tools/clothing/menu.py worn                  what the player's ped has on
    python tools/clothing/menu.py fix                   run the loading-in outfit repair now
Several commands can be chained with "+":  open Tops/Jackets + find bomber + select
Add --shot to save a screenshot after the last command and print its path.
"""
import json
import sys
import time
from pathlib import Path

import live

ROOT = Path(__file__).resolve().parents[2]
SHOTS = ROOT / "tools" / "clothing" / "audit" / "menu"
STATE = "return exports.pd_clothing:csState()"
WORN = ("local p=PlayerPedId() local t={} for _,c in ipairs({3,4,6,7,8,10,11}) do "
        "t[#t+1]=('c%d=%d:%d'):format(c,GetPedDrawableVariation(p,c),GetPedTextureVariation(p,c)) end "
        "for _,s in ipairs({0,1,2,6,7}) do t[#t+1]=('p%d=%d:%d'):format(s,GetPedPropIndex(p,s),GetPedPropTextureIndex(p,s)) end "
        "return table.concat(t,' ')")


def run(cmd: str, args: list) -> str:
    arg = args[0] if args else None
    if cmd == "enter":
        return live.lua(f"local c=exports.pd_clothing:devShop({arg}) local p=PlayerPedId() "
                        f"SetEntityCoords(p, c.circle.x, c.circle.y, c.circle.z - 0.9) Wait(3000) "
                        f"TriggerEvent('pd_clothing:client:devEnter', {arg}) Wait(4500) {STATE}")
    if cmd == "leave":
        return live.lua(f"TriggerEvent('pd_clothing:client:devLeave') Wait(2500) {STATE}")
    if cmd == "state":
        return live.lua(STATE)
    if cmd == "worn":
        return live.lua(WORN)
    if cmd == "fix":
        return live.lua(f"TriggerEvent('pd_clothing:client:devFix') Wait(6000) {WORN}")
    if cmd == "wear":
        parts = []
        for a in args:
            kind, slot, drawable, texture = a.split(":")
            if kind == "p":
                parts.append(f"SetPedPropIndex(p,{slot},{drawable},{texture},true)" if int(drawable) >= 0 else f"ClearPedProp(p,{slot})")
            else:
                parts.append(f"SetPedComponentVariation(p,{slot},{drawable},{texture},0)")
        return live.lua("local p=PlayerPedId() " + " ".join(parts) + " Wait(300) " + WORN)
    lua_arg = "nil" if arg is None else json.dumps(" ".join(args))
    return live.lua(f"TriggerEvent('pd_clothing:client:devMenu', {json.dumps(cmd)}, {lua_arg}) Wait(700) {STATE}")


def main() -> None:
    words = [a for a in sys.argv[1:] if a != "--shot"] or ["state"]
    commands, current = [], []
    for word in words:
        if word == "+":
            commands.append(current)
            current = []
        else:
            current.append(word)
    commands.append(current)
    result = ""
    for command in commands:
        result = run(command[0], command[1:])
    for part in str(result).split(" | "):
        print(part)
    if "--shot" in sys.argv:
        SHOTS.mkdir(parents=True, exist_ok=True)
        path = SHOTS / f"menu_{int(time.time())}.jpg"
        live.screenshot().save(path, quality=90)
        print(path)


if __name__ == "__main__":
    main()
