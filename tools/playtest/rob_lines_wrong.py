"""The awkward cases of what the shop staff say (tools/playtest/rob_lines.py has the ordinary ones): who must not see a line,
when one must go, and what must not bring one back. Needs players 1 and 2 (about 70 s). Post 9 by default."""
import math, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools" / d) for d in ("robbery", "clothing", "fivem")]
import drive, live
from rcon import rcon

N = int(sys.argv[1]) if len(sys.argv) > 1 else 9
X, Y, Z, H = drive.posts()[N]["clerk"]
R = math.radians(H)
bad = 0


def check(name, ok, seen):
    global bad
    bad += not ok
    print(f"{'  ' if ok else '!!'} {name:<34} {seen}", flush=True)


def put(who, back):
    live.lua(f"""local p=PlayerPedId() SetEntityCoords(p,{X - math.sin(R) * back},{Y + math.cos(R) * back},{Z}-1.0,false,false,false,false)
SetEntityHeading(p,{(H + 180) % 360}) SetEntityProofs(p,true,true,true,true,true,true,true,true) SetPoliceIgnorePlayer(PlayerId(),true) ClearPlayerWantedLevel(PlayerId())
GiveWeaponToPed(p,`WEAPON_PISTOL`,60,false,true) SetCurrentPedWeapon(p,`WEAPON_UNARMED`,true) Wait(1800) return true""", target=who)


def fresh(*rolls):
    live.lua("SetCurrentPedWeapon(PlayerPedId(),`WEAPON_UNARMED`,true) return true")
    rcon(f"pd_robbery_roll {N} clear"); rcon(f"pd_robbery_roll {N} {' '.join(rolls or ('unarmed', 'gives'))}"); rcon(f"pd_robbery_reopen {N}")
    time.sleep(2.5)


GUN = "SetCurrentPedWeapon(PlayerPedId(),`WEAPON_PISTOL`,true) Wait(250) "
C = "exports.pd_robbery:devClaim('%s',%s) "
L = "local function L() local l=exports.pd_robbery:devLine() return l and l.on and l.text or 'none' end "
UNTIL = "for i=1,40 do if L()~='none' then break end Wait(50) end "
go = lambda code, who="first": live.lua(L + code, target=who)
CLERK = f"NetworkGetEntityFromNetworkId(GlobalState['pdRob:{N}'].net)"

put("first", 2.4); put("2", 30.0); fresh()
# quickly through the stages: only the newest is left, and each shows
r = go(GUN + C % ("armed", "nil") + C % ("aim", 0) + "Wait(150) " + C % ("shot", 1) + f"Wait(700) return {{L(),GlobalState['pdRob:{N}'].line.what}}")
check("gun, aim and shot in one go", r["2"] == "hurry" and r["1"] != "none", r)
# a burst of shots doesn't start the line again and again
r = go(f"local a=GlobalState['pdRob:{N}'].line.n for i=1,6 do " + C % ("shot", 1) + f"Wait(300) end return GlobalState['pdRob:{N}'].line.n-a")
check("six shots in two seconds", r <= 1, f"{r} new lines")
# somebody walks in half way: no old line, but the next one
put("2", 3.4)
r = go("local t=L() return t", "2"); s = live.lua(f"return GlobalState['pdRob:{N}'].state")
check("walks in half way", r == "none" or s != "emptying", (r, s))
fresh()
# out of earshot
r = go(GUN + C % ("armed", "nil") + UNTIL + "local a=L() local p=PlayerPedId() local c=GetEntityCoords(p) SetEntityCoords(p,c.x+60.0,c.y,c.z+3.0) Wait(400) return {a,L()}")
check("runs out of earshot", r["1"] != "none" and r["2"] == "none", r)
put("first", 2.4); fresh()
# he is killed while he talks
r = go(GUN + C % ("aim", 0) + UNTIL + f"local a=L() local c={CLERK} NetworkRequestControlOfEntity(c) Wait(200) SetEntityHealth(c,0) Wait(500) return {{a,L()}}")
check("killed while he talks", r["1"] != "none" and r["2"] == "none", r)
fresh()
# another feature's text over his: his going must not take it away
r = go(GUN + C % ("armed", "nil") + UNTIL + """local a=L() BeginTextCommandPrint('STRING') AddTextComponentSubstringPlayerName('OTHER') EndTextCommandPrint(9000,true) Wait(200)
local p=PlayerPedId() local c=GetEntityCoords(p) SetEntityCoords(p,c.x+60.0,c.y,c.z+3.0) Wait(500)
BeginTextCommandIsMessageDisplayed('STRING') AddTextComponentSubstringPlayerName('OTHER') local o=EndTextCommandIsMessageDisplayed() ClearPrints() return {a,L(),o and 'still there' or 'gone'}""")
check("another text over his", r["1"] != "none" and r["2"] == "none" and r["3"] == "still there", r)
put("first", 2.4)
# on a heist run, in a property, in a taxi
for flag in ("pdMission", "pdProperty", "pdTaxiUsing"):
    fresh()
    # held there: pd_taxi clears its own when nobody is riding
    r = go(f"HOLD=true CreateThread(function() while HOLD do if not LocalPlayer.state['{flag}'] then LocalPlayer.state:set('{flag}',true,false) end Wait(0) end LocalPlayer.state:set('{flag}',nil,false) end) return true", "2")
    r = go(GUN + C % ("armed", "nil") + UNTIL + "return L()")
    q = go("local t=L() HOLD=false return t", "2")
    check(f"player 2 has {flag}", r != "none" and q == "none", (r, q))
fresh()
# the player dies while he talks (respawned at the PD at once)
r = go("SetEntityProofs(PlayerPedId(),false,false,false,false,false,false,false,false) " + GUN + C % ("armed", "nil") + UNTIL + "local a=L() SetEntityHealth(PlayerPedId(),0) Wait(900) return {a,L()}")
check("the player dies while he talks", r["1"] != "none" and r["2"] == "none", r)
live.lua("SetEntityProofs(PlayerPedId(),false,false,false,false,false,false,false,false) SetPoliceIgnorePlayer(PlayerId(),false) return true")
rcon(f"pd_robbery_roll {N} clear"); rcon(f"pd_robbery_reopen {N}")
print("ALL GOOD" if not bad else f"{bad} WRONG")
