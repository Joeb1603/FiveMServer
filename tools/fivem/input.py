"""Real keyboard and mouse input for the game window (Windows SendInput, as hardware scan codes).

GTA reads input once a frame, from the keyboard's scan codes and the mouse's raw movement, so:
  - every key is *held* for a while (default 120 ms), never tapped in one go;
  - keys are sent as scan codes (KEYEVENTF_SCANCODE), not virtual-key codes;
  - the mouse is moved by relative steps (MOUSEEVENTF_MOVE), spread over time, never to a position.
The game window is brought to the front first (it only gets input while it has focus). This takes
over the desktop while it runs.

Usage: python tools/fivem/input.py <step> [<step> ...]
  e            tap E (held 120 ms)          e:800        hold E for 800 ms
  enter, backspace, esc, space, tab, up, down, left, right, lshift, lctrl, lalt, f1..f12, a..z, 0..9
  shift+e:200  hold several keys together (pressed in order, released in reverse)
  wait:500     pause 500 ms
  move:300,0   move the mouse 300 counts right (dx,dy), spread over 300 ms   move:300,0,1000  over 1000 ms
  lmb / rmb    click a button             rmb:down / rmb:up   hold / release it   rmb:1500   hold 1.5 s
  wheel:-1     one wheel notch down (positive = up)
  --no-focus   don't bring the game window forward       --back   give focus back to the previous window
  --copy=2     the second game copy (FiveM.exe -cl2) instead of the main one (--copy=1)
"""
import ctypes
import sys
import time
from ctypes import wintypes

user32 = ctypes.WinDLL("user32", use_last_error=True)
ULONG_PTR = ctypes.c_size_t

INPUT_MOUSE, INPUT_KEYBOARD = 0, 1
KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_SCANCODE = 0x1, 0x2, 0x8
MOUSEEVENTF_MOVE = 0x1
MOUSE_BUTTONS = {"lmb": (0x2, 0x4), "rmb": (0x8, 0x10), "mmb": (0x20, 0x40)}
MOUSEEVENTF_WHEEL = 0x800


class MOUSEINPUT(ctypes.Structure):
    _fields_ = [("dx", wintypes.LONG), ("dy", wintypes.LONG), ("mouseData", wintypes.DWORD),
                ("dwFlags", wintypes.DWORD), ("time", wintypes.DWORD), ("dwExtraInfo", ULONG_PTR)]


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [("wVk", wintypes.WORD), ("wScan", wintypes.WORD), ("dwFlags", wintypes.DWORD),
                ("time", wintypes.DWORD), ("dwExtraInfo", ULONG_PTR)]


class HARDWAREINPUT(ctypes.Structure):
    _fields_ = [("uMsg", wintypes.DWORD), ("wParamL", wintypes.WORD), ("wParamH", wintypes.WORD)]


class _U(ctypes.Union):
    _fields_ = [("mi", MOUSEINPUT), ("ki", KEYBDINPUT), ("hi", HARDWAREINPUT)]


class INPUT(ctypes.Structure):
    _anonymous_ = ("u",)
    _fields_ = [("type", wintypes.DWORD), ("u", _U)]


# Set-1 scan codes; (code, extended)
SCAN = {"esc": (0x01, False), "backspace": (0x0E, False), "tab": (0x0F, False), "enter": (0x1C, False),
        "lctrl": (0x1D, False), "lshift": (0x2A, False), "rshift": (0x36, False), "lalt": (0x38, False),
        "space": (0x39, False), "capslock": (0x3A, False), "minus": (0x0C, False), "equals": (0x0D, False),
        "lbracket": (0x1A, False), "rbracket": (0x1B, False), "semicolon": (0x27, False), "quote": (0x28, False),
        "grave": (0x29, False), "backslash": (0x2B, False), "comma": (0x33, False), "period": (0x34, False),
        "slash": (0x35, False),
        "up": (0x48, True), "down": (0x50, True), "left": (0x4B, True), "right": (0x4D, True),
        "home": (0x47, True), "end": (0x4F, True), "pageup": (0x49, True), "pagedown": (0x51, True),
        "insert": (0x52, True), "delete": (0x53, True), "rctrl": (0x1D, True), "ralt": (0x38, True),
        "numenter": (0x1C, True)}
for i, ch in enumerate("1234567890"):
    SCAN[ch] = (0x02 + i, False)
for row, start in (("qwertyuiop", 0x10), ("asdfghjkl", 0x1E), ("zxcvbnm", 0x2C)):
    for i, ch in enumerate(row):
        SCAN[ch] = (start + i, False)
for i in range(10):
    SCAN["f%d" % (i + 1)] = (0x3B + i, False)
SCAN["f11"], SCAN["f12"] = (0x57, False), (0x58, False)
for i, code in enumerate((0x52, 0x4F, 0x50, 0x51, 0x4B, 0x4C, 0x4D, 0x47, 0x48, 0x49)):
    SCAN["num%d" % i] = (code, False)

TAP_MS = 120
FOCUS_SETTLE_S = 0.8   # measured: with 0.3 s a 500 ms key press after refocusing only counted for ~190 ms


def send(*inputs):
    arr = (INPUT * len(inputs))(*inputs)
    if user32.SendInput(len(inputs), arr, ctypes.sizeof(INPUT)) != len(inputs):
        raise OSError("SendInput failed (%d): another window may be blocking input" % ctypes.get_last_error())


def key_event(name, up):
    if name not in SCAN:
        raise SystemExit("unknown key %r" % name)
    code, ext = SCAN[name]
    flags = KEYEVENTF_SCANCODE | (KEYEVENTF_EXTENDEDKEY if ext else 0) | (KEYEVENTF_KEYUP if up else 0)
    i = INPUT(type=INPUT_KEYBOARD)
    i.ki = KEYBDINPUT(0, code, flags, 0, 0)
    return i


def mouse_event(flags, dx=0, dy=0, data=0):
    i = INPUT(type=INPUT_MOUSE)
    i.mi = MOUSEINPUT(dx, dy, ctypes.c_uint32(data).value, flags, 0, 0)
    return i


def hold_keys(names, ms):
    for n in names:
        send(key_event(n, False))
        time.sleep(0.01)
    time.sleep(ms / 1000)
    for n in reversed(names):
        send(key_event(n, True))
        time.sleep(0.01)


def move(dx, dy, ms):
    steps = max(1, int(ms / 10))
    done_x = done_y = 0
    for s in range(1, steps + 1):
        tx, ty = round(dx * s / steps), round(dy * s / steps)
        send(mouse_event(MOUSEEVENTF_MOVE, tx - done_x, ty - done_y))
        done_x, done_y = tx, ty
        time.sleep(ms / 1000 / steps)


COPY = None      # --copy=2: the second game copy (FiveM.exe -cl2); --copy=1: the main one; None: the main one if it
                 # runs, else whichever does


def game_window():
    """The game's main window handle (the GTA process of FiveM), or None. With two copies running, COPY picks."""
    import subprocess
    out = subprocess.run(["powershell", "-NoProfile", "-Command",
                          "Get-Process | Where-Object { $_.ProcessName -match 'GTAProcess' -and $_.MainWindowHandle -ne 0 } "
                          "| ForEach-Object { '{0} {1}' -f $_.MainWindowHandle, $_.ProcessName }"],
                         capture_output=True, text=True).stdout
    main, second = None, None
    for line in out.splitlines():
        handle, _, name = line.strip().partition(" ")
        if handle.isdigit():
            if "_cl2_" in name:
                second = int(handle)
            else:
                main = int(handle)
    if COPY == 2:
        return second
    if COPY == 1:
        return main
    return main or second


def focus(hwnd):
    """Brings the window to the front. Windows only lets the foreground app hand focus over, so a
    harmless Alt press first makes this process count as the last one that took input."""
    if user32.GetForegroundWindow() == hwnd:
        return True
    user32.ShowWindow(hwnd, 9 if user32.IsIconic(hwnd) else 5)   # SW_RESTORE / SW_SHOW
    send(key_event("lalt", False))
    send(key_event("lalt", True))
    user32.SetForegroundWindow(hwnd)
    for _ in range(50):
        if user32.GetForegroundWindow() == hwnd:
            time.sleep(FOCUS_SETTLE_S)   # the game drops input for a moment after it gets focus back
            return True
        time.sleep(0.02)
    return False


def run(step):
    name, _, arg = step.partition(":")
    name = name.lower()
    if name == "wait":
        time.sleep(float(arg) / 1000)
    elif name == "move":
        parts = [float(p) for p in arg.split(",")]
        move(int(parts[0]), int(parts[1]), parts[2] if len(parts) > 2 else max(100, abs(parts[0]) + abs(parts[1])))
    elif name == "wheel":
        notches = int(arg or 1)
        for _ in range(abs(notches)):
            send(mouse_event(MOUSEEVENTF_WHEEL, data=120 if notches > 0 else -120))
            time.sleep(0.08)
    elif name in MOUSE_BUTTONS:
        down, up = MOUSE_BUTTONS[name]
        if arg == "down":
            send(mouse_event(down))
        elif arg == "up":
            send(mouse_event(up))
        else:
            send(mouse_event(down))
            time.sleep((float(arg) if arg else TAP_MS) / 1000)
            send(mouse_event(up))
    else:
        hold_keys(name.split("+"), float(arg) if arg else TAP_MS)
    time.sleep(0.03)


def main(argv):
    global COPY
    steps = [a for a in argv if not a.startswith("--")]
    if not steps:
        print(__doc__)
        return 1
    for a in argv:
        if a.startswith("--copy="):
            COPY = int(a.split("=")[1])
    previous = user32.GetForegroundWindow()
    if "--no-focus" not in argv:
        hwnd = game_window()
        if not hwnd:
            print("no game window")
            return 1
        if not focus(hwnd):
            print("could not bring the game window to the front")
            return 1
        # A click goes to the window under the cursor: with the cursor off the game window (found 2026-11-24: at the
        # desktop's right edge, past the game's 1920 px) no button reached the game. Into its middle first.
        if any(s.split(":")[0].lower() in MOUSE_BUTTONS for s in steps):
            rect = wintypes.RECT()
            user32.GetClientRect(hwnd, ctypes.byref(rect))
            middle = wintypes.POINT(rect.right // 2, rect.bottom // 2)
            user32.ClientToScreen(hwnd, ctypes.byref(middle))
            user32.SetCursorPos(middle.x, middle.y)
    for step in steps:
        run(step)
    if "--back" in argv and previous:
        send(key_event("lalt", False))
        send(key_event("lalt", True))
        user32.SetForegroundWindow(previous)
    print("sent: " + " ".join(steps))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
