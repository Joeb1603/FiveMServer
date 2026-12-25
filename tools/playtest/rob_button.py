"""The silent alarm in a hold-up (pd_robbery/server/alarm.lua): once the till is done and nobody aims at him for 2 s he
reaches for it; aim again within 1.5 s and he stops, for good. Aiming is the dev hook's; the rest is as played.
rob_button.py [--as 2] [--only "NAME;NAME"] POST...      about 25 s a case; two players at two shops at once: two runs
rob_button.py --look [--as 2] POST...                    masked, then a gun: his hand's clip as this player sees it, and a screenshot of it"""
import sys, threading, time, subprocess
argv = sys.argv[1:]
LOOK = "--look" in argv
sys.argv = [sys.argv[0]] + [a for a in argv if a != "--look"]
import rob_walkin as W
from rcon import rcon

# Shouts and aims until the till is done, then the case's own part.
ROB = ("at(2.6) Wait(1200) gun(true) Wait(700) exports.pd_robbery:devClaim('aim',0) local t=GetGameTimer() local g repeat exports.pd_robbery:devAim(700) exports.pd_robbery:devClaim('shout',1.1) Wait(420) "
       "g=GlobalState['pdRob:'..N] until g.state~='emptying' and g.state~='wary' and g.state~='idle' or GetGameTimer()-t>17000 note(g.state) ")
REACHED = "local t=GetGameTimer() while not GlobalState['pdRob:'..N].reach and GetGameTimer()-t<6000 do Wait(0) end "
CLIP = "local c=NetworkGetEntityFromNetworkId(GlobalState['pdRob:'..N].net) local A,B='mp_am_hold_up','purchase_cigarette_shopkeeper' note('clip '..(IsEntityPlayingAnim(c,A,B,3) and string.format('%.2f',GetEntityAnimCurrentTime(c,A,B)) or 'none')) "
# name -> his roll, the rest of the script, how often he reaches, the reason the police have in the end
CASES = {
    "nobody covers him": ("unarmed", REACHED + "Wait(900) " + CLIP + "Wait(2600)", 1, "button"),
    "aimed at in time": ("unarmed", REACHED + "Wait(1100) exports.pd_robbery:devAim(600) Wait(1100) " + CLIP + "Wait(5000)", 1, None),
    "covered all along": ("unarmed", "exports.pd_robbery:devAim(6000) Wait(5800)", 0, None),
    "he has a gun": ("armed", "Wait(3500)", 0, "fight"),
}


def run(n, name):
    rolls, act, reaches, reason = CASES[name]
    rcon(f"pd_robbery_roll {n} clear"); rcon(f"pd_robbery_roll {n} {rolls} gives"); rcon(f"pd_robbery_reopen {n}")
    x, y, z, h = W.P[n]["clerk"]
    got = W.live.lua(W.HELP % (n, x, y, z, h, 1500) + ROB + act + W.END, target=W.ME)
    s = W.live.lua(f"local a=exports.pd_robbery:devPost({n}) return a and {{alarm=a.alarm or 'none',state=a.state}} or {{}}", target="server") or {}
    log = got.split(" | ")
    n_reach = len([e for e in log if e.endswith(" reach")])
    ok = n_reach == reaches and s.get("alarm") == (reason or "none")
    clip = [e.split("clip ")[1] for e in log if " clip " in e]
    if name == "nobody covers him": ok = ok and clip and clip[0] != "none"
    if name == "aimed at in time": ok = ok and clip == ["none"]
    print(f"{'  ' if ok else '!!'} {n:>2} {name:<18} {s}  " + " | ".join(e for e in log if '"' not in e), flush=True)
    return ok


def look(n):
    rcon(f"pd_robbery_reopen {n}")
    x, y, z, h = W.P[n]["clerk"]
    act = "at(2.6) SetGameplayCamRelativeHeading(25.0) SetGameplayCamRelativePitch(-8.0,1.0) " + ("" if W.kind(n) in W.NO_MASKS else "mask(4) ") + "Wait(2500) gun(true) " + REACHED.replace("6000", "7500") + "".join(f"Wait(300) {CLIP}" .replace("local c", f"local c{i}").replace("(c,", f"(c{i},").replace("local A,B", f"local A,B") for i in range(5)) + "Wait(700)"
    out = {}
    t = threading.Thread(target=lambda: out.update(got=W.live.lua(W.HELP % (n, x, y, z, h, 1500) + act + W.END, target=W.ME)))
    t.start()
    shot, t0 = None, time.time()
    while t.is_alive() and time.time() - t0 < 25:
        g = W.live.lua(f"return GlobalState['pdRob:{n}'].reach and 'yes' or 'no'", target="server")
        if g == "yes":
            time.sleep(0.5)
            shot = subprocess.run([sys.executable, str(W.ROOT / "tools/fivem/screenshot.py")] + (["--target", W.ME] if W.ME != "first" else []), capture_output=True, text=True).stdout.strip()
            break
        time.sleep(0.05)
    t.join()
    print(f"   {n:>2} {W.kind(n):<7} " + " | ".join(e for e in out.get("got", "").split(" | ") if '"' not in e), "\n      ", shot, flush=True)


bad = 0
for n in map(int, W.args):
    if LOOK: look(n); continue
    for name in (W.ONLY.split(";") if W.ONLY else CASES): bad += not run(n, name)
if not LOOK: print("ALL GOOD" if not bad else f"{bad} WRONG")
