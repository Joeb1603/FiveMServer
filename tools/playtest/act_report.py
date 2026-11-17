"""Summarise act_sweep results per apartment: activities, bed, shower, wardrobe, TV, radio, mess."""
from pathlib import Path
import json, sys
for l in (Path(__file__).with_name('out') / 'act_sweep' / 'results.jsonl').open(encoding='utf-8'):
    r = json.loads(l)
    print('== property', r['property'], 'enter', r.get('enter'), r.get('fatal'), r.get('log'))
    a = r.get('acts') or {}
    print('props', a.get('props'), 'mess', a.get('mess'))
    for x in a.get('runs', []):
        m = x.get('mid') or {}
        print(' ', x['name'], 'help', x.get('helpBefore'), 'start', x.get('started'), 'end', x.get('ended'), 'midAtt', m.get('att'), 'second', (x.get('second') or {}).get('running'), 'drunk', (x.get('end') or {}).get('drunk'))
    for k, v in (r.get('rest') or {}).items():
        print(' ', k, {kk: (vv if kk not in ('mid', 'end') else (vv or {}).get('rest')) for kk, vv in v.items()})
    print('  tv', r.get('tv')); print('  radio', r.get('radio')); print('  messAfter', r.get('messAfter'))
