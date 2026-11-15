"""Rockstar's own clothes shop putting one item on a ped, run as their code runs it.

    python tools/clothing/equip.py try m "c11=4:0 c8=15:0 c3=4:0 c4=10:0 c6=10:0" c7:18:0
                                                    one try-on: the outfit before, the item, the outfit after

This is the reference the menu (src/ClothingShop/Look.cs) is checked against (equipcheck.py). Their
shop's try-on (TRY_ON_SELECTED_CLOTHING_ITEM in clothes_shop_core.sch) is run on a simulated ped: it
puts the item on with their equip function (SET_PED_COMP_ITEM_CURRENT_MP: an item's requisites, the
cut of a shirt under a jacket, the arms, gloves...) and then their combo check
(FORCE_VALID_PED_COMPONENT_COMBO_FOR_ITEM_MP), which swaps whatever doesn't go with it, each swap
checked again in turn. The ped's components and props are plain numbers here; the natives that set
and read them work on those. Nothing of their code is copied: rscript.py runs it where it lies.

State their code keeps between two choices, and that the menu has to keep too:
  - what the player owns (their equip code only swaps in owned clothes: the `owned` set),
  - the last shirt worn under a jacket (their shop controller notes it after every top change, and
    a jacket put on later gets it back under it: `last`).
"""
import sys

import rscript
from rockstar import ANCHOR_SLOTS, DUMMY, MODELS, Rules, signed
from rscript import Struct, Sym

SHOP_FILES = ["singleplayer/scripts/shops/clothes_shop_core.sch",
              "singleplayer/include/private/shops/shop_private.sch"]
CONST_FILES = ["singleplayer/include/private/shops/clothes_shop_private.sch",
               "singleplayer/include/public/ped_component_public.sch",
               "singleplayer/include/private/ped_component_data.sch",
               "singleplayer/include/globals/shop_globals.sch"]
# The anchor numbers their prop "none" entries stand for.
PROP_NONE = {0: "PROPS_HEAD_NONE", 1: "PROPS_EYES_NONE", 2: "PROPS_EARS_NONE", 6: "PROPS_LWRIST_NONE",
             7: "PROPS_RWRIST_NONE"}
ALL_COMPONENTS = range(12)
NOOPS = ("SET_MP_INT_CHARACTER_STAT", "SET_PED_MICRO_MORPH", "CLEAR_PED_BLOOD_DAMAGE_BY_ZONE", "SET_PED_CONFIG_FLAG",
         "SET_PLAYER_PARACHUTE_VARIATION_OVERRIDE", "SET_PLAYER_PARACHUTE_PACK_TINT_INDEX",
         "CLEAR_PLAYER_PARACHUTE_PACK_MODEL_OVERRIDE", "GET_PED_HEAD_BLEND_DATA", "SET_PED_HAIR_TINT",
         "SET_HEAD_BLEND_PALETTE_COLOR", "UPDATE_TATOOS_MP", "EQUIP_TORSO_DECALS_MP", "GIVE_PED_TEMP_TATTOO_MP",
         "REMOVE_TATTOOS_IN_UPGRADE_GROUP_MP", "SET_MP_TATTOO_CURRENT", "SET_MP_TATTOO_VIEWED",
         "EQUIP_HAIR_OVERLAY_MP", "REMOVE_MP_HEIST_GEAR", "SET_MP_PED_COMP_ITEM_NO_LONGER_NEW",
         "STORE_CLOTHES_CHANGE_PLAYSTATS", "CLEAR_BLOOD_DECALS_FOR_ITEM")


class Equip(Rules):
    """Rules with a whole ped: their equip code runs for real instead of being logged."""

    def __init__(self, sex_name: str):
        import rockstar
        rockstar.FILES = list(dict.fromkeys(rockstar.FILES + SHOP_FILES))
        super().__init__(sex_name)
        for rel in CONST_FILES:
            self.script.read_enums((rscript.SOURCE / rel).read_text(encoding="latin-1"))
        self.owned = None           # predicate (slot, drawable, texture) -> bool; None = nothing owned
        self.script.natives.update(self.ped_natives())
        for name in ("SET_PED_COMP_ITEM_CURRENT_MP",):
            self.script.natives.pop(name, None)

    # ---- the ped ---------------------------------------------------------------------------------------

    def ped_natives(self) -> dict:
        enums = self.script.enums

        def set_variation(script, v, c):
            self.worn[v[1]] = (v[2], v[3])
            return 0

        def set_prop(script, v, c):
            if v[2] is None or v[2] < 0:
                self.worn_props.pop(v[1], None)
            else:
                self.worn_props[v[1]] = (v[2], v[3])
            return 0

        def clear_prop(script, v, c):
            self.worn_props.pop(v[1], None)
            return 0

        def clear_all_props(script, v, c):
            self.worn_props.clear()
            return 0

        def current_item(script, v, c):
            # GET_PED_COMP_ITEM_CURRENT_MP(ped, type[, anchor])
            if v[1] == self.props_type:
                anchor = v[2] if len(v) > 2 and isinstance(v[2], int) else 0
                part = self.worn_props.get(anchor)
                if part is None:
                    return enums.get(PROP_NONE.get(anchor, "PROPS_HEAD_NONE"), 0)
                return self.value(ANCHOR_SLOTS.get(anchor, "p0"), *part)
            slot = self.type_slot.get(v[1])
            if v[1] == enums.get("COMP_TYPE_HAIR"):
                tag = MODELS[self.sex.sex][1]
                hair = self.worn.get(2, (0, 0))
                return enums.get(f"HAIR_{tag}_{hair[0]}_{hair[1]}", enums.get(f"HAIR_{tag}_DLC", DUMMY))
            if slot is None:
                return DUMMY
            return self.value(slot, *self.worn.get(int(slot[1:]), (0, 0)))

        item_data = self.script.where.get("GET_PED_COMP_DATA_FOR_ITEM_MP")

        def comp_data(script, v, c):
            # Their item data, with "acquired" answered from what the player owns.
            del script.natives["GET_PED_COMP_DATA_FOR_ITEM_MP"]
            try:
                data = script.invoke("GET_PED_COMP_DATA_FOR_ITEM_MP", [(x, cell) for x, cell in zip(v, c)])
            finally:
                script.natives["GET_PED_COMP_DATA_FOR_ITEM_MP"] = comp_data
            if not isinstance(data, Struct):
                return data
            kind, value = v[1], v[2]
            slot = "p" if kind == self.props_type else self.type_slot.get(kind)
            owned = self.owns(kind, value, data)
            bits = data["iProperties"]
            acquired = 1 << enums["PED_COMPONENT_ACQUIRED_BIT"]
            available = 1 << enums["PED_COMPONENT_AVAILABLE_BIT"]
            if owned:
                bits |= acquired | available
            elif slot is not None:
                bits &= ~acquired
                bits |= available
            data["iProperties"] = bits
            return data

        def owned_bit(script, v, c):
            # IS_BIT_SET_SHOP_PED_APPAREL_SCRIPT(hash, slot): acquired / seen bits of a DLC item
            item = self.by_hash.get(v[0])
            if v[1] == enums.get("PED_COMPONENT_ACQUIRED_SLOT"):
                return bool(item) and self.owned is not None and self.owned((item.slot, item.drawable, item.texture))
            return True

        def guess(value):
            return lambda script, v, c: value

        def worn_tag(script, v, c):
            # DOES_CURRENT_PED_COMPONENT_HAVE_RESTRICTION_TAG(ped, component, tag)
            part = self.worn.get(v[1], (0, 0))
            item = self.at.get((f"c{v[1]}", *part))
            name = script.const_names.get(str(v[2])) or str(v[2])[len("DLC_RESTRICTION_TAG_"):]
            return bool(item) and name in item.tags

        prop_counts, texture_counts = {}, {}
        for slot, items in self.sex.slots.items():
            if slot[0] == "p":
                prop_counts[int(slot[1:])] = max((i.drawable for i in items), default=-1) + 1
                for i in items:
                    key = (int(slot[1:]), i.drawable)
                    texture_counts[key] = max(texture_counts.get(key, 0), i.texture + 1)
        # Heist gear (night vision, rebreathers) comes off with a hat in their shop: none here.
        self.script.enums.setdefault("GEAR_MAX_AMOUNT", 0)

        def prop_links(kind):
            def count(script, v, c):
                item = self.by_hash.get(v[0])
                return len(getattr(item, kind)) if item else 0

            def get(script, v, c):
                # (hash, index, &name hash, &enum value, &anchor)
                item = self.by_hash.get(v[0])
                links = getattr(item, kind) if item else []
                link = links[v[1]] if 0 <= v[1] < len(links) else (0, 0, 0)
                for cell, value in zip(c[2:5], (signed(link[0]), link[1], link[2])):
                    if cell is not None:
                        cell.set(value)
                return 0
            return count, get

        forced_count, forced_get = prop_links("forced_props")
        variant_count, variant_get = prop_links("variant_props")

        natives = {
            "GET_SHOP_PED_APPAREL_FORCED_PROP_COUNT": forced_count,
            "GET_FORCED_PROP": forced_get,
            "GET_SHOP_PED_APPAREL_VARIANT_PROP_COUNT": variant_count,
            "GET_VARIANT_PROP": variant_get,
            "SET_PED_HEAD_BLEND_DATA": guess(0),
            # Array sizes: only ever asked here for counters and tattoo/outfit lists it resets.
            "COUNT_OF": guess(0),
            # No crew, not in the casino; no tattoo data (the printed T-shirts whose print is a tattoo
            # preset are therefore not listed: equipcheck.py leaves them out of the menu check).
            "IS_LOCAL_PLAYER_IN_ACTIVE_CLAN": guess(False),
            "IS_PLAYER_IN_CASINO": guess(False),
            "GET_TATTOO_ENUM_FROM_DLC_HASH": guess(Sym("INVALID_TATTOO")),
            "GET_TATTOO_DATA": guess(False),
            "DOES_CURRENT_PED_COMPONENT_HAVE_RESTRICTION_TAG": worn_tag,
            "GET_NUMBER_OF_PED_PROP_DRAWABLE_VARIATIONS": lambda script, v, c: prop_counts.get(v[1], 0),
            "GET_NUMBER_OF_PED_PROP_TEXTURE_VARIATIONS": lambda script, v, c: texture_counts.get((v[1], v[2]), 0),
            "GET_CURRENT_HUD_STATE": guess(Sym("HUD_STATE_NO_DISPLAY")),
            "IS_FM_CLOTHING_MASK_A_CREW_MASK": guess(False),
            "PLAYER_ID": guess(0),
            "NETWORK_GET_PLAYER_INDEX_FROM_PED": guess(0),
            "INVALID_PLAYER_INDEX": guess(-1),
            "HAS_IMPORTANT_STATS_LOADED": guess(True),
            "HAS_PED_HEAD_BLEND_FINISHED": guess(True),
            "IS_USING_CUSTOM_PLAYER_MODEL": guess(False),
            "IS_MP_TATTOO_CURRENT": guess(False),
            "ShouldPlayerWearCrewTshirt": guess(False),
            "GET_MP_FLOAT_CHARACTER_STAT": guess(0.0),
            "GET_TATTOO_FACTION_FOR_PED": guess(0),
            # The player's per-item "seen" stats: no index, so nothing is written.
            "GET_FM_MALE_SHOP_PED_APPAREL_ITEM_INDEX": guess(-1),
            "GET_FM_FEMALE_SHOP_PED_APPAREL_ITEM_INDEX": guess(-1),
            "SET_PED_COMPONENT_VARIATION": set_variation,
            "SET_PED_PROP_INDEX": set_prop,
            "CLEAR_PED_PROP": clear_prop,
            "CLEAR_ALL_PED_PROPS": clear_all_props,
            "GET_PED_PALETTE_VARIATION": guess(0),
            "GET_PED_COMP_ITEM_CURRENT_MP": current_item,
            "IS_BIT_SET_SHOP_PED_APPAREL_SCRIPT": owned_bit,
            "DOES_ENTITY_EXIST": lambda script, v, c: bool(v[0]),
            "IS_SHOP_PED_OK": guess(True),
            "GET_ACTIVE_CHARACTER_SLOT": guess(0),
            "GET_SAVE_GAME_ARRAY_SLOT": guess(0),
        }
        if item_data:
            natives["GET_PED_COMP_DATA_FOR_ITEM_MP"] = comp_data
        # Things their equip code does on the way that aren't clothes: stats, tattoos and crew
        # emblems (skin overlays), hair overlays, blood, parachute looks, heist gear, config flags.
        for name in NOOPS:
            natives[name] = guess(0)
        return natives

    def owns(self, kind, value, data) -> bool:
        """Does the player own this item (their "acquired" bit)? The "none" items and whatever
        their data marks free are; otherwise our owned set decides."""
        if self.owned is None:
            return False
        if kind == self.props_type:
            if data["iDrawable"] == -1:
                return True
            item = self.prop_items.get(value)
            return bool(item) and self.owned((item.slot, item.drawable, item.texture))
        slot = self.type_slot.get(kind)
        if slot is None:
            return True
        return self.owned((slot, data["iDrawable"], data["iTexture"]))

    def dress(self, outfit: dict) -> None:
        """outfit: {"c11": (d, t), "p0": (d, t), ...}; slots not given are 0:0 (no prop)."""
        self.worn = {c: (0, 0) for c in ALL_COMPONENTS}
        self.worn_props = {}
        for slot, part in outfit.items():
            if slot[0] == "c":
                self.worn[int(slot[1:])] = tuple(part)
            elif part is not None and part[0] >= 0:
                self.worn_props[int(slot[1:])] = tuple(part)

    def outfit(self) -> dict:
        out = {f"c{c}": self.worn.get(c, (0, 0)) for c in ALL_COMPONENTS}
        for anchor in ANCHOR_SLOTS:
            if anchor in self.worn_props:
                out[f"p{anchor}"] = self.worn_props[anchor]
        return out

    # ---- the shop --------------------------------------------------------------------------------------

    def item_value(self, slot: str, part) -> tuple:
        """(their component type, their enum value) for one of our items, or a prop slot's "none"."""
        enums = self.script.enums
        if slot[0] == "p":
            if part is None:
                return self.props_type, enums[PROP_NONE[int(slot[1:])]]
            return self.props_type, self.value(slot, *part)
        return self.slot_type[slot], self.value(slot, *part)

    def try_on(self, outfit: dict, slot: str, part, owned=None, last=None, label: str = "CLO_LBL_NONE") -> dict:
        """Their shop trying one item on (previewing): the outfit after. `part` is (drawable, colour)
        or None for a prop slot's "None" row; `label` a menu row's override (CLO_LBL_NO_JACKET...).
        `last` is the shop controller's last under-jacket item ((their type, value, colour) or None)."""
        enums = self.script.enums
        self.owned = owned
        self.dress(outfit)
        kind, value = self.item_value(slot, part)
        g = self.script.globals
        g["g_iPedComponentNest"] = 0
        g["g_bInMultiplayer"] = True
        g["g_eLastStoredCompName"] = last[1] if last else DUMMY
        g["g_eLastStoredCompType"] = last[0] if last else enums["COMP_TYPE_JBIB"]
        g["g_iLastStoredCompTexture"] = last[2] if last else 0
        items = Struct(eItems=Struct({0: value}), eTypes=Struct({0: kind}),
                       iItemLabelOverride=Struct({0: enums.get(label, 0)}))
        g["g_sShopCompItemData"] = items
        g["g_bShopMenuOptionDisabled"] = Struct({0: False})
        data = Struct()
        data["sBrowseInfo"] = Struct(iCurrentItem=0)
        data["iShopFlags"] = 1 << enums["SHOPFLAG_bPreviewing"]
        data["iSelectedItemFlags"] = 0
        data["ePedModel"] = self.model
        data["eMenu"] = 0
        data["sCutsceneData"] = Struct(pedID=0)
        for field, target in (("fpIsPedCompItemCurrent", "IS_PED_COMP_ITEM_CURRENT_MP"),
                              ("fpGetPedCompItemCurrent", "GET_PED_COMP_ITEM_CURRENT_MP"),
                              ("fpSetPedCompItemCurrent", "SET_PED_COMP_ITEM_CURRENT_MP"),
                              ("fpIsPedCompItemAvailable", "IS_PED_COMP_ITEM_AVAILABLE_MP"),
                              ("fpIsPedCompItemAcquired", "IS_PED_COMP_ITEM_ACQUIRED_MP"),
                              ("fpGetPedCompDataForItem", "GET_PED_COMP_DATA_FOR_ITEM_MP"),
                              ("fpForceValidPedCompComboForItem", "FORCE_VALID_PED_COMPONENT_COMBO_FOR_ITEM_MP"),
                              ("fpGetPedComponentItemRequisite", "GET_PED_COMPONENT_ITEM_REQUISITE_MP"),
                              ("fpIsAnyVariationOfItemAcquired", "IS_ANY_VARIATION_OF_ITEM_ACQUIRED_MP"),
                              ("fpCanPedComponentItemMixWithItem", "CAN_PED_COMPONENT_ITEM_MIX_WITH_ITEM_MP"),
                              ("fpDressFreemodePlayerAtStartTorso", "DRESS_FREEMODE_PLAYER_AT_START_TORSO")):
            data[field] = Sym(target)
        cell = rscript.Cell({0: data}, 0)
        self.script.invoke("TRY_ON_SELECTED_CLOTHING_ITEM", [(data, cell)])
        return self.outfit()


    # ---- their menus -----------------------------------------------------------------------------------

    BUILDERS = (("UPPER", True), ("LOWER", False), ("FEET", False), ("HATS", False), ("GLASSES", False),
                ("ACCESSORIES", True), ("MASKS", False))

    def builder_for(self, menu: int):
        """Which of their MP menu builders fills this submenu: (name, takes a requisite pointer)."""
        cache = self.__dict__.setdefault("_builder_for", {})
        if menu not in cache:
            cache[menu] = next(((name, req) for name, req in self.BUILDERS
                                if self.ask(f"IS_MP_{name}_MENU", menu)), None)
        return cache[menu]

    def offered(self, outfit: dict, menu: int) -> list:
        """Their shop's rows for one submenu with this outfit on: [(their type, value, label, enabled)]
        in menu order. Ranks, crews and venues aside (nothing is locked here), this is what their
        menu shows."""
        builder = self.builder_for(menu)
        if builder is None:
            return []
        name, takes_req = builder
        self.dress(outfit)
        rows = []

        def record(script, v, c):
            # (info, ped, model, current submenu, submenu, item, type, secondary, label, unlocked, disabled, ...)
            if v[4] == menu or v[4] == self.script.enums.get("CLO_MENU_NONE"):
                disabled = v[10] if len(v) > 10 else 0
                rows.append((v[6], v[5], v[8] if len(v) > 8 else 0, not disabled))
            return 0
        self.script.natives["PD_RECORD_ROW"] = record
        args = [Sym("PD_RECORD_ROW")]
        if takes_req:
            args.append(Sym("GET_PED_COMPONENT_ITEM_REQUISITE_MP"))
        args += [Struct(), 3 if self.sex.sex == "m" else 4, menu]
        try:
            self.script.call(f"SETUP_MP_CLOTHES_{name}", *args)
        finally:
            del self.script.natives["PD_RECORD_ROW"]
        return rows

    def menus(self) -> list:
        """Every submenu one of their MP builders fills."""
        return [value for name, value in sorted(self.script.enums.items(), key=lambda kv: kv[1])
                if name.startswith("CLO_MENU_") and isinstance(value, int) and self.builder_for(value)]

    # ---- around a try-on ------------------------------------------------------------------------------

    @property
    def under_none(self) -> int:
        """Their "no top under the jacket" under-layer (men only: SPECIAL_FMM_15_0)."""
        return 15

    def no_gloves(self, outfit: dict):
        """The arms their gloves menu's "None" row puts on for this outfit (SETUP_MP_CLOTHES_DLC_GLOVES
        run, its CLO_LBL_NO_GLOVES row read)."""
        self.dress(outfit)
        rows = []

        def record(script, v, c):
            rows.append((v[5], v[6], v[8] if len(v) > 8 else 0))
            return 0
        self.script.natives["RECORD_GLOVE_ROW"] = record
        try:
            self.script.call("SETUP_MP_CLOTHES_DLC_GLOVES", Sym("RECORD_GLOVE_ROW"),
                             Sym("GET_PED_COMPONENT_ITEM_REQUISITE_MP"), Struct(), 3 if self.sex.sex == "m" else 4, 0)
        finally:
            del self.script.natives["RECORD_GLOVE_ROW"]
        label = self.script.enums["CLO_LBL_NO_GLOVES"]
        for value, kind, lab in rows:
            if lab == label:
                return self.part("c3", value)
        return None

    def step(self, outfit: dict, slot: str, part, label: str, owned, last):
        """One menu choice tried on, and the shop controller's note of the last under-jacket item
        brought up to date afterwards (it checks after every top change, previews included):
        (outfit after, last after)."""
        after = self.try_on(outfit, slot, part, owned=owned, last=last, label=label)
        return after, self.note_last(outfit, after, last)

    def note_last(self, before: dict, after: dict, last):
        """Their shop controller's "track last top player wears so we can re-apply it when we go from
        a closed to open jacket": run when the top or the under-layer changed."""
        if before.get("c11") == after.get("c11") and before.get("c8") == after.get("c8"):
            return last
        enums = self.script.enums
        top, under = after.get("c11", (0, 0)), after.get("c8", (0, 0))
        jbib, special = self.value("c11", *top), self.value("c8", *under)
        item = self.at.get(("c11", *top))
        tags = item.tags if item else set()
        jbib_hash = signed(item.hash) if item and item.hash else -1
        if self.ask("IS_JBIB_COMPONENT_A_JACKET", self.model, jbib, jbib_hash):
            if "JACKET_ONLY" not in tags or "BIKER_VEST" in tags:
                if self.sex.sex == "f" and under in ((2, 0), (3, 0), (14, 0)):
                    return last          # their female dummy under-layers aren't saved
                return self.stored(enums["COMP_TYPE_SPECIAL"], special, under[1])
            return last
        if "SWEAT_VEST" not in tags and "BASIC_VEST" not in tags:
            return self.stored(enums["COMP_TYPE_JBIB"], jbib, top[1])
        return None

    def stored(self, kind, value, texture):
        """SET_LAST_UNDER_JACKET_ITEM: what it keeps (it forgets items without a name or an alternate)."""
        g = self.script.globals
        g["g_eLastStoredCompName"], g["g_eLastStoredCompType"], g["g_iLastStoredCompTexture"] = DUMMY, kind, 0
        if value == DUMMY:
            return None
        self.script.call("SET_LAST_UNDER_JACKET_ITEM", kind, value, texture, 0)
        if g["g_eLastStoredCompName"] == DUMMY:
            return None
        return (g["g_eLastStoredCompType"], g["g_eLastStoredCompName"], g["g_iLastStoredCompTexture"])


def parse_outfit(text: str) -> dict:
    out = {}
    for word in text.split():
        slot, _, part = word.partition("=")
        d, t = part.split(":")
        out[slot] = (int(d), int(t))
    return out


def cmd_masks(sex_name: str) -> None:
    """What their mask shop sells: every row of their mask submenus (SETUP_MP_CLOTHES_MASKS), asked
    with only the starter clothes on: masks_<sex>.json {"menus": {submenu name: [[d, t], ...]}} in
    their menu order. Rows that are greyed out are listed too (greying depends on what is worn)."""
    import json
    from pathlib import Path
    equip = Equip(sex_name)
    outfit = {"c11": (0, 0), "c8": (15, 0) if sex_name == "m" else (3, 0), "c3": (0, 0), "c4": (0, 0), "c6": (1, 0)}
    names = {v: k for k, v in equip.script.enums.items() if k.startswith("CLO_MENU_") and isinstance(v, int)}
    berd = equip.slot_type["c1"]
    menus = {}
    for menu in equip.menus():
        if equip.builder_for(menu) != ("MASKS", False):
            continue
        rows = []
        for kind, value, label, enabled in equip.offered(outfit, menu):
            part = equip.part("c1", value) if kind == berd else None
            if part and list(part) not in rows:
                rows.append(list(part))
        if rows:
            menus[names.get(menu, str(menu))] = rows
    path = Path(__file__).resolve().parent / f"masks_{sex_name}.json"
    path.write_text(json.dumps({"menus": menus}), encoding="utf-8")
    print(f"{len(menus)} mask menus, {sum(len(v) for v in menus.values())} rows: {path.name}")
    for name, rows in menus.items():
        print(f"  {name}: {len(rows)}")


def cmd_fprops(sex_name: str) -> None:
    """The props their try-on puts on with a mask whose item data forces them (a neck gaiter's cap, a
    bandana's cap and glasses): fprops_<sex>.json {"masks": {"d:t": [[slot, d, t], ...]}}, asked by
    trying each sold mask on over the starter clothes (their data names some of those props only by a
    place in the base-game prop list, which their code resolves)."""
    import json
    from pathlib import Path
    import dumpdata
    from rockstar import menu_parts
    equip = Equip(sex_name)
    outfit = {"c11": (0, 0), "c8": (15, 0) if sex_name == "m" else (3, 0), "c3": (0, 0), "c4": (0, 0), "c6": (1, 0)}
    forcing = {(i.drawable, i.texture) for i in dumpdata.load_slot(sex_name, "c1") if i.forced_props}
    sold = sorted(p for p in menu_parts(sex_name).get("c1", ()) if p in forcing)
    out = {}
    for part in sold:
        after = equip.try_on(outfit, "c1", part, owned=lambda key: True)
        props = [[slot, *after[slot]] for slot in ("p0", "p1", "p2", "p6", "p7") if slot in after]
        if props:
            out[f"{part[0]}:{part[1]}"] = props
    path = Path(__file__).resolve().parent / f"fprops_{sex_name}.json"
    path.write_text(json.dumps({"masks": out}), encoding="utf-8")
    print(f"{len(sold)} sold masks force props, {len(out)} put some on: {path.name}")


def cmd_reqs(sex_name: str) -> None:
    """What else their SET_PED_COMP_ITEM_CURRENT_MP puts on with an item whose data forces other
    components (cargo trousers' boots, shoes' socks, a mask's hair...): reqs_<sex>.json {"items":
    {"slot:d:t": [[slot, d, t], ...]}}. Every sold item outside the tops (whose arms, under-layer and
    decal the catalogue already carries) is set on its own over the starter clothes; the components
    that changed are its requisites."""
    import json
    from pathlib import Path
    import dumpdata
    from rockstar import menu_parts
    equip = Equip(sex_name)
    start = {"c11": (0, 0), "c8": (15, 0) if sex_name == "m" else (3, 0), "c3": (0, 0), "c4": (0, 0), "c6": (1, 0)}
    parts = menu_parts(sex_name)
    out = {}
    for slot in ("c1", "c4", "c6", "c7", "c8", "c10"):
        forcing = {(i.drawable, i.texture) for i in dumpdata.load_slot(sex_name, slot)
                   if any(link[2] != int(slot[1:]) for link in (i.forced or []))}
        for part in sorted(p for p in parts.get(slot, ()) if p in forcing):
            equip.owned = lambda key: True
            equip.dress(start)
            before = equip.outfit()
            kind, value = equip.item_value(slot, part)
            equip.script.call("SET_PED_COMP_ITEM_CURRENT_MP", 1, kind, value, False)
            after = equip.outfit()
            changed = [[s, *after[s]] for s in sorted(after, key=lambda s: (s[0], int(s[1:])))
                       if s != slot and s[0] == "c" and after.get(s) != before.get(s)]
            if changed:
                out[f"{slot}:{part[0]}:{part[1]}"] = changed
    path = Path(__file__).resolve().parent / f"reqs_{sex_name}.json"
    path.write_text(json.dumps({"items": out}), encoding="utf-8")
    from collections import Counter
    print(f"{len(out)} items bring other parts: {path.name}",
          dict(Counter((k.split(':')[0], c[0]) for k, v in out.items() for c in v)))


def main() -> None:
    if len(sys.argv) >= 3 and sys.argv[1] == "reqs":
        cmd_reqs(sys.argv[2])
        return
    if len(sys.argv) >= 3 and sys.argv[1] == "masks":
        cmd_masks(sys.argv[2])
        return
    if len(sys.argv) >= 3 and sys.argv[1] == "fprops":
        cmd_fprops(sys.argv[2])
        return
    if len(sys.argv) >= 5 and sys.argv[1] == "try":
        equip = Equip(sys.argv[2])
        outfit = parse_outfit(sys.argv[3])
        slot, d, t = sys.argv[4].split(":")
        after = equip.try_on(outfit, slot, (int(d), int(t)), owned=lambda key: True)
        for key in sorted(after, key=lambda s: (s[0], int(s[1:]))):
            mark = "" if outfit.get(key, (0, 0)) == after[key] else "   <-"
            print(f"{key:4} {after[key][0]}:{after[key][1]}{mark}")
        print("unknown natives:", dict(equip.unknown))
        return
    print(__doc__)


if __name__ == "__main__":
    main()
