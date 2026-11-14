"""Our own decisions about the gun shop, on top of what Rockstar's script and the game's data say.
rockstar.py and build.py read this."""

# Weapons kept off the wall. The DLC part of the wall has 20 hooks (five columns of four) and the
# script fills them in the order of the game's DLC weapon list; these would take a hook from a
# weapon that belongs in a gun shop more.
LEFT_OUT = {
    "WEAPON_CANDYCANE": "a Christmas event item",
    "WEAPON_SNOWLAUNCHER": "a Christmas event item",
}

# Story-mode prices are the rule. A weapon that was never sold in story mode has only its Online
# price, which is scaled by the middle ratio of story price to Online price among the weapons that
# have both (build.py works it out and prints it). Prices here win over both.
PRICE_OVERRIDES = {
    # Newer than the script source (2022): the game's own data only holds a placeholder for these.
    "WEAPON_PISTOLXM3": 900,       # WM 29 Pistol
    "WEAPON_TECPISTOL": 2200,      # Tactical SMG
    "WEAPON_BATTLERIFLE": 4800,
    "WEAPON_RAILGUNXM3": 30000,
    "WEAPON_STUNROD": 400,
    # Story mode never sold pipe bombs; the game's data holds a placeholder. Priced like a sticky bomb.
    "WEAPON_PIPEBOMB": 400,
    # A Social Club reward in story mode (free there): priced like the SMG next to it.
    "WEAPON_ASSAULTSMG": 1450,
}
# Ammo for weapons whose ammo type no story-mode weapon shares (price for one purchase).
AMMO_PRICE_OVERRIDES = {
    "WEAPON_RAILGUNXM3": 400,
}
# Prices worked out by scaling are rounded like the game's own: to 5 below 1,000, to 50 below 10,000, else to 250.
ROUNDING = ((1000, 5), (10000, 50), (10 ** 9, 250))

# Body armour: the five levels and the armour value each one gives.
ARMOUR_LEVELS = (20, 40, 60, 80, 100)

# Where each shop is, for the map blip's name (the scripts only have codes).
SHOP_AREAS = {
    "GUN_SHOP_01_DT": "Pillbox Hill", "GUN_SHOP_02_SS": "Sandy Shores", "GUN_SHOP_03_HW": "Hawick",
    "GUN_SHOP_04_ELS": "La Mesa", "GUN_SHOP_05_PB": "Paleto Bay", "GUN_SHOP_06_LS": "Little Seoul",
    "GUN_SHOP_07_MW": "Morningwood", "GUN_SHOP_08_CS": "Great Chaparral", "GUN_SHOP_09_GOH": "Chumash",
    "GUN_SHOP_10_VWH": "Tataviam Mountains", "GUN_SHOP_11_ID1": "Cypress Flats",
}
