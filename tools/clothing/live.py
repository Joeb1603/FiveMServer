"""Fast calls into the connected game client for the clothing audits (audit.py, holes.py).

Same transport as tools/fivem (the pd_devbridge inbox), without rcon.py's wait for log lines, so a
dress-and-photograph round trip takes about two seconds instead of five.
"""
import base64
import io
import json
import sys
import time
import uuid
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
BRIDGE = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_devbridge"
INBOX = BRIDGE / "inbox.txt"
RESULTS = BRIDGE / "results"
SNIPPETS = ROOT / "tools" / "fivem" / "snippets"


class LiveError(Exception):
    pass


def _send(command: str) -> None:
    if not INBOX.exists():
        raise LiveError("pd_devbridge inbox missing: is the server running with `set pd_devbridge true`?")
    with open(INBOX, "a", encoding="utf-8", newline="\n") as f:
        f.write(command.replace("\n", " ") + "\n")
    deadline = time.time() + 5
    while INBOX.stat().st_size and time.time() < deadline:  # the resource empties it on pick-up
        time.sleep(0.02)
    if INBOX.stat().st_size:
        raise LiveError("pd_devbridge didn't pick the command up (server stopped or hung?)")


def _result(req_id: str, timeout: float) -> dict:
    path = RESULTS / f"{req_id}.json"
    deadline = time.time() + timeout
    while time.time() < deadline:
        if path.exists():
            try:
                result = json.loads(path.read_text(encoding="utf-8"))
            except json.JSONDecodeError:
                time.sleep(0.02)  # caught mid-write
                continue
            path.unlink(missing_ok=True)
            return result
        time.sleep(0.02)
    return {"ok": False, "error": f"no result after {timeout}s"}


def lua(code: str, timeout: float = 30.0, retries: int = 2, target: str = "first"):
    """Run Lua in the first connected client (or, with target="server", on the server) and return
    its first value. Raises LiveError."""
    result = {}
    for _ in range(retries + 1):
        req_id = uuid.uuid4().hex[:12]
        _send(f"devexec {target} {req_id} {code.encode('utf-8').hex()}")
        result = _result(req_id, timeout)
        if result.get("ok"):
            values = result.get("values") or []
            return values[0] if values else None
        if "no result" not in str(result.get("error")):
            break  # a real Lua error: retrying won't help
    raise LiveError(str(result.get("error")))


def keep_fed() -> None:
    """Fill up every connected player's hunger and thirst. Over a long run they reach zero, and Qbox
    then kills the player however invincible: the screen fades, pd_core respawns them, and a
    "died" line sits in the corner of the next photos."""
    lua("for _, id in ipairs(GetPlayers()) do local p = exports.qbx_core:GetPlayer(tonumber(id)) "
        "if p then p.Functions.SetMetaData('hunger', 100) p.Functions.SetMetaData('thirst', 100) end end return true",
        target="server")


def snippet(name: str) -> str:
    return (SNIPPETS / name).read_text(encoding="utf-8")


def screenshot(retries: int = 3) -> Image.Image:
    """The game's current frame (no NUI) as an RGB image."""
    error = ""
    for _ in range(retries):
        req_id = "shot_" + uuid.uuid4().hex[:10]
        _send(f"devshot first {req_id} jpg")
        result = _result(req_id, 20.0)
        if not result.get("ok"):
            error = str(result.get("error"))
            continue
        datauri = Path(result["file"])
        payload = datauri.read_text(encoding="ascii").partition(",")[2]
        datauri.unlink(missing_ok=True)
        image = Image.open(io.BytesIO(base64.b64decode(payload))).convert("RGB")
        image.load()
        return image
    raise LiveError(f"screenshots keep failing: {error}")


FRAME = (1920, 1080)   # the frame size every pixel limit and crop in these tools was worked out at


def photo() -> Image.Image:
    """A screenshot, checked to be the size the measurements are calibrated for. The game runs in
    a window, and a window follows the desktop: with the monitor off (or a remote session) it
    shrinks, and every pixel count would quietly mean something else."""
    image = screenshot()
    if image.size != FRAME:
        raise LiveError(f"the game is drawing {image.size[0]}x{image.size[1]}, not {FRAME[0]}x{FRAME[1]}: "
                        f"give its window a {FRAME[0]}x{FRAME[1]} client area first (tools/fivem/gamewindow.ps1)")
    return image


def lua_parts(parts) -> str:
    """[("c", slot, drawable, texture), ...] as a Lua table."""
    return "{" + ",".join(f"{{'{k}',{s},{d},{t}}}" for k, s, d, t in parts) + "}"


if __name__ == "__main__":
    print(lua(" ".join(sys.argv[1:])))
