"""Close the game copies and the server without force-killing the game.

    python tools/fivem/stopgame.py            every game copy, then the server
    python tools/fivem/stopgame.py --keep-server

Why: on 2026-11-20 a force-killed game process twice stayed half-dead (one thread, nothing ends it), which froze
desktop input for the whole Windows session and blocked every new FiveM launch until Windows restarted. So each
copy is closed the way a player closes it: `quit` typed into its F8 console (real keys, input.py), one copy at a
time, and waited for. Measured: that exits at once and takes every FiveM helper process with it. What did not
close the game: `ExecuteCommand('quit')` from a client script, and a window-close message (CloseMainWindow).
Only a copy still running after two tries is force-killed, and that is reported. A process left with one thread
is reported as STUCK: don't launch the game or send desktop input then; Windows needs a restart.
"""
import json
import subprocess
import sys
import time

import input as kbm

WAIT_S = 25


def ps(command: str) -> str:
    return subprocess.run(["powershell", "-NoProfile", "-Command", command], capture_output=True, text=True).stdout


def game_processes() -> list:
    out = ps("Get-Process | Where-Object { $_.ProcessName -like 'FiveM*' } | "
             "ForEach-Object { '{0} {1} {2}' -f $_.Id, $_.Threads.Count, $_.ProcessName }")
    rows = []
    for line in out.splitlines():
        parts = line.split(None, 2)
        if len(parts) == 3:
            rows.append({"pid": int(parts[0]), "threads": int(parts[1]), "name": parts[2]})
    return rows


def game_count() -> int:
    return sum(1 for p in game_processes() if "GTAProcess" in p["name"] and p["threads"] > 1)


def type_quit() -> bool:
    hwnd = kbm.game_window()
    if not hwnd or not kbm.focus(hwnd):
        return False
    for step in ("f8", "wait:800", "q", "u", "i", "t", "wait:200", "enter"):
        kbm.run(step)
    return True


def main(argv) -> int:
    for attempt in range(6):                     # two tries a copy, up to three copies
        before = game_count()
        if before == 0:
            break
        if not type_quit():
            print("no game window to type into")
            break
        deadline = time.time() + WAIT_S
        while time.time() < deadline and game_count() >= before:
            time.sleep(1)
        print(f"copy {attempt + 1}: {'quit' if game_count() < before else 'did not quit in %d s' % WAIT_S}")
        time.sleep(3)
    deadline = time.time() + 15                  # launchers and helpers follow their game out
    while time.time() < deadline and game_processes():
        time.sleep(1)
    for p in game_processes():
        if p["threads"] > 1:
            print(f"force-killing {p['name']} ({p['pid']}), still running")
            ps(f"Stop-Process -Id {p['pid']} -Force -ErrorAction SilentlyContinue")
            time.sleep(4)
    if "--keep-server" not in argv:
        ps("Get-Process FXServer -ErrorAction SilentlyContinue | Stop-Process -Force")
        time.sleep(2)
    stuck = game_processes()
    for p in stuck:
        print(f"STUCK: {p['name']} ({p['pid']}), {p['threads']} thread(s). Windows needs a restart before the game runs again.")
    print(json.dumps({"stuck": len(stuck), "server": bool(ps("Get-Process FXServer -ErrorAction SilentlyContinue").strip())}))
    return 1 if stuck else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
