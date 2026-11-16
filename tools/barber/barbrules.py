"""Our own decisions about the barber shops, on top of what Rockstar's script and the game's data say.
build.py reads this."""

# Online prices are scaled to story-mode level by the gun shop's ratio of story price to Online price
# (the middle value over the weapons that have both; tools/guns/build.py works it out). The tattoo
# parlours use the same ratio and rounding (tools/tattoo/tattrules.py).
PRICE_RATIO = 0.248
# Scaled prices are rounded like the game's own: to 5 below 1,000, to 50 below 10,000, else to 250.
# A free row (their price 0: the "None" rows, the award hairstyle) stays free.
ROUNDING = ((1000, 5), (10000, 50), (10 ** 9, 250))

# Hairstyles in the game newer than their 2022 source (not in their table) are sold after their rows
# at the middle Online price of their hairstyles.
NEWER_HAIR_PRICE = "median of their hair rows"

# The station in the Casino Penthouse (HAIRDO_SHOP_CASINO_APT) is left out: there is no penthouse here.
LEFT_OUT_SHOPS = ("HAIRDO_SHOP_CASINO_APT",)

# Where each shop is (their scripts only have codes), for the report and the test menu.
SHOP_AREAS = {
    "HAIRDO_SHOP_01_BH": "Rockford Hills", "HAIRDO_SHOP_02_SC": "Davis", "HAIRDO_SHOP_03_V": "Vespucci",
    "HAIRDO_SHOP_04_SS": "Sandy Shores", "HAIRDO_SHOP_05_MP": "Mirror Park", "HAIRDO_SHOP_06_HW": "Hawick",
    "HAIRDO_SHOP_07_PB": "Paleto Bay",
}

# Text the game hands over with a broken character (the bridge doesn't carry it), put right.
TEXT_FIXES = {"S_H_01": "Bob Mulét Hair & Beauty"}
