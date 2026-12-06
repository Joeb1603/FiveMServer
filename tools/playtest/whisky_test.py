"""Play-test of an apartment's whiskey, recorded with OBS: walks ROUTE (from the apartment's entry spot), presses E,
another E for a second shot, then right mouse to stop. Logs pd_property's amber-glass overlay
(snippets/whisky_overlay_log.lua) and prints a timeline (seconds into the recording) to pull frames at.

    .venv/Scripts/python.exe tools/playtest/whisky_test.py ROUTE [--no-record]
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


def main():
    global T0
    route = sys.argv[1]
    record = '--no-record' not in sys.argv
    if record:
        print(run(F / 'record.py', 'start'))
    T0 = time.time()
    run(F / 'devexec.py', 'SECS=60 ' + (F / 'snippets/whisky_overlay_log.lua').read_text())
    mark('log started')
    print(run(F / 'walk.py', 'run', route, timeout=90))
    mark('at bar')
    run(F / 'input.py', 'e:200')
    mark('E pressed')
    time.sleep(14)
    mark('second shot')
    run(F / 'input.py', 'e:200')
    time.sleep(10)
    mark('stop (right mouse)')
    run(F / 'input.py', 'rmb:200')
    time.sleep(8)
    mark('done')
    if record:
        print(run(F / 'record.py', 'stop'))
    out = run(F / 'devexec.py', 'return json.encode(WO_LOG)')
    print(out[out.index('{'):] if '{' in out else out)


if __name__ == '__main__':
    main()
