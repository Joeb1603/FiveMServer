"""Any ped at gunpoint (pd_robbery/server/street.lua, client/street.lua). Not run yet (written 2026-12-25, while testing was paused).
rob_street.py [--as 2] [--only "NAME;NAME"]      5 to 20 s a case; the player stands on Vespucci beach's boardwalk
rob_street.py --two                              players 1 and 2 with the same person
Each case makes its own passer-by out of a real one: the nearest person the game put there, brought in front of the player
(a ped a script makes is never held up, which "a ped of ours" checks)."""
import json, sys, time
from concurrent.futures import ThreadPoolExecutor
TWO = "--two" in sys.argv
sys.argv = [a for a in sys.argv if a != "--two"] + ["9"]       # rob_walkin's own arguments
import rob_walkin as W
from rcon import rcon

AT = (-1290.0, -1125.0, 6.6, 200.0)
HELP = """local me=PlayerPedId() local LOG={} local t0=GetGameTimer() local on,v,net=true,nil,nil
local function note(s) LOG[#LOG+1]=('%.1f %s'):format((GetGameTimer()-t0)/1000,s) end
local function gun(o) GiveWeaponToPed(me,`WEAPON_PISTOL`,60,false,false) SetCurrentPedWeapon(me,o and `WEAPON_PISTOL` or `WEAPON_UNARMED`,true) end
local function find(r) for _,p in ipairs(GetGamePool('CPed')) do local t=GetEntityPopulationType(p) if (t==4 or t==5) and IsPedHuman(p) and not IsPedAPlayer(p) and not IsEntityDead(p) and not IsPedInAnyVehicle(p,true) and GetPedType(p)~=6 and NetworkGetEntityIsNetworked(p) and not Entity(p).state.pdStreet and #(GetEntityCoords(p)-GetEntityCoords(me))<(r or 120.0) then return p end end end
local function bring(p) local t=GetGameTimer() while not NetworkHasControlOfEntity(p) and GetGameTimer()-t<2000 do NetworkRequestControlOfEntity(p) Wait(0) end local f=GetOffsetFromEntityInWorldCoords(me,0.0,3.0,-1.0) ClearPedTasksImmediately(p) SetEntityCoords(p,f.x,f.y,f.z,false,false,false,false) v=p net=NetworkGetNetworkIdFromEntity(p) note('mine '..tostring(NetworkHasControlOfEntity(p))) end
local function aim(ms) exports.pd_robbery:devStreetAim(v,ms) end local function press(w) exports.pd_robbery:devStreetPress(w) end
local function pose() local s=v and DoesEntityExist(v) and Entity(v).state.pdStreet or nil note(('pose %s %s'):format(s and s.s or 'free',v and (IsEntityPlayingAnim(v,'random@arrests','kneeling_arrest_idle',3) and 'knees' or GetScriptTaskStatus(v,`SCRIPT_TASK_HANDS_UP`)==1 and 'hands' or IsPedFleeing(v) and 'flees' or IsPedInCombat(v,me) and 'fights' or '-') or '-')) end
SetEntityProofs(me,true,true,true,true,true,true,true,true) SetPoliceIgnorePlayer(PlayerId(),true) ClearPlayerWantedLevel(PlayerId()) gun(false)
SetEntityCoords(me,%f,%f,%f,false,false,false,false) SetEntityHeading(me,%f) Wait(1500)
CreateThread(function() local s=GetPlayerWantedLevel(PlayerId()) while on do local w=GetPlayerWantedLevel(PlayerId()) if w~=s then s=w note('stars '..w) end Wait(100) end end)
do local t=GetGameTimer() local p=find() while not p and GetGameTimer()-t<8000 do Wait(300) p=find() end if not p then on=false return 'nobody about' end if BRING then bring(p) end end
gun(true) Wait(600) t0=GetGameTimer() """
for value in AT: HELP = HELP.replace("%f", str(value), 1)
END = " on=false gun(false) SetPlayerWantedLevel(PlayerId(),0,false) SetPlayerWantedLevelNow(PlayerId(),false) return table.concat(LOG,' | ')"
poses = lambda t: [e.split(" ", 1)[1][5:] for e in t.split(" | ") if " pose " in f" {e}"]
stars = lambda t: max([int(e.split()[-1]) for e in t.split(" | ") if "stars" in e] or [0])
CASES = {       # name -> how they take it, what the player does, check(log, money made)
    "hands up": ("held", "aim(3000) Wait(2500) pose()", lambda t, m: poses(t) == ["held hands"] and m == 0),
    "a glance": ("held", "aim(300) Wait(1500) pose()", lambda t, m: poses(t)[0].startswith("free")),
    "robbed": ("held", "aim(6000) Wait(1200) press('rob') Wait(3500) pose()", lambda t, m: poses(t) == ["held hands"] and 10 <= m <= 80),
    "robbed twice": ("held", "aim(9000) Wait(1200) press('rob') Wait(2500) press('rob') Wait(2500) pose()", lambda t, m: 10 <= m <= 80),
    "knees, and up": ("held", "aim(12000) Wait(1200) press('kneel') Wait(3000) pose() press('kneel') Wait(4000) pose()", lambda t, m: poses(t) == ["held knees", "held hands"]),
    "let go in time": ("held", "aim(1500) Wait(7000) pose() Wait(9000)", lambda t, m: poses(t)[0].startswith("run") and stars(t) == 0),
    "robbed, let go": ("held", "aim(3000) Wait(1200) press('rob') Wait(17000)", lambda t, m: stars(t) == 1),
    "on their knees, left": ("held", "aim(3500) Wait(1200) press('kneel') Wait(6500) pose() Wait(6500) pose()", lambda t, m: poses(t)[0] == "held knees" and not poses(t)[1].endswith("knees")),
    "fights": ("fight", "aim(1500) Wait(3000) pose()", lambda t, m: poses(t) == ["fight fights"]),
    "runs": ("run", "aim(1500) Wait(2500) pose()", lambda t, m: poses(t)[0].startswith("run")),
    "walks 100 m off": ("held", "aim(2000) Wait(1500) SetEntityCoords(me,-1290.0,-1025.0,8.0,false,false,false,false) Wait(2500) pose()", lambda t, m: not poses(t)[0].startswith("held")),
    "a policeman": ("held", "local h=`s_m_y_cop_01` RequestModel(h) while not HasModelLoaded(h) do Wait(0) end local f=GetOffsetFromEntityInWorldCoords(me,1.5,3.0,0.0) v=CreatePed(6,h,f.x,f.y,f.z,0.0,true,true) SetBlockingOfNonTemporaryEvents(v,true) aim(2500) Wait(2500) pose() DeleteEntity(v)", lambda t, m: poses(t)[0].startswith("free")),
    "a ped of ours": ("held", "local h=`a_m_y_business_01` RequestModel(h) while not HasModelLoaded(h) do Wait(0) end local f=GetOffsetFromEntityInWorldCoords(me,1.5,3.0,0.0) v=CreatePed(4,h,f.x,f.y,f.z,0.0,true,true) SetBlockingOfNonTemporaryEvents(v,true) aim(2500) Wait(2500) pose() DeleteEntity(v)", lambda t, m: poses(t)[0].startswith("free")),
    "in a shoot-out": ("held", "SetPlayerWantedLevel(PlayerId(),2,false) SetPlayerWantedLevelNow(PlayerId(),false) Wait(500) aim(2500) Wait(2500) pose()", lambda t, m: not poses(t)[0].startswith("held")),
}
CASH = "local p=exports.qbx_core:GetPlayer(tonumber(%s)) return p and p.PlayerData.money.cash or -1"
ID = {"first": "GetPlayers()[1]"}


def cash(who): return int(W.live.lua(CASH % ID.get(who, who), target="server"))


def play(who, act, bring=True):
    W.live.lua("RESULT=nil CreateThread(function() RESULT=(function() local BRING=" + ("true " if bring else "false ") + HELP + act + END + " end)() end) return true", target=who)
    end = time.time() + 60
    while time.time() < end:
        time.sleep(0.7)
        got = W.live.lua("return RESULT or false", target=who)
        if got: return got
    return "0.0 timeout"


def report(name, ok, *logs):
    print(f"{'  ' if ok else '!!'} {name:<24} " + "\n        ".join(logs), flush=True)
    return not ok


bad = 0
if TWO:         # player 1 brings somebody and holds them; player 2 aims at the same one
    rcon("pd_robbery_street clear"); rcon("pd_robbery_street held")
    second = ("SetEntityCoords(me,-1288.5,-1125.0,6.6,false,false,false,false) Wait(2500) for _,p in ipairs(GetGamePool('CPed')) do if Entity(p).state.pdStreet then v=p end end "
              "if v then aim(3000) Wait(1000) press('rob') Wait(2000) note('by '..tostring(Entity(v).state.pdStreet and Entity(v).state.pdStreet.by)) end")
    was = cash("2")
    with ThreadPoolExecutor(2) as pool:
        a, b = pool.map(lambda w: play(*w), (("first", "aim(9000) Wait(8500) pose()"), ("2", second, False)))
    bad += report("the same person", poses(a) == ["held hands"] and "by 1" in b and cash("2") == was, a, b)
else:
    for name in (W.ONLY.split(";") if W.ONLY else CASES):
        how, act, check = CASES[name]
        rcon("pd_robbery_street clear"); rcon(f"pd_robbery_street {how}")
        was = cash(W.ME)
        log = play(W.ME, act, not name.startswith("a p"))
        made = cash(W.ME) - was
        try: ok = check(log, made)
        except IndexError: ok = False
        bad += report(name, ok, f"${made}  {log}")
rcon("pd_robbery_street clear")
print("ALL GOOD" if not bad else f"{bad} WRONG")
