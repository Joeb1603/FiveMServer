"""Find flicker in a recording: every frame of a stretch, the change from the frame before inside a box of the
picture, and the frames where it jumps (something drawn one frame and gone the next, a pop).

    .venv/Scripts/python.exe tools/fivem/flicker.py VIDEO FROM TO [--box x0,y0,x1,y1] [--sheet OUT.jpg]

FROM / TO are seconds into the video. --box is a part of the picture in 0-1 screen coordinates (devexec's
GetScreenCoordFromWorldCoord gives a ped's spot; default: the whole frame). Prints each frame's change (mean
absolute difference, 0-255) and lists the spikes: a frame that changed more than 4 times the stretch's median and
then changed back (the next frame differs as much again, and the frame after it matches the one before). --sheet
tiles the box of every spike's three frames (before, it, after) into one image to look at.
"""
import argparse
import statistics
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageChops, ImageStat

import imageio_ffmpeg


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("video")
    ap.add_argument("start", type=float)
    ap.add_argument("end", type=float)
    ap.add_argument("--box", default="0,0,1,1")
    ap.add_argument("--sheet")
    a = ap.parse_args()
    box = [float(v) for v in a.box.split(",")]
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-ss", f"{a.start:.3f}", "-to", f"{a.end:.3f}",
                        "-i", a.video, "-vf", "scale=960:-2", "-q:v", "3", str(Path(tmp) / "f%05d.jpg")], check=True)
        files = sorted(Path(tmp).glob("f*.jpg"))
        ims = []
        for f in files:
            im = Image.open(f).convert("L")
            w, h = im.size
            ims.append(im.crop((int(box[0] * w), int(box[1] * h), int(box[2] * w), int(box[3] * h))))
        fps = len(ims) / max(a.end - a.start, 0.001)
        diffs = [0.0] + [ImageStat.Stat(ImageChops.difference(ims[i], ims[i - 1])).mean[0] for i in range(1, len(ims))]
        med = statistics.median(diffs[1:]) if len(diffs) > 2 else 0.0
        spikes = []
        for i in range(1, len(ims) - 1):
            back = ImageStat.Stat(ImageChops.difference(ims[i + 1], ims[i - 1])).mean[0]
            if diffs[i] > max(4 * med, 3.0) and diffs[i + 1] > max(4 * med, 3.0) and back < diffs[i] / 2:
                spikes.append(i)
        print(f"{len(ims)} frames ({fps:.1f} fps), median change {med:.2f}")
        for i, d in enumerate(diffs):
            mark = "  <-- flicker" if i in spikes else ""
            if d > max(4 * med, 3.0) or mark:
                print(f"  {a.start + i / fps:8.3f}s  frame {i:4d}  change {d:6.2f}{mark}")
        print(f"{len(spikes)} flicker frames")
        if a.sheet and spikes:
            cw, ch = ims[0].size
            sheet = Image.new("L", (cw * 3, ch * min(len(spikes), 12)))
            for row, i in enumerate(spikes[:12]):
                for col, j in enumerate((i - 1, i, i + 1)):
                    sheet.paste(ims[j], (col * cw, row * ch))
            sheet.save(a.sheet)
            print(a.sheet)


if __name__ == "__main__":
    main()
