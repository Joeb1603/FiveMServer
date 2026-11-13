"""Drive the clothing shop menu in-game (GTA ignores synthetic key presses, so this goes through the
menu's dev hook) and print its state, optionally with a screenshot.

    python tools/clothing/menu.py enter 4               teleport to shop 4's till and open the menu
    python tools/clothing/menu.py open Tops/Shirts      select items by text from the visible menu
    python tools/clothing/menu.py down 3 | up | left 2 | right | row 5 | select | back
    python tools/clothing/menu.py state
Add --shot to print a screenshot path after the command.
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = sys.executable


def devexec(code: str, timeout: int = 30) -> dict:
    out = subprocess.run([PY, str(ROOT / "tools/fivem/devexec.py"), "--timeout", str(timeout), code],
                         capture_output=True, text=True)
    try:
        return json.loads(out.stdout)
    except json.JSONDecodeError:
        return {"ok": False, "error": out.stdout + out.stderr}


def main() -> None:
    args = [a for a in sys.argv[1:] if a != "--shot"]
    shot = "--shot" in sys.argv
    if not args:
        args = ["state"]
    cmd, arg = args[0], (args[1] if len(args) > 1 else None)
    state = "return exports.pd_clothing:csState()"
    if cmd == "enter":
        code = (f"local c=exports.pd_clothing:devShop({arg}) local p=PlayerPedId() "
                f"SetEntityCoords(p, c.circle.x, c.circle.y, c.circle.z - 0.9) Wait(3000) "
                f"TriggerEvent('pd_clothing:client:devEnter', {arg}) Wait(4500) {state}")
    elif cmd == "state":
        code = state
    else:
        lua_arg = "nil" if arg is None else json.dumps(arg)
        code = f"TriggerEvent('pd_clothing:client:devMenu', {json.dumps(cmd)}, {lua_arg}) Wait(1200) {state}"
    r = devexec(code)
    if r.get("ok"):
        for part in str(r["values"][0]).split(" | "):
            print(part)
    else:
        print(r.get("error"))
    if shot:
        print(subprocess.run([PY, str(ROOT / "tools/fivem/screenshot.py")], capture_output=True, text=True).stdout.strip())


if __name__ == "__main__":
    main()
