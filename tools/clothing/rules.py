"""Hand-written rules for the clothing catalogue: what is sold, how tags are treated, how items are
grouped into menus, and which words mark formal wear. build_catalog.py applies them; its report lists
anything these rules don't cover yet (unknown tags, items in the catch-all groups).
"""

# Slots sold in this version. Neckwear (c7) joins with the layering step; masks (c1) are sold at the
# mask shop only, as Rockstar's mask shop lists them (masks_<sex>.json, build_catalog.mask_entries).
SOLD_SLOTS = ("c11", "c4", "c6", "p0", "p1", "p2", "p6", "p7")

# Only what the game had on this build is sold (Joe, 2026-11-17: the new clothes wait for their measuring). The
# server moved to a newer build; every measurement and every answer of Rockstar's rules was made on this one.
# items_<build>.json (compare_dumps.py --save) has how many drawables each slot had then; newer ones are left out.
# None sells everything the dump has.
SELL_ONLY_BUILD = 3258

MENUS = {
    "c11": "Tops", "c8": "Tops", "c4": "Pants", "c6": "Shoes", "p0": "Hats", "p1": "Glasses",
    "p2": "Accessories", "p6": "Accessories", "p7": "Accessories", "c3": "Accessories", "c1": "Masks",
}

TIER_NAMES = ("Cheap (Discount Store, Binco)", "Mid (Suburban)", "Expensive (Ponsonbys)", "Masks (Vespucci Movie Masks)")
MASK_TIER = 3
TIER_SPLIT = (0.40, 0.35)  # share of each menu group's garments that goes to cheap and mid; the rest is expensive

# Shop price bands (low, high) per tier. Inside a band a garment's price follows its rank in its menu
# group (the game's price, or an estimate, only decides the ranking), scaled by GROUP_PRICE_FACTOR and
# kept inside the band. Every colour of a garment costs the same.
TIER_BANDS = ((20, 300), (150, 1500), (800, 8000), (40, 2000))
GROUP_PRICE_FACTOR = {
    "Coats": 1.6, "Suit Jackets": 1.5, "Jackets": 1.3, "Sweaters": 1.1, "Hoodies": 1.0, "Vests": 0.9,
    "Dress Shirts": 0.9, "Suit Vests": 1.0,
    "Shirts": 0.9, "Polo Shirts": 0.8, "T-Shirts": 0.6, "Crop Tops & Swimwear": 0.6, "Nightwear": 0.8,
    "Other Tops": 0.9, "Suit Pants": 1.1, "Jeans": 0.9, "Cargo & Work Pants": 0.9, "Sweatpants": 0.7,
    "Shorts": 0.6, "Skirts": 0.8, "Leggings": 0.6, "Other Pants": 0.8, "Boots": 1.2, "Smart Shoes": 1.3,
    "Sneakers": 1.0, "Heels & Flats": 1.0, "Sandals": 0.5, "Other Shoes": 0.9, "Helmets": 1.2, "Hats": 0.8,
    "Caps": 0.6, "Beanies": 0.5, "Glasses": 0.8, "Watches": 1.6, "Earrings": 0.9, "Bracelets": 0.8,
    "Gloves": 0.5, "Chains": 1.4, "Necklaces": 1.2, "Scarves": 0.7, "Ties": 0.6,
    "Animals": 1.0, "Horror": 1.0, "Festive": 0.9, "Bandanas & Balaclavas": 0.5, "Tactical": 1.2,
    "Characters": 1.1, "Other Masks": 0.9,
}

# The six outfits the character creator hands out (src/CharacterCreator Main.cs): free and always owned.
# (Male c8 10 is the white shirt under the Formal outfit's sports coat.)
STARTER_ITEMS = {
    "m": {("c11", 0, 0), ("c11", 4, 0), ("c11", 1, 0), ("c4", 1, 0), ("c4", 10, 0), ("c4", 0, 0),
          ("c6", 1, 0), ("c6", 10, 0), ("c8", 10, 0)},
    "f": {("c11", 9, 0), ("c11", 6, 0), ("c11", 0, 0), ("c4", 0, 0), ("c4", 6, 0), ("c4", 1, 0),
          ("c6", 1, 0), ("c6", 0, 0), ("c6", 3, 0)},
}

# Arms and under-layer of the base-game tops, which carry no data of their own in the game files:
# {sex: {top drawable: (arms drawable, (under-layer drawable, texture))}}. These are the "requisites"
# Rockstar's scripts hold for them (rockstar.py; GET_PED_COMPONENT_ITEM_REQUISITE_MP), and they win
# over what the ready-made outfits suggest. Jackets are in BASE_JACKETS instead.
BASE_TOP_OVERRIDES = {
    "m": {0: (0, (15, 0)), 1: (0, (15, 0)), 2: (2, (15, 0)), 5: (5, (15, 0)), 8: (8, (15, 0)), 9: (0, (15, 0)),
          12: (12, (15, 0)), 13: (11, (15, 0)), 14: (4, (15, 0))},
    "f": {0: (0, (3, 0)), 2: (2, (3, 0)), 3: (3, (3, 0)), 4: (4, (3, 0)), 5: (4, (3, 0)), 9: (9, (3, 0)),
          11: (11, (3, 0)), 12: (12, (3, 0)), 13: (4, (13, 0)), 14: (14, (3, 0)), 15: (15, (3, 0))},
}

# DLC tops that Rockstar's shop puts on differently from what their data forces: {sex: {top drawable: (arms
# drawable, (under-layer drawable, texture))}}. Their try-on of the Fleece Gilets (equip.py try m ... c11:501:0) takes
# off the long-sleeved top the data forces under them and gives bare arms 113; with the data's arms (4, made for
# those sleeves) and that top gone, the menu showed a gilet with no upper arms (2026-11-29). Theirs was photographed
# front and back (2026-11-30): clean.
TOP_AS_ROCKSTAR = {
    "m": {501: (113, (15, 0))},
    "f": {},
}

# ---- Jackets and under-layers (layering.py, fit.py) -----------------------------------------------
# The under-layer drawable that shows nothing: the one Rockstar's scripts use for "nothing" (their
# rules test for exactly it).
UNDER_NONE = {"m": 15, "f": 3}
# Every under-layer drawable that shows nothing. The game's own data puts several different ones
# under closed female tops; all of them count as "nothing under it" (checked: holes.py blanks).
UNDER_BLANKS = {"m": {15}, "f": {2, 3, 6, 14}}
# Base-game jackets carry no tags, so they are listed here: {top drawable: arms to try first}.
# (Male: track jacket, sports coat, leather jacket, open hoodie, closed jacket, waistcoat.
#  Female: denim jacket, tux, blazer, cropped biker, track jacket.)
BASE_JACKETS = {     # the arms are their scripts' requisites too
    "m": {3: 1, 4: 1, 6: 12, 7: 1, 10: 1, 11: 11},
    "f": {1: 5, 6: 5, 7: 6, 8: 5, 10: 7},
}
# Base-game shirts and the under-layer drawables that are their under-jacket versions, colour for
# colour (DLC shirts carry this as links in the game data): {top drawable: [under-layer drawables]}.
# Checked by eye with `audit.py forms`.
BASE_UNDER_FORMS = {
    "m": {0: [0, 2], 1: [1, 14], 5: [5], 8: [8], 9: [9], 13: [13]},
    "f": {0: [0, 1], 4: [4], 5: [5], 11: [11], 12: [12], 13: [13], 15: [15]},
}
# Base-game under-layers that are one garment in two cuts (closed and open collar, or for closed and
# open jackets), colour for colour: {the one it is sold as: [its other cuts]}. Male: business shirt,
# suit vest.
BASE_UNDER_TWINS = {"m": {10: [11], 3: [4]}, "f": {}}
# Base-game waistcoats (tops without sleeves that take an under-layer) and the base-game under-layers
# made for them: shirts with sleeves of their own ("vest shirts"). DLC ones are found by their tags.
WAISTCOATS = {"m": {11}, "f": set()}
WAISTCOAT_SHIRTS = {"m": {6, 7}, "f": set()}
# A woman's jacket is never worn over nothing: the game always puts at least a bikini top under it.
BARE_CHEST_ALLOWED = {"m": True, "f": False}

# ---- Accessories against tops ---------------------------------------------------------------------
# Arm types (arms drawables, component 3) whose sleeves cover the wrists, checked in-game with
# `tools/clothing/audit.py armtypes`: a watch vanishes into the cuff or a bracelet pokes out over it.
# The other audited arm types leave the wrists bare. A top also covers the wrists when it is tagged
# LONG_SLEEVE (some arm types carry both short- and long-sleeved tops). An arm type in neither set
# hasn't been checked: the build treats it as covered and lists it in the report.
WRISTS_COVERED_ARMS = {"m": {1, 4, 6, 12, 14}, "f": {3, 6, 7}}
WRISTS_BARE_ARMS = {
    "m": {0, 2, 5, 8, 11, 114, 198},
    "f": {0, 1, 2, 4, 5, 9, 11, 12, 14, 15, 131, 153, 161},
}
# Neck items (component 7) by kind, from their restriction tags, or their name for base-game items.
# Tops (and the under-layer they bring) tagged BLOCK_CHAINS / BLOCK_SCARFS take these off: Rockstar's
# own outfits never pair a chain with a BLOCK_CHAINS top.
NECK_CHAIN_TAGS = {"CHAIN", "ALT_CHAIN", "BIG_CHAIN", "HOOP_NECKLACE", "LONG_NECKLACE", "BEAD_NECKLACE",
                   "EPSILON_CHAIN", "EPSILON_CHAIN_ALT"}
NECK_SCARF_TAGS = {"SCARF", "JACKET_SCARF", "LUXE_SCARF", "DESERT_SCARF"}
NECK_CHAIN_WORDS = ("chain", "necklace", "pendant")
NECK_SCARF_WORDS = ("scarf",)
NECK_NONE = {"m": 0, "f": 0}  # the empty neck drawable

# ---- Restriction tags -------------------------------------------------------------------------------
# An item is only sold when every tag it carries is in one of these sets (or matches a benign pattern:
# CREW_*, PARA_ALT*, *_DRAW_n, *_CLOTH, DRAW_n). Anything else is "unknown" and keeps the item out.

# Never sold from a clothes shop: full-body suits, mission gear, parts that only work inside an outfit.
BLOCKING_TAGS = {
    "OUTFIT_ONLY", "OUTFIT_CHECKS", "OUTFIT_GLOVES", "MORPH_SUIT", "MORPH_SUIT_NO_HEAD", "HEIST_GEAR",
    "COMBAT_GEAR", "SCUBA_GEAR", "SCUBA_FLIPPERS", "SCUBA_SOCKS", "JUGG_SUIT", "PILOT_SUIT", "SANTA_SUIT",
    "GORKA_SUIT", "SASQUATCH_SUIT", "CAT_SUIT", "DEADLINE_OUTFIT", "NIGHT_VISION", "REBREATHER", "GAS_MASK",
    "HAZ_HOOD", "HAZ_MASK", "DUMMY", "DUNGAREES", "DRESS", "DRESS_LEGS", "MINI_DRESS", "HIPSTER_DRESS",
    "ROMPER_DRESS", "SILK_ROBE", "BARE_FEET", "FORCE_BALD", "FORCE_PROP", "CLIFFORD_REMOTE", "ARMOUR",
}

# Sold later, with the layering step: they need a rule about what they're worn with. {slot: {tag: reason}}
PENDING_TAGS = {
    "c11": {
        "ALT_JBIB": "alternate version of another top (layering step)",
    },
}

# Tags that only keep an item out of some slots. OUTFIT_CHECKS marks items Rockstar's scripts check
# against the rest of the outfit: for boots and trousers that check is boot-against-trouser, which
# legfit.py measures in-game instead, so there it doesn't block.
SLOT_ALLOWED_TAGS = {"c4": {"OUTFIT_CHECKS"}, "c6": {"OUTFIT_CHECKS"},
                     # Gloves (arms slot) are tagged as heist gear, but GTA Online sells them to everyone.
                     "c3": {"HEIST_GEAR", "COMBAT_GEAR"}}
# The second version of a pair of trousers or boots (tucked / cut down): never sold as a garment of
# its own, the menu swaps to it when the pairing needs it (legfit.py).
ALT_VERSION_TAGS = {"c4": "ALT_LEGS", "c6": "ALT_FEET"}

# Understood and acted on by the build or the menu's resolver.
HANDLED_TAGS = {
    # Gloves: sold as styles, worn in the version for the arms the top needs (holes.py gloves).
    "GLOVES",
    # Boots against trousers: which version of each goes with which, measured by legfit.py.
    "ALT_FEET", "ALT_LEGS", "KNEE_HIGH", "KNEE_HIGH_COMPAT", "HIGH_HEELS", "COWBOY_BOOTS",
    # Tops: jacket family. A top is only sold when the game also names its arms and under-layer.
    "JACKET", "OPEN_JACKET", "CLOSED_JACKET", "JACKET_ONLY", "HOODED_JACKET", "FITTED_HOOD", "HOOD_DOWN",
    "HOOD_UP", "HOOD_COMPAT", "HOOD_TUCKED", "OVER_JACKET", "UNDER_JACKET",
    # Tops that can't take neckwear: the resolver removes it.
    "BLOCK_CHAINS", "BLOCK_SCARFS", "BLOCK_SCARVES", "USE_JACKET_SCARF", "JACKET_SCARF",
    # Has a tucked / alternate version elsewhere in the list (each version is its own item).
    "HAS_ALT_VERSION", "NO_ALT", "TUCKED", "OPEN_COLLAR", "CLOSED_COLLAR", "HAS_TAILS_VERSION",
    "TAILS_VERSION", "TAILS_JACKET",
    # Logos and decals: the decal slot is cleared unless the top forces one.
    "MULTI_DECAL", "TAT_DECL", "TAT_DECL_NO_SAVE", "NO_CREW_EMBLEM", "BACK_LOGO", "BACK_CREW_LOGO",
    "ACCS_DECL",
}

# Descriptive only: garment type or which update it came from. No effect on what it can be worn with.
BENIGN_TAGS = {
    "LONG_SLEEVE", "LOOSE_FIT", "SKINNY", "SHORTS", "SKIRT", "HIGH_WAIST", "STOCKINGS", "LACE_PANTIES",
    "HAT", "HEADSCARF", "EAR_PIECE", "LIGHT_UP", "ANIM_OVERRIDE", "CASINO_ITEM", "CAR_MEET_ITEM",
    "MUSIC_STUDIO_ITEM", "LOW_BOMB", "LOW2_BOMB", "JAN_BOMB", "LUXE_BOMB", "LUXE_COAT", "LUXE_SWEAT",
    "LOW_SWEAT", "COMBAT_SWEAT", "VNECK_SWEAT", "COMBAT_TOP", "SWEAT_VEST", "VEST", "BASIC_VEST",
    "BIKER_VEST", "TUX_VEST", "VEST_SHIRT", "TUX_JACKET", "TUX_PANTS", "TUX_SHIRT", "SMOKING_JACKET",
    "SILK_PYJAMAS", "SCRUFFY_JACKET", "HTB_JACKET", "CREW_JACKET", "CUFFED_SHIRT", "HIGH_ROLLER_SHIRT",
    "SHIRT_BRACES", "BRACES", "LOW2_OPEN_CHECK", "OPEN_SHORT", "OPEN_SHORT_2", "GILET_JBIB",
    "OVERCOAT_JBIB", "ARMOUR_SHIRT", "HAIR_SHRINK", "$",
}
BENIGN_TAG_PREFIXES = ("CREW_", "PARA_ALT", "DRAW_")

# ---- Menu groups ------------------------------------------------------------------------------------
# {slot: [(group, words), ...]}: the first group with a word found in " item name " (lower case) wins.
# The last entry of each slot is the catch-all.
GROUPS = {
    "c11": [
        ("Hoodies", (" hoodie", " hooded", " hood ")),
        ("Suit Jackets", (" suit", " blazer", " tuxedo", " sports coat", " smoking", " fitted open",
                          " fitted closed", " double", " dinner", " tailcoat")),
        ("Coats", (" coat", " parka", " puffer", " overcoat", " trench", " waterproof", " anorak")),
        ("Vests", (" vest", " waistcoat", " gilet", " cut ", " kutte")),
        ("Nightwear", (" pajama", " pyjama", " robe ")),
        ("Jackets", (" jacket", " bomber", " biker", " blouson", " windbreaker", " denim", " tracksuit",
                     " track top", " varsity", " leather", " racing", " harrington")),
        ("Sweaters", (" sweater", " sweatshirt", " pullover", " cardigan", " knit", " turtleneck",
                      " jumper", " crew neck", " roll neck")),
        ("Polo Shirts", (" polo",)),
        ("Crop Tops & Swimwear", (" crop", " bikini", " bustier", " corset", " bralette", " bra ", " tube",
                                  " swimsuit", " halter", " bandeau")),
        ("T-Shirts", (" t-shirt", " tee ", " tees ", " v neck", " v-neck", " tank", " jersey", " motocross",
                      " baseball shirt", " football shirt", " class of ")),
        ("Shirts", (" shirt", " shortsleeve", " tucked", " untucked", " office", " flannel", " check",
                    " plaid", " hawaiian", " uniform", " service", " blouse", " unbuttoned", " buttoned")),
        ("Other Tops", ()),
    ],
    # Under-layers sold on their own: they only go on under a jacket that takes them.
    "c8": [
        ("Suit Vests", (" vest ", " waistcoat")),
        ("Dress Shirts", ()),
    ],
    "c4": [
        ("Shorts", (" shorts", " boards", " trunks", " swim")),
        ("Skirts", (" skirt",)),
        ("Sweatpants", (" sweatpants", " sweats", " track", " joggers", " jogging", " tracksuit")),
        ("Suit Pants", (" suit", " tuxedo", " slacks", " trousers", " dress pants", " pleated", " chino")),
        ("Leggings", (" leggings", " tights", " yoga")),
        ("Cargo & Work Pants", (" cargo", " combat", " work", " utility", " tactical", " camo", " service")),
        ("Jeans", (" jeans", " denim", " regular fit", " skinny", " slim fit", " bootcut", " loose fit",
                   " straight")),
        ("Other Pants", ()),
    ],
    "c6": [
        ("Boots", (" boots", " boot ", " chelsea")),
        ("Smart Shoes", (" loafers", " oxfords", " brogues", " wingtips", " smart", " dress shoes",
                         " moccasins", " derby", " monk")),
        ("Sandals", (" flip-flops", " sandals", " slides", " sliders", " espadrilles", " clogs")),
        ("Heels & Flats", (" heels", " pumps", " platforms", " stilettos", " wedges", " flats", " courts")),
        ("Sneakers", (" sneakers", " trainers", " hi top", " high top", " skate", " runners", " plimsolls",
                      " low top", " canvas")),
        ("Other Shoes", ()),
    ],
    "p0": [
        ("Helmets", (" helmet",)),
        ("Caps", (" cap ", " snapback", " trucker", " forwards", " backwards", " visor")),
        ("Beanies", (" beanie", " bobble", " knit")),
        ("Hats", ()),
    ],
    "c3": [("Gloves", ())],
    "p1": [("Glasses", ())],
    "p2": [("Earrings", ())],
    "p6": [("Watches", ())],
    "p7": [("Bracelets", ())],
    "c1": [
        ("Animals", (" pig", " monkey", " ape", " bear", " horse", " owl", " eagle", " raven", " crow", " cat ",
                     " dog", " wolf", " fox", " boar", " bull", " lion", " tiger", " panda", " rat", " bunny",
                     " rabbit", " hen", " chicken", " frog", " toad", " shark", " croc", " lizard", " deer",
                     " stag", " moose", " mouse", " pug", " poodle", " unicorn", " dino", " t-rex", " parrot")),
        ("Horror", (" zombie", " skull", " skeleton", " demon", " devil", " ghost", " ghoul", " mummy",
                    " vampire", " witch", " monster", " alien", " clown", " psycho", " creep", " corpse",
                    " hockey", " slasher", " evil", " scarecrow", " pumpkin")),
        ("Festive", (" santa", " elf", " reindeer", " snowman", " xmas", " christmas", " festive", " gingerbread",
                     " pudding", " turkey", " valentine", " heart")),
        ("Bandanas & Balaclavas", (" bandana", " balaclava", " ski ", " knit", " scarf", " tied", " face mask",
                                   " neck gaiter", " snood", " wrap")),
        ("Tactical", (" gas mask", " respirator", " filter", " tactical", " combat", " military", " breather")),
        ("Characters", (" impotent rage", " pogo", " space ranger", " robot", " cyborg", " android", " ninja",
                        " luchador", " president", " celebrity", " character", " hero", " villain")),
        ("Other Masks", ()),
    ],
}

# Garments with one of these words always go to the expensive shops, whatever their price.
FORMAL_WORDS = (" suit", " tuxedo", " blazer", " waistcoat", " loafers", " oxfords", " brogues",
                " wingtips", " sports coat", " dress shoes", " slacks", " smoking")
