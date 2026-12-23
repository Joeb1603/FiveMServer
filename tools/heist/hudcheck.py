"""Step a player through every rule of a mission and write down what the HUD shows on each: the objective text, the
blips (colour, sprite, route, name), the markers and the enemies the game blips itself (pd_mission's devHud).

    python tools/heist/hudcheck.py [ROOT[:TEAM]...]     all 33 missions, team 0, without arguments (needs the server
                                                        and one game client). Prints it, and writes hudcheck.json.

It plays nothing: the rules are passed by the dev skip and the player stays where the mission starts, so it shows
what each rule looks like from there, and script errors. How it looks on screen is checked by playing.
"""
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "tools" / "fivem"))
from devexec import devexec  # noqa: E402

DATA = ROOT / "txData/Qbox_F38BD9.base/resources/[custom]/pd_mission/data/missions"
LOG = ROOT / "tools/fivem/snippets/heist_hud_log.lua"
RULE_MS = 1100

START = """
local src = tonumber(GetPlayers()[1])
if exports.pd_mission:inMission(src) then exports.pd_mission:devEnd(src) Wait(1500) end
local id, why = exports.pd_mission:start(%r, { src }, { difficulty = 'easy', teams = { [src] = %d } })
if not id then return { error = why } end
HUDSTEP = 'going'
CreateThread(function()
    Wait(4500)
    for _ = 1, 20 do
        local st = exports.pd_mission:devState(src)
        if not st or st.phase ~= 'running' then break end
        Wait(%d)
        exports.pd_mission:devSkip(src)
        Wait(100)
    end
    HUDSTEP = 'done'
    exports.pd_mission:devEnd(src)
end)
return id
"""


def value(out):
    return (out.get("values") or [None])[0] if isinstance(out, dict) else None


def line(b):
    out = [f"c{b['colour']}", f"s{b['sprite']}"]
    out += [k for k in ("route", "second", "flash", "cone") if b.get(k)]
    if b["alpha"] != 255:
        out.append(f"a{b['alpha']}")
    return " ".join(out) + (f" '{b['name']}'" if b.get("name") else "")


def run(root, team):
    name = json.loads((DATA / f"{root}.json").read_text(encoding="utf-8"))["name"]
    print(f"\n== {name} ({root}), team {team}", flush=True)
    devexec(LOG.read_text(encoding="utf-8"))
    got = value(devexec(START % (root, team, RULE_MS), target="server"))
    if not isinstance(got, int):
        print("   did not start:", got)
        return None
    end = time.time() + 60
    while time.time() < end and value(devexec("return HUDSTEP", target="server")) != "done":
        time.sleep(1.5)
    log = value(devexec("HUDLOG_OFF = true " + LOG.read_text(encoding="utf-8"))) or {}
    rows = log if isinstance(log, list) else [log[k] for k in sorted(log, key=int)]
    for h in rows:
        print(f"  {h['key'].rsplit('.', 1)[1]:>2} | {h.get('text')} | {', '.join(h['obs'].values() if isinstance(h['obs'], dict) else h['obs'])}")
        for key, b in sorted((h["blips"] or {}).items()):
            print(f"       blip {key}: {line(b)}")
        for key, k in sorted((h["markers"] or {}).items()):
            print(f"       marker {key}: type {k['type']} {k['size']} shown {k['shown']}")
        if h["ai"]:
            print(f"       enemies the game blips: {len(h['ai'])}, {sum(1 for v in h['ai'].values() if v)} showing")
    return rows


def main():
    todo = [a.split(":") for a in sys.argv[1:]] or [[p.stem] for p in sorted(DATA.glob("*.json"))]
    out = {}
    for a in todo:
        team = int(a[1]) if len(a) > 1 else 0
        out[f"{a[0]}:{team}"] = run(a[0], team)
    (HERE / "hudcheck.json").write_bytes(json.dumps(out, indent=1).encode())


main()
