"""Our own decisions about the car mod shops, on top of what Rockstar's script and the game's data say.
build.py reads this."""

# Where each shop is, for the map blip and the menu banner (their scripts only have codes). "routes" are
# the game's waypoint recordings their intro and outro drive the car along (their names, set in the shop
# script's set-up stage, not by a function the interpreter can ask): the car starts where their cut data
# puts it and stops at the end of the route, on the lift.
SHOPS = {
    "CARMOD_SHOP_01_AP": {"area": "LSIA", "banner": "shopui_title_carmod", "blip": 72,
                          "routes": {"intro": "carmod_01_intro", "outro": "carmod_01_outro"}},
    "CARMOD_SHOP_05_ID2": {"area": "La Mesa", "banner": "shopui_title_carmod", "blip": 72,
                           "routes": {"intro": "carmod_05_intro", "outro": "carmod_05_outro"}},
    "CARMOD_SHOP_06_BT1": {"area": "Burton", "banner": "shopui_title_carmod", "blip": 72,
                           "routes": {"intro": "carmod_06_intro", "outro": "carmod_06_outro"}},
    "CARMOD_SHOP_07_CS1": {"area": "Paleto Bay", "banner": "shopui_title_carmod2", "blip": 72},
    "CARMOD_SHOP_08_CS6": {"area": "Route 68", "banner": "shopui_title_carmod", "blip": 72},
}

# The menu's English fallback for labels the game doesn't have (none known yet).
LABELS = {}

# Cars kept out of the shop on top of their script's own refusals (model name -> why).
LEFT_OUT = {}
