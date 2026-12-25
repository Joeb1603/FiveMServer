"""The awkward cases of walking in masked or armed (rob_walkin.py has the ordinary ones). Needs players 1 and 2, both at the
same shop. rob_walkin_wrong.py [POST] ["NAME;NAME"]      about 20 s a case. Post 9 by default."""
import json, sys
from concurrent.futures import ThreadPoolExecutor
argv, sys.argv = sys.argv, sys.argv[:1]
import rob_walkin as W
from rcon import rcon

N = int(argv[1]) if len(argv) > 1 else 9
ONLY = argv[2].split(";") if len(argv) > 2 else None
x, y, z, h = W.P[N]["clerk"]
SERVER = f"local a=exports.pd_robbery:devPost({N}) local n,c=0,nil for i,k in pairs(exports.pd_core:devCrimes()) do if tonumber(i)>n then n=tonumber(i) c=k end end return json.encode({{alarm=a.alarm,delay=a.copDelay,state=a.state,warned=exports.pd_robbery:devWarned({N}),crime=c}})"
DIE = "SetEntityProofs(p,false,false,false,false,false,false,false,false) SetEntityHealth(p,0) Wait(3000) p=PlayerPedId() SetEntityProofs(p,true,true,true,true,true,true,true,true) at(2.6) "
FACE = "local c=NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net) local d=GetEntityCoords(p)-GetEntityCoords(c) local a=math.abs((GetHeadingFromVector_2d(d.x,d.y)-GetEntityHeading(c)+180)%360-180) note('facing '..math.floor(a)) "
AIM = W.AIM
MINE = "note('mine '..tostring(NetworkHasControlOfEntity(NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net)))) "
reached = lambda t: len([e for e in t.split(" | ") if e.endswith(" reach")])

lines = lambda t: [e.split(" ", 1)[1].rstrip("*") for e in t.split(" | ") if e and '"' not in e and not any(x in e for x in ("stars", "facing", "reach", "clip", "mine", " held"))]
stars = lambda t: max([int(e.rsplit(" ", 1)[1]) for e in t.split(" | ") if " stars " in e] or [0])
reads = lambda t: [e.split('"')[1] for e in t.split(" | ") if '"' in e]

# name -> player 1's script, player 2's, the check (a, b: their logs; s: the server's side afterwards)
CASES = {
    "one masked, one not": ("mask(4) at(2.6) Wait(2500) " + FACE + "Wait(11000)", "at(2.6,1.4) Wait(13500)",
        lambda a, b, s: stars(a) == 1 and stars(b) == 0 and reads(b)[-3:] == reads(a)[-3:] and len(reads(a)) == 3 and s["crime"]["kind"] == "masked" and int(a.split("facing ")[1].split(" ")[0]) < 40),
    "both masked, one obeys": ("mask(4) at(2.6) Wait(13500)", "mask(4) at(2.6,1.4) Wait(3500) mask(0) Wait(10000)",
        lambda a, b, s: "thanks" not in lines(a) and stars(a) == 1 and stars(b) == 0),
    "dies while warned": ("mask(4) at(2.6) Wait(6500) " + DIE + "Wait(4500)", "Wait(100)",
        lambda a, b, s: stars(a) == 0 and "called" not in lines(a)),
    "in and out of the door": ("mask(4) for i=1,4 do at(2.6) Wait(2500) at(40.0) Wait(1500) end Wait(1500)", "Wait(100)",
        lambda a, b, s: stars(a) == 0 and lines(a).count("mask") == 1),
    "both draw, one a little later": ("at(2.6) gun(true) Wait(3300) gun(false) Wait(8000)", "at(2.6,1.4) Wait(2000) gun(true) Wait(9500)",
        lambda a, b, s: "thanks" not in lines(a) and stars(a) == 0 and stars(b) == 1 and s["crime"]["kind"] == "armed"),
    "robbed while he counts": ("mask(4) at(2.6) Wait(4000) gun(true) Wait(300) " + AIM + "Wait(12500)", "Wait(100)",
        lambda a, b, s: "called" not in lines(a) and "begin" in lines(a) and not s.get("alarm")),
    "called, then robbed": ("mask(4) at(2.6) Wait(13500) gun(true) Wait(300) " + AIM + "Wait(1500)", "Wait(100)",
        lambda a, b, s: s["alarm"] == "called" and 0 <= s["delay"] <= 26 and stars(a) >= 1),
    "called over a gun, then robbed": ("at(2.6) gun(true) Wait(9000) " + AIM + "Wait(1500)", "Wait(100)",
        lambda a, b, s: s["alarm"] == "called" and 0 <= s["delay"] <= 14 and stars(a) >= 1),
    "the other one stops him": ("mask(4) at(2.6) Wait(2500) gun(true) Wait(5000)", "at(2.6,1.4) " + W.REACHED + "gun(true) Wait(900) " + AIM + "Wait(2500)",
        lambda a, b, s: reached(a) == 1 and stars(a) == 0 and stars(b) == 0 and not s.get("alarm")),
    "dies as he reaches": ("mask(4) at(2.6) Wait(2500) gun(true) " + W.REACHED + "Wait(400) gun(false) mask(0) " + DIE.replace("at(2.6)", "") + "Wait(1500)", "at(2.6,1.4) Wait(9000)",
        lambda a, b, s: reached(a) == 1 and stars(a) == 0 and stars(b) == 0),
    "gone as he reaches": ("mask(4) at(2.6) Wait(2500) gun(true) " + W.REACHED + "Wait(400) at(40.0) Wait(3000)", "Wait(100)",
        lambda a, b, s: reached(a) == 1 and stars(a) == 0),
    "changes hands as he reaches": ("at(1.8) Wait(3500) " + W.REACHED + MINE + "at(150.0) Wait(4000)", "Wait(2500) mask(4) at(2.6,1.4) Wait(2500) gun(true) " + W.REACHED + MINE + "Wait(1000) " + W.CLIP + "Wait(400) " + MINE + "Wait(1500)",
        lambda a, b, s: stars(a) == 0 and stars(b) == 1),
    "one covers, one loots": (W.ROB + "exports.pd_robbery:devTake() Wait(6000)", "at(2.6,1.4) Wait(1500) gun(true) for i=1,24 do exports.pd_robbery:devAim(1200) Wait(1000) end",
        lambda a, b, s: reached(a) == 0 and not s.get("alarm")),
    "aims away and back": (W.ROB + "for i=1,4 do exports.pd_robbery:devAim(300) Wait(1900) end", "Wait(100)",
        lambda a, b, s: reached(a) == 0 and not s.get("alarm")),
    "shot as he reaches": (W.ROB + W.REACHED + "Wait(500) local c=NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net) local t=GetGameTimer() while not NetworkHasControlOfEntity(c) and GetGameTimer()-t<800 do NetworkRequestControlOfEntity(c) Wait(0) end SetEntityHealth(c,0) Wait(3000)", "Wait(100)",
        lambda a, b, s: reached(a) == 1 and s["state"] == "dead" and not s.get("alarm")),
    "on a heist run": ("LocalPlayer.state:set('pdMission','x',true) mask(4) at(2.6) Wait(4000) LocalPlayer.state:set('pdMission',nil,true)", "Wait(100)",
        lambda a, b, s: lines(a) == []),
    "masked outside": ("mask(4) at(14.0) Wait(4000)", "Wait(100)", lambda a, b, s: lines(a) == []),
}


def play(who, act):
    if act == "Wait(100)": return ""        # nothing to do: these cases run with player 1 alone
    return W.live.lua(W.HELP % (N, x, y, z, h, 2500) + act + W.END, target=who)


bad = 0
for name, (one, two, check) in CASES.items():
    if ONLY and name not in ONLY: continue
    rcon(f"pd_robbery_roll {N} clear"); rcon(f"pd_robbery_roll {N} unarmed gives"); rcon(f"pd_robbery_reopen {N}")
    with ThreadPoolExecutor(2) as pool:
        a, b = pool.map(play, ("first", "2"), (one, two))
    s = json.loads(W.live.lua(SERVER, target="server"))
    try: ok = check(a, b, s)
    except (KeyError, IndexError, TypeError) as e: ok = False; print("   ", repr(e))
    bad += not ok
    print(f"{'  ' if ok else '!!'} {name}\n      1: {a}\n      2: {b}\n      {json.dumps(s)[:300]}", flush=True)
print("ALL GOOD" if not bad else f"{bad} WRONG")
