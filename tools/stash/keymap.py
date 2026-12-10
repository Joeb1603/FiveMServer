import re, sys
src = r'G:\coding\FiveM\stuff-for-claude\GTAV Source\script\dev_ng\multiplayer\include\public\Freemode_Content_Generics\fm_content_generic_structs_shared_output.sch'
lines = open(src, encoding='latin-1').read().splitlines()[12:2690]
# dict var -> (parent var, key)
dicts = {'dfdsPlacementData': ('', '')}
arrays = {}
out = {}
for ln in lines:
    m = re.search(r'SAFE_DATADICT_GET_DICT\((\w+),(\w+),"(\w+)"\)', ln)
    if m:
        dicts[m.group(1)] = (m.group(2), m.group(3)); continue
    m = re.search(r'(\w+)\s*=\s*DATADICT_GET_ARRAY\((\w+),\s*(.+?)\)\s*$', ln)
    if m:
        arrays[m.group(1).split('[')[0]] = (m.group(2), m.group(3)); continue
    m = re.search(r'(sPlacementData\.[\w\.\[\]]+)\s*=\s*(.*)', ln)
    if m:
        rhs = m.group(2)
        var = re.search(r'(dfa\w+|dfd\w+)', rhs)
        key = re.search(r'"(\w+)"', rhs)
        field = re.sub(r'\[\w+\]', '[]', m.group(1))
        out.setdefault(field, set()).add((var.group(1) if var else '', key.group(1) if key else ''))

def path(d):
    p = []
    while d in dicts and dicts[d][1]:
        p.append(dicts[d][1]); d = dicts[d][0]
    return '/'.join(reversed(p))

for field, s in out.items():
    for var, key in s:
        if var.startswith('dfas'):
            base = var
            parent, k = arrays.get(base, ('?', '?'))
            print(f'{path(parent)}/{k.strip(chr(34))}\t{field}')
        else:
            print(f'{path(var)}/{key}\t{field}')

