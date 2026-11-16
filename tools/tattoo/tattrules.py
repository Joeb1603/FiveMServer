"""Our own decisions about the tattoo parlours, on top of what Rockstar's script and the game's data say.
build.py reads this."""

# Online prices are scaled to story-mode level by the gun shop's ratio of story price to Online price
# (the middle value over the weapons that have both; tools/guns/build.py works it out).
PRICE_RATIO = 0.248
# Scaled prices are rounded like the game's own: to 5 below 1,000, to 50 below 10,000, else to 250.
ROUNDING = ((1000, 5), (10000, 50), (10 ** 9, 250))

# Tattoos their price code gives no price (0): Rockstar's servers set these. When the game's own data
# holds a real price for the tattoo (its family's costs differ from tattoo to tattoo), that price is
# taken; otherwise (event and reward tattoos, newer than the 2022 source) the middle Online price of the
# tattoos in the same menu row.
NO_PRICE_RULE = "game cost, else menu row median"

# The parlour inside the LS Car Meet (TATTOO_PARLOUR_07_CCT) is left out: the interior isn't reachable.
LEFT_OUT_SHOPS = ("TATTOO_PARLOUR_07_CCT",)

# Where each parlour is, for the report (their scripts only have codes; the blip says "Tattoo Parlor").
SHOP_AREAS = {
    "TATTOO_PARLOUR_01_HW": "Vinewood", "TATTOO_PARLOUR_02_SS": "Sandy Shores", "TATTOO_PARLOUR_03_PB": "Paleto Bay",
    "TATTOO_PARLOUR_04_VC": "Vespucci Canals", "TATTOO_PARLOUR_05_ELS": "El Burro Heights",
    "TATTOO_PARLOUR_06_GOH": "Chumash",
}
