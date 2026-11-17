"""Every apartment activity in one apartment of each kind, started and ended with real keys."""
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/clothing"), str(ROOT / "tools/fivem")]
import live  # noqa: E402

OUT = Path(__file__).with_name("out") / "act_sweep"
OUT.mkdir(parents=True, exist_ok=True)
LOG = []


def keys(*steps):
    subprocess.run([sys.executable, str(ROOT / "tools/fivem/input.py"), *steps], capture_output=True, timeout=60)


def lua(code, target="first", timeout=30.0):
    return live.lua(code, target=target, timeout=timeout)


def shot(name):
    try:
        live.screenshot().save(OUT / f"{name}.jpg", quality=70)
    except Exception as e:  # noqa: BLE001
        LOG.append(f"shot {name}: {e}")


# What the player looks like right now: scene / anims, attached objects, health, position.
PED = """local p = PlayerPedId() local c = GetEntityCoords(p) local att = 0
for _, o in ipairs(GetGamePool('CObject')) do if IsEntityAttachedToEntity(o, p) then att = att + 1 end end
local h = exports.pd_property:devActivities()
return {x = c.x, y = c.y, z = c.z, h = GetEntityHeading(p), running = h.running or false, att = att, health = GetEntityHealth(p),
 vis = IsEntityVisible(p), frozen = IsEntityPositionFrozen(p), drunk = h.drunk, rest = exports.pd_property:devRest(),
 help = IsHelpMessageBeingDisplayed(), stage = exports.pd_property:devState().stage}"""


def until(cond, secs, every=0.5):
    t, last = time.time(), None
    while time.time() - t < secs:
        last = lua(PED)
        if last and cond(last):
            return last, round(time.time() - t, 1)
        time.sleep(every)
    return last, None


def enter(prop, variation=None):
    st = lua("return exports.pd_property:devState().stage")
    if st != "outside":
        lua("SetEntityHealth(PlayerPedId(), 0) return true")
        time.sleep(8)
    lua("local id = tonumber(GetPlayers()[1]) exports.pd_property:devClear(id) Wait(500) return exports.pd_property:devGrant(id, %d)" % prop, target="server")
    time.sleep(1.5)
    lua("return exports.pd_property:devGoto(%d, 0)" % prop)
    s, t = until(lambda s: s["stage"] == "inside" and s["rest"].get("entry") is not False, 40)
    time.sleep(4)
    return t


def activities(tag):
    a = lua("return exports.pd_property:devActivities()")
    res = {"props": {k: v for k, v in a.items() if k not in ("activities", "drunk", "mess", "key", "running", "props")}, "mess": a.get("mess"), "runs": []}
    acts = a.get("activities", [])
    acts = list(acts.values()) if isinstance(acts, dict) else acts
    for item in acts:
        if isinstance(item, dict):
            item = [item[k] for k in sorted(item, key=int)]
        name, prompt, A, B = item
        if isinstance(A, list):
            A = dict(zip("xyz", A))
            B = dict(zip("xyz", B))
        lua("exports.pd_property:devDrunk('sober') return true")
        mx, my, mz = (A["x"] + B["x"]) / 2, (A["y"] + B["y"]) / 2, min(A["z"], B["z"])
        lua(f"local p = PlayerPedId() SetEntityCoords(p, {mx}, {my}, {mz} + 0.2, false, false, false, false) Wait(800) return true")
        before = lua(PED)
        keys("e:200")
        s, t = until(lambda s: s["running"], 4)
        run = {"name": name, "prompt": prompt, "helpBefore": before.get("help"), "started": t}
        if t is None:
            res["runs"].append(run)
            continue
        time.sleep(4)
        run["mid"] = lua(PED)
        shot(f"{tag}_{name}_mid")
        if name == "WHISKY_DRINK_ENUM":
            # Their loop: E for another, right mouse to stop.
            time.sleep(6)
            keys("e:200")
            time.sleep(8)
            run["second"] = lua(PED)
            keys("rmb")
        end, t2 = until(lambda s: not s["running"], 60)
        run["ended"] = t2
        run["end"] = end
        shot(f"{tag}_{name}_end")
        res["runs"].append(run)
    return res


def rest(tag, sides):
    out = {}
    for side in range(1, sides + 1):
        lua(f"exports.pd_property:devRest('bed', {side}) Wait(800) return true")
        keys("e:200")
        s, t = until(lambda s: s["rest"].get("stage") == "bed", 6)
        time.sleep(7)
        shot(f"{tag}_bed{side}")
        mid = lua(PED)
        keys("rmb")
        e, t2 = until(lambda s: s["rest"].get("stage") == "idle", 20)
        out[f"bed{side}"] = {"in": t, "mid": mid, "out": t2, "end": e}
    lua("exports.pd_property:devRest('shower') Wait(800) return true")
    keys("e:200")
    s, t = until(lambda s: s["rest"].get("stage") == "shower", 6)
    time.sleep(10)
    shot(f"{tag}_shower")
    mid = lua(PED)
    keys("rmb")
    e, t2 = until(lambda s: s["rest"].get("stage") == "idle", 40)
    time.sleep(1)
    shot(f"{tag}_shower_end")
    out["shower"] = {"in": t, "mid": mid, "out": t2, "end": e}
    lua("exports.pd_property:devRest('wardrobe') Wait(1000) return true")
    keys("e:200")
    time.sleep(4)
    w = lua("return exports.pd_clothing:devState()")
    shot(f"{tag}_wardrobe")
    keys("backspace")
    time.sleep(4)
    out["wardrobe"] = {"open": w, "after": lua("return exports.pd_clothing:devState()")}
    return out


def tv(tag):
    # Stand in the first seat's box (the middle of its two points, on the floor) and press E.
    r = {"placed": lua("""local key = LocalPlayer.state.pdProperty
        local d = json.decode(LoadResourceFile('pd_property', 'data/activities.json'))
        local e = d.properties[tostring(key.property) .. ':' .. tostring(key.variation)] or d.properties[tostring(key.property)]
        local seat = e and e.tv and e.tv.seats and e.tv.seats[1]
        if not seat then return 'no seat' end
        local m = seat.a.z < seat.b.z and vector3(seat.a.x, seat.a.y, seat.a.z) or vector3(seat.b.x, seat.b.y, seat.b.z)
        SetEntityCoords(PlayerPedId(), m.x, m.y, m.z, false, false, false, false) Wait(800) return true""")}
    keys("e:200")
    time.sleep(8)
    r["seated"] = lua("return exports.pd_property:devTv()")
    keys("e:200")
    time.sleep(3)
    r["watch"] = lua("return exports.pd_property:devTv()")
    if not ((r["watch"] or {}).get("state") or {}).get("on"):
        keys("e:200")
    time.sleep(12)
    shot(f"{tag}_tv")
    keys("d:200")
    time.sleep(12)
    shot(f"{tag}_tv2")
    keys("s:200")
    time.sleep(1.5)
    r["changed"] = lua("return exports.pd_property:devTv()")
    keys("backspace")
    time.sleep(2)
    keys("backspace")
    time.sleep(5)
    r["after"] = lua("return exports.pd_property:devTv()")
    return r


def radio(tag):
    r = {}
    info = lua("return exports.pd_property:devRadio()")
    r["info"] = info
    lua("return exports.pd_property:devRadio('use')")
    time.sleep(6)
    r["using"] = lua("return exports.pd_property:devRadio()")
    shot(f"{tag}_radio")
    keys("e:200")
    time.sleep(3)
    r["on"] = lua("return exports.pd_property:devRadio()")
    keys("d:200")
    time.sleep(3)
    r["next"] = lua("return exports.pd_property:devRadio()")
    shot(f"{tag}_radio_on")
    keys("e:200")
    time.sleep(3)
    keys("rmb")
    time.sleep(6)
    r["after"] = lua("return exports.pd_property:devRadio()")
    return r


def main():
    cases = sys.argv[1:] or ["17", "10", "1", "66", "83"]
    for c in cases:
        prop = int(c)
        tag = f"p{prop}"
        rec = {"property": prop}
        try:
            rec["enter"] = enter(prop)
            rec["acts"] = activities(tag)
            rec["rest"] = rest(tag, int((lua("return exports.pd_property:devRest()") or {}).get("sides") or 1))
            rec["tv"] = tv(tag)
            rec["radio"] = radio(tag)
            lua("exports.pd_property:devDrunk('sober') return true")
            # Out and back in: the mess sets.
            lua("return exports.pd_property:devExitMenu()")
            time.sleep(1)
            keys("enter")
            until(lambda s: s["stage"] == "outside", 30)
            enter(prop)
            rec["messAfter"] = lua("return exports.pd_property:devActivities().mess")
            shot(f"{tag}_mess")
        except Exception as e:  # noqa: BLE001
            rec["fatal"] = repr(e)
        rec["log"] = LOG[:]
        LOG.clear()
        with (OUT / "results.jsonl").open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec, default=str) + "\n")
        print(prop, json.dumps(rec, default=str)[:300], flush=True)


main()
