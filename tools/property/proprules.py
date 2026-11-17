"""Our own rules for the apartments and garages (pd_property). Everything else comes from Rockstar's code
(rockstar.py)."""

# What is sold: Dynasty 8's classic properties (low / medium / high-end apartments, the stilt houses, the
# standalone garages, the Eclipse Towers custom apartments). Their offices, clubhouses and the rest are other
# systems. The Eclipse Blvd Garage (129) is its own system and comes later (PLAN.md, M12).
SOLD = list(range(1, 86))

# Their owned-property slots that hold an apartment or garage (MP_Globals_Saved_General.sch:
# PROPERTY_OWNED_SLOT_APT_1..10), in the order their replace menu walks them (SETUP_REPLACE_PROPERTY_MENU).
# Slot 7 (APT_6) is behind their tunable bENABLE_BIKER_PROPERTY, on in Online.
APT_SLOTS = [0, 1, 2, 3, 4, 7, 23, 24, 27, 28]

# Each owned slot's 13 display slots for vehicles (MP_Globals_Saved_General.sch: 10 cars + 3 bikes). The
# first display slot of each owned slot, from their DISPLAY_SLOT_START_* constants (rockstar.py reads them).

# Routing buckets for property instances (Online: one script instance per owner and owned slot).
BUCKET_BASE = 20000
BUCKET_COUNT = 2000

# The stilt houses of their base B (PROPERTY_STILT_APT_1_BASE_B .. 4_B: 73-76) have their arrival point
# (MP_PROP_ELEMENT_ENTRY_LOC, entrance[0].vInPlayerLoc) at Eclipse Towers, 624 m from the house, in their
# metadata and in their own debug table alike (copied from the high-end base). We arrive there and fall
# through the map. Ours: an arrival point this far from the property's own exit is replaced by their buzzer's
# inside spot (house.buzzerEnter.vInsidePlayerPos) moved ENTRY_INWARD_M into the house, facing away from the
# door: on the base A houses that is within half a metre of their own arrival point.
ENTRY_MAX_FROM_EXIT_M = 30.0
ENTRY_INWARD_M = 0.6
