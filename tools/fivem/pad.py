"""A virtual Xbox 360 pad for the game (ViGEmBus + the vgamepad library), to test what a pad player presses.

Needs the "Nefarius Virtual Gamepad Emulation Bus" driver (ViGEmBus; not the Oculus copy also on this PC) and
vgamepad, which lives in the repo's virtual environment:

    python -m venv .venv                      (once; .venv is gitignored)
    source .venv/Scripts/activate             (Git Bash; PowerShell: .venv\\Scripts\\Activate.ps1)
    python -m pip install vgamepad

The pad is plugged in when the script starts and unplugged when it ends, so one run is one sequence. GTA takes
pad input without focus, but the game window is brought forward anyway (as input.py does) so the menus that
only read the "active" device get it. After plugging in, the script waits (connect:ms, default 1500) for the
game to notice the pad.

Usage: python tools/fivem/pad.py <step> [<step> ...]
  a b x y lb rb back start ls rs        press a button (held 150 ms)          a:800    held 800 ms
  up down left right                    the d-pad (held 150 ms)               up:400
  lt rt                                 a trigger fully pressed (300 ms)      lt:1200  held 1.2 s
  lt:down ... lt:up   a:down ... a:up   hold a trigger or button across the steps between (aim with lt, fire rt)
  lstick:x,y:ms   rstick:x,y:ms         a stick at x,y (-1..1; up = +y) for ms, then back to the middle
  wait:ms                               pause
  connect:ms                            how long to wait after plugging in (first step only)
  --back                                give focus back to the previous window afterwards
"""
import ctypes
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import input as kbm  # noqa: E402  (focus helpers of tools/fivem/input.py)

try:
    import vgamepad as vg
except ImportError:
    sys.exit("vgamepad is missing: activate the venv (source .venv/Scripts/activate) and pip install vgamepad")

B = vg.XUSB_BUTTON
BUTTONS = {
    "a": B.XUSB_GAMEPAD_A, "b": B.XUSB_GAMEPAD_B, "x": B.XUSB_GAMEPAD_X, "y": B.XUSB_GAMEPAD_Y,
    "lb": B.XUSB_GAMEPAD_LEFT_SHOULDER, "rb": B.XUSB_GAMEPAD_RIGHT_SHOULDER,
    "back": B.XUSB_GAMEPAD_BACK, "start": B.XUSB_GAMEPAD_START,
    "ls": B.XUSB_GAMEPAD_LEFT_THUMB, "rs": B.XUSB_GAMEPAD_RIGHT_THUMB,
    "up": B.XUSB_GAMEPAD_DPAD_UP, "down": B.XUSB_GAMEPAD_DPAD_DOWN,
    "left": B.XUSB_GAMEPAD_DPAD_LEFT, "right": B.XUSB_GAMEPAD_DPAD_RIGHT,
}


def run(pad, step):
    name, _, arg = step.partition(":")
    if name == "wait":
        time.sleep(int(arg) / 1000)
    elif name in ("lt", "rt") and arg in ("down", "up"):         # hold a trigger across other steps
        (pad.left_trigger if name == "lt" else pad.right_trigger)(255 if arg == "down" else 0)
        pad.update()
        time.sleep(0.05)
    elif name in BUTTONS and arg in ("down", "up"):                # hold a button across other steps
        (pad.press_button if arg == "down" else pad.release_button)(BUTTONS[name])
        pad.update()
        time.sleep(0.05)
    elif name in BUTTONS:
        pad.press_button(BUTTONS[name])
        pad.update()
        time.sleep(int(arg or 150) / 1000)
        pad.release_button(BUTTONS[name])
        pad.update()
        time.sleep(0.12)
    elif name in ("lt", "rt"):
        (pad.left_trigger if name == "lt" else pad.right_trigger)(255)
        pad.update()
        time.sleep(int(arg or 300) / 1000)
        (pad.left_trigger if name == "lt" else pad.right_trigger)(0)
        pad.update()
        time.sleep(0.12)
    elif name in ("lstick", "rstick"):
        xy, _, ms = arg.partition(":")
        x, y = (float(v) for v in xy.split(","))
        stick = pad.left_joystick_float if name == "lstick" else pad.right_joystick_float
        stick(x, y)
        pad.update()
        time.sleep(int(ms or 500) / 1000)
        stick(0.0, 0.0)
        pad.update()
        time.sleep(0.12)
    else:
        raise SystemExit(f"unknown step: {step}")


def main(argv):
    steps = [a for a in argv if not a.startswith("--")]
    connect = 1500
    if steps and steps[0].startswith("connect:"):
        connect = int(steps.pop(0).split(":")[1])
    previous = ctypes.windll.user32.GetForegroundWindow()
    hwnd = kbm.game_window()
    if hwnd:
        kbm.focus(hwnd)
    pad = vg.VX360Gamepad()
    pad.update()
    time.sleep(connect / 1000)
    for step in steps:
        run(pad, step)
    pad.reset()
    pad.update()
    time.sleep(0.2)
    del pad
    if "--back" in argv and previous:
        kbm.focus(previous)
    print("sent:", " ".join(steps))


if __name__ == "__main__":
    main(sys.argv[1:])
