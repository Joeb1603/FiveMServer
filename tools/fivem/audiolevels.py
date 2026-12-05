"""Loudness of a recording's audio over time, to check what was heard (and when) without listening.

    .venv/Scripts/python.exe tools/fivem/audiolevels.py VIDEO [--step 0.1] [--from 0] [--to END] [--min-db -50]

Prints one line per step: seconds, dBFS (RMS) and a bar. Needs imageio-ffmpeg (its ffmpeg decodes the audio).
A sound shows as a rise over the room tone; pair the times with a devexec log (e.g. pd_property's devSounds).
"""
import argparse
import array
import math
import subprocess

import imageio_ffmpeg

RATE = 16000


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('video')
    ap.add_argument('--step', type=float, default=0.1)
    ap.add_argument('--from', dest='start', type=float, default=0.0)
    ap.add_argument('--to', dest='end', type=float, default=None)
    ap.add_argument('--min-db', type=float, default=-60.0)
    a = ap.parse_args()
    cmd = [imageio_ffmpeg.get_ffmpeg_exe(), '-v', 'error', '-i', a.video, '-vn', '-ac', '1', '-ar', str(RATE),
           '-f', 's16le', '-']
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    if not raw:
        print('no audio track')
        return
    samples = array.array('h')
    samples.frombytes(raw[:len(raw) // 2 * 2])
    n = int(RATE * a.step)
    total = len(samples) / RATE
    end = min(a.end if a.end is not None else total, total)
    t = a.start
    while t < end:
        i = int(t * RATE)
        chunk = samples[i:i + n]
        if not chunk:
            break
        rms = math.sqrt(sum(s * s for s in chunk) / len(chunk)) / 32768.0
        db = 20 * math.log10(rms) if rms > 0 else -120.0
        bar = '#' * max(0, int((db - a.min_db) / 2))
        print(f'{t:7.2f} {db:7.1f} {bar}')
        t += a.step


if __name__ == '__main__':
    main()
