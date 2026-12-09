"""Turn Rockstar's answers (rs_phone.json, rs_web.json) into pd_phone's data files, and write report.md.

    python tools/phone/build.py

Writes pd_phone/data/phone.json (home screen, app screens, settings) and pd_phone/data/web.json (what the
browser sends each site, purchase pages and their failure path). Both carry a `version` (a hash of their
content). Our own rules are in phonerules.py.
"""
import hashlib
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
import phonerules  # noqa: E402

OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_phone" / "data"


def load(name: str) -> dict:
    return json.loads((HERE / name).read_text(encoding="utf-8"))


def final_slots(calls: list, view: int) -> dict:
    """The rows a list view ends up with: their code writes a slot several times while it sorts."""
    rows = {}
    for name, params in calls:
        if name == "SET_DATA_SLOT" and params and params[0] == ["i", view]:
            rows[params[1][1]] = params
    return rows


def with_version(data: dict) -> dict:
    text = json.dumps(data, sort_keys=True, separators=(",", ":"))
    data["version"] = hashlib.sha1(text.encode("utf-8")).hexdigest()[:12]
    return data


def write(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8"))


def build_phone(rs: dict, report: list) -> dict:
    # The home screen: which app is in which slot (from what their code placed).
    by_label = {}
    for app in rs["apps"]:
        by_label.setdefault(app["label"], app)
    home_apps = {}
    for name, params in rs["home"]:
        if name != "SET_DATA_SLOT" or params[0] != ["i", 1]:
            continue
        slot, icon, label = params[1][1], params[2][1], params[4][1]
        app = by_label.get(label, {})
        key = phonerules.APP_KEYS.get(app.get("script", ""), "blank")
        home_apps[slot] = {"slot": slot, "icon": icon, "label": label, "app": key, "script": app.get("script", "")}
    # Ours: the removed apps' slots go, the rest move up in order (their slot numbers rewritten in the calls).
    home_calls, kept = [], {}
    for name, params in rs["home"]:
        if name == "SET_DATA_SLOT" and params[0] == ["i", 1]:
            a = home_apps[params[1][1]]
            if a["app"] in phonerules.REMOVED_APPS:
                continue
            new_slot = len(kept)
            kept[new_slot] = dict(a, slot=new_slot)
            params = [params[0], ["i", new_slot], *params[2:]]
        home_calls.append([name, params])
    # Ours: our apps in the next free slots (their home screen calls are only the slots).
    for extra in phonerules.EXTRA_APPS:
        new_slot = len(kept)
        kept[new_slot] = {"slot": new_slot, "icon": extra["icon"], "label": extra["label"], "app": extra["app"], "script": ""}
        home_calls.append(["SET_DATA_SLOT", [["i", 1], ["i", new_slot], ["i", extra["icon"]], ["i", 0],
                                             ["l", extra["label"], []], ["i", 255]]])
    home_apps = kept
    report.append("## Phone\n")
    report.append("| Slot | App | Label | Icon | Their script |\n|---|---|---|---|---|")
    for slot in sorted(home_apps):
        a = home_apps[slot]
        report.append(f"| {slot} | {a['app']} | `{a['label']}` | {a['icon']} | `{a['script']}` |")

    # Settings: rows and options, which slot shows which, and the screens for every choice.
    rows = {s["index"]: s for s in rs["settings"]}
    screens = rs["settingsScreens"]
    root_slots = final_slots(screens["root"]["1"], 13)
    slot_to_setting = {}
    for slot, params in root_slots.items():
        label = params[3][1]
        slot_to_setting[slot] = next(i for i, s in rows.items() if s["label"] == label)
    slot_to_option = {}
    for index, subs in screens["sub"].items():
        any_calls = next(iter(subs.values()))
        mapping = {}
        options = rows[int(index)]["options"]
        for slot, params in final_slots(any_calls, 22).items():
            label = params[3][1]
            # Their sub-list relabels the wallpaper's first row (no crew: "Default" instead of the emblem).
            option = next((o["index"] for o in options if o["label"] == label and o["available"]), 0)
            mapping[slot] = option
        slot_to_option[index] = mapping
    report.append("\n| Setting | Label | Options (index: label) |\n|---|---|---|")
    for slot in sorted(slot_to_setting):
        s = rows[slot_to_setting[slot]]
        opts = ", ".join(f"{o['index']}: `{o['label']}`" for o in s["options"] if o["available"])
        report.append(f"| {s['setting']} | `{s['label']}` | {opts} |")
    return {
        "home": home_calls, "apps": [home_apps[s] for s in sorted(home_apps)], "screens": rs["screens"],
        "settings": {"rows": {str(i): s for i, s in rows.items()}, "root": screens["root"], "sub": screens["sub"],
                     "slotToSetting": slot_to_setting, "slotToOption": slot_to_option,
                     "defaults": phonerules.SETTING_DEFAULTS, "stats": phonerules.SETTING_KEYS},
    }


def made_up(s: dict):
    """Our rule for the cars newer than their 2022 script (phonerules.MADE_UP): their price pass stops at the
    end of their table, and the movie hides a vehicle page that gets no price. Every page past that end gets a
    price picked from the upper part of that site's real prices (by page number, so it stays the same), in the
    shape of one of their own SET_PRICES / SET_RANKS calls, and joins the site's purchase and failure handling.
    Pages the movie doesn't have ignore it."""
    calls = s["calls"]
    prices = [c for c in calls if c[0] == "SET_PRICES" and len(c[1]) >= 9 and c[1][1][0] == "i" and c[1][1][1] > 0]
    ranks = [c for c in calls if c[0] == "SET_RANKS"]
    if not prices:
        return calls, s["valid"], []
    covered = [c[1][0][1] for c in calls if c[0] == "SET_PRICES"]
    skip = set(s["purchase"]) | set(s["errors"]) | set(s["confirm"])
    extra = [p for p in range(max(covered) + 1, max(covered) + 1 + phonerules.MADE_UP["pages"]) if p not in skip]
    real = sorted(c[1][1][1] for c in prices)
    low = real[int(len(real) * phonerules.MADE_UP["from"])]
    added = []
    for page in extra:
        pick = int(hashlib.sha1(f"{s['key']}:{page}".encode()).hexdigest()[:8], 16) / 0xFFFFFFFF
        price = low + (real[-1] - low) * pick
        step = phonerules.MADE_UP["round"]
        price = max(step, int(round(price / step)) * step)
        call = json.loads(json.dumps(prices[0]))
        call[1][0] = ["i", page]
        call[1][1] = ["i", price]
        added.append(call)
        if ranks:
            rank = json.loads(json.dumps(ranks[0]))
            rank[1][0] = ["i", page]
            rank[1][1] = ["i", -1]
            added.append(rank)
    end = max(i for i, c in enumerate(calls) if c[0] == "UPDATE_TEXT") if any(c[0] == "UPDATE_TEXT" for c in calls) else len(calls)
    return calls[:end] + added + calls[end:], sorted(set(s["valid"]) | set(extra)), extra


def extra_prices(calls: list, extra: list):
    wanted = set(extra)
    return [(c[1][0][1], c[1][1][1]) for c in calls if c[0] == "SET_PRICES" and c[1][0][1] in wanted]


made_up_report = []


def build_web(rs: dict, report: list) -> dict:
    report.append("\n## Websites\n")
    report.append("| Site | Vehicle pages | Prices sent | Hidden (-1) | Pack name only (-3) | Purchase on | Error pages |")
    report.append("|---|---|---|---|---|---|---|")
    vehicle_sites = {}
    for s in rs["vehicleSites"]:
        prices = [c for c in s["calls"] if c[0] == "SET_PRICES"]
        hidden = sum(1 for c in prices if len(c[1]) > 1 and c[1][1] == ["i", -1])
        pack = sum(1 for c in prices if len(c[1]) > 1 and c[1][1] == ["i", -3])
        report.append(f"| {s['key']} | {len(s['pages'])} | {len(prices)} | {hidden} | {pack} | {s['purchase']} | {s['errors']} |")
        # The failure path is the same for most vehicles: keep one per distinct outcome.
        outcomes, fail = [], {}
        for page, calls in s["fail"].items():
            key = json.dumps(calls)
            if key not in outcomes:
                outcomes.append(key)
            fail[page] = outcomes.index(key)
        fail_pages = sorted({p[0][1] for calls in s["fail"].values() for n, p in calls if n == "GO_TO_WEBSITE"})
        calls, valid, extra = made_up(s)
        if extra:
            common = max(set(fail.values()), key=list(fail.values()).count)
            for page in extra:
                fail[str(page)] = common
            made_up_report.append(f"| {s['key']} | {extra[0]}-{extra[-1]} | "
                                  f"${min(p for _, p in extra_prices(calls, extra)):,}-${max(p for _, p in extra_prices(calls, extra)):,} |")
        vehicle_sites[str(s["site"])] = {
            "key": s["key"], "calls": calls, "valid": valid, "errors": s["errors"],
            "purchase": s["purchase"], "failOutcomes": [json.loads(k) for k in outcomes], "fail": fail,
            "failPages": fail_pages, "pages": s["pages"], "confirm": s["confirm"], "confirmCalls": s["confirmCalls"],
        }
    report.append("\n### Made-up prices (ours: cars newer than their script)\n")
    report.append(f"Every page past the end of their table, up to {phonerules.MADE_UP['pages']} pages, gets a price "
                  f"from the top {int((1 - phonerules.MADE_UP['from']) * 100)}% of that site's real prices, rounded to "
                  f"${phonerules.MADE_UP['round']:,}. The movie shows the pages it has (the newer cars) and ignores the rest.\n")
    report.append("| Site | Pages | Prices |\n|---|---|---|")
    report.extend(made_up_report)
    property_sites = {}
    for s in rs["propertySites"]:
        property_sites[str(s["site"])] = {"key": s["key"], "calls": s["calls"], "slots": s["slots"]}
        report.append(f"\n- {s['key']}: {len(s['calls'])} calls from `{s['procedure']}`"
                      + (f", {len(s['slots'])} properties to click" if s["slots"] else ""))
    buys = dict(rs["buys"])
    for kind, same_as in phonerules.BUY_SAME_AS.items():
        report.append(f"- The {kind} purchase fails as the {same_as} one does ({phonerules.BUY_SAME_AS_WHY[kind]}).")
        buys[kind] = buys[same_as]
    report.append("\n| Property kind | Failure page | Text |\n|---|---|---|")
    for kind, calls in buys.items():
        page = next((p[0][1] for n, p in calls if n == "GO_TO_WEBSITE"), "")
        text = ", ".join(p[1][1] for n, p in calls if n == "SET_DATA_SLOT" and len(p) > 1)
        report.append(f"| {kind} | `{page}` | {text} |")
    return {"vehicleSites": vehicle_sites, "vehicleReason": rs["vehicleReason"], "propertySites": property_sites,
            "buys": buys, "buysOk": rs.get("buysOk", {}), "dynasty8Error": rs["dynasty8Error"],
            "dynasty8Errors": rs.get("dynasty8Errors", {}), "vehicleReasons": rs.get("vehicleReasons", {}), "customisable": rs["customisable"],
            "eyefind": rs["eyefind"], "blocked": phonerules.BLOCKED_SITES}


def main() -> None:
    report = ["# pd_phone build report\n", "Generated by `tools/phone/build.py` from `rs_phone.json` and `rs_web.json`.\n"]
    phone = with_version(build_phone(load("rs_phone.json"), report))
    web = with_version(build_web(load("rs_web.json"), report))
    write(OUT / "phone.json", phone)
    write(OUT / "web.json", web)
    (HERE / "report.md").write_bytes(("\n".join(report) + "\n").encode("utf-8"))
    print("phone", phone["version"], "web", web["version"])


if __name__ == "__main__":
    main()
