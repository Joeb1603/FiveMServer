"""Ask Rockstar's own clothing rules about our items.

    python tools/clothing/rockstar.py torso m       arms their rules give each jacket over each kind of
                                                    under-layer, next to what fit.py measured
    python tools/clothing/rockstar.py under m       which shirt goes under which jacket by their rules, and
                                                    in which cut: written to under_<sex>.json
    python tools/clothing/rockstar.py legs m        which version of boots and trousers their rules use
                                                    for every pair, and the pairs they refuse: legs_<sex>.json
    python tools/clothing/rockstar.py toplegs m     the trousers their rules don't let a top be worn with
                                                    (tux jackets, tailcoats, tucked shirts...): toplegs_<sex>.json
    python tools/clothing/rockstar.py hats f        the hats their clothes shop greys out per hairstyle, and
                                                    the ones their barber takes off: hats_<sex>.json
    python tools/clothing/rockstar.py swaps m       what their equip code swaps in for a worn item that refuses
                                                    the one going on, every pair in mix_<sex>.json: swaps_<sex>.json.gz
    python tools/clothing/rockstar.py nones m       the same for their "none" rows (no hat, no glasses... no mask):
                                                    what refuses the slot emptied, and what goes on instead: nones_<sex>.json
    python tools/clothing/rockstar.py last m        what their shop controller notes as the last top / under-jacket
                                                    item for every top worn: last_<sex>.json
    python tools/clothing/rockstar.py wrist m       the tops their shop greys out watches and bracelets
                                                    under: wrist_<sex>.json
    python tools/clothing/rockstar.py gloves m      which glove drawable is which bare arms' gloved version
                                                    by their table: gloves_<sex>.json
    python tools/clothing/rockstar.py neck m        which neck items (chains, scarves, ties) their shop
                                                    offers with every top and every jacket over every
                                                    under-layer, colour by colour, which of those their
                                                    equip code lets stay on, and what it does to the
                                                    under-layer for the rest (a closed collar under a
                                                    tie): neck_<sex>.json (needs the built catalogue;
                                                    tens of minutes, several processes; no game needed)
    python tools/clothing/rockstar.py mix m         their equip check (CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP)
                                                    for every pair of things the menu can put on in two
                                                    slots, where one is an accessory, plus the garment
                                                    pairs for the report: mix_<sex>.json (same)

The rules are functions in the game's script source (stuff-for-claude/GTAV Source, not part of this
repo). rscript.py runs them as they are; this module supplies the game natives they call, answered
from our dump of the game's items (tools/clothing/raw), and turns our items into the enum values
the scripts work with and back. The source is older than the game build the server runs: an item
newer than it is judged by its tags alone, which is how the scripts treat most recent clothes anyway.

Props are numbered as their DLC item lookup counts them (one list over every anchor); base-game props
by their named entries, matched to our dump through the scripts' own item data. A base-game item
their data has "moved to DLC" (outfit-only, refused by every check) is asked about as the DLC item of
the same shape (stand_in). Ownership stats read as "owns everything"; where their equip code only
takes an item the player owns, the candidates are returned in order and the menu picks at run time.
"""
import gzip
import json
import re
import sys
import time
from collections import Counter, defaultdict
from pathlib import Path

import rscript
from build_catalog import Sex, display_name
from rscript import Script, Sym

FILES = ["singleplayer/include/private/ped_component_data.sch",
         "singleplayer/include/public/ped_component_public.sch",
         "singleplayer/include/private/shops/clothes_shop_private.sch"]
ENUM_FILES = ["singleplayer/include/globals/ped_component_globals.sch",
              "singleplayer/include/private/shops/shop_private.sch",
              "singleplayer/include/globals/shop_globals_TU.sch"]
# Component slot -> the name the scripts give it (their enum values are <NAME>_FMM_<drawable>_<colour>).
SLOT_NAMES = {"c1": "BERD", "c3": "TORSO", "c4": "LEGS", "c5": "HAND", "c6": "FEET", "c7": "TEETH",
              "c8": "SPECIAL", "c9": "SPECIAL2", "c10": "DECL", "c11": "JBIB"}
MODELS = {"m": ("MP_M_FREEMODE_01", "FMM"), "f": ("MP_F_FREEMODE_01", "FMF")}
DUMMY = -99
# Constants their item data and shop code compare with, defined in files we don't read.
CONSTANTS = {"NUM_OF_PLAYABLE_PEDS": 3, "PED_COMPONENTS_PER_TYPE": 320,
             "ciCHARACTER_CREATOR_MAX_MICRO_MORPH": 20}     # screens_header_private.sch (not read)
# Our prop slots, and the scripts' anchor numbers (PED_PROP_POSITION) for them.
PROP_SLOTS = ("p0", "p1", "p2", "p6", "p7")
ANCHOR_SLOTS = {0: "p0", 1: "p1", 2: "p2", 6: "p6", 7: "p7"}
TAG_PREFIX = "DLC_RESTRICTION_TAG_"
HERE = Path(__file__).resolve().parent
# The shop menus neck items are sold from (an item's `locate`): chains, scarves, ties, necklaces, party necklaces.
NECK_MENUS = (88, 91, 92, 95, 244)
# The game's own component and prop slot numbers (commands the scripts take them from aren't in the
# files we read).
PED_COMPONENTS = {"PED_COMP_HEAD": 0, "PED_COMP_BERD": 1, "PED_COMP_HAIR": 2, "PED_COMP_TORSO": 3, "PED_COMP_LEG": 4,
                  "PED_COMP_HAND": 5, "PED_COMP_FEET": 6, "PED_COMP_TEETH": 7, "PED_COMP_SPECIAL": 8,
                  "PED_COMP_SPECIAL2": 9, "PED_COMP_DECL": 10, "PED_COMP_JBIB": 11,
                  "ANCHOR_HEAD": 0, "ANCHOR_EYES": 1, "ANCHOR_EARS": 2, "ANCHOR_MOUTH": 3, "ANCHOR_LEFT_HAND": 4,
                  "ANCHOR_RIGHT_HAND": 5, "ANCHOR_LEFT_WRIST": 6, "ANCHOR_RIGHT_WRIST": 7, "ANCHOR_HIP": 8}


def signed(value: int) -> int:
    return value - (1 << 32) if value >= (1 << 31) else value


class Rules:
    def __init__(self, sex_name: str, sex: Sex = None):
        self.sex = sex or Sex(sex_name)
        self.model = Sym(MODELS[sex_name][0])
        self.script = Script(FILES, ENUM_FILES, self.natives())
        enums = self.script.enums
        enums.update(PED_COMPONENTS)
        for name, value in CONSTANTS.items():
            enums.setdefault(name, value)
        self.worn = {}      # what "the ped" has on while a question is asked: {component number: (drawable, colour)}
        self.query = []     # the items of the shop query the scripts last set up
        self.listed = []    # what their shop menu builder listed: [(enum value, component type, disabled)]
        self.unknown = Counter()
        self.type_slot = {enums[f"COMP_TYPE_{name}"]: slot for slot, name in SLOT_NAMES.items()}
        self.slot_type = {slot: value for value, slot in self.type_slot.items()}
        self.by_hash = {signed(i.hash): i for items in self.sex.slots.values() for i in items if i.hash}
        # Items <-> the scripts' enum values. Base-game items have names in the enum; DLC items are
        # numbered on from the slot's ..._DLC marker (any order will do: the scripts only ever ask
        # for a DLC item's hash).
        self.value_of, self.item_of, self.marker = {}, {}, {}
        for slot, name in SLOT_NAMES.items():
            marker = enums.get(f"{name}_{MODELS[sex_name][1]}_DLC")
            if marker is None:
                continue
            self.marker[slot] = marker
            count = 0
            for item in self.sex.slots.get(slot, []):
                if item.is_base:
                    value = enums.get(f"{name}_{MODELS[sex_name][1]}_{item.drawable}_{item.texture}")
                    if value is None:
                        continue
                else:
                    value = marker + count
                    count += 1
                self.value_of[(slot, item.drawable, item.texture)] = value
                self.item_of[(slot, value)] = item
        self.at = {(i.slot, i.drawable, i.texture): i for items in self.sex.slots.values() for i in items}
        self.props_type = enums.get("COMP_TYPE_PROPS")
        self.prop_items = {}    # props as the scripts' enum values: {value: item}
        self.worn_props = {}    # what "the ped" has on its anchors: {anchor: (drawable, colour)}
        self.acquired = None    # SET_PED_COMP_ITEM_CURRENT_MP with "must be acquired": None = nothing is
        self.set_log = []       # what their equip code put on, in order: [(slot, (drawable, colour) or None)]
        self.number_props(sex_name)
        self.guard_owned_search()

    def guard_owned_search(self) -> None:
        """Their equip code (DO_VALIDATION_CHECKS_FOR_ITEM_MP), when nothing it has in mind fits, walks
        every item of the slot looking for one the player owns that fits: a full mix check on each, then
        SET_PED_COMP_ITEM_CURRENT_MP "must be acquired". With nothing owned (self.acquired is None) the
        second refuses every item, so the mix check can't change the outcome: it is skipped then (the
        walk itself still runs, so it ends where theirs does), which makes the swap tables several times
        quicker. With something owned (equip.py) it runs in full."""
        script = self.script
        script.natives["PD_SEARCH_OWNED"] = lambda s, v, c: self.acquired is not None
        guard = ("call", "PD_SEARCH_OWNED", [])
        found = []

        def guard_mix(statements):
            for s in statements:
                if s[0] != "if":
                    continue
                for n, (condition, body) in enumerate(s[1]):
                    if condition[0] == "call" and condition[1] == "CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP"                             and "SET_PED_COMP_ITEM_CURRENT_MP" in repr(body):
                        s[1][n] = (("and", guard, condition), body)
                        found.append(condition)
                    guard_mix(body)
                guard_mix(s[2])

        def walk(statements):
            for s in statements:
                kind = s[0]
                if kind == "while" and "bItemFound" in repr(s[1]) and "SET_PED_COMP_ITEM_CURRENT_MP" in repr(s[2]):
                    guard_mix(s[2])
                elif kind == "if":
                    for _, body in s[1]:
                        walk(body)
                    walk(s[2])
                elif kind in ("repeat", "for", "while"):
                    walk(s[3] if kind == "repeat" else s[4] if kind == "for" else s[2])
        walk(script.function("DO_VALIDATION_CHECKS_FOR_ITEM_MP")[2])
        if len(found) != 1:
            raise rscript.ScriptError(f"DO_VALIDATION_CHECKS_FOR_ITEM_MP: expected one owned-item search, found {len(found)}")

    def number_props(self, sex_name: str) -> None:
        """Props as the scripts' enum values. DLC props are numbered on from PROPS_<sex>_DLC in the
        order of the prop shop query (every anchor in one list, as their DLC item lookup counts them);
        base-game props have named entries, and the scripts' own item data says which prop each is."""
        enums, tag = self.script.enums, MODELS[sex_name][1]
        marker = enums[f"PROPS_{tag}_DLC"]
        self.marker["props"] = marker
        self.prop_query = [i for slot in PROP_SLOTS for i in self.sex.slots.get(slot, []) if i.hash]
        # The game's query lists DLC props pack by pack, every anchor mixed (raw/prop_order_<sex>,
        # read from the game by snippets/clothing_query_order.lua): their scripts count on from one
        # prop to the next in that order (the earrings menu does), so it has to be this one.
        order_file = HERE / "raw" / f"prop_order_{sex_name}.json.gz"
        if order_file.exists():
            import gzip
            with gzip.open(order_file, "rt", encoding="utf-8") as f:
                order = json.load(f)["hashes"]
            by_hash = {i.hash & 0xFFFFFFFF: i for i in self.prop_query}
            if set(order) == set(by_hash):
                self.prop_query = [by_hash[h] for h in order]
            else:
                print(f"warning: raw/prop_order_{sex_name} doesn't list the dump's props; numbering them slot by slot",
                      file=sys.stderr)
        for index, item in enumerate(self.prop_query):
            self.value_of[(item.slot, item.drawable, item.texture)] = marker + index
            self.prop_items[marker + index] = item
        names = [n for n in enums if re.fullmatch(rf"PROPS_{tag}_[A-Z_]+_\d+_\d+", n)]
        for name in names:
            value = enums[name]
            data = self.ask("GET_PED_COMP_DATA_FOR_ITEM_MP", self.model, self.props_type, value)
            slot = ANCHOR_SLOTS.get(data["ePropPos"]) if isinstance(data, dict) else None
            item = self.at.get((slot, data["iDrawable"], data["iTexture"])) if slot else None
            if item is not None and item.is_base:
                self.value_of.setdefault((slot, item.drawable, item.texture), value)
                self.prop_items.setdefault(value, item)

    # ---- natives ---------------------------------------------------------------------------------------

    def natives(self) -> dict:
        def tag(script, v, c):
            item = self.by_hash.get(v[0])
            name = script.const_names.get(str(v[1])) or str(v[1])[len(TAG_PREFIX):]
            return bool(item) and name in item.tags

        def name_hash(script, v, c):
            if v[2] == self.props_type and self.prop_items:
                item = self.prop_items.get(v[1])
                return signed(item.hash) if item is not None and item.hash and not item.is_base else -1
            slot = self.type_slot.get(v[2])
            if slot is None or not isinstance(v[1], int) or v[1] < self.marker.get(slot, 1 << 30):
                return -1
            item = self.item_of.get((slot, v[1]))
            return signed(item.hash) if item else -1

        def item_from_hash(script, v, c):
            item = self.by_hash.get(v[1])
            if item is not None and v[2] == self.props_type:
                # Props: any anchor (their DLC prop numbering is one list over every anchor).
                return self.value_of.get((item.slot, item.drawable, item.texture), DUMMY) if item.slot[0] == "p" else DUMMY
            slot = self.type_slot.get(v[2])
            if item is None or item.slot != slot:
                return DUMMY
            return self.value_of.get((slot, item.drawable, item.texture), DUMMY)

        def links(kind):
            def count(script, v, c):
                item = self.by_hash.get(v[0])
                return len(getattr(item, kind)) if item else 0

            def get(script, v, c):
                item = self.by_hash.get(v[0])
                link = getattr(item, kind)[v[1]] if item and 0 <= v[1] < len(getattr(item, kind)) else (0, 0, 0)
                for cell, value in zip(c[2:5], (signed(link[0]), link[1], link[2])):
                    if cell is not None:
                        cell.set(value)
                return 0
            return count, get

        def worn(index):
            def answer(script, v, c):
                return self.worn.get(v[1], (0, 0))[index]
            return answer

        def worn_hash(script, v, c):
            item = self.at.get((f"c{v[1]}", v[2], v[3]))
            return signed(item.hash) if item and item.hash else 0

        def worn_item(script, v, c):
            slot = self.type_slot.get(v[1])
            if v[1] == self.script.enums.get("COMP_TYPE_HAIR") and 2 in self.worn:
                # Hair isn't in our dump: base hairstyles have named entries, anything newer is DLC.
                tag = MODELS[self.sex.sex][1]
                return self.script.enums.get(f"HAIR_{tag}_{self.worn[2][0]}_{self.worn[2][1]}",
                                             self.script.enums.get(f"HAIR_{tag}_DLC", DUMMY))
            if slot is None:
                return DUMMY
            return self.value(slot, *self.worn.get(int(slot[1:]), (0, 0)))

        def setup_query(script, v, c):
            # (ped, shop, lock, components or props, ?, component number): every DLC item of that slot,
            # or every DLC prop of every anchor
            kind = str(v[3]) if len(v) > 3 else ""
            if kind in ("SHOP_PED_PROP", "1"):
                self.query = list(self.prop_query)
                return len(self.query)
            slot = f"c{v[5]}" if len(v) > 5 and isinstance(v[5], int) and v[5] >= 0 and kind in ("SHOP_PED_COMPONENT", "0") else None
            self.query = [i for i in self.sex.slots.get(slot, []) if i.hash] if slot else []
            return len(self.query)

        def prop_struct(item):
            return rscript.Struct(m_nameHash=signed(item.hash), m_lockHash=signed(item.lock) if item.lock else 0,
                                  m_locate=item.locate, m_cost=item.cost, m_eAnchorPoint=int(item.slot[1:]),
                                  m_propIndex=item.drawable, m_textureIndex=item.texture, m_textLabel=item.label,
                                  m_eShopEnum=0, m_eCharacter=0)

        def comp_struct(item):
            return rscript.Struct(m_nameHash=signed(item.hash), m_lockHash=0, m_locate=item.locate, m_cost=item.cost,
                                  m_eCompType=int(item.slot[1:]), m_drawableIndex=item.drawable,
                                  m_textureIndex=item.texture, m_textLabel=item.label, m_eShopEnum=0, m_eCharacter=0)

        def query_prop(script, v, c):
            item = self.query[v[0]] if 0 <= v[0] < len(self.query) and self.query[v[0]].slot[0] == "p" else None
            if c[1] is not None and item is not None:
                c[1].set(prop_struct(item))
            return 0

        def shop_item(kind):
            def answer(script, v, c):
                item = self.by_hash.get(v[0])
                if c[1] is not None and item is not None and (item.slot[0] == "p") == (kind == "prop"):
                    c[1].set(prop_struct(item) if kind == "prop" else comp_struct(item))
                return 0
            return answer

        def worn_prop(index):
            def answer(script, v, c):
                return self.worn_props.get(v[1], (-1, -1))[index]
            return answer

        def worn_prop_hash(script, v, c):
            item = self.at.get((ANCHOR_SLOTS.get(v[1], "?"), v[2], v[3]))
            return signed(item.hash) if item and item.hash else 0

        def prop_current(anchor):
            # What their GET_PED_PROP_CURRENT_FROM_LOOKUP answers: the prop worn on the anchor, else the
            # anchor's own "none" entry (theirs works the value out from the game's variation counts,
            # which aren't modelled here: worn glasses came out as 12, a hat).
            part = self.worn_props.get(anchor)
            if part and anchor in ANCHOR_SLOTS:
                return self.value(ANCHOR_SLOTS[anchor], *part)
            return self.script.call("GET_DUMMY_PROP_FOR_ANCHOR", anchor)

        def current_item(script, v, c):
            # GET_PED_COMP_ITEM_CURRENT_MP(ped, type[, anchor])
            if v[1] == self.props_type:
                return prop_current(v[2] if len(v) > 2 and isinstance(v[2], int) else 0)
            return worn_item(script, [None, v[1]], c)

        def set_current(script, v, c):
            # SET_PED_COMP_ITEM_CURRENT_MP(ped, type, item, must be acquired, ...): their equip code
            # dressing the ped. Only the slots our questions look at are tracked.
            kind, value, must = v[1], v[2], v[3] if len(v) > 3 else True
            slot = self.type_slot.get(kind)
            if kind == self.props_type:
                item = self.prop_items.get(value)
                if must and (self.acquired is None or item is None or not self.acquired(item)):
                    return False
                if item is not None:
                    self.worn_props[int(item.slot[1:])] = (item.drawable, item.texture)
                    self.set_log.append((item.slot, (item.drawable, item.texture)))
                else:
                    # An anchor's "none" entry: the prop comes off.
                    none = {self.script.enums.get(n): a for a, n in ((0, "PROPS_HEAD_NONE"), (1, "PROPS_EYES_NONE"),
                                                                     (2, "PROPS_EARS_NONE"), (6, "PROPS_LWRIST_NONE"),
                                                                     (7, "PROPS_RWRIST_NONE"))}
                    anchor = none.get(value)
                    if anchor is not None:
                        self.worn_props.pop(anchor, None)
                    self.set_log.append((f"p{anchor}" if anchor is not None else "p", None if anchor is not None else value))
                return True
            if slot is None:
                return True
            part = self.part(slot, value)
            if part is None:
                if value in (0, DUMMY) or must:
                    return not must
                return True
            item = self.at.get((slot, *part))
            if must and (self.acquired is None or item is None or not self.acquired(item)):
                return False
            self.worn[int(slot[1:])] = part
            self.set_log.append((slot, part))
            return True

        def query_component(script, v, c):
            item = self.query[v[0]] if 0 <= v[0] < len(self.query) else None
            cell = c[1]
            if cell is None or item is None:
                return 0
            cell.set(rscript.Struct(m_nameHash=signed(item.hash), m_lockHash=0, m_locate=item.locate, m_cost=item.cost,
                                    m_eCompType=int(item.slot[1:]), m_drawableIndex=item.drawable,
                                    m_textureIndex=item.texture, m_textLabel=item.label, m_eShopEnum=0, m_eCharacter=0))
            return 0

        def query_index(script, v, c):
            for index, item in enumerate(self.query):
                if signed(item.hash) == v[0]:
                    return index
            return -1

        def record(script, v, c):
            self.listed.append((v[5], v[6], v[10] if len(v) > 10 else 0))
            return 0

        def dlc_marker(script, v, c):
            return self.marker.get(f"c{v[1]}", DUMMY) if isinstance(v[1], int) else DUMMY

        def comp_from_type(script, v, c):
            slot = self.type_slot.get(v[0])
            return int(slot[1:]) if slot else -1

        forced_count, forced_get = links("forced")
        variant_count, variant_get = links("variants")
        # Props an item forces or has versions of (masks forcing a hat, say): (hash, value, anchor).
        forced_prop_count, forced_prop_get = links("forced_props")
        variant_prop_count, variant_prop_get = links("variant_props")

        def guess(value):
            def answer(script, v, c):
                return value
            return answer

        return {
            "HASH": lambda script, v, c: signed(rscript.joaat(v[0] if isinstance(v[0], str) else "")),
            "GET_HASH_KEY": lambda script, v, c: signed(rscript.joaat(v[0] if isinstance(v[0], str) else "")),
            "ENUM_TO_INT": lambda script, v, c: v[0],
            "INT_TO_ENUM": lambda script, v, c: v[1],
            "NATIVE_TO_INT": lambda script, v, c: v[0],
            "DOES_SHOP_PED_APPAREL_HAVE_RESTRICTION_TAG": tag,
            "GET_NAME_HASH_FROM_PED_COMP_ITEM": name_hash,
            "GET_PED_COMP_ITEM_FROM_NAME_HASH": item_from_hash,
            "GET_SHOP_PED_APPAREL_FORCED_COMPONENT_COUNT": forced_count,
            "GET_FORCED_COMPONENT": forced_get,
            "GET_SHOP_PED_APPAREL_VARIANT_COMPONENT_COUNT": variant_count,
            "GET_VARIANT_COMPONENT": variant_get,
            "GET_SHOP_PED_APPAREL_FORCED_PROP_COUNT": forced_prop_count,
            "GET_FORCED_PROP": forced_prop_get,
            "GET_SHOP_PED_APPAREL_VARIANT_PROP_COUNT": variant_prop_count,
            "GET_VARIANT_PROP": variant_prop_get,
            "IS_MP_BUSINESS_PACK_PRESENT": guess(True),
            "IS_MP_HIPSTER_PACK_PRESENT": guess(True),
            "IS_MP_VALENTINES_PACK_PRESENT": guess(True),
            "IS_MP_BEACH_PACK_PRESENT": guess(True),
            "NETWORK_IS_GAME_IN_PROGRESS": guess(True),
            "IS_PED_INJURED": guess(False),
            "DOES_ENTITY_EXIST": guess(True),
            "PLAYER_PED_ID": guess(1),
            "GET_ENTITY_MODEL": lambda script, v, c: self.model,
            "GET_PED_DRAWABLE_VARIATION": worn(0),
            "GET_PED_TEXTURE_VARIATION": worn(1),
            "GET_HASH_NAME_FOR_COMPONENT": worn_hash,
            "GET_PED_COMPONENT_ITEM_CURRENT_FROM_LOOKUP": worn_item,
            "GET_PED_PROP_CURRENT_FROM_LOOKUP": lambda script, v, c: prop_current(v[1]),
            "GET_PED_PROP_INDEX": worn_prop(0),
            "GET_PED_PROP_TEXTURE_INDEX": worn_prop(1),
            "GET_HASH_NAME_FOR_PROP": worn_prop_hash,
            "GET_SHOP_PED_QUERY_PROP": query_prop,
            "GET_SHOP_PED_PROP": shop_item("prop"),
            "GET_SHOP_PED_COMPONENT": shop_item("component"),
            "INIT_SHOP_PED_PROP": guess(0),
            "GET_PED_COMP_ITEM_CURRENT_MP": current_item,
            "SET_PED_COMP_ITEM_CURRENT_MP": set_current,
            # Not on a mission, no stats: their item data and mix checks ask these in passing.
            "IS_CURRENTLY_ON_MISSION_OF_TYPE": guess(False),
            "GET_MP_INT_CHARACTER_STAT": guess(0),
            "GET_MP_BOOL_CHARACTER_STAT": guess(False),
            "NETWORK_PLAYER_IS_CHEATER": guess(False),
            # The player's ownership stats for DLC items: everything counts as owned and seen.
            "IS_BIT_SET_SHOP_PED_APPAREL_SCRIPT": guess(True),
            "IS_MP_TATTOO_UNLOCKED": guess(True),
            "NETWORK_PLAYER_IS_BADSPORT": guess(False),
            "IS_PED_WEARING_RADIO_HEADSET": guess(False),
            "SETUP_SHOP_PED_APPAREL_QUERY_TU": setup_query,
            "SETUP_SHOP_PED_APPAREL_QUERY": setup_query,
            "GET_SHOP_PED_QUERY_COMPONENT": query_component,
            "GET_SHOP_PED_QUERY_COMPONENT_INDEX": query_index,
            "GET_SHOP_PED_QUERY_PROP_INDEX": query_index,
            "INIT_SHOP_PED_COMPONENT": guess(0),
            "INIT_SHOP_PED_PROP": guess(0),
            "RECORD_ITEM": record,
            "GET_DEFAULT_DLC_PED_COMPONENT_FOR_PED_COMPONENT": dlc_marker,
            "GET_PED_COMPONENT_FROM_TYPE": comp_from_type,
            # Nothing is locked, hidden behind an unlock or bought: the shop as a new player with every pack sees it.
            "IS_CONTENT_ITEM_LOCKED": guess(False),
            "IS_CONTENT_ITEM_LOCKED_BY_SCRIPT": guess(False),
            "IS_CLOTHING_ITEM_RESTRICTED_UNTIL_PURCHASED": guess(False),
            "DOES_PLAYER_PREFER_VISOR_UP": guess(False),
            "GET_THIS_SCRIPT_NAME": guess("clothes_shop_mp"),
            "IS_BIT_SET": lambda script, v, c: bool((v[0] >> v[1]) & 1) if isinstance(v[0], int) and isinstance(v[1], int) else False,
            "SET_BIT": lambda script, v, c: c[0].set((v[0] if isinstance(v[0], int) else 0) | (1 << v[1])) if c[0] else 0,
            "CLEAR_BIT": lambda script, v, c: c[0].set((v[0] if isinstance(v[0], int) else 0) & ~(1 << v[1])) if c[0] else 0,
            "TO_FLOAT": lambda script, v, c: float(v[0]),
            "ROUND": lambda script, v, c: int(round(v[0])),
            "FLOOR": lambda script, v, c: int(v[0] // 1),
            "CEIL": lambda script, v, c: int(-(-v[0] // 1)),
            "ABSI": lambda script, v, c: abs(v[0]),
            "ABSF": lambda script, v, c: abs(v[0]),
            "IMAX": lambda script, v, c: max(v[0], v[1]),
            "IMIN": lambda script, v, c: min(v[0], v[1]),
            "IS_STRING_NULL_OR_EMPTY": lambda script, v, c: not v[0] or isinstance(v[0], Sym),
            "IS_STRING_NULL": lambda script, v, c: not v[0],
            "ARE_STRINGS_EQUAL": lambda script, v, c: str(v[0]) == str(v[1]),
            "GET_STRING_FROM_TEXT_FILE": lambda script, v, c: v[0],
            "DOES_TEXT_LABEL_EXIST": guess(True),
            "IS_XBOX360_VERSION": guess(False), "IS_PS3_VERSION": guess(False), "IS_XBOX_PLATFORM": guess(False),
            "IS_PLAYSTATION_PLATFORM": guess(False), "IS_PC_VERSION": guess(True), "IS_JAPANESE_VERSION": guess(False),
            "IS_LAST_GEN_PLAYER": guess(False), "IS_COLLECTORS_EDITION_GAME": guess(False), "IS_SPECIAL_EDITION_GAME": guess(False),
        }

    # ---- items -----------------------------------------------------------------------------------------

    def value(self, slot: str, drawable: int, texture: int = 0) -> int:
        """Our item as the scripts' enum value (DUMMY for something they have no name for)."""
        return self.value_of.get((slot, drawable, texture), DUMMY)

    def part(self, slot: str, value: int):
        """An enum value back as (drawable, texture), or None."""
        item = self.prop_items.get(value) if slot[0] == "p" else self.item_of.get((slot, value))
        if item is not None and item.slot != slot:
            return None
        return (item.drawable, item.texture) if item else None

    def ask(self, function: str, *args):
        return self.script.call(function, *args)

    def shop_menu(self, menu: int, slot: str, **options) -> list:
        """Run their shop's DLC menu builder for one menu (an items' `locate` number) and component
        slot, for the outfit set with wear(): [((drawable, colour), enabled), ...] in menu order."""
        self.listed = []
        enums = self.script.enums
        args = {"fpSetupClothingItemForShop": Sym("RECORD_ITEM"), "sTempClothesInfo": rscript.Struct(),
                "iCurrentPed": 3 if self.sex.sex == "m" else 4, "eCurrentSubMenu": menu, "eType": self.slot_type[slot],
                "eCurrentJbib": self.value("c11", *self.worn.get(11, (0, 0))),
                "eCurrentSpecial": self.value("c8", *self.worn.get(8, (0, 0)))}
        args.update(options)
        _, params, _ = self.script.function("SETUP_MP_CLOTHES_DLC")
        self.script.invoke("SETUP_MP_CLOTHES_DLC", [(args[name], None) if name in args else None for name, _, _ in params])
        return [(self.part(self.type_slot.get(kind, slot), value), disabled == 0 or disabled is False) for value, kind, disabled in self.listed]

    def named_hashes(self) -> set:
        """Item hashes their source names one by one (HASH("DLC_MP_...") in a rule)."""
        if not hasattr(self, "_named"):
            self._named = set()
            for rel in FILES:
                text = (rscript.SOURCE / rel).read_text(encoding="latin-1")
                self._named |= {rscript.signed_hash(n) for n in re.findall(r'HASH\("(DLC_[^"]+)"\)', text)}
        return self._named

    def kind(self, slot: str) -> int:
        """The scripts' PED_COMP_TYPE_ENUM for one of our slots."""
        return self.props_type if slot[0] == "p" else self.slot_type[slot]

    def outfit_only(self, slot: str, part: tuple) -> bool:
        """Does their item data mark this as outfit-only? Base-game items re-released as DLC items are
        ("This means the item was moved to DLC"): their checks refuse them with everything."""
        value = self.value(slot, *part)
        if value == DUMMY:
            return False
        data = self.ask("GET_PED_COMP_DATA_FOR_ITEM_MP", self.model, self.kind(slot), value)
        return bool((data["iProperties"] >> self.script.enums["PED_COMPONENT_OUTFIT_ONLY_BIT"]) & 1)

    def stand_in(self, slot: str, part: tuple):
        """The part to ask their checks about for one of ours: itself, or for a base-game item their
        data has moved to DLC, the DLC item of the same shape (tagged DRAW_<drawable>) in the same
        colour where there is one. None when there is nothing to ask about."""
        key = (slot, *part)
        cache = self.__dict__.setdefault("_stand_in", {})
        if key not in cache:
            found = part
            if self.value(slot, *part) == DUMMY:
                found = None
            elif self.at[key].is_base and self.outfit_only(slot, part):
                same = [i for i in self.sex.slots[slot] if i.hash and f"DRAW_{part[0]}" in i.tags]
                pick = next((i for i in same if i.texture == part[1]), same[0] if same else None)
                found = (pick.drawable, pick.texture) if pick else None
            cache[key] = found
        return cache[key]

    def mix(self, slot_a: str, part_a: tuple, slot_b: str, part_b: tuple, worn: dict = None) -> bool:
        """CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP: may the item in slot_a be worn with the item in
        slot_b (the one being put on)? `worn` is what else the ped has on, as for wear(). Items their
        data has moved to DLC are asked about as the DLC item (stand_in); an item they have no
        name for at all can't be refused."""
        part_a, part_b = self.stand_in(slot_a, part_a), self.stand_in(slot_b, part_b)
        if part_a is None or part_b is None:
            return True
        self.wear(**dict(worn or {}, **{slot_a: part_a, slot_b: part_b}))
        return bool(self.ask("CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP", self.model, self.kind(slot_a),
                             self.value(slot_a, *part_a), self.kind(slot_b), self.value(slot_b, *part_b), 1))

    def wear(self, **parts) -> None:
        """What the ped the scripts look at is wearing for the next questions: wear(c11=(4, 0), c8=(15, 0))."""
        self.worn = {int(slot[1:]): tuple(part) for slot, part in parts.items() if slot[0] == "c"}
        self.worn_props = {int(slot[1:]): tuple(part) for slot, part in parts.items() if slot[0] == "p"}

    # ---- questions -------------------------------------------------------------------------------------

    def torso(self, jacket: tuple, under: tuple, legs: tuple = None):
        """The arms their rules put with a top (c11 drawable, colour) over an under-layer (c8 ...):
        an arms drawable, or None when the rules leave whatever the top itself forces."""
        value = self.ask("GET_TORSO_FOR_SPECIAL_AND_JBIB_COMBO", self.model, self.value("c8", *under),
                         self.value("c11", *jacket), self.value("c4", *legs) if legs else DUMMY)
        found = self.part("c3", value)
        return found[0] if found else None

    def under_allowed(self, jacket: tuple, under: tuple) -> bool:
        return bool(self.ask("DO_JBIB_AND_SPECIAL_CHECK_MP", self.model, self.value("c8", *under), self.value("c11", *jacket)))

    def under_version(self, shirt: tuple, jacket: tuple):
        """The under-layer (c8 drawable, colour) their rules put under a jacket for a shirt that is
        a top (c11 drawable, colour), or None when they don't let that shirt go under it."""
        value = self.ask("GET_SPECIAL_COMP_FOR_JBIB_JACKET_VERSION", self.model, self.value("c11", *shirt),
                         self.value("c11", *jacket), 0)
        return self.part("c8", value)

    def is_jacket(self, top: tuple) -> bool:
        item = self.item_of.get(("c11", self.value("c11", *top)))
        return bool(self.ask("IS_JBIB_COMPONENT_A_JACKET", self.model, self.value("c11", *top),
                             signed(item.hash) if item and item.hash else -1))

    def jacket_scarf(self, top: tuple) -> bool:
        return bool(self.ask("SHOULD_JBIB_USE_JACKET_SCARF", self.model, self.value("c11", *top)))


def cmd_torso(sex_name: str) -> None:
    import layering
    rules = Rules(sex_name)
    sex = rules.sex
    fit = layering.load_fit(sex_name)
    unders = layering.unders(sex)
    by_class = defaultdict(list)
    for u in unders.values():
        by_class[u.cls].append(u)
    colours = fit.get("colours", {})
    agree = differ = silent = 0
    examples = Counter()
    for d, entry in sorted(fit["jackets"].items(), key=lambda kv: int(kv[0])):
        jacket = next(i for i in sex.slots["c11"] if i.drawable == int(d))
        for cls, e in sorted(entry["classes"].items()):
            if layering.verdict(e) != "ok":
                continue
            under = tuple(colours.get(cls) or e["under"])
            theirs = rules.torso((jacket.drawable, jacket.texture), under)
            if theirs is None:
                silent += 1
            elif theirs == e["pick"]:
                agree += 1
            else:
                differ += 1
                examples[(e["pick"], theirs)] += 1
                if examples[(e["pick"], theirs)] <= 2:
                    print(f"d{d} {entry['name'][:26]:26} over {cls[:34]:34} measured arms {e['pick']:>3}, their rules {theirs}")
    print(f"\n{agree} pairs agree, {differ} differ, {silent} their rules say nothing about")
    print("measured -> theirs:", ", ".join(f"{a}->{b} x{n}" for (a, b), n in examples.most_common(20)))


# ---- shirts under jackets --------------------------------------------------------------------------

def under_file(sex_name: str) -> Path:
    return HERE / f"under_{sex_name}.json"


def cmd_under(sex_name: str) -> None:
    """For every jacket: which shirts their rules let under it and as which under-layer drawable
    ("shirts": {jacket: {shirt top drawable: under-layer drawable or null}}), and which of the
    under-layers sold on their own pass their jacket check ("garments": {jacket: [drawables]})."""
    import layering
    rules = Rules(sex_name)
    sex = rules.sex
    plan = layering.Plan(sex)
    colour = {}
    for item in sex.slots["c11"] + sex.slots["c8"]:
        colour.setdefault((item.slot, item.drawable), item.texture)
    shirts = sorted({d for d, _ in plan.top_forms})
    cuts = sorted({f[1] for _, colours in plan.garments() for forms in colours.values() for f in forms})
    result = {"shirts": {}, "garments": {}}
    refused = allowed = 0
    for j in sorted(plan.jackets):
        jacket = (j, colour[("c11", j)])
        row = {}
        for d in shirts:
            found = rules.under_version((d, colour[("c11", d)]), jacket)
            row[str(d)] = found[0] if found else None
            refused += found is None
            allowed += found is not None
        result["shirts"][str(j)] = row
        result["garments"][str(j)] = [d for d in cuts if rules.under_allowed(jacket, (d, colour[("c8", d)]))]
    under_file(sex_name).write_text(json.dumps(result, sort_keys=True), encoding="utf-8")
    passing = sum(len(v) for v in result["garments"].values())
    print(f"{len(plan.jackets)} jackets x {len(shirts)} shirts: {allowed} pairs allowed, {refused} refused; "
          f"under-layers sold on their own: {passing} of {len(plan.jackets) * len(cuts)} jacket pairs pass their check")


# ---- trousers and shoes ----------------------------------------------------------------------------

def legs_file(sex_name: str) -> Path:
    return HERE / f"legs_{sex_name}.json"


def cmd_legs(sex_name: str) -> None:
    """{"pairs": {trousers drawable: {shoe drawable: 0|1|2|3|"x"}}}: the versions their equip code
    wears a pair in (1 = the shoes' second version, 2 = the trousers', 3 = both), or "x" where
    their pair check fails or their shop greys the shoes out for those trousers."""
    from build_catalog import eligible, refused_items
    from legdata import versions
    rules = Rules(sex_name)
    sex = rules.sex
    refused = refused_items(sex_name)
    legs, leg_twins = versions(sex, "c4", eligible, refused)
    shoes, shoe_twins = versions(sex, "c6", eligible, refused)
    twin_legs = {d for d, _ in leg_twins}
    twin_shoes = {d for d, _ in shoe_twins}
    menus = sorted({i.locate for i in sex.slots["c6"] if i.hash and i.locate > 0})
    family = {}      # any version of a shoe -> the drawable it is sold as
    for (d, _), (alt, _) in shoe_twins.items():
        family[alt] = d
    result, counts = {}, Counter()
    for ld, leg in sorted(legs.items()):
        rules.wear(c4=(ld, leg.texture), c6=(1, 0))
        greyed = set()
        for menu in menus:
            for part, enabled in rules.shop_menu(menu, "c6"):
                if part is not None and not enabled:
                    greyed.add(family.get(part[0], part[0]))
        row = {}
        for sd, shoe in sorted(shoes.items()):
            if sd in greyed or not rules.ask("DO_LEGS_AND_FEET_CHECK", rules.model, rules.value("c4", ld, leg.texture),
                                             rules.value("c6", sd, shoe.texture)):
                row[str(sd)] = "x"
            else:
                code = 0
                if sd in twin_shoes and rules.ask("SHOULD_ALT_FEET_BE_USED_FOR_LEGS", rules.model, rules.value("c4", ld, leg.texture),
                                                  signed(shoe.hash) if shoe.hash else -1):
                    code |= 1
                if ld in twin_legs and rules.ask("SHOULD_ALT_LEGS_BE_USED_FOR_FEET", rules.model, rules.value("c6", sd, shoe.texture),
                                                 signed(leg.hash) if leg.hash else -1):
                    code |= 2
                row[str(sd)] = code
            counts[row[str(sd)]] += 1
        result[str(ld)] = row
    legs_file(sex_name).write_text(json.dumps({"pairs": result}, sort_keys=True), encoding="utf-8")
    print(f"{len(legs)} trousers x {len(shoes)} shoes:", dict(counts))


# ---- tops and trousers -----------------------------------------------------------------------------

def toplegs_file(sex_name: str) -> Path:
    return HERE / f"toplegs_{sex_name}.json"


def cmd_toplegs(sex_name: str) -> None:
    """{"refused": {top drawable: [trousers drawables their check refuses with it]}} for every top
    and every pair of trousers the game has (a suit jacket that only goes with suit trousers, a
    tailcoat that doesn't go over baggy ones, high-waisted trousers made for three tops)."""
    rules = Rules(sex_name)
    first = {"c11": {}, "c4": {}}
    for slot in first:
        for item in rules.sex.slots[slot]:
            first[slot].setdefault(item.drawable, item)
    refused, pairs = {}, 0
    for td, top in sorted(first["c11"].items()):
        bad = [ld for ld, legs in sorted(first["c4"].items())
               if not rules.ask("DO_JBIB_AND_LEGS_CHECK_MP", rules.model, rules.value("c4", ld, legs.texture),
                                rules.value("c11", td, top.texture))]
        if bad:
            refused[str(td)] = bad
            pairs += len(bad)
    toplegs_file(sex_name).write_text(json.dumps({"refused": refused}, sort_keys=True), encoding="utf-8")
    print(f"{len(first['c11'])} tops x {len(first['c4'])} trousers: {pairs} pairs refused, {len(refused)} tops involved")


# ---- hats and hair ---------------------------------------------------------------------------------

def hats_file(sex_name: str) -> Path:
    return HERE / f"hats_{sex_name}.json"


def wrist_file(sex_name: str) -> Path:
    return HERE / f"wrist_{sex_name}.json"


def cmd_wrist(sex_name: str) -> None:
    """The tops their shop greys out watches and bracelets under: their DLC and accessories menus
    allow wrist items only when DO_WATCH_CHECK_MP passes for the top worn (asked with the first
    base watch), whatever is under it. wrist_<sex>.json: {"blocked": [[drawable, colour], ...]}."""
    rules = Rules(sex_name)
    watch = rules.script.enums[f"PROPS_{MODELS[sex_name][1]}_WATCH_0_0"]
    tops = sorted(menu_parts(sex_name)["c11"])
    blocked = []
    for top in tops:
        value = rules.value("c11", *top)
        if value == DUMMY:
            continue
        rules.wear(c11=top)
        if not rules.ask("DO_WATCH_CHECK_MP", rules.model, rules.slot_type["c11"], value, watch):
            blocked.append(list(top))
    wrist_file(sex_name).write_text(json.dumps({"blocked": blocked}), encoding="utf-8")
    print(f"{len(tops)} tops: wrist items greyed out under {len(blocked)}")


def cmd_hats(sex_name: str) -> None:
    """Two tables, both Rockstar's (hats_<sex>.json):
      "shop":   {hair drawable: [[hat drawable, colour], ...]} the hats their clothes shop greys out for
                that hairstyle (their hat menu builder, SETUP_MP_CLOTHES_HATS, run with the hair worn;
                their clothes shop only does this for braids under the old helmets);
      "barber": {hair drawable: [[hat drawable, colour], ...]} the hats DO_HAT_AND_HAIR_CHECK_MP keeps
                off that hairstyle: their barber takes such a hat off when it puts back what you had
                on your head (RESTORE_HEAD_PROP)."""
    rules = Rules(sex_name)
    enums, tag = rules.script.enums, MODELS[sex_name][1]
    hats = sorted((item for item in rules.sex.slots["p0"] if rules.value("p0", item.drawable, item.texture) != DUMMY),
                  key=lambda i: (i.drawable, i.texture))
    hairs = sorted({int(m.group(1)) for n in enums for m in [re.fullmatch(rf"HAIR_{tag}_(\d+)_\d+", n)] if m})
    menu = enums["CLO_MENU_HELMETS"]
    shop, barber = {}, {}
    for hair in hairs:
        value = enums[f"HAIR_{tag}_{hair}_0"]
        rules.wear(c2=(hair, 0))
        greyed = set()
        rules.listed = []
        rules.ask("SETUP_MP_CLOTHES_HATS", Sym("RECORD_ITEM"), rscript.Struct(), 3 if sex_name == "m" else 4, menu)
        for item_value, kind, disabled in rules.listed:
            part = rules.part("p0", item_value) if kind == rules.props_type else None
            if part is not None and disabled not in (0, False):
                greyed.add(part)
        if greyed:
            shop[str(hair)] = sorted(greyed)
        bad = [[h.drawable, h.texture] for h in hats
               if not rules.ask("DO_HAT_AND_HAIR_CHECK_MP", rules.model, rules.value("p0", h.drawable, h.texture), value)]
        if bad:
            barber[str(hair)] = bad
    hats_file(sex_name).write_text(json.dumps({"shop": shop, "barber": barber}, sort_keys=True), encoding="utf-8")
    print(f"{len(hats)} hats x {len(hairs)} base hairstyles; shop greys out: "
          + (", ".join(f"hair {h}: {len(b)}" for h, b in shop.items()) or "nothing")
          + "; barber takes off: " + (", ".join(f"hair {h}: {len(b)}" for h, b in barber.items()) or "nothing"))


# ---- gloves ----------------------------------------------------------------------------------------

def gloves_file(sex_name: str) -> Path:
    return HERE / f"gloves_{sex_name}.json"


def cmd_gloves(sex_name: str) -> None:
    """{"versions": {glove drawable: the bare arms drawable it is the gloved version of}} from their
    table of glove styles per arm shape (and, if holes.py has measured the same from photos, how
    the two compare)."""
    rules = Rules(sex_name)
    sex = rules.sex
    bare = sorted({i.drawable for i in sex.slots["c3"]} - sex.gloves)
    kinds = rules.script.enums.get("NUMBER_OF_GLOVE_TYPES", 18)
    versions, clash = {}, []
    for d in bare:
        value = rules.value("c3", d, 0)
        if value == DUMMY:
            continue
        for kind in range(kinds):
            found = rules.ask("GET_DLC_GLOVE_HASH_FOR_UPPR", rules.model, value, kind)
            item = rules.by_hash.get(signed(found)) if isinstance(found, int) and found not in (-1, 0) else None
            if item is None or item.slot != "c3":
                continue
            if versions.setdefault(item.drawable, d) != d:
                clash.append((item.drawable, versions[item.drawable], d))
    gloves_file(sex_name).write_text(json.dumps({"versions": {str(g): a for g, a in sorted(versions.items())}}, sort_keys=True),
                                     encoding="utf-8")
    known = set(versions)
    print(f"{len(known)} of {len(sex.gloves)} glove drawables placed, on {len(set(versions.values()))} arm shapes"
          + (f"; {len(clash)} named for two shapes: {clash[:8]}" if clash else ""))
    measured_file = HERE / "glove_arms.json"
    measured = json.loads(measured_file.read_text(encoding="utf-8")).get(sex_name) if measured_file.exists() else None
    if measured:
        same = [g for g in known if measured.get(str(g)) == versions[g]]
        differ = {g: (versions[g], measured.get(str(g))) for g in sorted(known) if measured.get(str(g)) not in (None, versions[g])}
        print(f"against the photo measurement: {len(same)} agree, {len(differ)} differ (theirs, measured): {differ}")


# ---- neckwear --------------------------------------------------------------------------------------

_WORKER = {}


def neck_file(sex_name: str) -> Path:
    return HERE / f"neck_{sex_name}.json"


def neck_classes(rules: Rules, slot: str, parts) -> dict:
    """Colours the neck rules can't tell apart: {representative: [parts]}. Their neck checks name
    base-game items by whole drawables (no range in them splits a drawable's colours), so a base
    item is one class per drawable, split only where their data has moved some colours to DLC; a
    DLC item goes by its tags, or by itself where their source names its hash."""
    named = rules.named_hashes()
    groups = defaultdict(list)
    for d, t in sorted(parts):
        item = rules.at.get((slot, d, t))
        if item is None or rules.value(slot, d, t) == DUMMY:
            continue
        if item.is_base:
            key = (d, rules.outfit_only(slot, (d, t)))
        elif signed(item.hash) in named:
            key = (d, t)
        else:
            key = (d, frozenset(item.tags))
        groups[key].append((d, t))
    return {members[0]: members for members in groups.values()}


def memo_mix(rules: Rules) -> None:
    """Their mix check is asked the same questions over and over while their equip code walks the
    under-layers in order: remember the answers. Of what is worn, a neck item's check reads the top
    (a tucked shirt lets any tie go on) and the arms; props are part of the key too."""
    rules.script.function("CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP")
    cache = {}
    natives = rules.script.natives

    def mixed(script, v, c):
        key = (tuple(v[:5]), rules.worn.get(11), rules.worn.get(3), tuple(sorted(rules.worn_props.items())))
        if key not in cache:
            del natives["CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP"]
            try:
                cache[key] = script.invoke("CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP", [(x, None) for x in v])
            finally:
                natives["CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP"] = mixed
        return cache[key]
    natives["CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP"] = mixed


def under_swap(rules: Rules, worn: dict, neck: tuple) -> dict:
    """What their equip code does to the under-layer when this neck item goes on and the under-layer
    worn refuses it: {"free": the under-layer it puts on whatever you own (their own swaps: an open
    collar for a closed one under a loose tie, the short-sleeved shirt under a waistcoat, the empty
    slot) or None, "owned": the under-layers it tries next, in their order, taking the first the
    player owns, "fallback": True when nothing fits, so their code ends up taking the neck item off
    again}. Only under-layers the jacket itself takes are listed (their code would change the jacket
    too). A base-game under-layer is asked about in the first colour of its class: their only swap
    that keeps the colour (business shirt 10 <-> its open-collar twin 11, men) lands on a drawable the
    menu has no cut of, so the menu never uses it and moves on to the owned list."""
    enums = rules.script.enums
    special, teeth = enums["COMP_TYPE_SPECIAL"], enums["COMP_TYPE_TEETH"]
    neck_in = rules.stand_in("c7", neck)
    under_in = rules.stand_in("c8", worn["c8"]) or worn["c8"]
    neck_value, under_value = rules.value("c7", *neck_in), rules.value("c8", *under_in)
    rules.wear(**worn)
    rules.acquired, rules.set_log = None, []
    cells = [rscript.Cell(rscript.Struct(v=0), "v") for _ in range(3)]
    rules.script.invoke("DO_VALIDATION_CHECKS_FOR_ITEM_MP",
                        [(1, None), (special, None), (-1, None), (under_value, None), (teeth, None), (neck_value, None),
                         (0, cells[0]), (0, cells[1]), (0, cells[2]), (True, None)])
    put = next((part for slot, part in rules.set_log if slot == "c8"), None)
    dummy = rules.part("c8", rules.ask("GET_DUMMY_COMPONENT_FOR_SLOT", rules.model, special, -1))
    default = rules.ask("GET_PED_COMPONENT_DATA_FOR_OUTFIT", rules.model, enums["OUTFIT_DEFAULT"])
    fallback_part = rules.part("c8", default["eItems"][special])
    owned = []
    for value in range(enums["PED_COMPONENTS_PER_TYPE"]):
        rules.wear(**worn)
        data = rules.ask("GET_PED_COMP_DATA_FOR_ITEM_MP", rules.model, special, value)
        if data["iItemBit"] == enums["DUMMY_PED_COMP"]:
            break
        part = rules.part("c8", value)
        if part is None or not rules.ask("CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP", rules.model, special, value, teeth, neck_value, 1):
            continue
        if rules.mix("c11", worn["c11"], "c8", part, dict(worn, c8=part)):
            owned.append(part)
    rules.wear(**worn)
    free = None
    if put is not None and put != fallback_part:
        free = put
    elif put is not None and put == dummy and rules.mix("c8", dummy, "c7", neck, worn):
        free = put
    return {"free": free, "owned": owned, "fallback": free is None and not owned}


def clash_swap(rules: Rules, worn: dict, slot_a: str, part_a: tuple, slot_b: str, part_b, b_value: int = None) -> dict:
    """What their equip code (DO_VALIDATION_CHECKS_FOR_ITEM_MP) does when the item in slot_b goes on
    and the one worn in slot_a refuses it, before it falls back on the player's own clothes:
    {"sets": [(slot, part), ...] what it put on, in order (its own swaps: an open collar for a
    closed one, the tailcoat's trousers, the "none" item...), "altered": the (slot, part) its
    combo check goes on to re-check against, or None}. With nothing owned, its search through the
    player's clothes finds nothing, so what is left is what it does for anyone; an empty "sets"
    means it would take the first owned item that fits, else the default outfit's. b_value: the
    script value going on, for a "none" row (part_b None: a prop slot left empty)."""
    enums = rules.script.enums
    a_in = rules.stand_in(slot_a, part_a) or part_a
    b_in = (rules.stand_in(slot_b, part_b) or part_b) if part_b is not None else None
    kind_a, kind_b = rules.kind(slot_a), rules.kind(slot_b)
    anchor = int(slot_a[1:]) if slot_a[0] == "p" else -1
    rules.wear(**dict(worn, **{slot_a: part_a}, **({slot_b: part_b} if part_b is not None else {})))
    rules.acquired, rules.set_log = None, []
    altered, prop_altered, returned = (rscript.Cell(rscript.Struct(v=-1), "v"), rscript.Cell(rscript.Struct(v=-1), "v"),
                                       rscript.Cell(rscript.Struct(v=DUMMY), "v"))
    rules.script.invoke("DO_VALIDATION_CHECKS_FOR_ITEM_MP",
                        [(1, None), (kind_a, None), (anchor, None), (rules.value(slot_a, *a_in), None), (kind_b, None),
                         (b_value if b_value is not None else rules.value(slot_b, *b_in), None), (-1, altered),
                         (-1, prop_altered), (DUMMY, returned), (True, None)])
    default = rules.ask("GET_PED_COMPONENT_DATA_FOR_OUTFIT", rules.model, enums["OUTFIT_DEFAULT"])
    default_a = rules.part(slot_a, default["eItems"][kind_a]) if slot_a[0] == "c" else None
    sets = [(slot, part) for slot, part in rules.set_log if isinstance(part, tuple) or (part is None and slot[0] == "p" and len(slot) > 1)]
    # The default outfit's item, put on last when nothing else fitted: what the player owns decides that.
    if slot_a[0] == "c" and sets and sets[-1] == (slot_a, default_a) and len([s for s in sets if s[0] == slot_a]) == 1:
        sets = sets[:-1]
    changed = None
    if altered.get() != -1:
        slot = "p" if altered.get() == rules.props_type else rules.type_slot.get(altered.get())
        part = rules.part(slot if slot != "p" else ANCHOR_SLOTS.get(prop_altered.get(), "p0"), returned.get())
        changed = (slot if slot != "p" else ANCHOR_SLOTS.get(prop_altered.get(), "p0"), part)
    rules.wear(**worn)
    return {"sets": sets, "altered": changed}


def cmd_last(sex_name: str) -> None:
    """Their shop controller's note of the last top or under-jacket item (re-used when a jacket goes on
    or comes off): last_<sex>.json {"tops": {"d:t": "under" | "keep" | "top" | "clear"}, what a top
    being worn makes it note (the under-layer under a jacket, nothing new under a jacket-only one,
    the top itself, or nothing at all for a vest), "skip": under-layers it never notes (the women's
    placeholder ones), "forget": parts it won't keep ([slot, d, t]: no name, or an overcoat's or gorka
    suit's own under-layer)}."""
    rules = Rules(sex_name)
    enums = rules.script.enums
    parts = menu_parts(sex_name)
    tops = {}
    for top in sorted(parts["c11"]):
        item = rules.at.get(("c11", *top))
        value = rules.value("c11", *top)
        if item is None or value == DUMMY:
            continue
        rules.wear(c11=top)
        tags = item.tags
        jacket = rules.ask("IS_JBIB_COMPONENT_A_JACKET", rules.model, value, signed(item.hash) if item.hash else -1)
        if jacket:
            tops[f"{top[0]}:{top[1]}"] = "under" if ("JACKET_ONLY" not in tags or "BIKER_VEST" in tags) else "keep"
        else:
            tops[f"{top[0]}:{top[1]}"] = "clear" if ("SWEAT_VEST" in tags or "BASIC_VEST" in tags) else "top"
    forget = []
    g = rules.script.globals
    for slot in ("c11", "c8"):
        kind = rules.slot_type[slot]
        for part in sorted(parts[slot]):
            value = rules.value(slot, *part)
            if value == DUMMY:
                forget.append([slot, *part])
                continue
            rules.wear(**{slot: part})
            g["g_eLastStoredCompName"] = DUMMY
            rules.script.call("SET_LAST_UNDER_JACKET_ITEM", kind, value, part[1], 0)
            if g["g_eLastStoredCompName"] == DUMMY:
                forget.append([slot, *part])
    skip = [[2, 0], [3, 0], [14, 0]] if sex_name == "f" else []
    # What their "no jacket" row puts on when there is no shirt to bring out: the slot's "no top" item
    # (men: also the bare chest, when the trousers refuse that), each with the arms and under-layer
    # their item data forces with it.
    jbib = rules.slot_type["c11"]

    def with_requisites(value):
        top = rules.part("c11", value)
        req = lambda kind: rules.part(rules.type_slot[kind], rules.ask("GET_PED_COMPONENT_ITEM_REQUISITE_MP", 1, rules.model, jbib, value, kind))
        return {"top": list(top), "arms": list(req(enums["COMP_TYPE_TORSO"]) or (0, 0)),
                "under": list(req(enums["COMP_TYPE_SPECIAL"]) or (0, 0))}
    plain = with_requisites(rules.ask("GET_DUMMY_COMPONENT_FOR_SLOT", rules.model, jbib, -1))
    bare = with_requisites(enums["JBIB_FMM_15_0"]) if sex_name == "m" else None
    (HERE / f"last_{sex_name}.json").write_text(json.dumps({"tops": tops, "skip": skip, "forget": forget,
                                                            "plain": plain, "bare": bare}), encoding="utf-8")
    print(f"{len(tops)} tops: {dict(Counter(tops.values()))}; {len(forget)} parts it won't keep")


def swaps_file(sex_name: str) -> Path:
    return HERE / f"swaps_{sex_name}.json.gz"


def _swap_task(task: tuple) -> list:
    sex_name, slot_a, parts_a, slot_b, part_b = task
    rules = _WORKER.get(sex_name)
    if rules is None:
        rules = _WORKER[sex_name] = Rules(sex_name)
    def ask(a):
        found = clash_swap(rules, {}, slot_a, tuple(a), slot_b, tuple(part_b))
        return ([[s, list(p) if p else None] for s, p in found["sets"]],
                [found["altered"][0], list(found["altered"][1])] if found["altered"] and found["altered"][1] else None)

    # Their code treats the colours of one garment alike: an answer either stays the same or carries the
    # worn colour over (an open collar of the same shirt). So each garment is asked in its first two
    # colours, which say which colours in the answer follow the worn one, and that is checked on its
    # last colour; a garment whose answers don't fit that pattern is asked in every colour.
    def colours(answer):
        sets, altered = answer
        return [p[1] for _, p in sets if p] + ([altered[1][1]] if altered else [])

    def shape(answer):
        sets, altered = answer
        return [(s, p[0] if p else None) for s, p in sets], (altered[0], altered[1][0]) if altered else None

    def predict(answer, worn, follows):
        it = iter(follows)
        sets, altered = answer
        new_sets = [[s, [p[0], worn if next(it) else p[1]] if p else None] for s, p in sets]
        new_alt = [altered[0], [altered[1][0], worn if next(it) else altered[1][1]]] if altered else None
        return new_sets, new_alt

    by_drawable = {}
    for a in parts_a:
        by_drawable.setdefault(a[0], []).append(tuple(a))
    out = []
    for group in by_drawable.values():
        if len(group) <= 3:
            out += [(a, *ask(a)) for a in group]
            continue
        first, second, last = ask(group[0]), ask(group[1]), ask(group[-1])
        known = {group[0]: first, group[1]: second, group[-1]: last}
        follows = None
        if shape(first) == shape(second):
            follows = []
            for x, y in zip(colours(first), colours(second)):
                if x == y:
                    follows.append(False)
                elif x == group[0][1] and y == group[1][1]:
                    follows.append(True)
                else:
                    follows = None
                    break
        if follows is not None and predict(first, group[-1][1], follows) == last:
            out += [(a, *(known.get(a) or predict(first, a[1], follows))) for a in group]
        else:
            out += [(a, *(known.get(a) or ask(a))) for a in group]
    return slot_a, slot_b, tuple(part_b), out


def cmd_swaps(sex_name: str) -> None:
    """What their equip code puts on in place of a worn item that refuses the one going on, for every
    refused pair in mix_<sex>.json (run mix first): swaps_<sex>.json.gz {"swaps": [[slot worn, [d, t],
    slot put on, [[d, t]...], [[slot, [d, t]]...] put on, [slot, [d, t]] re-checked or null], ...]}.
    An empty list means: the player's first owned item that fits, else the default outfit's (the
    menu does that, it knows what is owned). Asked with nothing else worn."""
    import multiprocessing
    mix = json.loads(mix_file(sex_name).read_text(encoding="utf-8"))
    entries = mix["refused"] + mix.get("garments", [])
    tasks = [(sex_name, slot_a, parts_a, slot_b, parts_b[0]) for slot_a, parts_a, slot_b, parts_b in entries]
    members = {(slot_a, slot_b, tuple(parts_b[0])): parts_b for slot_a, parts_a, slot_b, parts_b in entries}
    started = time.time()
    result = []
    with multiprocessing.Pool(max(1, min(8, multiprocessing.cpu_count() - 1))) as pool:
        for count, (slot_a, slot_b, rep_b, out) in enumerate(pool.imap_unordered(_swap_task, tasks, chunksize=2), 1):
            for a, sets, altered in out:
                result.append([slot_a, list(a), slot_b, members[(slot_a, slot_b, rep_b)], sets, altered])
            if count % 500 == 0:
                print(f"  {count}/{len(tasks)}  {time.time() - started:.0f}s", flush=True)
    result.sort()
    # What the menu needs to finish their search itself: per component slot, the "none" item (tried
    # first), the default outfit's item (put on when nothing fits), and the order their search goes
    # through the player's clothes in (base-game items in enum order; menu parts only).
    rules = Rules(sex_name)
    enums = rules.script.enums
    parts = menu_parts(sex_name)
    default = rules.ask("GET_PED_COMPONENT_DATA_FOR_OUTFIT", rules.model, enums["OUTFIT_DEFAULT"])
    slots = {}
    for slot in ("c1", "c3", "c4", "c6", "c7", "c8", "c10", "c11"):
        kind = rules.slot_type[slot]
        dummy = rules.part(slot, rules.ask("GET_DUMMY_COMPONENT_FOR_SLOT", rules.model, kind, -1))
        order = []
        for value in range(enums["PED_COMPONENTS_PER_TYPE"]):
            data = rules.ask("GET_PED_COMP_DATA_FOR_ITEM_MP", rules.model, kind, value)
            if data["iItemBit"] == enums["DUMMY_PED_COMP"]:
                break
            part = rules.part(slot, value)
            if part is not None and part in parts.get(slot, ()):
                order.append(list(part))
        fallback = rules.part(slot, default["eItems"][kind])
        slots[slot] = {"dummy": list(dummy) if dummy else None, "default": list(fallback) if fallback else None, "order": order}
    swaps_file(sex_name).write_bytes(gzip.compress(json.dumps({"swaps": result, "slots": slots}).encode("utf-8")))   # 200 MB as text
    kinds = Counter((r[0], r[2], "own" if not r[4] else "set") for r in result)
    print(f"done in {time.time() - started:.0f}s: {len(result)} worn parts; {dict(kinds.most_common(20))}")


def _neck_context(task: tuple) -> list:
    """One top (and, for a jacket, each under-layer the menu can put under it) -> for each: the neck
    classes their shop offers (its menu builder lets a tie show over an open collar), the ones their
    equip check then keeps (CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP against the top, the under-layer
    and the arms worn), and for those only the under-layer refuses, what their equip code
    (DO_VALIDATION_CHECKS_FOR_ITEM_MP) does to the under-layer."""
    sex_name, top, outfits, necks = task
    rules = _WORKER.get(sex_name)
    if rules is None:
        rules = _WORKER[sex_name] = Rules(sex_name)
        memo_mix(rules)
    rep_of = {p: rep for rep, members in necks.items() for p in members}
    out = []
    for under, arms in outfits:
        worn = {"c11": top, "c8": under, "c3": arms}
        rules.wear(**worn)
        offered = set()
        for menu in NECK_MENUS:
            for part, ok in rules.shop_menu(menu, "c7"):
                if part is not None and ok and part in rep_of:
                    offered.add(rep_of[part])
        strict, swaps = set(), {}
        for neck in sorted(offered):
            fails = [slot for slot in ("c8", "c11", "c3") if not rules.mix(slot, worn[slot], "c7", neck, worn)]
            if not fails:
                strict.add(neck)
            elif fails == ["c8"]:
                swaps[neck] = under_swap(rules, worn, neck)
        out.append((under, arms, sorted(offered), sorted(strict), swaps))
    return [top, out]


def cmd_neck(sex_name: str) -> None:
    """Ask their shop menu builder and their equip code, outfit by outfit, about everything the menu
    can put together: every closed top sold (with the under-layer and arms it comes with) and every
    jacket over every under-layer it takes (and over nothing where it can be), colour class by
    colour class. Written to neck_<sex>.json (the build's neck_rows says how it is read)."""
    import multiprocessing
    rules = Rules(sex_name)
    parts = menu_parts(sex_name)
    catalog = {}
    for line in (DATA / f"catalog_{sex_name}.tsv").read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if not line.startswith("#") and f[1] == "c" and f[2] == "11":
            catalog[(int(f[3]), int(f[4]))] = f
    takes, bare, form_class = defaultdict(dict), {}, {}
    none_under = None
    for line in (DATA / f"rules_{sex_name}.tsv").read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "jacket":
            takes[int(f[1])][f[2]] = int(f[3])
        elif f[0] == "bare":
            bare[int(f[1])] = int(f[2])
        elif f[0] == "form":
            form_class[(int(f[1]), int(f[2]))] = f[3]
        elif f[0] == "none" and f[1] == "under":
            none_under = (int(f[2]), 0)
    necks = neck_classes(rules, "c7", {(i.drawable, i.texture) for i in rules.sex.slots["c7"]})
    tops = neck_classes(rules, "c11", parts["c11"])
    unders = neck_classes(rules, "c8", set(form_class) | {none_under})

    def pair(text):
        d, t = text.split(":")
        return int(d), int(t)
    tasks = []
    for rep in tops:
        row = catalog.get(rep)
        if row is None:
            continue
        d = rep[0]
        if d in takes or d in bare:
            outfits = []
            for under_rep, members in unders.items():
                if under_rep == none_under:
                    if d in bare:
                        outfits.append((none_under, (bare[d], 0)))
                    continue
                cls = form_class.get(under_rep)
                if cls in takes.get(d, {}):
                    outfits.append((under_rep, (takes[d][cls], 0)))
        else:
            outfits = [(pair(row[14]) if row[14] else none_under, pair(row[12]) if row[12] else (15, 0))]
        if outfits:
            tasks.append((sex_name, rep, outfits, necks))
    tasks.sort(key=lambda t: -len(t[2]))
    print(f"{len(tasks)} tops, {sum(len(t[2]) for t in tasks)} outfits, {len(necks)} neck classes", flush=True)
    started = time.time()
    sets = {}

    def set_id(members):
        return sets.setdefault(tuple(sorted(members)), len(sets))
    order = sorted(necks)
    neck_index = {rep: i for i, rep in enumerate(order)}
    result = {"menus": list(NECK_MENUS), "none": none_under[0], "tops": [], "jackets": [],
              "necks": [[list(p) for p in necks[rep]] for rep in order]}
    with multiprocessing.Pool(max(1, min(8, multiprocessing.cpu_count() - 2))) as pool:
        for count, (top, out) in enumerate(pool.imap_unordered(_neck_context, tasks, chunksize=1), start=1):
            jacket = top[0] in takes or top[0] in bare
            for under, arms, offered, strict, swaps in out:
                entry = {"top": [list(p) for p in tops[tuple(top)]],
                         "offered": set_id(neck_index[n] for n in offered),
                         "strict": set_id(neck_index[n] for n in strict)}
                if swaps:
                    entry["swap"] = {str(neck_index[n]): {"free": list(v["free"]) if v["free"] else None,
                                                          "owned": [list(p) for p in v["owned"]],
                                                          "fallback": v["fallback"]} for n, v in sorted(swaps.items())}
                if jacket:
                    entry["under"] = [list(p) for p in unders[tuple(under)]]
                    result["jackets"].append(entry)
                else:
                    result["tops"].append(entry)
            if count % 20 == 0:
                print(f"  {count}/{len(tasks)}  {time.time() - started:.0f}s", flush=True)
    result["sets"] = [list(members) for members, _ in sorted(sets.items(), key=lambda kv: kv[1])]
    result["listed"] = sorted({p[0] for members in result["necks"] for p in members})
    for key in ("tops", "jackets"):
        result[key].sort(key=lambda e: (e["top"], e.get("under", [])))
    neck_file(sex_name).write_text(json.dumps(result, sort_keys=True), encoding="utf-8")
    swapped = sum(len(e.get("swap", {})) for e in result["tops"] + result["jackets"])
    print(f"done in {time.time() - started:.0f}s; {len(result['tops'])} closed-top outfits, {len(result['jackets'])} "
          f"jacket outfits, {len(sets)} sets, {swapped} offered neck items their equip code swaps the under-layer for")


# ---- every pair: their equip check -----------------------------------------------------------------

DATA = HERE.parents[1] / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_clothing" / "data"
# Slots our menu puts on and Rockstar's equip check is asked about. Accessories (neck, props) are
# checked against everything; tops, under-layers, arms, trousers and shoes against each other only
# for the report: their own rules (measured fits, Rockstar's under/legs/toplegs answers) decide those.
ACCESSORY_SLOTS = ("c1", "c7", "p0", "p1", "p2", "p6", "p7")
CORE_SLOTS = ("c3", "c4", "c6", "c8", "c10", "c11")


def mix_file(sex_name: str) -> Path:
    return HERE / f"mix_{sex_name}.json"


def menu_parts(sex_name: str) -> dict:
    """Everything the shop menu can put on, from the built data: {slot: {(drawable, colour)}}.
    Sold items, the arms, under-layers and decals they come with, every cut of a neck item, the
    other versions of boots and trousers, gloves on every arm shape, and the empty neck."""
    parts = defaultdict(set)

    def add(slot, text):
        if text and ":" in text:
            d, t = text.split(":")
            parts[slot].add((int(d), int(t)))

    colours = defaultdict(set)     # (slot, drawable) -> colours sold
    for line in (DATA / f"catalog_{sex_name}.tsv").read_text(encoding="utf-8").splitlines():
        if line.startswith("#"):
            continue
        f = line.split("\t")
        slot = ("p" if f[1] == "p" else "c") + f[2]
        parts[slot].add((int(f[3]), int(f[4])))
        colours[(slot, int(f[3]))].add(int(f[4]))
        add("c3", f[12])
        add("c10", f[13])
        add("c8", f[14])
    for line in (DATA / f"rules_{sex_name}.tsv").read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "form":
            parts["c8"].add((int(f[1]), int(f[2])))
        elif f[0] in ("jacket", "bare"):
            parts["c3"].add((int(f[-2] if f[0] == "jacket" else f[2]), 0))
        elif f[0] == "glove":
            for t in colours[("c3", int(f[1]))]:
                parts["c3"].add((int(f[3]), t))
        elif f[0] == "alt":
            parts[f"c{f[1]}"].add((int(f[4]), int(f[5])))
        elif f[0] == "nver":
            for d in f[2:]:
                for t in colours[("c7", int(f[1]))]:
                    parts["c7"].add((int(d), t))
        elif f[0] == "none" and f[1] == "neck":
            parts["c7"].add((int(f[2]), 0))
        elif f[0] == "none" and f[1] == "under":
            parts["c8"].add((int(f[2]), 0))
    return parts


def colour_classes(rules: Rules, slot: str, parts: set) -> dict:
    """Colours their checks can't tell apart, so one question answers for all: {representative: [parts]}.
    A base-game item is its own class (their rules name base items colour by colour); a DLC item is
    judged by its tags and, where their source names its hash, by itself."""
    named = rules.named_hashes()
    groups = defaultdict(list)
    for d, t in sorted(parts):
        item = rules.at.get((slot, d, t))
        if item is None or rules.value(slot, d, t) == DUMMY:
            continue
        if item.is_base or (signed(item.hash) in named):
            key = (d, t)
        else:
            key = (d, frozenset(item.tags))
        groups[key].append((d, t))
    return {members[0]: members for members in groups.values()}


NONE_PROPS = {"p0": "PROPS_HEAD_NONE", "p1": "PROPS_EYES_NONE", "p2": "PROPS_EARS_NONE", "p6": "PROPS_LWRIST_NONE",
              "p7": "PROPS_RWRIST_NONE"}


def none_value(rules: Rules, slot: str) -> int:
    """The script value of a slot's "none" row: a prop anchor's NONE entry, the mask slot's dummy."""
    if slot in NONE_PROPS:
        return rules.script.enums[NONE_PROPS[slot]]
    return rules.ask("GET_DUMMY_COMPONENT_FOR_SLOT", rules.model, rules.slot_type[slot], -1)


def _none_task(task: tuple) -> list:
    sex_name, slot_a, classes_a, slot_b = task
    rules = _WORKER.get(sex_name)
    if rules is None:
        rules = _WORKER[sex_name] = Rules(sex_name)
    value_b = none_value(rules, slot_b)
    part_b = None if slot_b[0] == "p" else rules.part(slot_b, value_b)
    out = []
    for rep_a, members in classes_a:
        rep_a = tuple(rep_a)
        asked = rules.stand_in(slot_a, rep_a)        # a base item moved to DLC: asked as the DLC one
        if asked is None:
            continue
        rules.wear(**{slot_a: rep_a, **({slot_b: part_b} if part_b else {})})
        if rules.ask("CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP", rules.model, rules.kind(slot_a), rules.value(slot_a, *asked),
                     rules.kind(slot_b), value_b, 1):
            continue
        for a in members:
            found = clash_swap(rules, {}, slot_a, tuple(a), slot_b, part_b, b_value=value_b)
            out.append([list(a), [[s, list(p) if p else None] for s, p in found["sets"]],
                        [found["altered"][0], list(found["altered"][1])] if found["altered"] and found["altered"][1] else None])
    return [slot_a, slot_b, out]


def _fallback_task(task: tuple) -> list:
    sex_name, slot_a, parts_a, slot_b, reps_b = task
    rules = _WORKER.get(sex_name)
    if rules is None:
        rules = _WORKER[sex_name] = Rules(sex_name)
    out = []
    for rep_b, members in reps_b:
        bad = [list(a) for a in parts_a if not rules.mix(slot_a, tuple(a), slot_b, tuple(rep_b))]
        if bad:
            out.append([slot_a, bad, slot_b, members])
    return out


def cmd_nones(sex_name: str) -> None:
    """Their "none" rows (no hat, no glasses, no earrings, no watch, no bracelet, no mask) go through the
    same try-on and combo check as anything else: nones_<sex>.json {"refused": [[slot worn, slot emptied,
    [[[d, t], sets, altered]...]]...]}, the worn parts their equip check refuses with the slot emptied
    and what their equip code then puts on (as in swaps_<sex>.json; empty sets: the player's own clothes)."""
    import multiprocessing
    rules = Rules(sex_name)
    parts = menu_parts(sex_name)
    classes = {slot: colour_classes(rules, slot, parts[slot]) for slot in ACCESSORY_SLOTS + CORE_SLOTS if parts.get(slot)}
    tasks = [(sex_name, slot_a, sorted((list(r), [list(m) for m in ms]) for r, ms in classes[slot_a].items()), slot_b)
             for slot_b in (*NONE_PROPS, "c1") for slot_a in classes if slot_a != slot_b]
    started = time.time()
    result = []
    with multiprocessing.Pool(max(1, min(8, multiprocessing.cpu_count() - 1))) as pool:
        for slot_a, slot_b, out in pool.imap_unordered(_none_task, tasks):
            if out:
                result.append([slot_a, slot_b, sorted(out)])
    result.sort()
    # Their try-on's own extras for some "none" rows (TRY_ON_SELECTED_CLOTHING_ITEM): no hat takes off
    # everything IS_ITEM_A_HAT says is a hat, in any slot, and a biker half-mask; no earrings also the
    # earrings worn in the neck slot. Which parts those tests pick out: {test: {slot: [[d, t]...]}}.
    flags = {"hat": {}, "bikermask": {}, "earrings": {}}
    tests = {"hat": ("IS_ITEM_A_HAT", [s for s in parts if s != "p0"]), "bikermask": ("IS_ITEM_A_BIKER_MASK", ["c1"]),
             "earrings": ("IS_ITEM_EARRINGS", ["c7"])}
    for flag, (func, slots) in tests.items():
        for slot in slots:
            hits = []
            for part in sorted(parts.get(slot, ())):
                asked = rules.stand_in(slot, part)
                if asked is None:
                    continue
                rules.wear(**{slot: part})
                if rules.ask(func, rules.model, rules.kind(slot), rules.value(slot, *asked)):
                    hits.append(list(part))
            if hits:
                flags[flag][slot] = hits
    # Their search for a replacement starts with the slot's "none" item and ends with the default
    # outfit's: neither is always a thing the shop sells, so the mix table may not have them. Which
    # of those refuse what can go on (same shape as mix_<sex>.json "refused").
    default = rules.ask("GET_PED_COMPONENT_DATA_FOR_OUTFIT", rules.model, rules.script.enums["OUTFIT_DEFAULT"])
    tasks = []
    for slot_a in ("c1", "c3", "c4", "c6", "c7", "c8", "c10", "c11"):
        kind = rules.slot_type[slot_a]
        extra = {rules.part(slot_a, rules.ask("GET_DUMMY_COMPONENT_FOR_SLOT", rules.model, kind, -1)),
                 rules.part(slot_a, default["eItems"][kind])} - {None} - set(parts.get(slot_a, ()))
        if not extra:
            continue
        for slot_b, reps in classes.items():
            if slot_b != slot_a:
                tasks.append((sex_name, slot_a, sorted(extra), slot_b, sorted((list(r), [list(m) for m in ms]) for r, ms in reps.items())))
    fallbacks = []
    with multiprocessing.Pool(max(1, min(8, multiprocessing.cpu_count() - 1))) as pool:
        for out in pool.imap_unordered(_fallback_task, tasks):
            fallbacks += out
    fallbacks.sort()
    (HERE / f"nones_{sex_name}.json").write_text(json.dumps({"refused": result, "flags": flags, "fallbacks": fallbacks}), encoding="utf-8")
    print(f"fallback items refused: {len(fallbacks)} entries", dict(Counter((e[0], e[2]) for e in fallbacks)))
    print({flag: {slot: len(v) for slot, v in by.items()} for flag, by in flags.items()})
    print(f"done in {time.time() - started:.0f}s: " + ", ".join(f"{a} refuses no {b}: {len(o)}" for a, b, o in result))


def _mix_task(task: tuple) -> tuple:
    sex_name, slot_a, reps_a, slot_b, rep_b = task
    rules = _WORKER.get(sex_name)
    if rules is None:
        rules = _WORKER[sex_name] = Rules(sex_name)
    bad = [a for a in reps_a if not rules.mix(slot_a, a, slot_b, rep_b)]
    return slot_a, slot_b, rep_b, bad


def cmd_mix(sex_name: str) -> None:
    """{"refused": [[slot worn, [[d, t]...], slot put on, [[d, t]...]], ...]}: CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP
    run for every pair of things the menu can put on in two different slots, where at least one is
    an accessory (with "audit" counting the refused part pairs between tops, under-layers, arms,
    trousers and shoes, which the build only reports). The first item is the one already worn; their equip code
    (FORCE_VALID_PED_COMPONENT_COMBO_FOR_ITEM_MP) replaces it when the second goes on."""
    import multiprocessing
    rules = Rules(sex_name)
    parts = menu_parts(sex_name)
    classes = {slot: colour_classes(rules, slot, parts[slot]) for slot in ACCESSORY_SLOTS + CORE_SLOTS if parts.get(slot)}
    print({slot: f"{len(c)} classes / {len(parts[slot])} parts" for slot, c in classes.items()}, flush=True)
    tasks = []
    for slot_b, reps_b in classes.items():
        for slot_a, reps_a in classes.items():
            if slot_a == slot_b:
                continue
            audit = slot_a not in ACCESSORY_SLOTS and slot_b not in ACCESSORY_SLOTS
            tasks += [(sex_name, slot_a, sorted(reps_a), slot_b, rep_b, audit) for rep_b in sorted(reps_b)]
    started = time.time()
    result = {"refused": [], "audit": []}
    flags = {(t[1], t[3], t[4]): t[5] for t in tasks}
    with multiprocessing.Pool(max(1, min(8, multiprocessing.cpu_count() - 2))) as pool:
        for count, (slot_a, slot_b, rep_b, bad) in enumerate(pool.imap_unordered(_mix_task, [t[:5] for t in tasks], chunksize=4), 1):
            if bad:
                members_a = sorted(p for a in bad for p in classes[slot_a][tuple(a)])
                entry = [slot_a, [list(p) for p in members_a], slot_b, [list(p) for p in classes[slot_b][tuple(rep_b)]]]
                result["audit" if flags[(slot_a, slot_b, tuple(rep_b))] else "refused"].append(entry)
            if count % 2000 == 0:
                print(f"  {count}/{len(tasks)}  {time.time() - started:.0f}s", flush=True)
    result["refused"].sort()
    # The garment pairs too: their equip code swaps a garment the new one refuses, so the menu needs
    # them all ("garments", same shape as "refused"); "audit" keeps the counts for the report.
    audit = Counter()
    for slot_a, parts_a, slot_b, parts_b in result["audit"]:
        audit[f"{slot_a}/{slot_b}"] += len(parts_a) * len(parts_b)
    result["garments"] = sorted(result["audit"])
    result["audit"] = dict(sorted(audit.items()))
    mix_file(sex_name).write_text(json.dumps(result), encoding="utf-8")
    pairs = Counter((e[0], e[2]) for e in result["refused"])
    print(f"done in {time.time() - started:.0f}s; refused (worn, put on): {dict(pairs.most_common(30))}; "
          f"audit entries {len(result['audit'])}")


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    cmd, sex_name = sys.argv[1], sys.argv[2]
    if cmd == "torso":
        cmd_torso(sex_name)
    elif cmd == "neck":
        cmd_neck(sex_name)
    elif cmd == "under":
        cmd_under(sex_name)
    elif cmd == "gloves":
        cmd_gloves(sex_name)
    elif cmd == "hats":
        cmd_hats(sex_name)
    elif cmd == "wrist":
        cmd_wrist(sex_name)
    elif cmd == "nones":
        cmd_nones(sex_name)
    elif cmd == "swaps":
        cmd_swaps(sex_name)
    elif cmd == "last":
        cmd_last(sex_name)
    elif cmd == "toplegs":
        cmd_toplegs(sex_name)
    elif cmd == "legs":
        cmd_legs(sex_name)
    elif cmd == "mix":
        cmd_mix(sex_name)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
