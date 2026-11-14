"""Run a SQL statement against the server's database and print the result (dev checks).

    python tools/fivem/db.py "SELECT * FROM pd_guns_owned"

Reads the connection from server.cfg, like dbdump.py; nothing of it is printed.
"""
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from dbdump import connection  # noqa: E402

CLIENT = Path(r"C:\Program Files\MariaDB 13.0\bin\mariadb.exe")


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    c = connection()
    args = [str(CLIENT), f"--host={c['host']}", f"--port={c['port']}", f"--user={c['user']}", "--table", "-e", sys.argv[1], c["database"]]
    env = dict(os.environ, MYSQL_PWD=c["password"]) if c["password"] else None
    result = subprocess.run(args, env=env, capture_output=True, text=True)
    print(result.stdout.rstrip() or result.stderr.strip()[:500])


if __name__ == "__main__":
    main()
