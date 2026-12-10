"""Gang maps: zones whose street population includes a gang (story mode and Online schedules), and the
hand-placed gang hangout points. Writes gangs_zones.png, gangs_spots.png, gangs_spots_city.png to OUT."""
import json
import sys
from pathlib import Path

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D
from matplotlib.patches import Patch, Rectangle

HERE = Path(__file__).parent
RAW = HERE / 'raw'     # game files from fetch.ps1 (gitignored)
DATA = HERE / 'data'   # what gangs.py / gangpoints.py work out (committed)
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / 'maps'

boxes = []
for line in (RAW / 'popzone.ipl').read_text().splitlines():
    p = [s.strip() for s in line.split(',')]
    if len(p) < 9:
        continue
    x1, y1, _, x2, y2, _ = map(float, p[1:7])
    boxes.append((p[0].upper(), min(x1, x2), min(y1, y2), max(x1, x2), max(y1, y2), p[7].upper()))
boxes.sort(key=lambda b: -(b[3] - b[1]) * (b[4] - b[2]))
names = {}
for line in (RAW / 'names.txt').read_text(encoding='utf-8-sig').splitlines():
    if ' | ' in line:
        lab, _, text = line.split(' | ', 2)
        names[lab.strip()] = text.strip()
roads = [tuple(map(float, l.split(',')[:2])) for l in (RAW / 'roads.csv').read_text().splitlines()[1:] if l]
g = json.loads((DATA / 'gangs.json').read_text())
points = json.loads((DATA / 'gangpoints.json').read_text())

GROUP_GANG = {'davis_gang': 'Ballas', 'rancho_gang': 'Vagos', 'strawberry_gang': 'Families',
              'chamberlain_gang': 'Families', 'murrieta_gang': 'Marabunta', 'gang_biker': 'Lost MC',
              'gang_family': 'Families', 'gang_vagos': 'Vagos'}
COL = {'Ballas': '#8e44ad', 'Families': '#27ae60', 'Vagos': '#f1c40f', 'Marabunta': '#2980b9',
       'Lost MC': '#555555', 'Armenian': '#e67e22', 'Korean': '#e74c3c'}

largest = {}
for zid, x1, y1, x2, y2, lab in boxes:
    a = (x2 - x1) * (y2 - y1)
    if lab not in largest or a > largest[lab][0]:
        largest[lab] = (a, (x1 + x2) / 2, (y1 + y2) / 2)


def base(ax, xlim, ylim, title, dot):
    ax.set_facecolor('#dfe8ef')
    sel = [r for r in roads if xlim[0] <= r[0] <= xlim[1] and ylim[0] <= r[1] <= ylim[1]]
    ax.scatter([r[0] for r in sel], [r[1] for r in sel], s=dot, c='#9aa3ab', linewidths=0, rasterized=True)
    ax.set_xlim(*xlim)
    ax.set_ylim(*ylim)
    ax.set_aspect('equal')
    ax.set_title(title, fontsize=14, loc='left', pad=10)
    ax.set_xticks([])
    ax.set_yticks([])
    for s in ax.spines.values():
        s.set_visible(False)


def outlines(ax):
    for zid, x1, y1, x2, y2, lab in boxes:
        if lab == 'OCEANA':
            continue
        ax.add_patch(Rectangle((x1, y1), x2 - x1, y2 - y1, fill=False, edgecolor='#b8c2ca', linewidth=0.3))


def labels(ax, xlim, ylim, size, only=None):
    for lab, (_, cx, cy) in largest.items():
        if lab == 'OCEANA' or (only and lab not in only) or not (xlim[0] < cx < xlim[1] and ylim[0] < cy < ylim[1]):
            continue
        ax.text(cx, cy, names.get(lab, lab), fontsize=size, ha='center', va='center', color='#111',
                bbox=dict(boxstyle='round,pad=0.15', fc='white', ec='none', alpha=0.75))


def zone_gang(zid, field):
    s = g['zone_sched'].get(zid, {}).get(field)
    info = g['sched_gangs'].get(s or '')
    if not info or info['max'] <= 0:
        return None
    grp = next(iter(info['groups']))
    return GROUP_GANG.get(grp.lower(), grp), info


CITY = ((-2200, 1800), (-2900, 900))
WHOLE = ((-3700, 4300), (-3700, 7800))

# ---- 1. zones, story mode vs Online ------------------------------------------------------------------------
fig, axes = plt.subplots(1, 2, figsize=(22, 11))
for ax, field, title in ((axes[0], 'spName', 'Story mode schedules: zones where gang members walk the streets'),
                         (axes[1], 'mpName', 'Online schedules: what FiveM uses (checked in the game)')):
    base(ax, *CITY, title, 0.5)
    outlines(ax)
    used = set()
    for zid, x1, y1, x2, y2, lab in boxes:
        r = zone_gang(zid, field)
        if not r:
            continue
        gang, info = r
        used.add(lab)
        ax.add_patch(Rectangle((x1, y1), x2 - x1, y2 - y1, facecolor=COL.get(gang, '#000'), edgecolor='white',
                               linewidth=0.4, alpha=0.25 + 0.6 * info['avg'] / 55))
        cx, cy = (x1 + x2) / 2, (y1 + y2) / 2
        if CITY[0][0] < cx < CITY[0][1] and CITY[1][0] < cy < CITY[1][1] and (x2 - x1) > 120:
            ax.text(cx, cy, f"{info['min']:.0f}-{info['max']:.0f}%", fontsize=7, ha='center', va='center',
                    color='black', clip_on=True)
    labels(ax, *CITY, 7.5)
    ax.legend(handles=[Patch(color=COL[k], label=k) for k in ('Ballas', 'Families', 'Vagos', 'Marabunta', 'Lost MC')],
              loc='lower left', fontsize=10)
fig.text(0.01, 0.02, "Shade = average share of the zone's street peds who are gang members; the % in each box is "
         "its lowest-highest across the day (higher at night). Stab City (Lost MC, 30-40%) is off this view, "
         "north by the Alamo Sea.", fontsize=10)
fig.savefig(OUT / 'gangs_zones.png', dpi=100, bbox_inches='tight')
plt.close(fig)

# ---- 2. hangout spots ------------------------------------------------------------------------------------
MARK = {0: ('o', 'Story mode and Online'), 1: ('^', 'Story mode only'), 2: ('s', 'Online only')}
for fname, (xlim, ylim), dot, ms, title in (
        ('gangs_spots.png', WHOLE, 0.12, 14, "Hand-placed gang scenario points (hangouts, dealers, gang cars)"),
        ('gangs_spots_city.png', CITY, 0.5, 26, "Hand-placed gang scenario points: Los Santos")):
    fig, ax = plt.subplots(figsize=(14, 14 * (ylim[1] - ylim[0]) / (xlim[1] - xlim[0])))
    base(ax, xlim, ylim, title, dot)
    outlines(ax)
    for mpsp, (m, _) in MARK.items():
        sel = [p for p in points if p['mpsp'] == mpsp and xlim[0] <= p['x'] <= xlim[1] and ylim[0] <= p['y'] <= ylim[1]]
        ax.scatter([p['x'] for p in sel], [p['y'] for p in sel], s=ms, marker=m,
                   c=[COL[p['gang']] for p in sel], edgecolors='black', linewidths=0.4, zorder=3)
    labels(ax, xlim, ylim, 7)
    present = sorted({p['gang'] for p in points}, key=lambda k: list(COL).index(k))
    h = [Patch(color=COL[k], label=f"{k} ({sum(1 for p in points if p['gang'] == k)})") for k in present]
    h += [Line2D([], [], marker=m, linestyle='', color='#777', markeredgecolor='black', label=l)
          for m, l in MARK.values()]
    ax.legend(handles=h, loc='upper left' if fname == 'gangs_spots.png' else 'lower left', fontsize=10)
    fig.savefig(OUT / fname, dpi=105, bbox_inches='tight')
    plt.close(fig)
print('done')
