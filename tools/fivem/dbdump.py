"""Dump the server's database to backups/db/<name>-<timestamp>.sql (run before anything that changes tables).

    python tools/fivem/dbdump.py [name]

Reads the connection from server.cfg (mysql_connection_string); nothing of it is printed.
"""
import re
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parents[2]
CFG = ROOT / "txData" / "Qbox_F38BD9.base" / "server.cfg"
DUMP = Path(r"C:\Program Files\MariaDB 13.0\bin\mariadb-dump.exe")


def connection() -> dict:
    text = CFG.read_text(encoding="utf-8", errors="replace")
    m = re.search(r'^\s*set\s+mysql_connection_string\s+"([^"]+)"', text, re.M)
    if not m:
        sys.exit("no mysql_connection_string in server.cfg")
    value = m.group(1)
    if "://" in value:
        url = urlparse(value)
        return {"user": unquote(url.username or "root"), "password": unquote(url.password or ""), "host": url.hostname or "localhost",
                "port": str(url.port or 3306), "database": url.path.lstrip("/").split("?")[0]}
    parts = dict(p.split("=", 1) for p in value.split(";") if "=" in p)
    lower = {k.strip().lower(): v.strip() for k, v in parts.items()}
    return {"user": lower.get("user", lower.get("uid", "root")), "password": lower.get("password", lower.get("pwd", "")),
            "host": lower.get("host", lower.get("server", "localhost")), "port": lower.get("port", "3306"),
            "database": lower.get("database", "")}


def main() -> None:
    name = sys.argv[1] if len(sys.argv) > 1 else "dump"
    c = connection()
    out = ROOT / "backups" / "db" / f"{name}-{time.strftime('%Y%m%d-%H%M%S')}.sql"
    out.parent.mkdir(parents=True, exist_ok=True)
    args = [str(DUMP), f"--host={c['host']}", f"--port={c['port']}", f"--user={c['user']}", "--single-transaction", "--routines",
            f"--result-file={out}", c["database"]]
    env = None
    if c["password"]:
        import os
        env = dict(os.environ, MYSQL_PWD=c["password"])
    result = subprocess.run(args, env=env, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit("dump failed: " + result.stderr.strip()[:300])
    print(f"{out.relative_to(ROOT)} ({out.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
