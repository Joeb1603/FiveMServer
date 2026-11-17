"""Bed timing (inside an apartment): bed_timing.py <side>. Gets in with E, presses right mouse as soon as the get-out
help shows, prints when it showed and when the player was up again."""
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/clothing")]
import live  # noqa: E402

INPUT = str(ROOT / "tools/fivem/input.py")
side = int(sys.argv[1])
live.lua(f"exports.pd_property:devRest('bed', {side}) Wait(800) return true", target="first")
subprocess.run([sys.executable, INPUT, "e:200"], capture_output=True)
t0 = time.time()
pressed = None
s = None
while time.time() - t0 < 60:
    s = live.lua("return {exports.pd_property:devRest().stage, IsHelpMessageBeingDisplayed()}", target="first")
    st, helpon = (s.get("1"), s.get("2")) if isinstance(s, dict) else (s[0], s[1])
    if pressed is None and st == "bed" and helpon and time.time() - t0 > 1.5:
        pressed = round(time.time() - t0, 1)
        subprocess.run([sys.executable, INPUT, "rmb"], capture_output=True)
    if pressed and st == "idle":
        print("help/pressed at", pressed, "idle at", round(time.time() - t0, 1))
        break
    time.sleep(0.4)
else:
    print("timeout; pressed", pressed, s)
