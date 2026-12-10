import json, sys
p = sys.argv[1]
d = json.load(open(p, encoding='utf-8'))

def trim(a):
    def empty(v):
        return v in (0, 0.0, -1, -1.0, '', None, {}, []) or (isinstance(v, dict) and all(x in (0, 0.0) for x in v.values()))
    n = len(a)
    while n and empty(a[n-1]):
        n -= 1
    return a[:n], len(a)

def walk(o, path):
    if isinstance(o, dict):
        if not o:
            return
        for k, v in o.items():
            walk(v, path + '/' + k)
    elif isinstance(o, list):
        t, n = trim(o)
        if not t:
            return
        if any(isinstance(x, list) for x in t):
            for i, x in enumerate(t):
                walk(x, f'{path}[{i}]')
            return
        print(f'{path} ({len(t)}/{n}): {json.dumps(t)}')
    else:
        print(f'{path}: {o}')

walk(d, '')
