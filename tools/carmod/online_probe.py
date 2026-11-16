"""Dev: walk one car at Benny's (Online) and list the natives and functions their script asked about
that nothing answered (answered 0), most asked first.

    python tools/carmod/online_probe.py faction [--depth N]
"""
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import crawl  # noqa: E402
import rscript  # noqa: E402

rscript.ECHO = "--echo" in sys.argv

model = sys.argv[1] if len(sys.argv) > 1 else "faction"
depth = int(sys.argv[sys.argv.index("--depth") + 1]) if "--depth" in sys.argv else 1
c = crawl.Crawler(model, "CARMOD_SHOP_SUPERMOD", True)
why = c.refusal()
print("refused:", why or "no")
if not why:
    root = c.run(depth)
    crawl.show(c.pages, root)
print("unanswered:", dict(c.cm.script.unknown.most_common(60)))
