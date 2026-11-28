"""A real left click at a point of the game's frame: the OS cursor is put there (SetCursorPos, which the game's
menu cursor follows, unlike relative SendInput moves), then the button goes down and up with SendInput.

    python tools/fivem/clickat.py X Y [X Y ...] [--hold MS] [--wait MS]

X and Y are 0-1 of the game window's client area. input.py centres the cursor before its own button steps, so a
click on a menu row needs this. Brings the game window to the front first (as input.py does).
"""
import ctypes
import sys
import time
from ctypes import wintypes

import input as kbm

user32 = ctypes.windll.user32


def client_point(hwnd, fx, fy):
    rect = wintypes.RECT()
    user32.GetClientRect(hwnd, ctypes.byref(rect))
    pt = wintypes.POINT(int(rect.right * fx), int(rect.bottom * fy))
    user32.ClientToScreen(hwnd, ctypes.byref(pt))
    return pt.x, pt.y


def main(argv):
    hold = int(next((a.split("=")[1] for a in argv if a.startswith("--hold=")), 120))
    wait = int(next((a.split("=")[1] for a in argv if a.startswith("--wait=")), 600))
    nums = [float(a) for a in argv if not a.startswith("--")]
    hwnd = kbm.game_window()
    if not hwnd:
        sys.exit("no game window")
    kbm.focus(hwnd)
    time.sleep(0.8)
    for fx, fy in zip(nums[0::2], nums[1::2]):
        x, y = client_point(hwnd, fx, fy)
        user32.SetCursorPos(x, y)
        time.sleep(0.3)
        kbm.send(kbm.mouse_event(kbm.MOUSE_BUTTONS["lmb"][0]))
        time.sleep(hold / 1000)
        kbm.send(kbm.mouse_event(kbm.MOUSE_BUTTONS["lmb"][1]))
        time.sleep(wait / 1000)
        print(f"clicked {fx:.3f},{fy:.3f} at {x},{y}")


if __name__ == "__main__":
    main(sys.argv[1:])
