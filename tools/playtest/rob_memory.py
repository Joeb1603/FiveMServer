"""Shops that remember (pd_robbery/server/memory.lua, standoff.lua): levels, faces, the clerk with a gun on somebody.
rob_memory.py [--as 2] [--only "NAME;NAME"] POST...      one player, 10 to 25 s a case (not a clothes shop: never armed)
rob_memory.py --two [--only "NAME;NAME"] POST            players 1 and 2 in the same shop
The levels are set by the console (pd_robbery_level), except in "four robberies". Needs the shops' memory on."""
import sys
TWO = "--two" in sys.argv
sys.argv = [a for a in sys.argv if a != "--two"]
import json, time
from concurrent.futures import ThreadPoolExecutor
import rob_walkin as W
from rcon import rcon

POSE = """local function pose() local g=GlobalState['pdRob:'..N] local c=g.net and NetworkDoesNetworkIdExist(g.net) and NetworkGetEntityFromNetworkId(g.net) or 0
note(('pose %s %s %s'):format(g.state,GetSelectedPedWeapon(c)==`WEAPON_UNARMED` and 'empty' or 'gun',GetScriptTaskStatus(c,`SCRIPT_TASK_AIM_GUN_AT_ENTITY`)==1 and 'aims' or '-')) end """
AIM = "exports.pd_robbery:devAim(%d,true) "
ROB = "at(2.6) Wait(1200) gun(true) Wait(900) exports.pd_robbery:devAim(3000) Wait(2600) "
OFF = "gun(false) at(40.0) Wait(1500)"
events = lambda t: [e.split(" ", 1)[1] for e in t.split(" | ") if " " in e]
said = lambda t: [e.rstrip("*") for e in events(t) if '"' not in e and e.split()[0] not in ("pose", "stars", "reach", "handsup")]
words = lambda t: [e for e in events(t) if '"' in e]
poses = lambda t: [e[5:] for e in events(t) if e.startswith("pose ")]
stars = lambda t: max([int(e.split()[1]) for e in events(t) if e.startswith("stars ")] or [0])
HAD = lambda t, *w: all(x in said(t) for x in w)
# name -> level, rolls, known already?, script, check(log, server state after)
CASES = {
    "greeted, level 1": (1, "unarmed", False, "at(2.6) Wait(3000)", lambda t, s: s["state"] == "idle"),
    "warned sooner": (1, "unarmed", False, "mask(4) at(2.6) Wait(9000)", lambda t, s: said(t)[:3] == ["mask", "last", "called"]),
    "robbed bare: known": (0, "unarmed gives", False, ROB + OFF, lambda t, s: s["level"] == 1 and s["faces"] == 1),
    "robbed masked: not": (0, "unarmed gives", False, "mask(4) " + ROB + OFF, lambda t, s: s["level"] == 1 and s["faces"] == 0),
    "known, no gun": (1, "unarmed", True, "at(2.6) Wait(5500)", lambda t, s: HAD(t, "again", "called") and stars(t) == 1),
    "known, leaves at once": (1, "unarmed", True, "at(2.6) Wait(1100) at(40.0) Wait(4500)", lambda t, s: stars(t) == 0 and s["state"] == "idle"),
    "known, but masked": (1, "unarmed", True, "mask(4) at(2.6) Wait(2500)", lambda t, s: said(t) == ["mask"]),
    "known, has a gun": (1, "armed", True, "at(2.6) Wait(4500) pose() at(40.0) Wait(4500) pose()", lambda t, s: poses(t) == ["standoff gun aims", "idle empty -"] and HAD(t, "again", "gone") and stars(t) == 0),
    "refuses, then a shot": (2, "unarmed gives stubborn", False, "at(2.6) Wait(1200) gun(true) Wait(900) exports.pd_robbery:devAim(9000) Wait(3000) pose() exports.pd_robbery:devClaim('shot',1) Wait(1500) pose()",
        lambda t, s: HAD(t, "stubborn", "begin") and [p.split()[0] for p in poses(t)] == ["held", "emptying"]),
    "level 3, bare": (3, "", False, "at(2.6) Wait(3500) pose()", lambda t, s: poses(t) == ["idle empty -"] and said(t) == []),
    "masked, leaves": (3, "", False, "mask(4) at(2.6) Wait(4500) pose() at(40.0) Wait(4500) pose()", lambda t, s: poses(t) == ["standoff gun aims", "idle empty -"] and HAD(t, "standoff", "gone") and stars(t) == 0),
    "masked, takes it off": (3, "", False, "mask(4) at(2.6) Wait(3500) mask(0) Wait(3500) pose()", lambda t, s: poses(t) == ["idle empty -"] and HAD(t, "standoff", "thanks")),
    "masked, draws": (3, "", False, "mask(4) at(2.6) Wait(3500) gun(true) Wait(2500) pose()", lambda t, s: poses(t)[0].startswith("attack gun") and HAD(t, "brave")),
    "masked, aims": (3, "", False, "mask(4) at(2.6) Wait(3500) gun(true) " + AIM % 500 + "Wait(2000) pose()", lambda t, s: poses(t)[0].startswith("attack gun")),
    "gun out, put away": (3, "", False, "mask(4) at(40.0) gun(true) at(2.6) Wait(2200) gun(false) Wait(4000) pose()", lambda t, s: poses(t) == ["standoff gun aims"]),
    "gun out, kept out": (3, "", False, "mask(4) at(40.0) gun(true) at(2.6) Wait(8000) pose()", lambda t, s: poses(t)[0].startswith("attack gun")),
    "stays": (3, "", False, "mask(4) at(2.6) Wait(13500) pose()", lambda t, s: poses(t) == ["standoff gun aims"] and HAD(t, "standoff", "called") and stars(t) == 1),
    "shot at from nowhere": (3, "", False, "mask(4) at(2.6) Wait(3500) gun(true) exports.pd_robbery:devClaim('shot',3) Wait(2500) pose()", lambda t, s: poses(t)[0].startswith("attack gun")),
}
FOUR = [("robbery %d" % i, i) for i in (1, 2, 3, 4)]
PAIRS = {
    "one masked, one not": (3, "", "mask(4) at(2.6) Wait(4500) pose() at(40.0) Wait(4000) pose()", "at(2.6,1.4) Wait(9500) pose()",
        lambda a, b, s: poses(a) == ["standoff gun aims", "idle empty -"] and stars(b) == 0),
    "both masked, one leaves": (3, "", "mask(4) at(2.6) Wait(4500) at(40.0) Wait(4500) pose()", "Wait(1500) mask(4) at(2.6,1.4) Wait(8000) pose()",
        lambda a, b, s: poses(b)[0] == "standoff gun aims" and s["robber"] == 2),
    "the other one draws": (3, "", "mask(4) at(2.6) Wait(7000) pose()", "at(2.6,1.4) Wait(4000) gun(true) Wait(2500) pose()",
        lambda a, b, s: poses(a)[0].startswith("attack gun")),
    "changes hands": (3, "", "at(2.0) Wait(4500) at(150.0) Wait(6000)", "Wait(1500) mask(4) at(2.6,1.4) Wait(9500) note('mine '..tostring(NetworkHasControlOfEntity(NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net)))) pose()",
        lambda a, b, s: poses(b) == ["standoff gun aims"]),
    "known leaves, the other only masked": (1, "armed", "at(2.6) Wait(3500) pose() at(40.0) Wait(4000)", "mask(4) at(2.6,1.4) Wait(7000) pose()",
        lambda a, b, s: poses(a) == ["standoff gun aims"] and not poses(b)[0].startswith("standoff")),
    "only the robber is known": (1, "unarmed", "at(2.6) Wait(6000)", "at(2.6,1.4) Wait(6000)", lambda a, b, s: stars(a) == 1 and stars(b) == 0),
}
SERVER = """local a,m=exports.pd_robbery:devPost(%d) or {},exports.pd_robbery:devMemory(%d) local n=0 for _ in pairs(m.faces) do n=n+1 end
return json.encode({state=a.state,robber=a.robber or 0,level=m.level,faces=n,alarm=a.alarm or false})"""
ME1 = lambda who: "1" if who == "first" else who


def know(n, who):
    W.live.lua(f"exports.pd_robbery:devKnow({n},{ME1(who)}) return true", target="server")


def play(n, who, act):
    x, y, z, h = W.P[n]["clerk"]
    W.live.lua("RESULT=nil CreateThread(function() RESULT=(function() " + (W.HELP % (n, x, y, z, h, 1500)) + POSE + act + W.END + " end)() end) return true", target=who)
    end = time.time() + 60
    while time.time() < end:
        time.sleep(0.7)
        got = W.live.lua("return RESULT or false", target=who)
        if got: return got
    return "0.0 timeout"


def ready(n, level, rolls):
    rcon(f"pd_robbery_roll {n} clear {rolls}"); rcon(f"pd_robbery_reopen {n}"); rcon(f"pd_robbery_level {n} 0"); rcon(f"pd_robbery_level {n} {level}")


def report(n, name, logs, check):
    s = json.loads(W.live.lua(SERVER % (n, n), target="server"))
    try: ok = check(*logs, s)
    except (IndexError, KeyError) as e: ok = False; print("   ", repr(e))
    print(f"{'  ' if ok else '!!'} {n:>2} {name:<26} {s}\n        " + "\n        ".join(logs), flush=True)
    return not ok


bad = 0
for n in map(int, W.args):
    names = W.ONLY.split(";") if W.ONLY else list(PAIRS if TWO else CASES) + ([] if TWO else ["four robberies"])
    for name in names:
        if name == "four robberies":
            ready(n, 0, "unarmed gives willing")
            for i in (1, 2, 3, 4):
                rcon(f"pd_robbery_reopen {n}")
                bad += report(n, f"robbery {i}", [play(n, W.ME, "mask(0) " + ROB + OFF)], lambda t, s: s["level"] == min(i, 3))
        elif TWO:
            level, rolls, a, b, check = PAIRS[name]
            ready(n, level, rolls)
            if "known" in name: know(n, "first")
            with ThreadPoolExecutor(2) as pool:
                bad += report(n, name, list(pool.map(lambda w: play(n, *w), (("first", a), ("2", b)))), check)
        else:
            level, rolls, known, act, check = CASES[name]
            ready(n, level, rolls)
            if known: know(n, W.ME)
            bad += report(n, name, [play(n, W.ME, act)], check)
print("ALL GOOD" if not bad else f"{bad} WRONG")
