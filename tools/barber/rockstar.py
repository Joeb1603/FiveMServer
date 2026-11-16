"""Ask Rockstar's own barber script (hairdo_shop) about the barber shops, as GTA Online runs it.

    python tools/barber/rockstar.py all       the seven shops (positions, their keeper and outfit, the chair
                                              scene's origin, entry box, browse camera), and per body every
                                              row of their menus (label, Online price, what it puts on and
                                              takes off), the colours each menu offers and the hair overlay
                                              ("fade") every hairstyle brings. Written to rs_barber.json, and
                                              the labels the shop shows to rs_labels.json
    python tools/barber/rockstar.py probe NAME [args]   call one of their functions and print what it gives

Nothing is copied from the source (stuff-for-claude/GTAV Source, not part of the repo):
tools/clothing/rscript.py runs their functions as they are. The natives they call are answered from our
dumps: the hair slot of the clothing dump (tools/clothing/raw/dump_<sex>_c2, which items exist and their
shop data, through tools/clothing/rockstar.py's Rules), the tattoo list (tools/tattoo/raw/dump.json, for
the hair overlays) and the game's colour lists (raw/dump.json, made by dump.py tints).
Run as Online (NETWORK_IS_GAME_IN_PROGRESS), everything unlocked, prices from their tunable table (no
basket system: the PC game server's catalogue is not asked), no casino penthouse.
"""
import importlib.util
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "clothing")]

import rscript  # noqa: E402
from rscript import Struct, Sym, Vec, as_vec  # noqa: E402


def _load(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


tattoo = _load("tattoo_rockstar", HERE.parent / "tattoo" / "rockstar.py")
clothing = _load("clothing_rockstar", HERE.parent / "clothing" / "rockstar.py")
from build_catalog import Sex  # noqa: E402
from dumpdata import load_slot  # noqa: E402

CORE = "singleplayer/scripts/shops/hairdo_shop_core.sch"
PRIVATE = "singleplayer/include/private/shops/hairdo_shop_private.sch"
FILES = [CORE, PRIVATE,
         "singleplayer/include/public/shop_public.sch",
         "singleplayer/include/private/shops/shop_private.sch",
         "singleplayer/include/private/ped_component_data.sch",
         "singleplayer/include/private/tattoo_private.sch",
         "core/common/script_maths.sch"]
ENUM_FILES = tattoo.ENUM_FILES
SHOPS = ["HAIRDO_SHOP_01_BH", "HAIRDO_SHOP_02_SC", "HAIRDO_SHOP_03_V", "HAIRDO_SHOP_04_SS", "HAIRDO_SHOP_05_MP",
         "HAIRDO_SHOP_06_HW", "HAIRDO_SHOP_07_PB"]
BODIES = {"m": ("MP_M_FREEMODE_01", "TATTOO_MP_FM"), "f": ("MP_F_FREEMODE_01", "TATTOO_MP_FM_F")}
# Their Online menus (HAIRDO_MENU_ENUM): the main page's options in their order, Makeup's three under it.
MAIN_MENUS = ["HME_NGMP_HAIR", "HME_NGMP_BEARD", "HME_NGMP_EYEBROWS", "HME_NGMP_CHEST", "HME_NGMP_CONTACTS",
              "HME_NGMP_FACEPAINT", "HME_NGMP_MAKEUP"]
MAKEUP_MENUS = ["HME_NGMP_MAKEUP_BLUSHER", "HME_NGMP_MAKEUP_EYE", "HME_NGMP_MAKEUP_LIPSTICK"]
ROW_MENUS = [m for m in MAIN_MENUS if m != "HME_NGMP_MAKEUP"] + MAKEUP_MENUS
PED = 1
# Colours their try-on is run with, so the recording shows where each one goes.
TINT1, TINT2, BLEND = 7, 9, 0.65


def vec(value) -> list:
    v = as_vec(value)
    return [round(v["x"], 4), round(v["y"], 4), round(v["z"], 4)] if v is not None else [0.0, 0.0, 0.0]


def unsigned(value: int) -> int:
    return value & 0xFFFFFFFF


def hair_rules(sex: str):
    """tools/clothing's Rules with the hair slot loaded too, so hair items resolve to drawables."""
    clothing.SLOT_NAMES.setdefault("c2", "HAIR")
    data = Sex(sex)
    data.slots["c2"] = load_slot(sex, "c2")
    data.by_hash.update({i.hash: i for i in data.slots["c2"] if i.hash})
    data.base_index["c2"] = [(i.drawable, i.texture) for i in data.slots["c2"] if i.is_base]
    return clothing.Rules(sex, data)


class Barber:
    def __init__(self):
        dump = HERE / "raw" / "dump.json"
        self.dump = json.loads(dump.read_text(encoding="utf-8")) if dump.exists() else {}
        self.tints = self.dump.get("tints", {})
        # What the tattoo tool's natives need (the hair overlays are tattoos): the game's tattoo list.
        tat_dump = json.loads((HERE.parent / "tattoo" / "raw" / "dump.json").read_text(encoding="utf-8"))
        self.items = {sex: tat_dump.get("items", {}).get(sex, []) for sex in BODIES}
        self.zones, self.asked = {}, set()
        self.sex = "m"
        self.recorded = None
        self.rules = {sex: hair_rules(sex) for sex in BODIES}
        self.script = tattoo.TattooScript(FILES, ENUM_FILES + FILES, self.natives())
        self.enums = self.script.enums
        self.script.resolve_consts(ENUM_FILES + FILES)
        for rel in ENUM_FILES + FILES:
            text = (rscript.SOURCE / rel).read_text(encoding="latin-1")
            for name, value in re.findall(r"^\s*(?:CONST_FLOAT|TWEAK_FLOAT)\s+(\w+)\s+(-?\d*\.?\d+)", text, re.M):
                self.enums.setdefault(name, float(value))
        self.enum_counts = tattoo.carmod.enum_counts(ENUM_FILES + FILES)
        self.script.script_globals.update(tattoo.carmod.script_level_names(CORE))
        tattoo.Tattoos.load_tunables(self)
        self.load_tunable_arrays()
        self.script.globals["g_bInMultiplayer"] = True
        self.script.globals["g_pShopClonePed"] = 2

    def load_tunable_arrays(self) -> None:
        """Tunable arrays get their defaults in the reset procedures, in loops (`REPEAT 76 i ... [i] = 1.0`:
        the haircut multipliers) or entry by entry (the hipster hair prices). The tattoo tool's loader only
        reads plain fields."""
        tunables = self.script.globals["g_sMPTunables"]

        def number(text):
            return float(text) if "." in text else int(text)

        for rel in tattoo.TUNABLE_RESETS:
            body = (rscript.SOURCE / rel).read_text(encoding="latin-1")
            for count, var, inner in re.findall(r"REPEAT\s+(\d+)\s+(\w+)(.*?)ENDREPEAT", body, re.S | re.I):
                for field, value in re.findall(rf"g_sMPTunables\.(\w+)\[\s*{var}\s*\]\s*=\s*(-?\d+\.?\d*)", inner, re.I):
                    if not isinstance(tunables.get(field), Struct):
                        tunables[field] = Struct({i: number(value) for i in range(int(count))})
            for field, index, value in re.findall(r"g_sMPTunables\.(\w+)\[(\d+)\]\s*=\s*(-?\d+\.?\d*)\b", body, re.I):
                array = tunables.get(field)
                if not isinstance(array, Struct):
                    array = tunables[field] = Struct()
                array.setdefault(int(index), number(value))

    sex_of = tattoo.Tattoos.sex_of
    call = tattoo.Tattoos.call
    run = tattoo.Tattoos.run
    ref = staticmethod(tattoo.Tattoos.ref)
    enum_name = tattoo.Tattoos.enum_name

    # ---- natives ----------------------------------------------------------------------------------------

    def natives(self) -> dict:
        natives = tattoo.Tattoos.natives(self)

        def model(script, v, c):
            return Sym(BODIES[self.sex][0])

        def model_of(value) -> str:
            return "f" if str(value).upper() == "MP_F_FREEMODE_01" else "m"

        def hair(name):
            # Hair items: answered by tools/clothing's Rules for the body asked about.
            def answer(script, v, c):
                rules = self.rules[model_of(v[0]) if name in ("GET_PED_COMP_ITEM_FROM_NAME_HASH",
                                                              "GET_NAME_HASH_FROM_PED_COMP_ITEM") else self.sex]
                return rules.script.natives[name](rules.script, v, c)
            return answer

        def const(value):
            return lambda script, v, c: value

        def record(kind):
            def answer(script, v, c):
                if self.recorded is not None:
                    self.recorded.append((kind, [x if isinstance(x, (int, float, str)) else str(x) for x in v]))
                return 0
            return answer

        def tint_list(key):
            values = set(self.tints.get("barber", {}).get(key, []))
            return lambda script, v, c: v[0] in values

        def secondary(script, v, c):
            table = self.tints.get("secondary", [])
            return table[v[0]] if 0 <= v[0] < len(table) else v[0]

        def rgb(key):
            def answer(script, v, c):
                table = self.tints.get(key, [])
                colour = table[v[0]] if 0 <= v[0] < len(table) else (0, 0, 0)
                for cell, value in zip(c[1:4], colour):
                    if cell is not None:
                        cell.set(value)
                return 0
            return answer

        natives.update({
            "GET_ENTITY_MODEL": model,
            # Hair items and their shop data.
            **{name: hair(name) for name in ("GET_PED_COMP_ITEM_FROM_NAME_HASH", "GET_NAME_HASH_FROM_PED_COMP_ITEM",
                                             "GET_SHOP_PED_APPAREL_FORCED_COMPONENT_COUNT", "GET_FORCED_COMPONENT",
                                             "DOES_SHOP_PED_APPAREL_HAVE_RESTRICTION_TAG")},
            # The game's colours (dump.py tints).
            "GET_NUM_PED_HAIR_TINTS": const(self.tints.get("hair", 64)),
            "GET_NUM_PED_MAKEUP_TINTS": const(self.tints.get("makeup", 64)),
            "IS_PED_HAIR_TINT_FOR_BARBER": tint_list("hair"),
            "IS_PED_LIPSTICK_TINT_FOR_BARBER": tint_list("lipstick"),
            "IS_PED_BLUSH_TINT_FOR_BARBER": tint_list("blush"),
            "IS_PED_BLUSH_FACEPAINT_TINT_FOR_BARBER": tint_list("facepaint"),
            "GET_DEFAULT_SECONDARY_TINT_FOR_BARBER": secondary,
            "GET_PED_HAIR_TINT_COLOR": rgb("hairRgb"), "GET_PED_MAKEUP_TINT_COLOR": rgb("makeupRgb"),
            "GET_NUM_EYE_COLORS": const(32),
            # No stats (a fresh character), not in a casino penthouse, everything unlocked.
            "GET_PACKED_STAT_INT": const(0), "GET_PACKED_STAT_BOOL": const(False),
            "GET_MP_INT_CHARACTER_STAT": const(0), "GET_MP_FLOAT_CHARACTER_STAT": const(0.0),
            "GET_MP_BOOL_CHARACTER_STAT": const(False),
            "IS_PLAYER_IN_CASINO_APARTMENT_THEY_OWN": const(False),
            "IS_MP_CLOTHES_UNLOCKED": const(True), "DOES_SAVE_HAVE_COUPON": const(False),
            # What their try-on does to the ped, recorded.
            "SET_PED_HEAD_OVERLAY": record("overlay"), "SET_PED_HEAD_OVERLAY_TINT": record("tint"),
            "SET_HEAD_BLEND_EYE_COLOR": record("eyes"), "PD_SET_COMP": record("comp"),
            "SET_PED_COMPONENT_VARIATION": record("component"), "SET_PED_PROP_INDEX": record("prop"),
            "REMOVE_PED_CHEST_CLOTHES": record("chest"),
            # Their browse camera, recorded.
            "CREATE_CAM": const(1), "SET_CAM_COORD": record("camCoord"), "POINT_CAM_AT_COORD": record("camLook"),
            "SET_CAM_FOV": record("camFov"), "SET_CAM_ACTIVE": const(0),
        })
        return natives

    # ---- helpers ----------------------------------------------------------------------------------------

    def block(self, rel: str, first: str):
        """One SWITCH ... ENDSWITCH block of their file, parsed (code inside a procedure too big to run)."""
        lines = (rscript.SOURCE / rel).read_text(encoding="latin-1").splitlines()
        for i, line in enumerate(lines):
            if re.search(first, line):
                depth = 0
                for j in range(i, len(lines)):
                    text = lines[j].split("//")[0].strip()
                    if re.match(r"SWITCH\b", text):
                        depth += 1
                    elif re.match(r"ENDSWITCH\b", text):
                        depth -= 1
                        if depth == 0:
                            tokens = rscript.tokenize(rscript.preprocess(lines[i:j + 1]))
                            return rscript.Parser(tokens).statement()
        raise SystemExit(f"no block in {rel} starting {first!r}")

    def hair_part(self, value):
        """A hair item (their enum value) as (drawable, texture) in this body's hair slot."""
        rules = self.rules[self.sex]
        part = rules.part("c2", value)
        if part is None:
            name = self.enum_name(f"HAIR_{clothing.MODELS[self.sex][1]}_", value)
            m = re.fullmatch(r"HAIR_FM[MF]_(\d+)_(\d+)", name)
            part = (int(m.group(1)), int(m.group(2))) if m else None
        return part

    # ---- what the tool asks -----------------------------------------------------------------------------

    def shop(self, key: str, outfit) -> dict:
        shop = self.enums[key]
        info, receptionist = self.ref(), self.ref()
        self.run("GET_HAIRDO_SHOP_DATA", info, receptionist, shop)
        info = info.get()
        keeper = info["sShopKeeper"]
        anim_pos, anim_rot = self.ref(Vec()), self.ref(Vec())
        self.run("GET_HAIRDO_SHOP_ANIM_POSITION", shop, anim_pos, anim_rot)
        locate = self.ref()
        self.run("GET_HAIRDO_SHOP_LOCATE_DATA", Sym("PD_NOTHING"), shop, locate, self.ref(), self.ref(Struct()),
                 self.ref(Struct()))
        locate = locate.get()
        salon = self.call("GET_SHOP_INTERIOR_TYPE", shop) == "v_hairdresser"
        # The keeper's look in this shop: the block of their set-up that dresses her (barbers only).
        components = []
        if not salon:
            env = rscript.Env()
            env["iVariation"] = rscript.Cell({0: shop - 1}, 0)
            g = self.script.globals
            g.setdefault("sData", Struct())["sShopInfo"] = Struct(eShop=shop, sShopKeeper=Struct(pedID=PED))
            self.recorded = []
            self.script.run([outfit], env)
            components = [args[1:4] for kind, args in self.recorded if kind == "component"]
            self.recorded = None
        camera = self.camera(shop)
        return {
            "key": key, "id": SHOPS.index(key) + 1, "interior": self.call("GET_SHOP_INTERIOR_TYPE", shop),
            "salon": salon, "coords": vec(self.call("GET_SHOP_COORDS", shop)),
            "name": self.call("GET_SHOP_NAME", shop), "logo": self.call("GET_SHOP_LOGO_TEXTURE", shop),
            "blip": self.call("GET_SHOP_BLIP_SPRITE", shop), "room": unsigned(info["iRoomKey"]),
            "keeper": {"model": str(keeper["model"]), "pos": vec(keeper["vPosIdle"]), "heading": round(keeper["fHeadIdle"], 3),
                       "browse": vec(keeper["vPosBrowse"]), "browseHeading": round(keeper["fHeadBrowse"], 3),
                       "components": components},
            "anim": {"pos": vec(anim_pos.get()), "rot": vec(anim_rot.get())},
            "entry": {"a": vec(locate["vEntryPos"][0]), "b": vec(locate["vEntryPos"][1]),
                      "width": round(locate["fEntrySize"][0], 4)},
            "browse": vec(locate["vPlayerBrowsePos"]), "corona": vec(locate["vCoronaPos"]),
            "goto": vec(locate["vPlayerGoToPos"]),
            "door": vec(self.call("GET_HAIRDO_SHOP_DOOR_POS",
                                  self.enums["HAIRDO_SHOP_01_BH" if salon else "HAIRDO_SHOP_02_SC"], shop)),
            "camera": camera,
        }

    def camera(self, shop: int) -> dict:
        """One frame of their browse camera's set-up for this shop: where it looks, from where."""
        sdata = Struct(sShopInfo=Struct(eShop=shop, sCameras=Struct({0: Struct(camID=0), 1: Struct(camID=1)})),
                       eInShop=shop, eCurrentMenu=self.enums["HME_NGMP_MAIN"],
                       sBrowseInfo=Struct(iCurrentItem=0, eStage=0))
        cell = rscript.Cell({0: sdata}, 0)
        saved = self.script.natives["IS_CAM_ACTIVE"]
        self.script.natives["IS_CAM_ACTIVE"] = lambda s, v, c: False
        self.recorded = []
        try:
            self.script.invoke("UPDATE_HAIRDO_SHOP_BROWSE_CAM", [(sdata, cell), (False, None)])
        finally:
            self.script.natives["IS_CAM_ACTIVE"] = saved
        recorded, self.recorded = self.recorded, None
        s = cell.get()
        return {"lookAt": vec(s["vBrowseCamLookAtCoord"]), "heading": round(s["fBrowseCamHeading"], 3),
                "offset": vec(s["vBrowseCamOffset"]), "upper": round(s["fUpperCamLimit"], 3),
                "lower": round(s["fLowerCamLimit"], 3),
                "fov": [a[1] for k, a in recorded if k == "camFov"][:1]}

    def row(self, menu: int, option: int):
        out = self.ref()
        if not self.run("GET_NGMP_MENU_OPTION_DATA", Sym(BODIES[self.sex][0]), menu, option, out, 0):
            return None
        return out.get()

    def try_on(self, menu: int, option: int, data) -> list:
        """What their try-on does to the clone for this row, with our sentinel colours."""
        ramp = self.enums["RT_NONE"]
        sdata = Struct(eCurrentMenu=menu, iTint1=TINT1, iTint2=TINT2, fBlend=BLEND, eRampType=ramp,
                       eInShop=self.enums["HAIRDO_SHOP_02_SC"], fpSetPedCompItemCurrent=Sym("PD_SET_COMP"),
                       sShopInfo=Struct(eShop=self.enums["HAIRDO_SHOP_02_SC"]),
                       sBrowseInfo=Struct(iCurrentItem=option))
        cell = rscript.Cell({0: sdata}, 0)
        self.recorded = []
        self.script.invoke("TRY_ON_NGMP_MENU_OPTION", [(sdata, cell), (2, None), (menu, None), (option, None)])
        recorded, self.recorded = self.recorded, None
        return recorded

    def can_tint(self, menu: int, option: int) -> bool:
        sdata = Struct(eCurrentMenu=menu, sBrowseInfo=Struct(iCurrentItem=option))
        cell = rscript.Cell({0: sdata}, 0)
        return bool(self.script.invoke("CAN_EDIT_NGMP_TINTS_OF_CURRENT_ITEM",
                                       [(sdata, cell), (Sym(BODIES[self.sex][0]), None)]))

    def palette(self, menu: int) -> list:
        """The game colours their colour bar offers in this menu, in its order."""
        model = Sym(BODIES[self.sex][0])
        shop = self.enums["HAIRDO_SHOP_02_SC"]
        count = self.call("GET_NUMBER_OF_NGMP_TINT_OPTIONS", model, menu)
        return [t for t in range(count) if self.call("IS_TINT_AVAILABLE_FOR_NGMP_ITEM", menu, t, shop)]

    def overlay(self, value) -> dict:
        """The hair overlay their equip code puts on with this hair item, as collection/preset hashes."""
        model = Sym(BODIES[self.sex][0])
        enum = self.call("GET_HAIR_OVERLAY", model, value)
        if enum in (self.enums.get("INVALID_TATTOO"), None) or isinstance(enum, Sym):
            return None
        out = self.ref()
        self.run("GET_TATTOO_DATA", out, enum, self.enums[BODIES[self.sex][1]], PED)
        data = out.get()
        if not data.get("iCollection"):
            return {"tattoo": self.enum_name("TATTOO_MP_FM", enum), "coll": 0, "preset": 0}
        return {"tattoo": self.enum_name("TATTOO_MP_FM", enum), "coll": unsigned(data["iCollection"]),
                "preset": unsigned(data["iPreset"]), "label": str(data["sLabel"])}

    def body(self, sex: str) -> dict:
        self.sex = sex
        model = Sym(BODIES[sex][0])
        shop = self.enums["HAIRDO_SHOP_02_SC"]
        menus = {}
        for name in ROW_MENUS:
            menu = self.enums[name]
            if not self.call("IS_NGMP_MENU_AVAILABLE_FOR_PED_MODEL", model, menu, shop):
                continue
            rows = []
            for option in range(200):
                d = self.row(menu, option)
                if d is None:
                    break
                entry = {"option": option, "label": str(d["tlLabel"]), "cost": d["iCost"], "type": d["iType"],
                         "unique": unsigned(d["iUniqueHash"]), "tint": self.can_tint(menu, option)}
                if d["iType"] == 0:
                    entry["hair"] = self.hair_part(d["eHairItem"])
                else:
                    entry["slot"] = d["eHeadSlot"]
                    entry["index"] = d["iTexture"]
                    entry["blend"] = round(float(d["fBlend"]), 4)
                entry["tryOn"] = self.try_on(menu, option, d)
                rows.append(entry)
            menus[name] = {"menu": menu, "title": self.call("GET_LABEL_FOR_NGMP_MENU", menu, True),
                           "option": self.call("GET_LABEL_FOR_NGMP_MENU", menu, False), "rows": rows,
                           "palette": self.palette(menu)}
        overlays = {}
        rules = self.rules[sex]
        for item in rules.sex.slots["c2"]:
            value = rules.value_of.get(("c2", item.drawable, item.texture))
            if value is None:
                continue
            overlays[f"{item.drawable}:{item.texture}"] = self.overlay(value)
        return {"menus": menus, "overlays": overlays}


def write(path: Path, data) -> None:
    path.write_bytes(json.dumps(data, indent=1, sort_keys=True).encode("utf-8"))


def source_labels() -> set:
    """Every text label their barber files name: the shop's words (the game says which exist)."""
    labels = set()
    for rel in (CORE, PRIVATE):
        text = (rscript.SOURCE / rel).read_text(encoding="latin-1")
        labels |= set(re.findall(r'"([A-Z][A-Z0-9_]{2,22})"', text))
    return labels


def cmd_all() -> None:
    ask = Barber()
    outfit = ask.block(CORE, r"^\s*SWITCH iVariation\s*$")
    shops = [ask.shop(key, outfit) for key in SHOPS]
    bodies = {sex: ask.body(sex) for sex in BODIES}
    menus = {name: {"title": ask.call("GET_LABEL_FOR_NGMP_MENU", ask.enums[name], True),
                    "option": ask.call("GET_LABEL_FOR_NGMP_MENU", ask.enums[name], False)}
             for name in ["HME_NGMP_MAIN"] + MAIN_MENUS + MAKEUP_MENUS}
    result = {"shops": shops, "bodies": bodies, "menus": menus, "main": MAIN_MENUS, "makeup": MAKEUP_MENUS,
              "slots": {n: v for n, v in ask.enums.items() if n.startswith("HOS_") and isinstance(v, int)},
              "ramps": {n: v for n, v in ask.enums.items() if n.startswith("RT_") and isinstance(v, int)},
              "sentinels": {"tint1": TINT1, "tint2": TINT2, "blend": BLEND},
              "opacity": [ask.enums["fMIN_OPACITY_BLEND"], ask.enums["fMAX_OPACITY_BLEND"]]}
    write(HERE / "rs_barber.json", result)
    labels = source_labels() | {r["label"] for b in bodies.values() for m in b["menus"].values() for r in m["rows"]}
    labels |= {s["name"] for s in shops}
    labels |= {i.label for rules in ask.rules.values() for i in rules.sex.slots["c2"] if i.label}
    write(HERE / "rs_labels.json", sorted(labels))
    for sex, body in bodies.items():
        print(sex, {name: len(m["rows"]) for name, m in body["menus"].items()},
              "overlays:", sum(1 for o in body["overlays"].values() if o), "of", len(body["overlays"]))
    print("unknown natives:", dict(ask.script.unknown.most_common(25)))


def cmd_probe(name: str, *args) -> None:
    ask = Barber()
    values = [ask.enums.get(a, a) if not re.fullmatch(r"-?\d+", a) else int(a) for a in args]
    print(ask.call(name, *values))
    print("unknown natives:", dict(ask.script.unknown))


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else "all"
    if command == "probe":
        cmd_probe(*sys.argv[2:])
    else:
        {"all": cmd_all}[command]()
