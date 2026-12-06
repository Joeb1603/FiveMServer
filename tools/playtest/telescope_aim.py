"""Steers the apartment telescope with the virtual pad to a turn (X), tilt (Y) and zoom, reading its state back
(pd_property's devTelescope) between short stick pulses. The player must already be in the telescope.

    .venv/Scripts/python.exe tools/playtest/telescope_aim.py X Y ZOOM
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = str(ROOT / '.venv/Scripts/python.exe')


def tele():
    out = subprocess.run([PY, str(ROOT / 'tools/fivem/devexec.py'),
                          'local s = exports.pd_property:devTelescope() return { s.changeX, s.changeY, s.zoom }'],
                         capture_output=True, text=True, cwd=ROOT).stdout
    v = json.loads(out[out.index('{'):])['values'][0]
    return v['1'], v['2'], v['3']


def pad(*steps):
    subprocess.run([PY, str(ROOT / 'tools/fivem/pad.py'), *steps], capture_output=True, cwd=ROOT)


def main():
    tx, ty, tz = map(float, sys.argv[1:4])
    for _ in range(40):
        x, y, z = tele()
        print(f'x={x:.1f} y={y:.1f} zoom={z:.1f}', flush=True)
        if abs(x - tx) <= 2 and abs(y - ty) <= 2 and abs(z - tz) <= 3:
            return
        speed = z / 50.0                                   # their fCamSpeed: turning slows as it zooms
        if abs(z - tz) > 3:
            # half tilt: (63/100)^2 = 0.4 degrees a frame, about 24 a second
            pad(f'lstick:0,{0.5 if z > tz else -0.5}:{int(min(1500, max(60, abs(z - tz) / 24 * 1000)))}')
        elif abs(x - tx) > 2:
            # stick right lowers X; at 0.6 tilt (76/100)^2 = 0.58 x speed degrees a frame
            ms = int(min(1200, max(40, abs(x - tx) / (36 * speed) * 1000)))
            pad(f'rstick:{-0.6 if x < tx else 0.6},0:{ms}')
        else:
            ms = int(min(1200, max(40, abs(y - ty) / (36 * speed) * 1000)))
            pad(f'rstick:0,{0.6 if y < ty else -0.6}:{ms}')
    sys.exit(1)


if __name__ == '__main__':
    main()
