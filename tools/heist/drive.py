"""Drive pd_mission from the terminal (needs the server and one game client; see tools/fivem/README.md).

    python tools/heist/drive.py sweep [ROOT...]   start each mission (all 33 without arguments) for the first player,
                                                  step through every rule with the dev skip, and report: did it pass,
                                                  how many peds / vehicles / objects were made, what the server
                                                  logged as not built or not made, script errors. Writes sweep.md.

    python tools/heist/drive.py status [ID...]    the run as the server and each player's game see it (players 1 and 2
                                                  without arguments): rules, HUD text, place, seat, minigames, wanted.

    python tools/heist/drive.py botrun [ROOT...|fleeca] [--repeat N] [--difficulty D] [--minutes M] [--auto]
                                                  bots alone in every role, the first player watching, N runs of each
                                                  mission (the three Fleeca ones and 3 by default): passed or not, how
                                                  long, bot deaths, the longest a bot stood still. Writes botrun.md
                                                  (botrun_auto.md with --auto: simulated where it can be).

The sweep checks that every mission's data loads and runs through the engine without errors. It does not play
anything: a rule the engine can't finish by itself shows in the "not built" column, not as a failure.
"""
import json
import re
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "tools" / "fivem"))

from devexec import devexec  # noqa: E402

LOG = ROOT / "txData" / "default" / "logs" / "fxserver.log"

START = """
local src = tonumber(GetPlayers()[1])
if exports.pd_mission:inMission(src) then exports.pd_mission:devEnd(src) Wait(1500) end
local id, why = exports.pd_mission:start(%r, { src }, { difficulty = 'easy' })
if not id then return { error = why } end
Wait(5000)
local made = exports.pd_mission:devState(src)
local counts = {}
for kind, list in pairs(made.net) do local n = 0 for _ in pairs(list) do n = n + 1 end counts[kind] = n end
local steps = 0
while steps < 40 do
    local st = exports.pd_mission:devState(src)
    if not st or st.phase ~= 'running' then break end
    exports.pd_mission:devSkip(src)
    steps = steps + 1
    Wait(350)
end
local st = exports.pd_mission:devState(src)
local phase, reason = st and st.phase or 'gone', st and st.reason
exports.pd_mission:devEnd(src)
return { phase = phase, reason = reason, steps = steps, counts = counts }
"""


def log_size() -> int:
    return LOG.stat().st_size


def log_since(offset: int) -> str:
    with LOG.open("rb") as f:
        f.seek(offset)
        return f.read().decode("utf-8", "replace")


def sweep(roots) -> None:
    names = {}
    data = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_mission" / "data" / "missions"
    for path in sorted(data.glob("*.json")):
        m = json.loads(path.read_text(encoding="utf-8"))
        names[m["root"]] = m
    roots = roots or sorted(names, key=lambda r: names[r]["name"])
    rows = []
    for root in roots:
        m = names[root]
        offset = log_size()
        result = devexec(START % root, "server", 60.0)
        time.sleep(1.5)
        text = log_since(offset)
        value = (result.get("values") or [{}])[0] if result.get("ok") else {"error": result.get("error", "?")[:120]}
        not_built = sorted(set(re.findall(r"rule type (\S+ on \S+) is not built", text)))
        not_made = len(re.findall(r"could not make", text))
        errors = len(re.findall(r"SCRIPT ERROR|tick error", text))
        counts = value.get("counts") or {}
        row = {"name": m["name"], "root": root, "phase": value.get("phase") or "error: " + str(value.get("error")),
               "steps": value.get("steps"), "made": f"{counts.get('peds', 0)}/{len(m['peds'])} peds, "
               f"{counts.get('vehicles', 0)}/{len(m['vehicles'])} vehicles, {counts.get('objects', 0)}/{len(m['objects'])} objects",
               "notBuilt": ", ".join(not_built) or "-", "notMade": not_made, "errors": errors}
        rows.append(row)
        print(f"{row['name']:28} {row['phase']:8} steps {row['steps']}  {row['made']}  not made {not_made}  errors {errors}  {row['notBuilt']}")
    out = ["# Sweep: every mission started and stepped through (python tools/heist/drive.py sweep)", "",
           "One player, Easy, each rule passed with the dev skip. \"Made at the start\" counts what the first rule spawns of",
           "the mission's totals (the rest spawns on later rules).", "",
           "| Mission | Root | Result | Steps | Made at the start | Could not make | Script errors | Rule types met that are not built |",
           "|---|---|---|---|---|---|---|---|"]
    for r in rows:
        out.append(f"| {r['name']} | `{r['root']}` | {r['phase']} | {r['steps']} | {r['made']} | {r['notMade']} | {r['errors']} | {r['notBuilt']} |")
    (HERE / "sweep.md").write_bytes(("\n".join(out) + "\n").encode("utf-8"))
    bad = [r for r in rows if r["phase"] != "passed" or r["errors"] or r["notMade"]]
    print(f"\n{len(rows)} missions, {len(rows) - len(bad)} clean; wrote tools/heist/sweep.md")


STATUS_SERVER = """
local src = tonumber(GetPlayers()[1])
local a = src and exports.pd_mission:devState(src)
if not a then return 'no run' end
return { phase = a.phase, rules = a.rules, hack = a.hack, hackLast = a.hackLast, working = a.working, lifted = a.lifted, aggro = a.aggro }
"""
STATUS_CLIENT = """
local d = exports.pd_mission:devState()
local ped = PlayerPedId()
local veh = GetVehiclePedIsIn(ped, false)
local seat
if veh ~= 0 then for s = -1, 3 do if GetPedInVehicleSeat(veh, s) == ped then seat = s end end end
local p = GetEntityCoords(ped)
return { hud = d.hud, phase = d.state and d.state.phase, rule = d.state and d.state.rule, team = d.state and d.state.team,
         pos = ('%.1f, %.1f, %.1f'):format(p.x, p.y, p.z), seat = seat, health = GetEntityHealth(ped),
         talk = exports.pd_mission:devDialogue().current, fade = IsScreenFadedIn() and 'in' or 'out',
         hack = exports.pd_mission:devHack().playing, drill = exports.pd_mission:devDrill().stage,
         mocap = exports.pd_mission:devMocap().state, wanted = GetPlayerWantedLevel(PlayerId()) }
"""


def status(targets) -> None:
    """The run as the server and each player's game see it: rules, HUD text, place, seat, minigames, wanted."""
    out = {"server": (devexec(STATUS_SERVER, "server", 20.0).get("values") or [None])[0]}
    for t in targets or ["1", "2"]:
        r = devexec(STATUS_CLIENT, t, 20.0)
        out["player " + t] = (r.get("values") or [None])[0] if r.get("ok") else r.get("error")
    print(json.dumps(out, indent=1, default=str))


FLEECA = ["hK5OgJk1BkinXGGXghhTMg", "V7yEdnL6TEyU3i-U1Rv_pQ", "33TxqLipLUintwlU_YDzMg"]   # Scope Out, Kuruma, finale

WATCH = """
local src = tonumber(GetPlayers()[1])
if exports.pd_mission:inMission(src) then exports.pd_mission:devEnd(src) Wait(3000) end
local id, why = exports.pd_mission:devWatch(src, %r, %r, %s)
return { id = id, why = why }
"""
RUN = "return { run = exports.pd_mission:devRun(%d) }"
JOURNAL = "return exports.pd_mission:devJournal(%d)"
STILL_M = 20.0         # a bot that stays within this (going round in circles counts) ...
STUCK_S = 60.0         # ... for this long, outside work it stands still for, counts as stuck
STILL_ACTS = {"work", "hold", "idle", "hack", "photo", "mask", "crowd"}
SNAP_S = 120.0         # a bot still this long: its state in the watcher's game is printed once
SNAP = """
local all = exports.pd_mission:devBots()
local b = all[%s] or all[tostring(%s)]
if not b then local ks = {} for k in pairs(all) do ks[#ks + 1] = tostring(k) end return { keys = ks } end
local it = b.intent or {}
local v = it.veh and NetworkDoesNetworkIdExist(it.veh) and NetworkGetEntityFromNetworkId(it.veh) or 0
b.pos, b.intent = tostring(b.pos), json.encode(it)
if v ~= 0 then
    b.veh = { pos = tostring(GetEntityCoords(v)), driver = GetPedInVehicleSeat(v, -1), front = GetPedInVehicleSeat(v, 0),
              lock = GetVehicleDoorLockStatus(v), owned = NetworkHasControlOfEntity(v), frozen = IsEntityPositionFrozen(v),
              free = IsVehicleSeatFree(v, -1), heading = GetEntityHeading(v), speed = GetEntitySpeed(v) }
    -- what is in front of it (4 m out) and the vehicles round it
    local c, f = GetEntityCoords(v), GetEntityForwardVector(v)
    local h = StartShapeTestCapsule(c.x, c.y, c.z, c.x + f.x * 5.0, c.y + f.y * 5.0, c.z, 1.2, 4294967295, v, 7)
    local st, hit, at, _, ent = GetShapeTestResult(h)
    while st == 1 do Wait(0) st, hit, at, _, ent = GetShapeTestResult(h) end
    local real = ent ~= 0 and DoesEntityExist(ent) and GetEntityType(ent) ~= 0    -- (else a building: no model to ask)
    b.veh.ahead = hit == 1 and ('%%s type %%d at %%.1f m'):format(real and GetEntityModel(ent) or 'world', real and GetEntityType(ent) or 0, #(at - c)) or 'clear'
    local near = {}
    for _, o in ipairs(GetGamePool('CVehicle')) do
        local dd = #(GetEntityCoords(o) - c)
        if o ~= v and dd < 12.0 then near[#near + 1] = ('%%d %%.1f m'):format(GetEntityModel(o), dd) end
    end
    b.veh.near = table.concat(near, ', ')
end
return b
"""


def client_up() -> bool:
    """Is the watcher's game on the server?"""
    r = devexec("return #GetPlayers()", "server", 15.0)
    return bool(r.get("ok")) and ((r.get("values") or [0])[0] or 0) > 0


def relaunch_client() -> bool:
    """The watcher's game is gone (FiveM's own crash, "productId != ProductID::INVALID", seen after 2-7 hours open):
    whatever is left of it closed (tools/fivem/stopgame.py), the game launched again and waited for, 5 minutes at most.
    False if it doesn't come back, or a game process is stuck (then nothing more is launched)."""
    out = subprocess.run([sys.executable, str(ROOT / "tools/fivem/stopgame.py"), "--keep-server"],
                         capture_output=True, text=True, timeout=240)
    if '"stuck": 0' not in out.stdout:
        print(f"  a game process is stuck, not relaunching: {out.stdout.strip()[-300:]}", flush=True)
        return False
    # (through the desktop's own explorer, so the game isn't a child of this script: found 2026-11-26, a game this
    # script launched died with it when the background task running the batch was stopped)
    subprocess.run(["explorer.exe", "fivem://connect/localhost:30120"], check=False)
    t = time.monotonic()
    while time.monotonic() - t < 300:
        time.sleep(10)
        if devexec("return GetEntityCoords(PlayerPedId()) ~= nil", "first", 15.0).get("ok"):
            time.sleep(15)                              # (its character spawned and the world loaded)
            return True
    return False


def botrun(args) -> None:
    """Bots alone on each mission, the first player watching (client/watch.lua), N times; writes botrun.md."""
    repeat, difficulty, limit, auto = 3, "normal", 30.0, False
    roots = []
    it = iter(args)
    for a in it:
        if a == "--repeat":
            repeat = int(next(it))
        elif a == "--difficulty":
            difficulty = next(it)
        elif a == "--auto":
            auto = True
        elif a == "--minutes":
            limit = float(next(it))
        elif a == "fleeca":
            roots += FLEECA
        else:
            roots.append(a)
    roots = roots or FLEECA
    data = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_mission" / "data" / "missions"
    names = {r: json.loads((data / f"{r}.json").read_text(encoding="utf-8"))["name"] for r in roots}
    rows = []
    for root in roots:
        n, retried = 1, False
        while n <= repeat:
            offset = log_size()
            started = devexec(WATCH % (root, difficulty, "true" if auto else "false"), "server", 30.0)
            v = (started.get("values") or [{}])[0] if started.get("ok") else {}
            v = v if isinstance(v, dict) else {}     # (a refusal comes back as an empty list: inside a property, say)
            sid = v.get("id")
            if not sid:
                # (the watcher's game gone: launched again and the run tried again, once)
                if not retried and not client_up():
                    print(f"{names[root]} #{n}: no watcher, relaunching the game", flush=True)
                    if relaunch_client():
                        retried = True
                        continue
                print(f"{names[root]} #{n}: could not start: {v.get('why') or started.get('error')}")
                rows.append({"name": names[root], "n": n, "result": "not started", "ms": 0, "detail": str(v.get("why"))})
                n, retried = n + 1, False
                continue
            t0 = time.monotonic()
            seen, stuck, last_rules, result = {}, {}, {}, None
            while True:
                time.sleep(5)
                r = devexec(RUN % sid, "server", 20.0)
                run = ((r.get("values") or [{}])[0] or {}).get("run") if r.get("ok") else None
                elapsed = time.monotonic() - t0
                if not run:
                    break                                   # closed: the journal says how
                last_rules = run.get("rules") or {}
                for bid, b in (run.get("bots") or {}).items():
                    pos, act = b.get("pos"), ((b.get("intent") or {}).get("act") or "?")
                    if isinstance(pos, dict):                   # (a Lua list can come back as {"1": x, ...})
                        pos = [pos[k] for k in sorted(pos, key=int)]
                    if not pos or b.get("dead"):
                        seen.pop(bid, None)
                        continue
                    at = seen.get(bid)
                    if not at or sum((pos[k] - at["pos"][k]) ** 2 for k in range(3)) ** 0.5 > STILL_M or act != at["act"]:
                        seen[bid] = {"pos": pos, "since": elapsed, "act": act}
                    elif act not in STILL_ACTS and elapsed - at["since"] > stuck.get(bid, {}).get("s", 0):
                        stuck[bid] = {"s": round(elapsed - at["since"]), "act": act, "pos": pos, "rules": dict(last_rules),
                                      "name": b.get("name"), "held": run.get("held")}
                        # (once a bot has been still SNAP_S: what the watcher's game has of it, for the trace)
                        if elapsed - at["since"] > SNAP_S and not at.get("snapped"):
                            at["snapped"] = True
                            pid = (devexec("return GetPlayers()[1]", "server", 10.0).get("values") or ["1"])[0]
                            key = bid if re.fullmatch(r"-?\d+", str(bid)) else json.dumps(str(bid))
                            snap = devexec(SNAP % (key, key), str(pid), 20.0)
                            print(f"  {b.get('name')} still {round(elapsed - at['since'])} s on {act}: "
                                  f"{json.dumps((snap.get('values') or [None])[0], sort_keys=True)}", flush=True)
                            shot = subprocess.run([sys.executable, str(ROOT / "tools/fivem/screenshot.py")],
                                                  capture_output=True, text=True, timeout=60)
                            print(f"  screenshot: {shot.stdout.strip().splitlines()[-1:] or shot.stderr.strip()[-200:]}", flush=True)
                if elapsed > limit * 60:
                    devexec("exports.pd_mission:devEnd(tonumber(GetPlayers()[1])) return true", "server", 20.0)
                    result = "timeout"
                    time.sleep(3)
                    break
            j = devexec(JOURNAL % sid, "server", 20.0)
            journal = (j.get("values") or [None])[0] if j.get("ok") else None
            done = (journal or {}).get("done") or {}
            result = result or done.get("phase") or "?"
            # The watcher's game crashed mid-run (the run closes as dropped): launched again and this run again, once.
            if result in ("dropped", "?") and not retried and not client_up():
                print(f"{names[root]} #{n}: dropped, the watcher's game is gone: relaunching it", flush=True)
                if relaunch_client():
                    retried = True
                    continue
            text = log_since(offset)
            errors = len(re.findall(r"SCRIPT ERROR|bots error|tick error", text))
            deaths = len(re.findall(r"bot -?\d+ .*(died|killed)|was killed by", text))
            worst = max(stuck.values(), key=lambda x: x["s"]) if stuck else None
            detail = []
            if done.get("reason"):
                detail.append(f"reason: {done['reason']}")
            if result != "passed":
                detail.append("rules at the end: " + json.dumps(last_rules, sort_keys=True))
            if worst and worst["s"] >= STUCK_S:
                detail.append(f"stuck {worst['s']} s: {worst['name']} ({worst['act']}) at {worst['pos']}, rules {json.dumps(worst['rules'], sort_keys=True)}"
                              + (f", held {json.dumps(worst['held'])}" if worst.get("held") else ""))
            row = {"name": names[root], "n": n, "result": result, "ms": done.get("ms") or 0, "deaths": deaths,
                   "errors": errors, "stuck": worst["s"] if worst else 0, "detail": "; ".join(detail) or "-"}
            rows.append(row)
            print(f"{row['name']:24} #{n}: {result:8} {row['ms'] / 60000:5.1f} min  bot deaths {deaths}  longest still {row['stuck']} s  errors {errors}  {row['detail']}")
            (HERE / "botrun" ).mkdir(exist_ok=True)
            (HERE / "botrun" / f"{root}_{n}.json").write_bytes(json.dumps(journal, indent=1).encode("utf-8"))
            n, retried = n + 1, False
            time.sleep(8)
    out = ["# Bots alone (python tools/heist/drive.py botrun)", "",
           f"Bots in every role, the first player only watching (`client/watch.lua`), difficulty {difficulty}, at most {limit:g} minutes a run"
           + (", Auto on (every rule the bots can be simulated on is simulated)." if auto else "."),
           f"\"Longest still\": the longest a bot stood within {STILL_M:g} m on one intent other than work it stands for; {STUCK_S:g} s or more is called stuck.",
           "Journals (every log line with its time) in `botrun/` (gitignored).", "",
           "| Mission | Run | Result | Minutes | Bot deaths | Longest still (s) | Script errors | Notes |", "|---|---|---|---|---|---|---|---|"]
    for r in rows:
        out.append(f"| {r['name']} | {r['n']} | {r['result']} | {r['ms'] / 60000:.1f} | {r.get('deaths', '-')} | {r.get('stuck', '-')} | {r.get('errors', '-')} | {r['detail']} |")
    passed = sum(1 for r in rows if r["result"] == "passed")
    out += ["", f"{passed} of {len(rows)} passed."]
    name = "botrun_auto.md" if auto else "botrun.md"
    (HERE / name).write_bytes(("\n".join(out) + "\n").encode("utf-8"))
    print(f"\n{passed} of {len(rows)} passed; wrote tools/heist/{name}")


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "botrun":
        botrun(sys.argv[2:])
    elif len(sys.argv) > 1 and sys.argv[1] == "sweep":
        sweep(sys.argv[2:])
    elif len(sys.argv) > 1 and sys.argv[1] == "status":
        status(sys.argv[2:])
    else:
        print(__doc__)
