"""Drive the gun shop in-game through the shop's dev hooks, which need
no game window in front; tools/fivem/input.py sends real keys) and print its state, optionally with a screenshot.

    python tools/guns/menu.py enter 1            teleport into shop 1's browse spot at the gun wall and start browsing
    python tools/guns/menu.py enter 1 1          ... at the armour rack (browse spot 1)
    python tools/guns/menu.py left | right 2 | up | down       walk the wall (or move in a list)
    python tools/guns/menu.py goto WEAPON_CARBINERIFLE         jump to an item on the wall
    python tools/guns/menu.py select | back | row 3
    python tools/guns/menu.py zoom on | zoom off | turn 30,-20
    python tools/guns/menu.py leave              stop browsing
    python tools/guns/menu.py state              the menu's state
    python tools/guns/menu.py owned              what the client thinks the character owns
    python tools/guns/menu.py ped                the gun shop weapons on the ped, with attachments, tint and ammo
    python tools/guns/menu.py money 5000         set the first player's cash (server side), for tests
Several commands can be chained with "+":  goto WEAPON_PISTOL + select + state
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

SHOTS = ROOT / "tools" / "guns" / "audit" / "menu"
STATE = "return exports.pd_guns:csState()"
PED = """
local out = {}
local ped = PlayerPedId()
local owned = exports.pd_guns:devOwned() or { weapons = {} }
for key in pairs(owned.weapons) do
    local w = exports.pd_guns:devWeapon(key)
    if w then
        local parts = {}
        for _, c in ipairs(w.parts) do
            if HasPedGotWeaponComponent(ped, w.hash, c.hash) then parts[#parts + 1] = c.name end
        end
        out[key] = { has = HasPedGotWeapon(ped, w.hash, false), tint = GetPedWeaponTintIndex(ped, w.hash),
            ammo = w.ammoType ~= 0 and GetPedAmmoByType(ped, w.ammoType) or 0, parts = table.concat(parts, ' ') }
    end
end
out.armour = GetPedArmour(ped)
return out
"""


def run(cmd: str, args: list) -> str:
    arg = args[0] if args else None
    if cmd == "enter":
        locate = args[1] if len(args) > 1 else 0
        return live.lua(
            f"local s=exports.pd_guns:devShop({arg}) local a=s.locates[{locate}].areas[1] local p=PlayerPedId() "
            f"SetEntityCoords(p,(a.a.x+a.b.x)/2,(a.a.y+a.b.y)/2,math.min(a.a.z,a.b.z)+0.2) Wait(3500) "
            f"TriggerEvent('pd_guns:client:devEnter',{arg},{locate}) Wait(5000) {STATE}", timeout=60)
    if cmd == "leave":
        return live.lua(f"TriggerEvent('pd_guns:client:devLeave') Wait(1500) {STATE}")
    if cmd == "state":
        return live.lua(STATE)
    if cmd == "owned":
        return json.dumps(live.lua("return exports.pd_guns:devOwned()"), indent=1, sort_keys=True)
    if cmd == "ped":
        return json.dumps(live.lua(PED), indent=1, sort_keys=True)
    if cmd == "money":
        return str(live.lua(f"local id=tonumber(GetPlayers()[1]) exports.qbx_core:SetMoney(id,'cash',{int(arg)},'test') "
                            f"return exports.qbx_core:GetMoney(id,'cash')", target="server"))
    lua_arg = "nil" if arg is None else json.dumps(" ".join(args))
    return live.lua(f"TriggerEvent('pd_guns:client:devMenu', {json.dumps(cmd)}, {lua_arg}) Wait(900) {STATE}")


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
