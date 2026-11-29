"""Run Lua on the server or a connected client through the pd_devbridge resource.

    python tools/fivem/devexec.py "return GetEntityCoords(PlayerPedId())"
    python tools/fivem/devexec.py --file tools/fivem/snippets/whereami.lua
    python tools/fivem/devexec.py --target server "return #GetPlayers()"

--target: first (default, the lowest player id online), server, or a player id.
Code is tried as an expression first (`return <code>`), then as a chunk. Snippets may Wait().
Exit code 0 = ok, 1 = the Lua errored or timed out.
"""
import argparse
import json
import sys
import time
import uuid
from pathlib import Path

from rcon import ROOT, ServerDown, rcon, via_inbox

RESULTS = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_devbridge" / "results"


def devexec(code: str, target: str = "first", timeout: float = 10.0, quick: bool = False) -> dict:
    """quick: straight into the bridge's inbox, not echoed in the server log and without waiting for log lines
    (about 0.1-0.2 s a call instead of about 2 s; tools/fivem/walk.py polls with it)."""
    req_id = uuid.uuid4().hex[:12]
    command = f"devexec {target} {req_id} {code.encode('utf-8').hex()}"
    reply = via_inbox("-q " + command, wait=0) if quick else rcon(command)
    if "No such command" in reply or "Unknown command" in reply:
        return {"ok": False, "error": "devexec not registered: is pd_devbridge running with `set pd_devbridge true`?"}
    result_file = RESULTS / f"{req_id}.json"
    deadline = time.time() + timeout
    while time.time() < deadline:
        if result_file.exists():
            try:
                result = json.loads(result_file.read_text(encoding="utf-8"))
            except json.JSONDecodeError:
                time.sleep(0.05)  # caught mid-write
                continue
            result_file.unlink(missing_ok=True)
            return result
        time.sleep(0.02 if quick else 0.1)
    return {"ok": False, "error": f"no result after {timeout}s (rcon reply: {reply.strip()!r})"}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("code", nargs="?")
    parser.add_argument("--file")
    parser.add_argument("--target", default="first")
    parser.add_argument("--timeout", type=float, default=10.0)
    args = parser.parse_args()

    if args.file:
        code = Path(args.file).read_text(encoding="utf-8")
        if args.code:       # a prefix: the snippet's settings (POST=57 SECS=60) run first
            code = args.code + "\n" + code
    elif args.code:
        code = args.code
    else:
        parser.error("give code or --file")

    try:
        result = devexec(code, args.target, args.timeout)
    except ServerDown as e:
        sys.exit(str(e))
    print(json.dumps(result, indent=2))
    sys.exit(0 if result.get("ok") else 1)


if __name__ == "__main__":
    main()
