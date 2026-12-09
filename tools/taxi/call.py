"""Call Downtown Cab Co. with real keys: phone out (Up), cursor to Contacts, Enter, Enter on the first contact.

The home cursor is read back through devexec after each press (it is remembered between uses).
Usage: python tools/taxi/call.py [--row N]   (N = the contact's row, 0 = first)
"""
import json
import subprocess
import sys

ROOT = 'G:/coding/FiveM/tools/fivem/'


def dev(lua):
    out = subprocess.run([sys.executable, ROOT + 'devexec.py', lua], capture_output=True, text=True).stdout
    return json.loads(out[out.index('{'):])['values'][0]


def press(*keys):
    subprocess.run([sys.executable, ROOT + 'input.py', *keys], capture_output=True)


def cursor():
    return dev('return exports.pd_phone:devState().cursor')


row = int(sys.argv[sys.argv.index('--row') + 1]) if '--row' in sys.argv else 0
if dev("return exports.pd_phone:devState().state") != 'up':
    press('up', 'wait:1200')
for _ in range(6):
    c = cursor()
    if c == 2:
        break
    press('up' if c > 2 else 'right', 'wait:300')
assert cursor() == 2, 'cursor not on Contacts'
press('enter', 'wait:1000')
for _ in range(row):
    press('down', 'wait:250')
press('enter')
print('called')
