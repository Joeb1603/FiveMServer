"""Drive pd_mission from the terminal (needs the server and one game client; see tools/fivem/README.md).

    python tools/heist/drive.py sweep [ROOT...]   start each mission (all 33 without arguments) for the first player,
                                                  step through every rule with the dev skip, and report: did it pass,
                                                  how many peds / vehicles / objects were made, what the server
                                                  logged as not built or not made, script errors. Writes sweep.md.

    python tools/heist/drive.py status [ID...]    the run as the server and each player's game see it (players 1 and 2
                                                  without arguments): rules, HUD text, place, seat, minigames, wanted.

The sweep checks that every mission's data loads and runs through the engine without errors. It does not play
anything: a rule the engine can't finish by itself shows in the "not built" column, not as a failure.
"""
import json
import re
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


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "sweep":
        sweep(sys.argv[2:])
    elif len(sys.argv) > 1 and sys.argv[1] == "status":
        status(sys.argv[2:])
    else:
        print(__doc__)
