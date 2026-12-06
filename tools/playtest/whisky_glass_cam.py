"""The old whiskey's glass close up, recorded: from the bar's trigger spot presses E, puts a camera on the amber
overlay glass (pd_property's local P_TUMBLER_01_S), waits for the SA_SHOT2 prompt and takes SHOTS more shots
(E), then stops with right mouse. Prints a timeline (seconds into the recording) and the overlay's log.

    .venv/Scripts/python.exe tools/playtest/whisky_glass_cam.py [SHOTS]
"""
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = str(ROOT / '.venv/Scripts/python.exe')
F = ROOT / 'tools/fivem'
T0 = None


def mark(what):
    print(json.dumps({'t': round(time.time() - T0, 2), 'what': what}), flush=True)


def run(*args, timeout=120):
    r = subprocess.run([PY, *map(str, args)], cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    return r.stdout + r.stderr


def devexec(lua):
    out = run(F / 'devexec.py', lua)
    try:
        return json.loads(out[out.index('{'):])['values']
    except Exception:
        return out.strip()[-300:]


def prompt_up():
    v = devexec('BeginTextCommandIsThisHelpMessageBeingDisplayed("SA_SHOT2") '
                'return EndTextCommandIsThisHelpMessageBeingDisplayed(0)')
    return bool(v and v[0])


def main():
    global T0
    shots = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    print(run(F / 'record.py', 'start'))
    T0 = time.time()
    devexec('SECS=70 ' + (F / 'snippets/whisky_overlay_log.lua').read_text())
    mark('log started')
    run(F / 'input.py', 'e:200')
    mark('E pressed')
    ent, t = 0, time.time() + 10
    while not ent and time.time() < t or ent == 0 and time.time() < t:
        time.sleep(0.5)
        ent = devexec('local m = GetHashKey("P_TUMBLER_01_S") local me = GetEntityCoords(PlayerPedId()) '
                      'for _, o in ipairs(GetGamePool("CObject")) do if GetEntityModel(o) == m and '
                      '#(GetEntityCoords(o) - me) < 3.0 then return o end end return 0')[0]
    print(devexec(f'ENT={ent} DIST=0.45 UP=0.10 SIDE=0.15 FOV=45.0 ' + (F / 'snippets/ent_cam.lua').read_text()))
    mark(f'camera on {ent}')
    for n in range(shots):
        t = time.time() + 30
        while not prompt_up() and time.time() < t:
            time.sleep(0.3)
        mark('SA_SHOT2 up')
        time.sleep(1.0)
        run(F / 'input.py', 'e:200')
        mark(f'E: shot {n + 2}')
        time.sleep(2.0)
    t = time.time() + 30
    while not prompt_up() and time.time() < t:
        time.sleep(0.3)
    mark('SA_SHOT2 up')
    time.sleep(1.0)
    run(F / 'input.py', 'rmb:200')
    mark('stop (right mouse)')
    time.sleep(8)
    devexec('OFF=true ' + (F / 'snippets/ent_cam.lua').read_text())
    mark('done')
    print(run(F / 'record.py', 'stop'))
    print(devexec('return json.encode(WO_LOG)'))


if __name__ == '__main__':
    main()
