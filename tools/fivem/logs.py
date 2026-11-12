"""Tail the FiveM client log (= the F8 console) or the server console log.

    python tools/fivem/logs.py client --lines 80
    python tools/fivem/logs.py server --errors
    python tools/fivem/logs.py client --grep pd_core
    python tools/fivem/logs.py client --list        # which log files exist

client = newest %LOCALAPPDATA%/FiveM/FiveM.app/logs/CitizenFX_log_*.log (one per game launch)
server = txData/default/logs/fxserver.log
"""
import argparse
import os
import re
import sys
from pathlib import Path

from rcon import ROOT

CLIENT_DIR = Path(os.environ.get("LOCALAPPDATA", "")) / "FiveM" / "FiveM.app" / "logs"
SERVER_LOG = ROOT / "txData" / "default" / "logs" / "fxserver.log"
ERROR_RE = re.compile(r"SCRIPT ERROR|\berror\b|stack traceback|\.lua:\d+|Failed|warning", re.IGNORECASE)


def client_logs() -> list:
    return sorted(CLIENT_DIR.glob("CitizenFX_log_*.log"), key=lambda p: p.stat().st_mtime)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("which", choices=["client", "server"])
    parser.add_argument("--lines", type=int, default=60)
    parser.add_argument("--grep")
    parser.add_argument("--errors", action="store_true", help="only error-looking lines")
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args()

    if args.which == "client":
        logs = client_logs()
        if args.list:
            for p in logs:
                print(p)
            return
        if not logs:
            sys.exit(f"no client logs in {CLIENT_DIR}")
        path = logs[-1]
    else:
        path = SERVER_LOG

    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    if args.grep:
        pat = re.compile(args.grep, re.IGNORECASE)
        lines = [l for l in lines if pat.search(l)]
    if args.errors:
        lines = [l for l in lines if ERROR_RE.search(l)]
    print(f"== {path}")
    print("\n".join(lines[-args.lines:]))


if __name__ == "__main__":
    main()
