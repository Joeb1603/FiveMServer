"""Short sound events in a recording: the energy of one frequency band (default 2.4-9.6 kHz, where the telescope's
limit clicks sit) in 25 ms frames, and the frames that stand out from the median of the 2 s around them by more
than --db (default 8). Prints each peak's time and height.

    .venv/Scripts/python.exe tools/fivem/audio_peaks.py VIDEO [T0-T1] [--band 2400-9600] [--db 8]
"""
import subprocess
import sys

import imageio_ffmpeg
import numpy as np

RATE = 48000


def main():
    args = sys.argv[1:]
    band, db = (2400.0, 9600.0), 8.0
    if '--band' in args:
        i = args.index('--band')
        band = tuple(float(x) for x in args[i + 1].split('-'))
        del args[i:i + 2]
    if '--db' in args:
        i = args.index('--db')
        db = float(args[i + 1])
        del args[i:i + 2]
    video = args[0]
    raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), '-v', 'error', '-i', video, '-vn', '-ac', '1', '-ar',
                          str(RATE), '-f', 's16le', '-'], capture_output=True, check=True).stdout
    pcm = np.frombuffer(raw, dtype=np.int16).astype(np.float64) / 32768.0
    a, b = (0.0, len(pcm) / RATE)
    if len(args) > 1:
        a, b = (float(x) for x in args[1].split('-'))
    n = int(RATE * 0.025)
    freqs = np.fft.rfftfreq(n, 1 / RATE)
    sel = (freqs >= band[0]) & (freqs < band[1])
    times, energy = [], []
    for s in range(int(a * RATE), int(b * RATE) - n, n):
        spec = np.abs(np.fft.rfft(pcm[s:s + n] * np.hanning(n))) ** 2
        times.append(s / RATE)
        energy.append(10 * np.log10(spec[sel].sum() + 1e-12))
    energy = np.array(energy)
    half = int(1.0 / 0.025)
    last = -1.0
    for i, e in enumerate(energy):
        med = np.median(energy[max(0, i - half):i + half])
        if e - med > db and times[i] - last > 0.3:
            print(f'{times[i]:8.3f}  +{e - med:4.1f} dB')
            last = times[i]


if __name__ == '__main__':
    main()
