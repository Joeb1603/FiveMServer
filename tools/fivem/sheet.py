"""Tile JPEG frames into one contact sheet: python tools/fivem/sheet.py OUT.jpg frame1.jpg frame2.jpg ... [--cols 6 --w 480]"""
import os, sys
from PIL import Image, ImageDraw
args = sys.argv[1:]
cols, w = 6, 480
if '--cols' in args: i = args.index('--cols'); cols = int(args[i + 1]); del args[i:i + 2]
if '--w' in args: i = args.index('--w'); w = int(args[i + 1]); del args[i:i + 2]
out, files = args[0], []
for a in args[1:]:
    if a.startswith('@'):      # a file listing one image path per line (screenshot.py output)
        files += [l.strip() for l in open(a[1:], encoding='utf-8') if l.strip()]
    else:
        files.append(a)
ims = [Image.open(f) for f in files]
h = int(w * ims[0].height / ims[0].width)
rows = (len(ims) + cols - 1) // cols
sheet = Image.new('RGB', (cols * w, rows * h), 'black')
d = ImageDraw.Draw(sheet)
for n, (f, im) in enumerate(zip(files, ims)):
    x, y = (n % cols) * w, (n // cols) * h
    sheet.paste(im.resize((w, h)), (x, y))
    d.text((x + 4, y + 4), os.path.basename(f), fill='yellow')
sheet.save(out, quality=80)
print(out)
