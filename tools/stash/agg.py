import json, os, collections
HERE = os.path.dirname(os.path.abspath(__file__))
D = json.load(open(os.path.join(HERE, 'decoded.json')))
inside = lambda p: p and 830 < p[0] < 870 and -3020 < p[1] < -2980 and p[2] < -40
allped, allwpn, allprop, allveh, allscen = collections.Counter(), collections.Counter(), collections.Counter(), collections.Counter(), collections.Counter()
pedbits, propbits, vehbits = collections.Counter(), collections.Counter(), collections.Counter()
rows = []
for L in D:
    g = [p for p in L['peds'] if inside(p['pos'])]
    a = [p for p in L['peds'] if not inside(p['pos'])]
    for p in L['peds']:
        allped[p['model']] += 1; allwpn[p['weapon']] += 1
        for b in p['bits']: pedbits[b] += 1
        if p['scenario']: allscen[p['scenario']] += 1
    for p in L['props']:
        allprop[p['model']] += 1
        for b in p['bits']: propbits[b] += 1
    for v in L['vehicles']:
        allveh[v['model']] += 1
        for b in v['bits']: vehbits[b] += 1
    tag = {t: p for p in L['props'] for t in (p['tag'] or [])}
    safe = tag.get('Safe'); code = tag.get('Safe Code'); drugs = tag.get('Drugs')
    out = L['portals'][0]
    rows.append(dict(n=L['n'], door=out['pos'], dhead=out['head'], var=L['interior_var'], guards=len(g),
                     gmodels=sorted(set(p['model'] for p in g)), gw=[p['weapon'] for p in g], dr=sorted(set(p['defrad'] for p in g)),
                     amb=len(a), amodels=sorted(set(p['model'] for p in a)), aw=[p['weapon'] for p in a],
                     vehs=[v['model'] for v in L['vehicles']], vehpos=L['vehicles'][0]['pos'] if L['vehicles'] else None,
                     safe=safe and (safe['pos'], safe['head']), code=code and code['model'], codepos=code and code['pos'],
                     ambush=L['ambush'], leave=L['leave_area'], nprops=len(L['props']), time=L['time_limit_min'],
                     inner_portal=L['portals'][1]['pos'] if len(L['portals']) > 1 else None,
                     scen=[p['scenario'] for p in g], props=sorted(set(p['model'] for p in L['props']))))
for r in rows:
    print(json.dumps(r))
print()
print('PEDS', allped.most_common()); print('WPN', allwpn.most_common()); print('VEH', allveh.most_common()); print('SCEN', allscen.most_common())
print('PROPS', len(allprop), allprop.most_common())
print('PEDBITS', pedbits.most_common()); print('PROPBITS', propbits.most_common()); print('VEHBITS', vehbits.most_common())
print('OTHER KEYS', collections.Counter(k for L in D for k in L['other_keys']))
