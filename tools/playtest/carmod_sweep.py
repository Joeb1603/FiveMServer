"""Drive into and out of every car mod shop with real keys; log camera, doors and the car."""
import json
import math
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/clothing"), str(ROOT / "tools/fivem"), str(ROOT / "tools/carmod")]
import live  # noqa: E402

OUT = Path(__file__).with_name("out") / "carmod_sweep"
OUT.mkdir(parents=True, exist_ok=True)
SHOPS = {}
for line in (ROOT / "txData/Qbox_F38BD9.base/resources/[custom]/pd_carmod/data/shops.tsv").read_text(encoding="utf-8").splitlines():
    f = line.split("\t")
    if f[0] == "shop":
        n = [float(x) for x in f[11:18]]
        SHOPS[int(f[1])] = {"a": n[0:3], "b": n[3:6], "width": float(f[17]), "kind": f[23], "heading": float(f[24]), "leeway": float(f[25])}


def keys(*steps):
    subprocess.run([sys.executable, str(ROOT / "tools/fivem/input.py"), *steps], capture_output=True, timeout=90)


def lua(code, target="first", timeout=30.0):
    return live.lua(code, target=target, timeout=timeout)


def menu(*args):
    r = subprocess.run([sys.executable, str(ROOT / "tools/carmod/menu.py"), *args], capture_output=True, text=True, timeout=120)
    return (r.stdout + r.stderr).strip()[-600:]


CAMLOG = """CAMLOG = {} CreateThread(function() local t0 = GetGameTimer() local last
 while GetGameTimer() - t0 < %d do
  local c, r = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
  local s = string.format('%%d %%.2f %%.2f %%.2f r%%.1f,%%.1f f%%.1f fade%%d', GetGameTimer() - t0, c.x, c.y, c.z, r.x, r.z, GetFinalRenderedCamFov(), IsScreenFadedOut() and 1 or (IsScreenFadingOut() and 2 or (IsScreenFadingIn() and 3 or 0)))
  if last then local d = #(c - last) if d > 1.5 then CAMLOG[#CAMLOG + 1] = 'JUMP ' .. string.format('%%.1f', d) .. ' ' .. s end end
  if (GetGameTimer() - t0) %% 500 < 17 then CAMLOG[#CAMLOG + 1] = s end
  last = c Wait(0) end end) return true"""

CAR = """local p = PlayerPedId() local v = GetVehiclePedIsIn(p, false) if v == 0 then return {inCar = false} end
local c = GetEntityCoords(v) return {inCar = true, x = c.x, y = c.y, z = c.z, h = GetEntityHeading(v), speed = GetEntitySpeed(v), frozen = IsEntityPositionFrozen(v), engine = GetIsVehicleEngineRunning(v)}"""


def one(shop, model):
    s = SHOPS[shop]
    rec = {"shop": shop, "kind": s["kind"]}
    cx, cy, cz = [(s["a"][i] + s["b"][i]) / 2 for i in range(3)]
    hd = s["heading"]
    r = math.radians(hd)
    fx, fy = -math.sin(r), math.cos(r)
    back = 12.0
    spot = f"{cx - fx * back:.2f},{cy - fy * back:.2f},{s['a'][2]:.2f},{hd:.1f}"
    rec["spawn"] = menu("car", str(shop), model, f"PDT{shop}", spot)
    lua("ClearPlayerWantedLevel(PlayerId()) return true")
    lua(CAMLOG % 60000)
    keys("w:2600")
    t = time.time()
    inside = None
    while time.time() - t < (75 if s["kind"] == "bennys" else 25):
        st = lua("return exports.pd_carmod:devState()")
        if st and st.get("menu"):
            inside = round(time.time() - t, 1)
            break
        if t + 4 < time.time() and t + 5 > time.time():
            try:
                live.screenshot().save(OUT / f"shop{shop}_intro.jpg", quality=70)
            except Exception:  # noqa: BLE001
                pass
        time.sleep(0.5)
    rec["menuAfter"] = inside
    rec["notice"] = lua("return exports.pd_carmod:devState().notice")
    rec["doorsInVisit"] = lua(f"return exports.pd_carmod:devDoors({shop})")
    rec["carInVisit"] = lua(CAR)
    rec["introCam"] = lua("return CAMLOG")
    try:
        live.screenshot().save(OUT / f"shop{shop}_menu.jpg", quality=70)
    except Exception:  # noqa: BLE001
        pass
    if inside is None:
        return rec
    lua(CAMLOG % 25000)
    # Back out of the first page with the real key: drives out.
    keys("backspace")
    time.sleep(3.0)
    try:
        live.screenshot().save(OUT / f"shop{shop}_outro.jpg", quality=70)
    except Exception:  # noqa: BLE001
        pass
    time.sleep(1.5)
    rec["doorsOutro"] = lua(f"return exports.pd_carmod:devDoors({shop})")
    time.sleep(9)
    rec["afterState"] = lua("return exports.pd_carmod:devState()")
    rec["carAfter"] = lua(CAR)
    rec["outroCam"] = lua("return CAMLOG")
    rec["doorsAfter"] = lua(f"return exports.pd_carmod:devDoors({shop})")
    return rec


def main():
    shops = [int(a) for a in sys.argv[1:]] or [1, 2, 3, 4, 5, 6]
    res = OUT / "results.jsonl"
    for shop in shops:
        model = "chino" if SHOPS[shop]["kind"] == "bennys" else "sultan"
        try:
            rec = one(shop, model)
        except Exception as e:  # noqa: BLE001
            rec = {"shop": shop, "fatal": str(e)}
        with res.open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec) + "\n")
        print(shop, rec.get("menuAfter"), rec.get("notice"), flush=True)


main()
