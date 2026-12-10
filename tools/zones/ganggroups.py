"""Every ped population group the game flags as a gang (POPGROUP_IS_GANG in popgroups.ymt) and its ped models.
Writes data/ganggroups.json: {group name: {flags, models}}. Group and model names the file only has as hashes
are named by trying the names popcycle.dat and ambientpedmodelsets.meta use, plus the game's gang ped models."""
import json
import re
from pathlib import Path

HERE = Path(__file__).parent
RAW = HERE / 'raw'
DATA = HERE / 'data'


def joaat(s):
    h = 0
    for c in s.lower().encode():
        h = (h + c) & 0xFFFFFFFF
        h = (h + (h << 10)) & 0xFFFFFFFF
        h ^= h >> 6
    h = (h + (h << 3)) & 0xFFFFFFFF
    h ^= h >> 11
    return (h + (h << 15)) & 0xFFFFFFFF


# candidate names: the groups popcycle.dat mixes in, every model the ambient model sets list, the gang ped models
cands = set(w.lower() for w in re.findall(r'\b([A-Za-z_]+)\s+\d\d\b', (RAW / 'popcycle.dat').read_text(errors='replace')))
cands |= {'gang_family', 'gang_vagos', 'gang_biker', 'gang_korean', 'gang_ballas', 'gang_salvadoran', 'gang_marabunta',
          'gang_aztecas', 'gang_chinese', 'gang_south_la'}
cands |= set(m.lower() for m in re.findall(r'<Name>([A-Za-z0-9_]+)</Name>',
                                          (RAW / 'ambientpedmodelsets.meta').read_text(errors='replace')))
for base in ('g_m_y_ballasout', 'g_m_y_ballaeast', 'g_m_y_ballaorig', 'g_f_y_ballas', 'g_m_y_famca', 'g_m_y_famdnf',
             'g_m_y_famfor', 'g_f_y_families', 'g_m_y_mexgoon', 'g_m_y_mexgang', 'g_f_y_vagos', 'g_m_y_salvaboss',
             'g_m_y_salvagoon', 'g_m_y_lost', 'g_f_y_lost', 'g_m_y_azteca', 'g_m_y_korean', 'g_m_y_korlieut',
             'g_m_m_armboss', 'g_m_m_armgoon', 'g_m_y_armgoon', 'g_m_m_armlieut', 'g_m_y_pologoon', 'g_m_y_strpunk',
             'g_m_m_chigoon', 'g_m_m_chiboss', 'g_m_m_chicold', 'g_m_m_korboss', 'g_m_m_mexboss', 'a_m_y_mexthug',
             'a_m_m_og_boss'):
    for i in range(1, 6):
        cands.add(f'{base}_0{i}')
named = {joaat(c): c for c in cands}


def name(h):
    return named.get(int(h[5:], 16), h) if h.startswith('hash_') else h


groups = {}
x = (RAW / 'popgroups.ymt.xml').read_text(errors='replace')
for gname, models, _, flags in re.findall(
        r'<Item>\s*<Name>([^<]*)</Name>\s*<models[^>]*>(.*?)</models>(.*?)<flags>([^<]*)</flags>', x, re.S):
    if 'IS_GANG' in flags:
        groups[name(gname)] = {'flags': flags.replace('POPGROUP_', ''),
                               'models': [name(h) for h in re.findall(r'<Name>(.*?)</Name>', models)]}
DATA.mkdir(exist_ok=True)
json.dump(groups, open(DATA / 'ganggroups.json', 'w'), indent=1)
for g, v in groups.items():
    print(f"{g:22s} {v['flags']:28s} {', '.join(v['models'])}")
