"""Ask Rockstar's own phone and internet scripts what GTA Online's phone and websites show.

    python tools/phone/rockstar.py all        both of the below
    python tools/phone/rockstar.py phone      the home screen's apps, the settings lists (themes, wallpapers,
                                              ringtones...), the phone's positions: rs_phone.json
    python tools/phone/rockstar.py web        per website, what their script sends the browser movie (vehicle
                                              prices, property listings, Eyefind), which page changes are a
                                              purchase, and what their failure path sends: rs_web.json
    python tools/phone/rockstar.py probe NAME [args]   call one of their functions and print what it gives

Nothing is copied from the source (stuff-for-claude/GTAV Source, not part of the repo):
tools/clothing/rscript.py runs their functions as they are, and every scaleform method call they make is
recorded with its typed parameters, so the browser can send the movie exactly what Online sends.
Run as GTA Online (NETWORK_IS_GAME_IN_PROGRESS) with the tunables' defaults, a fresh character who owns
nothing, everything unlocked (no rank locks), and no PC game-server catalogue (no basket system: prices
come from their own tables). A purchase is run with the game server's session not ready, so their own
code takes its "you may not purchase this at this time" path.
"""
import importlib.util
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rscript  # noqa: E402
from rscript import Struct, Sym, Vec, as_vec  # noqa: E402


def _load(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


tattoo = _load("tattoo_rockstar", HERE.parent / "tattoo" / "rockstar.py")
carmod = tattoo.carmod

WEB_PUBLIC = "singleplayer/include/public/website_public.sch"
WEB_PRIVATE = "singleplayer/include/private/website_private.sch"
APP_INTERNET = "singleplayer/scripts/web/appInternet.sc"
CELL_PRIVATE = "singleplayer/include/private/cellphone_private.sch"
CELL_PUBLIC = "singleplayer/include/public/cellphone_public.sch"
CELL_MOVEMENT = "singleplayer/include/private/cellphone_movement.sch"
CHARSHEET = "singleplayer/include/public/charsheet_public.sch"
APP_SETTINGS = "singleplayer/scripts/cellphone/appSettings.sc"
MP_OWNER = 3                            # CHAR_MULTIPLAYER: the phone owner GTA Online's settings rows are for
FILES = [WEB_PUBLIC, WEB_PRIVATE, APP_INTERNET,
         "shared/include/public/vehicle_public.sch",
         "singleplayer/include/private/website_lfi.sch",
         CELL_PRIVATE, CELL_PUBLIC, CELL_MOVEMENT, CHARSHEET, APP_SETTINGS,
         "multiplayer/include/public/net_include.sch",
         "multiplayer/include/public/net_realty_submarine.sch",
         "multiplayer/include/public/net_realty_hacker_truck.sch",
         "multiplayer/include/public/Reward_Unlocks.sch",
         "multiplayer/include/public/net_property_sections_armory_truck_data.sch",
         "multiplayer/include/public/net_realty_armory_aircraft.sch",
         "multiplayer/include/public/net_cash_transactions.sch",
         "multiplayer/include/public/net_realty_defunct_base.sch",
         "multiplayer/include/public/net_realty_details.sch",
         "multiplayer/include/public/net_realty_new.sch",
         "multiplayer/include/public/net_realty_arcade.sch",
         "multiplayer/include/public/net_realty_arena_garage.sch",
         "multiplayer/include/public/net_realty_autoShop_Property.sch",
         "multiplayer/include/public/net_realty_business_hub.sch",
         "multiplayer/include/public/net_realty_casino.sch",
         "multiplayer/include/public/net_realty_fixerHQ.sch",
         "multiplayer/include/public/net_realty_hangar.sch",
         "multiplayer/include/public/net_realty_nightclub.sch",
         "multiplayer/include/public/net_simple_interior_bunker.sch",
         "multiplayer/include/public/net_simple_interior_common.sch",
         "multiplayer/include/public/net_simple_interior_business_hub.sch",
         "multiplayer/include/public/net_simple_interior_defunct_base.sch",
         "multiplayer/include/public/net_simple_interior_fixer_HQ.sch",
         "multiplayer/include/public/net_simple_interior_hangar.sch",
         "multiplayer/include/public/freemode/net_gang_boss_common.sch",
         "multiplayer/include/public/net_app_public.sch",
         "multiplayer/include/public/net_mission_joblist.sch",
         "core/common/script_maths.sch"]
ENUM_FILES = tattoo.ENUM_FILES + ["singleplayer/include/globals/website_globals.sch",
                                  "singleplayer/include/globals/website_globals_TU.sch",
                                  "singleplayer/include/globals/cellphone_globals.sch",
                                  "shared/include/globals_tu/cellphone_globals_TU.sch",
                                  "core/game/flow/flow_commands_enums_GAME.sch",
                                  WEB_PUBLIC, CELL_PRIVATE]
MOVIE = 7                               # the browser movie's handle, as their code holds it
CLOUD_TIME = 1893456000                 # 2030-01-01: past every timed release of theirs
RANK = 8000                             # rank locks never show: everything is unlocked here
PAGES = 320                             # page numbers asked about on each vehicle site
ZONE = "PD_ZONE"                        # stands in for the player's zone label (the browser puts the real one)
WEATHERS = ["EXTRASUNNY", "CLEAR", "NEUTRAL", "SMOG", "FOGGY", "OVERCAST", "CLOUDS", "CLEARING", "RAIN",
            "THUNDER", "SNOW", "BLIZZARD", "SNOWLIGHT", "XMAS", "HALLOWEEN"]

# The property sites and the procedure their browser fills each with on its pages 1 and 2
# (DO_STATIC_SITE_CHECKS / DO_STATIC_SITE_CHANGE_TRIGGERS in appInternet.sc).
PROPERTY_SITES = {"WWW_DYNASTY8REALESTATE_COM": ("POPULATE_MP_PROPERTY_SITE_PIN_MAP", False),
                  "WWW_DYNASTY8EXECUTIVEREALTY_COM": ("POPULATE_MP_EXEC_PROPERTY_SITE_PIN_MAP", True),
                  "FORECLOSURES_MAZE_D_BANK_COM": ("POPULATE_MP_BIKER_PROPERTY_SITE_PIN_MAP", True),
                  "WWW_ARENAWAR_TV": ("POPULATE_MP_ARENA_PROPERTY_SITE_PIN_MAP", True),
                  "WWW_THEDIAMONDCASINOANDRESORT_COM": ("POPULATE_MP_CASINO_PROPERTY_SITE_PIN_MAP", True)}

# Their purchase procedure for each kind of property the property sites sell, with one property of that
# kind (their failure text and page depend on the kind only).
PROPERTY_KINDS = {
    "apartment": ("BUY_MP_PROPERTY_FROM_WEBSITE", "PROPERTY_HIGH_APT_1"),
    "office": ("BUY_MP_PROPERTY_FROM_WEBSITE", "PROPERTY_OFFICE_1"),
    "officegarage": ("BUY_MP_OFFICE_GARAGE_FROM_WEBSITE", None),
    "fixerhq": ("BUY_MP_FIXER_HQ_FROM_WEBSITE", 1),
    "clubhouse": ("BUY_MP_PROPERTY_FROM_WEBSITE", "PROPERTY_CLUBHOUSE_1_BASE_A"),
    "bunker": ("BUY_MP_FACTORY_FROM_WEBSITE", "FACTORY_ID_BUNKER_1"),
    "hangar": ("BUY_MP_HANGAR_FROM_WEBSITE", 1),
    "base": ("BUY_MP_DEFUNCT_BASE_FROM_WEBSITE", 1),
    "nightclub": ("BUY_MP_NIGHTCLUB_FROM_WEBSITE", 1),
    "arcade": ("BUY_MP_ARCADE_FROM_WEBSITE", 1),
    "autoshop": ("BUY_MP_AUTO_SHOP_FROM_WEBSITE", 1),
    "arenagarage": ("BUY_MP_ARENA_GARAGE_FROM_WEBSITE", 1),
    "casinoapt": ("BUY_MP_CASINO_APT_FROM_WEBSITE", 1),
    "casinomembership": ("BUY_MP_CASINO_MEMBERSHIP_FROM_WEBSITE", None),
}

# The vehicle sites their price function handles (UPDATE_VEHICLE_SITE_PRICES_MP).
VEHICLE_SITES = ["WWW_LEGENDARYMOTORSPORT_NET", "WWW_SOUTHERNSANANDREASSUPERAUTOS_COM",
                 "WWW_WARSTOCK_D_CACHE_D_AND_D_CARRY_COM", "WWW_ELITASTRAVEL_COM", "WWW_DOCKTEASE_COM",
                 "WWW_PANDMCYCLES_COM", "WWW_BENNYSORIGINALMOTORWORKS_COM", "WWW_ARENAWAR_TV"]


def vec(value) -> list:
    v = as_vec(value)
    return [round(v["x"], 4), round(v["y"], 4), round(v["z"], 4)] if v is not None else [0.0, 0.0, 0.0]


class Recorder:
    """The scaleform method calls their code makes, with typed parameters:
    ["i", 5] int, ["f", 1.0] float, ["b", true] bool, ["l", "LABEL", [components]] a text label (the
    movie gets the game text, with substrings / numbers put into it), ["p", "text"] player-name string
    (also how they pass texture names), ["t", "txd"] texture name string, ["s", "text"] literal string,
    ["w", "URL_CONST"] a website. A few entries are not movie methods but things their code did along the
    way: GO_TO_WEBSITE (a page change it queued), PLAY_SOUND_FRONTEND, REQUEST_ADDITIONAL_TEXT."""

    def __init__(self):
        self.calls = None
        self.current = None
        self.text = None

    def start(self):
        self.calls = []

    def stop(self) -> list:
        calls, self.calls = self.calls or [], None
        return calls

    def natives(self) -> dict:
        def begin(script, v, c):
            if self.calls is not None:
                self.current = [str(v[1]), []]
            return True

        def end(script, v, c):
            if self.calls is not None and self.current is not None:
                self.calls.append(self.current)
            self.current = None
            return 0

        def param(kind, convert):
            def answer(script, v, c):
                if self.current is not None:
                    self.current[1].append([kind, convert(v[0])])
                return 0
            return answer

        def label_param(script, v, c):          # SCALEFORM_MOVIE_METHOD_ADD_PARAM_STRING: a text label
            if self.current is not None:
                self.current[1].append(["l", "" if v[0] in (None, 0) else str(v[0]), []])
            return 0

        def text_begin(script, v, c):
            self.text = [str(v[0]), []]
            return 0

        def component(kind, convert):
            def answer(script, v, c):
                if self.text is not None:
                    self.text[1].append([kind, convert(v[0])])
                return 0
            return answer

        def text_end(script, v, c):
            if self.current is not None and self.text is not None:
                self.current[1].append(["l", self.text[0], self.text[1]])
            self.text = None
            return 0

        def as_int(x):
            return int(x) if isinstance(x, (int, float)) and not isinstance(x, bool) else 0

        def as_float(x):
            return float(x) if isinstance(x, (int, float)) else 0.0

        return {
            "BEGIN_SCALEFORM_MOVIE_METHOD": begin, "END_SCALEFORM_MOVIE_METHOD": end,
            "END_SCALEFORM_MOVIE_METHOD_RETURN_VALUE": lambda s, v, c: end(s, v, c) or 1,
            "SCALEFORM_MOVIE_METHOD_ADD_PARAM_INT": param("i", as_int),
            "SCALEFORM_MOVIE_METHOD_ADD_PARAM_FLOAT": param("f", as_float),
            "SCALEFORM_MOVIE_METHOD_ADD_PARAM_BOOL": param("b", bool),
            "SCALEFORM_MOVIE_METHOD_ADD_PARAM_PLAYER_NAME_STRING": param("p", str),
            "SCALEFORM_MOVIE_METHOD_ADD_PARAM_PLAYER_NAME": param("p", str),
            "SCALEFORM_MOVIE_METHOD_ADD_PARAM_TEXTURE_NAME_STRING": param("t", str),
            "SCALEFORM_MOVIE_METHOD_ADD_PARAM_LITERAL_STRING": param("s", str),
            "SCALEFORM_MOVIE_METHOD_ADD_PARAM_STRING": label_param,
            "BEGIN_TEXT_COMMAND_SCALEFORM_STRING": text_begin, "END_TEXT_COMMAND_SCALEFORM_STRING": text_end,
            "END_TEXT_COMMAND_UNPARSED_SCALEFORM_STRING": text_end,
            "ADD_TEXT_COMPONENT_INTEGER": component("i", as_int),
            "ADD_TEXT_COMPONENT_FLOAT": component("f", as_float),
            "ADD_TEXT_COMPONENT_SUBSTRING_TEXT_LABEL": component("l", str),
            "ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME": component("p", str),
            "ADD_TEXT_COMPONENT_SUBSTRING_LITERAL_STRING": component("p", str),
            "ADD_TEXT_COMPONENT_SUBSTRING_WEBSITE": component("w", str),
            "ADD_TEXT_COMPONENT_FORMATTED_INTEGER": component("i", as_int),
            "IS_SCALEFORM_MOVIE_METHOD_RETURN_VALUE_READY": lambda s, v, c: True,
            "GET_SCALEFORM_MOVIE_METHOD_RETURN_VALUE_INT": lambda s, v, c: 0,
        }


# Each app's first screen: its script and the procedures its start-up runs to draw it (with arguments).
APP_SCREENS = {
    "contacts": ("singleplayer/scripts/cellphone/appContacts.sc", [("Place_MP_Names_in_ContactSlots", [])]),
    "texts": ("singleplayer/scripts/cellphone/appTextMessage.sc",
              [("Place_Existing_Messages_In_Slots", []), ("Reinitialise_Text_Main_Screen", [])]),
    "email": ("singleplayer/scripts/cellphone/appMPEmail.sc",
              [("Place_Existing_Messages_In_Slots", []), ("Reinitialise_Text_Main_Screen", [])]),
    "joblist": ("multiplayer/scripts/cellphone/appMPJobListNEW.sc", [("Display_JobList_Screen", [True, False, True])]),
    "quickjob": ("multiplayer/scripts/cellphone/appJIPMP.sc", [("Display_First_QuickMatch_Screen", [])]),
    "boss": ("multiplayer/scripts/cellphone/appMPBossAgency.sc", [("Display_Boss_Agency_Screen", [False])]),
    "settings": (APP_SETTINGS, [("@online", []), ("Place_Names_in_SettingSlots", [])]),
}
# The Settings app's start-up block that turns the unused Profile row into Snapmatic quick-launch in Online.
SETTINGS_ONLINE = (r"^\s*IF g_bInMultiplayer\s*//New block using unused PROFILE", r"^\s*$")


class Phone:
    def __init__(self, first=None):
        self.recorder = Recorder()
        self.buying = False
        self.weather, self.day, self.variation = "CLEAR", 0, 0
        path = HERE / "raw" / "vehicles.json"
        dump = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        self.dlc = dump.get("dlc", [])                       # the game's DLC vehicle list, in its order
        self.locked = {e["lock"] for e in self.dlc if e.get("locked")}
        # Their code names models (MODEL_NAMES); the dump has hashes: every name their vehicle files use, by hash.
        self.model_names = {}
        for rel in (WEB_PUBLIC, "shared/include/public/vehicle_public.sch"):
            for name in set(re.findall(r"[A-Z][A-Z0-9_]{2,}", (rscript.SOURCE / rel).read_text(encoding="latin-1"))):
                self.model_names.setdefault(rscript.signed_hash(name.lower()), name)
        firsts = [first] if isinstance(first, str) else list(first or [])
        files = firsts + FILES      # an app's own functions win over same-named ones
        self.script = tattoo.TattooScript(files, ENUM_FILES + files, self.natives())
        self.enums = self.script.enums
        self.script.resolve_consts(ENUM_FILES + FILES)
        for rel in ENUM_FILES + FILES:
            text = (rscript.SOURCE / rel).read_text(encoding="latin-1")
            for name, value in re.findall(r"^\s*(?:CONST_FLOAT|TWEAK_FLOAT)\s+(\w+)\s+(-?\d*\.?\d+)", text, re.M):
                self.enums.setdefault(name, float(value))
        self.enum_counts = carmod.enum_counts(ENUM_FILES + FILES)
        self.script.script_globals.update(carmod.script_level_names(APP_INTERNET))
        self.script.script_globals.update(carmod.script_level_names(APP_SETTINGS))
        for rel in firsts:
            self.script.script_globals.update(carmod.script_level_names(rel))
        self.script.script_globals.update({"This_Cellphone_Owner_Settings_ListContents", "mpProperties", "GlobalplayerBD", "GlobalplayerBD_FM", "MPGlobals",
                                           "MPGlobalsAmbience", "GlobalServerBD", "GlobalplayerBD_FM_3"})
        tattoo.Tattoos.load_tunables(self)
        _load("barber_rockstar", HERE.parent / "barber" / "rockstar.py").Barber.load_tunable_arrays(self)
        self.script.globals["g_bInMultiplayer"] = True
        self.script.globals["g_iWebsitePriceRankOverride"] = 0
        self.script.globals["g_Cellphone"] = Struct(PhoneOwner=MP_OWNER)    # the Online phone's owner

    call = tattoo.Tattoos.call
    run = tattoo.Tattoos.run
    ref = staticmethod(tattoo.Tattoos.ref)
    enum_name = tattoo.Tattoos.enum_name
    fragment = tattoo.Tattoos.fragment

    def natives(self) -> dict:
        natives = tattoo.Tattoos.natives(self)

        def const(value):
            return lambda script, v, c: value

        def dlc_model(script, v, c):
            if not 0 <= v[0] < len(self.dlc):
                return Sym("DUMMY_MODEL_FOR_SCRIPT")
            e = self.dlc[v[0]]
            return Sym(self.model_names.get(e["hash"], e["model"]))

        def dlc_data(script, v, c):
            if not 0 <= v[0] < len(self.dlc) or c[1] is None:
                return False
            e = self.dlc[v[0]]
            c[1].set(Struct(m_lockHash=e["lock"], m_nameHash=e["name"], m_cost=e["cost"], m_textLabel=e["label"]))
            return True

        natives.update(self.recorder.natives())
        natives.update(self.browser_natives())
        natives.update({
            # A fresh Online character: owns nothing, no stats, any rank, no PC catalogue.
            "GET_PLAYER_RANK": const(RANK), "GET_FM_RANK_FROM_XP_VALUE": const(RANK),
            "GET_PACKED_STAT_INT": const(0), "GET_PACKED_STAT_BOOL": const(False),
            "GET_MP_INT_CHARACTER_STAT": const(0), "GET_MP_FLOAT_CHARACTER_STAT": const(0.0),
            "GET_MP_BOOL_CHARACTER_STAT": const(False), "GET_MP_INT_PLAYER_STAT": const(0),
            "GET_MP_BOOL_PLAYER_STAT": const(False),
            "NET_GAMESERVER_USE_SERVER_TRANSACTIONS": const(False),
            "SHOULD_SHOP_SCRIPT_USE_BASKET_SYSTEM": const(False),
            "IS_DLC_PRESENT": const(True), "IS_SC_COMMUNITY_MEMBERSHIP_ACTIVE": const(False),
            "IS_PLAYSTATION_PLATFORM": const(False), "IS_XBOX_PLATFORM": const(False),
            "IS_PC_VERSION": const(True), "IS_DURANGO_VERSION": const(False), "IS_ORBIS_VERSION": const(False),
            "IS_PROSPERO_VERSION": const(False), "IS_SCARLETT_VERSION": const(False),
            "GET_CLOUD_TIME_AS_INT": const(CLOUD_TIME), "NETWORK_HAS_SOCIAL_CLUB_ACCOUNT": const(True),
            "IS_MODEL_VALID": const(True), "IS_MODEL_A_VEHICLE": const(True), "IS_MODEL_IN_CDIMAGE": const(True),
            "HAS_MP_CRIMINAL_ENTERPRISE_PREMIUM_OR_STARTER_ACCESS": const(False),
            "GET_SAVE_GAME_ARRAY_SLOT": const(0), "GET_ACTIVE_CHARACTER_SLOT": const(0), "GET_SLOT_NUMBER": const(0),
            "IS_NET_PLAYER_OK": const(True), "INVALID_PLAYER_INDEX": const(-1), "DOES_SAVE_HAVE_COUPON": const(False),
            "HAS_QUIT_CURRENT_GAME": const(False), "NETWORK_IS_ACTIVITY_SESSION": const(False),
            "GET_CURRENT_LANGUAGE": const(0), "GET_WEAPON_BITSET": const(0), "GET_WEAPON_INDEX_BITSET": const(0),
            "GET_DISPLAY_NAME_FROM_VEHICLE_MODEL": lambda s, v, c: str(v[0]).upper(),
            "GET_BASE_ELEMENT_LOCATION_FROM_METADATA_BLOCK": const(0),
            "IS_PLAYER_BLOCKED_FROM_CASINO_GAME": const(False),
            # Not in an organisation or a motorcycle club.
            "GB_IS_PLAYER_BOSS_OF_A_GANG": const(False), "GB_IS_PLAYER_MEMBER_OF_A_GANG": const(False),
            "GB_IS_PLAYER_MEMBER_OF_A_BIKER_GANG": const(False),
            # The game's DLC vehicle list (dump.py vehicles).
            "GET_NUM_DLC_VEHICLES": lambda s, v, c: len(self.dlc), "GET_DLC_VEHICLE_MODEL": dlc_model,
            "GET_DLC_VEHICLE_DATA": dlc_data, "IS_CONTENT_ITEM_LOCKED": lambda s, v, c: v[0] in self.locked,
        })
        return natives

    # ---- what the browser's helpers do, recorded ---------------------------------------------------------

    def browser_natives(self) -> dict:
        rec = self.recorder

        def const(value):
            return lambda script, v, c: value

        def act(name, kinds):
            """A call that isn't a movie method but belongs in the recording (a page change, a sound)."""
            def answer(script, v, c):
                if rec.calls is not None:
                    rec.calls.append([name, [[k, int(x) if k == "i" else str(x)] for k, x in zip(kinds, v)]])
                return 0
            return answer

        def legacy(numbers, strings, kind="l"):
            """CALL_SCALEFORM_MOVIE_METHOD(_WITH_NUMBER / _STRING ...): numbers go as floats; the
            INVALID_SCALEFORM_PARAM (-1.0) ones and empty strings are left out, as the game does."""
            def answer(script, v, c):
                if rec.calls is None:
                    return 0
                params, rest = [], list(v[2:])
                for x in rest[:numbers]:
                    if isinstance(x, (int, float)) and not isinstance(x, bool) and float(x) != -1.0:
                        params.append(["f", float(x)])
                for x in rest[numbers:numbers + strings]:
                    if x not in (None, 0, "") and not isinstance(x, Sym):
                        params.append([kind, str(x)] if kind != "l" else ["l", str(x), []])
                rec.calls.append([str(v[1]), params])
                return 0
            return answer

        def random_int(script, v, c):          # GET_RANDOM_INT_IN_RANGE(min, max): the variation asked for
            low, high = int(v[0]), int(v[1])
            return max(low, min(high - 1, low + self.variation))

        sound = act("PLAY_SOUND_FRONTEND", "ss")
        return {
            "GO_TO_WEBSITE": act("GO_TO_WEBSITE", "w"),
            "PLAY_SOUND_FRONTEND": lambda s, v, c: sound(s, v[1:3], c),
            "REQUEST_ADDITIONAL_TEXT": act("REQUEST_ADDITIONAL_TEXT", "si"),
            "CALL_SCALEFORM_MOVIE_METHOD": legacy(0, 0),
            "CALL_SCALEFORM_MOVIE_METHOD_WITH_NUMBER": legacy(5, 0),
            "CALL_SCALEFORM_MOVIE_METHOD_WITH_STRING": legacy(0, 5),
            "CALL_SCALEFORM_MOVIE_METHOD_WITH_NUMBER_AND_STRING": legacy(5, 5),
            "CALL_SCALEFORM_MOVIE_METHOD_WITH_LITERAL_STRING": legacy(0, 5, "s"),
            "CALL_SCALEFORM_MOVIE_METHOD_WITH_NUMBER_AND_LITERAL_STRING": legacy(5, 5, "s"),
            # A purchase: the game server's session isn't ready and saving is having trouble, so their code
            # takes its "you may not purchase ... at this time" path.
            "USE_SERVER_TRANSACTIONS": lambda s, v, c: self.buying,
            "NET_GAMESERVER_IS_SESSION_VALID": lambda s, v, c: not self.buying,
            "NET_GAMESERVER_IS_SESSION_REFRESH_PENDING": lambda s, v, c: self.buying,
            "IS_SAVING_HAVING_TROUBLE": lambda s, v, c: self.buying,
            "IS_FM_TYPE_UNLOCKED": const(True),
            # Eyefind's moment: the weather, the day and the news story asked for; the zone is filled in live.
            "GET_NEXT_WEATHER_TYPE_HASH_NAME": lambda s, v, c: rscript.signed_hash(self.weather),
            "GET_PREV_WEATHER_TYPE_HASH_NAME": lambda s, v, c: rscript.signed_hash(self.weather),
            "GET_CLOCK_DAY_OF_WEEK": lambda s, v, c: self.day,
            "GET_RANDOM_INT_IN_RANGE": random_int,
            "GET_NAME_OF_ZONE": const(ZONE), "IS_PLAYER_PLAYING": const(True),
            "IS_PLAYER_IN_ANY_SIMPLE_INTERIOR": const(False),
            "SHIFT_LEFT": lambda s, v, c: (int(v[0]) << int(v[1])) & 0xFFFFFFFF,
            "SHIFT_RIGHT": lambda s, v, c: (int(v[0]) & 0xFFFFFFFF) >> int(v[1]),
            "GET_GLOBAL_ACTIONSCRIPT_FLAG": const(0), "IS_THIS_HELP_MESSAGE_BEING_DISPLAYED": const(False),
            "NETWORK_GET_VC_BANK_BALANCE": const(0), "NETWORK_GET_VC_WALLET_BALANCE": const(0),
            # The phone app's surroundings: the phone script is running, no call, no mission, not in a solo
            # session, vibration on in the pad settings, no invites.
            "GET_NUMBER_OF_THREADS_RUNNING_THE_SCRIPT_WITH_THIS_HASH": const(1),
            "IS_MOBILE_PHONE_CALL_ONGOING": const(False), "IS_CURRENTLY_ON_MISSION_OF_TYPE": const(False),
            "GET_CURRENT_PLAYER_PED_ENUM": lambda s, v, c: s.enums.get("CHAR_MULTIPLAYER", 3),
            "NETWORK_IS_SIGNED_ONLINE": const(True), "IS_THIS_A_SOLO_SESSION": const(False),
            "HAS_ENTERED_OFFLINE_SAVE_FM": const(False), "GET_PROFILE_SETTING": const(1),
            "GB_GET_TOTAL_INVITES": const(0), "GB_GET_TOTAL_BIKER_INVITES": const(0),
            "Has_Fake_Joblist_Invite_Been_Received": const(False), "WAIT": const(0),
            "IS_PED_IN_COVER": const(False), "IS_PED_IN_ANY_VEHICLE": const(False), "IS_PED_SWIMMING": const(False),
            "IS_PED_SWIMMING_UNDER_WATER": const(False), "IS_PLAYER_CLIMBING": const(False),
            "IS_PED_HANGING_ON_TO_VEHICLE": const(False),
            "NETWORK_CLAN_PLAYER_IS_ACTIVE": const(False), "GET_GAMER_HANDLE_PLAYER": const(0),
        }

    # ---- the websites ------------------------------------------------------------------------------------

    def vehicle_site(self, key: str) -> dict:
        """One vehicle site: the calls their price pass sends on every page change; which pages hold which
        vehicle; which page changes are a purchase; and where their failure path goes for each vehicle."""
        site = self.enums[key]
        self.recorder.start()
        self.script.invoke("UPDATE_VEHICLE_SITE_PRICES_MP", [(MOVIE, None), (site, None)])
        calls = self.recorder.stop()
        unset = self.enums["UNSET_BUYABLE_VEHICLE"]
        pages, valid, errors, purchase, confirm = {}, [], [], [], []
        block = self.purchase_block()
        for page in range(1, PAGES):
            sbv = self.call("GET_VEHICLE_FROM_SITE_AND_PAGE_ID", site, page)
            if sbv != unset and isinstance(sbv, int):
                pages[page] = self.enum_name("BV_", sbv)
            if self.call("IS_INDEX_VALID_FOR_VEH_SITE", site, page - 3) or 2 < page < 34:
                valid.append(page)
            if self.call("IS_ERROR_PAGE_FOR_VEHICLE_SITE", site, page):
                errors.append(page)
            elif self.call("IS_CONFIRM_PAGE_FOR_VEHICLE_SITE", site, page):
                confirm.append(page)
            env = rscript.Env()
            env["siteID"] = rscript.Cell({0: site}, 0)
            env["pageTo"] = rscript.Cell({0: page}, 0)
            env["bIsPurchase"] = rscript.Cell({0: False}, 0)
            self.script.run([block], env)
            if env["bIsPurchase"].get():
                purchase.append(page)
        # Their failure path for each vehicle the site sells (the page it goes to differs for a few).
        fails = {}
        reason = self.enums["VSFR_NOT_SAFE"]
        for page, name in pages.items():
            if page not in valid:
                continue
            self.recorder.start()
            self.script.invoke("DO_VEHICLE_FAIL_PAGE", [(site, None), (reason, None), (self.enums[name], None), (0, None)])
            fails[page] = self.recorder.stop()
        conf = []
        if confirm:
            self.recorder.start()
            self.script.invoke("DO_VEHICLE_CONF_PAGE_TEXT", [(site, None)])
            conf = self.recorder.stop()
        return {"site": site, "key": key, "calls": calls, "pages": pages, "valid": valid, "errors": errors,
                "purchase": purchase, "fail": fails, "confirm": confirm, "confirmCalls": conf}

    def purchase_block(self):
        """Their test for "this page change is a purchase" (start of UPDATE_VEHICLE_SITES_PAGE_CHANGE)."""
        if not hasattr(self, "_purchase_block"):
            self._purchase_block = self.fragment(APP_INTERNET, r"^\s*IF \(siteID = WWW_SOUTHERNSANANDREASSUPERAUTOS_COM\)\s*$",
                                                 r"^\s*IF pageTo = 34")
        return self._purchase_block

    def vehicle_reason(self, reason: str = "VSFR_NOT_SAFE") -> list:
        """What their error page gets told when the purchase couldn't go ahead, for one reason."""
        cell = rscript.Cell({0: self.enums[reason]}, 0)
        self.recorder.start()
        self.script.invoke("DO_VEHICLE_SITE_FAIL_PAGE_REASON", [(cell.get(), cell)])
        return self.recorder.stop()

    def fill_properties(self) -> None:
        """Online's property table, as their start-up fills it (startup.sc: GET_MP_PROPERTY_DETAILS_FULL
        for every property)."""
        table = self.script.globals["mpProperties"] = Struct()
        for i in range(self.enums["MAX_MP_PROPERTIES"] + 1):
            table[i] = Struct()
            self.script.invoke("GET_MP_PROPERTY_DETAILS_FULL", [(table[i], rscript.Cell(table, i)), (i, None)])

    def property_site(self, key: str) -> dict:
        procedure, reinit = PROPERTY_SITES[key]
        self.script.globals["g_iPropertyIDStoredInWebSlot"] = Struct()
        self.recorder.start()
        args = [(MOVIE, None)] + ([(True, None)] if reinit else [])
        self.script.invoke(procedure, args)
        calls = self.recorder.stop()
        slots = {int(k): v for k, v in self.script.globals["g_iPropertyIDStoredInWebSlot"].items()
                 if isinstance(k, int) and isinstance(v, int)}
        return {"site": self.enums[key], "key": key, "procedure": procedure, "calls": calls, "slots": slots}

    def property_buy(self, procedure: str, *args) -> list:
        """Their purchase procedure for one property, with the game server's session not ready: the calls
        it makes on the way to its failure page."""
        self.buying = True
        self.recorder.start()
        try:
            self.script.invoke(procedure, [(a.get(), a) if isinstance(a, rscript.Cell) else (a, None) for a in args])
        finally:
            self.buying = False
        return self.recorder.stop()

    def dynasty8_error(self, reason: str = "MPSFR_NOT_SAFE") -> list:
        """Dynasty 8's error page (23) on arrival, after a purchase their code turned down for `reason`."""
        block = self.fragment(APP_INTERNET, r"^\s*IF \(iStaticCurrentPage = 23\)\s*$", r"^\s*$")
        self.script.globals["mpPropertySiteFailReason"] = self.enums[reason]
        env = rscript.Env()
        env["iStaticCurrentPage"] = rscript.Cell({0: 23}, 0)
        self.recorder.start()
        self.script.run([block], env)
        return self.recorder.stop()

    def property_result(self, property_id: int, success: bool) -> list:
        """Their SWITCH_TO_PROPERTY_RESULTS_PAGE after a property purchase went through (success) or not:
        the page it goes to and what it puts there (pd_property makes real purchases)."""
        self.recorder.start()
        self.script.invoke("SWITCH_TO_PROPERTY_RESULTS_PAGE", [(property_id, None),
            ("_S_PURCHASE_D_SUCCESS" if success else "_S_PURCHASE_D_ERROR", None), (success, None),
            (False, None), (False, None), (False, None), (0, None)])
        return self.recorder.stop()

    def eyefind(self) -> dict:
        """Their Eyefind home page (SF_EYEFIND, page 1) for each weather, day and news story."""
        def run():
            self.script.globals["sEyeFindCurrentNewStory"] = Struct(tl23temp_Story="", tl23temp_NewsHeadline="",
                                                                    iNewsOrganisation=0)
            self.recorder.start()
            self.script.invoke("SF_EYEFIND", [(MOVIE, None), (1, None), (Struct(), None), (True, None)])
            return self.recorder.stop()

        def slot(calls, n):
            for c in calls:
                if c[0] == "SET_DATA_SLOT" and c[1] and c[1][0] == ["i", n]:
                    return c[1][1:]
            return None

        self.weather, self.day, self.variation = "CLEAR", 0, 0
        base = run()
        weather = {}
        for w in WEATHERS:
            self.weather = w
            weather[w] = slot(run(), 0)
        self.weather = "CLEAR"
        days = []
        for d in range(7):
            self.day = d
            days.append(slot(run(), 3))
        self.day = 0
        stories, seen = [], set()
        for v in range(12):
            self.variation = v
            calls = run()
            story = [slot(calls, 4), slot(calls, 5), slot(calls, 6)]
            key = json.dumps(story)
            if story[0] is not None and key not in seen:
                seen.add(key)
                stories.append(story)
        self.variation = 0
        self.recorder.start()
        self.script.invoke("LOAD_EYEFIND_TEXT_SLOT", [])
        text = self.recorder.stop()
        return {"base": base, "weather": weather, "days": days, "stories": stories, "text": text, "zone": ZONE}


    # ---- the phone -----------------------------------------------------------------------------------------

    def home(self) -> list:
        """Their Online home screen: the app sheet (Fill_All_Primary_App_Sheets, MP branch) placed on the
        movie (Scaleform_Place_Items_on_Homescreen), every app available."""
        self.script.invoke("Fill_All_Primary_App_Sheets", [])
        self.recorder.start()
        self.script.invoke("Scaleform_Place_Items_on_Homescreen", [(1, None)])
        return self.recorder.stop()

    def apps(self) -> list:
        """The app sheet as data: each app's slot, label, script, icon."""
        out = []
        for index, app in sorted((k, v) for k, v in self.script.globals["g_AppList"].items() if isinstance(k, int)):
            if not isinstance(app, Struct) or not app.get("AppName"):
                continue
            out.append({"app": self.enum_name("App", index), "index": index, "label": str(app["AppName"]),
                        "slot": app.get("ThisAppPosition"), "script": str(app.get("AppScriptName", "")),
                        "icon": app.get("SF_IconEnum"), "page": app.get("Homescreen_Page_Precedence")})
        return out

    def settings_online(self) -> None:
        self.script.run([self.fragment(APP_SETTINGS, *SETTINGS_ONLINE)], rscript.Env())

    def settings(self) -> list:
        """Their settings table for the Online phone (Fill_All_Phone_Settings, owner CHAR_MULTIPLAYER, then
        the Settings app's Online block)."""
        self.script.invoke("Fill_All_Phone_Settings", [])
        self.settings_online()
        table = self.script.globals["This_Cellphone_Owner_Settings_ListContents"][MP_OWNER]["g_SettingList"]
        rows = []
        for index, s in sorted((k, v) for k, v in table.items() if isinstance(k, int)):
            if not isinstance(s, Struct) or not s.get("Setting_Primary_Label"):
                continue
            options = []
            labels = s.get("Setting_Secondary_Option_labels", Struct())
            for i in sorted(k for k in labels if isinstance(k, int)):
                options.append({"index": i, "label": str(labels[i]),
                                "available": bool(s.get("Setting_Secondary_Option_available", {}).get(i, False)),
                                "order": s.get("Setting_Secondary_Order", {}).get(i, 0),
                                "icon": s.get("Setting_Secondary_Icon_Int", {}).get(i, 0),
                                "file": str(s.get("Setting_Secondary_Option_filename_label", {}).get(i, "") or "")})
            rows.append({"setting": self.enum_name("SETTING_", index), "index": index,
                         "label": str(s["Setting_Primary_Label"]), "order": s.get("Setting_orderInt"),
                         "icon": s.get("Setting_Icon_Int"), "gui": self.enum_name("AVAILABLE_IN_GUI", s.get("phoneGuiPresence")),
                         "selected": s.get("Setting_Currently_Selected_Option", 0), "options": options})
        return rows


def app_screen(name: str) -> dict:
    """An app's first screen in Online, for a character with nothing in it: the calls it makes."""
    rel, steps = APP_SCREENS[name]
    ask = Phone(rel)
    ask.script.invoke("Fill_All_Phone_Settings", [])
    ask.script.invoke("Fill_All_Primary_App_Sheets", [])
    ask.recorder.start()
    for procedure, args in steps:
        if procedure == "@online":
            ask.settings_online()
            continue
        ask.script.invoke(procedure, [(a, None) for a in args])
    calls = ask.recorder.stop()
    return {"calls": calls, "unknown": dict(ask.script.unknown.most_common(12))}


def settings_screens() -> dict:
    """The Settings app's screens for every choice: the root list (its vibrate icon follows the setting) and
    each setting's list of options with the chosen one ticked (Place_Names_in_Secondary_SettingSlots)."""
    ask = Phone(APP_SETTINGS)
    ask.script.invoke("Fill_All_Phone_Settings", [])
    ask.settings_online()
    table = ask.script.globals["This_Cellphone_Owner_Settings_ListContents"][MP_OWNER]["g_SettingList"]
    vibrate = ask.enums["SETTING_VIBRATE"]
    roots = {}
    for on in (0, 1):
        table[vibrate]["Setting_Currently_Selected_Option"] = on
        ask.recorder.start()
        ask.script.invoke("Place_Names_in_SettingSlots", [])
        roots[on] = ask.recorder.stop()
    table[vibrate]["Setting_Currently_Selected_Option"] = 1
    subs = {}
    for index, s in sorted((k, v) for k, v in table.items() if isinstance(k, int)):
        if not isinstance(s, Struct) or not s.get("Setting_Primary_Label"):
            continue
        keep = s.get("Setting_Currently_Selected_Option", 0)
        options = sorted(k for k in s.get("Setting_Secondary_Option_labels", {}) if isinstance(k, int))
        subs[index] = {}
        for option in options:
            if not s["Setting_Secondary_Option_available"].get(option):
                continue
            s["Setting_Currently_Selected_Option"] = option
            ask.script.globals["i_Selected_Setting"] = index
            ask.recorder.start()
            ask.script.invoke("Place_Names_in_Secondary_SettingSlots", [])
            subs[index][option] = ask.recorder.stop()
        s["Setting_Currently_Selected_Option"] = keep
    return {"root": roots, "sub": subs}


def write(path: Path, data) -> None:
    path.write_bytes(json.dumps(data, indent=1, sort_keys=True).encode("utf-8"))


def cmd_probe(name: str, *args) -> None:
    ask = Phone()
    values = [ask.enums.get(a, a) if not re.fullmatch(r"-?\d+", a) else int(a) for a in args]
    ask.recorder.start()
    print(ask.call(name, *values))
    for call in ask.recorder.stop()[:40]:
        print(" ", call)
    print("unknown natives:", dict(ask.script.unknown.most_common(40)))


def cmd_web() -> None:
    ask = Phone()
    sites = [ask.vehicle_site(key) for key in VEHICLE_SITES]
    for s in sites:
        prices = [c for c in s["calls"] if c[0] == "SET_PRICES"]
        urls = sorted({p[0][1] for f in s["fail"].values() for n, p in f if n == "GO_TO_WEBSITE"})
        print(f"{s['key']}: {len(prices)} prices, {len(s['pages'])} vehicle pages, purchase on {s['purchase']},"
              f" errors {s['errors']}, fail pages {urls}")
    reason = ask.vehicle_reason()
    ask.fill_properties()
    props = [ask.property_site(key) for key in PROPERTY_SITES]
    for s in props:
        print(s["key"], len(s["calls"]), "calls,", len(s["slots"]), "clickable")
    buys = {}
    for kind, (procedure, example) in PROPERTY_KINDS.items():
        value = ask.enums.get(example, example) if isinstance(example, str) else example
        params = [] if value is None else [value]
        if procedure not in ("BUY_MP_PROPERTY_FROM_WEBSITE", "BUY_MP_OFFICE_GARAGE_FROM_WEBSITE",
                             "BUY_MP_CASINO_MEMBERSHIP_FROM_WEBSITE"):
            params.append(rscript.Cell({0: 0}, 0))         # their result slot
        buys[kind] = ask.property_buy(procedure, *params)
        print(f"  {kind}: {[c for c in buys[kind] if c[0] in ('GO_TO_WEBSITE', 'SET_DATA_SLOT')]}")
    customisable = [i for i in range(ask.enums["MAX_MP_PROPERTIES"] + 1) if ask.call("IS_PROPERTY_CUSTOMISABLE", i)]
    print("customisable:", len(customisable))
    eyefind = ask.eyefind()
    print("eyefind stories:", len(eyefind["stories"]), "weather icons:", eyefind["weather"])
    print("unknown natives:", dict(ask.script.unknown.most_common(40)))
    # Real purchases (pd_property): their success path for an apartment, and page 23 for each reason a
    # purchase can be turned down.
    buys_ok = {"apartment": ask.property_result(ask.enums["PROPERTY_HIGH_APT_1"], True)}
    errors = {r: ask.dynasty8_error(r) for r in ("MPSFR_NOT_SAFE", "MPSFR_INSUFFICIENT_CASH", "MPSFR_CANCELED")}
    # The vehicle sites' error page, for each reason a real purchase (pd_property) can be turned down.
    reasons = {r: ask.vehicle_reason(r) for r in ("VSFR_NOT_SAFE", "VSFR_NO_MONEY", "VSFR_NO_STORAGE",
                                                  "VSFR_CANCELED", "VSFR_ALREADY_OWNED")}
    write(HERE / "rs_web.json", {"vehicleSites": sites, "vehicleReason": reason, "propertySites": props,
                                 "buys": buys, "buysOk": buys_ok, "dynasty8Error": ask.dynasty8_error(),
                                 "dynasty8Errors": errors, "vehicleReasons": reasons, "customisable": customisable, "eyefind": eyefind})


def cmd_phone() -> None:
    ask = Phone()
    home = ask.home()
    apps = ask.apps()
    settings = ask.settings()
    for a in apps:
        print(f"  slot {a['slot']}: {a['app']} {a['label']} icon {a['icon']} ({a['script']})")
    for s in settings:
        print(f"  {s['setting']} {s['label']} order {s['order']} icon {s['icon']}: {len(s['options'])} options")
    print("home calls:", len(home))
    print("unknown natives:", dict(ask.script.unknown.most_common(30)))
    screens = {}
    for name in APP_SCREENS:
        try:
            screens[name] = app_screen(name)
            print(f"  {name}: {len(screens[name]['calls'])} calls, unknown {screens[name]['unknown']}")
        except rscript.ScriptError as e:
            print(f"  {name}: FAILED {e}")
    subs = settings_screens()
    print("settings sub-lists:", {k: len(v) for k, v in subs["sub"].items()})
    write(HERE / "rs_phone.json", {"home": home, "apps": apps, "settings": settings,
                                   "screens": {k: v["calls"] for k, v in screens.items()},
                                   "settingsScreens": subs})


def cmd_all() -> None:
    cmd_phone()
    cmd_web()


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else "all"
    if command == "probe":
        cmd_probe(*sys.argv[2:])
    else:
        {"web": cmd_web, "phone": cmd_phone, "all": cmd_all}[command]()
