"""Visit clothing shops in-game and screenshot the till circle and the changing spot.

    python tools/clothing/shopcheck.py 4 6 3      shop ids (1-14, see pd_clothing/shared/shops.lua)

For each shop: teleport onto its circle, screenshot (circle + prompt), enter through the dev hook,
screenshot (changing spot + camera), leave. Prints the screenshot paths to open.
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = sys.executable
DEVEXEC = str(ROOT / "tools" / "fivem" / "devexec.py")
SHOT = str(ROOT / "tools" / "fivem" / "screenshot.py")


def devexec(code: str, timeout: int = 25) -> dict:
    out = subprocess.run([PY, DEVEXEC, "--timeout", str(timeout), code], capture_output=True, text=True)
    try:
        return json.loads(out.stdout)
    except json.JSONDecodeError:
        return {"ok": False, "error": out.stdout + out.stderr}


def shot() -> str:
    return subprocess.run([PY, SHOT], capture_output=True, text=True).stdout.strip()


def main() -> None:
    for shop in sys.argv[1:]:
        r = devexec(
            f"local s=Clothing and Clothing.shops or nil "
            f"local c=exports.pd_clothing:devShop({shop}) local p=PlayerPedId() "
            f"SetEntityCoords(p, c.circle.x, c.circle.y, c.circle.z - 0.9) SetGameplayCamRelativeHeading(0.0) "
            f"Wait(2500) return {{brand=c.brand, area=c.area, at=GetEntityCoords(p)}}")
        print(shop, r.get("values") or r.get("error"))
        print("  circle:", shot())
        r = devexec(f"TriggerEvent('pd_clothing:client:devEnter', {shop}) Wait(3500) "
                    f"return exports.pd_clothing:devState().inSession")
        print("  entered:", r.get("values"))
        print("  spot:", shot())
        devexec("TriggerEvent('pd_clothing:client:devLeave') Wait(2000) return exports.pd_clothing:devState().inSession")


if __name__ == "__main__":
    main()
