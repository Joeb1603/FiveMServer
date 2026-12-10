"""Per zone: which population schedule it uses (zonebind spName/mpName = joaat of a popcycle schedule name),
and how much of that schedule's ped mix is gang groups. Writes gangs.json."""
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


# ---- popcycle schedules: name -> list of 12 slots of {group: pct}
sched = {}
text = (RAW / 'popcycle.dat').read_text(errors='replace')
for block in re.findall(r'POP_SCHEDULE:\s*\n(.*?)END_POP_SCHEDULE', text, re.S):
    lines = [l for l in block.splitlines() if l.strip() and not l.strip().startswith('//')]
    name = lines[0].strip()
    slots = []
    for l in lines[1:]:
        if ' peds ' not in l:
            continue
        peds = l.split(' peds ', 1)[1].split(' cars ', 1)[0].split()
        slots.append({peds[i]: int(peds[i + 1]) for i in range(0, len(peds) - 1, 2)})
    sched[name] = slots
byhash = {joaat(n): n for n in sched}
bylower = {n.lower(): n for n in sched}

# ---- zones -> schedule
xml = (RAW / 'zonebind.ymt.xml').read_text()
zone_sched = {}
unmatched = set()
for item in re.findall(r'<Item>(.*?)</Item>', xml, re.S):
    zid = re.search(r'<zoneName>(.*?)</zoneName>', item).group(1).upper()
    out = {}
    for f in ('spName', 'mpName'):
        v = re.search(rf'<{f}>(.*?)</{f}>', item).group(1)
        if v.startswith('hash_'):
            n = byhash.get(int(v[5:], 16))
            if n is None:
                unmatched.add(v)
            out[f] = n
        else:
            out[f] = bylower.get(v.lower())
            if out[f] is None:
                unmatched.add(v)
    zone_sched[zid] = out


def is_gang(g):
    return 'gang' in g.lower()


def gang_summary(name):
    slots = sched.get(name) or []
    if not slots:
        return None
    per = []
    groups = {}
    for s in slots:
        tot = sum(s.values()) or 1
        gs = {g: v for g, v in s.items() if is_gang(g)}
        per.append(100.0 * sum(gs.values()) / tot)
        for g, v in gs.items():
            groups[g] = groups.get(g, 0) + v / len(slots)
    return {'avg': sum(per) / len(per), 'max': max(per), 'min': min(per), 'slots': per,
            'groups': {g: round(v, 1) for g, v in sorted(groups.items(), key=lambda kv: -kv[1]) if v > 0}}


summ = {n: gang_summary(n) for n in sched}
json.dump({'zone_sched': zone_sched, 'sched_gangs': summ}, open(DATA / 'gangs.json', 'w'), indent=1)
print('schedules', len(sched), 'unmatched hashes', sorted(unmatched)[:10])
diff = sum(1 for z in zone_sched.values() if z['spName'] != z['mpName'])
print('zones with different SP/MP schedule:', diff)
for n, s in sorted(summ.items(), key=lambda kv: -(kv[1] or {'avg': 0})['avg']):
    if s and s['max'] > 0:
        print(f"{n:28s} avg {s['avg']:5.1f}%  min {s['min']:4.0f} max {s['max']:4.0f}  {s['groups']}")
