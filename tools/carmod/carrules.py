"""Our own decisions about the car mod shops, on top of what Rockstar's script and the game's data say.
build.py reads this."""

# Where each shop is, for the map blip and the menu banner (their scripts only have codes). "routes" are
# the game's waypoint recordings their intro and outro drive the car along (their names, set in the shop
# script's set-up stage, not by a function the interpreter can ask): the car starts where their cut data
# puts it and stops at the end of the route, on the lift.
# "facing": their entry check's ideal heading and leeway (CHECK_CARMOD_SHOP_ENTRY, carmod_shop_core 21942,
# written inline there): a car in the entry box only counts when it faces the shop within the leeway.
SHOPS = {
    "CARMOD_SHOP_01_AP": {"area": "LSIA", "banner": "shopui_title_carmod", "blip": 72, "facing": (134.3411, 90.0),
                          "routes": {"intro": "carmod_01_intro", "outro": "carmod_01_outro"}},
    "CARMOD_SHOP_05_ID2": {"area": "La Mesa", "banner": "shopui_title_carmod", "blip": 72, "facing": (275.1679, 90.0),
                           "routes": {"intro": "carmod_05_intro", "outro": "carmod_05_outro"}},
    "CARMOD_SHOP_06_BT1": {"area": "Burton", "banner": "shopui_title_carmod", "blip": 72, "facing": (253.8394, 90.0),
                           "routes": {"intro": "carmod_06_intro", "outro": "carmod_06_outro"}},
    "CARMOD_SHOP_07_CS1": {"area": "Paleto Bay", "banner": "shopui_title_carmod2", "blip": 72, "facing": (46.3721, 360.0)},
    "CARMOD_SHOP_08_CS6": {"area": "Route 68", "banner": "shopui_title_carmod", "blip": 72, "facing": (184.6883, 360.0)},
    # Benny's Original Motor Works (GTA Online only): their ShopUI_Title_Supermod banner and
    # RADAR_TRACE_BENNYS blip; routes from their set-up stage (carmod_shop_core 18297).
    "CARMOD_SHOP_SUPERMOD": {"area": "Strawberry", "banner": "shopui_title_supermod", "blip": 446, "kind": "bennys",
                             "facing": (180.7059, 90.0),
                             "routes": {"intro": "carmod_SM_intro", "outro": "carmod_SM_outro"}},
}

# The menu's English fallback for labels the game doesn't have (none known yet).
LABELS = {}

# Cars kept out of the shop on top of their script's own refusals (model name -> why).
LEFT_OUT = {}

# ---- tyres (their CMM_WHEEL_ACCS purchases; the crawl can't see them: nothing is previewed) ----------------
# SET_TYRE_SMOKE_COLOUR_FROM_ENUM, by row label. Purple, green, pink and brown are the game's own HUD colours
# (HUD_COLOUR_PURPLE, _GREEN, _PINK, _BRONZE); 0,0,0 is the game's red, white and blue smoke.
TYRE_SMOKE = {
    "CMOD_TYR_3": (255, 255, 255), "CMOD_TYR_4": (20, 20, 20), "CMOD_TYR_5": (0, 174, 239), "CMOD_TYR_6": (252, 238, 0),
    "CMOD_TYR_11": (132, 102, 226), "CMOD_TYR_7": (255, 127, 0), "CMOD_TYR_10": (114, 204, 114), "CMOD_TYR_8": (226, 6, 6),
    "CMOD_TYR_12": (203, 54, 148), "CMOD_TYR_13": (180, 130, 97), "CMOD_TYR_PAT": (0, 0, 0),
}
TYRES_BURST = {"CMOD_TYR_STT": True, "CMOD_TYR_2": False}        # SET_VEHICLE_TYRES_CAN_BURST
TYRE_DESIGN = {"CMOD_TYR_0": False, "CMOD_TYR_1": True}          # the rims' variation: custom tyres
LEFT_OUT_ROWS = {"CMOD_TYR_9"}                                   # crew smoke: there are no crews here
HEADLIGHTS = {"CMOD_LGT_0": False, "CMOD_LGT_1": True}           # xenon (the Barracks' rows came out empty)
OPENS_WITH_RIMS = {"CMOD_MOD_WCL", "CMOD_MOD_TYR1"}
