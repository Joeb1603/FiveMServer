"""Tile screenshots into one sheet: contact_sheet.py <dir> <glob> <out.jpg>."""
import sys
from pathlib import Path
from PIL import Image, ImageDraw
files = sorted(Path(sys.argv[1]).glob(sys.argv[2]))
cols, w, h = 6, 320, 180
rows = (len(files) + cols - 1) // cols
im = Image.new("RGB", (cols * w, rows * h))
d = ImageDraw.Draw(im)
for i, f in enumerate(files):
    t = Image.open(f).resize((w, h))
    x, y = (i % cols) * w, (i // cols) * h
    im.paste(t, (x, y)); d.text((x + 4, y + 4), f.stem, fill=(255, 255, 0))
im.save(sys.argv[3], quality=75); print(len(files))
