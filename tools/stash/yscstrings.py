import re, sys
data = open(sys.argv[1], 'rb').read()
pat = re.compile(sys.argv[2]) if len(sys.argv) > 2 else None
seen = []
# script string table entries are NUL-terminated
for m in re.finditer(rb'(?<=\x00)[\x20-\x7e]{4,}(?=\x00)', data):
    s = m.group(0).decode()
    if not re.fullmatch(r'[A-Za-z][A-Za-z0-9_@\-\.~ :/\[\]#%,()\'!?]{3,}', s):
        continue
    if not re.search(r'[A-Za-z]{3}', s):
        continue
    if pat and not pat.search(s):
        continue
    if s not in seen:
        seen.append(s)
for s in seen:
    print(s)
