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
    # Online holds the police back this many seconds after the crime is reported (a random time in between).
    "copDelayMin": 18, "copDelayMax": 28,
    "wantedKill": 3,            # stars for killing the clerk
    "clerkHealth": 200,
}

# ---- ours ----------------------------------------------------------------------------------------------------
OURS = {
    # ---- the police ----
    # Stars for a hold-up: the first two stores in a row, from the third, from the fifth. Online gives 2 / 3 / 4
    # the moment a gun is aimed; story mode gives 1, once the bag is on the counter. Ours start at story mode's
    # and grow the way Online's do; unsilenced shots add one.
    "wantedFirst": 1, "wantedThird": 2, "wantedFifth": 3, "wantedLoud": 1,
    # When the police hear of it. A quiet hold-up in an empty store is only reported once the robbers have left
    # (leaveRange metres from the counter) or have hung about for lingerMs after the register was done.
    "leaveRange": 15.0, "lingerMs": 60000,
    # Reported at once: an unsilenced shot, a bystander in the store, a clerk who fights or has run, and one who has
    # pressed the alarm (below). If he called them over a weapon that had been out for suspiciousMs, they come quicker
    # (their delay times copDelayQuick). A clerk who ran calls after fleeAlarmMs.
    "suspiciousMs": 4000, "copDelayQuick": 0.5, "fleeAlarmMs": 5000,
    # ---- walking in masked, in a closed helmet or with a gun out (OVERHAUL.md 2.2) ----
    # A mask: he warns, says it again when warnLastMs are left, and goes for the alarm after warnMs. A gun: one warning
    # and warnGunMs (Joe, 2026-12-25). Then warnStars, with the usual delay. Somebody who comes back within warnAgainMs
    # has what was left of their time, but at least warnMinMs.
    "warnMs": 10000, "warnLastMs": 5000, "warnGunMs": 5000, "warnMinMs": 3000, "warnAgainMs": 60000, "warnStars": 1,
    # ---- the silent alarm (OVERHAUL.md 2.3) ----
    # How long his hand takes to the button, in which aiming at him stops him; and in a robbery, once the till is done,
    # how long nobody has aimed at him before he tries it.
    "alarmPressMs": 1500, "alarmAimMs": 2000,
    # ---- hands up, E to rob, and orders (OVERHAUL.md 2.5) ----
    # aimRobs 1: aiming is the demand by itself, as in Online and as it was until 2026-12-25; 0: aiming gets their hands
    # up and E robs. Aimed at for holdCrimeMs it counts as a robbery even without E. Sent out into the open, they run
    # after outMs without a gun on them; on their knees after downMs.
    "aimRobs": 0, "holdCrimeMs": 4000, "outMs": 3000, "downMs": 8000,
    # ---- shops remember (OVERHAUL.md 2.4) ----
    # Each robbery is a level, 3 at most; one wears off every levelMinutes, a face is known for faceMinutes (Joe,
    # 2026-12-24). On edge (1): their patience is edgyWarn of what it was, and the attack roll (out of 10) gets edgyAttack;
    # fed up (2): fedUpAttack, and stubbornChance in 100 that they refuse until a shot lands near them; 3: always armed.
    "levelMinutes": 48, "faceMinutes": 96, "edgyWarn": 0.7, "edgyAttack": 2, "fedUpAttack": 5, "stubbornChance": 50,
    # A face they know: knownMs until they go for the alarm. A gun on somebody (level 3 and a mask, or a face they know):
    # standoffLowerMs to put away a weapon that was out already; the police after standoffCallMs.
    "knownMs": 1500, "standoffLowerMs": 4000, "standoffCallMs": 10000,
    # ---- any ped at gunpoint (OVERHAUL.md 2.6) ----
    # Aimed at for streetAimMs within streetRange, they put their hands up; lowered, they run after streetLowerMs. In 100:
    # streetBrave fight, streetRuns run at once, streetTough of the gang members and the armed fight. Cash once each, from
    # streetPays people at most in streetPaysMs. Who got away calls the police after streetCallMs.
    "streetAimMs": 500, "streetRange": 8, "streetLowerMs": 3000, "streetBrave": 10, "streetRuns": 15, "streetTough": 70,
    "streetCashMin": 10, "streetCashMax": 80, "streetPays": 5, "streetPaysMs": 600000, "streetCallMs": 8000, "streetWanted": 1,
    # ---- putting the store back ----
    # With every player further than resetRange for resetAfterMs (the robbers died or left), the store is put
    # back at once: new clerk, nothing lying about. The till fills up again over cooldownMs.
    "resetRange": 30.0, "resetAfterMs": 5000,
    # How long a till takes to fill up again after its cash was taken (robbed again sooner, it holds that much
    # less), and the longest a robbed store stays as it is with players still in it. Theirs is two minutes
    # (igb_smashandgrab_store_cooldown); a store pays $1,000-2,000, so ours is longer.
    "cooldownMs": 600000,
    # How near the server wants the player to be for each action (metres, allowing for lag).
    "bagRange": 3.0, "tillRange": 2.0,
    # A clerk exists while a player is within spawnRange of his post and is removed beyond despawnRange.
    "spawnRange": 80.0, "despawnRange": 120.0,
}

# ---- shops without Rockstar's till scene (clothes shops, gun shops) -----------------------------------------------
OURS.update({
    "simpleEmptyMs": 10000,     # how long their clerk takes to empty the till (at speed 1.0)
    "clothesCash": 0.5,         # a clothes shop's till against a store's
    "gunsCash": 3.0,            # a gun shop's
    "gunsWanted": 2,            # stars for holding up a gun shop, at least
    "gunsFight": 50,            # out of 100 gun shop clerks, how many go for their gun the moment they are aimed at
    "gunsArmed": 80,            # of the rest, how many draw once nobody is aiming at them
    "gunsAccuracy": 40,
})

# Where the till and the cash bag are in each kind of clothes shop, measured in the game from Rockstar's
# spot for the assistant: metres to her right, in front of her, above her floor
# (tools/fivem/snippets/robbery_clothes_look.lua and robbery_clothes_probe.lua). The high-end shop (Ponsonbys)
# has a card terminal on a lower part of the desk instead of a till: ours (Joe, 2026-11-29) is a till on the
# desk's front ledge by the monitor (`addTill`, made by pd_robbery/client/tills.lua; placed with
# tools/fivem/snippets/till_try.lua: its origin 1.04 m up, the ledge 0.92 m), facing the customer as she does. It
# stood 1.35 m out until 2026-11-30, and their till scene then wanted her 0.2 m closer to the desk than she can stand:
# she was snapped there as it started (tools/playtest/scene_jumps.py). At 1.15 m it is still on the ledge (which runs
# 0.3 m back before the desk top steps up 4 cm) and she stands on her spot. The desk is 0.7 m deep behind it, so a
# robber empties it from that far back (`reach`; Rockstar's is 0.5 m).
CLOTHES_LAYOUT = {
    "low": {"till": (-1.03, 0.85, 1.07), "bag": (-0.4, 1.0, 0.97)},
    "mid": {"till": (-0.07, 0.91, 1.07), "bag": (0.5, 1.0, 0.97)},
    "high": {"till": (0.3, 1.15, 1.04), "bag": (-0.4, 0.9, 0.94), "addTill": "prop_till_01", "reach": 0.7},
}

# The same for the gun shops (both of their interiors measure alike): the till stands at an angle to the
# clerk, so it also has a heading, in degrees left of the way he faces.
GUNS_LAYOUT = {"till": (-0.94, 0.68, 1.12), "tillTurn": 16.0, "bag": (0.4, 1.2, 1.02)}

# The same for the tattoo parlours, per interior, from Rockstar's spot for the artist (pd_tattoo's shops.tsv;
# in v_tattoo he stands by the chair and walks over to the till on the counter). Measured with
# tools/fivem/snippets/tattoo_counter_objects.lua (the till, prop_till_01) and robbery_clothes_probe.lua (the
# counter top). tillTurn: the way the till faces, in degrees left of the way the artist faces.
TATTOO_LAYOUT = {
    "v_tattoo": {"till": (2.1, 0.03, 1.12), "tillTurn": 53.3, "bag": (2.47, 0.32, 1.0)},
    "v_tattoo2": {"till": (-0.34, 1.42, 1.12), "tillTurn": -25.9, "bag": (0.4, 1.0, 1.0)},
}

# Barber shops (ours: GTA Online doesn't let you rob them): the till and the bag on the counter, in the barber's
# own frame (her idle spot from Rockstar's GET_HAIRDO_SHOP_DATA, facing her heading), measured per interior with
# snippets/tattoo_counter_objects.lua and robbery_clothes_probe.lua. The barbers keep their till right by her; the
# salon's hairdresser walks to the reception desk.
BARBER_LAYOUT = {
    "v_barbers": {"till": (0.635, 0.879, 1.098), "tillTurn": -10.8, "bag": (0.1, 1.1, 0.98)},
    "v_hairdresser": {"till": (3.824, 4.295, 0.861), "tillTurn": 78.9, "bag": (4.033, 5.749, 1.13)},
}

# The mask stall (ours: GTA Online doesn't let you rob it), in the assistant's frame (Rockstar's spot,
# tools/clothing/maskshop.json). The stall has no till of its own: pd_clothing (client/maskclerk.lua) hides its
# hat rack and puts a market table (top 0.84 m above his floor, 0.6-1.2 m out, 0.0-1.5 m right) with a till
# (prop_till_01, 0.3 m right, 0.88 m out) in its place, so the bag on it is in reach from the pavement (1.9 m).
# Nobody can walk round the table (the mask rack stands in front of the gap at its left end: a ped walked there
# got stuck), so a robber empties the till by hand from the pavement, across the table: "front" metres in
# front of the till (pd_robbery's Rob.tillSpot). Measured with a height grid like
# snippets/robbery_clothes_probe.lua's.
MASK_LAYOUT = {"till": (0.3, 0.88, 0.96), "tillTurn": 0.0, "bag": (1.0, 0.9, 0.86), "front": 0.75}

# Stores Rockstar calls by number, by the name on the sign.
KIND_LABELS = {"247": "24/7", "liquor": "Rob's Liquor", "gas": "LTD Gasoline"}

# Ours: posts whose till scene_fit.py would move, kept where the map has it. The salon's reception desk has a lower
# shelf behind a front panel: its till moved 0.2 m out came through the panel (recorded 2026-11-29), which the
# probes of scene_fit.py can't see; where it stands, their scene was checked on a recording (the shops batch).
NO_TILL_MOVE = {"HAIRDO_SHOP_01_BH"}
