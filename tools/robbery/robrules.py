"""Our own numbers for the robberies, and the ones Rockstar's script has only as figures in its code.

build.py writes them into pd_robbery/data/stores.tsv as `rule` rows, so client and server read the
same values. Positions, clerk looks, attack odds, the weapon table, the cash range and the cap come
from their script (rs_holdups.json); what is here has no name there to ask for.
"""

# ---- theirs: figures written inline in AM_HOLD_UP.sc ---------------------------------------------------------
THEIRS = {
    # The till scene's speed: base + how loud the robbers are, kept between min and max.
    "rateBase": 0.60, "rateMin": 0.75, "rateMax": 1.75,
    "rateAimed": 0.25,          # added while somebody is aiming at the clerk
    "shotShout": 0.35,          # a bullet near the clerk adds this much "shout"
    "shotRange": 3.0,           # ... within this many metres of him
    "shoutDecay": 0.02,         # shout lost every shoutDecayMs
    "micQuiet": 0.3, "micGain": 4.0,     # shout = (mic loudness - quiet) * gain
    # The cash bag: nothing in it before fillFrom, everything from fillFull; the clerk is done at sceneDone.
    "fillFrom": 0.5, "fillFull": 0.8, "sceneDone": 0.92, "bagShown": 0.44,
    # Aiming counts when free-aiming within this range and angle of him, from in front.
    "aimRange": 5.0, "aimAngle": 45.0,
    # The till emptied by hand: four grabs, each a quarter of 75% of the cash range.
    "tillShare": 0.75, "tillGrabs": 4,
    # Stores robbed in quick succession: the counter forgets after this long.
    "successionMs": 720000,
    # Wanted stars: when the hold-up starts, from the third store in a row, from the fifth; clerk killed; a brawl.
    "wantedFirst": 2, "wantedThird": 3, "wantedFifth": 4, "wantedKill": 3, "wantedMelee": 1,
    "successionAttackMax": 4,   # the most the succession counter adds to the clerk's attack roll (out of 10)
    "clerkHealth": 200,
}

# ---- ours ----------------------------------------------------------------------------------------------------
OURS = {
    # How long a robbed store stays shut before a new clerk turns up. Theirs is two minutes
    # (igb_smashandgrab_store_cooldown); a store pays $1,000-2,000, so ours is longer.
    "cooldownMs": 600000,
    # The safe code. Out of 100 clerks: this many know it; of those, this many lie about it; a liar
    # writes a false code this often and otherwise says he doesn't know.
    "knowsCode": 70, "liar": 40, "liarFalseNote": 50,
    "boltChance": 25,           # a clerk who really doesn't know runs for the back room this often when intimidated
    "writeMs": 6000,            # how long he takes to write the note
    # Searching him.
    "searchMs": 3000, "searchRange": 1.6,
    "walletChance": 50, "walletMin": 20, "walletMax": 120,
    "takenGunAmmo": 24,         # rounds that come with a gun taken off him
    # How near the server wants the player to be for each action (metres, allowing for lag).
    "bagRange": 3.0, "tillRange": 2.0, "demandRange": 8.0,
    # A clerk exists while a player is within spawnRange of his post and is removed beyond despawnRange.
    "spawnRange": 80.0, "despawnRange": 120.0,
}

# ---- shops without Rockstar's till scene (clothes shops, gun shops) -----------------------------------------------
OURS.update({
    "simpleEmptyMs": 10000,     # how long their clerk takes to empty the till (at speed 1.0)
    "clothesCash": 0.5,         # a clothes shop's till against a store's
    "gunsCash": 3.0,            # a gun shop's
    "gunsWanted": 3,            # stars for holding up a gun shop, at least
    "gunsFight": 50,            # out of 100 gun shop clerks, how many go for their gun the moment they are aimed at
    "gunsArmed": 80,            # of the rest, how many draw once nobody is aiming at them
    "gunsAccuracy": 40,
})

# Where the till and the cash bag are in each kind of clothes shop, measured in the game from Rockstar's
# spot for the assistant: metres to her right, in front of her, above her floor
# (tools/fivem/snippets/robbery_clothes_look.lua and robbery_clothes_probe.lua). The high-end shop has a
# terminal on a lower part of the desk instead of a till.
CLOTHES_LAYOUT = {
    "low": {"till": (-1.03, 0.85, 1.07), "bag": (-0.4, 1.0, 0.97)},
    "mid": {"till": (-0.07, 0.91, 1.07), "bag": (0.5, 1.0, 0.97)},
    "high": {"till": (0.8, 0.9, 0.85), "bag": (-0.4, 0.9, 0.94)},
}

# The same for the gun shops (both of their interiors measure alike): the till stands at an angle to the
# clerk, so it also has a heading, in degrees left of the way he faces.
GUNS_LAYOUT = {"till": (-0.94, 0.68, 1.12), "tillTurn": 16.0, "bag": (0.4, 1.2, 1.02)}

# Stores Rockstar calls by number, by the name on the sign.
KIND_LABELS = {"247": "24/7", "liquor": "Rob's Liquor", "gas": "LTD Gasoline"}
