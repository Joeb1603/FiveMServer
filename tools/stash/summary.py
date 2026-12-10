import json, os, sys, collections
HERE = os.path.dirname(os.path.abspath(__file__))
D = json.load(open(os.path.join(HERE, 'decoded.json')))
which = [int(x) for x in sys.argv[1:]] or None
for L in D:
    if which and L['n'] not in which:
        continue
    print(f"=== {L['n']} {L['name']} int={L['interior']} var={L['interior_var']} time={L['time_limit_min']} disp={L['timer_display']} wanted={L['wanted']} other={L['other_keys']}")
    for p in L['portals']:
        print('  portal', p['i'], p['pos'], p['head'], 'link', p['link'], p['bits'])
    for p in L['peds']:
        print('  ped', p['i'], p['model'], p['weapon'], p['pos'], round(p['head'] or 0, 1), 'veh', p['veh'], 'seat', p['seat'], p['scenario'], 'grp', p['grp'], 'mv', p['mvmt'], 'mrd', p['react'], 'sr', p['seeing'], 'sa', p['angle'], 'hr', p['hearing'], 'dr', p['defrad'], p['bits'])
    for v in L['vehicles']:
        print('  veh', v['i'], v['model'], v['pos'], v['head'], 'col', v['col'], v['bits'])
    for p in L['props']:
        print('  prop', p['i'], p['model'], p['pos'], (p['rot'] or [0,0,0])[:2], round(p['head'] or 0, 1), p['tag'] or '', p['bits'])
    print('  ambush', L['ambush'])
    print('  leave', L['leave_area'], 'ta', L['trigger_area'])
    print('  takeout', L['take_out'])
    print('  groups', L['ped_groups'], 'scen', L['scenarios'], 'anims', L['anims'])
