import json, os
HERE = os.path.dirname(os.path.abspath(__file__))
boxes = []
for line in open(os.path.join(HERE, '..', 'zones', 'raw', 'popzone.ipl'), encoding='latin-1'):
    p = [x.strip() for x in line.split(',')]
    if len(p) >= 8 and p[0] != 'zone':
        try:
            x1, y1, z1, x2, y2, z2 = map(float, p[1:7])
        except ValueError:
            continue
        boxes.append((min(x1, x2), min(y1, y2), min(z1, z2), max(x1, x2), max(y1, y2), max(z1, z2), p[7]))
rows = [json.loads(l.lstrip('﻿')) for l in open(os.path.join(HERE, 'agg.txt'), encoding='utf-8-sig') if l.lstrip('﻿').startswith('{')]
out = {}
for r in rows:
    x, y, z = r['door']
    hits = [b for b in boxes if b[0] <= x <= b[3] and b[1] <= y <= b[4] and True]
    hits.sort(key=lambda b: (b[3]-b[0]) * (b[4]-b[1]))
    out[r['n']] = [h[6] for h in hits]
    print(r['n'], r['door'], [h[6] for h in hits])
json.dump(out, open(os.path.join(HERE, 'zones.json'), 'w'))
print(','.join(sorted({v for vs in out.values() for v in vs})))


