"""Drive the phone and the browser in-game through pd_phone's dev hooks (no game window in front needed;
tools/fivem/input.py sends real keys) and print their state, optionally with a screenshot.

    python tools/phone/drive.py open                  take the phone out (the Up key, pressed by code)
    python tools/phone/drive.py up|down|left|right [n] move on the home screen or in a list
    python tools/phone/drive.py select | back         Enter / Backspace on the phone
    python tools/phone/drive.py app settings          from the home screen, go to an app's slot and open it
    python tools/phone/drive.py first on|off          first-person camera on foot, or back to third person
    python tools/phone/drive.py web WWW_LEGENDARYMOTORSPORT_NET    (browser open) go to a page by its URL constant
    python tools/phone/drive.py click X,Y             (browser open) hover, press and release there (0-1 screen units)
    python tools/phone/drive.py scroll 1000           (browser open) scroll as the mouse wheel does (negative: up)
    python tools/phone/drive.py page                  (browser open) the site, page and last button clicked
    python tools/phone/drive.py state                 the phone's state (and the browser's / camera's)
Several commands can be chained with "+":  open + app settings + select + state
Add --shot to print a screenshot path after the last command; --wait N to pause N seconds first.
"""
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import live  # noqa: E402

SHOTS = HERE / "audit"
STATE = "return exports.pd_phone:devState()"
KEYS = {"up", "down", "left", "right", "select", "back", "option", "extra"}
# Their home screen: slot of each app (data/phone.json).
APPS = {"email": 0, "texts": 1, "contacts": 2, "quickjob": 3, "joblist": 4, "settings": 5, "camera": 6,
        "internet": 7, "boss": 8}


def key(name: str, times: int = 1) -> str:
    return live.lua(f"for i=1,{times} do exports.pd_phone:devKey('{name}') Wait(150) end Wait(250) {STATE}")


def run(cmd: str, args: list):
    arg = args[0] if args else None
    if cmd == "open":
        return live.lua(f"exports.pd_phone:devKey('phone') Wait(1500) {STATE}")
    if cmd in KEYS:
        return key(cmd, int(arg) if arg else 1)
    if cmd == "app":
        state = live.lua(STATE)
        cursor = state.get("cursor", 4) if isinstance(state, dict) else 4
        target = APPS[arg]
        moves = []
        dy = target // 3 - cursor // 3
        dx = target % 3 - cursor % 3
        moves += ["down"] * dy if dy > 0 else ["up"] * -dy
        moves += ["right"] * dx if dx > 0 else ["left"] * -dx
        for m in moves:
            key(m)
        return key("select")
    if cmd == "first":
        mode = 4 if arg == "on" else 1
        return live.lua(f"SetFollowPedCamViewMode({mode}) Wait(1500) {STATE}")
    if cmd == "web":
        return live.lua(f"exports.pd_phone:devWeb('go', '{arg}') Wait(2500) {STATE}")
    if cmd == "click":
        x, y = (float(v) for v in arg.split(","))
        return live.lua(f"exports.pd_phone:devWeb('click', {x}, {y}) Wait(2000) {STATE}")
    if cmd == "scroll":
        return live.lua(f"exports.pd_phone:devWeb('scroll', {float(arg or 1000)}) Wait(1500) {STATE}")
    if cmd == "page":
        return live.lua("return exports.pd_phone:devWeb('page')")
    if cmd == "state":
        return live.lua(STATE)
    raise SystemExit(f"unknown command {cmd!r}")


def main() -> None:
    argv = sys.argv[1:]
    shot = "--shot" in argv
    wait = 0.0
    if "--wait" in argv:
        at = argv.index("--wait")
        wait = float(argv[at + 1])
        del argv[at:at + 2]
    argv = [a for a in argv if a != "--shot"]
    commands, current = [], []
    for word in argv:
        if word == "+":
            commands.append(current)
            current = []
        else:
            current.append(word)
    if current:
        commands.append(current)
    result = None
    for c in commands:
        result = run(c[0], c[1:])
    print(json.dumps(result, indent=1, sort_keys=True) if not isinstance(result, str) else result)
    if shot:
        time.sleep(wait or 1.0)
        SHOTS.mkdir(parents=True, exist_ok=True)
        path = SHOTS / f"shot_{int(time.time())}.jpg"
        live.screenshot().save(path, quality=90)
        print(path)


if __name__ == "__main__":
    main()
