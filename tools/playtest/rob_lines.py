"""What the shop staff say, moment by moment: the subtitle each player sees and whether the clerk's voice is heard there.
rob_lines.py POST [POST...]        greeting, gun out, aimed at, shouting, a shot, the bag full, running, his own gun (about 60 s a shop)
rob_lines.py --look 2 POST...      the same, while player 2 stands beside player 1 and has to read the same lines
rob_lines.py --far 2 POST...       player 2 stands 30 m away and must read none
rob_lines.py --as 2 POST...        player 2 does it alone (two shops at once, one run each)
Prints one row per moment and `!!` where something is missing. Both clients log themselves, 20 times a second."""
import json, math, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools" / d) for d in ("robbery", "clothing", "fivem")]
import drive, live
from rcon import rcon

P = drive.posts()
LOG = """LN={} LNON=(LNON or 0)+1 local me=LNON CreateThread(function() local text,talk,at
while LNON==me do local l=exports.pd_robbery:devLine() local t=l and l.on and l.text or nil
if t~=text then text=t if t then LN[#LN+1]='T '..t end end
local s=exports.pd_robbery:devState() local g=s and s.post and GlobalState['pdRob:'..s.post] local c=g and g.net and NetworkDoesNetworkIdExist(g.net) and NetworkGetEntityFromNetworkId(g.net) or 0
if LN~=talk then talk=LN at=GetGameTimer() end
if not LN.v and GetGameTimer()-at>400 and c~=0 and IsAnySpeechPlaying(c) then LN.v=true LN[#LN+1]='V' end Wait(50) end end) return true"""


def place(post, who, back, side=0.0):
    x, y, z, h = P[post]["clerk"]
    r = math.radians(h)
    x, y = x - math.sin(r) * back + math.cos(r) * side, y + math.cos(r) * back + math.sin(r) * side
    live.lua(f"""local p=PlayerPedId() FreezeEntityPosition(p,true) SetEntityCoords(p,{x},{y},{z}-1.0,false,false,false,false) SetEntityHeading(p,{(h + 180) % 360})
SetCurrentPedWeapon(p,`WEAPON_UNARMED`,true) SetEntityProofs(p,true,true,true,true,true,true,true,true) SetPoliceIgnorePlayer(PlayerId(),true) ClearPlayerWantedLevel(PlayerId()) Wait(1200) FreezeEntityPosition(p,{str(back > 20).lower()}) return true""", target=who)


def run(post, other, far):
    who = [ME] + ([other] if other else [])
    bad = 0
    def reopen(*rolls):
        drive.run(["roll", str(post), "clear"]); drive.run(["roll", str(post), *rolls]); drive.run(["reopen", str(post)])
        time.sleep(3.0)
    def moment(name, act, want, wait=1.4):
        nonlocal bad
        for w in who: live.lua("LN={} return true", target=w)
        if act: live.lua(act + " return true", target=ME)
        time.sleep(wait)
        got = [live.lua("return table.concat(LN,'|')", target=w) or "" for w in who]
        said = (live.lua(f"local l=GlobalState['pdRob:{post}'].line return l and l.what or '-'") or "-")
        reads = [[t[2:] for t in g.split("|") if t.startswith("T ")] for g in got]
        ok = bool(reads[0]) and (want is None or said == want)
        if other: ok = ok and ((not reads[1]) if far else (want is None or reads[1][-1:] == reads[0][-1:]))
        bad += not ok
        print(f"  {'  ' if ok else '!!'} {name:<9} said={said:<7} " + " || ".join(f"{'voice' if 'V' in g.split('|') else '  -  '} {r}" for g, r in zip(got, reads)), flush=True)
    claim = lambda k, a="nil": f"exports.pd_robbery:devClaim('{k}',{a})"
    gun = "local p=PlayerPedId() GiveWeaponToPed(p,`WEAPON_PISTOL`,60,false,true) SetCurrentPedWeapon(p,`WEAPON_PISTOL`,true) Wait(300) "
    print(f"post {post}", flush=True)
    place(post, ME, 45.0); reopen("unarmed", "gives")
    if other: place(post, other, 30.0 if far else 3.0, 0.0 if far else 1.2)
    for w in who: live.lua(LOG, target=w)
    moment("greeting", f"local p=PlayerPedId() local c=GetEntityCoords(p) FreezeEntityPosition(p,false) SetEntityCoords(p,{P[post]['clerk'][0] - math.sin(math.radians(P[post]['clerk'][3])) * 2.4},{P[post]['clerk'][1] + math.cos(math.radians(P[post]['clerk'][3])) * 2.4},{P[post]['clerk'][2]}-1.0,false,false,false,false) SetEntityHeading(p,{(P[post]['clerk'][3] + 180) % 360})", None, 3.0)
    moment("gun out", gun + claim("armed"), "scared")
    moment("aimed at", "exports.pd_robbery:devAim(2600,true)", "held", 1.6)
    moment("told to", claim("rob", 0), "begin")
    time.sleep(1.0)
    moment("shouted", claim("shout", 1), "shout")
    moment("shot", claim("shot", 1), "hurry")
    end = time.time() + 45
    for w in who: live.lua("LN={} return true", target=w)
    while time.time() < end and (live.lua(f"return GlobalState['pdRob:{post}'].state") == "emptying"): time.sleep(0.4)
    time.sleep(1.0)
    got = [live.lua("return table.concat(LN,'|')", target=w) or "" for w in who]
    said = live.lua(f"local l=GlobalState['pdRob:{post}'].line return l and l.what")
    ok = said == "done" and "T " in got[0] and (not other or ("T " in got[1]) != far)
    bad += not ok
    print(f"  {'  ' if ok else '!!'} bag full  said={said} " + " || ".join(got), flush=True)
    moment("down", "exports.pd_robbery:devAim(9000,true) Wait(400) " + claim("order", 2), "down", 3.2)
    moment("up", claim("order", 2), "up", 3.2)
    reopen("unarmed", "gives")
    moment("held", "exports.pd_robbery:devAim(1500,true)", "held", 1.2)
    moment("shot, held", claim("shot", 1), "begging")
    reopen("unarmed", "gives")
    moment("runs", claim("shot", 1), "panic")
    reopen("armed", "fights")
    moment("fights", claim("dry"), "brave")
    live.lua("SetCurrentPedWeapon(PlayerPedId(),`WEAPON_UNARMED`,true) return true", target=ME)
    reopen("clear")
    for w in who: live.lua("LNON=(LNON or 0)+1 return true", target=w)
    return bad


args = sys.argv[1:]
other, far, ME = None, False, "first"
if args[0] == "--as": ME, args = args[1], args[2:]
if args[0] in ("--look", "--far"): far, other, args = args[0] == "--far", args[1], args[2:]
bad = sum(run(int(a), other, far) for a in args)
print("ALL GOOD" if not bad else f"{bad} WRONG")
