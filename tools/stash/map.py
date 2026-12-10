"""The 25 daily stash houses on the road map, coloured by the gang guarding them (from loctable.md). Writes map.png."""
import sys
from pathlib import Path

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import Patch

HERE = Path(__file__).parent
Z = HERE.parent / 'zones' / 'raw'   # tools/zones/fetch.ps1 makes roads.csv
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE
rows = []
for line in (HERE / 'loctable.md').read_text(encoding='utf-8-sig').splitlines()[2:]:
    c = [s.strip() for s in line.strip('|').split('|')]
    if len(c) < 5:
        continue
    x, y = map(float, c[2].split('/')[0].split(',')[:2])
    rows.append((int(c[0]), c[1], x, y, c[4].replace('Merryweather-style mercs', 'Mercenaries (mp_g_m_pros_01)')))
roads = [tuple(map(float, l.split(',')[:2])) for l in (Z / 'roads.csv').read_text().splitlines()[1:] if l]
COL = {'The Lost MC': '#444444', 'Hillbillies': '#a0522d', 'Altruist cult': '#7f8c8d', 'Hippies': '#e84393',
       'Armenian mob': '#e67e22', 'Mercenaries (mp_g_m_pros_01)': '#1f4e79', 'Ballas': '#8e44ad', 'Vagos': '#f1c40f', 'Korean mob': '#e74c3c',
       'Triads': '#c0392b', 'Families': '#27ae60'}
fig, ax = plt.subplots(figsize=(12, 15))
ax.set_facecolor('#dfe8ef')
ax.scatter([r[0] for r in roads], [r[1] for r in roads], s=0.15, c='#9aa3ab', linewidths=0, rasterized=True)
for n, area, x, y, gang in rows:
    ax.scatter([x], [y], s=150, c=COL.get(gang, '#1f77b4'), edgecolors='black', linewidths=1, zorder=3)
    ax.annotate(f'{n} {area}', (x, y), xytext=(8, 4), textcoords='offset points', fontsize=8,
                bbox=dict(boxstyle='round,pad=0.15', fc='white', ec='none', alpha=0.8), zorder=4)
ax.set_xlim(-3700, 4300)
ax.set_ylim(-3700, 7800)
ax.set_aspect('equal')
ax.set_xticks([])
ax.set_yticks([])
for s in ax.spines.values():
    s.set_visible(False)
ax.set_title("GTA Online's 25 daily stash houses, by the gang guarding them", fontsize=14, loc='left')
gangs = sorted({r[4] for r in rows})
ax.legend(handles=[Patch(color=COL.get(g, '#1f77b4'), label=f"{g} ({sum(1 for r in rows if r[4] == g)})")
                   for g in gangs], loc='upper left', fontsize=10)
fig.savefig(OUT / 'map.png', dpi=100, bbox_inches='tight')
print(len(rows), gangs)
