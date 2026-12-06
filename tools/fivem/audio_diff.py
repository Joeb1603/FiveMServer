"""Is a quiet sound in a recording? Compares the sound track's spectrum during each ON window with the OFF window
just before it (same length) and prints, per frequency band, how much louder ON was (dB), averaged over the
windows and for each. A sound under the ambient noise still shows as a band that rises every time.

    .venv/Scripts/python.exe tools/fivem/audio_diff.py VIDEO ON0-ON1 [ON0-ON1 ...] [--gap 0.3]

Needs numpy and imageio-ffmpeg in .venv.
"""
import subprocess
import sys

import imageio_ffmpeg
import numpy as np

RATE = 48000
BANDS = [(50, 150), (150, 300), (300, 600), (600, 1200), (1200, 2400), (2400, 4800), (4800, 9600), (9600, 20000)]


def spectrum(pcm, a, b):
    seg = pcm[int(a * RATE):int(b * RATE)]
    n = 4096
    acc, count = np.zeros(n // 2 + 1), 0
    for i in range(0, len(seg) - n, n // 2):
        acc += np.abs(np.fft.rfft(seg[i:i + n] * np.hanning(n))) ** 2
        count += 1
    freqs = np.fft.rfftfreq(n, 1 / RATE)
    return np.array([acc[(freqs >= lo) & (freqs < hi)].sum() / max(count, 1) for lo, hi in BANDS])


def main():
    args = sys.argv[1:]
    gap = 0.3
    if '--gap' in args:
        i = args.index('--gap')
        gap = float(args[i + 1])
        del args[i:i + 2]
    video, windows = args[0], args[1:]
    raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), '-v', 'error', '-i', video, '-vn', '-ac', '1', '-ar',
                          str(RATE), '-f', 's16le', '-'], capture_output=True, check=True).stdout
    pcm = np.frombuffer(raw, dtype=np.int16).astype(np.float64) / 32768.0
    rows = []
    for w in windows:
        a, b = (float(x) for x in w.split('-'))
        on, off = spectrum(pcm, a, b), spectrum(pcm, a - gap - (b - a), a - gap)
        rows.append(10 * np.log10((on + 1e-12) / (off + 1e-12)))
    print('band Hz        ' + ' '.join(f'{w:>11}' for w in windows) + '       mean')
    for k, (lo, hi) in enumerate(BANDS):
        vals = [r[k] for r in rows]
        print(f'{lo:>5}-{hi:<6}  ' + ' '.join(f'{v:11.1f}' for v in vals) + f'  {np.mean(vals):9.1f}')


if __name__ == '__main__':
    main()
