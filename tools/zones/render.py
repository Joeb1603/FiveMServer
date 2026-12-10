"""Draws GTA V's map zones (popzone.ipl boxes + zonebind.ymt settings) over the road network (path nodes).
Writes zones_names.png, zones_names_city.png, zones_wealth.png and zones_police.png to OUT."""
import collections
import random
import re
import sys
from pathlib import Path

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle, Patch

HERE = Path(__file__).parent
RAW = HERE / 'raw'     # game files from fetch.ps1 (gitignored)
DATA = HERE / 'data'   # what gangs.py / gangpoints.py work out (committed)
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / 'maps'

# ---- data ----------------------------------------------------------------------------------------------
boxes = []   # (id, x1, y1, x2, y2, label)
for line in (RAW / 'popzone.ipl').read_text().splitlines():
    p = [s.strip() for s in line.split(',')]
    if len(p) < 9:
        continue
    x1, y1, _, x2, y2, _ = map(float, p[1:7])
    boxes.append((p[0], min(x1, x2), min(y1, y2), max(x1, x2), max(y1, y2), p[7].upper()))

names = {}
for line in (RAW / 'names.txt').read_text(encoding='utf-8-sig').splitlines():
    if ' | ' in line:
        lab, _, text = line.split(' | ', 2)
        names[lab.strip()] = text.strip()

bind = {}
xml = (RAW / 'zonebind.ymt.xml').read_text()
for item in re.findall(r'<Item>(.*?)</Item>', xml, re.S):
    zid = re.search(r'<zoneName>(.*?)</zoneName>', item).group(1)
    def tag(t):
        m = re.search(rf'<{t}>(.*?)</{t}>', item)
        return m.group(1) if m else None
    bind[zid.upper()] = {'scum': tag('scumminessLevel'), 'law': tag('lawResponseTime'),
                         'lawType': tag('lawResponseType')}

roads = [tuple(map(float, l.split(',')[:2])) for l in (RAW / 'roads.csv').read_text().splitlines()[1:] if l]

# draw big boxes first: where boxes overlap the smallest one is the zone (drawn last, on top)
boxes.sort(key=lambda b: -(b[3] - b[1]) * (b[4] - b[2]))

def base(ax, xlim, ylim, title):
    ax.set_facecolor('#e9eef2')
    rx = [r[0] for r in roads if xlim[0] <= r[0] <= xlim[1] and ylim[0] <= r[1] <= ylim[1]]
    ry = [r[1] for r in roads if xlim[0] <= r[0] <= xlim[1] and ylim[0] <= r[1] <= ylim[1]]
    ax.set_xlim(*xlim)
    ax.set_ylim(*ylim)
    ax.set_aspect('equal')
    ax.set_title(title, fontsize=15, loc='left', pad=12)
    ax.set_xticks([])
    ax.set_yticks([])
    for s in ax.spines.values():
        s.set_visible(False)
    return rx, ry

def draw_boxes(ax, colour_of, alpha=0.55):
    for zid, x1, y1, x2, y2, lab in boxes:
        c = colour_of(zid, lab)
        if c is None:
            continue
        ax.add_patch(Rectangle((x1, y1), x2 - x1, y2 - y1, facecolor=c, edgecolor='white', linewidth=0.3,
                               alpha=alpha))

def roads_on_top(ax, rx, ry, size):
    ax.scatter(rx, ry, s=size, c='#33373b', alpha=0.35, linewidths=0, rasterized=True)

# label at the middle of each zone's largest box
largest = {}
for zid, x1, y1, x2, y2, lab in boxes:
    a = (x2 - x1) * (y2 - y1)
    if lab not in largest or a > largest[lab][0]:
        largest[lab] = (a, (x1 + x2) / 2, (y1 + y2) / 2)

def labels(ax, xlim, ylim, size, skip=('OCEANA',)):
    for lab, (_, cx, cy) in largest.items():
        if lab in skip or not (xlim[0] < cx < xlim[1] and ylim[0] < cy < ylim[1]):
            continue
        ax.text(cx, cy, names.get(lab, lab), fontsize=size, ha='center', va='center', color='#111',
                bbox=dict(boxstyle='round,pad=0.15', fc='white', ec='none', alpha=0.7))

WHOLE = ((-4100, 4600), (-4100, 8300))
CITY = ((-3000, 1800), (-3700, 1300))

# ---- 1. every named zone ---------------------------------------------------------------------------------
random.seed(7)
palette = list(plt.get_cmap('tab20').colors) + list(plt.get_cmap('Set3').colors)
zcol = {}
for lab in sorted({b[5] for b in boxes}):
    zcol[lab] = palette[len(zcol) % len(palette)]
zcol['OCEANA'] = '#b9d4ea'

for fname, (xlim, ylim), fs, dot, title in (
        ('zones_names.png', WHOLE, 6.5, 0.15, "GTA V's map zones (popzone.ipl), over the road network"),
        ('zones_names_city.png', CITY, 8, 0.4, "GTA V's map zones: Los Santos")):
    fig, ax = plt.subplots(figsize=(14, 14 * (ylim[1] - ylim[0]) / (xlim[1] - xlim[0])))
    rx, ry = base(ax, xlim, ylim, title)
    draw_boxes(ax, lambda zid, lab: zcol[lab])
    roads_on_top(ax, rx, ry, dot)
    labels(ax, xlim, ylim, fs)
    fig.savefig(OUT / fname, dpi=110, bbox_inches='tight')
    plt.close(fig)

# ---- 2. rich to poor ---------------------------------------------------------------------------------------
SCUM = ['SCUMMINESS_POSH', 'SCUMMINESS_NICE', 'SCUMMINESS_ABOVE_AVERAGE', 'SCUMMINESS_BELOW_AVERAGE',
        'SCUMMINESS_CRAP', 'SCUMMINESS_SCUM']
SCUM_NAME = ['Posh', 'Nice', 'Above average', 'Below average', 'Crap', 'Scum']
SCUM_COL = ['#1a7f4b', '#6cbf6a', '#c9e38a', '#f5d06b', '#ec8a3c', '#c2352c']
for v in bind.values():
    v['police'] = (v['lawType'] or '').replace('VEHICLE_RESPONSE_', '') + '/' + (v['law'] or '').replace('LAW_RESPONSE_DELAY_', '')
LAW = ['DEFAULT/MEDIUM', 'DEFAULT/SLOW', 'COUNTRYSIDE/MEDIUM', 'COUNTRYSIDE/SLOW', 'ARMY_BASE/MEDIUM', 'ARMY_BASE/SLOW']
LAW_NAME = ['City police, medium response', 'City police, slow response', 'County sheriff, medium response',
            'County sheriff, slow response', 'Army base, medium response', 'Army base, slow response']
LAW_COL = ['#2b6cb0', '#8fb8de', '#d9a441', '#f1d9a6', '#4a7d3b', '#9cc58f']

missing = collections.Counter()
def by(field, order, cols):
    def f(zid, lab):
        if lab == 'OCEANA':
            return '#b9d4ea'
        v = bind.get(zid.upper(), {}).get(field)
        if v not in order:
            missing[(field, v)] += 1
            return '#bbbbbb'
        return cols[order.index(v)]
    return f

for fname, field, order, cols, legend_names, title in (
        ('zones_wealth.png', 'scum', SCUM, SCUM_COL, SCUM_NAME, "Rich to poor: each zone's scumminess level (zonebind.ymt)"),
        ('zones_police.png', 'police', LAW, LAW_COL, LAW_NAME, "Who answers and how fast: each zone's police response (zonebind.ymt)")):
    xlim, ylim = WHOLE
    fig, ax = plt.subplots(figsize=(14, 14 * (ylim[1] - ylim[0]) / (xlim[1] - xlim[0])))
    rx, ry = base(ax, xlim, ylim, title)
    draw_boxes(ax, by(field, order, cols), alpha=0.75)
    roads_on_top(ax, rx, ry, 0.15)
    labels(ax, xlim, ylim, 6)
    ax.legend(handles=[Patch(color=c, label=n) for c, n in zip(cols, legend_names)] + [Patch(color='#bbbbbb', label='No setting')],
              loc='upper left', fontsize=11, frameon=True)
    fig.savefig(OUT / fname, dpi=110, bbox_inches='tight')
    plt.close(fig)

print('boxes', len(boxes), 'zones', len(largest), 'named', sum(1 for l in largest if l in names))
print('unbound', dict(missing))
print('no name', [l for l in largest if l not in names])
