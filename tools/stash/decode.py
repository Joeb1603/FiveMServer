"""Decode the 25 Daily_Stash_House placement files into readable JSON (decoded.json) and a text dump (decoded.txt).
Hash names come from game archive file names (gamefiles.txt) and tokens of Rockstar's script tree (srcnames.txt)."""
import json, re, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = r'G:\coding\FiveM\stuff-for-claude\GTAV Source\script\dev_ng\multiplayer\include\public\Freemode_Content_Generics\fm_content_generic_structs_shared.sch'

def joaat(text):
    h = 0
    for ch in text.lower().encode('utf-8'):
        h = (h + ch) & 0xFFFFFFFF
        h = (h + (h << 10)) & 0xFFFFFFFF
        h ^= h >> 6
    h = (h + (h << 3)) & 0xFFFFFFFF
    h ^= h >> 11
    h = (h + (h << 15)) & 0xFFFFFFFF
    return h

files = [json.load(open(os.path.join(HERE, 'raw', f'daily_stash_house_{n}_00.ugc'), encoding='utf-8'))['mission'] for n in range(1, 26)]

# every hash we need a name for
want = set()
def collect(m):
    for key in (('pd', 'pds', 'mn'), ('pd', 'pds', 'wpn'), ('pp', 'prps', 'mn'), ('vh', 'veh', 'mn')):
        o = m
        for k in key:
            o = o.get(k, {}) if isinstance(o, dict) else {}
        for v in (o if isinstance(o, list) else []):
            if v not in (0, -1):
                want.add(v & 0xFFFFFFFF)
for m in files:
    collect(m)

names = {}
cache = os.path.join(HERE, 'hashnames.json')
if os.path.exists(cache):
    names = {int(k): v for k, v in json.load(open(cache)).items()}
missing = want - set(names)
if missing:
    cands = set()
    for line in open(os.path.join(HERE, 'raw', 'gamefiles.txt'), encoding='utf-8-sig', errors='ignore'):
        b = line.strip().replace('\\', '/').split('/')[-1]
        if '.' in b:
            cands.add(b.rsplit('.', 1)[0].lower())
    for line in open(os.path.join(HERE, 'raw', 'srcnames.txt'), encoding='utf-8', errors='ignore'):
        cands.add(line.strip())
    for c in cands:
        h = joaat(c)
        if h in missing and h not in names:
            names[h] = c
    json.dump({str(k): v for k, v in names.items()}, open(cache, 'w'), indent=0)

def nm(h):
    if h in (0, -1):
        return None
    return names.get(h & 0xFFFFFFFF, f'0x{h & 0xFFFFFFFF:08X}')

# enums for bitsets
text = open(SRC, encoding='latin-1').read()
def enum(name):
    m = re.search(r'ENUM ' + name + r'\b(.*?)ENDENUM', text, re.S)
    out, i = {}, 0
    for line in m.group(1).splitlines():
        line = line.split('//')[0].strip().rstrip(',')
        if not line:
            continue
        mm = re.match(r'(\w+)\s*(?:=\s*(-?\w+))?', line)
        if not mm:
            continue
        if mm.group(2):
            try:
                i = int(mm.group(2), 0)
            except ValueError:
                i = out.get(mm.group(2), i)
        out[mm.group(1)] = i
        i += 1
    return {v: k for k, v in out.items()}
E = {k: enum(k) for k in ('ePROP_DATA_BITSET', 'ePED_DATA_BITSET', 'eVEHICLE_DATA_BITSET', 'ePORTAL_DATA_BITSET', 'eDATA_BITSET', 'FMC_MISSION_INTERIOR')}

def bits(arrays, en):
    out = []
    for word, v in enumerate(arrays):
        v &= 0xFFFFFFFF
        for b in range(32):
            if v >> b & 1:
                out.append(E[en].get(word * 32 + b, f'bit{word*32+b}'))
    return out

def g(m, *path, default=None):
    o = m
    for k in path:
        if not isinstance(o, dict) or k not in o:
            return default
        o = o[k]
    return o

def vec(v):
    return [round(v['x'], 3), round(v['y'], 3), round(v['z'], 3)] if isinstance(v, dict) else None

def bsarrays(d, prefix, i):
    out = []
    w = 0
    while f'{prefix}{w}' in d:
        a = d[f'{prefix}{w}']
        out.append(a[i] if i < len(a) else 0)
        w += 1
    return out

result = []
for n, m in enumerate(files, 1):
    loc = {'n': n, 'name': m.get('fmnm')}
    loc['interior'] = [E['FMC_MISSION_INTERIOR'].get(t, t) for t in g(m, 'inte', 'int', 'typ', default=[]) if t != -1]
    loc['interior_var'] = (g(m, 'inte', 'int', 'var', default=[0]) or [0])[0]
    loc['time_limit_min'] = g(m, 'modt', 'time'); loc['timer_display'] = g(m, 'modt', 'disp')
    loc['wanted'] = g(m, 'want')
    loc['fmbs'] = bits([x for x in [m.get('fmbs')] if x is not None], 'eDATA_BITSET') if 'fmbs' in m else []
    # portals
    port = m.get('port', {})
    ports = []
    for i, p in enumerate(port.get('pos', [])):
        if not p or (p['x'] == 0 and p['y'] == 0):
            continue
        ports.append({'i': i, 'pos': vec(p), 'head': (port.get('head') or [0]*10)[i], 'link': (port.get('plnkp') or [-1]*10)[i],
                      'bits': bits(bsarrays(port, 'ibs', i), 'ePORTAL_DATA_BITSET'),
                      'warps': [vec(port[f'wrpc{k}'][i]) for k in range(8) if f'wrpc{k}' in port and i < len(port[f'wrpc{k}'])]})
    loc['portals'] = ports
    # peds
    pds = g(m, 'pd', 'pds', default={})
    scen = g(m, 'sro', 'name', default=[])
    peds = []
    for i in range(g(m, 'pd', 'num', default=0)):
        def at(k, d=None):
            a = pds.get(k)
            return a[i] if isinstance(a, list) and i < len(a) else d
        si = at('scen', -1)
        peds.append({'i': i, 'model': nm(at('mn', 0)), 'pos': vec(at('pos')), 'head': at('head'), 'weapon': nm(at('wpn', 0)),
                     'veh': at('veh', -1), 'seat': at('st'), 'scenario': scen[si] if si is not None and 0 <= si < len(scen) else None,
                     'anim': at('anim'), 'grp': at('grp'), 'mvmt': at('mvmt'), 'react': at('mrd'), 'seeing': at('sr'), 'angle': at('sa'),
                     'hearing': at('hr'), 'defrad': at('dr'), 'int': at('int'), 'bits': bits(bsarrays(pds, 'bs', i) or bsarrays(pds, 'bsa', i), 'ePED_DATA_BITSET')})
    loc['peds'] = peds
    loc['ped_groups'] = g(m, 'pd', 'grp')
    # vehicles
    vh = g(m, 'vh', 'veh', default={})
    vehs = []
    for i in range(g(m, 'vh', 'num', default=0)):
        def at(k, d=None):
            a = vh.get(k)
            return a[i] if isinstance(a, list) and i < len(a) else d
        vehs.append({'i': i, 'model': nm(at('mn', 0)), 'pos': vec(at('pos')), 'head': at('head'), 'col': at('col'), 'int': at('int'),
                     'bits': bits(bsarrays(vh, 'bsa', i), 'eVEHICLE_DATA_BITSET')})
    loc['vehicles'] = vehs
    # props
    pp = g(m, 'pp', 'prps', default={})
    tags = g(m, 'tags', 'tag', default={})
    tagof = {}
    for t, tid, tn in zip(tags.get('typ', []), tags.get('id', []), tags.get('name', [])):
        if t == 2:
            tagof.setdefault(tid, []).append(tn)
    props = []
    for i in range(g(m, 'pp', 'num', default=0)):
        def at(k, d=None):
            a = pp.get(k)
            return a[i] if isinstance(a, list) and i < len(a) else d
        props.append({'i': i, 'model': nm(at('mn', 0)), 'pos': vec(at('pos')), 'rot': vec(at('rot')), 'head': at('head'), 'int': at('int'),
                      'tag': tagof.get(i), 'bits': bits(bsarrays(pp, 'bsa', i), 'ePROP_DATA_BITSET')})
    loc['props'] = props
    loc['tags'] = [(t, tid, tn) for t, tid, tn in zip(tags.get('typ', []), tags.get('id', []), tags.get('name', []))]
    loc['ambush'] = m.get('amb')
    loc['leave_area'] = [(vec(p), r) for p, r in zip(g(m, 'la', 'pos', default=[]), g(m, 'la', 'rad', default=[])) if r]
    loc['trigger_area'] = g(m, 'ta')
    loc['custom_spawns'] = [(vec(p), h) for p, h in zip(g(m, 'cst', 'csts', 'vcst', default=[]), g(m, 'cst', 'csts', 'hcst', default=[]))][:g(m, 'cst', 'num', default=0)]
    loc['take_out'] = m.get('tot')
    loc['scenarios'] = scen
    loc['anims'] = m.get('anims')
    loc['other_keys'] = sorted(k for k in m if k not in ('port', 'pd', 'vh', 'pp', 'tags', 'amb', 'la', 'ta', 'cst', 'tot', 'sro', 'anims', 'inte', 'modt', 'fmnm', 'chpts', 'want'))
    result.append(loc)

json.dump(result, open(os.path.join(HERE, 'decoded.json'), 'w'), indent=1)
print('unresolved:', sorted(f'0x{h:08X}' for h in want if h not in names))
