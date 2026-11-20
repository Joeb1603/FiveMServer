"""The heists' data that isn't in their mission files, asked of Rockstar's own code (no client, no network).

    python tools/heist/rockstar.py all                 everything below -> rs_heists.json
    python tools/heist/rockstar.py probe NAME [args]   call one of their functions (after loading the Fleeca finale)

What it records, per heist (their net_heists_hardcoded.sch, run with the finale's mission loaded through fmmc.py):
  - the strand: its enum, flow value and the next one (the order Lester offers them), title, help after his call
  - Lester's calls: the root that offers the heist and the one after it is done (block LCAU, speaker 3; their
    Maintain_MP_Heist_Stage_Request_Comms / Maintain_Heist_Completion_Phonecall_Request_Comms)
  - the delay before the next heist is offered (Get_Required_Initial_Delay_Between_Heists), by completions
  - mocap names (intro, finale, mid-strand...) and participants, which board levels play the mid-strand cutscene
  - the entry fee, whether the leader pays it (Fleeca is free the first time), the total reward their board shows
  - the setups (the finale's own sPlanningMissions: root, board level, variant group; their board picks one of a group
    at random, Choose_Prep_Mission_Variations_To_Play_From_Downloaded_Data)
and the payout grid: their CALCULATE_HEIST_FINALE_CASH_REWARD and CALCULATE_HEIST_PREP_CASH_REWARD for every mission
over difficulty, pass or fail, leader or crew, first play or replay, cut, cash dropped and time, as the game calls them.
The tunables they read are recorded at their script defaults (Reset_All_Tunables_To_Script_Defaults).
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import fmmc  # noqa: E402
from fmmc import Struct, Sym, Typed  # noqa: E402

OUT = HERE / "rs_heists.json"
CUTS = (15, 25, 55, 60, 70)                     # the cuts asked about (their board: 15 minimum, 70 maximum)
DROPPED = (0, 50000)                            # cash dropped during the finale (their iCashDropped)
FAIL_MINUTES = (1, 3, 5, 8, 10, 15, 20, 30, 45, 60, 120)
REPAIRS = (0, 1000, 20000)                      # a setup's vehicle repair cost (their iHeistVehRepairCost)
DIFFICULTIES = ("DIFF_EASY", "DIFF_NORMAL", "DIFF_HARD")
MOCAPS = {"intro": (True, False, False, False, False), "finale": (False, True, False, False, False),
          "postFinale": (False, False, True, False, False), "midStrand": (False, False, False, True, False),
          "introTutorial": (True, False, False, False, True), "finaleTutorial": (False, True, False, False, True)}


class Recording(Typed):
    """A typed struct that notes every field read (which tunables their functions use)."""

    def __getitem__(self, key):
        self._read.add(fmmc.Lazy.fold(key))
        return super().__getitem__(key)


class Heists:
    def __init__(self):
        self.list = json.loads((HERE / "raw" / "cloud" / "list.json").read_text(encoding="utf-8"))
        self.stats = {}
        self.leader = True
        self.tunables_read = set()

    # ---- an interpreter with one mission loaded -------------------------------------------------------------------

    def loaded(self, published: str):
        script = fmmc.new_script()
        script.natives.update(self.natives(script))
        fmmc.load(fmmc.mission_path(published), script)
        tunables = script.globals["g_sMPTunables"]
        tunables.__class__ = Recording                     # from here on, note what is read
        tunables._read = self.tunables_read
        return script

    def natives(self, script) -> dict:
        def stat(s, v, c):
            return self.stats.get(v[0], 0)

        def const(value):
            return lambda s, v, c: value

        return {
            "GET_MP_INT_CHARACTER_STAT": stat, "GET_MP_BOOL_CHARACTER_STAT": lambda s, v, c: bool(self.stats.get(v[0])),
            # A heist run as the game calls the payout: this player leader or not, no quick restart, no GTA+.
            "GET_HEIST_AM_I_HEIST_LEADER_GLOBAL": lambda s, v, c: self.leader,
            "IS_THIS_A_QUICK_RESTART_JOB": const(False), "CAN_PLAYER_ACCESS_HEIST_MEMBERSHIP_REWARDS": const(False),
            "GET_STRAND_ROOT_CONTENT_ID_HASH": const(0), "NETWORK_ACCESS_TUNABLE_INT_HASH": const(False),
            "NETWORK_ACCESS_TUNABLE_FLOAT_HASH": const(False), "NETWORK_ACCESS_TUNABLE_BOOL_HASH": const(False),
            "GET_PLAYER_INDEX": const(0), "GET_RANDOM_INT_IN_RANGE": lambda s, v, c: v[0],
        }

    def completed(self, script, root_hash: int, times: int) -> None:
        """Their strand stats as after `times` completions of this heist (as leader and as crew)."""
        e = script.enums
        self.stats = {e["MP_STAT_HEIST_SAVED_STRAND_0"]: root_hash, e["MP_STAT_HEIST_SAVED_STRAND_0_L"]: times,
                      e["MP_STAT_HEIST_SAVED_STRAND_0_M"]: times}

    # ---- the strands --------------------------------------------------------------------------------------------

    def strand(self, published: str) -> dict:
        script = self.loaded(published)
        g = script.globals["g_FMMC_STRUCT"]
        h = g["iRootContentIDHash"]
        call = script.call
        self.completed(script, h, 0)
        flow = call("Get_Heist_Strand_Flow_Value_From_Finale_Hash_RCID", h)
        setups = []
        for n in sorted(k for k in g["sPlanningMissions"] if isinstance(k, int)):
            p = g["sPlanningMissions"][n]
            if p["tlID"]:
                setups.append({"root": str(p["tlID"]), "level": p["iLevel"], "variant": p["iVar"]})
        out = {
            "name": self.list[published]["name"], "root": script.root, "published": published, "hash": h,
            "strand": self.enum_name(script, "MP_HEIST_STRAND", call("GET_CURRENT_HEIST_STRAND", h)),
            "flow": flow, "nextFlow": call("Get_Next_Heist_Flow_Progression_Value", flow),
            "title": str(call("Get_Heist_Hardcoded_Title_TextLabel", h) or ""),
            "helpAfterCall": str(call("Get_Heist_Help_Text_After_Call", h) or ""),
            "callOffer": str(call("Get_Phonecall_RootID_For_Triggering_Heist", h) or ""),
            "callDone": str(call("Get_Phonecall_RootID_For_Heist_Completion_Phonecall", h) or ""),
            "mocap": {k: str(call("TEMP_Get_Mocap_Name_From_FinaleRCID_Hash", h, *flags) or "") for k, flags in MOCAPS.items()},
            "mocapParticipants": call("TEMP_Get_Mocap_Participant_Number_From_FinaleRCID_Hash", h),
            "midStrandCutsceneLevels": [lv for lv in range(4) if call("DOES_HEIST_REQUIRE_MID_STRAND_CUTSCENE", h, lv)],
            "setupCount": call("TEMP_GET_CURRENT_HEIST_STRAND_SETUP_MSSION_COUNT", h),
            "entryFee": call("GET_HEIST_ENTRY_FEE_FROM_ROOT_CONTENT_ID", h),
            "feeFirstTime": call("CALCULATE_HEIST_STRAND_ENTRY_FEE", 0, h),
            "totalReward": call("GET_HEIST_TOTAL_REWARD", h),
            "cashReward": {"index": g["iCashReward"], "value": call("GET_CASH_VALUE_FROM_CREATOR", g["iCashReward"]),
                           "board": call("GET_CASH_VALUE_FROM_CREATOR", g["iCashReward"], True)},
            "eliteChallengeReward": g["iHeistEliteChallengeReward"],
            "setups": setups,
        }
        self.completed(script, h, 1)
        out["feeAfterFirst"] = call("CALCULATE_HEIST_STRAND_ENTRY_FEE", 0, h)
        out["unknown"] = dict(script.unknown)
        return out

    def delays(self, strands: list) -> list:
        """Their delay before the next heist's call, for each heist being next, never done or done as leader."""
        script = self.loaded(strands[0]["published"])
        e, rows = script.enums, []
        for s in strands:
            for times in (0, 1):
                self.stats = {e["MP_STAT_CURRENT_HEIST_STRAND"]: s["flow"], e["MP_STAT_HEIST_SAVED_STRAND_0"]: s["hash"],
                              e["MP_STAT_HEIST_SAVED_STRAND_0_L"]: times, e["MP_STAT_HEIST_SAVED_STRAND_0_M"]: times}
                rows.append({"next": s["strand"], "completedAsLeader": times,
                             "delayMs": script.call("Get_Required_Initial_Delay_Between_Heists", False)})
        rows.append({"quickRetryMs": script.call("Get_Heist_Quick_Retry_Initial_Delay")})
        return rows

    # ---- the payouts ---------------------------------------------------------------------------------------------

    def payouts(self, published: str, finale: bool) -> dict:
        script = self.loaded(published)
        g = script.globals["g_FMMC_STRUCT"]
        h, e = g["iRootContentIDHash"], script.enums
        celebration = script.globals["g_TransitionSessionNonResetVars"]
        rows = []
        for diff in DIFFICULTIES:
            g["iDifficulity"] = e[diff]
            if finale:
                for leader in (True, False):
                    for times in (1, 2):               # their stat already counts this run
                        for cut in CUTS:
                            for dropped in DROPPED:
                                self.leader = leader
                                self.completed(script, h, times)
                                celebration["iHeistCutPercent"] = cut
                                cash = script.call("CALCULATE_HEIST_FINALE_CASH_REWARD", True, True, 600000, 0, True, 0, dropped)
                                c = celebration["sGlobalCelebrationData"]
                                rows.append({"difficulty": diff, "pass": True, "leader": leader, "replay": times > 1,
                                             "cut": cut, "dropped": dropped, "cash": cash, "maximumTake": c["iMaximumTake"],
                                             "actualTake": c["iActualTake"], "myTake": c["iMyTake"]})
                for minutes in FAIL_MINUTES:
                    self.leader, celebration["iHeistCutPercent"] = True, 55
                    self.completed(script, h, 1)
                    cash = script.call("CALCULATE_HEIST_FINALE_CASH_REWARD", False, True, minutes * 60000, 0, True, 0, 0)
                    rows.append({"difficulty": diff, "pass": False, "minutes": minutes, "cash": cash})
            else:
                for leader in (True, False):
                    for times in (0, 1):
                        for repair in REPAIRS:
                            self.leader = leader
                            self.completed(script, h, times)
                            cash = script.call("CALCULATE_HEIST_PREP_CASH_REWARD", True, 600000, repair, 0, True, 0)
                            rows.append({"difficulty": diff, "pass": True, "leader": leader, "completedBefore": times > 0,
                                         "repair": repair, "cash": cash})
                for minutes in FAIL_MINUTES:
                    self.leader = False
                    self.completed(script, h, 0)
                    cash = script.call("CALCULATE_HEIST_PREP_CASH_REWARD", False, minutes * 60000, 0, 0, True, 0)
                    rows.append({"difficulty": diff, "pass": False, "leader": False, "minutes": minutes, "cash": cash})
        # What a port of the two functions needs besides the tunables: the take their cash index stands for, the
        # setup's percentage of it, and the player count their trip-skip cost is multiplied by.
        return {"name": self.list[published]["name"], "root": script.root, "cashReward": g["iCashReward"],
                "cashValue": script.call("GET_CASH_VALUE_FROM_CREATOR", g["iCashReward"]),
                "prepCutPercent": script.call("GET_HEISTS_PREP_MISSION_PERCENTAGE_CUT_VALUE", g["iCashReward"]),
                "criticalPlayers": sum(g["iCriticalMinimumForTeam"][t] for t in range(e["FMMC_MAX_TEAMS"])),
                "rows": rows, "unknown": dict(script.unknown)}

    @staticmethod
    def enum_name(script, enum: str, value) -> str:
        rows = script.index.db.execute("SELECT d.name FROM defs d WHERE d.kind = 'MEMBER' AND d.enum LIKE ?",
                                       (enum + ":%",)).fetchall()
        for (name,) in rows:
            if script.enums.get(name) == value:
                return name
        return str(value)

def tunables(read: set) -> dict:
    """Every tunable their heist functions and payouts read, at its script default."""
    script = fmmc.new_script()
    t = script.globals["g_sMPTunables"]
    return {t.spelling(k): fmmc.plain(t[k]) for k in sorted(read)
            if not isinstance(t[k], Struct) or isinstance(t[k], fmmc.Vec)}


def job(args):
    """One piece of work in its own process: ("strand" | "finale" | "setup", published ID)."""
    kind, published = args
    heists = Heists()
    result = heists.strand(published) if kind == "strand" else heists.payouts(published, kind == "finale")
    return kind, result, heists.tunables_read


def main() -> None:
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    heists = Heists()
    finales = sorted((p for p, r in heists.list.items() if r["type"] == "Heist"), key=lambda p: heists.list[p]["name"])
    if cmd == "probe":
        script = heists.loaded(next(p for p in finales if heists.list[p]["name"] == "The Fleeca Job"))
        args = [json.loads(a) if a[:1] in "-0123456789tf[" else a for a in sys.argv[3:]]
        print(json.dumps(fmmc.plain(script.call(sys.argv[2], *args)), indent=1), dict(script.unknown))
        return
    if cmd != "all":
        sys.exit(__doc__)
    from concurrent.futures import ProcessPoolExecutor
    setups = [p for p, r in sorted(heists.list.items(), key=lambda kv: kv[1]["name"]) if r["type"] == "HeistPrep"]
    work = [("strand", p) for p in finales] + [("finale", p) for p in finales] + [("setup", p) for p in setups]
    results, read = {"strand": [], "finale": [], "setup": []}, set()
    with ProcessPoolExecutor(max_workers=8) as pool:
        for kind, result, seen in pool.map(job, work):
            results[kind].append(result)
            read |= seen
    strands = results["strand"]
    by_flow = {s["flow"]: s for s in strands}
    order, flow = [], min(by_flow)
    while flow in by_flow and len(order) < len(strands):
        order.append(by_flow[flow]["strand"])
        flow = by_flow[flow]["nextFlow"]
    out = {"order": order, "strands": sorted(strands, key=lambda s: order.index(s["strand"]) if s["strand"] in order else 99),
           "delays": heists.delays(strands),
           "payouts": {"finale": results["finale"], "setup": results["setup"]}}
    out["tunables"] = tunables(read | heists.tunables_read)
    OUT.write_bytes((json.dumps(out, indent=1) + "\n").encode("utf-8"))
    for s in out["strands"]:
        print(f"{s['strand']:24} {s['name']:26} flow {s['flow']} -> {s['nextFlow']}  call {s['callOffer']}/{s['callDone']}  "
              f"fee {s['entryFee']} (first {s['feeFirstTime']})  reward {s['totalReward']}  setups {len(s['setups'])}  "
              f"mocap {s['mocap']['intro']}/{s['mocap']['finale']}  unknown {s['unknown']}")
    print("order:", " -> ".join(order))
    print("wrote", OUT.relative_to(fmmc.ROOT))


if __name__ == "__main__":
    main()
