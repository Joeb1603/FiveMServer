import json, os
from collections import Counter
HERE = os.path.dirname(os.path.abspath(__file__))
rows = [json.loads(l.lstrip('﻿')) for l in open(os.path.join(HERE, 'agg.txt'), encoding='utf-8-sig') if l.lstrip('﻿').startswith('{')]
zones = json.load(open(os.path.join(HERE, 'zones.json')))
ZN = {'Paleto': 'Paleto Bay', 'CMSW': 'Chiliad Mtn State Wilderness', 'GrapeS': 'Grapeseed', 'SanChia': 'San Chianski Mtn Range',
      'Galfish': 'Galilee', 'Alamo': 'Alamo Sea', 'Sandy': 'Sandy Shores', 'Desrt': 'Grand Senora Desert', 'Harmo': 'Harmony',
      'Zancudo': 'Zancudo River', 'Greatc': 'Great Chaparral', 'CHU': 'Chumash', 'DTVine': 'Downtown Vinewood', 'WVine': 'West Vinewood',
      'Rockf': 'Rockford Hills', 'Alta': 'Alta', 'Mirr': 'Mirror Park', 'Koreat': 'Little Seoul', 'Vesp': 'Vespucci',
      'STRAW': 'Strawberry', 'Cypre': 'Cypress Flats', 'Murri': 'Murrieta Heights', 'Banning': 'Banning', 'LosPuer': 'La Puerta'}
GANG = [('lost', 'The Lost MC'), ('hillbilly', 'Hillbillies'), ('acult', 'Altruist cult'), ('hippi', 'Hippies'), ('hippy', 'Hippies'),
        ('armgoon', 'Armenian mob'), ('ballaorig', 'Ballas'), ('ballas', 'Ballas'), ('mexgoon', 'Vagos'), ('vagos', 'Vagos'), ('korean', 'Korean mob'),
        ('chigoon', 'Triads'), ('famca', 'Families'), ('pros', 'Merryweather-style mercs'), ('salton', 'Hillbillies')]
def gang(models):
    g = []
    for m in models:
        for k, v in GANG:
            if k in m and v not in g:
                g.append(v); break
    return ' / '.join(g)
w = lambda l: ', '.join(f'{k}{" x"+str(c) if c > 1 else ""}' for k, c in Counter(x.replace('weapon_', '') for x in l).items())
print('| # | Area (map zone) | Door (x, y, z) / heading | Style | Gang | Guard models | Guard weapons | Safe (x, y; z -50) / heading | Code note | Ambush (peds, vehicles) | Props |')
print('|---|---|---|---|---|---|---|---|---|---|---|')
for r in rows:
    z = zones[str(r['n'])]
    area = ZN.get(z[0], z[0]) if z else '?'
    d = r['door']
    s = r['safe']
    code = r['code'].replace('xm3_prop_xm3_code_', '').replace('_', '-') if r['code'] else '-'
    print(f"| {r['n']} | {area} | {d[0]:.1f}, {d[1]:.1f}, {d[2]:.1f} / {r['dhead']:.0f} | {r['var']+1} | {gang(r['gmodels'])} | {', '.join(r['gmodels'])} | {w(r['gw'])} | {s[0][0]:.1f}, {s[0][1]:.1f} / {s[1]:.0f} | {code} | {r['amb']} ({', '.join(r['amodels'])}; {w(r['aw'])}); {', '.join(r['vehs'])} | {r['nprops']} |")
