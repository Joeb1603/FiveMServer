"""Hands up, E to rob, and ordering the clerk about (pd_robbery/server/orders.lua, client/orders.lua).
rob_orders.py [--as 2] [--only "NAME;NAME"] POST...     one player, about 20 s a case (two shops at once: two runs)
rob_orders.py --two [--only "NAME;NAME"] POST           players 1 and 2 in the same shop
Aiming and the keys are the dev hooks'; `!!` marks what isn't as expected. The log: every line the clerk says, state
changes, `pose` (hands, walk, kneel, rise, else) with the distance to the spot out in the open, and the stars."""
import json, sys
from concurrent.futures import ThreadPoolExecutor
TWO = "--two" in sys.argv
sys.argv = [a for a in sys.argv if a != "--two"]
import rob_walkin as W
from rcon import rcon

SPOTS = json.loads((W.ROOT / "tools/robbery/open.json").read_text())
AIM = "exports.pd_robbery:devAim(%d,true) "
POSE = """local OPEN=%s local function pose() local g=GlobalState['pdRob:'..N] local c=g.net and NetworkDoesNetworkIdExist(g.net) and NetworkGetEntityFromNetworkId(g.net) or 0
local function a(x) return IsEntityPlayingAnim(c,'random@arrests',x,3) end
local s=a('kneeling_arrest_idle') and 'kneel' or a('kneeling_arrest_get_up') and 'rise' or a('idle_2_hands_up') and 'sinking' or IsEntityPlayingAnim(c,'missminuteman_1ig_2','handsup_base',3) and 'walk'
 or (g.state=='flee' or g.state=='attack') and 'off' or IsPedRunning(c) and 'runs' or GetScriptTaskStatus(c,`SCRIPT_TASK_HANDS_UP`)==1 and 'hands' or 'else'
note(('pose %%s %%.1f %%s'):format(s,OPEN and #(GetEntityCoords(c).xy-OPEN.xy) or -1,g.state)) end
local function order(k) exports.pd_robbery:devClaim('order',k) end """
DRAW = "at(2.6) Wait(1200) gun(true) Wait(900) "
DONE = W.ROB
KEEP = "exports.pd_robbery:devAim(%d,true) Wait(300) "
SENT = DONE + KEEP % 14000 + "order(1) Wait(800) pose() Wait(7500) pose() "
# name -> his roll, the script, check(log, server)
CASES = {
    "aims by accident": ("unarmed", DRAW + AIM % 1500 + "Wait(1300) pose() Wait(2200) pose() gun(false) Wait(2500) pose() at(40.0) Wait(2500)",
        lambda t, s: poses(t) == ["hands held", "else wary", "else idle"] and stars(t) == 0 and not s["alarm"] and not s["rob"] and not s["reopen"]),
    "aims for 5 s, leaves": ("unarmed", DRAW + AIM % 5500 + "Wait(5300) pose() at(40.0) Wait(3000)",
        lambda t, s: poses(t) == ["hands held"] and stars(t) >= 1 and s["alarm"] == "left"),
    "aims for 5 s, looks away": ("unarmed", DRAW + AIM % 5000 + "Wait(9800)",
        lambda t, s: s["alarm"] == "button" and s["state"] == "held" and reaches(t) == 1),
    "the same, he has a gun": ("armed", DRAW + AIM % 5000 + "Wait(7500)", lambda t, s: s["state"] == "attack" and s["alarm"] == "fight"),
    "E without aiming": ("unarmed", DRAW + "exports.pd_robbery:devClaim('rob') Wait(600) order(1) Wait(400) order(2) Wait(800) pose()",
        lambda t, s: s["state"] == "wary" and not s["rob"]),
    "E a while after aiming": ("unarmed", DRAW + AIM % 600 + "Wait(3300) exports.pd_robbery:devClaim('rob') Wait(700)",
        lambda t, s: s["state"] == "wary" and not s["rob"]),
    "a shot while held": ("unarmed", DRAW + AIM % 4000 + "Wait(900) exports.pd_robbery:devClaim('shot',1) Wait(1500) pose() exports.pd_robbery:devClaim('rob') Wait(1500)",
        lambda t, s: poses(t) == ["hands held"] and s["state"] == "emptying" and not s["alarm"] and said(t) == ["scared", "held", "begging", "begin"]),
    "out, then looks away": ("unarmed", SENT + "exports.pd_robbery:devAim(1) Wait(4600) pose()",
        lambda t, s: poses(t)[:2] == ["walk handsup", "hands handsup"] and dist(t)[1] < 1.0 and s["state"] == "flee" and reaches(t) == 0),
    "down, up, down, looks away": ("unarmed", DONE + KEEP % 13000 + "order(2) Wait(4200) pose() order(2) Wait(3600) pose() order(2) Wait(4000) pose() Wait(1500) pose() Wait(12500) pose()",
        lambda t, s: poses(t) == ["kneel handsup", "hands handsup", "kneel handsup", "kneel handsup", "off flee"] and s["state"] == "flee"),
    "out and down, then up": ("unarmed", SENT + "order(2) Wait(4200) pose() order(2) Wait(3800) pose()",
        lambda t, s: poses(t)[1:] == ["hands handsup", "kneel handsup", "hands handsup"] and max(dist(t)[1:]) < 1.3),
    "spams both keys": ("unarmed", DONE + KEEP % 15000 + "for i=1,6 do order(2) Wait(150) order(1) Wait(600) end Wait(5500) pose()",
        lambda t, s: s["state"] == "handsup" and poses(t)[0] in ("hands handsup", "kneel handsup")),
    "down while walking out": ("unarmed", DONE + KEEP % 14000 + "order(1) Wait(1500) order(2) Wait(4500) pose() order(2) Wait(8000) pose()",
        lambda t, s: poses(t) == ["kneel handsup", "hands handsup"] and dist(t)[1] < 1.0),
    "he has a gun, walking out": ("armed", DONE + KEEP % 2600 + "order(1) Wait(700) pose() Wait(4500) pose()",
        lambda t, s: poses(t) == ["walk handsup", "off attack"]),
    "killed on the knees": ("unarmed", DONE + KEEP % 9000 + "order(2) Wait(4000) local c=NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net) SetEntityHealth(c,0) Wait(2500)",
        lambda t, s: s["state"] == "dead"),
    "he has a gun, on the knees": ("armed", DONE + KEEP % 5500 + "order(2) Wait(5000) pose() Wait(4000) pose() Wait(6500)",
        lambda t, s: poses(t) == ["kneel handsup", "kneel handsup"] and s["state"] == "attack"),
}
COVER = DRAW + "for i=1,%d do exports.pd_robbery:devAim(1200,true) Wait(1000) end "
PAIRS = {
    "one covers, one says rob": ("unarmed", DRAW + AIM % 6000 + "Wait(5000)", "at(2.6,1.4) Wait(1200) gun(true) Wait(2600) exports.pd_robbery:devClaim('rob') Wait(500) pose() " + "exports.pd_robbery:devClaim('aim',0) Wait(2000)",
        lambda a, b, s: poses(b) == ["hands held"] and s["state"] == "emptying"),
    "an accident, a friend with a gun": ("unarmed", DRAW + AIM % 1500 + "Wait(4500) gun(false) Wait(1000) at(40.0) Wait(2500)", "at(2.6,1.4) Wait(1200) gun(true) Wait(3000) gun(false) Wait(4500) at(40.0) Wait(2000)",
        lambda a, b, s: stars(a) == 0 and stars(b) == 0 and not s["rob"]),
    "one lets go, the other goes on": ("unarmed", DRAW + AIM % 1000 + "Wait(1100) gun(false) Wait(500) at(40.0) Wait(6500)", "at(2.6,1.4) Wait(1200) gun(true) Wait(1300) exports.pd_robbery:devAim(9000,true) Wait(7500)",
        lambda a, b, s: stars(a) == 0 and stars(b) == 0 and s["state"] == "held" and s["rob"] and not s["alarm"]),
    "different orders": ("unarmed", DONE + KEEP % 12000 + "order(1) Wait(1400) Wait(8000) pose()", "at(2.6,1.4) Wait(1500) gun(true) repeat Wait(100) until GlobalState['pdRob:'..N].out exports.pd_robbery:devAim(9000,true) Wait(1500) order(2) Wait(4500) pose()",
        lambda a, b, s: poses(b) == ["kneel handsup"] and poses(a) == ["kneel handsup"]),
    "changes hands on the knees": ("unarmed", DONE + KEEP % 6000 + "order(2) Wait(4200) pose() note('mine '..tostring(NetworkHasControlOfEntity(NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net)))) at(150.0) Wait(6000)",
        "at(2.6,1.4) Wait(1500) gun(true) repeat Wait(100) until GlobalState['pdRob:'..N].down exports.pd_robbery:devAim(20000,true) Wait(8000) note('mine '..tostring(NetworkHasControlOfEntity(NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net)))) pose() order(2) Wait(4000) pose()",
        lambda a, b, s: "mine 1" in b.replace("true", "1") and poses(b) == ["kneel handsup", "hands handsup"]),
    "changes hands walking out": ("unarmed", DONE + KEEP % 3000 + "order(1) Wait(900) pose() at(150.0) Wait(6000)",
        "at(2.6,1.4) Wait(1500) gun(true) repeat Wait(100) until GlobalState['pdRob:'..N].out exports.pd_robbery:devAim(20000,true) Wait(9500) pose()",
        lambda a, b, s: poses(b) == ["hands handsup"] and dist(b)[0] < 1.0),
}
events = lambda t: [e.split(" ", 1)[1] for e in t.split(" | ") if " " in e]
said = lambda t: [e.rstrip("*") for e in events(t) if '"' not in e and e.split()[0] not in ("pose", "stars", "reach", "mine", "handsup", "clip")]
poses = lambda t: [f"{e.split()[1]} {e.split()[3]}" for e in events(t) if e.startswith("pose ")]
dist = lambda t: [float(e.split()[2]) for e in events(t) if e.startswith("pose ")]
stars = lambda t: max([int(e.split()[1]) for e in events(t) if e.startswith("stars ")] or [0])
reaches = lambda t: len([e for e in events(t) if e == "reach"])
SERVER = "local a=exports.pd_robbery:devPost(%d) or {} return json.encode({alarm=a.alarm or false,state=a.state,rob=a.cash~=nil,reopen=a.reopenIn or false})"


def play(n, who, act):
    x, y, z, h = W.P[n]["clerk"]
    spot = SPOTS.get(str(n))
    pose = POSE % (f"vec3({spot[0]},{spot[1]},{spot[2]})" if spot else "nil")
    # longer than the bridge waits for (30 s): a thread leaves the log in a global
    code = (W.HELP % (n, x, y, z, h, 1500)) + pose + act + W.END
    W.live.lua("RESULT=nil CreateThread(function() RESULT=(function() " + code + " end)() end) return true", target=who)
    import time
    end = time.time() + 75
    while time.time() < end:
        time.sleep(0.7)
        got = W.live.lua("return RESULT or false", target=who)
        if got: return got
    return "0.0 timeout"


def run(n, name, two):
    rolls, *acts, check = (PAIRS if two else CASES)[name]
    rcon(f"pd_robbery_roll {n} clear"); rcon(f"pd_robbery_roll {n} {rolls} gives"); rcon(f"pd_robbery_reopen {n}")
    with ThreadPoolExecutor(2) as pool:
        logs = list(pool.map(lambda w: play(n, *w), zip(("first", "2") if two else (W.ME,), acts)))
    s = json.loads(W.live.lua(SERVER % n, target="server"))
    try: ok = check(*logs, s)
    except (IndexError, KeyError) as e: ok = False; print("   ", repr(e))
    print(f"{'  ' if ok else '!!'} {n:>2} {name:<28} {s}\n        " + "\n        ".join(" | ".join(e for e in t.split(" | ") if '"' not in e) for t in logs), flush=True)
    return ok


bad = 0
for n in map(int, W.args):
    for name in (W.ONLY.split(";") if W.ONLY else (PAIRS if TWO else CASES)):
        if SPOTS.get(str(n)) or "out" not in name: bad += not run(n, name, TWO)
print("ALL GOOD" if not bad else f"{bad} WRONG")
