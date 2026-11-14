"""Ask Rockstar's own clothing rules about our items.

    python tools/clothing/rockstar.py torso m       arms their rules give each jacket over each kind of
                                                    under-layer, next to what fit.py measured
    python tools/clothing/rockstar.py under m       which shirt goes under which jacket by their rules, and
                                                    in which cut: written to under_<sex>.json
    python tools/clothing/rockstar.py legs m        which version of boots and trousers their rules use
                                                    for every pair, and the pairs they refuse: legs_<sex>.json
    python tools/clothing/rockstar.py toplegs m     the trousers their rules don't let a top be worn with
                                                    (tux jackets, tailcoats, tucked shirts...): toplegs_<sex>.json
    python tools/clothing/rockstar.py hats f        the hats their rules keep off certain hairstyles (a cap
                                                    over a ponytail clips): hats_<sex>.json
    python tools/clothing/rockstar.py gloves m      which glove drawable is which bare arms' gloved version
                                                    by their table: gloves_<sex>.json
    python tools/clothing/rockstar.py neck m        which neck items (chains, scarves, ties) their shop
                                                    offers with every top and every jacket over every
                                                    under-layer: written to neck_<sex>.json (minutes of
                                                    CPU, several processes; no game needed)

The rules are functions in the game's script source (stuff-for-claude/GTAV Source, not part of this
repo). rscript.py runs them as they are; this module supplies the game natives they call, answered
from our dump of the game's items (tools/clothing/raw), and turns our items into the enum values
the scripts work with and back. The source is older than the game build the server runs: an item
newer than it is judged by its tags alone, which is how the scripts treat most recent clothes anyway.
"""
import json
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
        self.prop_items = {}    # props as the scripts' enum values, for the questions that take one (cmd_hats)

    # ---- natives ---------------------------------------------------------------------------------------

    def natives(self) -> dict:
        def tag(script, v, c):
            item = self.by_hash.get(v[0])
            return bool(item) and str(v[1])[len(TAG_PREFIX):] in item.tags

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
            if slot is None:
                return DUMMY
            return self.value(slot, *self.worn.get(int(slot[1:]), (0, 0)))

        def setup_query(script, v, c):
            # (ped, shop, lock, components or props, ?, component number): every DLC item of that slot
            slot = f"c{v[5]}" if isinstance(v[5], int) and v[5] >= 0 and str(v[3]) == "SHOP_PED_COMPONENT" else None
            self.query = [i for i in self.sex.slots.get(slot, []) if i.hash] if slot else []
            return len(self.query)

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
            self.listed.append((v[5], v[6], v[10]))
            return 0

        def dlc_marker(script, v, c):
            return self.marker.get(f"c{v[1]}", DUMMY) if isinstance(v[1], int) else DUMMY

        def comp_from_type(script, v, c):
            slot = self.type_slot.get(v[0])
            return int(slot[1:]) if slot else -1

        forced_count, forced_get = links("forced")
        variant_count, variant_get = links("variants")

        def guess(value):
            def answer(script, v, c):
                return value
            return answer

        return {
            "HASH": lambda script, v, c: signed(rscript.joaat(v[0])),
            "GET_HASH_KEY": lambda script, v, c: signed(rscript.joaat(v[0])),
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
            "GET_PED_PROP_INDEX": guess(-1),
            "GET_PED_PROP_TEXTURE_INDEX": guess(-1),
            "GET_HASH_NAME_FOR_PROP": guess(0),
            "IS_PED_WEARING_RADIO_HEADSET": guess(False),
            "SETUP_SHOP_PED_APPAREL_QUERY_TU": setup_query,
            "SETUP_SHOP_PED_APPAREL_QUERY": setup_query,
            "GET_SHOP_PED_QUERY_COMPONENT": query_component,
            "GET_SHOP_PED_QUERY_COMPONENT_INDEX": query_index,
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
        item = self.item_of.get((slot, value))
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

    def wear(self, **parts) -> None:
        """What the ped the scripts look at is wearing for the next questions: wear(c11=(4, 0), c8=(15, 0))."""
        self.worn = {int(slot[1:]): tuple(part) for slot, part in parts.items()}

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


def cmd_hats(sex_name: str) -> None:
    """{"refused": {hair drawable: [hat drawables their check keeps off that hairstyle]}}. Their rule
    only knows base-game hairstyles (ponytails and buns under caps, bobs under helmets)."""
    rules = Rules(sex_name)
    script, enums, tag = rules.script, rules.script.enums, MODELS[sex_name][1]
    marker = enums[f"PROPS_{tag}_DLC"]
    hats, values, count = {}, {}, 0
    for item in rules.sex.slots["p0"]:
        hats.setdefault(item.drawable, item)
    for d, item in sorted(hats.items()):
        if item.is_base:
            names = [f"PROPS_{tag}_{kind}_{d}_{item.texture}" for kind in ("HAT", "HELMET", "EARDEFENDERS")]
            value = next((enums[n] for n in names if n in enums), None)
        else:
            value, count = marker + count, count + 1
        if value is not None:
            values[d] = value
            rules.prop_items[value] = item

    def item_data(script_, v, c):
        # Stands in for their item lookup: the hat check only reads these two globals afterwards.
        item = rules.prop_items.get(v[2]) if v[1] == rules.props_type else None
        script_.globals["g_iLastDLCItemNameHash"] = signed(item.hash) if item is not None and item.hash else -1
        script_.globals["g_iLastDLCItemLockHash"] = signed(item.lock) if item is not None and item.lock else 0
        return rscript.Struct()

    script.natives["GET_PED_COMP_DATA_FOR_ITEM_MP"] = item_data
    script.natives["GET_DEFAULT_DLC_PED_COMPONENT_FOR_PROP"] = lambda script_, v, c: marker
    refused = {}
    for hair in range(0, 80):
        value = enums.get(f"HAIR_{tag}_{hair}_0")
        if value is None:
            continue
        bad = [d for d, hat in sorted(values.items()) if not rules.ask("DO_HAT_AND_HAIR_CHECK_MP", rules.model, hat, value)]
        if bad:
            refused[str(hair)] = bad
    hats_file(sex_name).write_text(json.dumps({"refused": refused}, sort_keys=True), encoding="utf-8")
    print(f"{len(values)} hats: " + (", ".join(f"hair {h} refuses {len(b)}" for h, b in refused.items()) or "no hairstyle refuses any"))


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


def _neck_offer(task: tuple) -> tuple:
    """(sex, top (d, t), under (d, t)) -> the neck drawables their shop offers (enabled) for that outfit."""
    sex_name, top, under = task
    rules = _WORKER.get(sex_name)
    if rules is None:
        rules = _WORKER[sex_name] = Rules(sex_name)
    rules.wear(c11=top, c8=under)
    enabled, listed = set(), set()
    for menu in NECK_MENUS:
        for part, ok in rules.shop_menu(menu, "c7"):
            if part is None:
                continue
            listed.add(part[0])
            if ok and part[1] == 0:
                enabled.add(part[0])
    return top[0], under[0], sorted(enabled), sorted(listed)


def cmd_neck(sex_name: str) -> None:
    """Ask their shop menu builder, outfit by outfit. Closed tops are asked with the under-layer their
    own data puts under them; jackets with every under-layer that could go under one, and with none."""
    import multiprocessing

    import layering
    from rules import UNDER_NONE
    sex = Sex(sex_name)
    none = (UNDER_NONE[sex_name], 0)
    jackets = layering.jackets(sex)
    unders = sorted(d for d, u in layering.unders(sex).items() if (u.owners or u.names) and not (u.tags & layering.UNDER_BLOCKED))
    first = {}
    for item in sex.slots["c11"]:
        if display_name(item)[0]:
            first.setdefault(item.drawable, item)
    under_colour = {}
    for item in sex.slots["c8"]:
        under_colour.setdefault(item.drawable, item.texture)
    tasks = []
    for d, item in sorted(first.items()):
        top = (d, item.texture)
        if d in jackets:
            tasks.append((sex_name, top, none))
            tasks.extend((sex_name, top, (u, under_colour[u])) for u in unders)
        else:
            forced = [sex.decode(link) for link in item.forced]
            under = next(((f[1], f[2]) for f in forced if f and f[0] == "c8"), none)
            tasks.append((sex_name, top, under))
    print(f"{len(tasks)} outfits to ask about ({len(jackets)} jackets x {len(unders) + 1} under-layers, {len(first) - len(jackets)} other tops)", flush=True)
    started = time.time()
    result = {"menus": list(NECK_MENUS), "none": none[0], "tops": {}, "jackets": defaultdict(dict), "listed": set()}
    with multiprocessing.Pool(max(1, min(8, multiprocessing.cpu_count() - 2))) as pool:
        for count, (top, under, enabled, listed) in enumerate(pool.imap_unordered(_neck_offer, tasks, chunksize=16), start=1):
            if top in jackets:
                result["jackets"][str(top)][str(under)] = enabled
            else:
                result["tops"][str(top)] = enabled
            result["listed"].update(listed)
            if count % 500 == 0:
                print(f"  {count}/{len(tasks)}  {time.time() - started:.0f}s", flush=True)
    result["listed"] = sorted(result["listed"])
    neck_file(sex_name).write_text(json.dumps(result, sort_keys=True), encoding="utf-8")
    ever = Counter(d for enabled in result["tops"].values() for d in enabled)
    print(f"done in {time.time() - started:.0f}s; {len(result['listed'])} neck drawables listed, {len(ever)} offered with some closed top")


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
    elif cmd == "toplegs":
        cmd_toplegs(sex_name)
    elif cmd == "legs":
        cmd_legs(sex_name)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
