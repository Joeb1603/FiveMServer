"""Run a server console command on the local FXServer and print what it logged.

    python tools/fivem/rcon.py "restart pd_core"

Two transports, tried in order:
1. RCON (UDP 30120, rcon_password from the gitignored server.cfg). Under txAdmin it refuses
   everything ("must set rcon_password") because of txAdminServerMode, so in practice:
2. The pd_devbridge inbox: append the command to [custom]/pd_devbridge/inbox.txt, which the
   resource runs with ExecuteCommand within 250 ms, then return the new fxserver.log lines.
"""
import os
import re
import socket
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SERVER_DIR = ROOT / "txData" / "Qbox_F38BD9.base"
SERVER_CFG = SERVER_DIR / "server.cfg"
INBOX = SERVER_DIR / "resources" / "[custom]" / "pd_devbridge" / "inbox.txt"
SERVER_LOG = ROOT / "txData" / "default" / "logs" / "fxserver.log"
HOST, PORT = "127.0.0.1", 30120
HEADER = b"\xff\xff\xff\xff"
RCON_REFUSED = "must set rcon_password"


class ServerDown(Exception):
    pass


def password():
    text = SERVER_CFG.read_text(encoding="utf-8", errors="replace")
    m = re.search(r'^\s*rcon_password\s+"?([^"\s]+)"?', text, re.MULTILINE)
    return m.group(1) if m else None


def via_rcon(command: str, pw: str, timeout: float = 3.0) -> str:
    packet = HEADER + f"rcon {pw} {command}".encode("utf-8")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(timeout)
        sock.sendto(packet, (HOST, PORT))
        chunks = []
        try:
            while True:
                data, _ = sock.recvfrom(65535)
                if data.startswith(HEADER + b"print"):
                    data = data[len(HEADER) + 5:]
                chunks.append(data.decode("utf-8", errors="replace"))
                sock.settimeout(0.3)  # long replies arrive in several packets
        except socket.timeout:
            pass
        except ConnectionResetError:  # Windows: ICMP port unreachable = nothing listening
            raise ServerDown(f"nothing listening on {HOST}:{PORT}: the server isn't running")
    if not chunks:
        raise ServerDown(f"no reply from {HOST}:{PORT}: the server isn't running")
    return "".join(chunks)


def waiting() -> int:
    """Bytes in the inbox the resource hasn't taken yet (it takes the whole file away: none, no file)."""
    try:
        return INBOX.stat().st_size
    except FileNotFoundError:
        return 0


def append(line: str) -> None:
    """One line into the inbox, one tool at a time: on Windows two programs appending at once write over each other."""
    lock = INBOX.with_suffix(".lock")
    deadline = time.time() + 3
    while True:
        try:
            os.close(os.open(lock, os.O_CREAT | os.O_EXCL))
            break
        except (FileExistsError, PermissionError):
            if time.time() > deadline:        # left behind by a tool that was stopped
                lock.unlink(missing_ok=True)
                deadline = time.time() + 3
            time.sleep(0.005)
    try:
        deadline = time.time() + 3
        while True:
            try:
                with open(INBOX, "a", encoding="utf-8", newline="\n") as f:
                    f.write(line.replace("\n", " ") + "\n")
                break
            except PermissionError:           # the server is taking it away (renaming it) at this very moment
                if time.time() > deadline:
                    raise
                time.sleep(0.005)
    finally:
        lock.unlink(missing_ok=True)


def via_inbox(command: str, wait: float = 1.5) -> str:
    if not INBOX.parent.is_dir():
        raise ServerDown("pd_devbridge isn't there")
    start = SERVER_LOG.stat().st_size if SERVER_LOG.exists() else 0
    append(command)
    deadline = time.time() + 3
    while waiting() and time.time() < deadline:  # the resource takes it away when it picks it up
        time.sleep(0.02)
    if waiting():
        raise ServerDown("pd_devbridge didn't pick the command up within 3s (resource stopped or server hung?)")
    time.sleep(wait)
    with open(SERVER_LOG, "rb") as f:
        f.seek(start)
        return f.read().decode("utf-8", errors="replace")


def rcon(command: str) -> str:
    """Run a console command; returns RCON's reply or the server log lines it produced."""
    pw = password()
    if pw:
        # A reply that doesn't come is retried: the server, busy (a heist run with bots), sometimes answers no UDP
        # packet within 3 s (seen many times on 2026-11-25, each ending a long test script). Under txAdmin the
        # command is refused there anyway and runs through the inbox below, so a retry never runs it twice.
        for attempt in range(3):
            try:
                reply = via_rcon(command, pw, 3.0 + 3.0 * attempt)
                break
            except ServerDown as e:
                if "nothing listening" in str(e) or attempt == 2:
                    raise
        if RCON_REFUSED not in reply:
            return reply
    return via_inbox(command)


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    try:
        print(rcon(" ".join(sys.argv[1:])), end="")
    except ServerDown as e:
        sys.exit(str(e))


if __name__ == "__main__":
    main()
