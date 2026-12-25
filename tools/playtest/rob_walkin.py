"""How the clerks react to a mask, a closed helmet or a gun as you walk in (pd_robbery/server/warnings.lua).
rob_walkin.py [--as 2] [--only "NAME;NAME"] POST [POST...]     about 20 s a case; with --as 2 player 2 does it (two shops at once: two runs)
Each case is one script in the player's game, which logs every new line of the clerk's and every change of the stars with
the second it came (`*`: his voice was heard too). `!!` marks what isn't as expected. The mask is put on the ped only; nothing is saved."""
import math, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools" / d) for d in ("robbery", "clothing", "fivem")]
import drive, live
from rcon import rcon

args = sys.argv[1:]
def opt(name, default):
    if name in args:
        i = args.index(name); v = args[i + 1]; del args[i:i + 2]; return v
    return default
ME, ONLY = opt("--as", "first"), opt("--only", "")
P = drive.posts()

HELP = """local p=PlayerPedId() local N=%d local t0=GetGameTimer() local LOG={} local on=true local x,y,z,h=%f,%f,%f,%f
local function at(back,side) local r=math.rad(h) side=side or 0.0 SetEntityCoords(p,x-math.sin(r)*back+math.cos(r)*side,y+math.cos(r)*back+math.sin(r)*side,z-1.0,false,false,false,false) SetEntityHeading(p,(h+180.0)%%360.0) end
local function mask(d) SetPedComponentVariation(p,1,d,0,0) end local function hat(d) if d then SetPedPropIndex(p,0,d,0,true) else ClearPedProp(p,0) end end
local function gun(on) GiveWeaponToPed(p,`WEAPON_PISTOL`,60,false,false) SetCurrentPedWeapon(p,on and `WEAPON_PISTOL` or `WEAPON_UNARMED`,true) end
local function note(s) LOG[#LOG+1]=('%%.1f %%s'):format((GetGameTimer()-t0)/1000,s) end
SetEntityProofs(p,true,true,true,true,true,true,true,true) SetPoliceIgnorePlayer(PlayerId(),true) ClearPlayerWantedLevel(PlayerId())
mask(0) hat() gun(false) at(40.0) FreezeEntityPosition(p,true) Wait(%d) FreezeEntityPosition(p,false)
CreateThread(function() local l=GlobalState['pdRob:'..N].line local n,s,read,spoke,hand=l and l.n or 0,GetPlayerWantedLevel(PlayerId()),nil,nil,nil while on do
local q=GlobalState['pdRob:'..N].reach if q~=hand then hand=q note(q and 'reach' or 'reach off') end
local g=GlobalState['pdRob:'..N].line if g and g.n>n then n=g.n note(g.what) spoke={GetGameTimer(),#LOG} end
local c=GlobalState['pdRob:'..N].net c=c and NetworkDoesNetworkIdExist(c) and NetworkGetEntityFromNetworkId(c) or 0
if spoke and GetGameTimer()-spoke[1]>250 then if c~=0 and IsAnySpeechPlaying(c) then LOG[spoke[2]]=LOG[spoke[2]]..'*' spoke=nil elseif GetGameTimer()-spoke[1]>1500 then spoke=nil end end
local d=exports.pd_robbery:devLine() d=d and d.on and d.text or nil if d~=read then read=d if d then note('"'..d..'"') end end
local w=GetPlayerWantedLevel(PlayerId()) if w~=s then s=w note('stars '..w) end Wait(50) end end)
t0=GetGameTimer() """
END = " on=false mask(0) hat() gun(false) SetPlayerWantedLevel(PlayerId(),0,false) SetPlayerWantedLevelNow(PlayerId(),false) return table.concat(LOG,' | ')"

# Shouts and aims until the till is done, then the case's own part.
ROB = ("at(2.6) Wait(1200) gun(true) Wait(700) exports.pd_robbery:devClaim('aim',0) local t=GetGameTimer() local g repeat exports.pd_robbery:devAim(700) exports.pd_robbery:devClaim('shout',1.1) Wait(420) "
       "g=GlobalState['pdRob:'..N] until g.state~='held' and g.state~='emptying' and g.state~='wary' and g.state~='idle' or GetGameTimer()-t>17000 note(g.state) ")
REACHED = "local t=GetGameTimer() while not GlobalState['pdRob:'..N].reach and GetGameTimer()-t<6000 do Wait(0) end "
CLIP = "local c=NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net) local A,B='mp_am_hold_up','purchase_cigarette_shopkeeper' note('clip '..(IsEntityPlayingAnim(c,A,B,3) and string.format('%.2f',GetEntityAnimCurrentTime(c,A,B)) or 'none')..string.format(' hands %.2f %.2f',GetPedBoneCoords(c,57005,0.0,0.0,0.0).z-GetEntityCoords(c).z,GetPedBoneCoords(c,18905,0.0,0.0,0.0).z-GetEntityCoords(c).z)) "
AIM = "exports.pd_robbery:devClaim('aim',0) "
# name -> what the player does, the lines expected in order, the stars at the end, how often he reaches for the alarm
CASES = {
    "ignored": ("mask(4) at(2.6) Wait(13500)", ["mask", "last", "called"], 1, 1),
    "obeys late": ("mask(4) at(2.6) Wait(9000) mask(0) Wait(4000)", ["mask", "last", "thanks"], 0, 0),
    "obeys at the last moment": ("mask(4) at(2.6) Wait(10800) mask(0) Wait(3000)", ["mask", "last", "called", "thanks"], 0, 1),
    "leaves": ("mask(4) at(2.6) Wait(4000) at(40.0) Wait(9000)", ["mask"], 0, 0),
    "comes back": ("mask(4) at(2.6) Wait(6500) at(40.0) Wait(6500) at(2.6) Wait(7000)", ["mask", "last", "mask", "called"], 1, 1),
    "gun put away": ("at(2.6) Wait(1500) gun(true) Wait(3500) gun(false) Wait(3000)", ["scared", "thanks"], 0, 0),
    "gun ignored": ("at(2.6) Wait(500) gun(true) Wait(8500)", ["scared", "called"], 1, 1),
    "aimed at as he calls": ("at(2.6) Wait(1500) gun(true) Wait(5900) " + AIM + "Wait(2500)", ["scared", "called", "begin"], 0, 1),
    "masked, then a gun": ("mask(4) at(2.6) Wait(2500) gun(true) Wait(4500)", ["mask", "getout"], 1, 1),
    "the same, aimed in time": ("mask(4) at(2.6) Wait(2500) gun(true) Wait(1300) " + AIM + "Wait(2500)", ["mask", "getout", "begin"], 0, 1),
    "gun away mask on": ("mask(4) at(2.6) Wait(2500) gun(true) Wait(1000) gun(false) Wait(3000) mask(0) Wait(1500)", ["mask", "getout", "mask", "thanks"], 0, 1),
    "in a menu": ("mask(4) at(2.6) Wait(2500) LocalPlayer.state:set('invBusy',true,true) Wait(10000) LocalPlayer.state:set('invBusy',false,true) Wait(1500) mask(0) Wait(1000)", ["mask", "thanks"], 0, 0),
    "put on inside": ("at(2.6) Wait(3000) mask(4) Wait(3000) mask(0) Wait(1500)", ["mask", "thanks"], 0, 0),
    "helmet visor up": ("hat(18) at(2.6) Wait(4000) hat(67) Wait(2500)", ["helmet", "thanks"], 0, 0),
    "open things": ("mask(11) at(2.6) Wait(2500) mask(109) Wait(2000) mask(0) hat(17) Wait(2000) hat(67) Wait(2000)", [], 0, 0),
    "called then robbed": ("mask(4) at(2.6) Wait(13000) gun(true) Wait(300) " + AIM + "Wait(1500)", ["mask", "last", "called", "getout", "begin"], 1, 1),
}
NO_MASKS = ("clothes",)     # where a covered face is nobody's business


ROWS = [l.split("\t") for l in (ROOT / "txData/Qbox_F38BD9.base/resources/[custom]/pd_robbery/data/stores.tsv").read_text(encoding="utf-8").splitlines()]
KIND = {int(f[1]): f[2] for f in ROWS if f[0] == "post"}


def kind(n): return KIND[n]


def run(n, name):
    act, lines, stars, reaches = CASES[name]
    rcon(f"pd_robbery_roll {n} clear"); rcon(f"pd_robbery_roll {n} unarmed gives"); rcon(f"pd_robbery_reopen {n}")
    x, y, z, h = P[n]["clerk"]
    got = live.lua(HELP % (n, x, y, z, h, 2500) + act + END, target=ME)
    said = [e.split(" ", 1)[1] for e in got.split(" | ") if e and '"' not in e and "stars" not in e and "reach" not in e and not e.endswith((" held", " held*"))]
    read = got.count('"') // 2
    last = [int(e.rsplit(" ", 1)[1]) for e in got.split(" | ") if " stars " in e]
    greeted = [e for e in got.split(" | ") if '"' in e][: max(0, read - len(said))]
    if kind(n) in NO_MASKS and "gun" not in name and "robbed" not in name and "aimed" not in name: lines, stars, reaches = [], 0, 0
    silent = [e for e in said if not e.endswith("*")]
    said = [e.rstrip("*") for e in said]
    ok = not silent and said == lines and (last[-1] if last else 0) == stars and read >= len(said) and len([e for e in got.split(" | ") if e.endswith(" reach")]) == reaches
    print(f"{'  ' if ok else '!!'} {n:>2} {name:<20} {got}", flush=True)
    return ok


if __name__ == "__main__":
    bad = 0
    for n in map(int, args):
        for name in ([o for o in ONLY.split(";")] if ONLY else CASES):
            bad += not run(n, name)
    print("ALL GOOD" if not bad else f"{bad} WRONG")
