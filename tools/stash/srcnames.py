"""Collect identifier tokens from Rockstar's script tree (candidates for hash names) -> srcnames.txt"""
import os, re
root = r'G:\coding\FiveM\stuff-for-claude\GTAV Source\script\dev_ng'
tok = re.compile(rb'[A-Za-z_][A-Za-z0-9_@]{2,60}')
seen = set()
for dp, dn, fn in os.walk(root):
    for f in fn:
        if not f.lower().endswith(('.sch', '.sc', '.txt', '.xml', '.meta')):
            continue
        try:
            data = open(os.path.join(dp, f), 'rb').read()
        except OSError:
            continue
        for m in tok.findall(data):
            seen.add(m.lower())
        for m in re.findall(rb'"([^"\r\n]{2,80})"', data):
            seen.add(m.lower())
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'raw', 'srcnames.txt'), 'wb') as o:
    o.write(b'\n'.join(sorted(seen)))
print(len(seen))
