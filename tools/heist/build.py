"""Write pd_mission's data from the converted missions (missions/*.json.gz) and their heist data (rs_heists.json).

    python tools/heist/build.py              every mission -> [custom]/pd_mission/data/missions/<root id>.json, fmmc.json;
                                             [custom]/pd_heist/data/heists.json and payout_grid.json
    python tools/heist/build.py rules ROOT   print one mission's rules per team: every objective by priority

Each mission keeps what the engine runs, in their names and with their numbers:
  - teams: start, rules, each rule's objective texts, drop-off, time limit, wanted settings, lives
  - peds, vehicles, objects, locations, player rules: model, place, and the objective chain per team (their own
    priority and rule type, then their extra objectives: iExtraObjective*, converted with their
    GET_FMMC_RULE_FROM_CREATOR_RULE), spawn and cleanup (iAssociated* / iCleanup*)
A field the sparse files leave out is its declared starting value (fmmc's schema), so nothing is guessed.
"""
import gzip
import json
import math
import random
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import fmmc  # noqa: E402

ROOT = fmmc.ROOT
RESOURCE = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_mission"
DATA = RESOURCE / "data"
HEIST_DATA = RESOURCE.parent / "pd_heist" / "data"
TEAMS = 4                                   # FMMC_MAX_TEAMS
VERSION = 1


# Who chases (their GET_GANG_BACKUP_TYPE_DATA, the types these missions use): vehicle, its kind, ped, weapon, the weapons to
# choose from where the rule says at random, and the end of the "lose them" text's label.
CHASERS = {
    "LOST": ("daemon", "bike", "g_m_y_lost_01", "WEAPON_PISTOL", ["WEAPON_MICROSMG", "WEAPON_PISTOL", "WEAPON_SAWNOFFSHOTGUN"], "LOST"),
    "VAGOS": ("cavalcade2", "automobile", "g_m_y_mexgoon_02", "WEAPON_PISTOL", ["WEAPON_MICROSMG", "WEAPON_PISTOL"], "VAG"),
    "PROFESSIONALS": ("granger", "automobile", "mp_g_m_pros_01", "WEAPON_MICROSMG", ["WEAPON_MICROSMG", "WEAPON_COMBATPISTOL"], "PROF"),
    "BALLAS": ("baller", "automobile", "g_m_y_ballaorig_01", "WEAPON_MICROSMG", ["WEAPON_MICROSMG", "WEAPON_PISTOL"], "BALL"),
    "FIB": ("fbi", "automobile", "s_m_m_fibsec_01", "WEAPON_PISTOL", ["WEAPON_HEAVYPISTOL", "WEAPON_PISTOL"], "FIB"),
    "ONEIL_BROS": ("sandking", "automobile", "a_m_m_hillbilly_01", "WEAPON_PISTOL", ["WEAPON_MICROSMG", "WEAPON_PISTOL", "WEAPON_SNSPISTOL"], "ONL"),
    "KOREANS": ("fugitive", "automobile", "g_m_y_korean_01", "WEAPON_PISTOL", ["WEAPON_MICROSMG", "WEAPON_PISTOL"], "KOR"),
    "MERRYWEATHER_MESAS": ("mesa3", "automobile", "s_m_y_blackops_01", "WEAPON_MICROSMG", ["WEAPON_MICROSMG", "WEAPON_HEAVYPISTOL"], "MER"),
    "KOREANS2": ("feltzer2", "automobile", "g_m_y_korean_01", "WEAPON_MICROSMG", ["WEAPON_MICROSMG", "WEAPON_COMBATPISTOL"], "KOR"),
}


class View:
    """A struct of theirs read from a sparse file: a field that isn't there is its declared starting value."""

    def __init__(self, schema, tname, data):
        self.schema, self.tname, self.data = schema, tname, data if isinstance(data, dict) else {}

    read = set()                            # field names the builder has read (coverage.py's "read by build.py")

    def __getitem__(self, name):
        field = self.schema.field(self.tname, name)
        if field is None:
            raise KeyError(f"{self.tname} has no field {name}")
        spelled, ftype, sizes, init = field
        View.read.add(spelled.upper())
        value = self.data.get(spelled)
        if sizes:
            return Array(self.schema, ftype, sizes, value)
        if self.schema.fields(ftype) is not None:
            return View(self.schema, ftype, value)
        return value if value is not None else fmmc.plain(self.schema.default(ftype, [], init))


class Array:
    def __init__(self, schema, elem, sizes, data):
        self.schema, self.elem, self.sizes = schema, elem, sizes
        self.data = data if isinstance(data, dict) else {}

    def __getitem__(self, i):
        value = self.data.get(str(i))
        if len(self.sizes) > 1:
            return Array(self.schema, self.elem, self.sizes[1:], value)
        if self.schema.fields(self.elem) is not None:
            return View(self.schema, self.elem, value)
        if value is not None:
            return value
        return fmmc.plain(self.schema.default(self.elem, [], None))


class Builder:
    def __init__(self):
        self.script = fmmc.new_script()
        self.schema = self.script.schema
        e = self.script.enums
        self.max_rules = e["FMMC_MAX_RULES"]
        self.ignore = e["FMMC_PRIORITY_IGNORE"]
        rs = json.loads((HERE / "rs_heists.json").read_text(encoding="utf-8"))
        self.finales = {f["root"] for f in rs["payouts"]["finale"]}
        # (a finale in two parts: what the first goes on with is the finale too, the Pacific Standard Job's getaway)
        for root in list(self.finales):
            first = HERE / "missions" / f"{root}.json.gz"
            if first.exists():
                g = json.loads(gzip.decompress(first.read_bytes()))["fmmc"]["g_FMMC_STRUCT"]
                self.finales |= {r for r in (g.get("tl23NextContentID") or {}).values() if r}
        self.heights = json.loads((HERE / "vehicle_heights.json").read_text(encoding="utf-8"))
        self.pickup_types = {}                  # PICKUP_* value -> name (pickup())
        self.creator = {}                       # ciSELECTION_* value -> their controller's rule type
        for (name,) in self.constants("ciSELECTION_"):
            value = e.get(name)
            if isinstance(value, int):
                self.creator[value] = self.script.call("GET_FMMC_RULE_FROM_CREATOR_RULE", value)

    def constants(self, prefix):
        rows = self.script.index.db.execute("SELECT d.name FROM defs d WHERE d.name LIKE ? AND d.kind IN ('CONST', 'MEMBER')",
                                            (prefix + "%",)).fetchall()
        return [row for row in rows if row[0].lower().startswith(prefix.lower())]    # LIKE's _ matches any character

    def names(self, prefix) -> dict:
        """value -> name for a family of their constants (FMMC_OBJECTIVE_LOGIC_*, ciOBJECTIVE_SPAWN_LIMIT_*...)."""
        out = {}
        for (name,) in self.constants(prefix):
            value = self.script.enums.get(name)
            if isinstance(value, int) and not name.endswith("_MAX"):
                out.setdefault(value, name)
        return out

    # ---- one mission --------------------------------------------------------------------------------------------

    def mission(self, path: Path) -> dict:
        doc = json.loads(gzip.decompress(path.read_bytes()))
        g = View(self.schema, "FMMC_GLOBAL_STRUCT", doc["fmmc"].get("g_FMMC_STRUCT"))
        e = View(self.schema, "FMMC_GLOBAL_STRUCT_ENTITIES", doc["fmmc"].get("g_FMMC_STRUCT_ENTITIES"))
        extra = self.extras(g)
        self.voices = self.speakers(g)
        self.ped_names, self.vehicle_names, self.object_names = e["tlCustomPedName"], e["tlCustomVehName"], e["tlCustomObjName"]
        teams = [self.team(g, t, g["iMaxNumberOfTeams"] or 1) for t in range(g["iMaxNumberOfTeams"] or 1)]
        out = {"version": VERSION, "root": doc["root"], "name": doc["name"], "type": doc["type"],
               "players": {"min": g["iMinNumParticipants"], "max": g["iNumParticipants"],
                           "perTeam": [g["iNumPlayersPerTeam"][t] for t in range(len(teams))],
                           "maxPerTeam": [g["iMaxNumPlayersPerTeam"][t] for t in range(len(teams))]},
               # whose deaths count against a team's lives (their IS_MISSION_TEAM_LIVES / _COOP_TEAM_LIVES / _PLAYER_LIVES)
               "livesMode": self.lives_mode(g["iOptionsMenuBitSet"]),
               # the mission's description (their tl63MissionDecription, in 63-character pieces) and each team's role
               # name on the planning board (their GET_CORONA_TEAM_NAME: COR_TEAM_[S_]<iTeamNames>, or the custom label)
               "description": "".join(v for _, v in sorted((int(k), v) for k, v in g["tl63MissionDecription"].data.items())),
               "roles": [self.role_label(g, t, single) for t in range(len(teams)) for single in (True, False)],
               # where the job starts (their header's vStartPos: its corona; the setup board's map marks it)
               "startPos": g["vStartPos"],
               "teamCount": len(teams), "teams": teams,
               "peds": [self.ped(e["sPlacedPed"][i], extra.get((self.script.enums["ciRULE_TYPE_PED"], i)), len(teams))
                        for i in range(e["iNumberOfPeds"])],
               "vehicles": [self.vehicle(e["sPlacedVehicle"][i], extra.get((self.script.enums["ciRULE_TYPE_VEHICLE"], i)), len(teams))
                            for i in range(e["iNumberOfVehicles"])],
               "objects": [self.object(e["sPlacedObject"][i], extra.get((self.script.enums["ciRULE_TYPE_OBJECT"], i)), len(teams))
                           for i in range(e["iNumberOfObjects"])],
               "locations": [self.location(e["sGotoLocationData"][i], extra.get((self.script.enums["ciRULE_TYPE_GOTO"], i)), len(teams))
                             for i in range(max(e["iNumberOfGoToLocations"][t] for t in range(len(teams))))],
               "playerRules": [self.player_rule(g["sPlayerRuleData"][i], len(teams))
                               for i in range(max(g["iNumberOfPlayerRules"][t] for t in range(len(teams))))],
               "cutscenes": self.cutscenes(g),
               # Their dialogue triggers (Lester's lines, help texts, what starts the phone hack) and the voice of
               # each speaker number of the conversations.
               "speakers": self.speakers(g), "dialogue": self.dialogue(g, len(teams)),
               "endMocap": self.end_mocap(g),
               # the missions it goes straight on with (their strand missions): the usual one, then what a rule may choose
               "next": [r for r in (g["tl23NextContentID"][k] for k in range(self.script.enums["FMMC_MAX_STRAND_MISSIONS"])) if r],
               # a second part its crew comes into on other teams: per team of the first, the teams its members go to in
               # turn (iTeamStreaming, SET_UP_TEAM_SWAP_FOR_STRAND_MISSIONS), or False where they stay
               **({"split": self.team_split(g)} if g["iTeamStreaming"] else {}),
               "finale": doc["root"] in self.finales,
               # the drink on a finished heist: where (iCelebrationType; none named is the roof)
               "celebration": doc["root"] in self.finales and
               {0: "roof", 1: "bar", 2: "strip", 3: "apartment", 4: "trevor"}.get(g["iCelebrationType"], "roof"),
               # The police of the whole mission: the most stars it can give (iPolice), the prison's alarm with the first
               # of them (ciTRIGGER_ALARMS_ON_WANTED), and whether a death takes them away for good
               # (ciWANTED_CLEARED_ON_DEATH: otherwise they are given back at the respawn).
               "police": {"max": g["iPolice"] - 1 if 2 <= g["iPolice"] <= 6 else 5,
                          "alarm": self.bit(g, "iOptionsMenuBitSet", "ciTRIGGER_ALARMS_ON_WANTED")
                          and not self.bit(g, "iOptionsMenuBitSetSeven", "ciTURN_OFF_PRISON_YARD_AMB"),
                          "clearOnDeath": self.bit(g, "iOptionsMenuBitSet", "ciWANTED_CLEARED_ON_DEATH")},
               # how much traffic and how many people are about, 0 to 1 (a rule can change it: the teams' `density`)
               "density": {"cars": self.DENSITY[g["iTraffic"]], "peds": self.DENSITY[g["iPedDensity"]]},
               # the time of day and the weather it is played in
               "sky": self.sky(g), "score": self.music_score(g),
               "tripSkip": self.trip_skip(g, len(teams)),
               "safeDrive": g["iSafeDriveMultiplier"],              # the most a careful drive scores for the medals
               "elite": self.elite(g), "track": self.track(g), "cashGrab": self.cash_grab(doc["root"], e),
               "crowd": self.crowd(g, e, teams),
               # Their mid-mission mocaps: a cutscene rule's iPlayerRuleLimit at or past scriptedMax names one
               # (limit - scriptedMax), as their PROCESS_MOCAP_CUTSCENE reads it.
               "scriptedMax": self.script.call("FMMC_GET_MAX_SCRIPTED_CUTSCENES"),
               "mocaps": self.mocaps(g, e),
               # Their doors (legacy fields): how each starts (locked, swinging free, the standard config's open
               # ratio) and what it becomes when `team` reaches `rule` (free, or held at the alt config's ratio).
               "doors": [self.door(e["sSelectedDoor"][i]) for i in range(e["iNumberOfDoors"])],
               # What is placed about it: props, loose props, pickups, zones, pieces of the map (client/scenery.lua).
               "scenery": self.scenery(g, e, len(teams), doc["name"]),
               # Their dummy blips (sDummyBlips): map blips with nothing under them, shown on one rule of one team.
               "dummyBlips": self.dummy_blips(e),
               "critical": self.critical(g, e, len(teams)),
               "arrivals": self.arrivals(g, e, len(teams))}
        # (a door is opened by a minigame alone: the others are the first door, left there by an unset field)
        game = self.script.enums["FMMC_OBJECTIVE_LOGIC_MINIGAME"]
        for t, team in enumerate(out["teams"]):
            team["linkedDoors"] = [d for d in team["linkedDoors"]
                                   if any([d["rule"], game] in [c[:2] for c in o["chain"][t]] for o in out["objects"] if t < len(o["chain"]))]
        return out

    def trip_skip(self, g, teams):
        """Their trip skip (MANAGE_TRIP_SKIP), or False: per team the place its vehicle is put at, its heading and the
        camera it is shown from (rot, fov); all: the whole crew skips together, by team 0's. The rules it is on are the
        team's ruleBits2 (ciBS_RULE2_USE_TRIP_SKIP)."""
        out = [{"pos": g["vTripSkipPos"][t], "heading": g["fTripSkipHeading"][t], "cam": g["vTripSkipCamPos"][t],
                "rot": g["vTripSkipCamRot"][t], "fov": g["fTripSkipCamFOV"][t]} if any(g["vTripSkipPos"][t]) else False
               for t in range(teams)]
        if not any(out):
            return False
        # (offered from 5 s after the first line was said, or after the line named here: iTripSkipHelpDialogue)
        return {"all": self.bit(g, "iOptionsMenuBitSetTwo", "ciTRIP_SKIP_ALL"), "teams": out,
                "after": g["iTripSkipHelpDialogue"] if g["iTripSkipHelpDialogue"] >= 0 else False}

    def arrivals(self, g, e, teams) -> list:
        """Per team, the peds whose route ending fails it (iCriticalGoToPedDoubleBS: the Wet Work prosecutors getting
        inside City Hall) and those whose route ending passes its rule (iGoToPedCompletesRuleDoubleBS), as their
        MANAGE_PED_ARRIVAL_RESULTS reads them."""
        out = []
        for t in range(teams):
            fail = [g["iCriticalGoToPedDoubleBS"][t][k] for k in range(2)]
            done = [g["iGoToPedCompletesRuleDoubleBS"][t][k] for k in range(2)]
            n = e["iNumberOfPeds"]
            out.append({"fail": [i for i in range(n) if fail[i // 32] >> (i % 32) & 1],
                        "pass": [i for i in range(n) if done[i // 32] >> (i % 32) & 1]})
        return out

    def critical(self, g, e, teams) -> list:
        """Per team, the entities whose loss fails it (their iMissionCriticalVehBS, iMissionCriticalPedDoubleBS and
        iMissionCriticalObjBS, which RUN_TEAM_VEH_FAIL_CHECKS and friends read through MC_serverBD.iMissionCritical*):
        the Fleeca finale's Kuruma and Cargobob. Each list holds [index, removal rule]: from that rule of the team on
        the entity no longer counts (iMissionCriticalRemovalRule; -1 when it never stops counting)."""
        out = []
        for t in range(teams):
            veh_bits, obj_bits = g["iMissionCriticalVehBS"][t], g["iMissionCriticalObjBS"][t]
            ped_bits = [g["iMissionCriticalPedDoubleBS"][t][k] for k in range(2)]

            def until(x):
                r = x["iMissionCriticalRemovalRule"][t]
                return r if r > 0 else -1
            out.append({
                "vehicles": [[i, until(e["sPlacedVehicle"][i])] for i in range(e["iNumberOfVehicles"]) if veh_bits >> i & 1],
                "peds": [[i, until(e["sPlacedPed"][i])] for i in range(e["iNumberOfPeds"]) if ped_bits[i // 32] >> (i % 32) & 1],
                "objects": [[i, -1] for i in range(e["iNumberOfObjects"]) if obj_bits >> i & 1]})
        return out

    def extras(self, g) -> dict:
        """(entity type, entity id) -> per team the list of (priority, rule type) after its own objective."""
        out = {}
        for n in range(self.script.enums["MAX_NUM_EXTRA_OBJECTIVE_ENTITIES"]):
            kind, ident = g["iExtraObjectiveEntityType"][n], g["iExtraObjectiveEntityID"][n]
            if kind < 0 or ident < 0:
                continue
            per_team = []
            for t in range(TEAMS):
                chain = []
                for k in range(self.script.enums["MAX_NUM_EXTRA_OBJECTIVE_PER_ENTITY"]):
                    pri = g["iExtraObjectivePriority"][n][k][t]
                    if 0 <= pri < self.max_rules:
                        chain.append([pri, self.creator.get(g["iExtraObjectiveRule"][n][k][t], 0)])
                per_team.append(chain)
            out[(kind, ident)] = per_team
        return out

    def chain(self, priority, rule, extra, teams) -> list:
        """Per team: the objective's priority and rule type, then its extra objectives in their order, each taken only
        when its priority is past the one before (their CALCULATE_NEXT_VALID_OBJECTIVE_GIVEN_TYPE_AND_TEAM skips the
        rest) and its rule isn't NONE."""
        out = []
        for t in range(teams):
            chain = [[priority[t], rule[t]]] if 0 <= priority[t] < self.max_rules and rule[t] else []
            last = chain[0][0] if chain else -1
            for pri, logic in (extra[t] if extra else []):
                if pri > last and logic:
                    chain.append([pri, logic])
                    last = pri
            out.append(chain)
        return out

    def vehicle_type(self, model: int) -> str:
        """CreateVehicleServerSetter's type for a model, from the car mod tool's dump of every model's kind."""
        if not hasattr(self, "kinds"):
            dump = json.loads(gzip.decompress((ROOT / "tools" / "carmod" / "raw" / "dump.json.gz").read_bytes()))["cars"]
            self.kinds = {}
            for row in dump.values():
                h = row["hash"] - (1 << 32) if row["hash"] >= (1 << 31) else row["hash"]
                self.kinds[h] = ("heli" if row["heli"] else "plane" if row["plane"] else
                                 "boat" if row["boat"] or row["jetski"] else "bike" if row["bike"] or row["bicycle"] else
                                 "train" if row["train"] else "automobile")
        return self.kinds.get(model, "automobile")

    # ---- what the HUD reads (client/blips.lua): their blips, markers and GPS settings ---------------------------------

    @staticmethod
    def retry_clips(ec):
        """The clip number of each of a team's players on a retry, or False."""
        first, second = ec["iUnarmedAnimOnCheckPoint0"], ec["iUnarmedAnimOnCheckPoint1"]
        out = [first[k] if first[k] > -1 else second[k] if second[k] > -1 else False for k in range(4)]
        return out if any(v is not False for v in out) else False

    @staticmethod
    def mid_others(ec, team, n):
        rows = [[-1 if o == team else ec["iObjectiveMidPointProgressOtherTeamLogic"][r][o - (o > team)] for o in range(TEAMS)] for r in range(n)]
        return rows if any(x != -1 for row in rows for x in row) else False

    def bit(self, x, field, name) -> bool:
        return bool(x[field] >> self.script.enums[name] & 1)

    def blip_info(self, b, teams, scale=1.0) -> dict:
        """Their FMMC_BLIP_INFO_STRUCT, without what is at its usual value: colour (a blip colour of the game's, through
        GET_BLIP_COLOUR_FROM_CREATOR), scale, range (metres, no blip further off), and per team the rules the thing is
        blipped on whatever its own objective is ([from, to], -1 an open end; both -1: false)."""
        out = {}
        if b["iBlipColour"]:
            out["colour"] = self.script.call("GET_BLIP_COLOUR_FROM_CREATOR", b["iBlipColour"])
        if b["fBlipScale"] != scale:
            out["scale"] = round(b["fBlipScale"], 3)
        if b["fBlipRange"]:
            out["range"] = b["fBlipRange"]
        rules = []
        for t in range(teams):
            w = b["sTeamBlip"][t]
            pair = [w["iBlipOverrideStartRule"], w["iBlipOverrideEndRule"]]
            rules.append(False if pair == [-1, -1] else pair)
        if any(rules):
            out["rules"] = rules
        return out

    def midpoints(self, x, field, prefix, out) -> None:
        """The bits that make an end of a blip's rules that rule's midpoint (..._CustomBlipStart/EndOnMidpoint_T0 + team)."""
        c = self.script.enums
        for key, end in (("fromMid", "Start"), ("toMid", "End")):
            teams = x[field] >> c[f"{prefix}CustomBlip{end}OnMidpoint_T0"] & 0xF
            if teams and "rules" in out:
                out[key] = teams

    def ped_blip(self, p, teams) -> dict:
        out = self.blip_info(p["sPedBlipStruct"], teams)
        self.midpoints(p, "iPedBitsetThree", "ciPED_BSThree_", out)
        for key, field, name in (("off", "iPedBitset", "ciPED_BS_BlipOff"), ("follow", "iPedBitsetTwo", "ciPED_BSTwo_BlipOnFollow"),
                                 ("cone", "iPedBitsetThree", "ciPED_BSThree_ShowVisionCone"), ("solid", "iPedBitsetFour", "ciPED_BSFour_SolidBlip"),
                                 ("ai", "iPedBitsetFive", "ciPED_BSFive_AiBlipsOnly"), ("combat", "iPedBitsetFive", "ciPED_BSFive_Blip_After_Combat"),
                                 ("noAi", "iPedBitsetFive", "ciPED_BSFive_DisableHelicopterBlip"), ("height", "iPedBitsetFive", "ciPED_BSFive_ShowBlipHeightIndicator"),
                                 ("near", "iPedBitsetSix", "ciPED_BSSix_BlipOnlyInNoticeRange")):
            if self.bit(p, field, name):
                out[key] = True
        if p["iBlipNoticeRange"] >= 0:
            out["notice"] = p["iBlipNoticeRange"]
        # their IS_PED_A_SCRIPTED_COP: no blip of theirs while the player is wanted (the game blips cops itself then)
        if not self.bit(p, "iPedBitsetThree", "ciPED_BSThree_OverrideNotACop") and (
                self.bit(p, "iPedBitsetThree", "ciPED_BSThree_OverrideIsACop") or self.script.call("IS_MODEL_AMBIENT_MISSION_COP", p["mn"])):
            out["cop"] = True
        return out

    def blip_sprite(self, model: int) -> int:
        """Their GET_CORRECT_PED_BLIP_SPRITE_FOR_VEHICLE_MODEL: the blip of a vehicle by its model (0: the round one)."""
        if not hasattr(self, "sprites"):
            self.sprites = {}

            def kind(name):
                return lambda script, v, c: self.vehicle_type(v[0]) == name
            self.script.natives.update({"IS_THIS_MODEL_A_HELI": kind("heli"), "IS_THIS_MODEL_A_PLANE": kind("plane"),
                                        "IS_THIS_MODEL_A_BOAT": kind("boat"), "GET_STANDARD_BLIP_ENUM_ID": lambda script, v, c: 0})
        if model not in self.sprites:
            self.sprites[model] = int(self.script.call("GET_CORRECT_PED_BLIP_SPRITE_FOR_VEHICLE_MODEL", model, 0, 0) or 0)
        return self.sprites[model]

    def vehicle_blip(self, v, teams) -> dict:
        out = self.blip_info(v["sVehBlipStruct"], teams, 1.2)
        self.midpoints(v, "iVehBitsetThree", "ciFMMC_VEHICLE3_", out)
        for key, field, name in (("off", "iVehBitSet", "ciFMMC_VEHICLE_BLIP_OFF"), ("height", "iVehBitsetThree", "ciFMMC_VEHICLE3_ShowBlipHeightIndicator"),
                                 ("route", "iVehBitsetThree", "ciFMMC_VEHICLE3_AutoGPSVehicle")):
            if self.bit(v, field, name):
                out[key] = True
        sprite = self.blip_sprite(v["mn"])
        if sprite:
            out["sprite"] = sprite
        return out

    def object_blip(self, o, teams) -> dict:
        out = self.blip_info(o["sObjBlipStruct"], teams, 0.8)
        if o["sObjBlipStruct"]["iBlipStyle"] == 2:          # (their FMMC_OBJECTBLIP_NONE)
            out["off"] = True
        for key, name in (("height", "cibsOBJ_ShowHeightBlipIndicator"), ("route", "cibsOBJ_GPSToLocation")):
            if self.bit(o, "iObjectBitSet", name):
                out[key] = True
        return out

    def location_look(self, loc, teams) -> dict:
        """A location's blip and marker: hidden ones (off, bare), its GPS (cut: no route within this many metres, -1
        never one), the vehicle its team has to be in for either to show (-1: any), whole: per team, who has to be there
        (their ciGOTO_LOCATION_*, 0 one player), and the marker's size (their GET_CORONA_SIZE_AND_HEIGHT), height and
        depth, or a ring in the air."""
        c = self.script.enums
        out = {k: v for k, v in self.blip_info(loc["sLocBlipStruct"], teams).items() if k == "colour"}
        for key, name in (("off", "ciLoc_BS_HideBlip"), ("bare", "ciLoc_BS_HideMarker"), ("noArea", "ciLoc_BS_HideCaptAreaOnMap"),
                          ("offInside", "ciLoc_BS_HideBlipWhenInLocation"), ("noHighway", "ciLoc_BS_AvoidHighwayGPS")):
            if self.bit(loc, "iLocBS", name):
                out[key] = True
        if loc["iGPSCutOff"][0]:
            out["cut"] = loc["iGPSCutOff"][0]
        whole = [loc["iWholeTeamAtLocation"][t] for t in range(teams)]
        if any(whole):
            out["whole"] = whole
        needed = [loc["mnVehicleNeeded"][t] for t in range(teams)]
        if any(needed):
            out["vehicle"] = needed
        if loc["iArial"][0] == 1:
            out["ring"] = True
        r = loc["fRadius"][0]
        size = loc["iCoronaSize"]
        if size == c["LOCATION_CORONA_SIZE_ACTUAL"]:
            wide = max(2 * r, 0.3)
        elif size == c["LOCATION_CORONA_SIZE_THREE_QUARTER"]:
            wide = max(r, 0.3)
        elif size == c["LOCATION_CORONA_SIZE_CUSTOM"]:
            wide = max((1 + loc["fLocateCoronaScaler"]) * r, 0.5)
        elif size != c["LOCATION_CORONA_SIZE_SMALL"] and self.bit(loc, "iLocBS", "ciLoc_BS_UseStandardSizeLocate"):
            wide = 0.6
        elif size == c["LOCATION_CORONA_SIZE_SMALL"] or loc["iSmallCorona"][0] == 1:
            wide = min(max(r / 10, 0.3), 1.0)
        else:
            wide = min(max(r / 5, 0.5), 5.0)
        out["size"] = [round(wide, 3), loc["fLocateHeight"]]
        if loc["fLocateDepth"]:
            out["depth"] = loc["fLocateDepth"]
        return out

    def dummy_blips(self, e) -> list:
        """team, rule (-2: every rule), who sees it (bits 0-3: the teams), and their options by bit: 4 from the rule's
        midpoint on, 5 not in a vehicle, 6 with a GPS route. One no team sees is left out."""
        out = []
        for i in range(self.script.enums["FMMC_MAX_DUMMY_BLIPS"]):
            d = e["sDummyBlips"][i]
            if d["iTeam"] < 0 or not any(d["vPos"]) or not d["iBitSet"] & 0xF:
                continue
            colour = d["sDummyBlipBlipData"]["iBlipColour"]
            out.append({"pos": d["vPos"], "team": d["iTeam"], "rule": d["iRule"], "bits": d["iBitSet"], "name": d["tlDBName"] or "",
                        "home": d["iType"] == self.script.enums["ciFMMC_DROP_OFF_TYPE_PROPERTY"],     # (at the heist apartment)
                       
                        "scale": 1.0 if d["iBlipSize"] in (2, 4) else 0.7,
                        "colour": self.script.call("GET_BLIP_COLOUR_FROM_CREATOR", colour) if colour else 5})
        return out

    @staticmethod
    def spawn(x) -> dict:
        out = {"team": x["iAssociatedTeam"], "rule": x["iAssociatedObjective"], "mode": x["iAssociatedSpawn"],
               "cleanupTeam": x["iCleanupTeam"], "cleanupRule": x["iCleanupObjective"], "cleanupRange": x["iCleanupRange"]}
        # (or as another team gets to a rule of its own, whichever comes first)
        if x["iSecondAssociatedTeam"] > -1 and x["iSecondAssociatedObjective"] > -1 and x["iAssociatedSpawn"]:
            out["orSpawn"] = {"team": x["iSecondAssociatedTeam"], "rule": x["iSecondAssociatedObjective"], "mode": x["iSecondAssociatedSpawn"]}
        return out

    def ped(self, p, extra, teams) -> dict:
        # Health: their GET_PED_HEALTH_FROM_MENU of the menu value, or the precise value over 100 (SET_UP_FMMC_PED_RC);
        # the difficulty scaling is applied in the game (client/peds.lua).
        health = self.script.call("GET_PED_HEALTH_FROM_MENU", p["iHealth"])
        if p["iPedPreciseHealth"] > 100:
            health = p["iPedPreciseHealth"]
        out = {"model": p["mn"], "pos": p["vPos"], "heading": p["fHead"], "weapon": p["gun"],
               "relation": [p["iTeam"][t] for t in range(teams)], "health": health, "accuracy": p["iAccuracy"],
               "range": p["fRange"],
               "vehicle": p["iVehicle"], "seat": p["iVehicleSeat"], "chain": self.chain(p["iPriority"], p["iRule"], extra, teams),
               **self.spawn(p)}
        # where it stands instead on a retry from checkpoint 1 or 2 (Series A Funding's one)
        if any(any(abs(v) > 0.01 for v in p["vRestartPos"][c]) for c in range(2)):
            out["restartPos"] = [p["vRestartPos"][c] for c in range(2)]
            out["restartHeading"] = [p["fRestartHeading"][c] for c in range(2)]
        if self.bit(p, "iPedBitsetThree", "ciPED_BSThree_DynamicApartmentSpawnOverride"):
            out["atHome"] = True                                # outside the leader's apartment (data/starts.json)
        if self.bit(p, "iInventoryBS", "ciPED_INV_Briefcase_prop_ld_case_01"):
            out["briefcase"] = True
        # a hostage of the bank: which of the crowd it is (iCrowdControlID: 0 and 1 the cashiers, 2 to 9 the customers)
        if any(rule[1] == self.script.enums["FMMC_OBJECTIVE_LOGIC_CROWD_CONTROL"] for team in out["chain"] for rule in team):
            out["crowd"] = p["iCrowdControlID"]
        # Their goto tasks (sAssociatedGotoTaskData): the places the ped goes to in turn (walking, driving or
        # flying), each with a wait, a height above the ground to arrive at (aircraft) and a vehicle speed.
        task = p["sAssociatedGotoTaskData"]
        points = []
        for i in range(self.script.enums["MAX_ASSOCIATED_GOTO_TASKS"]):
            pt = task["sPointData"][i]
            if any(pt["vPosition"]):
                # Per point (their GET_ASSOCIATED_GOTO_TASK_DATA__* getters): the rule its team must have reached
                # and a place a player must be near before the ped sets off for it, its own arrival radii, and its
                # task bits (PED_ASSOCIATED_GOTO_TASK_TYPE_*: get out here, ignore the navmesh, taxi a plane...).
                point = {"pos": pt["vPosition"], "wait": pt["iWaitTime"], "height": pt["fCustomArrivalHeight"],
                         "speed": pt["iVehicleGotoSpeed"], "rule": pt["iAssociatedRule"], "bits": pt["iBitset"][0],
                         "radius": pt["fCustomArrivalRadius"], "vehRadius": pt["fCustomVehArriveRadius"]}
                if any(pt["vPlayerActivated_Pos"]) and pt["iPlayerActivated_Radius"] > 0:
                    point["area"] = [pt["vPlayerActivated_Pos"], pt["iPlayerActivated_Radius"]]
                points.append(point)
        if points:
            loop = task["iEntireTaskBitset"][0] >> self.script.enums["ciENTIRE_TASK_BITSET_LOOP_GOTO"] & 1
            out["route"] = {"points": points, "loop": bool(loop), "activation": p["iActivationRange"],
                            "arrival": task["iArrivalRadius"]}
            heli = self.heli_goto(p)
            if heli:
                out["route"]["heli"] = heli
        # Their secondary goto: where the ped goes once a team reaches a rule (the Cargobob flying off).
        if any(p["vSecondaryVector"]):
            out["secondary"] = {"team": p["iSecondaryTeam"], "rule": p["iSecondaryObjective"], "pos": p["vSecondaryVector"],
                                "height": p["fSecondaryVectorGroundHeight"]}
        out["brain"] = self.brain(p)
        out.update(self.goto_range(p["iGotoRange"], p["iPedBitsetFour"], "ciPED_BSFour_IgnoreProximityPrimaryRule"))
        # Their SET_UP_FMMC_PED_RC: no critical hits (and no ragdoll from bullets), only players' damage, and the
        # entity proofs (the Prison Break finale's Rashkovsky: no crits, explosion, collision and melee proof).
        c = self.script.enums
        bit = lambda field, name: bool(p[field] >> c[name] & 1)
        if bit("iPedBitset", "ciPED_BS_SufferCritsOverride"):
            out["noCrits"] = True
        if bit("iPedBitsetThree", "ciPED_BSThree_OnlyDamagedByPlayers"):
            out["playerDamageOnly"] = True
        # (the others die the moment they are in deep water, as theirs)
        if bit("iPedBitset", "ciPed_BS_DoesntDieInWater") or out.get("playerDamageOnly"):
            out["swims"] = True
        proofs = {k: bit("iPedBitsetFour", "ciPED_BSFour_%sProofFlag" % n) for k, n in
                  (("bullet", "Bullet"), ("flame", "Flame"), ("explosion", "Explosion"), ("collision", "Collision"),
                   ("melee", "Melee"), ("steam", "Steam"), ("smoke", "Smoke"))}
        if any(proofs.values()):
            out["proofs"] = {k: True for k, v in proofs.items() if v}
        out["blip"] = self.ped_blip(p, teams)
        setup = self.ped_setup(p)
        if setup:
            out["setup"] = setup
        self.respawns(p, "iPedRespawnLives", out, self.bit(p, "iPedBitsetFive", "ciPED_BSFive_FirstSpawnNotNearEntity"))
        self.cleanup(out, self.bit(p, "iPedBitset", "ciPED_BS_CleanupAtMidpoint"), self.bit(p, "iPedBitset", "ciPED_BS_IgnoreVisCheckCleanup"),
                     self.bit(p, "iPedBitsetFive", "ciPED_BSFive_FleeOnCleanup"))
        if not self.bit(p, "iPedBitset", "ciPED_BS_DontFleeDropOffs"):
            out["fleesDrop"] = True                             # (an enemy near a drop-off runs from it)
        # the rules on which it goes with a player of the team though none of them is about it (iFollowTeamOnRuleBS)
        if any(p["iFollowTeamOnRuleBS"][t] for t in range(teams)):
            out["follows"] = [[r for r in range(32) if p["iFollowTeamOnRuleBS"][t] >> r & 1] for t in range(teams)]
        # how it goes with whoever collects it: beside them, how far off, and which seat it takes
        c = self.script.enums
        walks = {}
        if self.bit(p, "iPedBitset", "ciPED_BS_GroupAlongSide"):
            walks["beside"] = True
        if self.bit(p, "iPedBitsetFour", "ciPED_BSFour_AlwaysUseActionModeWhenInGroup"):
            walks["ready"] = True
        if p["iGroupFollowRange"] != 0:
            walks["spacing"] = float(p["iGroupFollowRange"])
        seat = {c["ciFMMC_SeatPreference_Passenger"]: 0, c["ciFMMC_SeatPreference_Front_Seats"]: 0, c["ciFMMC_SeatPreference_Rear_Left"]: 1,
                c["ciFMMC_SeatPreference_Rear_Right"]: 2}.get(p["iVehicleSeatPreference"])
        if seat is not None:
            walks["seat"] = seat
        if walks:
            out["walks"] = walks
        if self.bit(p, "iPedBitset", "ciPED_BS_Ped_Arrived_On_Death"):
            out["diesArrived"] = True                           # (killed counts as having got where it was going)
        if self.bit(p, "iPedBitsetSix", "ciPED_BSSix_SpookOnSpawn"):
            out["alert"] = True                                 # (knows the crew is there from the start)
        aggro = self.ped_aggro(p, teams)
        if aggro:
            out["aggro"] = aggro
        if p["iDialogueTeam"] != -1:
            out["talk"] = self.ped_talk(p)
        anim = self.ped_anim(p)
        if anim:
            out["anim"] = anim
        return out

    BREAKOUTS = {"SIT_ON_FLOOR", "WITSEC_CHAIR_SNOOZE", "UNFSHDBIZ_JUDGE_IDLE"}     # idles the alarm ends with their special one

    def idle_name(self, value):
        if not hasattr(self, "anim_names"):
            prefix = "ciPED_IDLE_ANIM__"
            self.anim_names = {v: n[len(prefix):] for v, n in self.names(prefix).items() if v != self.script.enums["ciPED_IDLE_ANIM__NONE"]}
        return self.anim_names.get(value)

    def ped_anim(self, p):
        """What it does while it stands about (iIdleAnim, on which of a team's rules) and its special animation (iSpecialAnim:
        on one rule, when one of iSpecialAnimTriggerTeamBitset's players is within fSpecialAnimTriggerRange, or when the
        alarm wakes it): client/anims.lua. A special with a range and no team never plays, in their game either."""
        c = self.script.enums
        two = lambda name: self.bit(p, "iPedBitsetTwo", "ciPED_BSTwo_" + name)
        idle, special = self.idle_name(p["iIdleAnim"]), self.idle_name(p["iSpecialAnim"])
        out = {}
        if idle:
            out["idle"] = idle
            mode = next((m for m, bit in (("just", "IdleAnimOnJustThisRule"), ("before", "IdleAnimBeforeAndInclThisRule"),
                                          ("after", "IdleAnimAfterAndInclThisRule")) if two(bit)), None)
            if mode:
                if p["iIdleAnimTeam"] == -1 or p["iIdleAnimRule"] == -1:
                    del out["idle"]
                else:
                    out["idleOn"] = [p["iIdleAnimTeam"], p["iIdleAnimRule"], mode, two("IdleAnim_On_Midpoint")]
        breaks = idle in self.BREAKOUTS and not self.bit(p, "iPedBitsetEleven", "ciPED_BSEleven_DontPlayBreakoutAnimWhenSpooked")
        reach = p["fSpecialAnimTriggerRange"] < c["cfMAX_SPECIALANIM_TRIGGER_DIST"]
        lester = (special or "").startswith("HEIST_TUT_LESTER")             # (his, in Scope Out, goes by the rule alone)
        if special and not lester and reach and not p["iSpecialAnimTriggerTeamBitset"] and not breaks:
            special = None
        if special:
            out["special"] = special
            if p["iSpecialAnimTeam"] != -1 and p["iSpecialAnimRule"] != -1 and (lester or not reach or p["iSpecialAnimTriggerTeamBitset"]):
                out["specialOn"] = [p["iSpecialAnimTeam"], p["iSpecialAnimRule"], two("SpecialAnim_On_Midpoint")]
                if reach and not lester:
                    out["range"], out["teams"] = p["fSpecialAnimTriggerRange"], p["iSpecialAnimTriggerTeamBitset"]
            if breaks:
                out["breaks"] = True
        if out and self.bit(p, "iPedBitsetTwelve", "ciPed_BSTwelve_DontDisruptAnim"):
            out["holds"] = True
        return out or None

    def ped_talk(self, p):
        """What a ped says to who comes near, and how long it puts up with them (their HANDLE_PED_SPEECH; client/talk.lua)."""
        out = {"team": p["iDialogueTeam"], "rule": p["iDialogueObjective"], "when": p["iDialogueTiming"], "line": p["iDialogueLine"],
               "range": p["iDialogueRange"]}
        if p["iAggroTime"] != -1:
            out["hostile"] = p["iAggroTime"]
        if p["iDialogueTiming"] == self.script.enums["FMMC_DIALOGUE_IN_ANGLED_AREA"]:
            out["area"] = [p["vDialogueAAPos1"], p["vDialogueAAPos2"], p["fDialogueAAWidth"]]
        for key, name in (("los", "ciPed_BS_LOSCheckForDialogue"), ("any", "ciPED_BS_PedDialogueAnyTime")):
            if self.bit(p, "iPedBitset", name):
                out[key] = True
        if p["iDialogueDelay"] > 0:
            raise SystemExit("a ped's line with a delay: client/talk.lua has none")
        return out

    @staticmethod
    def cleanup(out, mid, now, flee=False):
        """How it is cleaned up at its rule: only from the rule's midpoint, gone at once (else let go), or running off."""
        how = {k: True for k, v in (("mid", mid), ("now", now), ("flee", flee)) if v}
        if how and out["cleanupRule"] >= 0:
            out["cleanup"] = how

    @staticmethod
    def respawns(x, field, out, own_first):
        """Comes back once dead: how many times (their number is one of a list: 13 is for ever), and where (server/waves.lua).
        beside: it is near something the first time too."""
        n = x[field]
        if x["iSpawnNearType"] > 0 and x["iSpawnNearEntityID"] > -1 and out.get("rule", 0) > 0 and not own_first and out.get("vehicle", -1) < 0:
            out["beside"] = {"near": [x["iSpawnNearType"], x["iSpawnNearEntityID"]], "range": x["fRespawnRange"], "min": x["fRespawnMinRange"]}
        if n <= 0:
            return
        r = {"lives": {11: 15, 12: 20, 13: -1}.get(n, n)}
        if x["fRespawnRange"] > 0:
            r["range"] = x["fRespawnRange"]
        if x["fRespawnMinRange"] > 0:
            r["min"] = x["fRespawnMinRange"]
        if x["iSpawnNearType"] > 0 and x["iSpawnNearEntityID"] > -1:
            r["near"] = [x["iSpawnNearType"], x["iSpawnNearEntityID"]]
        if any(x["vSecondSpawnPos"]):
            r["second"] = x["vSecondSpawnPos"]                  # (as often there as at its first place)
        out["respawn"] = r

    def ped_aggro(self, p, teams):
        """What a ped that watches for the crew does once it notices them (iAgroFailPriority and the Aggro bits; server and
        client spook.lua): on[team] = [rule, when (0 on it, 1 from it on, 2 up to it), whether its midpoint turns it], or None."""
        bit = lambda field, name: self.bit(p, field, name)
        if all(p["iAgroFailPriority"][t] < 0 for t in range(teams)):
            return None
        on = []
        for t in range(teams):
            rule = p["iAgroFailPriority"][t]
            when = 1 if bit("iPedBitsetTwo", f"ciPED_BSTwo_AggroAfterAndInclRuleT{t}") else 2 if bit("iPedBitsetTwo", f"ciPED_BSTwo_AggroBeforeAndInclRuleT{t}") else 0
            on.append([rule, when, bit("iPedBitsetEight", f"ciPED_BSEight_Aggro_SwitchesOnMidpoint_T{t}")] if rule > -1 else False)
        out = {"on": on, "fails": not bit("iPedBitsetTwo", "ciPED_BSTwo_AggroDoesntFail"), "blast": p["fExplosionPerceptionRadius"]}
        for key, field, name in (("delay", "iPedBitsetThree", "ciPED_BSThree_AggroFailHasDelay"), ("all", "iPedBitsetFive", "ciPED_BSFive_AggroAlertsAllOtherAggroPeds"),
                                 ("deaf", "iPedBitsetFive", "ciPED_BSFive_BlockAggroAlertBroadcast"), ("hurt", "iPedBitsetFive", "ciPED_BSFive_AggroWhenHurtOrKilled"),
                                 ("wanted", "iPedBitsetFive", "ciPED_BSFive_AggroOnWanted"), ("weapon", "iPedBitsetTwo", "ciPED_BSTwo_AggroIncludeWeaponEquipped"),
                                 ("noBlock", "iPedBitsetTwo", "ciPED_BSTwo_AggroIgnoreBlockingVehicleMovemt"), ("sound", "iPedBitsetTwo", "ciPED_BSTwo_AggroWithSound"),
                                 ("npc", "iPedBitsetTwo", "ciPED_BSTwo_AggroIncludesNPCs"), ("tasks", "iPedBitsetTwo", "ciPED_BSTwo_TriggerTasksOnAggro"),
                                 ("body", "iPedBitsetThree", "ciPED_BSThree_AggroOnSeeingDeadBody")):
            if bit(field, name):
                out[key] = True
        for key, field, name in (("noTouch", "iPedBitsetTwo", "ciPED_BSTwo_AggroIgnoreTouchingT"), ("noRunover", "iPedBitsetThree", "ciPED_BSThree_AggroIgnorePotentialRunoverT"),
                                 ("act", None, None)):
            # (act: whoever has given up acting the guard or the prisoner, client/busexit.lua)
            v = [bit("iPedBitsetFour", f"ciPED_BSFour_AggroIf_T{t}_DroppedOutofSecondaryAnim") if key == "act" else bit(field, f"{name}{t}")
                 for t in range(teams)]
            if any(v):
                out[key] = v
        if p["iCustomPedName"] > -1 and self.ped_names[p["iCustomPedName"]]:
            out["name"] = self.ped_names[p["iCustomPedName"]]
        self.not_after(out, p, "iPedBitsetSix", "ciPED_BSSix_DontSpawnOnCheckpoint_")
        return out

    # setup key -> the bit of theirs behind it (their SET_UP_FMMC_PED_RC and TASK_PED_GENERAL_COMBAT)
    SETUP_BITS = {
        "watches": ("iPedBitsetFour", "ciPED_BSFour_HeadtrackClosestPlayer"),
        "watchesAll": ("iPedBitsetFive", "ciPED_BSFive_HeadtrackClosestPlayerNoPerception"),
        "ducks": ("iPedBitsetFour", "ciPED_BSFour_ReactToFriendlyGunfire"), "noDoors": ("iPedBitsetFive", "ciPED_BSFive_DoNotTriggerBarrier"),
        "farSight": ("iPedBitset", "ciPED_BS_ExtendedLOS"), "farSightInCombat": ("iPedBitsetFive", "ciPED_BSFive_ExtendLOSOnCombat"),
        "free": ("iPedBitset", "ciPED_BS_FreeMovementInCombat"), "vehicleGun": ("iPedBitset", "ciPED_BS_RocketPedsAndVehicles"),
        "deadSeen": ("iPedBitsetThree", "ciPED_BSThree_AggroOnSeeingDeadBody"), "lowRate": ("iPedBitsetThree", "ciPED_BSThree_LoweredShootRate"),
        "vehicleRockets": ("iPedBitsetThree", "ciPED_BSThree_UseRocketsInJets"), "noDive": ("iPedBitsetThree", "ciPED_BSThree_DisableEvasiveDive"),
        "noSilenced": ("iPedBitsetFour", "ciPED_BSFour_PreventReactingToSilencedCloneBullets"), "noScreams": ("iPedBitsetFour", "ciPED_BSFour_DisableScreams"),
        "noRagdoll": ("iPedBitsetFour", "ciPED_BSFour_DisableRagdolling"), "gunSafe": ("iPedBitsetFour", "ciPED_BSFour_Stop_Weapon_Firing_When_Dropped"),
        "noBlindFire": ("iPedBitsetFive", "ciPED_BSFive_DontBlindFireFromCover"), "strictAim": ("iPedBitsetFive", "ciPED_BSFive_UseStrictLOSAimChecks"),
        "noDriveBy": ("iPedBitsetFive", "ciPED_BSFive_DontDoDriveBys"), "informFar": ("iPedBitsetFive", "ciPED_BSFive_UseInformRangeWhenReceivingEvents"),
        "noHorn": ("iPedBitsetFive", "ciPED_BSFive_DontPlayHeadOnHornAnimWhenDiesInVeh"), "keepVehicle": ("iPedBitsetFive", "ciPED_BSFive_CanUseVehiclesForTasks"),
        "onFoot": ("iPedBitsetFive", "ciPED_BSFive_DontFleeInvehicle"), "ignoreExplosions": ("iPedBitsetFive", "ciPED_BSFive_IgnoreExplosions"),
        "runFromFire": ("iPedBitsetFive", "ciPED_BSFive_RunFromFiresAndExplosions"), "ignoreAmbient": ("iPedBitsetFive", "ciPED_BSFive_BlockAggroDueToAmbientPeds"),
        "oneHit": ("iPedBitsetFive", "ciPED_BSFive_OneHitKill"), "noDragOut": ("iPedBitsetFive", "ciPED_BSFive_DontAllowToBeDraggedOutOfVehicle"),
        "areaMoves": ("iPedBitsetSix", "ciPED_BSSix_DefensiveAreaMovesWithGotos"), "torch": ("iPedBitsetSix", "ciPED_BSSix_FlashlightsNGOnly"),
        "noShots": ("iPedBitsetThree", "ciPED_BSThree_StopShotFiredEventsAggroing"), "siren": ("iPedBitsetFour", "ciPED_BSFour_ActivateSiren_On_Aggro"),
    }

    def ped_setup(self, p) -> dict:
        """How a ped fights and what it notices (their SET_UP_FMMC_PED_RC, APPLY_PED_COMBAT_STYLE,
        SET_UP_FMMC_PED_DEFENSIVE_AREA): only what isn't their default. Beside SETUP_BITS: style (1 defensive, 2 berserk;
        aggressive without), area (the radius round its place it fights from), holstered, inform (metres it warns its
        friends within), sight (range, whole angle, peripheral angle), shootRange, airFirst, voice, money, gunOnRule
        (team, rule, weapon, from the midpoint, holstered, ready stance), dead (anim dict, name, how far down) and look (its
        clothes: components, then props; a drawable of -1 takes the prop off)."""
        c = self.script.enums
        bit = lambda field, name: bool(p[field] >> c[name] & 1)
        out = {k: True for k, (field, name) in self.SETUP_BITS.items() if bit(field, name)}
        if p["iCombatStyle"] != c["ciPED_AGRESSIVE"]:
            out["style"] = p["iCombatStyle"]
        if p["fRange"] != c["cfMAX_PATROL_RANGE"] and p["gun"] not in [c["WEAPONTYPE_" + n] for n in ("KNIFE", "BAT", "UNARMED", "DLC_BOTTLE")]:
            out["area"] = max(p["fRange"], 0.75)
        if p["iWepHolstered"] == c["ciPED_WEAPON_HOLSTERED_ON"]:
            out["holstered"] = True
        inform = 5 if bit("iPedBitsetThree", "ciPED_BSThree_AggroFailHasDelay") else p["iInformRange"]
        if inform:
            out["inform"] = inform
        sight = p["iPedPerceptionSettings"]
        if sight != c["ciPED_PERCEPTION_DEFAULT"]:
            out["sight"] = [self.script.call("GET_FMMC_PED_PERCEPTION_RANGE", -1, sight, p["fPedPerceptionCentreRange"]),
                            self.script.call("GET_FMMC_PED_PERCEPTION_FOV", sight, p["fPedPerceptionCentreAngle"]),
                            self.script.call("GET_FMMC_PED_PERIPHERAL_EXTREME", sight)]
        if p["iMaxShootingRange"]:
            out["shootRange"] = p["iMaxShootingRange"]
        if bit("iPedBitsetSix", "ciPED_BSSix_PreferAirCombat") or bit("iPedBitsetSix", "ciPED_BSSix_PreferNonAircraftTargets"):
            out["airFirst"] = True
        if p["iAmbientVoice"] > -1 and self.voices[p["iAmbientVoice"]]:
            out["voice"] = self.voices[p["iAmbientVoice"]]
        if p["iPedCashAmount"] != -1:
            out["money"] = p["iPedCashAmount"]
        if p["iGunOnRuleTeam"] != -1 and p["iGunOnRuleRule"] != -1 and p["wtGunOnRule"] not in (0, c["WEAPONTYPE_UNARMED"]):
            out["gunOnRule"] = {"team": p["iGunOnRuleTeam"], "rule": p["iGunOnRuleRule"], "weapon": p["wtGunOnRule"],
                                "mid": bit("iPedBitsetThree", "ciPED_BSThree_GunOnRule_OnMidpoint"),
                                "holstered": bit("iPedBitsetThree", "ciPED_BSThree_GunOnRule_Holstered"),
                                "ready": bit("iPedBitsetFour", "ciPED_BSFour_UseActionModeWhenArmedByGOR")}
        if bit("iPedBitsetFive", "ciPED_BSFive_StartDead"):
            down = {c["ci_DEAD_PED_ANIM_FBI_CPR_IDLE"]: 1.025, c["ci_DEAD_PED_ANIM_IAA_MORGUE_SEARCH"]: 2.06}
            out["dead"] = [self.script.call("GET_DEAD_PED_ANIM_DICT_NAME", p["iDeadAnim"]), self.script.call("GET_DEAD_PED_ANIM_NAME", p["iDeadAnim"]),
                           down.get(p["iDeadAnim"], 0.0)]
        look = self.ped_look(p["mn"], p["iModelVariation"])
        # (SET_UP_FMMC_PED_RC's own, by the model)
        if p["mn"] == fmmc.signed_hash("mp_g_m_pros_01"):
            look = [(look or [[], []])[0] + [[9, 0, 0]], (look or [[], []])[1]]
        elif p["mn"] == fmmc.signed_hash("ig_lestercrest"):
            look = [(look or [[], []])[0], (look or [[], []])[1] + [[1, 0, 0]]]
            out["walk"] = "move_heist_lester"
        if look:
            out["look"] = look
        return out

    def ped_look(self, model, variation):
        """The clothes their FMMC_SET_PED_VARIATION gives a model: what it calls, recorded. Where they pick one at random,
        so do we, but once and for all (seeded)."""
        if not hasattr(self, "looks"):
            self.looks = {}
            calls = self.look_calls = []
            keep = lambda name: lambda script, v, c: calls.append((name, [int(x) for x in v[1:4]])) or 0
            self.script.natives.update({n: keep(n) for n in ("SET_PED_COMPONENT_VARIATION", "SET_PED_PROP_INDEX", "CLEAR_PED_PROP", "GIVE_PED_HELMET")})
            self.script.natives["GET_RANDOM_INT_IN_RANGE"] = lambda script, v, c: self.dice.randrange(int(v[0]), max(int(v[1]), int(v[0]) + 1))
            self.script.natives["DEBUG_PRINTCALLSTACK"] = lambda *a: 0
        if (model, variation) not in self.looks:
            self.look_calls.clear()
            self.dice = random.Random(model * 31 + variation)
            self.script.call("FMMC_SET_PED_VARIATION", 1, model, variation)
            parts, props = [], []
            for name, v in self.look_calls:
                if name == "SET_PED_COMPONENT_VARIATION":
                    parts.append((v + [0, 0])[:3])
                elif name == "SET_PED_PROP_INDEX":
                    props.append((v + [0, 0])[:3])
                elif name == "CLEAR_PED_PROP":
                    props.append([v[0], -1, 0])
                else:
                    raise SystemExit(f"{name} in the look of model {model}: not carried over")
            self.looks[model, variation] = [parts, props] if parts or props else None
        return self.looks[model, variation]

    def brain(self, p) -> dict:
        """What their ped brain (FM_Mission_Controller_Peds_Brain.sch) needs to know of a ped: when its tasks
        start (MANAGE_PED_TASK_ACTIVATION: a player within its activation range or angled area, and a team at the
        rule of any of its four associations, by their action start mode), its action once its goto is done
        (iAssociatedAction: combat, go to / defend / attack the rule's target, take cover), its secondary task, when
        its tasks stop, and the settings their goto task reads (TASK_PED_GOTO_ANY_MEANS)."""
        c = self.script.enums
        bit = lambda field, name: bool(p[field] >> c[name] & 1)
        out = {"action": p["iAssociatedAction"], "style": p["iCombatStyle"], "range": p["iActivationRange"],
               "sight": bit("iPedBitset", "ciPED_BS_ActivationSight"), "driveSpeed": p["iDriveSpeed"],
               "walk": bit("iPedBitset", "ciPED_BS_AssActionWalk"), "onFoot": bit("iPedBitset", "ciPED_BS_GoToOnFoot"),
               "shootOnGoto": bit("iPedBitset", "ciPED_BS_PedAttackWhileGoto")
                              and not bit("iPedBitsetSix", "ciPED_BSSix_NeverShootOnGoto"),
               "canMove": bit("iPedBitset", "ciPED_BS_CanMoveBeforeCombat"),
               "stayOnAggro": bit("iPedBitsetFour", "ciPED_BSFour_StayInTasks_On_Aggro"),
               "alwaysCover": bit("iPedBitsetFour", "ciPED_BSFour_TakeCover_AlwaysTakeCover"),
               # where it takes cover (its own place if nowhere is named), and the place it takes cover from
               **{k: v for k, v in (("coverAt", p["vCoverLoc"]), ("coverFrom", p["vTakeCoverFromThisLoc"])) if any(v)},
               # how near an enemy has to be for the ped to drop its tasks and fight (0: it never does)
               "cancel": (100 if bit("iPedBitsetThree", "ciPED_BSThree_CancelTasksWSpookedChecks") else 60)
                         if bit("iPedBitsetThree", "ciPED_BSThree_CancelTasksToCombatPlayers")
                         and not bit("iPedBitsetEight", "ciPed_BSEight_ForceTaskMissionBoat") else 0,
               "stayIn": bit("iPedBitset", "ciPED_BS_DontGetOutAtEndOfGoto") or bit("iPedBitsetEight", "ciPed_BSEight_NeverLeaveVehicle"),
               "neverLeave": bit("iPedBitsetEight", "ciPed_BSEight_NeverLeaveVehicle"),
               "keepIfMoving": bit("iPedBitsetSix", "ciPED_BSSix_DontAbandonVehicleOnGoto_IfMoving"),
               "rope": bit("iPedBitset", "ciPED_BS_RappelAtGoToDest"), "hover": bit("iPedBitset", "ciPED_BS_HoverAtGoToDest"),
               "wander": p["fRange"] == c["cfMAX_PATROL_RANGE"], "flee": p["iFlee"] == c["ciPED_FLEE_ON"],
               "idle": p["iIdleAnim"] != c["ciPED_IDLE_ANIM__NONE"] or p["iSpecialAnim"] != c["ciPED_IDLE_ANIM__NONE"]}
        # HAS_ANY_TEAM_HIT_PED_TASK_ACTIVATION: with no first association the tasks are on at once.
        if p["iAssociatedTeam"] == -1 or p["iAssociatedObjective"] == -1:
            out["activate"] = None
        else:
            out["activate"] = [[p["iAssociatedTeam"], p["iAssociatedObjective"], p["iAssociatedActionStart"]]]
            for n in ("Second", "Third", "Fourth"):
                team, rule = p[f"i{n}AssociatedTeam"], p[f"i{n}AssociatedObjective"]
                if team != -1 and rule != -1:
                    out["activate"].append([team, rule, p[f"i{n}ActionStart"]])
        if any(p["vActivationAAPos1"]) and any(p["vActivationAAPos2"]) and p["fActivationAAWidth"] != 0:
            out["area"] = [p["vActivationAAPos1"], p["vActivationAAPos2"], p["fActivationAAWidth"]]
        if p["iSecondaryTeam"] != -1 and p["iSecondaryObjective"] != -1:
            out["secondary"] = {"team": p["iSecondaryTeam"], "rule": p["iSecondaryObjective"],
                                "start": p["iSecondaryActionStart"], "action": p["iSecondaryAction"]}
            if bit("iPedBitsetSix", "ciPED_BSSix_DeactivateSecondaryTaskWhenOutOfTriggerDistance"):
                out["secondary"]["lapses"] = True                   # (off again while out of `within`)
            if bit("iPedBitsetSeven", "ciPED_BSSeven_DeactivateSecondaryTaskWhenPlayerControlsTarget"):
                raise SystemExit("a second task a player's hold of its target ends: server/brain.lua has none")
            # what it is about, when that isn't the rule's own objective, and how near that it has to be first
            kind = {c["ciRULE_TYPE_PED"]: "peds", c["ciRULE_TYPE_VEHICLE"]: "vehicles",
                    c["ciRULE_TYPE_OBJECT"]: "objects"}.get(p["iSecondaryTargetOverrideType"])
            if kind and p["iSecondaryTargetOverrideID"] != -1:
                out["secondary"]["target"] = {"kind": kind, "i": p["iSecondaryTargetOverrideID"]}
                if p["iSecondaryActionTriggerDistanceFromTarget"] != -1:
                    out["secondary"]["within"] = p["iSecondaryActionTriggerDistanceFromTarget"]
        if bit("iPedBitsetSix", "ciPED_BSSix_AllowTaskingWhileGrouped"):
            out["grouped"] = True                                   # (keeps to its tasks while it follows somebody)
        if p["iStopTasksTeam"] != -1 and p["iStopTasksRule"] != -1:
            out["stop"] = [p["iStopTasksTeam"], p["iStopTasksRule"], bit("iPedBitsetFour", "ciPED_BSFour_StopTasks_OnMidpoint")]
        # Their arrival results (MANAGE_PED_ARRIVAL_RESULTS): per team the rule its route ending moves on (-1: the
        # team's current one; any other negative: any rule), and whether that skips a future rule or every rule up to it.
        out["progresses"] = [p["iGotoProgressesRule"][t] for t in range(TEAMS)]
        out["future"] = [bit("iPedBitsetSix", f"ciPED_BSSix_GotoProgressesRule_InvalidateFutureRule_T{t}") for t in range(TEAMS)]
        out["upTo"] = [bit("iPedBitsetSix", f"ciPED_BSSix_GotoProgressesRule_InvalidateAllRulesUpToAndIncl_T{t}") for t in range(TEAMS)]
        out["onTaskDone"] = bit("iPedBitsetSix", "ciPED_BSSix_PedArrivalResultsTriggerOnTaskCompletion")
        # on foot, put there after this long (ms) if it hasn't got there itself (without: never)
        if p["iWarpTimer"] != -1:
            out["warp"] = p["iWarpTimer"]
        # on foot at a sprint once alarmed; and hostile as soon as its tasks start (their defensive ped with a goto and an
        # activation range, PROCESS_PED_BODY)
        if bit("iPedBitsetThree", "ciPED_BSThree_SprintTaskOnAgro"):
            out["sprint"] = True
        if p["iActivationRange"] != 0 and p["iCombatStyle"] == c["ciPED_DEFENSIVE"] \
                and not bit("iPedBitsetThree", "ciPED_BSThree_DontCombatOnActivationRange"):
            out["alertOnStart"] = True
        # how near a driver keeps to what it goes to (0: no escort)
        if p["iPedEscortRange"] > 0:
            out["escort"] = p["iPedEscortRange"]
        elif c["ciACTION_GOTO"] in (p["iAssociatedAction"], p["iSecondaryAction"]) and not any(p["vPedHeliEscortOffset"]) \
                and not bit("iPedBitsetTwelve", "ciPed_BSTwelve_DoNotTryToEnterGoToTargetVehicle"):
            # sent to a vehicle it gets into it (ciTASK_GOTO_ENTITY): the seat, how long before it is put there (-1:
            # never), whether it stays in, and whether it fights once in
            seats = {c["ciFMMC_SeatPreference_Driver"]: -1, c["ciFMMC_SeatPreference_Passenger"]: 0, c["ciFMMC_SeatPreference_Front_Seats"]: 0,
                     c["ciFMMC_SeatPreference_Rear_Left"]: 1, c["ciFMMC_SeatPreference_Rear_Right"]: 2}
            out["enter"] = {"seat": seats.get(p["iVehicleSeatPreference"]), "warp": p["iWarpTimer"],
                            "stay": bit("iPedBitsetSix", "ciPED_BSSix_StayInVehicleAfterGotoEntityTask"),
                            "calm": bit("iPedBitsetFive", "ciPED_BSFive_PreventCombatTaskingWhileDoingGoto")}
        # a defensive guard with no way to where it is going comes at the crew instead; a driver whose car can't get
        # back to a road leaves it and runs
        if bit("iPedBitsetFive", "ciPED_BSFive_BecomeAggressiveOnGotoPathFail") and p["iCombatStyle"] == c["ciPED_DEFENSIVE"]:
            out["pushes"] = True
        if bit("iPedBitsetFive", "ciPED_BSFive_AbortGoToAndFleeIfVehicleIsStuck"):
            out["bails"] = True
        return out

    def heli_goto(self, p):
        """How their TASK_PED_GOTO_ANY_MEANS flies a helicopter pilot (FM_Mission_Controller_Peds_Body): with
        ciPED_BSFour_IgnoreMinHeight (or a plane with ciPed_BSEight_CustomHeliGotos) it is TASK_HELI_MISSION with
        a fly height of 0, the point's arrival height as the least height above the terrain, and their heli mode
        (HF_MaintainHeightAboveTerrain unless the ped's bits change it). None: their other branch, a go-to by any
        means, which lets the pilot fly at its own height."""
        c = self.script.enums
        four, eight = p["iPedBitsetFour"], p["iPedBitsetEight"]
        if not (four >> c["ciPED_BSFour_IgnoreMinHeight"] & 1):
            return None
        mode = c["HF_MaintainHeightAboveTerrain"]
        out = {"flyHeight": 0, "minHeight": None}
        if eight >> c["ciPed_BSEight_CustomHeliGotos"] & 1:
            if eight >> c["ciPed_BSEight_DisableMaintainHeightAboveTerrain"] & 1:
                mode = c["HF_NONE"]
            for bit, flag in (("ciPed_BSEight_ForceHeightMapAvoidance", "HF_ForceHeightMapAvoidance"),
                              ("ciPed_BSEight_HeliDontDoAvoidance", "HF_DontDoAvoidance"),
                              ("ciPed_BSEight_DisableHeightMapAvoidance", "HF_DisableAllHeightMapAvoidance")):
                if eight >> c[bit] & 1:
                    mode |= c[flag]
            out["flyHeight"] = p["iFlightHeight"]
            if p["iMinFlyHeightAboveTerrain"] != -1:
                out["minHeight"] = p["iMinFlyHeightAboveTerrain"]
        out["mode"] = mode
        return out

    # Their GIVE_PLAYER_STARTING_MISSION_WEAPONS (net_rank_rewards.sch): what each choice of the creator's menu gives.
    KIT = {
        "PISTOL": ("WEAPON_PISTOL",), "COMBAT_PISTOL": ("WEAPON_COMBATPISTOL",), "AP_PISTOL": ("WEAPON_APPISTOL",),
        "MICRO_SMG": ("WEAPON_MICROSMG",), "SMG": ("WEAPON_SMG",), "HEAVY_SNIPER": ("WEAPON_HEAVYSNIPER",),
        "PUMP_SHOT_GUN": ("WEAPON_PUMPSHOTGUN",), "GRENADE": ("WEAPON_GRENADE",), "STICKY_BOMB": ("WEAPON_STICKYBOMB",),
        "PETROL_CAN": ("WEAPON_PETROLCAN",), "KNIFE": ("WEAPON_KNIFE",), "BASEBALL_BAT": ("WEAPON_BAT",),
        "SPECIAL_CARBINE": ("WEAPON_SPECIALCARBINE",), "PISTOL_SILENCER": ("WEAPON_PISTOL", "COMPONENT_AT_PI_SUPP_02"),
        "PUMP_SHOTGUN_SILENCER": ("WEAPON_PUMPSHOTGUN", "COMPONENT_AT_SR_SUPP"),
        "SPECIAL_CARBINE_SILENCER": ("WEAPON_SPECIALCARBINE", "COMPONENT_AT_AR_SUPP_02"), "PARACHUTE_BLACK": ("GADGET_PARACHUTE",),
        "SNIPER_RIFLE_SILENCER": ("WEAPON_SNIPERRIFLE", "COMPONENT_AT_AR_SUPP_02"), "FLARE_GUN": ("WEAPON_FLAREGUN",),
        "ASSUALT_SHOT_GUN_SUPPRESSOR": ("WEAPON_ASSAULTSHOTGUN", "COMPONENT_AT_AR_SUPP"), "NIGHTSTICK": ("WEAPON_NIGHTSTICK",),
        "PISTOL_SUPPRESSOR_FLASHLIGHT": ("WEAPON_PISTOL", "COMPONENT_AT_PI_SUPP_02", "COMPONENT_AT_PI_FLSH"),
        "AP_PISTOL_EXTENDED": ("WEAPON_APPISTOL", "COMPONENT_APPISTOL_CLIP_02"),
    }

    def kit(self, one, two, ammo) -> list:
        """The guns a team is given: [{ weapon, parts, ammo }], or "armour". ammo: their number of it (-3 no end, 31-60
        that many rounds less 30, up to 100 so many clips, over 100 so many clips for whoever has the gun, 0 what a new
        gun comes with)."""
        out = []
        bits = (one & 0xFFFFFFFF) | (two & 0xFFFFFFFF) << 32
        names = {self.script.enums["ciSTARTING_WEAPON_" + n]: n for n in ("ARMOUR", *self.KIT)}
        for n in range(64):
            if not bits >> n & 1:
                continue
            if n not in names:
                raise SystemExit(f"starting inventory {n} is not in KIT")
            if names[n] == "ARMOUR":
                out.append("armour")
            else:
                weapon, *parts = self.KIT[names[n]]
                out.append({"weapon": weapon, "parts": parts, "ammo": ammo[n]})
        return out

    def kit_mid(self, g, ec):
        """More of them once a team gets to a rule (restart: only on a restart from a checkpoint), or False."""
        kit = self.kit(ec["iMidMissionInventory"], ec["iMidMissionInventoryTwo"], ec["iMidMissionInventoryAmmo"])
        team, rule = ec["iMidMissionInventoryGiveOnTeam"], ec["iMidMissionInventoryGiveOnTeamRule"]
        if not kit or team < 0 or rule < 0:
            return False
        return {"team": team, "rule": rule, "kit": kit, "restart": self.bit(g, "iOptionsMenuBitSetTwo", "ciMID_MISSION_INVENTORY_ON_RESTART"),
                "only": self.bit(g, "iOptionsMenuBitSetFour", "ciMID_MISSION_INVENTORY_REMOVE_WEAPONS")}

    def drop_stop(self, ec, r):
        """What a delivery does to the vehicle it comes in (their IS_MY_VEHICLE_STOPPED and what follows it), or 0 when it
        may drive on: [metres to stop in, who gets out (0 nobody, 1 everybody, 2 everybody but at the last one), ms it is
        held after (-1: for good)]."""
        if self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_DONT_STOP_ON_DELIVERY", r) or self.on_rule(ec, "iDropOffBitSet", r):
            return 0
        dist = ec["fDropOffStopDistance"][r]
        out = 0 if self.rule_bit(ec, "iRuleBitsetTwo", "ciBS_RULE2_STAY_IN_ON_DELIVERY", r) else \
            2 if self.rule_bit(ec, "iRuleBitsetTwo", "ciBS_RULE2_ONLY_STAY_IN_ON_LAST_DELIVERY", r) else 1
        return [min(dist, 20.0) if dist > 0 else 10.5, out, 0 if out else ec["iDropOffStopTimer"][r]]

    def vehicle(self, v, extra, teams) -> dict:
        out = {"model": v["mn"], "type": self.vehicle_type(v["mn"]), "pos": v["vPos"], "heading": v["fHead"],
               "colour": v["iColour"], "restartPos": [v["vRestartPos"][c] for c in range(2)],
               "restartHeading": [v["fRestartHeading"][c] for c in range(2)],
               "chain": self.chain(v["iPriority"], v["iRule"], extra, teams), **self.spawn(v)}
        # Their SET_UP_FMMC_VEH_RC: entity health iHealth percent of 1000 (GET_FMMC_VEHICLE_MAX_HEALTH), tyres that
        # don't burst by a bit.
        out["health"] = max(1, v["iHealth"]) * 10
        if v["iVehBitsetSeven"] >> self.script.enums["ciFMMC_VEHICLE7_BULLETPROOF_TYRES"] & 1:
            out["proofTyres"] = True
        # A car placed inside a container object (their iAttachParent on CREATION_TYPE_OBJECTS: the Station's
        # Casco), locked in it until the container is opened (FMMC_ATTACH_VEHICLE_TO_OBJECT).
        if v["iAttachParentType"] == self.script.enums["CREATION_TYPE_OBJECTS"] and v["iAttachParent"] >= 0:
            out["inObject"] = v["iAttachParent"]
        else:
            out["lift"] = self.heights[str(v["mn"])]            # (its place is the ground's: tools/heist/heights.py)
        if self.bit(v, "iVehBitsetTwo", "ciFMMC_VEHICLE2_DYNAMIC_APARTMENT_SPAWN_OVERRIDE"):
            out["atHome"] = True                                # outside the leader's apartment (data/starts.json)
        # Where each team sits in it (CHECK_SEATING_PREFERENCES): the driver's, the front seats or the back ones.
        prefs = [v["iTeamSeatPreference"][n] for n in range(teams)]
        if any(prefs):
            out["seats"] = [{1: "driver", 2: "front", 3: "rear", 4: "rear", 5: "front"}.get(p, False) for p in prefs]
        # Their GET_VEHICLE_GOTO_TEAMS: whose players all have to be aboard before getting in it counts, or "rule" when
        # the rule says (the team's vehWait). Left out: the first one in is enough.
        if v["iVehBitSet"] >> self.script.enums["ciFMMC_VEHICLE_OVERRIDEWRULESETTING_GOTO"] & 1:
            out["wait"] = "rule"
        else:
            waits = [self.wait_teams(v["iVehBitSet"], "ciFMMC_VEHICLE_", t, teams) for t in range(teams)]
            if any(waits):
                out["wait"] = waits
                out["waitAny"] = bool(v["iVehBitsetTwo"] >> self.script.enums["ciFMMC_VEHICLE2_IGNORE_CHECK_FOR_ON_VEH_RULE"] & 1)
                # (a full vehicle counts without the rest of the crew, unless this)
                out["waitFull"] = bool(v["iVehBitsetTwo"] >> self.script.enums["ciFMMC_VEHICLE2_DISABLE_TEAMINVEH_PASS_ON_FULL_VEH"] & 1)
        # (locked once delivered and needed no more: their SHOULD_LOCK_VEHICLE_ON_DELIVERY)
        if self.bit(v, "iVehBitsetTwo", "ciFMMC_VEHICLE2_LOCK_ON_RULE") or not self.bit(v, "iVehBitSet", "ciFMMC_VEHICLE_DONTCLEANUPONDELIVER"):
            out["lockDelivered"] = True
        out["blip"] = self.vehicle_blip(v, teams)
        # a health bar on the rules that show them (ciBS_RULE_ENABLE_HEALTH_BAR), out of these: engine, tank, body
        if self.bit(v, "iVehBitsetTwo", "ciFMMC_VEHICLE2_TRACKIFY_TARGET"):
            out["trackify"] = True                            # found on the phone (client/trackify.lua)
        if self.bit(v, "iVehBitsetTwo", "ciFMMC_VEHICLE2_ENABLE_HEALTH_BAR"):
            out["healthBar"] = [v[f] if v[f] > 0 else 1000.0 for f in ("fEngineHealth", "fPetrolHealth", "fBodyHealth")]
        look = self.vehicle_look(v, teams)
        if look:
            out["look"] = look
        self.not_after(out, v, "iVehBitsetThree", "ciFMMC_VEHICLE3_DontSpawnOnCheckpoint_")
        if v["iCustomVehName"] > -1 and self.vehicle_names[v["iCustomVehName"]]:
            out["name"] = self.vehicle_names[v["iCustomVehName"]]
        self.respawns(v, "iVehicleRespawnLives", out, self.bit(v, "iVehBitsetTwo", "ciFMMC_VEHICLE2_FirstSpawnNotNearEntity"))
        self.cleanup(out, self.bit(v, "iVehBitsetTwo", "ciFMMC_VEHICLE2_CleanupAtMidpoint"), self.bit(v, "iVehBitSet", "ciFMMC_VEHICLE_IgnoreVisCheckCleanup"))
        return out

    def not_after(self, out, x, field, prefix):
        """notAfter: the checkpoints (1, 2) a retry from which leaves this one out (WILL_CHECKPOINTS_STOP_THIS_SPAWN)."""
        off = [n + 1 for n in range(2) if self.bit(x, field, prefix + str(n))]
        if off:
            out["notAfter"] = off

    # What a vehicle carries in the back: their GET_VEHICLE_CRATE_MODEL_RC, _CRATE_BONE, GET_CRATE_OFFSET_FOR_VEHICLE and
    # _ROTATION_, for the pairs the heists use: bit -> (model, {vehicle: (bone, offset, rotation about each axis)}).
    CARGO = {
        "VEHICLE_EXTRA_METAL_CRATE": ("prop_mb_crate_01a_set", {"barracks3": ("chassis_dummy", (0, -0.09, 1.5059), (0, 0, 0))}),
        "VEHICLE2_EXTRA_MINI_SERVER": ("hei_prop_mini_sever_02", {"gburrito2": ("Prop_MB_crate_01A", (0, 1.1, -0.39), (0, 0, 0))}),
        "VEHICLE2_EXTRA_MINI_SERVER_2": ("hei_prop_mini_sever_03", {"gburrito2": ("Prop_MB_crate_01A", (0, 1.1, -0.39), (0, 0, 0))}),
        "VEHICLE2_EXTRA_DRUGS": ("hei_prop_heist_tub_truck", {"mule3": ("chassis_dummy", (0, 0.1, 0), (0, 0, 0))}),
        "VEHICLE2_EXTRA_AMMO_CRATES_2_SIDE_BY_SIDE": ("hei_prop_hei_ammo_pile_02", {"granger": ("Prop_Box_Ammo03A_2", (0, 0, -0.257), (0, 0, 90))}),
        "VEHICLE2_EXTRA_WEED_PALLET": ("hei_prop_heist_weed_pallet_02", {"benson": ("exhaust", (0.4, -3, 0.65), (0, 0, 0))}),
        "VEHICLE2_EXTRA_STATUE_BOX": ("hei_prop_drug_statue_stack", {"gburrito": ("Prop_Box_Ammo03A", (0, -2.5, -0.14), (0, 0, 180))}),
        "VEHICLE2_EXTRA_TRANSPONDER": ("hei_prop_heist_transponder", {"boxville4": ("chassis_dummy", (0.28, -3.36, 1.52), (90, 0, 180))}),
        "VEHICLE2_EXTRA_EMP": ("hei_prop_heist_emp", {"insurgent2": ("chassis_dummy", (0, -2.138671, 0.562988), (0, 0, 0))}),
    }
    CARGO_LOOSE = {"benson", "gburrito", "gburrito2"}              # SHOULD_CRATE_COLLISION_BE_ENABLED: not in these
    # GET_VEHICLE_CRATE_DOORS_COUNT: the doors that stay locked on what is inside (LOCK_VEHICLE_DOORS_FOR_CRATES)
    CARGO_DOORS = {"granger": [5], "benson": [5], "gburrito": [2, 3], "gburrito2": [2, 3], "mule3": [2, 3]}

    def cargo(self, v):
        for name, (model, on) in self.CARGO.items():
            if not self.bit(v, "iVehBitSet" if name.startswith("VEHICLE_") else "iVehBitsetTwo", "ciFMMC_" + name):
                continue
            veh = next((k for k in on if fmmc.signed_hash(k) == v["mn"]), None)
            if not veh:
                raise SystemExit(f"{name} in a vehicle of model {v['mn']}: add it to CARGO")
            bone, offset, rot = on[veh]
            out = {"model": fmmc.signed_hash(model), "bone": bone, "offset": list(offset), "rot": list(rot), "solid": veh not in self.CARGO_LOOSE}
            if "SERVER" in name:
                if name.endswith("SERVER"):
                    out["broken"] = fmmc.signed_hash("hei_prop_mini_sever_broken")       # (what is left of it in a wreck)
            else:
                out["doors"] = self.CARGO_DOORS.get(veh, [])
            if name.endswith("_EMP"):
                out["emp"] = True
            return out
        return None

    def vehicle_look(self, v, teams) -> dict:
        """The rest of their SET_UP_FMMC_VEH_RC, what is at its usual value left out: colour ([first, second], or comb: a
        combination of the model's own; neither: a random one), livery, extras (a bitset, extra 1 the lowest bit), plain (the
        mark of a truck without its company's sign), open (doors open from the start), firm (doors that can't come off),
        lights, siren (light, sound), locked and unlock (the rule its teams must reach), shut (the teams it is locked for),
        stolen, frail (it blows up easily), engine, tank, body, noMisfire, strong, glass (windows it hasn't), boot (open while
        it is what a team delivers into), search (its searchlight at night), resist, cargo."""
        bit, out = self.bit, {}
        if v["iColour"] != -1:
            out["colour"] = [v["iColour"], v["iColour2"] if v["iColour2"] != -1 else v["iColour"]]
        elif v["iColourCombination"] > -1:
            out["comb"] = v["iColourCombination"]
        if v["iLivery"] != -1:
            out["livery"] = v["iLivery"]
        if bit(v, "iVehBitsetTwo", "ciFMMC_VEHICLE2_USE_CUSTOM_EXTRAS"):
            out["extras"] = v["iVehicleExtrasBitset"]
        if bit(v, "iVehBitSet", "ciFMMC_VEHICLE_EXTRA1"):
            out["plain"] = True
        doors = [n for n in range(6) if v["iVehBitSet"] >> n & 1]
        if doors:
            out["open"] = doors
        firm = [n for n in range(6) if v["iUnbreakableDoorBitset"] >> n & 1]
        if firm:
            out["firm"] = firm
        flags = {"lights": "VEHICLE_HEADLIGHTS_ON", "sirenLight": "VEHICLE_SIREN_LIGHT", "sirenSound": "VEHICLE_SIREN_SOUND",
                 "locked": "VEHICLE_DOORS_LOCKED", "stolen": "VEHICLE_STOLEN", "frail": "VEHICLE_EASYEXPLODER", "boot": "VEHICLE_ChangeBootWhenDropOff",
                 "noMisfire": "VEHICLE3_PreventEngineFromMisfiring", "search": "VEHICLE3_UseSearchLightInDark", "resist": "VEHICLE3_RESIST_EXPLOSIONS"}
        for key, name in flags.items():
            if bit(v, "iVehBitsetThree" if name.startswith("VEHICLE3") else "iVehBitSet", "ciFMMC_" + name):
                out[key] = True
        shut = [t for t in range(teams) if bit(v, "iVehBitsetTwo", f"ciFMMC_VEHICLE2_RESTRICTED_TEAM{t + 1}")]
        if shut and not out.get("locked"):
            out["shut"] = shut
        if out.get("locked") or shut:
            whose = [t for t in (v["iAssociatedTeam"], v["iSecondAssociatedTeam"]) if t >= 0]
            if v["iDoorUnlockRule"] != -1 and whose:
                out["unlock"] = {"rule": v["iDoorUnlockRule"], "teams": whose}
        for key, field in (("engine", "fEngineHealth"), ("tank", "fPetrolHealth"), ("body", "fBodyHealth")):
            if v[field] not in (1000.0, 1001.0):
                out[key] = v[field]
        if v["iHealth"] > 4999:
            out["strong"] = True
        glass = [n for n, name in enumerate(("FRONT_LEFT", "FRONT_RIGHT", "REAR_LEFT", "REAR_RIGHT")) if bit(v, "iVehBitsetThree", "ciFMMC_VEHICLE3_WINDOW_" + name)]
        if glass:
            out["glass"] = glass
        cargo = self.cargo(v)
        if cargo:
            out["cargo"] = cargo
        return out

    def wait_teams(self, bits, prefix, team, teams) -> int:
        """Their "wait for" choice of a vehicle or a rule, as a bitset of teams (0: one player is enough)."""
        c = self.script.enums

        def on(name):
            return bits >> c[prefix + name] & 1

        if on("ALL_TEAM_GOTO"):
            return 1 << team
        if on("ALL_FRIENDLY_GOTO") or on("EVERYONE_GOTO"):         # (a heist's teams all like each other)
            return (1 << teams) - 1
        if on("CUSTOMTEAMS_GOTO"):
            return sum(1 << t for t in range(teams) if bits >> (c[prefix + "CUSTOMTEAMS_GOTO_T0"] + t) & 1)
        return 0

    def linked_doors(self, ec, n) -> list:
        """The doors a rule's minigame opens (their hack doors: iLinkedDoor, iLinkedDoor2), shut and locked until then:
        {rule, id, model, burnt (what a thermal charge leaves of it), pos, free (it is only unlocked, not swung open)}."""
        out = []
        for r in range(n):
            for field, free in (("iLinkedDoor", "iLinkedDoorSwingFree1"), ("iLinkedDoor2", "iLinkedDoorSwingFree2")):
                door = ec[field][r]
                if door == -1 or field == "iLinkedDoor2" and ec["iLinkedDoor"][r] in (-1, door):
                    continue
                model, burnt = (self.script.call("GET_FMMC_DOOR_MODEL", door, x) for x in (0, 1))
                at = self.script.call("GET_FMMC_DOOR_COORDS", door)
                out.append({"rule": r, "id": door, "model": model, "burnt": burnt if burnt != model else False,
                            "pos": [at[k] for k in "xyz"], "free": bool(ec[free] >> r & 1)})
        return out

    # Which minigame an object's MINIGAME rule is: the first of these bits set in iLegacyMiniGameBitSet, in the
    # order their controller tests them (FM_Mission_Controller_Objects.sch, "= FMMC_OBJECTIVE_LOGIC_MINIGAME").
    MINIGAMES = ["OPEN_SAFE", "HACK_COMPUTER", "BLOW_DOOR", "HACK_COMPUTER2", "SYNC_UNLOCK", "HUMANE_LABS_SYNC", "CASH_GRAB",
                 "OPEN_CASE", "DRILLING", "VAULT_DRILLING", "OPEN_CONTAINER"]

    def minigame(self, bits: int):
        for name in self.MINIGAMES:
            if bits >> self.script.enums["cibsLEGACY_FMMC_MINI_GAME_TYPE_" + name] & 1:
                return name
        return None

    def object(self, o, extra, teams) -> dict:
        out = {"model": o["mn"], "pos": o["vPos"], "heading": o["fHead"],
               "chain": self.chain(o["iPriority"], o["iRule"], extra, teams), **self.spawn(o)}
        if any(o["vRot"]):                        # theirs: SET_ENTITY_ROTATION(vRot) unless it is zero, else the heading
            out["rot"] = o["vRot"]
        if o["iObjectAttachmentPed"] > -1:        # carried by this ped until it dies (ATTACH_PORTABLE_PICKUP_TO_PED)
            out["heldBy"] = o["iObjectAttachmentPed"]
        game = self.minigame(o["iLegacyMiniGameBitSet"])
        if game:
            out["minigame"] = game
            # (which of the two readers is the left one: bit 21 in the mission's file. The source calls that bit
            # OPEN_CONTAINER and has RIGHT_LEFT_POSITIONING at 22: a kind put in between after 2015)
            if game == "HUMANE_LABS_SYNC" and o["iLegacyMiniGameBitSet"] >> 21 & 1:
                out["left"] = True
            if game in ("CASH_GRAB", "HACK_COMPUTER"):
                out["grabDifficulty" if game == "CASH_GRAB" else "hackDifficulty"] = next((d.lower() for d in ("EASY", "HARD")
                                              if self.bit(o, "iLegacyMiniGameBitSet", "cibsLEGACY_FMMC_MINI_GAME_DIFF_" + d)), "medium")
            if self.bit(o, "iLegacyMiniGameBitSet", "cibsLEGACY_FMMC_MINI_GAME_USE_THERMAL_CHARGE"):
                out["thermal"] = True
        # Their hack container (PROP_CONTAINER_LD with a minigame: PROCESS_BLOW_OPEN_DOOR shoots its lock off, the
        # Station's Casco is inside): its doors and lock are made beside it (CREATE_AND_ATTACH_CRATE_DOORS).
        if game and o["mn"] == fmmc.signed_hash("prop_container_ld"):
            out["container"] = True
        # A box to break open (iFragableCrate), and the three things that fall out of it (CLIENT_MANAGE_FRAG_CRATE_PICKUPS).
        if o["mn"] in [fmmc.signed_hash(n) for n in ("prop_box_wood02a_pu", "prop_box_wood02a_mws", "prop_box_wood02a",
                                                     "prop_container_ld_pu", "sr_prop_sr_boxwood_01")] and o["iCrateContents"]:
            e = self.script.enums
            if o["iCrateContents"] != e["ciCRATE_CONTENTS_WEAPON"] or o["iCrateValue"] not in (e["PICKUP_ARMOUR_STANDARD"], e["PICKUP_HEALTH_STANDARD"]):
                raise SystemExit(f"a crate with something that isn't built in it: {o['iCrateContents']}, {o['iCrateValue']}")
            out["crate"] = {"pickup": o["iCrateValue"], "amount": 500}
        out.update(self.goto_range(o["iGotoRange"], o["iObjectBitSet"], "cibsOBJ_IgnoreProximityPrimaryRule"))
        out["blip"] = self.object_blip(o, teams)
        self.not_after(out, o, "iObjectBitSet", "cibsOBJ_DontSpawnOnCheckpoint_")
        self.cleanup(out, self.bit(o, "iObjectBitSet", "cibsOBJ_CleanupAtMidpoint"), self.bit(o, "iObjectBitSet", "cibsOBJ_IgnoreVisCheckCleanup"))
        # What it can take (their SET_UP_FMMC_OBJ_RC, client/objects.lua): a panel to blow open only marks the place, unseen
        # and nothing to bump into, unless the mission shows it; most others can't be harmed; the rest have 100 a point.
        blow = game == "BLOW_DOOR"
        if blow and not out.get("container"):
            out["ghost"] = "seen" if self.bit(o, "iLegacyMiniGameBitSet", "cibsLEGACY_FMMC_MINI_GAME_TYPE_BLOW_VISIBLE") else "unseen"
        health = o["iObjectHealth"]
        camera = o["mn"] in [fmmc.signed_hash(n) for n in ("prop_cctv_cam_06a", "prop_cctv_cam_07a", "hei_prop_bank_cctv_01", "hei_prop_bank_cctv_02", "prop_cctv_cam_05a")]
        if blow or health == 5 and not camera or self.bit(o, "iObjectBitSet", "cibsOBJ_Unfraggable"):
            out["proof"] = True
        elif health != 0 and not camera:                        # (a camera is made to break by client/tasks.lua)
            out["health"] = 1 if health < 0 else health * 100
        if o["iCustomObjName"] > -1 and self.object_names[o["iCustomObjName"]]:
            out["name"] = self.object_names[o["iCustomObjName"]]
        if any(o["vInteriorCoords"]):                           # the interior it belongs to
            out["room"] = [*o["vInteriorCoords"], o["iInteriorTypeHash"]]
        return out

    def goto_range(self, rng, bits, base) -> dict:
        """A GO_TO on a ped or object (FM_Mission_Controller_Peds.sch / _Objects.sch): done with a player within its
        iGotoRange, unless proximity is switched off for that one of its objectives (the bit base + its multirule
        number, GET_ENTITY_MULTIRULE_NUMBER: 0 its own, 1.. its extra objectives). An object with no range is done
        once picked up; a ped with none never by a player coming near."""
        c = self.script.enums
        off = [n for n in range(c["MAX_NUM_EXTRA_OBJECTIVE_PER_ENTITY"] + 1) if bits >> (c[base] + n) & 1]
        return {"gotoRange": rng, "noProximity": off}

    def location(self, loc, extra, teams) -> dict:
        # Their GET_LOCATION_VECTOR: the place is vLoc[0] for every team (the other slots are unused in these files).
        # jump: per team, the rule getting there takes it to (iJumpToObjectivePass; 0: just the next).
        # area: an angled area in place of the sphere (their IS_PED_IN_LOCATION). second: one player at least has to be
        # this near for a whole-team place to count. stop: whoever arrives in a vehicle is brought to a halt first
        # (ciLoc_BS_StopVehicle), within so many metres and held for so many ms (IS_MY_VEHICLE_STOPPED).
        out = {}
        if any(loc["vLoc1"]) and any(loc["vLoc2"]):
            out["area"] = [loc["vLoc1"], loc["vLoc2"], loc["fWidth"]]
        if loc["fSecondaryRadius"] > 0:
            out["second"] = loc["fSecondaryRadius"]
        if self.bit(loc, "iLocBS", "ciLoc_BS_StopVehicle"):
            dist = loc["fStoppingDist"]
            out["stop"] = [min(dist, 20.0) if dist > 0 else 10.5, max(loc["iStopTimer"], 0)]
        return {**out, "pos": loc["vLoc"][0], "radius": loc["fRadius"][0], "bits": loc["iLocBS"],
                "jump": [loc["iJumpToObjectivePass"][t] for t in range(teams)],
                "chain": self.chain(loc["iPriority"], loc["iRule"], extra, teams), "look": self.location_look(loc, teams)}

    def player_rule(self, r, teams) -> dict:
        # iPlayerRuleLimit: for a cutscene rule, which cutscene (a scripted one below FMMC_GET_MAX_SCRIPTED_CUTSCENES)
        return {"chain": self.chain(r["iPriority"], r["iRule"], None, teams),
                "limit": [r["iPlayerRuleLimit"][t] for t in range(teams)]}

    def door(self, d) -> dict:
        """A door they set (UPDATE_DOOR_STATE): how it starts, and how it is once its team has reached its rule. A change given
        for the first rule never happens (ALLOW_DOOR_TO_UPDATE wants one above 0): no `team` then. `kind`: the doors they
        move by hand, being plain objects (the Fleeca vault's, the carrier's)."""
        c = self.script.enums
        first, then = d["sDoorConfigs"][0], d["sDoorConfigs"][1]
        out = {"model": d["mnDoorModel"], "pos": d["vPos"], "free": bool(d["bSwingFree"]), "ratio": first["fOpenRatio"]}
        if d["iUpdateTeam"] >= 0 and d["iUpdateRule"] > 0:
            out |= {"team": d["iUpdateTeam"], "rule": d["iUpdateRule"], "freeUpdated": bool(d["bSwingFreeUpdate"]),
                    "ratioUpdated": then["fOpenRatio"]}
            if d["iTime"]:
                out["delay"] = d["iTime"]
            if d["bUpdateOnMidpoint"]:
                out["mid"] = True
        for key, field in (("rate", "fAutomaticRate"), ("reach", "fAutomaticDistance")):
            if first[field] or then[field]:
                out[key] = [first[field], then[field]]
        model = d["mnDoorModel"]
        if model == self.script.call("GET_FMMC_DOOR_MODEL", c["ciFMMC_DOOR_FLECCA_CHUMASH1"]):
            out["kind"] = "vault"
        elif model in (fmmc.signed_hash("hei_prop_heist_carrierdoorl"), fmmc.signed_hash("hei_prop_heist_carrierdoorr")):
            # (IS_SPECIAL_CASE_EMP_DOOR: the one below deck by the hangar opens for whoever is about there)
            out["kind"] = "deck" if math.dist(d["vPos"], (3086.7395, -4704.5254, 10.8015)) < 0.1 else "carrier"
        elif model == fmmc.signed_hash("prop_gate_prison_01"):
            out["kind"] = "slides"
        return out

    # ---- what is placed about a mission ------------------------------------------------------------------------------

    def when(self, x, first, second, third, fourth):
        """The rules that bring a prop (or set it off): [team, rule, mode] each, any of them enough; none: from the start."""
        if not x[first] or x["iAssociatedObjective"] < 0 or x["iAssociatedTeam"] < 0:
            return []
        out = [[x["iAssociatedTeam"], x["iAssociatedObjective"], x[first]]]
        for n, field in (("Second", second), ("Third", third), ("Fourth", fourth)):
            if x[field] and x[f"i{n}AssociatedTeam"] > -1 and x[f"i{n}AssociatedObjective"] > -1:
                out.append([x[f"i{n}AssociatedTeam"], x[f"i{n}AssociatedObjective"], x[field]])
        return out

    def placed(self, p, bits, prefix) -> dict:
        """What every placed prop has: where it is, the rules that bring it and take it away (SHOULD_PROP_SPAWN_NOW,
        SHOULD_CLEANUP_PROP)."""
        out = {"model": p["mn"], "pos": p["vPos"], "heading": p["fHead"]}
        if any(p["vRot"]):
            out["rot"] = p["vRot"]
        when = self.when(p, "iAssociatedSpawn", "iSecondAssociatedSpawn", "iThirdAssociatedSpawn", "iFourthAssociatedSpawn")
        if when:
            out["when"] = when
        if p["iCleanupTeam"] > -1 and p["iCleanupObjective"] > -1:
            out["gone"] = {"team": p["iCleanupTeam"], "rule": p["iCleanupObjective"]}
            if self.bit(p, bits, prefix + "CleanupAtMidpoint"):
                out["gone"]["mid"] = True
            if p["iCleanupRange"] > 0:
                out["gone"]["range"] = p["iCleanupRange"]
        return out

    ALARM_SETS = {15: "DLC_HEISTS_GENERIC_SOUNDS", 16: "DLC_PRISON_BREAK_HEIST_SOUNDS", 17: "DLC_PRISON_BREAK_HEIST_SOUNDS"}

    def prop(self, p):
        """A placed prop, each game's own (SET_UP_FMMC_PROP_RC). False: one of the old consoles' only."""
        if self.bit(p, "iPropBitset", "ciFMMC_PROP_LGSpawnOnly"):
            return False
        c, mn = self.script.enums, p["mn"]
        out = self.placed(p, "iPropBitset", "ciFMMC_PROP_")
        lod = self.script.call("GET_PROP_LOD_OVERRIDE_DISTANCE", mn)
        lod = lod if lod != -1 else p["iLODDistance"]
        if lod > 0:
            out["lod"] = lod
        if self.script.call("IS_PROP_WATER_TYPE", mn) or mn == fmmc.signed_hash("prop_flare_01"):
            out["loose"] = True                             # (not frozen where it is put)
        if mn == fmmc.signed_hash("prop_ld_alarm_01") or self.bit(p, "iPropBitset", "ciFMMC_PROP_SetInvisible"):
            out["unseen"] = True
        start = self.when(p, "iAssociatedActionStart", "iSecondActionStart", "iThirdActionStart", "iFourthActionStart")
        if mn == fmmc.signed_hash("prop_ld_alarm_01"):
            n = p["iAlarmSound"]
            out["alarm"] = {"sound": self.script.call("GET_FMMC_ALARM_SOUND_FROM_SELECTION", n),
                            "set": self.ALARM_SETS.get(n, "ALARMS_SOUNDSET"),
                            "bank": self.script.call("GET_FMMC_ALARM_BANK_FROM_SELECTION", n) or False,
                            "once": n in (c["ciALARM_SOUND_GATE_OPEN"], c["ciALARM_SOUND_GATE_CLOSE"]),
                            "delay": p["iAlarmDelay"], "when": start}
            # (iAlarmTeam came after 2015: no heist file has it, and every team hears them)
        if mn == fmmc.signed_hash("prop_flare_01"):
            out["flare"] = {"rule": p["iAssociatedObjective"], "underwater": p["iFlareVFX"] == c["ciFLARE_VFX_UNDERWATER"]}
        return out

    def loose_prop(self, p):
        """One of the props that can be knocked about: shared by the crew, so the server makes it (server/scenery.lua)."""
        out = self.placed(p, "iDynopropBitset", "ciFMMC_DYNOPROP_")
        if self.script.call("SHOULD_THIS_MODEL_BE_FROZEN", p["mn"]):
            out["frozen"] = True
        return out

    REGENERATES = {0: 10000, 1: 20000, 2: 30000, 3: 40000, 4: 50000, 5: 60000, 6: 9600000}

    def pickup(self, w, respawn):
        """A pickup to walk into (HAS_PLAYER_CREATED_MISSION_PICKUPS), with its map blip."""
        if not self.pickup_types:
            types = {self.script.enums.get(n): n for (n,) in self.constants("PICKUP_")}
            self.pickup_types.update({k: n for k, n in types.items() if isinstance(k, int)})

        def weapon(pt):
            name = self.pickup_types.get(pt, "").replace("PICKUP_", "", 1).replace("DLC_", "")
            return fmmc.signed_hash(name.lower()) if name.startswith("WEAPON_") else 0
        self.script.natives["CONVERT_OLD_PICKUP_TYPE_TO_NEW"] = lambda sc, v, c: v[0]
        self.script.natives["GET_WEAPON_TYPE_FROM_PICKUP_TYPE"] = lambda sc, v, c: weapon(v[0])
        health, armour = (self.script.enums[n] for n in ("PICKUP_HEALTH_STANDARD", "PICKUP_ARMOUR_STANDARD"))
        moved, turned = (self.bit(w, "iPlacedBitset", "ciFMMC_WEP_" + n) for n in ("Position_Override", "Rotation_Override"))
        out = {"type": w["pt"], "pos": w["vPos"], "clips": 0 if w["pt"] in (health, armour) or not weapon(w["pt"]) else w["iClips"],
               "weapon": weapon(w["pt"]), "wait": self.REGENERATES.get(respawn, 30000),
               "sprite": self.script.call("GET_CORRECT_BLIP_SPRITE_FMMC", w["pt"])}
        if w["pt"] in (health, armour):
            out["ammo"] = 500
            out["colour"] = 2 if w["pt"] == health else 3
        if moved or turned:
            out["exact"] = w["vRot"]
        if turned:
            out["still"] = True
        if self.bit(w, "iPlacedBitset", "ciFMMC_WEP_Grounded"):
            out["grounded"] = True
        if self.bit(w, "iPlacedBitset", "ciFMMC_WEP_Can_Pickup_in_vehicle"):
            out["inVehicle"] = True
        if parts := [c for c in (w["wctComponents"][i] for i in range(self.script.enums["FMMC_MAX_WEAPON_COMPONENTS"])) if c not in (0, -1)]:
            out["parts"] = parts
        if self.bit(w, "iPlacedBitset", "ciFMMC_WEP_Hide_Blip"):
            del out["sprite"]
        if w["iAssociatedObjective"] != -1 and w["iAssociatedSpawn"] and w["iAssociatedTeam"] > -1:
            out["when"] = [[w["iAssociatedTeam"], w["iAssociatedObjective"], w["iAssociatedSpawn"]]]
        if w["iCleanupObjective"] != -1 and w["iCleanupTeam"] != -1:
            out["gone"] = {"team": w["iCleanupTeam"], "rule": w["iCleanupObjective"]}
        return out

    ZONES = {0: "all", 1: "peds", 2: "vehicles", 5: "cover", 6: "rockets", 7: "gps", 8: "respawn", 9: "water"}

    def zone(self, z, teams, roads):
        """One of their placed zones (Zones.sch), or False for a kind that does nothing here (personal vehicles, players)."""
        kind = self.ZONES.get(z["iType"])
        if not kind:
            return False
        (ax, ay, az), (bx, by, bz) = z["vPos"][0], z["vPos"][1]
        out = {"kind": kind, "min": [min(ax, bx), min(ay, by), min(az, bz)], "max": [max(ax, bx), max(ay, by), max(az, bz)],
               "from": [z["iZoneStartPriority"][t] for t in range(teams)], "to": [z["iZoneEndPriority"][t] for t in range(teams)]}
        for key, name in (("keep", "DONT_CLEAR_AREA"), ("mid", "ACTIVATE_ON_MIDPOINT"), ("everyone", "APPLY_TO_ALL_TEAMS")):
            if self.bit(z, "iZoneBS", "ciFMMC_ZONEBS_" + name):
                out[key] = True
        if z["iZoneDelay"] > 0:
            out["delay"] = z["iZoneDelay"]
        if kind in ("all", "vehicles") and roads:
            out["roads"] = True
        if kind == "water":
            out["waves"], out["ocean"] = z["fZoneValue"], z["fZoneValue2"]
        return out

    # (their SET_VEHICLE_GENERATORS_AND_ROADS_INACTIVE_FOR_ZONE leaves these two missions' roads open)
    ROADS_OPEN = ("Pacific Standard - Bikes", "Prison Break - Plane")

    def scenery(self, g, e, teams, name) -> dict:
        c = self.script.enums
        big = [fmmc.signed_hash(n) for n in ("prop_gate_airport_01", "prop_gate_military_01", "prop_dock_bouy_1", "prop_dock_bouy_2")]
        zones = [self.zone(e["sPlacedZones"][i], teams, name not in self.ROADS_OPEN) for i in range(e["iNumberOfZones"])]
        out = {"props": [self.prop(e["sPlacedProp"][i]) for i in range(e["iNumberOfProps"])],
               "loose": [self.loose_prop(e["sPlacedDynoProp"][i]) for i in range(e["iNumberOfDynoProps"])],
               "pickups": [self.pickup(e["sPlacedWeapon"][i], e["iWeaponRespawnTime"]) for i in range(e["iNumberOfWeapons"])],
               "hidden": [{"model": w["mn"], "pos": w["vPos"], "radius": 8.0 if w["mn"] in big else 0.1}
                          for w in (e["sWorldProps"][i] for i in range(e["iNumberOfWorldProps"])) if w["mn"] and self.bit(w, "iBitset", "ciFMMC_WorldPropHidden")],
               "zones": [z for z in zones if z]}
        out["props"] = [p for p in out["props"] if p]
        cover = [e["sPlacedCoverPoints"][i] for i in range(e["iNumberOfCoverPoints"])]
        out["cover"] = [{"pos": p["vPos"], "heading": p["fDirection"], "usage": p["iCoverUsage"], "height": p["iCoverHeight"], "arc": p["iCoverArc"]}
                        for p in cover]
        if any(z["kind"] == "rockets" for z in out["zones"]):
            out["rockets"] = [e["vFMMCZoneRocketPositions"][i] for i in range(e["iNumberOfRocketPositions"])]
        out["map"] = {k: True for k, field, bit in (("carrier", "iIPLOptions", "IPL_CARRIER"), ("yacht", "iIPLOptions", "IPL_YACHT_CHUMASH"),
                                                    ("gatesOpen", "iIPLOptions", "IPL_FORT_ZANCUDO_GATES"), ("farmhouse", "iInteriorBS", "INTERIOR_FARMHOUSE"))
                      if self.bit(g, field, bit)}
        return out

    def end_mocap(self, g):
        """Their end cutscene: the one the mission names by number (iEndCutscene; the numbers and the names are their
        GET_MOCAP names), else the mocap of a last rule whose name ends in _EXT (their exit scenes). With the mission's own
        entities it takes under their cutscene handles (type 0 ped, 1 vehicle, 2 object) and the area cleared for it.
        None for a mission that ends without one."""
        name, scene = None, g["sEndMocapSceneData"]
        if g["iEndCutscene"] > 0:
            name = self.end_scenes()[g["iEndCutscene"]]
        else:
            for i in range(self.script.enums["MAX_MOCAP_CUTSCENES"]):
                n = g["sMocapCutsceneData"][i]["tlName"] or ""
                if n.upper().endswith("_EXT"):
                    name, scene = n, g["sMocapCutsceneData"][i]
                    break
        if not name:
            return None
        entities = []
        for i in range(self.script.enums["FMMC_MAX_CUTSCENE_ENTITIES"]):
            c = scene["sCutsceneEntities"][i]
            if c["tlCutsceneHandle"] and c["iType"] in (0, 1, 2) and c["iIndex"] >= 0:
                entities.append({"handle": c["tlCutsceneHandle"], "type": c["iType"], "index": c["iIndex"]})
        out = {"name": name, "entities": entities}
        if scene["fClearRadius"] > 0:
            out["clear"] = {"pos": scene["vClearCoords"], "radius": scene["fClearRadius"]}
            if any(scene["vReplacementArea"]):
                out["clear"]["to"] = scene["vReplacementArea"]          # (the mission's own vehicles in it are moved there)
        return out

    def end_scenes(self) -> dict:
        """Their iEndCutscene numbers as mocap names (ciMISSION_CUTSCENE_HUM_ARM_EXT is MPH_HUM_ARM_EXT, and so on)."""
        prefix, out = "ciMISSION_CUTSCENE_", {}
        for value, name in self.names(prefix).items():
            k = name[len(prefix):]
            if k[:4] in ("TUT_", "PRI_", "HUM_", "NAR_", "PAC_"):
                out[value] = "MPH_" + k
        return out

    def sky(self, g):
        """Their PROCESS_MISSION_TIME_OF_DAY_EVERY_FRAME: the clock held at a time of its own or at one of four named
        ones (iTimeOfDay; "off" leaves the session's), or let run from it (ciPROGRESS_TIME_OF_DAY); and the weather
        (SET_WEATHER_FOR_FMMC_MISSION; 0 leaves the session's)."""
        named = {self.script.enums["TIME_MORNING"]: [6, 0], self.script.enums["TIME_NOON"]: [12, 0],
                 self.script.enums["TIME_NIGHT"]: [21, 0], self.script.enums["TIME_MIDNIGHT"]: [0, 0]}
        types = {"SUNNY": "EXTRASUNNY", "RAINING": "RAIN", "SNOW": "SNOW", "SMOG": "SMOG", "CLEAR": "CLEAR", "CLOUDS": "CLOUDS",
                 "OVERCAST": "OVERCAST", "THUNDER": "THUNDER", "FOGGY": "FOGGY", "RAIN_THUNDER": "THUNDER"}
        assert not self.bit(g, "iOptionsMenuBitSetTwelve", "ciLOCK_WEATHER_FIRST_PLAY_ONLY")
        own = self.bit(g, "iOptionsMenuBitSetTwo", "ciFORCE_SPECIFIC_TOD")
        return {"time": [g["iTODOverrideHours"], g["iTODOverrideMinutes"]] if own else named.get(g["iTimeOfDay"], False),
                "runs": self.bit(g, "iOptionsMenuBitSetTwo", "ciPROGRESS_TIME_OF_DAY"),
                # (only while the leader has never finished the heist: ciLOCK_TOD_FIRST_PLAY_ONLY)
                "first": self.bit(g, "iOptionsMenuBitSetTwo", "ciLOCK_TOD_FIRST_PLAY_ONLY"),
                "weather": {self.script.enums["ciFMMC_WEATHER_OPTION_" + k]: v for k, v in types.items()}.get(g["iWeather"], False)}

    def music_score(self, g) -> str:
        """The mission's music (iAudioScore): the ending of its mood events' names (their GET_MOOD_NAME_FOR_SONG)."""
        e = self.script.enums
        score = {e["MUSIC_TYPE_HEIST_PREP_NEW"]: "HPREP", e["MUSIC_TYPE_HEIST_FINALE_NEW"]: "HFIN", e["MUSIC_TYPE_HEIST_FINALE_8"]: "8"}
        # (settings no heist uses, so client/music.lua hasn't got them)
        assert g["iAudioScoreStartingMood"] <= 0
        assert not self.bit(g, "iOptionsMenuBitSetTwo", "ciUSE_COUNTDOWN")
        assert not self.bit(g, "iOptionsMenuBitSetTen", "ciSTOP_SCORE_OVERRIDING_RADIO")
        assert not self.bit(g, "iOptionsMenuBitSetTen", "ciALLOW_30S_COUNTDOWN_END_OF_ANY_ROUND")
        return score[g["iAudioScore"]]

    def music(self, ec, r) -> dict:
        """A rule's music (iMusicStart, and iMusicMid from its midpoint: MUSIC_*, 0 goes by what the player is doing) and
        its sound mix (iAudioMix, iMidPointAudioMix: 1 a gunfight, 2 driving, -1 as before)."""
        assert not self.bit(ec, "iTeamBitset2", "ciBS2_EnableRadioOnly") and ec["iMusicSecondaryRoleMood"][r] == -1
        assert ec["iMusicScoreReachedMood"][r] <= 0 and ec["iMusicScoreAggroMood"][r] <= 0
        assert not self.rule_bit(ec, "iRuleBitsetSix", "ciBS_RULE6_COUNTDOWN_TIMER_SOUND_THIRTYSECONDS", r)
        return {"mood": [ec["iMusicStart"][r], ec["iMusicMid"][r]], "mix": [ec["iAudioMix"][r], ec["iMidPointAudioMix"][r]]}

    def mocaps(self, g, placed) -> list:
        """Every mocap of the mission (sMocapCutsceneData), in their order: the name, their bits (ci_CSBS_*), the
        mission entities it takes under their handles, and per cutscene player (their GET_LOCAL_PLAYER_CUTSCENE_INDEX)
        the end warp: a vehicle and seat preference (ciFMMC_SeatPreference_*) and a place and heading."""
        out = []
        e = self.script.enums
        for i in range(e["MAX_MOCAP_CUTSCENES"]):
            m = g["sMocapCutsceneData"][i]
            name = m["tlName"] or ""
            if not name:
                continue
            entities = []
            for k in range(e["FMMC_MAX_CUTSCENE_ENTITIES"]):
                c = m["sCutsceneEntities"][k]
                if c["tlCutsceneHandle"] and c["iType"] in (0, 1, 2) and c["iIndex"] >= 0:
                    entities.append({"handle": c["tlCutsceneHandle"], "type": c["iType"], "index": c["iIndex"]})
                elif c["tlCutsceneHandle"] and c["iType"] == 4 and c["iIndex"] >= 0:      # CREATION_TYPE_PROPS (Signal's shack door)
                    kept = [n for n in range(placed["iNumberOfProps"]) if self.prop(placed["sPlacedProp"][n])]
                    if c["iIndex"] in kept:
                        entities.append({"handle": c["tlCutsceneHandle"], "type": 4, "index": kept.index(c["iIndex"])})
            players = []
            for k in range(e["FMMC_MAX_CUTSCENE_PLAYERS"]):
                w = m["sPlayerEndWarp"][k]
                players.append({"veh": w["iVehID"], "seat": w["iVehSeat"], "pos": m["vPlayerEndPos"][k],
                                "heading": m["fPlayerEndHeading"][k]})
            if name == "MPH_PAC_FIN_MCS0" and not any(any(p["pos"]) for p in players):
                # (into the bank: the file gives no end places, and its front doors stay locked. Theirs puts anyone the
                # scene leaves elsewhere at these, PROCESS_BANK_CUTSCENE_FAILSAFE_WARP; a standing ped's middle, 1 m up)
                for k, p in enumerate(players):
                    at, turn = fmmc.rscript.Cell({0: [0.0, 0.0, 0.0]}, 0), fmmc.rscript.Cell({0: 0.0}, 0)
                    self.script.invoke("GET_REMOTE_PLAYER_CUTSCENE_COORDS", [(name, None), (k, None), (at.get(), at), (0.0, turn), (0, None), (0, None)])
                    v = at.get()
                    v = [v["x"], v["y"], v["z"]] if isinstance(v, dict) else list(v)
                    p["pos"], p["heading"] = [v[0], v[1], round(v[2] - 1.0, 3)], turn.get() % 360.0
            row = {"index": i, "name": name, "bits": m["iCutsceneBitset"], "entities": entities, "players": players,
                   "rolling": m["fCutsceneRollingStartSpeed"]}
            # where its players are brought to if they are further off than its range (101 m if it names none)
            starts = [m["vPlayerStartPos"][k] + [m["fPlayerStartHeading"][k]] for k in range(e["FMMC_MAX_CUTSCENE_PLAYERS"])]
            row["starts"] = [p if p[:3] != [0.0, 0.0, 0.0] else starts[0] for p in starts]
            if m["iCutsceneWarpRange"] > 0:
                row["range"] = m["iCutsceneWarpRange"]
            if m["iMidpointTimer"]:                          # the rule's midpoint is reached this far into it
                row["midpointMs"] = m["iMidpointTimer"] * 1000
            if m["fClearRadius"] > 0:
                row["clear"] = {"pos": m["vClearCoords"], "radius": m["fClearRadius"]}
            # the mission's people it puts in a vehicle (one whose vehicle is given but no ped, the Station's, is nobody)
            peds = [m["sPedEndWarp"][k] for k in range(e["FMMC_MAX_CUTSCENE_PLAYERS"])]
            peds = [{"ped": p["iPedID"], "veh": p["sTarget"]["iVehID"], "seat": p["sTarget"]["iVehSeat"]} for p in peds
                    if p["iPedID"] > 0 and p["sTarget"]["iVehID"] >= 0]
            if peds:
                row["peds"] = peds
            out.append(row)
        return out

    def speakers(self, g) -> list:
        out = [g["sSpeakers"][i] or "" for i in range(self.script.enums["FMMC_MAX_SPEAKERS"])]
        while out and not out[-1]:
            out.pop()
        return out

    def dialogue(self, g, teams) -> list:
        """Their sDialogueTriggers, each with what the 33 missions use of it: whose rule it waits for (`team`,
        `rule`, `later` = from that rule on), a delay in seconds, a place and radius, their three bitsets as they
        are (the client reads the bits by number), the text block and root of the conversation (those given by a
        file ID are looked up in their tables), and the rest by name. A trigger with no rule never plays."""
        out = []
        mid = g["biDialogueTriggerAtMidPoint"]
        for i in range(g["iNumberOfDialogueTriggers"]):
            d = g["sDialogueTriggers"][i]
            block, root = d["tlBlock"] or "", d["tlRoot"] or ""
            voice = ""
            if not block.strip():
                block = self.script.call("GET_DIALOGUE_BLOCK_FROM_ID", d["iFileID"]) or ""
            if not root.strip():
                root = str(self.script.call("GET_DIALOGUE_LABEL_FROM_ID", d["iFileID"], d["iDialogueID"]) or "")
            if d["iFileID"] >= 0:
                voice = str(self.script.call("GET_PED_VOICE_ID", d["iFileID"], root) or "")
            row = {"team": d["iTeam"], "rule": d["iRule"], "delay": d["iTimeDelay"], "radius": d["fRadius"], "pos": d["vPosition"],
                   "bits": d["iDialogueBitset"], "bits2": d["iDialogueBitset2"], "bits3": d["iDialogueBitset3"],
                   "point": d["iPoint"], "priority": d["iPriority"], "ped": d["iPedVoice"], "ped2": d["iSecondPedVoice"],
                   "block": str(block), "root": root, "voice": voice, "prereq": d["iPrerequisite"], "vehicle": d["iVehicleTrigger"],
                   "vehDamage": d["iVehicleDamage"], "crowdKills": d["iCrowdControlKills"], "hackVehicle": d["iVehMinigameIndex"],
                   "ruleLimit": [d["iTeamRuleLimit"][t] for t in range(teams)], "pedInRange": d["iPedInRangeTrigger"][0],
                   "midpoint": bool(mid[i // 32] >> (i % 32) & 1)}
            if d["iPedAnimation"] > 0:              # (what its speaker does as it is said: only Trevor's, client/trevor.lua)
                row["anim"] = self.idle_name(d["iPedAnimation"])
            out.append(row)
        return out

    def cutscenes(self, g) -> list:
        """Their scripted cutscenes: a name, camera shots (from / to place, rotation and field of view over a time, or
        on a vehicle; the security camera's look, name and place; a shake) and what comes before and after. Only the
        settings of the four scenes the missions play are read (client/cutscene.lua)."""
        e = self.script.enums

        def places(at, heading, wanted):
            if not wanted or c[at][0] == [0.0, 0.0, 0.0]:
                return False
            return [c[at][k] + [c[heading][k]] for k in range(4) if c[at][k] != [0.0, 0.0, 0.0]]

        out = []
        for i in range(self.script.call("FMMC_GET_MAX_SCRIPTED_CUTSCENES")):
            c = g["sScriptedCutsceneData"][i]
            shots = []
            for k in range(c["iNumCamShots"]):
                if c["vCamStartPos"][k] == [0.0, 0.0, 0.0]:
                    continue
                bits = c["iCutsceneShotBitSet"][k]

                def has(name):
                    return bool(bits & (1 << e["ciCSS_BS_" + name]))

                shot = {"from": c["vCamStartPos"][k], "to": c["vCamEndPos"][k], "rotFrom": c["vCamStartRot"][k],
                        "rotTo": c["vCamEndRot"][k], "fov": c["fStartCamFOV"][k],
                        "fovTo": c["fEndCamFOV"][k] or c["fStartCamFOV"][k], "ms": c["iInterpTime"][k],
                        "graph": c["CamType"][k]}
                for key, name in (("filter", "SecurityCamFilter"), ("new", "NewShot"), ("turned", "Allow_manual_control"),
                                  ("adapt", "Interior_to_Exterior")):
                    if has(name):
                        shot[key] = True
                if shot.get("filter"):
                    shot["cam"], shot["place"] = c["sCamName"][k] or False, c["sLocation"][k] or False
                if has("Attach_Enable"):
                    shot["on"] = {"vehicle": c["iVehicleToAttachTo"][k], "offset": c["vOffsetPos"][k], "look": c["vLookAtPos"][k]}
                if c["iShakeType"][k] > 0 and c["fShakeMag"][k]:
                    shot["shake"] = [c["iShakeType"][k], c["fShakeMag"][k]]
                if c["vStreamStartPos"][k] != [0.0, 0.0, 0.0]:
                    shot["stream"], shot["radius"] = c["vStreamStartPos"][k], c["fStreamRadius"][k]
                shots.append(shot)
            cut = {"name": c["tlName"], "shots": shots}
            bits = c["iCutsceneBitset"]

            def on(name):
                return bool(bits & (1 << e["ci_CSBS_" + name]))

            if shots:
                cut["pull"] = [t for t in range(TEAMS) if on("Pull_Team%d_In" % t)]
                cut["starts"] = places("vPlayerStartPos", "fPlayerStartHeading", on("WarpPlayersStart"))
                cut["ends"] = places("vPlayerEndPos", "fPlayerEndHeading", on("WarpPlayersEnd"))
                cut["hidden"], cut["unlock"], cut["phoneUp"] = on("Hide_Your_Player"), on("Hacking_App_intro"), on("Phone_Intro")
                if on("Hint_At_Start"):
                    cut["hint"] = {"at": c["vIntroCoOrds"], "turn": c["iTransitionInTime"], "hold": c["iTransitionHoldTime"]}
            out.append(cut)
        while out and not out[-1]["shots"] and not out[-1]["name"]:
            out.pop()
        return out

    def role_label(self, g, t, singular) -> str:
        n = g["iTeamNames"][t]
        if n == self.script.enums["ciTEAM_NAME_MAX"]:
            return g["tlCustomName"][t]
        return ("COR_TEAM_S_" if singular else "COR_TEAM_") + str(n)

    def team(self, g, t, teams) -> dict:
        ec = g["sFMMCEndConditions"][t]
        n = ec["iNumberOfTeamRules"]

        def per_rule(field):
            return [ec[field][r] for r in range(n)]

        fail_bits = (1 << self.script.enums["ciBS_RULE3_OBJECTIVE_TIMER_FAIL1"]) | (1 << self.script.enums["ciBS_RULE3_OBJECTIVE_TIMER_FAIL2"])
        return {"start": ec["vStartPos"], "heading": ec["fStartHeading"], "rules": n, "lives": ec["iPlayerLives"],
                "livesPerRule": per_rule("iPlayerLivesPerRule"),
                # their SERVER_PROCESS_TEAM_PROGRESSION_DUE_TO_OTHER_TEAMS: per rule, per other team, the rule that team
                # has to reach for this one to move on (-1: none), and the bits that make it that rule's midpoint
                # (ciObjProgBS_MoveOnTeamMidpoint_T0 + team) or only that very rule (..._MoveOnlyWhenTeamOnSpecificRule_T0)
                "progress": [[ec["iObjectiveProgressionLogic"][r][o] for o in range(TEAMS)] for r in range(n)],
                "progressBits": per_rule("iObjectiveProgMidPointBitset"),
                # the rule of each other team whose midpoint comes with this one's (theirs leaves the team itself out of the list)
                "midOthers": self.mid_others(ec, t, n),
                "wanted": [self.wanted(ec, r) for r in range(n)],
                # their GET_FMMC_CAPTURE_TIME_FROM_SELECTION: how long a capture rule's place has to be held
                "captureMs": [self.capture_ms(ec["iTakeoverTime"][r]) for r in range(n)],
                # a place that can be held again and again never ends its rule by being held (iReCapture, 13: no limit)
                "endless": [ec["iReCapture"][r] == 13 for r in range(n)],
                # dead on this rule, they come back in a vehicle of the team's (iRespawnInVehicleBitset, mnVehicleModel)
                "respawnIn": [g["mnVehicleModel"][t] if self.on_mask(ec["iRespawnInVehicleBitset"], r) else 0 for r in range(n)],
                # not on these teams' maps (iTeam1BlipVisibility and so on)
                "unseenBy": [[o for o in range(teams) if self.on_mask(ec[f"iTeam{o + 1}BlipVisibility"], r)] for r in range(n)],
                # Their score per rule: what one finished objective of it gives, and the score that ends it
                # (iObjectiveScore, iTargetScore; score() says what a negative one is, 0: no target).
                "points": [self.score(ec["iObjectiveScore"][r]) for r in range(n)],
                "target": [self.score(ec["iTargetScore"][r]) for r in range(n)],
                # a vehicle's "wait" when it is "rule": per rule, the teams (a bitset), its waitAny (they count with
                # no vehicle to get in on their own rule) and its waitFull (iVehRuleWaitForTeamsBS)
                "vehWait": [[self.wait_teams(g["iVehRuleWaitForTeamsBS"][r][t], "ciFMMC_VehRuleTeamBS_", t, teams),
                             bool(g["iVehRuleWaitForTeamsBS"][r][t] >> self.script.enums["ciFMMC_VehRuleTeamBS_IGNORE_CHECK_FOR_ON_VEH_RULE"] & 1),
                             bool(g["iVehRuleWaitForTeamsBS"][r][t] >> self.script.enums["ciFMMC_VehRuleTeamBS_DISABLE_TEAMINVEH_PASS_ON_FULL_VEH"] & 1)]
                            for r in range(n)],
                # Their quick restart: the rules that set checkpoint 1 and 2 when the team reaches them
                # (ciBS_RULE_UPDATE_CHECKPOINT_0, ciBS_RULE3_UPDATE_CHECKPOINT_1), and per checkpoint the rule a
                # retry starts on (iRestartRule) and where the team stands (vTeamRestartPoint, fTeamRestartHeading).
                "checkpoint": [1 if (ec["iRuleBitset"][r] & 0xFFFFFFFF) >> self.script.enums["ciBS_RULE_UPDATE_CHECKPOINT_0"] & 1
                               else 2 if (ec["iRuleBitsetThree"][r] & 0xFFFFFFFF) >> self.script.enums["ciBS_RULE3_UPDATE_CHECKPOINT_1"] & 1
                               else 0 for r in range(n)],
                # on a retry, the clip each of the team's players stands there with (iUnarmedAnimOnCheckPoint0, else 1; none: false)
                "retryClip": self.retry_clips(ec),
                "restart": [{"rule": g["iRestartRule"][t][c],
                             "points": [g["vTeamRestartPoint"][t][c][k] for k in range(self.script.enums["FMMC_MAX_RESTART_POINTS_PER_RESTART"])],
                             "headings": [g["fTeamRestartHeading"][t][c][k] for k in range(self.script.enums["FMMC_MAX_RESTART_POINTS_PER_RESTART"])]}
                            for c in range(2)],
                # their GET_FMMC_OBJECTIVE_TIME_FROM_SELECTION: the menu choice as milliseconds (0: no limit)
                "timeLimitMs": [self.time_ms(ec["iObjectiveTimeLimitRule"][r]) for r in range(n)],
                # Their clock over several rules (iTimerStart, iTimerStop): the ms it starts with on this rule, -1 where it
                # stops, 0 where it goes on as it was. Out of time fails the run.
                "clock": [-1 if self.on_mask(g["iTimerStop"][t], r) else
                          self.time_ms(ec["iTimeLimit"][r]) if self.on_mask(g["iTimerStart"][t], r) else 0 for r in range(n)],
                "noFocus": [self.rule_bit(ec, "iRuleBitsetFive", "ciBS_RULE5_TOGGLE_QUICK_GPS_AND_HINTCAM", r) for r in range(n)],
                "noHud": [self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_HIDE_HUD", r) for r in range(n)],
                # (the clock over several rules shows all the same)
                "clockShown": [self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_OVERRIDE_HIDEHUD_SHOW_MULTIRULE_TIMER", r) for r in range(n)],
                "counter": self.counter(g, ec, t, n),
                # the two in the prison bus get off it as a guard and his prisoner (iSecondaryAnim)
                "busExit": [ec["iSecondaryAnim"][r] == self.script.enums["ciSECONDARY_ANIM_HANDCUFFED_ALT"] for r in range(n)],
                # done with its part: its players may watch the others (client/spectate.lua)
                "spectate": [self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_ENABLE_SPECTATE", r) for r in range(n)],
                # the last ten seconds of the rule's own limit are counted down aloud
                "tenSeconds": [self.rule_bit(ec, "iRuleBitsetTwo", "ciBS_RULE2_COUNTDOWN_TIMER_SOUND_TENSECOND", r) for r in range(n)],
                # the traffic and the people from this rule on, 0 to 1 (-1: as they were)
                "density": [[self.DENSITY[ec[f][r]] if ec[f][r] >= 0 else -1 for f in ("iRuleTraffic", "iRulePedDensity")]
                            for r in range(n)],
                # ms into the rule at which the lights go out (iArtificalLightTimer; 0: they don't), and night vision on
                "lightsOut": [max(ec["iArtificalLightTimer"][r], 0) for r in range(n)],
                "nightVision": [self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_NIGHT_VISION_ON", r) for r in range(n)],
                "timerFails": [bool((ec["iRuleBitsetThree"][r] & 0xFFFFFFFF) & fail_bits) for r in range(n)],
                # what a fail for being out of time says: the rule's own clock, and the one over several rules
                "timerText": [next((g["tl63ObjectiveTimerFailString"][t][k] for k in range(2)
                                    if self.rule_bit(ec, "iRuleBitsetThree", f"ciBS_RULE3_OBJECTIVE_TIMER_FAIL{k + 1}", r)
                                    and g["tl63ObjectiveTimerFailString"][t][k]), "") for r in range(n)],
                "clockText": g["tl63MultiRuleTimerFailString"][t] or "",
                "text": per_rule("tl63Objective"), "text1": per_rule("tl63Objective1"), "text2": per_rule("tl63Objective2"),
                "dropOff": per_rule("vDropOff"), "dropOff2": per_rule("vDropOff2"), "dropOffRadius": per_rule("fDropOffRadius"),
                "linkedDoors": self.linked_doors(ec, n),
                "hackFails": [ec["iProgressMinigame"][r] == 2 for r in range(n)],      # a phone hack still on fails here
                "dropOffType": per_rule("iDropOffType"), "dropOffVehicle": per_rule("iDropOff_Vehicle"),
                "timeLimit": per_rule("iObjectiveTimeLimitRule"), "wantedReq": per_rule("iWantedLevelReq"),
                "maxWanted": per_rule("iMaxWanted"), "ruleBits": per_rule("iRuleBitset"), "ruleBits2": per_rule("iRuleBitSetTwo"),
                "ruleBits3": per_rule("iRuleBitsetThree"),
                # what the map calls the rule's things, and one of them ("Get in the ~a~")
                "blipName": per_rule("tl23ObjBlip"), "thing": per_rule("tl23ObjSingular"),
                "hitSound": per_rule("iHitSound"),       # getting to its place chimes (GOTO_HIT_SOUND_*)
                "needed": per_rule("iRequiredDeliveries"),
                # The drop-off's GPS (their iGPSDrop: -1 none, over 0 only further off than that; never on a rule of
                # iDropOffGPSBitSet) and marker (small, exact: its real size; air: a ring; hook: under the Cargobob).
                "kit": self.kit(ec["iStartingInventory"], ec["iStartingInventoryTwo"], ec["iStartingInventoryAmmo"]),
                "kitMid": self.kit_mid(g, ec),
                # nothing but its own kit: their SHOULD_CURRENT_PLAYER_HAVE_WEAPONS_REMOVED
                "unarmed": self.bit(g, "iOptionsMenuBitSet", "ciREMOVE_WEAPONS")
                or bool(g["iWepRestBS"] >> (self.script.enums["REST_TEAM_1"] + t) & 1),
                "dropStop": [self.drop_stop(ec, r) for r in range(n)],
                "dropGps": [-1 if self.on_rule(ec, "iDropOffGPSBitSet", r) else ec["iGPSDrop"][r] for r in range(n)],
                "dropLook": [("air" if self.on_rule(ec, "iDropOffBitSet", r) else
                              "hook" if ec["iDropOff_Vehicle"][r] >= 0 and self.on_rule(ec, "iVehDropOff_HookUpBS", r) else
                              "small" if self.on_rule(ec, "iSmallDropOffBitSet", r) else
                              "exact" if self.on_rule(ec, "iExactDropOffBitSet", r) else "") for r in range(n)],
                # (exact counts for an area whatever its size setting: their DRAW_GROUND_DROP_OFF asks it first)
                "dropExact": [self.on_rule(ec, "iExactDropOffBitSet", r) for r in range(n)],
                "bounds": [self.bounds(ec, r) for r in range(n)],
                "chase": [self.chase(ec, r) for r in range(n)],
                "music": [self.music(ec, r) for r in range(n)],
                # a wanted level on the rule fails the run, and what the fail then says
                "failWanted": [self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_FAIL_ON_WANTED", r) for r in range(n)],
                "failReason": per_rule("tl63FailReason"),
                # the rules a lost ped, vehicle or object of theirs fails the run on (iTeamFailBitset); lost on another
                # it is only an objective less, unless it is critical (`critical`)
                "failLost": [self.on_rule(ec, "iTeamFailBitset", r) for r in range(n)],
                # Their PROCESS_DISABLED_CONTROLS. noExit: locked in any vehicle (-1), in these of the mission's (a
                # bitset), from the rule's midpoint only (noExitMid); 0 not at all. noExitDrop: near the drop-off.
                # noControl: no controls for so many ms (-1: the whole rule, 0: they work).
                "noExit": [(ec["iLockedInVehBS"][r] or -1) if self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_CANNOT_EXIT_VEHICLE", r) else 0
                           for r in range(n)],
                "noExitMid": [self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_CANNOT_EXIT_VEHICLE_MIDPOINT", r) for r in range(n)],
                "noExitDrop": [self.rule_bit(ec, "iRuleBitsetThree", "ciBS_RULE3_CANT_GET_OUT_NEAR_DELIVERY", r) for r in range(n)],
                "noControl": [(ec["iDisableControlTimer"][r] * 1000 or -1) if self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_DISABLE_CONTROL", r)
                              else 0 for r in range(n)],
                "hitSound": per_rule("iHitSound")}

    def elite(self, g):
        """The finale's Elite Challenge (their ADD_HEIST_BONUS_CASH_REWARDS): the bonus each player gets (reward) when all
        of it is met: time (ms, the whole mission), vehDamage / pedDamage (percent, of what `track` names), kills (at least
        so many), noose (never called), cash (the grab got something), extraction (ms from one rule of a team to the end of
        another), noDeaths. False: none."""
        bits, e = g["iHeistRewardBonusBitset"], self.script.enums
        on = lambda name: bool(bits >> e["ci_bs_" + name] & 1)
        if not bits:
            return False
        for name in ("PlayerHealth", "RewardsNoHackFails", "RewardsHeadshots", "RewardsLootBagFull"):
            if on(name):
                raise SystemExit(f"an elite challenge of a kind that isn't built: {name}")
        out = {"reward": g["iHeistEliteChallengeReward"]}
        for key, name, field in (("time", "HeistTimeReward", "iHeistRewardTimeThreshold"),
                                 ("vehDamage", "VehDamageReward", "iHeistRewardVehDamageThreshold"),
                                 ("pedDamage", "PedDamageReward", "iHeistRewardPedDamageThreshold"),
                                 ("kills", "KillsReward", "iHeistRewardKillsThreshold")):
            if on(name):
                out[key] = g[field]
        for key, name in (("noose", "SWATReward"), ("cash", "CashBagReward"), ("noDeaths", "RewardsVoidOnTeamDeath")):
            if on(name):
                out[key] = True
        if on("HeistMMTimerReward"):
            out["extraction"] = {"ms": g["iHeistRewardMMTimerThreshold"], "team": g["iHeistRewardMMTimerTeam"],
                                 "from": g["iHeistRewardMMTimerStartRule"], "to": g["iHeistRewardMMTimerEndRule"]}
        return out

    def team_split(self, g):
        n = self.script.enums["FMMC_MAX_TEAMS"]
        return [[to for to in range(n) if g["iTeamStreaming"] >> (team * n + to) & 1] or False for team in range(n)]

    def crowd(self, g, e, teams):
        """The bank whose hostages are to be controlled (server/crowd.lua), or False: the team and the rule it is on, the
        rules the crowd's fear stands still on, and the rule that opens the way to the first cashier's alarm (the thermal
        charge on the first gate, their CCDATA_Restricted)."""
        for t in range(len(teams)):
            ec = g["sFMMCEndConditions"][t]
            for r in range(ec["iNumberOfTeamRules"]):
                bank = next((b for b in ("FLEECA", "ORNATE") if self.rule_bit(ec, "iRuleBitset", f"ciBS_RULE_CUSTOM_CROWD_CONTROL_{b}", r)), None)
                if not bank:
                    continue
                out = {"bank": bank.lower(), "team": t, "rule": r, "calm": []}
                for t2 in range(len(teams)):
                    ec2 = g["sFMMCEndConditions"][t2]
                    out["calm"] += [[t2, r2] for r2 in range(ec2["iNumberOfTeamRules"])
                                    if self.rule_bit(ec2, "iRuleBitsetTwo", "ciBS_RULE2_DISABLE_CROWD_FEAR", r2)]
                gates = [(o["iPriority"][t2], t2) for o in (e["sPlacedObject"][i] for i in range(e["iNumberOfObjects"]))
                         if self.minigame(o["iLegacyMiniGameBitSet"]) == "BLOW_DOOR"
                         for t2 in range(len(teams)) if o["iRule"][t2] == self.script.enums["FMMC_OBJECTIVE_LOGIC_MINIGAME"]]
                out["gate"] = [min(gates)[1], min(gates)[0]] if gates else False
                return out
        return False

    def cash_grab(self, root, e):
        """The money of a mission with cash trolleys (their PROCESS_CASH_GRAB), or False: what a pile is worth and the
        first `bonuses` of each trolley, the most the take can be and the share of it that can't be dropped, what one
        hit costs, all on Normal, and how the difficulty changes them; phases: how far the trolley's animation is after
        each pile. Their tunables' script defaults (net_script_tunables.sch, MP_globals_Tunables.sch); the piles are for
        a take of a million, and grow with the real one (GET_PACIFIC_STANDARD_TUNABLE_CASH_MULTIPLIER)."""
        if not any(self.minigame(e["sPlacedObject"][i]["iLegacyMiniGameBitSet"]) == "CASH_GRAB" for i in range(e["iNumberOfObjects"])):
            return False
        rs = json.loads((HERE / "rs_heists.json").read_text(encoding="utf-8"))
        take = next(m["cashValue"] for m in rs["payouts"]["finale"] if m["root"] == root)
        more = max(take / 1000000, 1.0)
        return {"pile": int(10000 * more), "bonus": int(20000 * more), "bonuses": 5, "take": take, "keep": 0.65, "drop": [10000, 14000],
                "difficulty": {d: rs["tunables"]["fheist_difficulty_" + d] for d in ("easy", "normal", "hard")},
                "phases": [round(self.script.call("GET_ANIMATION_RESUMPTION_PHASE_FROM_INT", n), 6) for n in range(1, 46)]}

    def track(self, g):
        """The vehicles and peds whose damage counts (iHeistCSVehDmgTrackBitSet, iHeistCSPedDmgTrackBitSet), or False."""
        vehicles = [i for i in range(32) if g["iHeistCSVehDmgTrackBitSet"] >> i & 1]
        words = g["iHeistCSPedDmgTrackBitSet"]
        peds = [w * 32 + i for w in range(2) for i in range(32) if words[w] >> i & 1]
        return {"vehicles": vehicles, "peds": peds} if vehicles or peds else False

    def counter(self, g, ec, t, n):
        """The count of what is done on a rule, on the HUD ("COKE 3/9": their DRAW_ONE_PACKAGES_EIGHT_HUD and
        DRAW_GENERIC_BIG_DOUBLE_NUMBER): title, rules (the ones it shows on) and seenBy (per rule, the other teams that
        see it too). False: never. (Every heist mission has ciNO_POINTS_HUD: only a rule that forces it shows one.)"""
        if not self.bit(g, "iOptionsMenuBitSet", "ciNO_POINTS_HUD"):
            raise SystemExit("a mission that shows its points on every rule: counter() doesn't")
        shows = [bool(g["iCustomTargetStringRuleBitset"][t] >> r & 1) and self.rule_bit(ec, "iRuleBitsetThree", "ciBS_RULE3_FORCE_POINTS_HUD", r)
                 and self.score(ec["iTargetScore"][r]) != 0 for r in range(n)]
        seen = [[o for o in range(TEAMS) if o != t and ec[f"iTeam{o + 1}HUDVisibility"] >> r & 1] for r in range(n)]
        if not any(shows):
            return False
        return {"title": g["tl23CustomTargetString"][t], "rules": shows, "seenBy": seen}

    def rule_bit(self, ec, field, name, r) -> bool:
        return bool((ec[field][r] & 0xFFFFFFFF) >> self.script.enums[name] & 1)

    def chase(self, ec, r):
        """A rule's gang chase (their FM_Mission_Controller_GangChase.sch), or False: kind (whose: vehicle, ped, peds in
        it, weapons to choose from), n at once, max in all (0: no end), forward (percent that come from ahead), area +
        side (it starts once a chased player is inside or outside it), mid (from the rule's midpoint), delay (s), colour,
        health (percent), accuracy, flee (metres of the drop-off where they turn back), notice (their blips' range), and:
        shared (n is for all teams together), lose (nothing goes on until they are gone; label: the text), blip (always
        on the map), cop (blipped as police), despawn (they go when another kind comes), burst."""
        kind = {self.script.enums.get("ciBACKUP_TYPE_" + k): k for k in CHASERS}.get(ec["iGangBackupType"][r])
        if not ec["iGangBackupType"][r]:
            return False
        if not kind:
            raise SystemExit(f"a gang chase of type {ec['iGangBackupType'][r]}: add it to CHASERS")
        vehicle, vtype, ped, gun, guns, label = CHASERS[kind]
        three = lambda name: self.rule_bit(ec, "iRuleBitsetThree", "ciBS_RULE3_" + name, r)
        out = {"kind": kind, "vehicle": vehicle, "type": vtype, "lift": self.heights[str(fmmc.signed_hash(vehicle))], "ped": ped, "peds": 2,
               "weapons": guns if three("RANDOMISE_GANG_CHASE_WEAPONS") else [gun],
               "n": ec["iGangNGNum"][r] or ec["iGangBackupNumber"][r], "max": ec["iGangNGMax"][r] or ec["iGangMaxBackup"][r]}
        for key, field in (("forward", "iGangChaseForwardSpawnChance"), ("delay", "iGangBackupDelay"), ("health", "iGangVehHealth"),
                           ("accuracy", "iGangAccuracy"), ("flee", "iGangBackupFleeDist")):
            if ec[field][r]:
                out[key] = ec[field][r]
        colour = self.script.call("GET_VEHICLE_COLOUR_FROM_SELECTION", ec["iGangBackupColour"][r])
        if isinstance(colour, int) and colour >= 0:
            out["colour"] = colour
        if ec["fGangBlipNoticeRange"][r] > 0:
            out["notice"] = ec["fGangBlipNoticeRange"][r]
        side = {self.script.enums["ciGANGCHASE_INSIDE_AREA"]: "inside", self.script.enums["ciGANGCHASE_OUTSIDE_AREA"]: "outside"}.get(ec["iGangBackupAreaType"][r])
        if side:
            out["side"], out["area"] = side, [ec["vGangTriggerPos1"][r], ec["vGangTriggerPos2"][r], ec["fGangTriggerWidth"][r]]
        for key, on in (("mid", self.on_rule(ec, "iGangBackupAtMidBitset", r)), ("shared", three("LIMIT_GANG_CHASE_PER_VEHICLE")),
                        ("lose", three("LOSE_ALL_GANG_CHASE_VEHICLES")),
                        ("blip", self.rule_bit(ec, "iRuleBitsetFive", "ciBS_RULE5_GANG_CHASE_BLIP_FORCED_ON", r)),
                        ("cop", self.rule_bit(ec, "iRuleBitsetEight", "ciBS_RULE8_GANG_CHASE_GET_COP_BLIPS", r)),
                        ("despawn", self.rule_bit(ec, "iRuleBitsetEleven", "ciBS_RULE11_GANG_CHASE_DESPAWN_ON_NEW_GANG_CHASE_TYPE", r)),
                        ("burst", self.rule_bit(ec, "iRuleBitsetEleven", "ciBS_RULE11_USE_GANG_CHASE_BURST_FIRE_MODE", r))):
            if on:
                out[key] = True
        if out.get("lose"):
            out["label"] = ("MC_TKO_" if three("GANG_CHASE_ALT_OBJECTIVE_TEXT") else "MC_LSE_") + label
        return out

    def bounds(self, ec, r):
        """A rule's mission bounds (their PROCESS_MISSION_BOUNDS): up to two areas, `a` (theirs: sBoundsStruct) and `b`
        (sBoundsStruct2), a sphere (pos, radius) or an angled area (area). Per area:
        kind   play: leaving it (once in it, or from the start of the rule with `now`) for `ms` fails the run; leave:
               being in it for `ms` does. None: neither.
        spawn  the dead come back in it: 'always', or 'inside' only when they were in it; look: facing this point
        stars  the wanted level entering it gives (keep: and it can't be lost inside), not in vehicle model `safeIn`
               (nor, with `safeOutfit`, in that outfit), harder: one star more on hard and less on easy
        follow the thing it moves with (kind, index)
        text: what the player is told meanwhile; shard: on the big message too (their WRONG_WAY_SHARD), wrongWay its own
        words; bar: the countdown shows; blip: the area is blipped meanwhile (a, b)."""
        e = self.script.enums
        out = {}
        for key, struct, play, leave, spawn, inside, ms, keep in (
                ("a", "sBoundsStruct", "iPlayAreaBitset", "iLeaveAreaBitset", "iSpawnAreaBitset", "iSpawnWhileInArea",
                 "iBoundsPriTimer", "iWantedLevelBounds"),
                ("b", "sBoundsStruct2", "iPlayArea2Bitset", "iLeaveArea2Bitset", "iSecSpawnAreaBitset", "iSecSpawnWhileInArea",
                 "iBoundsSecTimer", "iWantedLevelBounds2")):
            b = ec[struct][r]
            if b["fRadius"] > 0:
                area = {"pos": b["vPos"], "radius": b["fRadius"]}
            elif b["fWidth"] > 0 and any(b["vPos1"]) and any(b["vPos2"]):
                area = {"area": [b["vPos1"], b["vPos2"], b["fWidth"]]}
            else:
                continue
            if self.on_rule(ec, play, r) or self.on_rule(ec, leave, r):
                area["kind"] = "leave" if self.on_rule(ec, leave, r) else "play"
                area["ms"] = ec[ms][r]
            if area.get("kind") == "play" and self.rule_bit(ec, *(("iRuleBitsetTwo", "ciBS_RULE2_PLAY_AREA_TRIGGER_ON_START") if key == "a"
                                                                 else ("iRuleBitsetThree", "ciBS_RULE3_PLAY_AREA_2_TRIGGER_ON_START")), r):
                area["now"] = True
            if self.on_rule(ec, spawn, r):
                area["spawn"] = "inside" if self.on_rule(ec, inside, r) else "always"
                if any(b["vHeadingVec"]):
                    area["look"] = b["vHeadingVec"]
            if b["iWantedToGive"] > 0:
                area["stars"] = b["iWantedToGive"]
                if b["MNIgnoreWantedVeh"]:
                    area["safeIn"] = b["MNIgnoreWantedVeh"]
                if b["iIgnoreWantedOutfit"] > 0:
                    area["safeOutfit"] = b["iIgnoreWantedOutfit"]
                if self.rule_bit(ec, "iRuleBitsetFour", "ciBS_RULE4_INCREASE_WANTED_LEVEL_ON_THIS_RULE", r):
                    area["harder"] = True
            if self.on_rule(ec, keep, r):
                area["keep"] = True
            if b["iEntityType"] in (e["ciRULE_TYPE_PED"], e["ciRULE_TYPE_VEHICLE"], e["ciRULE_TYPE_OBJECT"]) and b["iEntityID"] >= 0:
                area["follow"] = [{e["ciRULE_TYPE_PED"]: "peds", e["ciRULE_TYPE_VEHICLE"]: "vehicles",
                                   e["ciRULE_TYPE_OBJECT"]: "objects"}[b["iEntityType"]], b["iEntityID"]]
            if area.keys() - {"pos", "radius", "area"}:
                out[key] = area
        if not out:
            return False
        if any(a.get("kind") for a in out.values()):
            out["text"] = ec["tl63BoundsFailMessage"][r] or ""
            if self.rule_bit(ec, "iRuleBitsetTwo", "ciBS_RULE2_WRONG_WAY_SHARD", r):
                out["shard"] = True
                if ec["tl63WrongWayMessage"][r]:
                    out["wrongWay"] = ec["tl63WrongWayMessage"][r]
            out["bar"] = (not self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_HIDE_HUD", r)
                          or self.rule_bit(ec, "iRuleBitsetTwo", "ciBS_RULE2_FORCE_BOUNDS_TIMER", r))
            out["blip"] = [not self.rule_bit(ec, "iRuleBitset", "ciBS_RULE_HIDE_BLIP_ON_BOUNDS_FAIL", r),
                           not self.rule_bit(ec, "iRuleBitsetThree", "ciBS_RULE3_HIDE_BLIP_ON_BOUNDS_2_FAIL", r)]
        return out

    # Their MC_SET_PED_AND_TRAFFIC_DENSITIES: the menu's choice as a multiplier.
    DENSITY = {0: 0.0, 1: 0.2, 2: 0.5, 3: 1.0, 4: 0.85, 5: 0.1}

    @staticmethod
    def on_mask(mask, r) -> bool:
        return bool((mask & 0xFFFFFFFF) >> r & 1)

    @staticmethod
    def on_rule(ec, field, r) -> bool:
        return bool((ec[field] & 0xFFFFFFFF) >> r & 1)

    def wanted(self, ec, r) -> dict:
        """A rule's police settings (their PROCESS_WANTED_CHANGE_FOR_OBJECTIVE and CURRENT_OBJECTIVE_LOSE_COPS):
        set / add: the wanted level given once the rule's delay is up (their iWantedChange menu value through
        GET_WANTED_CHANGE_FROM_MENU_SELECTION: SET_0..5, UP_1..5, DOWN_1..4; set is -1 for none), force (stars,
        whatever the level was), atMid / aggro (only once the rule is at its midpoint / once an enemy has noticed the
        team on it), fake (stars that bring no police: how many, and its own mid and aggro), noHelis (no police
        helicopters), suppress (no police at all on this rule), lose (the rule waits while the team is
        wanted), endOnLost (the rule ends once they aren't), coop (every team's wanted level counts), cantLose."""
        e = self.script.enums
        change = ec["iWantedChange"][r]
        out = {"set": -1, "add": 0, "force": ec["iWantedForce"][r], "delay": max(ec["iWantedDelay"][r], 0)}
        if e["FMMC_WANTED_RULE_SET_0"] <= change <= e["FMMC_WANTED_RULE_SET_5"]:
            out["set"] = change - e["FMMC_WANTED_RULE_SET_0"]
        elif e["FMMC_WANTED_RULE_UP_1"] <= change <= e["FMMC_WANTED_RULE_UP_5"]:
            out["add"] = change - e["FMMC_WANTED_RULE_UP_1"] + 1
        elif e["FMMC_WANTED_RULE_DOWN_1"] <= change <= e["FMMC_WANTED_RULE_DOWN_4"]:
            out["add"] = -(change - e["FMMC_WANTED_RULE_DOWN_1"] + 1)
        bits = ec["iRuleBitset"][r] & 0xFFFFFFFF
        out["suppress"] = bool((ec["iSurpressWantedBitset"] & 0xFFFFFFFF) >> r & 1)
        out["lose"] = bool((ec["iLoseWantedBitset"] & 0xFFFFFFFF) >> r & 1)
        out["atMid"] = bool((ec["iWantedAtMidBitset"] & 0xFFFFFFFF) >> r & 1)      # (lose: only from the rule's midpoint)
        out["aggro"] = self.on_rule(ec, "iWantedOnAggroBitset", r)
        if ec["iFakeWantedLevel"][r] > 0:
            out["fake"] = {"level": ec["iFakeWantedLevel"][r], "mid": self.on_rule(ec, "iFakeWantedAtMidBitset", r),
                           "aggro": self.on_rule(ec, "iFakeWantedOnAggroBitset", r)}
        out["noHelis"] = self.rule_bit(ec, "iRuleBitsetTwo", "ciBS_RULE2_DISABLE_HELI_RESPONSE", r)
        out["team"] = bool(bits >> e["ciBS_RULE_WANTED_TEAM_OBJ"] & 1)             # a teammate's level holds the text up too
        out["endOnLost"] = bool(bits >> e["ciBS_RULE_WANTED_END_OBJ"] & 1)
        out["coop"] = bool(bits >> e["ciBS_RULE_WANTED_COOP_TEAMS_OBJ"] & 1)
        out["cantLose"] = bool(bits >> e["ciBS_RULE_CANT_LOSE_WANTED"] & 1)
        return out

    def lives_mode(self, options: int) -> str:
        e = self.script.enums
        if options >> e["ciTEAM_LIVES_OPTION"] & 1:
            return "team"
        return "pool" if options >> e["ciALL_LIVES_POOL_OPTION"] & 1 else "player"

    def lives(self) -> dict:
        """Their iPlayerLives menu values (GET_FMMC_MISSION_LIVES_FOR_TEAM): value -> a count, "unlimited", or
        "variable" / "variable2" (once / twice their GET_VARIABLE_NUMBER_OF_TEAM_LIVES, which goes by difficulty)."""
        out = {}
        for value, name in self.names("ciLEGACY__NUMBER_OF_LIVES_").items():
            tail = name[len("ciLEGACY__NUMBER_OF_LIVES_"):]
            if tail == "UNLIMITED":
                out[value] = "unlimited"
            elif tail == "PLAYER_NUMS":
                out[value] = "variable"
            elif tail == "PLAYER_NUMS_2":
                out[value] = "variable2"
            elif tail.split("_")[0].isdigit():
                out[value] = int(tail.split("_")[0])
        return out

    def capture_ms(self, selection) -> int:
        if not hasattr(self, "captures"):
            self.captures = {}
        if selection not in self.captures:
            self.captures[selection] = int(self.script.call("GET_FMMC_CAPTURE_TIME_FROM_SELECTION", selection) or 0)
        return self.captures[selection]

    # A score that depends on who plays, resolved by the server (Rules.score).
    SCORES = {"FMMC_TARGET_SCORE_PLAYER": -1, "FMMC_TARGET_SCORE_PLAYER_HALF": -2, "FMMC_TARGET_SCORE_RULE_ENTITIES": -3}

    def score(self, selection) -> int:
        """Their GET_FMMC_OBJECTIVE_SCORE_LIMIT_FROM_SELECTION: the menu choice as a number, or one of SCORES: as many as
        play on the team, half of them, as many as the rule has entities."""
        for name, value in self.SCORES.items():
            if selection == self.script.enums[name]:
                return value
        if not hasattr(self, "scores"):
            self.scores = {}
        if selection not in self.scores:
            self.scores[selection] = int(self.script.call("GET_FMMC_OBJECTIVE_SCORE_LIMIT_FROM_SELECTION", selection, 1, -1) or 0)
        return self.scores[selection]

    def time_ms(self, selection) -> int:
        if selection is None or selection < 0:
            return 0
        if not hasattr(self, "times"):
            self.times = {}
        if selection not in self.times:
            self.times[selection] = int(self.script.call("GET_FMMC_OBJECTIVE_TIME_FROM_SELECTION", selection) or 0)
        return self.times[selection]

    def fmmc(self) -> dict:
        """Their constants the engine names things by."""
        e = self.script.enums
        return {"version": VERSION, "maxRules": self.max_rules, "priorityIgnore": self.ignore,
                "logic": {v: k for v, k in self.names("FMMC_OBJECTIVE_LOGIC_").items()},
                "spawn": self.names("ciOBJECTIVE_SPAWN_LIMIT_"), "dropOff": self.names("ciFMMC_DROP_OFF_TYPE_"),
                "ruleType": self.names("ciRULE_TYPE_"), "relation": self.names("ciPED_RELATION_SHIP_"),
                "lives": self.lives()}


def rules_table(m: dict) -> None:
    for t, team in enumerate(m["teams"]):
        rows = {}
        for kind in ("peds", "vehicles", "objects", "locations", "playerRules"):
            for i, x in enumerate(m[kind]):
                for pri, logic in x["chain"][t]:
                    rows.setdefault(pri, []).append(f"{kind[:-1]} {i} {LOGIC.get(logic, logic)}")
        print(f"== team {t}: {team['rules']} rules, start {team['start']}")
        for r in range(team["rules"]):
            print(f"  {r:2} {team['text'][r]!r:60} {', '.join(rows.get(r, ['-']))}")


LOGIC = {}


def heists(rs: dict) -> None:
    """pd_heist's data: the strands, delays and tunables as their code gave them, what each mission's pay is worked
    out from, and (server only, for the dev check) every payout answer of theirs."""
    missions = {}
    for kind in ("finale", "setup"):
        for m in rs["payouts"][kind]:
            missions[m["root"]] = {"name": m["name"], "finale": kind == "finale", "cashValue": m["cashValue"],
                                   "prepCutPercent": m["prepCutPercent"], "criticalPlayers": m["criticalPlayers"]}
    for strand in rs["strands"]:
        missions[strand["root"]]["heist"] = strand["root"]
        for setup in strand["setups"]:
            missions[setup["root"]]["heist"] = strand["root"]
    out = {"version": VERSION, "order": rs["order"], "strands": rs["strands"], "delays": rs["delays"],
           "tunables": rs["tunables"], "missions": missions}
    HEIST_DATA.mkdir(parents=True, exist_ok=True)
    (HEIST_DATA / "heists.json").write_bytes((json.dumps(out, separators=(",", ":")) + "\n").encode("utf-8"))
    grid = {kind: [{k: m[k] for k in ("name", "root", "rows")} for m in rs["payouts"][kind]] for kind in ("finale", "setup")}
    (HEIST_DATA / "payout_grid.json").write_bytes((json.dumps(grid, separators=(",", ":")) + "\n").encode("utf-8"))


PHOTOS_IN = HERE / "raw" / "cloud" / "photos"
PHOTOS_OUT = RESOURCE.parent / "pd_heist" / "photos"


def photos(published: dict) -> None:
    """The board's pictures: each mission's photo from their cloud (cloud.py photos, by published ID), decoded and
    written again by Pillow (nothing downloaded is shipped as it came) as pd_heist/photos/<root id>.jpg. The board
    makes a runtime texture of each (their DOWNLOAD_PHOTO_FOR_FMMC_LITE's texture)."""
    from PIL import Image
    PHOTOS_OUT.mkdir(parents=True, exist_ok=True)
    for root, pub in sorted(published.items()):
        src = PHOTOS_IN / f"{pub}.jpg"
        if not src.exists():
            print(f"no photo for {root} ({pub})")
            continue
        with Image.open(src) as im:
            im = im.convert("RGB")
            if im.size != (320, 180):
                im = im.resize((320, 180), Image.LANCZOS)
            im.save(PHOTOS_OUT / f"{root}.jpg", "JPEG", quality=90)


def main() -> None:
    builder = Builder()
    LOGIC.update({v: k.replace("FMMC_OBJECTIVE_LOGIC_", "") for v, k in builder.fmmc()["logic"].items()})
    paths = sorted((HERE / "missions").glob("*.json.gz"))
    if len(sys.argv) > 2 and sys.argv[1] == "rules":
        rules_table(builder.mission(HERE / "missions" / f"{sys.argv[2]}.json.gz"))
        return
    (DATA / "missions").mkdir(parents=True, exist_ok=True)
    (DATA / "fmmc.json").write_bytes((json.dumps(builder.fmmc(), indent=1) + "\n").encode("utf-8"))
    heists(json.loads((HERE / "rs_heists.json").read_text(encoding="utf-8")))
    published = {}
    for path in paths:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            head = json.load(f)
        published[head["root"]] = head["published"]
    photos(published)
    for path in paths:
        m = builder.mission(path)
        out = DATA / "missions" / f"{m['root']}.json"
        out.write_bytes((json.dumps(m, separators=(",", ":")) + "\n").encode("utf-8"))
        print(f"{m['name']:28} {m['root']}: {len(m['teams'])} teams, {len(m['peds'])} peds, {len(m['vehicles'])} vehicles, "
              f"{len(m['locations'])} locations, {out.stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
