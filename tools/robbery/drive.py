"""Drive a hold-up from the terminal (needs a connected client). The player's actions go
through pd_robbery's dev hooks, which the server checks like the real thing; tools/fivem/input.py sends
real keys and mouse buttons instead (aiming, shooting, E).

    python tools/robbery/drive.py goto 9 + arm + armed + aim 30000 + until handsup + take + state

Commands, chained with `+`:
    goto <post> [back]   stand the player in front of the post's counter (metres back, default 2.7)
    behind <post>        stand the player at the till, behind the counter
    cower <post>         stand the player near the clerk's spot in the back room
    arm [WEAPON] [ammo]  put a weapon in the player's hand (default WEAPON_PISTOL, 60 rounds)
    unarm                put it away
    armed                report "a weapon is out"
    aim <ms>             report "aiming at the clerk" for that long (in the background)
    shot [far|quiet]     report a shot: loud and near the clerk; `far` = loud but not near; `quiet` = near, silenced
    leave                walk out of the store (20 m)      cops    police within 150 m and the wanted level
    shout <level>        report shouting (0-1)
    take                 ask for the cash bag
    till                 run the till-by-hand scene
    kill | hurt          kill the clerk / take 40 health off him (from the client simulating him)
    wait <ms>            wait
    until <state> [s]    wait until the post is in that state (default 40 s)
    state                what the client sees         server      what the server knows
    reopen               end the post's cooldown      cash        the player's cash
    money <n>            set the player's cash        wanted [n]  show / set the wanted level
    demand               ask for the safe code (needs `aim` running)        search    search the clerk (stand `near` first)
    dry                  report pulling the trigger on an empty gun         near      stand within reach of the clerk
    roll <post> <what>   fix the post's next rolls: honest liar falsenote clueless armed unarmed clear
    rolls                the rolls of this robbery   notes   the safe-code notes the player holds
    safecode <safe>      the real note text of a qbx safe      weapons | disarm   the player's guns / take them all away
    safe | unsafe        the police ignore the player and nothing hurts them (a wanted player standing still
                         in a store gets shot by the cops who turn up), or back to normal
    view [fwd side up]   a fixed camera on the clerk for screenshots (metres from him)   unview   back to the game's camera
    shot!  (--shot)      print the path of a screenshot taken after the last command
"""
import json
import math
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing"), str(HERE.parent / "fivem")]

import live  # noqa: E402
from rcon import rcon  # noqa: E402

TSV = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_robbery" / "data" / "stores.tsv"
SHOTS = HERE / "audit"

GOTO = """
local spot = vec4(%f, %f, %f, %f)
local ped = PlayerPedId()
FreezeEntityPosition(ped, true)
SetEntityCoordsNoOffset(ped, spot.x, spot.y, spot.z, false, false, false)
SetEntityHeading(ped, spot.w)
local deadline = GetGameTimer() + 8000
while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < deadline do
    RequestCollisionAtCoord(spot.x, spot.y, spot.z)
    Wait(50)
end
Wait(300)
FreezeEntityPosition(ped, false)
SetGameplayCamRelativeHeading(0.0)
SetGameplayCamRelativePitch(0.0, 1.0)
local state
deadline = GetGameTimer() + 9000
repeat
    Wait(250)
    state = exports.pd_robbery:devState()
until (state and state.clerk) or GetGameTimer() > deadline
Wait(800)
return exports.pd_robbery:devState()
"""
CLERK = "local s = GlobalState['pdRob:' .. exports.pd_robbery:devState().post] local ped = NetworkGetEntityFromNetworkId(s.net) "


def posts() -> dict:
    found = {}
    for line in TSV.read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "post":
            found[int(f[1])] = {"clerk": [float(v) for v in f[10:14]], "till": [float(v) for v in f[18:22]],
                                "cower": [float(v) for v in f[22:26]]}
    return found


def state():
    return live.lua("return exports.pd_robbery:devState()")


def current_post() -> int:
    s = state()
    if not s:
        raise SystemExit("the player isn't near a post: goto <post> first")
    return int(s["post"])


def brief(s) -> str:
    if not s:
        return "not near a post"
    keys = ("post", "state", "clerk", "dead", "control", "rate", "bag", "till", "scenePhase", "bagVisible", "tillProp", "wanted", "health")
    return " ".join(f"{k}={round(s[k], 3) if isinstance(s[k], float) else s[k]}" for k in keys if s.get(k) is not None)


def run(command: list):
    name, args = command[0], command[1:]
    if name in ("goto", "behind", "cower"):
        post = posts()[int(args[0])]
        if name == "goto":
            x, y, z, heading = post["clerk"]
            back = float(args[1]) if len(args) > 1 else 2.7
            rad = math.radians(heading)
            spot = (x - math.sin(rad) * back, y + math.cos(rad) * back, z, (heading + 180.0) % 360.0)
        elif name == "behind":
            x, y, z, heading = post["till"]
            rad = math.radians(heading)
            spot = (x + 0.5 * math.sin(rad), y - 0.5 * math.cos(rad), post["clerk"][2], heading)
        else:
            x, y, z, heading = post["cower"]
            spot = (x, y, z + 1.0, heading)
        return brief(live.lua(GOTO % spot, timeout=30.0))
    if name == "arm":
        weapon = args[0] if args else "WEAPON_PISTOL"
        ammo = int(args[1]) if len(args) > 1 else 60
        return live.lua(f"local p = PlayerPedId() GiveWeaponToPed(p, joaat('{weapon}'), {ammo}, false, true) "
                        f"SetCurrentPedWeapon(p, joaat('{weapon}'), true) SetPedAmmo(p, joaat('{weapon}'), {ammo}) Wait(600) "
                        "return GetSelectedPedWeapon(p) == joaat('" + weapon + "')")
    if name == "unarm":
        return live.lua("SetCurrentPedWeapon(PlayerPedId(), joaat('WEAPON_UNARMED'), true) Wait(400) return true")
    if name == "armed":
        return live.lua("return exports.pd_robbery:devClaim('armed')")
    if name == "aim":
        return live.lua(f"return exports.pd_robbery:devAim({int(args[0])})")
    if name == "shot":
        # bit 1 = near the clerk, bit 2 = loud (no silencer)
        what = {"far": 2, "quiet": 1}.get(args[0], 3) if args else 3
        return live.lua(f"return exports.pd_robbery:devClaim('shot', {what})")
    if name == "leave":
        # Walk out of the store: 20 m in front of the counter (further than the police rules' leaveRange).
        return live.lua(CLERK + """local s2 = exports.pd_robbery:devState() local me = PlayerPedId()
            local at = GetOffsetFromEntityInWorldCoords(ped, 0.0, 20.0, 0.0)
            SetEntityCoordsNoOffset(me, at.x, at.y, at.z + 1.0, false, false, false) Wait(1500)
            return #(GetEntityCoords(me) - GetEntityCoords(ped))""")
    if name == "cops":
        return live.lua("local me, n = GetEntityCoords(PlayerPedId()), 0 for _, p in ipairs(GetGamePool('CPed')) do local t = GetPedType(p) "
                        "if (t == 6 or t == 27 or t == 29) and not IsEntityDead(p) and #(GetEntityCoords(p) - me) < 150.0 then n = n + 1 end end "
                        "return ('%d cops within 150 m, wanted %d'):format(n, GetPlayerWantedLevel(PlayerId()))")
    if name == "shout":
        return live.lua(f"return exports.pd_robbery:devClaim('shout', {float(args[0])})")
    if name == "take":
        return live.lua("return exports.pd_robbery:devTake()", timeout=20.0)
    if name == "till":
        return live.lua("return exports.pd_robbery:devTill()")
    if name == "kill":
        return live.lua(CLERK + "SetEntityHealth(ped, 0) Wait(2500) return exports.pd_robbery:devState().state")
    if name == "hurt":
        return live.lua(CLERK + "SetEntityHealth(ped, GetEntityHealth(ped) - 40) Wait(1500) return exports.pd_robbery:devState().state")
    if name == "wait":
        time.sleep(int(args[0]) / 1000.0)
        return None
    if name == "until":
        deadline = time.time() + (float(args[1]) if len(args) > 1 else 40.0)
        while time.time() < deadline:
            s = state()
            if s and s.get("state") == args[0]:
                return brief(s)
            time.sleep(0.5)
        return f"TIMED OUT waiting for {args[0]}: {brief(state())}"
    if name == "state":
        return brief(state())
    if name == "raw":
        return json.dumps(state())
    if name == "server":
        info = live.lua(f"return exports.pd_robbery:devPost({current_post()})", target="server")
        return " ".join(f"{k}={round(v, 3) if isinstance(v, float) else v}" for k, v in sorted(info.items())) if info else info
    if name == "reopen":
        rcon(f"pd_robbery_reopen {args[0] if args else current_post()}")
        time.sleep(3.0)
        return brief(state())
    if name == "cash":
        return live.lua("local p = exports.qbx_core:GetPlayer(tonumber(GetPlayers()[1])) return p.PlayerData.money.cash", target="server")
    if name == "money":
        return live.lua(f"local p = exports.qbx_core:GetPlayer(tonumber(GetPlayers()[1])) p.Functions.SetMoney('cash', {int(args[0])}, 'dev') "
                        "return p.PlayerData.money.cash", target="server")
    if name == "wanted":
        if args:
            live.lua(f"local id = PlayerId() if {int(args[0])} == 0 then ClearPlayerWantedLevel(id) else SetPlayerWantedLevel(id, {int(args[0])}, false) "
                     "SetPlayerWantedLevelNow(id, false) end Wait(300) return true")
        return live.lua("return GetPlayerWantedLevel(PlayerId())")
    if name == "demand":
        return live.lua("return exports.pd_robbery:devDemand()", timeout=20.0)
    if name == "search":
        live.lua("return exports.pd_robbery:devSearch()")
        time.sleep(5.0)
        return "done"
    if name == "dry":
        return live.lua("return exports.pd_robbery:devClaim('dry')")
    if name == "roll":
        rcon(f"pd_robbery_roll {args[0]} {' '.join(args[1:])}")
        return "set"
    if name == "rolls":
        info = live.lua(f"return exports.pd_robbery:devRolls({current_post()})", target="server")
        return " ".join(f"{k}={v}" for k, v in sorted(info.items())) if info else info
    if name == "notes":
        return live.lua("local out = {} for _, slot in pairs(exports.ox_inventory:Search(tonumber(GetPlayers()[1]), 'slots', 'stickynote') or {}) do "
                        "out[#out + 1] = (slot.metadata and slot.metadata.label or '?') .. ' / ' .. (slot.metadata and slot.metadata.description or '?') end "
                        "return out", target="server")
    if name == "safecode":
        return live.lua(f"local post = exports.pd_robbery:devPost({current_post()}) return exports.qbx_storerobbery:PdSafeNote({args[0]})", target="server")
    if name == "weapons":
        return live.lua("local p, out = PlayerPedId(), {} for _, w in ipairs({'PISTOL','COMBATPISTOL','MICROSMG','COMBATMG','BAT','ASSAULTRIFLE','SAWNOFFSHOTGUN','PUMPSHOTGUN'}) do "
                        "if HasPedGotWeapon(p, joaat('WEAPON_' .. w), false) then out[#out + 1] = w end end return table.concat(out, ' ')")
    if name == "disarm":
        return live.lua("RemoveAllPedWeapons(PlayerPedId(), true) Wait(300) return true")
    if name == "near":
        # Stand within arm's reach of the clerk, behind the counter beside him.
        return live.lua(CLERK + """local at = GetOffsetFromEntityInWorldCoords(ped, -0.9, 0.0, 0.0) local me = PlayerPedId()
            SetEntityCoordsNoOffset(me, at.x, at.y, at.z, false, false, false) TaskTurnPedToFaceEntity(me, ped, 600) Wait(900)
            return #(GetEntityCoords(me) - GetEntityCoords(ped))""")
    if name == "view":
        # A fixed camera on the clerk, for screenshots: in front of the counter, a little to one side.
        forward, side, up = (float(a) for a in args[:3]) if len(args) >= 3 else (2.2, 1.0, 0.7)
        return live.lua(CLERK + f"""
            if DRIVE_CAM then DestroyCam(DRIVE_CAM, false) end
            local at = GetOffsetFromEntityInWorldCoords(ped, {side}, {forward}, {up})
            DRIVE_CAM = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', at.x, at.y, at.z, 0.0, 0.0, 0.0, 55.0, true, 2)
            PointCamAtCoord(DRIVE_CAM, {{CLERKPOS}})
            RenderScriptCams(true, false, 0, true, false)
            Wait(400)
            return true""".replace("{CLERKPOS}", "GetEntityCoords(ped).x, GetEntityCoords(ped).y, GetEntityCoords(ped).z + 0.3"))
    if name == "unview":
        return live.lua("if DRIVE_CAM then RenderScriptCams(false, false, 0, true, false) DestroyCam(DRIVE_CAM, false) DRIVE_CAM = nil end return true")
    if name in ("safe", "unsafe"):
        on = "true" if name == "safe" else "false"
        return live.lua(f"local id, p = PlayerId(), PlayerPedId() SetEntityProofs(p, {on}, {on}, {on}, {on}, {on}, {on}, {on}, {on}) "
                        f"SetPoliceIgnorePlayer(id, {on}) SetEveryoneIgnorePlayer(id, false) return {on}")
    if name == "shot!":
        SHOTS.mkdir(parents=True, exist_ok=True)
        path = SHOTS / f"drive_{int(time.time() * 1000) % 100000000}.jpg"
        live.screenshot().save(path, quality=90)
        return str(path)
    raise SystemExit(f"unknown command: {name}\n{__doc__}")


def main(argv):
    shot = "--shot" in argv
    argv = [a for a in argv if a != "--shot"]
    if not argv:
        raise SystemExit(__doc__)
    command = []
    for word in argv + ["+"]:
        if word == "+":
            if command:
                result = run(command)
                print(f"{' '.join(command)}: {result}")
                command = []
        else:
            command.append(word)
    if shot:
        print(run(["shot!"]))


if __name__ == "__main__":
    main(sys.argv[1:])
