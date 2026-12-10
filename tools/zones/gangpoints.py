"""Every hand-placed scenario point whose peds are a gang's (by model set, or by a gang-only scenario type).
Writes gangpoints.json: [{x, y, gang, set, type, mpsp, t0, t1}]."""
import collections
import json
import re
from pathlib import Path

HERE = Path(__file__).parent
RAW = HERE / 'raw'     # game files from fetch.ps1 (gitignored)
DATA = HERE / 'data'   # what gangs.py / gangpoints.py work out (committed)


def joaat(s):
    h = 0
    for c in s.lower().encode():
        h = (h + c) & 0xFFFFFFFF
        h = (h + (h << 10)) & 0xFFFFFFFF
        h ^= h >> 6
    h = (h + (h << 3)) & 0xFFFFFFFF
    h ^= h >> 11
    return (h + (h << 15)) & 0xFFFFFFFF


# model set name -> its ped models
msets = {}
amb = (RAW / 'ambientpedmodelsets.meta').read_text(errors='replace')
for name, body in re.findall(r'<Item[^>]*>\s*<Name>([^<]+)</Name>\s*<Models>(.*?)</Models>', amb, re.S):
    msets[name] = re.findall(r'<Name>([^<]+)</Name>', body)
pg = json.loads((DATA / 'ganggroups.json').read_text())   # ganggroups.py
for n, v in pg.items():
    msets.setdefault(n, v['models'])   # an unnamed group (hash_...) never matches a point's set name, which is a hash too
byhash = {joaat(n): n for n in msets}

# scenario type names (for the readout)
types = set(re.findall(r'<Name>([A-Z0-9_]+)</Name>', (RAW / 'scenarios.meta').read_text(errors='replace')))
typehash = {joaat(t): t for t in types}

GANG_OF = [('ballas', 'Ballas'), ('balla', 'Ballas'), ('fam', 'Families'), ('og_boss', 'Families'),
           ('mexgoon', 'Vagos'), ('azteca', 'Vagos'), ('mexboss', 'Vagos'), ('mexthug', 'Vagos'), ('vagos', 'Vagos'),
           ('salva', 'Marabunta'), ('lost', 'Lost MC'), ('korean', 'Korean'), ('korlieut', 'Korean'),
           ('korboss', 'Korean'), ('chigoon', 'Triads'), ('chiboss', 'Triads'), ('armgoon', 'Armenian'),
           ('armboss', 'Armenian'), ('armlieut', 'Armenian'), ('strpunk', 'Street punks'), ('pologoon', 'Aztecas')]


def gang_of_models(models):
    c = collections.Counter()
    for m in models:
        m = m.lower()
        if not m.startswith('g_') and 'og_boss' not in m and 'mexthug' not in m:
            continue
        for k, g in GANG_OF:
            if k in m:
                c[g] += 1
                break
    return c.most_common(1)[0][0] if c else None


def resolve(table, h):
    if h.startswith('hash_'):
        return table.get(int(h[5:], 16), h)
    return h


points = []
unknown_sets = collections.Counter()
for f in sorted((RAW / 'scen').glob('*.ymt.xml')):
    x = f.read_text(errors='replace')
    tnames = re.findall(r'<Item>([^<]+)</Item>', re.search(r'<TypeNames>(.*?)</TypeNames>', x, re.S).group(1))
    snames = re.findall(r'<Item>([^<]+)</Item>', re.search(r'<PedModelSetNames>(.*?)</PedModelSetNames>', x, re.S).group(1))
    for it in re.findall(r'<Item>\s*<iType value="(\d+)" />\s*<ModelSetId value="(\d+)" />(.*?)</Item>', x, re.S):
        ti, mi, rest = int(it[0]), int(it[1]), it[2]
        sname = snames[mi] if mi < len(snames) else 'none'
        sname = resolve(byhash, sname)
        tname = resolve(typehash, tnames[ti]) if ti < len(tnames) else '?'
        gang = None
        if sname != 'none':
            if sname in msets:
                gang = gang_of_models(msets[sname])
            else:
                unknown_sets[sname] += 1
        if not gang:
            continue
        pos = re.search(r'<vPositionAndDirection x="([-\d.]+)" y="([-\d.]+)"', rest)
        mpsp = int(re.search(r'<uAvailableInMpSp value="(\d+)"', rest).group(1))
        t0 = int(re.search(r'<iTimeStartOverride value="(\d+)"', rest).group(1))
        t1 = int(re.search(r'<iTimeEndOverride value="(\d+)"', rest).group(1))
        flags = (re.search(r'<Flags>([^<]*)</Flags>', rest) or [None, ''])[1]
        points.append({'x': float(pos.group(1)), 'y': float(pos.group(2)), 'gang': gang, 'set': sname,
                       'type': tname, 'mpsp': mpsp, 't0': t0, 't1': t1, 'file': f.name.split('.')[0],
                       'flags': flags})

json.dump(points, open(DATA / 'gangpoints.json', 'w'), indent=0)
print('gang points', len(points))
print(collections.Counter(p['gang'] for p in points))
print('mpsp', collections.Counter(p['mpsp'] for p in points))
print('sets', collections.Counter(p['set'] for p in points).most_common(20))
print('types', collections.Counter(p['type'] for p in points).most_common(12))
print('files', collections.Counter(p['file'] for p in points).most_common(15))
print('unresolved sets', unknown_sets.most_common(8))
