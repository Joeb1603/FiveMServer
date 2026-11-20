"""The desktop, for windows that aren't the game itself (the FiveM launcher of a second client, its terms screen).

    python tools/fivem/desk.py windows                 every visible top-level window: handle, pid, rect, title
    python tools/fivem/desk.py shot OUT.png [HWND]     the whole desktop (or one window's rect) as an image
    python tools/fivem/desk.py focus HWND              bring a window to the front
    python tools/fivem/desk.py click X Y [HWND]        left click at desktop pixel X, Y (HWND: focus it first)
    python tools/fivem/desk.py type "text" | key enter|tab|esc|...

Needs Pillow (the repo's .venv has it). The game window itself takes input.py (scan codes, held keys).
"""
import ctypes
import sys
import time
from ctypes import wintypes

user32 = ctypes.WinDLL("user32", use_last_error=True)
try:
    ctypes.windll.shcore.SetProcessDpiAwareness(2)
except Exception:
    pass

VK = {"enter": 0x0D, "tab": 0x09, "esc": 0x1B, "space": 0x20, "down": 0x28, "up": 0x26, "left": 0x25, "right": 0x27,
      "backspace": 0x08, "end": 0x23, "pagedown": 0x22}


def windows():
    out = []

    @ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    def each(hwnd, _):
        if user32.IsWindowVisible(hwnd):
            n = user32.GetWindowTextLengthW(hwnd)
            buf = ctypes.create_unicode_buffer(n + 1)
            user32.GetWindowTextW(hwnd, buf, n + 1)
            r = wintypes.RECT()
            user32.GetWindowRect(hwnd, ctypes.byref(r))
            pid = wintypes.DWORD()
            user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
            if buf.value and r.right - r.left > 50:
                out.append((hwnd, pid.value, (r.left, r.top, r.right, r.bottom), buf.value))
        return True

    user32.EnumWindows(each, 0)
    return out


def focus(hwnd):
    # Never AttachThreadInput here: on 2026-11-20, after this script attached its input queue to a game window's
    # thread, the two game processes (and later this script's own) could no longer end: each sat with one thread
    # left, unkillable, until the PC was restarted, and no new FiveM could start. An Alt tap is enough to be
    # allowed to set the foreground window; a click on a window brings it forward by itself anyway.
    user32.keybd_event(0x12, 0, 0, 0)
    user32.keybd_event(0x12, 0, 2, 0)
    user32.SetForegroundWindow(hwnd)
    time.sleep(0.5)


def click(x, y):
    user32.SetCursorPos(x, y)
    time.sleep(0.15)
    user32.mouse_event(0x2, 0, 0, 0, 0)
    time.sleep(0.08)
    user32.mouse_event(0x4, 0, 0, 0, 0)


def key(vk):
    user32.keybd_event(vk, 0, 0, 0)
    time.sleep(0.06)
    user32.keybd_event(vk, 0, 2, 0)


def main(a):
    cmd = a[0] if a else "windows"
    if cmd == "windows":
        for hwnd, pid, rect, title in windows():
            print(hwnd, pid, rect, title.encode("ascii", "replace").decode())
    elif cmd == "shot":
        from PIL import ImageGrab
        bbox = None
        if len(a) > 2:
            r = wintypes.RECT()
            user32.GetWindowRect(int(a[2]), ctypes.byref(r))
            bbox = (r.left, r.top, r.right, r.bottom)
        img = ImageGrab.grab(bbox=bbox, all_screens=True)
        img.save(a[1])
        print(a[1], img.size, bbox)
    elif cmd == "focus":
        focus(int(a[1]))
    elif cmd == "click":
        if len(a) > 3:
            focus(int(a[3]))
        click(int(a[1]), int(a[2]))
    elif cmd == "type":
        for ch in a[1]:
            send_unicode(ord(ch))
    elif cmd == "key":
        for name in a[1:]:
            key(VK[name])
            time.sleep(0.15)


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [("wVk", wintypes.WORD), ("wScan", wintypes.WORD), ("dwFlags", wintypes.DWORD),
                ("time", wintypes.DWORD), ("dwExtraInfo", ctypes.c_size_t)]


class _U(ctypes.Union):
    _fields_ = [("ki", KEYBDINPUT), ("pad", ctypes.c_byte * 32)]


class INPUT(ctypes.Structure):
    _anonymous_ = ("u",)
    _fields_ = [("type", wintypes.DWORD), ("u", _U)]


def send_unicode(code):
    for flags in (0x4, 0x4 | 0x2):
        i = INPUT(type=1)
        i.ki = KEYBDINPUT(0, code, flags, 0, 0)
        user32.SendInput(1, ctypes.byref(i), ctypes.sizeof(INPUT))
        time.sleep(0.01)


if __name__ == "__main__":
    main(sys.argv[1:])
