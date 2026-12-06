"""Play-test of the apartment telescope (pd_property/client/telescope.lua), recorded with OBS.

From the apartment's entry spot (run eclipse_enter first, so the player came in through the front door): walks to
the telescope with the pad, presses E, turns with the right stick to both limits, zooms with the left stick to both
limits, presses Right Bumper (their reset), then E to leave. Logs the camera every frame (camlog) and the
telescope's state between steps, and its sounds whenever they change (snippets/tele_sounds.lua: Turn,
Turn_Limit, Zoom, Zoom_Limit playing and how often each started), then prints the timeline (seconds into the recording) to pull frames at.

    .venv/Scripts/python.exe tools/playtest/telescope_test.py [--no-record] [--esc]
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
TIMELINE = []


def mark(what, extra=None):
    t = round(time.time() - T0, 2) if T0 else 0
    TIMELINE.append({'t': t, 'what': what, **({'state': extra} if extra else {})})
    print(json.dumps(TIMELINE[-1]), flush=True)


def run(*args, timeout=120):
    r = subprocess.run([PY, *map(str, args)], cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    return r.stdout + r.stderr


def devexec(lua):
    out = run(F / 'devexec.py', lua)
    try:
        return json.loads(out[out.index('{'):])['values']
    except Exception:
        return out.strip()[-400:]


def state():
    return devexec('local s = exports.pd_property:devTelescope() local c = GetFinalRenderedCamRot(2) '
                   'return { stage = s.stage, x = s.changeX, y = s.changeY, zoom = s.zoom, fov = GetFinalRenderedCamFov(), '
                   'yaw = c.z, pitch = c.x, ctl = s.control, blocked = s.interactionBlocked, snd = s.snd, '
                   'anim = IsEntityPlayingAnim(PlayerPedId(), "MINI@TELESCOPE", "IDLE", 3) }')[0]


def main():
    global T0
    record = '--no-record' not in sys.argv
    esc = '--esc' in sys.argv
    if record:
        print(run(F / 'record.py', 'start'))
    T0 = time.time()
    devexec('SECONDS=120 STEP=0 ' + (F / 'snippets/camlog.lua').read_text())
    mark('camlog started')
    devexec('SECS=110 ' + (F / 'snippets/tele_sounds.lua').read_text())
    mark('sound log started')
    print(run(ROOT / 'tools/fivem/walk.py', 'run', 'eclipse_telescope', timeout=90))
    mark('at telescope', state())
    run(F / 'input.py', 'e:200')
    mark('E pressed')
    time.sleep(1.0)
    mark('walking in', state())
    time.sleep(5.0)
    mark('in scope', state())
    # the pad: right stick right to the limit, then left, then up, then down; left stick zoom in and out
    steps = [('turn right', 'rstick:1,0:5000'), ('turn left', 'rstick:-1,0:7000'), ('look up', 'rstick:0,1:3500'),
             ('look down', 'rstick:0,-1:5000'), ('zoom in', 'lstick:0,1:4000'), ('turn right zoomed', 'rstick:1,0:2000'),
             ('zoom out', 'lstick:0,-1:6000'), ('reset (RB)', 'rb')]
    for name, step in steps:
        mark(name)
        run(F / 'pad.py', step, timeout=60)
        mark(name + ' done', state())
        time.sleep(0.5)
    time.sleep(1.5)
    mark('exit key')
    run(F / 'input.py', 'esc:200' if esc else 'e:200')
    time.sleep(0.5)
    mark('after exit key', state())
    time.sleep(4.0)
    mark('after exit anim', state())
    if record:
        print(run(F / 'record.py', 'stop'))
    log = devexec('READ=true ' + (F / 'snippets/camlog.lua').read_text())
    out = ROOT / 'tools/fivem/frames/telescope_camlog.json'
    out.write_text(json.dumps(log), encoding='utf-8')
    (ROOT / 'tools/fivem/frames/telescope_timeline.json').write_text(json.dumps(TIMELINE, indent=1), encoding='utf-8')
    print('camlog ->', out)
    snd = devexec('return json.encode(TS_LOG)')
    (ROOT / 'tools/fivem/frames/telescope_sounds.json').write_text(json.dumps(snd), encoding='utf-8')
    print('sounds ->', json.loads(snd[0]) if isinstance(snd, list) else snd)


if __name__ == '__main__':
    main()
