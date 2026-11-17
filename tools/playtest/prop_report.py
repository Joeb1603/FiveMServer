"""Summarise prop_sweep results: one line per entrance, flags for anything wrong."""
from pathlib import Path
import json
for line in (Path(__file__).with_name("out") / "prop_sweep" / "results.jsonl").open(encoding="utf-8"):
    r = json.loads(line)
    if "fatal" in r: print(r["building"], "FATAL", r["fatal"][:150]); continue
    for x in r["runs"]:
        ig, og = x.get("inGround") or {}, x.get("outGround") or {}
        flags = []
        if not x.get("walkTriggered"): flags.append("buzzer=%s" % x.get("buzzerTriggered"))
        if x.get("inTime") is None: flags.append("NOT_INSIDE")
        if x.get("exitMenuByWalk") is False: flags.append("exitWalkNoMenu")
        if x.get("inTime") is not None and x.get("outTime") is None: flags.append("NOT_OUT")
        for k, g in (("in", ig), ("out", og)):
            b = g.get("below", -1)
            if g and (b < 0 or b > 1.3): flags.append(f"{k}Ground={b:.2f}")
            if g.get("dead"): flags.append(k + "DEAD")
            if g.get("frozen"): flags.append(k + "FROZEN")
            if g.get("faded"): flags.append(k + "FADED")
        if x.get("objsMissing"): flags.append("missing=%s" % x["objsMissing"])
        print(r["building"], r["property"], x["entrance"], x["part"], x.get("inTime"), x.get("outTime"), " ".join(flags))
