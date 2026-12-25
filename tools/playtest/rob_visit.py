"""A recorded hold-up the way a player does it (ROADMAP.md section 4): teleport outside the shop, walk in with the
pad, aim at the clerk with LT until his hands are up, walk to the bag and press E (the pad's d-pad right), walk
round the counter to each other till and press E there, walk out. OBS records it all, from before the first step
to after the last; the timeline printed at the end gives each moment's second in the video.

    .venv/Scripts/python.exe tools/playtest/rob_visit.py VISIT [--no-record]

VISIT is a name in VISITS below. Each has the post, the start outside, the walk in, where to aim from, and the
walks to the other tills (each walk a list of x,y checkpoints).
"""
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = str(ROOT / ".venv" / "Scripts" / "python.exe")
sys.path[:0] = [str(ROOT / "tools" / "fivem")]
from devexec import devexec  # noqa: E402

VISITS = {
    # Strawberry 24/7: in through the south doors, to the counter, round its north end to the second till.
    "247": {"post": 9, "start": (29.1, -1351.6, 29.5, 0.0), "in": [(29.1, -1348.0), (26.7, -1345.4)],
            "tills": [[(26.0, -1343.3), (25.0, -1343.2), (24.2, -1343.7), (24.3, -1347.3)]],
            "out": [(24.2, -1343.7), (25.0, -1343.2), (26.2, -1343.4), (29.1, -1348.5), (29.1, -1352.0)]},
    # Pillbox Hill Ammu-Nation: the second till, on the side counter 6 m from the clerk's, that no robbery found
    # until 2026-12-11 (Joe: a checkout that couldn't be robbed).
    "guns": {"post": 35, "start": (21.0, -1111.5, 29.8, 340.0), "in": [(21.7, -1107.6)],
             "tills": [[(19.5, -1107.4), (17.6, -1107.3), (17.62, -1108.35)]],
             "out": [(17.6, -1107.3), (19.5, -1107.4), (21.7, -1108.5), (21.0, -1111.5)]},
}

TIMELINE = []
T0 = [0.0]


def mark(what):
    t = time.time() - T0[0]
    TIMELINE.append((round(t, 1), what))
    print(f"{t:6.1f}  {what}", flush=True)


def lua(code, timeout=20.0, quick=False):
    r = devexec(code, timeout=timeout, quick=quick)
    return r.get("values", [None])[0] if r.get("ok") else None


def walk(points, pace="walk"):
    for x, y in points:
        r = subprocess.run([PY, str(ROOT / "tools/fivem/walk.py"), "to", f"{x},{y},0.45", "--pace", pace],
                           capture_output=True, text=True, timeout=90)
        if r.returncode != 0:
            mark(f"walk to {x},{y} failed: {r.stdout[-200:]}")
            return False
    return True


def pad(*steps, background=False):
    cmd = [PY, str(ROOT / "tools/fivem/pad.py"), *steps]
    if background:
        return subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(cmd, capture_output=True, timeout=120)
    return None


FOLLOW = """
local g = GlobalState['pdRob:%d'] if not g or not g.net then return 0 end
local c = NetworkGetEntityFromNetworkId(g.net) if c == 0 then return 0 end
local p = PlayerPedId() local a, b = GetEntityCoords(p), GetEntityCoords(c)
local want = GetHeadingFromVector_2d(b.x - a.x, b.y - a.y)
SetGameplayCamRelativeHeading(((want - GetEntityHeading(p) + 540.0) %% 360.0) - 180.0)
return GetEntitySpeed(c)
"""


def state(post):
    return lua(f"local g = GlobalState['pdRob:{post}'] return g and g.state or 'none'", quick=True) or "none"


# Any post: 2.7 m in front of the clerk (where drive.py's goto stands) is where the player aims from; the walk
# starts as far as 3 m further back on the customer's side as a ray from there is clear (inside the shop).
START = """
local cx, cy, cz, ch = %f, %f, %f, %f
local h = math.rad(ch)
local fx, fy = -math.sin(h), math.cos(h)
local ax, ay = cx + fx * 2.7, cy + fy * 2.7
SetEntityCoords(PlayerPedId(), ax, ay, cz - 1.0, false, false, false, false)
Wait(2500)
for _, d in ipairs({ 3.0, 2.5, 2.0, 1.5 }) do
    local sx, sy = ax + fx * d, ay + fy * d
    local ray = StartExpensiveSynchronousShapeTestLosProbe(ax, ay, cz - 0.3, sx + fx * 0.4, sy + fy * 0.4, cz - 0.3, 1 | 16, PlayerPedId(), 7)
    local _, hit = GetShapeTestResult(ray)
    if hit == 0 then return { ax = ax, ay = ay, sx = sx, sy = sy } end
end
return { ax = ax, ay = ay, sx = ax + fx * 1.0, sy = ay + fy * 1.0 }
"""


def auto_visit(post):
    import math
    f = next(l.split("	") for l in (ROOT / "txData/Qbox_F38BD9.base/resources/[custom]/pd_robbery/data/stores.tsv")
             .read_text(encoding="utf-8").splitlines() if l.startswith(f"post	{post}	"))
    cx, cy, cz, ch = (float(v) for v in f[10:14])
    r = lua(START % (cx, cy, cz, ch), timeout=30)
    start = (r["sx"], r["sy"], cz, (ch + 180.0) % 360.0)
    return {"post": post, "start": start, "in": [(r["ax"], r["ay"])], "out": [(r["sx"], r["sy"])]}


def main():
    name = sys.argv[1]
    record = "--no-record" not in sys.argv
    v = auto_visit(int(name.split(":")[1])) if name.startswith("post:") else VISITS[name]

    post = v["post"]
    subprocess.run([sys.executable, str(ROOT / "tools/robbery/drive.py"), "reopen", str(post)], capture_output=True)
    # A post still robbed from a run before reopens once everybody is 30 m away for 5 s: step away until it has.
    if state(post) != "idle":
        sx0, sy0, sz0, _ = v["start"]
        lua(f"SetEntityCoords(PlayerPedId(), {sx0} + 60.0, {sy0}, {sz0} + 50.0, false, false, false, false) FreezeEntityPosition(PlayerPedId(), true) return true")
        subprocess.run([sys.executable, str(ROOT / "tools/robbery/drive.py"), "reopen", str(post)], capture_output=True)
        until = time.time() + 40
        while state(post) != "idle" and time.time() < until:
            time.sleep(1.0)
        lua("FreezeEntityPosition(PlayerPedId(), false) return true")
        time.sleep(1.0)
    print("visit", json.dumps(v))
    sx, sy, sz, sh = v["start"]
    # Third person, phone away, as a player walks in.
    lua(f"local p = PlayerPedId() SetEntityCoords(p, {sx}, {sy}, {sz} - 1.0, false, false, false, false) SetEntityHeading(p, {sh}) "
        "DestroyMobilePhone() SetFollowPedCamViewMode(1) SetGameplayCamRelativeHeading(0.0) Wait(3000) "
        f"ClearPlayerWantedLevel(PlayerId()) ClearAreaOfCops({sx}, {sy}, {sz}, 150.0, 0) return true", timeout=30)
    subprocess.run([sys.executable, str(ROOT / "tools/robbery/drive.py"), "safe", "+", "wanted", "0", "+", "arm"], capture_output=True)
    # The pistol can be taken away again right after a teleport (a weapon restore landing late): check, arm again.
    for _ in range(5):
        if lua("return GetSelectedPedWeapon(PlayerPedId()) ~= `WEAPON_UNARMED`"):
            break
        time.sleep(1.0)
        subprocess.run([sys.executable, str(ROOT / "tools/robbery/drive.py"), "arm"], capture_output=True)
    for extra in sys.argv[2:]:
        if extra.startswith("--roll="):
            subprocess.run([sys.executable, str(ROOT / "tools/fivem/rcon.py"), f"pd_robbery_roll {post} {extra[7:]}"], capture_output=True)
    if record:
        subprocess.run([PY, str(ROOT / "tools/fivem/record.py"), "start"], capture_output=True)
    T0[0] = time.time()
    mark("recording")
    time.sleep(1.0)
    mark("walk in")
    walk(v["in"])
    # The player turns to the clerk (the camera behind them), as one does before drawing on him.
    lua(f"local p = PlayerPedId() local g = GlobalState['pdRob:{post}'] local c = NetworkGetEntityFromNetworkId(g.net) "
        "local a, b = GetEntityCoords(p), GetEntityCoords(c) SetEntityHeading(p, GetHeadingFromVector_2d(b.x - a.x, b.y - a.y)) "
        "SetGameplayCamRelativeHeading(0.0) SetGameplayCamRelativePitch(0.0, 1.0) return true")
    # The pistol can be put away on the walk in (seen twice on 2026-11-29): out again, as a player draws it.
    if not lua("return GetSelectedPedWeapon(PlayerPedId()) ~= `WEAPON_UNARMED`"):
        mark("pistol put away on the walk: drawn again")
        lua("SetCurrentPedWeapon(PlayerPedId(), `WEAPON_PISTOL`, true) Wait(800) return true")
    mark("at the counter: LT (aim)")
    kill, fired = "--kill" in sys.argv, False
    aim = pad(*(["wait:1"] if kill else ["lt:down", "wait:1500", "right", "wait:38000", "lt:up"]), background=True)   # E once their hands are up; --kill: the gun out, not aimed
    deadline = time.time() + 45
    seen = None
    top = 0.0
    while time.time() < deadline:
        s = state(post)
        if s != seen:
            mark(f"state {s}")
            seen = s
        if s in ("handsup", "flee", "attack", "dead"):
            break
        # --kill: he dies before his scene (the dev hook; a ped in their scene only gives way to weapon damage).
        if kill and s == "wary" and not fired:
            fired = True
            mark("kill (dev hook)")
            for _ in range(5):
                lua(f"local g = GlobalState['pdRob:{post}'] local c = NetworkGetEntityFromNetworkId(g.net) "
                    "if c ~= 0 then SetEntityHealth(c, 0) end return true")
                time.sleep(1.0)
                if state(post) == "dead":
                    break
        # The player keeps the gun on him as he moves (the camera turned to him, as the right stick would).
        speed = lua(FOLLOW % post, quick=True)
        if isinstance(speed, (int, float)) and speed > top + 0.05:
            top = speed
            mark(f"clerk speed {speed:.2f} m/s")
        time.sleep(0.4)
    aim.terminate()
    pad("wait:300")
    time.sleep(1.5)
    bag = lua(f"local z = GetEntityCoords(PlayerPedId()).z local b = GetClosestObjectOfType({v['in'][-1][0]}, {v['in'][-1][1]}, z, 8.0, joaat('p_poly_bag_01_s'), false, false, false) "
              "if b == 0 then return false end local c = GetEntityCoords(b) return { c.x, c.y }")
    if bag:
        bag = [bag[k] for k in sorted(bag, key=int)] if isinstance(bag, dict) else bag
        # The player looks over at it first (the camera turned to it, as the right stick would).
        lua(f"local p = PlayerPedId() local a = GetEntityCoords(p) "
            f"SetGameplayCamRelativeHeading(((GetHeadingFromVector_2d({bag[0]} - a.x, {bag[1]} - a.y) - GetEntityHeading(p) + 540.0) % 360.0) - 180.0) "
            "SetGameplayCamRelativePitch(-25.0, 1.0) return true")
        mark("look at the bag")
        time.sleep(2.5)
        mark(f"walk to the bag {bag[0]:.2f},{bag[1]:.2f}")
        walk([(bag[0], bag[1])])
        mark("E (take)")
        pad("right:300", "wait:1500")
    if kill:
        # Their till by hand, now that he can't: to the spot their prompt is at, E.
        spot = lua("local s = exports.pd_robbery:devTillSpot() return s and { s.x, s.y } or false")
        if spot:
            spot = [spot[k] for k in sorted(spot, key=int)] if isinstance(spot, dict) else spot
            mark(f"walk to the till {spot[0]:.2f},{spot[1]:.2f}")
            walk([(spot[0], spot[1])])
            mark("E at the till")
            pad("right:300")
            time.sleep(8.0)
    for i, path in enumerate(v.get("tills", []), start=1):
        mark(f"walk to till {i}")
        walk(path)
        cash = lua("return exports.qbx_core:GetPlayerData().money.cash")
        mark(f"E at till {i} (cash {cash})")
        pad("right:300")
        # Without OBS: screenshots through the grab (they lag up to a second: the times are when they were asked for).
        for gap in (1.5, 2.5, 3.0) if not record else ():     # at 1.5, 4 and 7 s
            time.sleep(gap)
            shot = subprocess.run([sys.executable, str(ROOT / "tools/fivem/screenshot.py")], capture_output=True, text=True)
            mark(f"screenshot {shot.stdout.strip().splitlines()[-1] if shot.stdout.strip() else shot.stderr[-200:]}")
        if record:
            time.sleep(8.0)
        else:
            time.sleep(1.0)
        g = lua(f"local g = GlobalState['pdRob:{post}'] return {{ tills = g and g.tills, cash = exports.qbx_core:GetPlayerData().money.cash }}")
        mark(f"after till {i}: {json.dumps(g)}")
    mark("walk out")
    walk(v["out"])
    time.sleep(2.0)
    mark("end")
    if record:
        r = subprocess.run([PY, str(ROOT / "tools/fivem/record.py"), "stop"], capture_output=True, text=True)
        print(r.stdout.strip().splitlines()[-1] if r.stdout.strip() else r.stderr[-300:])
    print(json.dumps(TIMELINE))


if __name__ == "__main__":
    main()
