"""coverage.md: what Rockstar's 33 heist mission files use of their format, and what is built so far.

    python -I tools/heist/coverage.py

It lists, over every converted mission (missions/*.json.gz): the objective types, spawn modes and drop-off types
in use (and whether pd_mission's rules act on them), every bit set in their rule, ped, vehicle, object and location
bitsets by their name, and every field that differs from its declared start (and whether build.py reads it).
Each row that isn't built is work to do, or to rule out with a reason.
"""
import gzip
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import build  # noqa: E402

# What pd_mission's rules complete (server/rules.lua `complete`): (kind, their logic name). Keep in step with it.
BUILT_OBJECTIVES = {("locations", "GO_TO"), ("vehicles", "GO_TO"), ("peds", "GO_TO"), ("objects", "GO_TO"),
                    ("peds", "GET_AND_DELIVER"), ("vehicles", "GET_AND_DELIVER"), ("peds", "KILL"), ("vehicles", "KILL"),
                    ("objects", "KILL"), ("playerRules", "SCRIPTED_CUTSCENE"), ("locations", "LEAVE_LOCATION"),
                    ("objects", "PROTECT"), ("vehicles", "PROTECT"), ("peds", "PROTECT"), ("playerRules", "GET_MASKS"),
                    ("objects", "GET_AND_DELIVER"), ("locations", "CAPTURE"), ("objects", "MINIGAME"),
                    ("peds", "CROWD_CONTROL"), ("vehicles", "PHOTO")}
BUILT_SPAWNS = {"OFF", "ON", "ON_COLLECTION", "ON_OBJECTIVE_ONLY", "OnImminentAggroFail"}
# The minigames built as theirs (pd_mission's client `M.games`): an object's `minigame`.
BUILT_MINIGAMES = {"DRILLING", "BLOW_DOOR", "HUMANE_LABS_SYNC", "CASH_GRAB", "HACK_COMPUTER", "HACK_COMPUTER2"}
BUILT_DROPS = {"CYLINDER", "AREA", "SPHERE", "VEHICLE", "LEADER_GARAGE", "PROPERTY"}
# Their bit names per bitset field: field -> the constants' prefix (a constant's value is the bit number).
BITSETS = {"iRuleBitset": "ciBS_RULE_", "iRuleBitsetTwo": "ciBS_RULE2_", "iRuleBitsetThree": "ciBS_RULE3_",
           "iRuleBitsetFour": "ciBS_RULE4_", "iRuleBitsetFive": "ciBS_RULE5_", "iRuleBitsetSix": "ciBS_RULE6_",
           "iRuleBitsetSeven": "ciBS_RULE7_", "iRuleBitsetEight": "ciBS_RULE8_", "iRuleBitsetNine": "ciBS_RULE9_",
           "iRuleBitsetTen": "ciBS_RULE10_", "iPedBitset": "ciPED_BS_", "iPedBitsetTwo": "ciPED_BSTwo_",
           "iPedBitsetThree": "ciPED_BSThree_", "iPedBitsetFour": "ciPED_BSFour_", "iPedBitsetFive": "ciPED_BSFive_",
           "iPedBitsetSix": "ciPED_BSSix_", "iPedBitsetSeven": "ciPED_BSSeven_", "iPedBitsetEight": "ciPED_BSEight_",
           "iVehBitSet": "ciFMMC_VEHICLE_", "iVehBitsetTwo": "ciFMMC_VEHICLE2_", "iVehBitsetThree": "ciFMMC_VEHICLE3_",
           "iObjectBitSet": "cibsOBJ_", "iObjectBitSetTwo": "cibsOBJ2_", "iLocBS": "ciLoc_BS_", "iLocBS2": "ciLoc_BS2_"}
# Where each struct sits in the converted files: label, path under "fmmc" ('*' = every element)
STRUCTS = [("Mission (g_FMMC_STRUCT)", ("g_FMMC_STRUCT",)),
           ("Team rules (sFMMCEndConditions)", ("g_FMMC_STRUCT", "sFMMCEndConditions", "*")),
           ("Peds (sPlacedPed)", ("g_FMMC_STRUCT_ENTITIES", "sPlacedPed", "*")),
           ("Vehicles (sPlacedVehicle)", ("g_FMMC_STRUCT_ENTITIES", "sPlacedVehicle", "*")),
           ("Objects (sPlacedObject)", ("g_FMMC_STRUCT_ENTITIES", "sPlacedObject", "*")),
           ("Locations (sGotoLocationData)", ("g_FMMC_STRUCT_ENTITIES", "sGotoLocationData", "*")),
           ("Zones (sPlacedZones)", ("g_FMMC_STRUCT_ENTITIES", "sPlacedZones", "*")),
           ("Doors (sSelectedDoor)", ("g_FMMC_STRUCT_ENTITIES", "sSelectedDoor", "*")),
           ("Props (sPlacedProp)", ("g_FMMC_STRUCT_ENTITIES", "sPlacedProp", "*")),
           ("Loose props (sPlacedDynoProp)", ("g_FMMC_STRUCT_ENTITIES", "sPlacedDynoProp", "*")),
           ("World props (sWorldProps)", ("g_FMMC_STRUCT_ENTITIES", "sWorldProps", "*")),
           ("Pickups (sPlacedWeapon)", ("g_FMMC_STRUCT_ENTITIES", "sPlacedWeapon", "*")),
           ("Cover points (sPlacedCoverPoints)", ("g_FMMC_STRUCT_ENTITIES", "sPlacedCoverPoints", "*")),
           ("Dummy blips (sDummyBlips)", ("g_FMMC_STRUCT_ENTITIES", "sDummyBlips", "*")),
           ("Dialogue triggers (sDialogueTriggers)", ("g_FMMC_STRUCT", "sDialogueTriggers", "*")),
           ("Scripted cutscenes (sScriptedCutsceneData)", ("g_FMMC_STRUCT", "sScriptedCutsceneData", "*")),
           ("Mocap cutscenes (sMocapCutsceneData)", ("g_FMMC_STRUCT", "sMocapCutsceneData", "*")),
           ("End mocap (sEndMocapSceneData)", ("g_FMMC_STRUCT", "sEndMocapSceneData")),
           ("Player rules (sPlayerRuleData)", ("g_FMMC_STRUCT", "sPlayerRuleData", "*"))]


def walk(node, path):
    """Every dict at `path` under node ('*' = every element of an array held as a dict)."""
    if not path:
        if isinstance(node, dict):
            yield node
        return
    if not isinstance(node, dict):
        return
    if path[0] == "*":
        for child in node.values():
            yield from walk(child, path[1:])
    elif path[0] in node:
        yield from walk(node[path[0]], path[1:])


def bits_of(value):
    """Every set bit of a bitset value (an int, or per rule / per team a dict of ints)."""
    if isinstance(value, dict):
        for v in value.values():
            yield from bits_of(v)
    elif isinstance(value, int):
        for b in range(32):
            if (value & 0xFFFFFFFF) >> b & 1:
                yield b


def main() -> None:
    builder = build.Builder()
    logic = {v: k.replace("FMMC_OBJECTIVE_LOGIC_", "") for v, k in builder.fmmc()["logic"].items()}
    order = json.loads((HERE / "rs_heists.json").read_text(encoding="utf-8"))
    heist_of, seq = {}, []
    for strand in order["strands"]:
        for setup in strand["setups"]:
            heist_of[setup["root"]] = strand["name"]
            seq.append(setup["root"])
        heist_of[strand["root"]] = strand["name"]
        seq.append(strand["root"])
    docs, built = {}, {}
    for path in sorted((HERE / "missions").glob("*.json.gz")):
        doc = json.loads(gzip.decompress(path.read_bytes()))
        docs[doc["root"]] = doc
        built[doc["root"]] = builder.mission(path)
    roots = [r for r in seq if r in docs] + sorted(r for r in docs if r not in seq)
    short = {r: docs[r]["name"] for r in roots}
    spawn_names = {v: k.replace("ciOBJECTIVE_SPAWN_LIMIT_", "") for v, k in builder.names("ciOBJECTIVE_SPAWN_LIMIT_").items()}
    drop_names = {v: k.replace("ciFMMC_DROP_OFF_TYPE_", "") for v, k in builder.names("ciFMMC_DROP_OFF_TYPE_").items()}
    out = []

    def table(title, rows, head):
        out.append(f"\n### {title}\n")
        out.append("| " + " | ".join(head) + " |")
        out.append("|" + "---|" * len(head))
        out.extend("| " + " | ".join(str(c) for c in row) + " |" for row in rows)

    def used_in(rs):
        return f"{len(rs)}: " + ", ".join(sorted({short[r] for r in rs}, key=str.lower))

    out += ["# Coverage: what Rockstar's 33 heist mission files use, and what is built",
            "",
            "Written by `python -I tools/heist/coverage.py` from `missions/*.json.gz`. \"Built\" means pd_mission's rules act",
            "on it (`BUILT_*` in coverage.py, kept in step with `server/rules.lua`); for a field, that build.py reads it into",
            "the mission data. Everything else is still ignored by the engine: each row is work to do or to rule out.",
            "",
            "## Missions",
            "",
            "| Heist | Mission | Root | Teams | Rules per team | Players | Peds | Vehicles | Objects | Locations |",
            "|---|---|---|---|---|---|---|---|---|---|"]
    for r in roots:
        m = built[r]
        out.append(f"| {heist_of.get(r, '(never plays)')} | {m['name']} | `{r}` | {m['teamCount']} | "
                   f"{' / '.join(str(t['rules']) for t in m['teams'])} | {m['players']['min']}-{m['players']['max']} | "
                   f"{len(m['peds'])} | {len(m['vehicles'])} | {len(m['objects'])} | {len(m['locations'])} |")

    out.append("\n## Objectives, spawns, drop-offs")
    objectives, spawns, drops = {}, {}, {}
    for r in roots:
        m = built[r]
        for kind in ("peds", "vehicles", "objects", "locations", "playerRules"):
            for x in m[kind]:
                for chain in x["chain"]:
                    for _, lg in chain:
                        objectives.setdefault((kind, logic.get(lg, str(lg))), set()).add(r)
                if "mode" in x:
                    spawns.setdefault(spawn_names.get(x["mode"], str(x["mode"])), set()).add(r)
        for t, team in enumerate(m["teams"]):
            for n in range(team["rules"]):
                delivers = any(lg == 1 and pri == n for kind in ("peds", "vehicles", "objects") for x in m[kind]
                               for pri, lg in x["chain"][t])
                if delivers:
                    drops.setdefault(drop_names.get(team["dropOffType"][n], str(team["dropOffType"][n])), set()).add(r)
    table("Objective types (entity kind, their rule logic)",
          [(k, n, "yes" if (k, n) in BUILT_OBJECTIVES else "**no**", used_in(rs))
           for (k, n), rs in sorted(objectives.items(), key=lambda kv: (kv[0] in BUILT_OBJECTIVES, -len(kv[1])))],
          ["Kind", "Logic", "Built", "Missions"])
    games = {}
    for r in roots:
        for x in built[r]["objects"]:
            if x.get("minigame"):
                games.setdefault(x["minigame"], set()).add(r)
    table("Minigames (an object's MINIGAME rule: the first bit set of iLegacyMiniGameBitSet, in their order)",
          [(n, "yes" if n in BUILT_MINIGAMES else "**no**", used_in(rs))
           for n, rs in sorted(games.items(), key=lambda kv: (kv[0] in BUILT_MINIGAMES, -len(kv[1])))],
          ["Minigame", "Built", "Missions"])
    table("Spawn modes (iAssociatedSpawn)",
          [(n, "yes" if n in BUILT_SPAWNS else "**no**", used_in(rs)) for n, rs in sorted(spawns.items(), key=lambda kv: -len(kv[1]))],
          ["Mode", "Built", "Missions"])
    table("Drop-off types of get-and-deliver rules",
          [(n, "yes" if n in BUILT_DROPS else "**no**", used_in(rs)) for n, rs in sorted(drops.items(), key=lambda kv: -len(kv[1]))],
          ["Type", "Built", "Missions"])

    out.append("\n## Bits set in their bitsets")
    bit_names = {field: dict(builder.names(prefix)) for field, prefix in BITSETS.items()}
    seen = {}
    for r in roots:
        for _, path in STRUCTS:
            for node in walk(docs[r]["fmmc"], path):
                for field, value in node.items():
                    if field in BITSETS:
                        for b in set(bits_of(value)):
                            seen.setdefault((field, b), set()).add(r)
    table("By field and bit",
          [(f"`{field}`", b, f"`{bit_names[field].get(b, '?')}`", used_in(rs))
           for (field, b), rs in sorted(seen.items(), key=lambda kv: (list(BITSETS).index(kv[0][0]), kv[0][1]))],
          ["Field", "Bit", "Their name", "Missions"])

    out.append("\n## Fields that differ from their declared start")
    for label, path in STRUCTS:
        fields = {}
        for r in roots:
            for node in walk(docs[r]["fmmc"], path):
                for field in node:
                    fields.setdefault(field, set()).add(r)
        if fields:
            table(label, [(f"`{field}`", "yes" if field.upper() in build.View.read else "no", used_in(rs))
                          for field, rs in sorted(fields.items(), key=lambda kv: (kv[0].upper() in build.View.read, -len(kv[1]), kv[0]))],
                  ["Field", "Read by build.py", "Missions"])
    (HERE / "coverage.md").write_bytes(("\n".join(out) + "\n").encode("utf-8"))
    print(f"coverage.md: {len(roots)} missions, {len(objectives)} objective types "
          f"({sum(1 for k in objectives if k not in BUILT_OBJECTIVES)} not built), {len(seen)} bits")


if __name__ == "__main__":
    main()
