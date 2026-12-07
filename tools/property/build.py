"""Build pd_property's data from Rockstar's answers (rs_*.json) and our rules (proprules.py).

    python tools/property/build.py      -> pd_property/data/property.json and tools/property/report.md

No client or script source needed: every input is committed. After a build: `ensure pd_property` (clients
read the data with the resource; the server refuses a client on another version).
"""
import gzip
import hashlib
import json
import math
from pathlib import Path

import proprules as R

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_property" / "data"


def load(name: str):
    path = HERE / name
    if name.endswith(".gz"):
        return json.loads(gzip.decompress(path.read_bytes()).decode("utf-8"))
    return json.loads(path.read_text(encoding="utf-8"))


FIXED_ENTRIES = []


def fix_entries(properties: dict) -> None:
    """proprules.ENTRY_*: an arrival point far from the property's own exit comes from their buzzer's inside spot."""
    for pid, p in properties.items():
        house = p.get("house") or {}
        exit0 = (house.get("exits") or {}).get("0")
        e0 = (p.get("entrance") or {}).get("0") or {}
        loc, buzz = e0.get("vinplayerloc"), house.get("buzzerenter") or {}
        if not exit0 or not loc or not buzz.get("vinsideplayerpos"):
            continue
        a = exit0["autoexitloc"]["vpos1"]
        far = math.dist((a["x"], a["y"], a["z"]), (loc["x"], loc["y"], loc["z"]))
        if far <= R.ENTRY_MAX_FROM_EXIT_M:
            continue
        inside, heading = buzz["vinsideplayerpos"], buzz["finsideplayerheading"]
        r = math.radians(heading)
        # Facing the door is (-sin, cos) of their heading; inward is the other way.
        e0["vinplayerloc"] = {"x": round(inside["x"] + R.ENTRY_INWARD_M * math.sin(r), 4),
                              "y": round(inside["y"] - R.ENTRY_INWARD_M * math.cos(r), 4), "z": inside["z"]}
        e0["finplayerheading"] = round((heading + 180.0 + 180.0) % 360.0 - 180.0, 4)
        FIXED_ENTRIES.append((pid, round(far)))


def main() -> None:
    rs = load("rs_property.json")
    scenes = load("rs_scenes.json")
    labels_path = HERE / "raw" / "labels.json"
    labels = json.loads(labels_path.read_text(encoding="utf-8")) if labels_path.exists() else {}

    properties = {k: v for k, v in rs["properties"].items() if int(k) in R.SOLD}
    fix_entries(properties)
    # drivein.py: which drive-in each property plays (their scene 3, the fake one, a fade for some models), the
    # extras around scene 3, every building's exterior doors, the scene runner's numbers.
    drive_path = HERE / "rs_drivein.json"
    drive_in = load("rs_drivein.json") if drive_path.exists() else {}
    if not drive_in:
        print("drive-in: no rs_drivein.json (python tools/property/drivein.py)")
    data = {
        "properties": properties,
        "tables": rs["tables"],
        "scenes": scenes,
        "driveIn": drive_in,
        "rules": {"sold": R.SOLD, "aptSlots": R.APT_SLOTS, "bucketBase": R.BUCKET_BASE,
                  "bucketCount": R.BUCKET_COUNT},
        "labels": labels,
    }
    body = json.dumps(data, sort_keys=True, separators=(",", ":"))
    version = hashlib.sha1(body.encode("utf-8")).hexdigest()[:12]
    data["version"] = version
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "property.json").write_bytes(json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8"))
    print(f"property {version}: {len(properties)} properties, {len(rs['tables'])} tables -> {OUT / 'property.json'}")
    web = vehicles()
    values()
    activities()
    transitions()
    report(data, web)


def transitions() -> None:
    """data/transitions.json: per apartment (custom ones per style, "83:2") their on-foot transitions inside
    (transitions.py's recording of GET_TRANS_ANIM_DETAILS), plus the literal numbers of their runner (lift doors,
    the lift walk-out camera, the medium / low-end garage door's own animation spot)."""
    path = HERE / "rs_transitions.json"
    if not path.exists():
        print("transitions: no rs_transitions.json (python tools/property/transitions.py)")
        return
    import transitions as T
    rs = load("rs_transitions.json")
    keep = {"TRAN_ANIM_" + k: k for k in T.USED}
    props = {}
    for key, exits in rs.items():
        out = {}
        for name, d in exits.items():
            short = keep.get(name)
            if not short or "error" in d:
                continue
            out[short] = {k: d[k] for k in ("dict", "anims", "scene", "walk", "end", "camera", "complete",
                                             "camInScene", "fadeOutPlayer", "fadeInPlayer", "clones", "keepLast")}
        props[key] = out
    data = {"properties": props, "runner": T.RUNNER}
    data["version"] = hashlib.sha1(json.dumps(data, sort_keys=True).encode("utf-8")).hexdigest()[:12]
    (OUT / "transitions.json").write_bytes(json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8"))
    print(f"transitions {data['version']}: {len(props)} apartments -> {OUT / 'transitions.json'}")


def activities() -> None:
    """data/activities.json: per apartment (custom ones per style, "83:2"), their drink and bong activities
    (activities.py's recording of AM_MP_PROPERTY_INT.sc): trigger box, scene, dictionary, prompt, the scene's
    animations and models per drunk stage and column; the props their host makes and the map props they hide;
    the property tests their runner branches on; their per-stage exit / base animations."""
    path = HERE / "rs_activities.json"
    if not path.exists():
        print("activities: no rs_activities.json (python tools/property/activities.py)")
        return
    rs = load("rs_activities.json")
    data = {"properties": rs["properties"], "stageAnims": rs["stageAnims"]}
    data["version"] = hashlib.sha1(json.dumps(data, sort_keys=True).encode("utf-8")).hexdigest()[:12]
    (OUT / "activities.json").write_bytes(json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8"))
    count = sum(len(v["activities"]) for v in rs["properties"].values())
    print(f"activities {data['version']}: {len(rs['properties'])} apartments, {count} activities -> {OUT / 'activities.json'}")


def values() -> None:
    """data/values.json (server only): per model name, their value data (GET_VEHICLE_VALUE) the services use:
    Mors Mutual's premium, LSC's sell value and insurance cost; models their function knows nothing about
    are missing (their code then charges nothing)."""
    rs = load("rs_values.json.gz")
    out = {name: {"premium": v["iinsurancepremium"], "sell": v["isellvalue"], "insurance": v["iinsurance"],
                  "standard": v["istandardprice"]} for name, v in rs.items()}
    data = {"models": out}
    data["version"] = hashlib.sha1(json.dumps(data, sort_keys=True).encode("utf-8")).hexdigest()[:12]
    (OUT / "values.json").write_bytes(json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8"))
    print(f"values {data['version']}: {len(out)} models -> {OUT / 'values.json'}")


# ox_lib's vehicle property names for the mod slots (as pd_carmod/shared/upgrade.lua), and the toggles.
MOD_NAMES = ["modSpoilers", "modFrontBumper", "modRearBumper", "modSideSkirt", "modExhaust", "modFrame", "modGrille",
             "modHood", "modFender", "modRightFender", "modRoof", "modEngine", "modBrakes", "modTransmission",
             "modHorns", "modSuspension", "modArmor", "modNitrous", None, "modSubwoofer", None, None, None,
             "modFrontWheels", "modBackWheels", "modPlateHolder", "modVanityPlate", "modTrimA", "modOrnaments",
             "modDashboard", "modDial", "modDoorSpeaker", "modSeats", "modSteeringWheel", "modShifterLeavers",
             "modAPlate", "modSpeakers", "modTrunk", "modHydrolic", "modEngineBlock", "modAirFilter", "modStruts",
             "modArchCover", "modAerials", "modTrimB", "modTank", "modWindows", "modDoorR", "modLivery", "modLightbar"]
TOGGLES = {18: "modTurbo", 20: "modSmokeEnabled", 21: "modHydraulics", 22: "modXenon"}
# The picture of their purchase feed message per site (appInternet.sc DO_VEHICLE_PURCHASE_NOTIFICATION_FEED_MESSAGE).
SITE_PICTURES = {"WWW_LEGENDARYMOTORSPORT_NET": "CHAR_CARSITE", "WWW_ELITASTRAVEL_COM": "CHAR_PLANESITE",
                 "WWW_WARSTOCK_D_CACHE_D_AND_D_CARRY_COM": "CHAR_MILSITE", "WWW_DOCKTEASE_COM": "CHAR_BOATSITE",
                 "WWW_PANDMCYCLES_COM": "CHAR_BIKESITE", "WWW_SOUTHERNSANANDREASSUPERAUTOS_COM": "CHAR_CARSITE2",
                 "WWW_BENNYSORIGINALMOTORWORKS_COM": "CHAR_CARSITE3", "WWW_ARENAWAR_TV": "CHAR_CARSITE4"}


def props_of(setup: dict) -> dict:
    """Their vehicle set-up (VEHICLE_SETUP_STRUCT_MP after CONFIGURE_STRUCT_FOR_BUYABLE_VEHICLE) as ox_lib vehicle
    properties, the way SET_VEHICLE_SETUP_MP puts it on the car."""
    v = setup["vehiclesetup"]
    p = {}
    if v["icolour1"] != -1 and v["icolour2"] != -1:
        p["color1"], p["color2"] = v["icolour1"], v["icolour2"]
    p["pearlescentColor"], p["wheelColor"] = max(0, v["icolourextra1"]), max(0, v["icolourextra2"])
    p["plateIndex"] = v["iplateindex"]
    if v["iwindowtintcolour"] != -1:
        p["windowTint"] = v["iwindowtintcolour"]
    if v["ilivery"] >= 0:
        p["livery"] = v["ilivery"]
    p["interiorColor"] = setup["icolour5"]
    if setup["icolour6"] >= 0:
        p["dashboardColor"] = setup["icolour6"]
    for slot, value in v["imodindex"].items():      # their index + 1; 0 is the stock part
        slot = int(slot)
        if slot in TOGGLES:
            p[TOGGLES[slot]] = value > 0
        elif value > 0 and MOD_NAMES[slot]:
            p[MOD_NAMES[slot]] = value - 1
    if v["iflags"] & (1 << 9):                        # VEHICLE_SETUP_FLAG_BULLETPROOF_TYRES
        p["bulletProofTyres"] = False                 # ox_lib's name for "tyres can burst"
    return p


def vehicles() -> dict:
    """data/vehicles.json (server only): what the car websites sell for real, per site and vehicle."""
    rs = load("rs_vehicles.json.gz")
    sites, counts = {}, {}
    for key, s in rs["sites"].items():
        out = {}
        for name, v in s["vehicles"].items():
            buys = {}
            for ck, b in v["buys"].items():
                if not v["garage"]:
                    why = "pegasus"          # their DO_BIGASS_VEHICLE_BUY: Pegasus keeps it (no Pegasus here)
                elif not b["apt"] or b["special"]:
                    why = "storage"          # needs a hangar, facility, bunker... (none here): VSFR_NO_STORAGE
                else:
                    why = None
                buys[ck] = {"model": b["model"].lower(), "price": b["price"], "cycle": b["cycle"],
                            "props": props_of(b["setup"]), "extras": b["setup"].get("extras", {}), "refuse": why}
            kinds = {b["refuse"] for b in buys.values()}
            counts.setdefault(key, {}).setdefault(sorted(kinds, key=str)[0] or "garage", 0)
            counts[key][sorted(kinds, key=str)[0] or "garage"] += 1
            out[name] = {"default": v["default"], "picking": v["picking"], "picks": v["picks"],
                         "success": v["success"], "label": v["label"], "buys": buys}
        sites[str(s["site"])] = {"key": key, "pages": s["pages"], "purchase": s["purchase"], "vehicles": out,
                                 "picture": SITE_PICTURES[key]}
    data = {"sites": sites}
    body = json.dumps(data, sort_keys=True, separators=(",", ":"))
    data["version"] = hashlib.sha1(body.encode("utf-8")).hexdigest()[:12]
    (OUT / "vehicles.json").write_bytes(json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8"))
    print(f"vehicles {data['version']}: {counts} -> {OUT / 'vehicles.json'}")
    return {"counts": counts, "sites": sites}


def report(data: dict, web: dict) -> None:
    t = data["tables"]
    lines = ["# pd_property build report", "",
             "Generated by `tools/property/build.py`. What Rockstar's property scripts gave us, per property.", "",
             "| Id | Name | Building | Size type | Garage | Value | Custom styles |",
             "|---|---|---|---|---|---|---|"]
    names = data["labels"]
    for pid in sorted(data["properties"], key=int):
        name = t["GET_PROPERTY_NAME"].get(pid, "")
        styles = t["GET_MAX_INTERIOR_VARIATIONS_FOR_PROPERTY"].get(pid, 0)
        lines.append(f"| {pid} | {names.get(name, name)} | {t['GET_PROPERTY_BUILDING'][pid]} | "
                     f"{t['GET_PROPERTY_SIZE_TYPE'][pid]} | {t['GET_PROPERTY_GARAGE_SIZE'][pid]} | "
                     f"${t['GET_MP_PROPERTY_VALUE'][pid]:,} | {styles or ''} |")
    if FIXED_ENTRIES:
        lines += ["", "## Arrival points moved (proprules.ENTRY_*)", "",
                  "Their arrival point was this far from the property's own exit; ours is their buzzer's inside "
                  "spot, a little further in.", ""]
        lines += [f"- {pid}: {far} m" for pid, far in FIXED_ENTRIES]
    lines += ["", "## Scenes with a shot of their own (others use their default placers)", ""]
    for n in sorted(data["scenes"], key=int):
        own = sum(1 for v in data["scenes"][n].values() if v["ok"])
        lines.append(f"- Scene {n}: {own} of {len(data['scenes'][n])}")
    lines += ["", "## Car websites (data/vehicles.json)", "",
              "Vehicles per site by what a purchase does: **garage** = bought for real into a garage; "
              "**pegasus** = their Pegasus delivery (aircraft, boats, big vehicles: not here, the site's error "
              "page); **storage** = needs a hangar, facility, bunker or warehouse (not here: \"no storage\").", ""]
    for key, kinds in web["counts"].items():
        lines.append(f"- {key}: " + ", ".join(f"{k} {n}" for k, n in sorted(kinds.items())))
    refused = []
    for sid, s in web["sites"].items():
        for name, v in s["vehicles"].items():
            kinds = sorted({b["refuse"] or "garage" for b in v["buys"].values()})
            if kinds != ["garage"] and "pegasus" not in kinds:
                refused.append(f"{s['key']} {name} ({v['label']}): {', '.join(kinds)}")
    if refused:
        lines += ["", "Garage vehicles refused for storage:", ""] + [f"- {r}" for r in sorted(refused)]
    (HERE / "report.md").write_bytes(("\n".join(lines) + "\n").encode("utf-8"))
    print(f"-> {HERE / 'report.md'}")


if __name__ == "__main__":
    main()
