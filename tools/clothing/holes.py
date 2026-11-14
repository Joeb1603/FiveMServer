"""Automatic see-through check: is any part of the body missing in an outfit?

    python tools/clothing/holes.py selftest m          the bare body against itself, and a known hole
    python tools/clothing/holes.py tops m              every sold top with its catalogue arms and under-layer
    python tools/clothing/holes.py arms m              which parts of the body each arms drawable covers
    python tools/clothing/holes.py gloves m            which bare arms each glove drawable is a version of
    python tools/clothing/holes.py blanks f            which base-game under-layers show nothing at all
    python tools/clothing/holes.py run m combos.json   [{"label": .., "parts": [["c", 11, 23, 0], ..], "region": "upper"}, ..]

Needs a connected client. Uses tools/fivem/snippets/clothing_grid.lua: eight local peds floating in
a frozen bind pose in front of a flat magenta wall, four outfits per photo (front row and back row).

Two tests per outfit, from one photo:
  * "gap": a first photo of bare bodies gives each ped's silhouette. Clothes only add to it, so a
    magenta pixel inside a (slightly shrunk) bare silhouette means you can see straight through the
    body there (a missing forearm or shoulder).
  * "hollow": every ped has a green core standing inside its torso, from the hips to the neck (flat,
    facing the camera, a few centimetres smaller than the body all round, and set at the depth of
    the middle of the body at each height). Skin or cloth in front of it hides it, so green in a
    photo means you are looking INTO the ped: a hollow chest or neck under an open jacket, where
    the arms drawable has no skin and nothing else is in the way. The score is the biggest green
    patch. (The core is worked out from the bare body once per sex and kept in core.json; every
    run checks that a bare body still hides it.)

The same photo comparison answers three more questions, used by fit.py and legfit.py:
  * does an under-layer fit under a jacket (Grid.fit): does it show through the jacket outside the
    jacket's opening, and does it leave skin bare below it;
  * which arms go with a jacket and under-layer: the first that pass the two tests above;
  * do shoes go with trousers (Grid.legs_fit): a see-through gap across the leg, boot showing
    through the trouser leg, or trouser leg showing through the boot.
None of this sees what only shows when the ped moves; audit.py's contact sheets are for a look by eye.

Flagged outfits are saved as crops (the outfit next to the full-torso photo) under tools/clothing/audit/holes/.
"""
import json
import sys
import time
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

import live

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "tools" / "clothing" / "audit" / "holes"
ARMS_FILE = ROOT / "tools" / "clothing" / "arms_zones.json"
GLOVES_FILE = ROOT / "tools" / "clothing" / "glove_arms.json"
CORE_FILE = ROOT / "tools" / "clothing" / "core.json"   # {sex: [[z0, z1, half0, half1, back], ...]} (metres)
COLS = 4
FULL_TORSO = ("c", 3, 15, 0)
# The bare body: no top, bare torso arms, underwear, bare feet.
NUDE = {
    "m": [("c", 11, 15, 0), ("c", 3, 15, 0), ("c", 8, 15, 0), ("c", 4, 21, 0), ("c", 6, 34, 0)],
    "f": [("c", 11, 15, 0), ("c", 3, 15, 0), ("c", 8, 14, 0), ("c", 4, 15, 0), ("c", 6, 35, 0)],
}
# Worn below the waist while tops are tested (and above it while legs and shoes are).
BELOW = {"m": [("c", 4, 1, 0), ("c", 6, 1, 0)], "f": [("c", 4, 0, 0), ("c", 6, 1, 0)]}
ABOVE = {"m": [("c", 11, 0, 0), ("c", 3, 0, 0), ("c", 8, 15, 0)], "f": [("c", 11, 0, 0), ("c", 3, 0, 0), ("c", 8, 14, 0)]}
# Vertical bands of a ped (fractions of its height, 0 = top of the head).
REGIONS = {"upper": (0.115, 0.60), "lower": (0.50, 1.0), "all": (0.0, 1.0), "legs": (0.50, 0.93)}
SHRINK = 3           # pixels taken off the bare silhouette's edge for the gap test
DIFF = 40            # colour difference that counts as "not the same pixel"
RIM = 4              # pixels along a ped's outline (next to the wall) that are never compared
MIN_BLOB = 12        # smaller connected areas are noise
GAP_LIMIT = 30       # see-through pixels (front or back) from which an outfit is flagged
HOLLOW_LIMIT = (60, 40)   # biggest hollow patch, front and back, from which an outfit is flagged
HOLLOW_BAND = (0.10, 0.52)    # rows of a ped's box where a hollow counts (chin to hips)
COLOUR_COVER = 0.85           # share of a garment two of its colours must differ over to tell it by colour swap
ENCLOSED = 0.97               # share of a patch's surroundings that must be jacket for it to count as poking through
CORE_MARGIN = 0.03            # metres the core stays inside the bare body's outline
CORE_LEVELS = [round(0.88 + 0.05 * i, 2) for i in range(15)]    # heights above the feet where its width is set
CORE_DEPTHS = [round(-0.10 + 0.02 * i, 2) for i in range(15)]   # depths tried (metres behind the ped's middle)
# Body zones in the bind pose, as (band top, band bottom, columns) in fractions of the ped's box.
# "arm" columns are the outer parts of the box, "torso" the middle.
ZONES = {
    "neck": (0.115, 0.165, "torso"), "chest": (0.165, 0.30, "torso"), "belly": (0.30, 0.44, "torso"),
    "shoulder": (0.15, 0.22, "arm"), "upper_arm": (0.22, 0.32, "arm"), "forearm": (0.34, 0.46, "arm"),
    "hand": (0.49, 0.56, "arm"),
}


def magenta(pixels: np.ndarray) -> np.ndarray:
    # Strict, so pink and purple clothes don't count as the wall.
    return (pixels[:, :, 0] > 225) & (pixels[:, :, 1] < 45) & (pixels[:, :, 2] > 225)


def green(pixels: np.ndarray) -> np.ndarray:
    """The core inside a ped showing through."""
    return (pixels[:, :, 1] > 200) & (pixels[:, :, 0] < 90) & (pixels[:, :, 2] < 90)


def changed(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    """Pixels that differ between two crops of photos of the same peds. The few pixels along a
    ped's outline don't count: the wall doesn't quite meet the ped there, a sliver of sky shows
    through, and its colour drifts from one photo to the next."""
    differs = np.abs(a.astype(np.int16) - b.astype(np.int16)).max(axis=2) > DIFF
    rim = ndimage.binary_dilation(magenta(a), iterations=RIM) & ndimage.binary_dilation(magenta(b), iterations=RIM)
    return differs & ~rim


def biggest(mask: np.ndarray) -> int:
    """Pixels in the mask's largest connected area."""
    labels, count = ndimage.label(mask)
    return int(ndimage.sum(mask, labels, range(1, count + 1)).max()) if count else 0


def blobs(mask: np.ndarray) -> np.ndarray:
    """The mask without specks: opened, then only connected areas of MIN_BLOB pixels or more."""
    mask = ndimage.binary_opening(mask, structure=np.ones((2, 2)))
    labels, count = ndimage.label(mask)
    if not count:
        return mask
    sizes = ndimage.sum(mask, labels, range(1, count + 1))
    keep = np.zeros(count + 1, dtype=bool)
    keep[1:] = sizes >= MIN_BLOB
    return keep[labels]


class Grid:
    def __init__(self, sex: str):
        self.sex = sex
        self.code = live.snippet("clothing_grid.lua")
        self.photos = 0
        live.keep_fed()
        live.lua(f"GRID_CMD='setup' GRID_SEX='{sex}' " + self.code, timeout=40)
        time.sleep(2.0)   # let the new peds settle
        self.cells = None
        self.reference()
        self.core_setup()

    def close(self) -> None:
        live.lua("GRID_CMD='teardown' " + self.code, timeout=40)

    def photo(self, outfits: list) -> np.ndarray:
        table = "{" + ",".join(live.lua_parts(parts) for parts in outfits) + "}"
        self.photos += 1
        if self.photos % 150 == 0:
            live.keep_fed()     # a starving player dies and respawns in the middle of a run
        for _ in range(5):
            live.lua(f"GRID_CMD='dress' GRID_OUTFITS={table} " + self.code, timeout=40)
            pixels = np.asarray(live.photo()).astype(np.int16)
            if magenta(pixels).mean() > 0.5:
                return pixels
            time.sleep(1.5)     # a dark or fading frame: the wall isn't showing, so nothing can be measured
        raise live.LiveError("the magenta wall isn't visible (screen faded or dark?)")

    def reference(self) -> None:
        """Photograph bare bodies and keep each ped's silhouette and bounding box."""
        self.photo([NUDE[self.sex]] * COLS)
        time.sleep(0.5)
        body = ~magenta(self.photo([NUDE[self.sex]] * COLS))
        labels, _ = ndimage.label(body)
        found = []
        for index, box in enumerate(ndimage.find_objects(labels), start=1):
            if int((labels[box] == index).sum()) > 4000:
                found.append((box, index))
        if len(found) != COLS * 2:
            raise SystemExit(f"expected {COLS * 2} bare bodies in the reference photo, found {len(found)}")
        found.sort(key=lambda b: b[0][0].start)                       # top row (front view) first
        rows = [sorted(found[:COLS], key=lambda b: b[0][1].start), sorted(found[COLS:], key=lambda b: b[0][1].start)]
        self.cells = [[(box, labels[box] == index) for box, index in row] for row in rows]   # [row][col]
        # The bare torso over the clothes worn below the waist in top tests: what a jacket is compared with.
        bare_top = [p for p in NUDE[self.sex] if p[1] not in (4, 6)] + BELOW[self.sex]
        self.no_jacket = self.photo([bare_top] * COLS)

    # ---- the green core --------------------------------------------------------------------------------

    def core_send(self, slabs: list) -> None:
        table = "{" + ",".join("{" + ",".join(f"{v:.3f}" for v in slab) + "}" for slab in slabs) + "}"
        live.lua(f"GRID_CMD='core' GRID_CORE={table} " + self.code)

    def core_hidden(self, slabs: list) -> bool:
        """Does a bare body hide this core completely, front and back?"""
        self.core_send(slabs)
        return int(green(self.photo([NUDE[self.sex]] * COLS)).sum()) < 8

    def core_setup(self) -> None:
        """Give the peds their green core: the saved one if a bare body still hides it, else a new one."""
        saved = json.loads(CORE_FILE.read_text(encoding="utf-8")) if CORE_FILE.exists() else {}
        if saved.get(self.sex) and self.core_hidden(saved[self.sex]):
            return
        slabs = self.core_measure()
        if not slabs or not self.core_hidden(slabs):
            raise SystemExit("couldn't fit a core inside the bare body (it shows through): see Grid.core_measure")
        saved[self.sex] = slabs
        CORE_FILE.write_text(json.dumps(saved, indent=1, sort_keys=True), encoding="utf-8")

    def core_measure(self) -> list:
        """Work the core out from the bare body: [[z0, z1, half0, half1, back], ...], one slab per 5 cm
        of height. Its half-width at each height is the body's (the run of body through the ped's
        middle, so not the arms) less a margin. Its depth is found by trying: the core is moved from
        well in front of the body's middle to well behind it, and each slab takes the middle of the
        range in which neither the front view nor the back view shows it."""
        where = live.lua("""
            local function px(x, y, z) local _, sx, sy = GetScreenCoordFromWorldCoord(x, y, z) return sx * 1920, sy * 1080 end
            local front, back = GRID.info[4 + 2], GRID.info[2]
            local cx, feet = px(front.x, front.y, front.z)
            local _, up = px(front.x, front.y, front.z + 1.0)
            local side = px(front.x + front.fy, front.y - front.fx, front.z)
            local _, backFeet = px(back.x, back.y, back.z)
            return { cx, feet, feet - up, math.abs(side - cx), backFeet }
        """)
        cx, feet, up, across, back_feet = (float(where[k]) for k in ("1", "2", "3", "4", "5"))
        body = ~magenta(self.photo([NUDE[self.sex]] * COLS))

        def half_width(z: float) -> float:
            least = None
            for row in range(int(feet - (z + 0.025) * up), int(feet - (z - 0.025) * up) + 1):
                line, centre = body[row], int(round(cx))
                if not line[centre]:
                    return 0.0
                left = right = centre
                while left > 0 and line[left - 1]:
                    left -= 1
                while right < line.size - 1 and line[right + 1]:
                    right += 1
                half = min(cx - left, right - cx) / across
                least = half if least is None else min(least, half)
            return least or 0.0

        widths = [round(max(0.0, min(0.21, half_width(z)) - CORE_MARGIN), 3) for z in CORE_LEVELS]
        slabs = [[z0, z1, w0, w1] for z0, z1, w0, w1 in zip(CORE_LEVELS, CORE_LEVELS[1:], widths, widths[1:])
                 if w0 > 0.012 and w1 > 0.012]
        shown = {"front": [], "back": []}    # per depth tried: green pixels per slab
        for depth in CORE_DEPTHS:
            self.core_send([slab + [depth] for slab in slabs])
            core = green(self.photo([NUDE[self.sex]] * COLS))
            for view, base in (("front", feet), ("back", back_feet)):
                shown[view].append([int(core[int(base - z1 * up):int(base - z0 * up) + 1].sum()) for z0, z1, _, _ in slabs])
        result = []
        for index, slab in enumerate(slabs):
            # In front of the body's middle the front view shows the core, behind it the back view does.
            clear = [d for d, f, b in zip(CORE_DEPTHS, shown["front"], shown["back"]) if f[index] <= 1 and b[index] <= 1]
            if clear:
                result.append(slab + [round((clear[0] + clear[-1]) / 2, 3)])
        return result

    def wide(self, row: int, col: int) -> tuple:
        """A ped's box, widened: clothes stick out beyond the bare body."""
        ys, xs = self.cells[row][col][0]
        return (slice(max(0, ys.start - 12), ys.stop + 12), slice(max(0, xs.start - 40), xs.stop + 40))

    def scores(self, shot: np.ndarray, col: int, region: str = "upper") -> tuple:
        """(gap [front, back], hollow [front, back]) of one column of a photo: see-through pixels
        inside the bare body's outline, and the biggest patch of the green core showing."""
        gap, hollow = [], []
        for row in range(2):
            box, body = self.cells[row][col]
            band = self.band(body, region)
            gap.append(int(blobs(ndimage.binary_erosion(body, iterations=SHRINK) & band & magenta(shot[box])).sum()))
            wide = self.wide(row, col)
            core = green(shot[wide])
            height = core.shape[0]
            core[:int(HOLLOW_BAND[0] * height)] = False
            core[int(HOLLOW_BAND[1] * height):] = False
            hollow.append(biggest(blobs(core)))
        return gap, hollow

    @staticmethod
    def passes(gap: list, hollow: list) -> bool:
        return max(gap) < GAP_LIMIT and hollow[0] < HOLLOW_LIMIT[0] and hollow[1] < HOLLOW_LIMIT[1]

    def fit(self, jacket: tuple, unders: list, arms_lists: list, none_under: int, arms_min: int, save: str = None,
            limits: tuple = None) -> list:
        """How under-layers sit under a jacket. `jacket` = (c11 drawable, texture); `unders` = [(c8
        drawable, texture), ...]; `arms_lists` = for each under-layer, the arms to try in order.
        Per under-layer: {clip: [front, back], bare, visible, arms: {drawable: {gap, hollow, ok}}, pick}.
          clip    biggest patch of the under-layer showing through the jacket itself (outside its opening)
          bare    biggest patch of skin left showing below the under-layer (a shirt too short for the opening)
          visible how much of the under-layer shows at all, from the front
          pick    the first arms that left no gap and no hollow, or None
        `limits` = (clip, bare, hidden): arms aren't tried for an under-layer that clips or leaves
        skin bare beyond these, or of which fewer pixels than `hidden` show."""
        base = [("c", 11, *jacket)] + BELOW[self.sex]
        full_none = self.photo([base + [("c", 8, none_under, 0), FULL_TORSO]] * COLS)
        min_none = self.photo([base + [("c", 8, none_under, 0), ("c", 3, arms_min, 0)]] * COLS)
        results = []
        for start in range(0, len(unders), COLS):
            chunk = unders[start:start + COLS]
            lists = [list(a) for a in arms_lists[start:start + COLS]]
            with_under = self.photo([base + [("c", 8, *u), FULL_TORSO] for u in chunk])
            found = []
            for col, under in enumerate(chunk):
                clip, bare, visible = [], 0, 0
                for row in range(2):
                    box = self.wide(row, col)
                    differ = lambda a, b: changed(a[box], b[box])
                    jacket_px = differ(full_none, self.no_jacket)
                    opening = blobs(differ(full_none, min_none))
                    under_px = blobs(differ(with_under, full_none))
                    clipped = blobs(under_px & jacket_px & ~ndimage.binary_dilation(opening, iterations=6))
                    clip.append(biggest(clipped))
                    if row == 0:
                        visible = int(under_px.sum())
                        # Skin still showing in the opening, in the middle of the body, that doesn't
                        # reach up to the top of the opening: bare belly below a shirt that is too short.
                        height, width = opening.shape
                        middle = np.zeros_like(opening)
                        middle[:, int(0.36 * width):int(0.64 * width)] = True
                        left = blobs(opening & middle & ~ndimage.binary_dilation(under_px, iterations=2))
                        rows_open = np.where((opening & middle).any(axis=1))[0]
                        if under[0] != none_under and rows_open.size and visible:
                            limit = rows_open[0] + 0.3 * (rows_open[-1] - rows_open[0])
                            labels, count = ndimage.label(left)
                            for index, where in enumerate(ndimage.find_objects(labels), start=1):
                                if where[0].start > limit:
                                    bare = max(bare, int((labels[where] == index).sum()))
                        if save:
                            crop = with_under[box].astype(np.uint8).copy()
                            crop[clipped] = (0, 255, 0)
                            Image.fromarray(crop).save(OUT / f"{save}_j{jacket[0]}_u{under[0]}.jpg", quality=88)
                found.append({"clip": clip, "bare": bare, "visible": visible, "arms": {}, "pick": None})
                if limits and under[0] != none_under and (
                        max(clip) >= limits[0] or bare >= limits[1] or visible < limits[2]):
                    lists[col] = []
            # Arms: try each under-layer's list in order until one leaves no gap and no hollow.
            while any(lists[col] and found[col]["pick"] is None for col in range(len(chunk))):
                trying = [lists[col].pop(0) if lists[col] and found[col]["pick"] is None else None for col in range(len(chunk))]
                shot = self.photo([base + [("c", 8, *u), ("c", 3, a if a is not None else 15, 0)] for u, a in zip(chunk, trying)])
                for col, arms in enumerate(trying):
                    if arms is None:
                        continue
                    gap, hollow = self.scores(shot, col)
                    ok = self.passes(gap, hollow)
                    found[col]["arms"][arms] = {"gap": gap, "hollow": hollow, "ok": ok}
                    if ok:
                        found[col]["pick"] = arms
            results.extend(found)
        return results

    def colours(self, slot: int, drawables: dict) -> dict:
        """The two colours of each garment that differ most: {drawable: (texture, texture)} for
        `drawables` = {drawable: [textures to look at]}, worn alone on the bare body. Garments whose
        colours all look alike (or that have one) are left out."""
        bare = [p for p in NUDE[self.sex] if p[1] != slot]
        nude = self.photo([NUDE[self.sex]] * COLS)
        cells = [(d, t) for d, textures in sorted(drawables.items()) for t in textures]
        seen = {}
        for start in range(0, len(cells), COLS):
            chunk = cells[start:start + COLS]
            shot = self.photo([bare + [("c", slot, d, t)] for d, t in chunk])
            for col, (d, t) in enumerate(chunk):
                box = self.wide(0, col)
                cloth = blobs(changed(shot[box], nude[box]))
                if cloth.sum() > 100:
                    px = shot[box][cloth]
                    seen.setdefault(d, []).append((t, px.mean(axis=0), float(px.std(axis=0).mean())))
        chosen = {}
        for d, found in seen.items():
            # Far apart, and plain rather than patterned where there is a choice (a pattern only
            # changes colour in places, so less of the garment can be told by the swap).
            pairs = [(float(np.linalg.norm(a - b)) - 1.5 * (sa + sb), float(np.linalg.norm(a - b)), ta, tb)
                     for i, (ta, a, sa) in enumerate(found) for tb, b, sb in found[i + 1:]]
            _, apart, first, second = max(pairs, default=(0.0, 0.0, 0, 0))
            if apart >= 40:
                chosen[d] = (first, second)
        return chosen

    def pokes(self, jacket: tuple, unders: list, none_under: int, arms_min: int, save: str = None) -> list:
        """An under-layer coming through the jacket worn over it. `jacket` = (c11 drawable, texture);
        `unders` = [((c8 drawable, texture), the same under-layer in a very different colour, arms
        drawable), ...]. Per under-layer {poke: [front, back], cover: [front, back]}:
          cover  biggest patch of under-layer lying on what is jacket cloth when the jacket is worn
                 over nothing, away from the jacket's opening: a thick sweater swallowing the lapels
          poke   biggest such patch that also has jacket all round it (ENCLOSED of the ring around
                 it): a bit of shirt sticking out through the cloth. Smaller ones matter than for cover.
        Whatever shows in the jacket's opening is fine by definition (a striped or printed shirt
        only changes colour in places, which would otherwise look like islands), and so are cuffs
        and collars: the forearms, the hands and the neck aren't looked at. The under-layer is whatever changes colour between
        two photos that differ only in its colour, so a dark shirt through a dark jacket is seen
        too (fit() goes by colour against the jacket). An under-layer with one colour only (its
        second colour given as None) is told by what differs from the jacket worn over nothing
        instead: that misses a shirt the colour of its jacket, and nothing else."""
        base = [("c", 11, *jacket)] + BELOW[self.sex]
        full_none = self.photo([base + [("c", 8, none_under, 0), FULL_TORSO]] * COLS)
        min_none = self.photo([base + [("c", 8, none_under, 0), ("c", 3, arms_min, 0)]] * COLS)
        results = []
        for start in range(0, len(unders), COLS):
            chunk = unders[start:start + COLS]
            shots = [self.photo([base + [("c", 8, *(u[k] or u[0])), ("c", 3, u[2], 0)] for u in chunk]) for k in (0, 1)] \
                if any(u[1] for u in chunk) else [self.photo([base + [("c", 8, *u[0]), ("c", 3, u[2], 0)] for u in chunk])] * 2
            for col, under in enumerate(chunk):
                poke, cover = [], []
                for row in range(2):
                    box = self.wide(row, col)
                    a, b = shots[0][box], shots[1][box]
                    inner = ~ndimage.binary_dilation(magenta(a), iterations=RIM + 2)
                    if under[1]:
                        apart = np.abs(a - b).max(axis=2)
                        apart = apart[apart > 12]
                        if apart.size < 40:
                            poke.append(0)      # none of it shows from this side
                            cover.append(0)
                            continue
                        least = int(min(DIFF, max(16, 0.35 * float(np.median(apart)))))
                        cloth = self.cloth(a, b, least) & inner
                    else:
                        cloth = blobs(changed(a, full_none[box])) & inner
                    opening = blobs(changed(full_none[box], min_none[box]))
                    # Torso and upper arms only: a shirt's cuffs are meant to show past the sleeves.
                    ys, xs = self.cells[row][col][0]
                    middle, reach = (xs.start + xs.stop) // 2 - box[1].start, int(0.34 * (xs.stop - xs.start))
                    zone = np.zeros_like(cloth)
                    zone[:, max(0, middle - reach):middle + reach] = True
                    # ...and not the collar: a shirt collar standing over a jacket's collar is how it is worn.
                    zone[:max(0, ys.start + int(0.20 * (ys.stop - ys.start)) - box[0].start), :] = False
                    outside = changed(full_none[box], self.no_jacket[box]) & ~ndimage.binary_dilation(opening, iterations=5) & zone
                    over = blobs(cloth & outside)
                    cover.append(biggest(over))
                    around = changed(a, self.no_jacket[box]) & ~cloth      # jacket, as worn here
                    labels, _ = ndimage.label(cloth)
                    worst, marked = 0, np.zeros_like(cloth)
                    for index, where in enumerate(ndimage.find_objects(labels), start=1):
                        grown = tuple(slice(max(0, s.start - 6), s.stop + 6) for s in where)
                        patch = labels[grown] == index
                        ring = ndimage.binary_dilation(patch, iterations=5) & ~ndimage.binary_dilation(patch, iterations=2)                             & ~cloth[grown]
                        if ring.sum() and (ring & around[grown]).sum() >= ENCLOSED * ring.sum() \
                                and 2 * (patch & outside[grown]).sum() >= patch.sum():
                            worst = max(worst, int(patch.sum()))
                            marked[grown] |= patch
                    poke.append(worst)
                    if save and (worst or cover[-1]):
                        crop = a.astype(np.uint8).copy()
                        crop[over] = (255, 255, 0)      # on the jacket's cloth
                        crop[marked] = (0, 255, 0)      # surrounded by jacket
                        OUT.mkdir(parents=True, exist_ok=True)
                        Image.fromarray(np.concatenate([a.astype(np.uint8), crop], axis=1)).save(
                            OUT / f"{save}_j{jacket[0]}_u{under[0][0]}_{'front' if row == 0 else 'back'}.jpg", quality=88)
                results.append({"poke": poke, "cover": cover})
        return results

    def band(self, mask: np.ndarray, region: str) -> np.ndarray:
        lo, hi = REGIONS[region]
        band = np.zeros_like(mask)
        band[int(lo * mask.shape[0]):int(hi * mask.shape[0]), :] = True
        return band

    def check(self, outfits: list, regions: list, hollow: bool = True) -> list:
        """Per outfit: {gap: [front, back] pixels, hollow: [front, back] biggest patch, flagged, image}."""
        shot = self.photo(outfits)
        results = []
        for col in range(len(outfits)):
            gap, hollow_px = self.scores(shot, col, regions[col])
            if not hollow:
                hollow_px = [0, 0]
            crops = [shot[self.wide(row, col)].astype(np.uint8) for row in range(2)]   # front, back
            flagged = not self.passes(gap, hollow_px)
            picture = None
            if flagged:
                height = max(c.shape[0] for c in crops)
                canvas = np.zeros((height, sum(c.shape[1] for c in crops) + 6, 3), dtype=np.uint8)
                x = 0
                for c in crops:
                    canvas[:c.shape[0], x:x + c.shape[1]] = c
                    x += c.shape[1] + 6
                picture = Image.fromarray(canvas)
            results.append({"gap": gap, "hollow": hollow_px, "flagged": flagged, "image": picture})
        return results

    def coverage(self, outfits: list) -> list:
        """Per outfit: {zone: fraction of the bare body's pixels that are there} (front view)."""
        shot = self.photo(outfits)
        results = []
        for col in range(len(outfits)):
            box, body = self.cells[0][col]
            present = ~magenta(shot[box]) & ~green(shot[box]) & body
            height, width = body.shape
            columns = np.zeros_like(body)
            columns[:, int(0.36 * width):int(0.64 * width)] = True
            zones = {}
            for zone, (lo, hi, where) in ZONES.items():
                area = body.copy()
                area[:int(lo * height), :] = False
                area[int(hi * height):, :] = False
                area &= columns if where == "torso" else ~columns
                total = int(area.sum())
                zones[zone] = round(float((present & area).sum()) / total, 2) if total else 0.0
            results.append(zones)
        return results

    # ---- trousers against shoes ---------------------------------------------------------------------

    def lower(self, row: int, col: int) -> tuple:
        """The legs-and-feet part of a ped's box (a little past the soles: heels make a ped taller)."""
        ys, xs = self.cells[row][col][0]
        height = ys.stop - ys.start
        return (slice(ys.start + int(0.47 * height), ys.stop + 16), slice(max(0, xs.start - 10), xs.stop + 10))

    def legs_reference(self) -> None:
        """Bare legs and feet under the test top: what trousers and shoes are compared with."""
        bare = [p for p in NUDE[self.sex] if p[1] in (4, 6)]
        self.bare_feet = next(p for p in bare if p[1] == 6)
        self.bare_legs = self.photo([ABOVE[self.sex] + bare] * COLS)
        # Each ped's bare legs as a mask of its lower box (without the hands), a little shrunk.
        self.leg_body = {}
        for row in range(2):
            for col in range(COLS):
                labels, count = ndimage.label(~magenta(self.bare_legs[self.lower(row, col)]))
                sizes = ndimage.sum(labels > 0, labels, range(1, count + 1)) if count else []
                legs = labels == (int(np.argmax(sizes)) + 1) if count else labels > 0
                self.leg_body[(row, col)] = ndimage.binary_erosion(legs, iterations=SHRINK)

    def sole(self, row: int, col: int) -> tuple:
        """(ped height in pixels, row of the bare sole in the ped's lower box)."""
        ys = self.cells[row][col][0][0]
        height = ys.stop - ys.start
        return height, height - int(0.47 * height)

    @staticmethod
    def lift(crop: np.ndarray, reference: np.ndarray, height: int) -> int:
        """How many pixels higher the ped stands in `crop` than in `reference` (two crops of its
        lower box). A thicker sole lifts the whole ped a pixel or two, a high heel a dozen. Found
        from the hips and hands, which are the same in both photos."""
        solid, before = ~magenta(crop), ~magenta(reference)
        band = int(0.22 * height)
        best, lowest = 0, None
        for shift in range(0, 36):
            score = int((solid[:band] ^ before[shift:shift + band]).sum())
            if lowest is None or score < lowest:
                best, lowest = shift, score
        return best

    @staticmethod
    def lifted(crop: np.ndarray, shift: int) -> np.ndarray:
        """A reference crop moved up by `shift` rows, with wall where it ran out."""
        if not shift:
            return crop
        moved = np.empty_like(crop)
        moved[:-shift] = crop[shift:]
        moved[-shift:] = (255, 0, 255)
        return moved

    def shoe_part(self, mask: np.ndarray, row: int, col: int, shift: int = 0) -> np.ndarray:
        """Of what differs in a ped's lower box when it puts shoes on, the part that is the shoes:
        the patches that reach down to the sole, or sit wholly at the ankle (a strap). Anything
        further up is noise."""
        height, sole = self.sole(row, col)
        sole -= shift
        labels, count = ndimage.label(mask)
        keep = np.zeros(count + 1, dtype=bool)
        for index, where in enumerate(ndimage.find_objects(labels), start=1):
            keep[index] = where[0].stop >= sole - 0.03 * height or where[0].start >= sole - 0.13 * height
        return keep[labels]

    def shoe_heights(self, shoes: list) -> list:
        """Per shoe (height, size): how far up the leg it reaches, as a fraction of the ped's height
        (0.05 = ankle), and how many pixels of it show from the front."""
        bare = [p for p in NUDE[self.sex] if p[1] == 4]
        heights = []
        for start in range(0, len(shoes), COLS):
            chunk = shoes[start:start + COLS]
            shot = self.photo([ABOVE[self.sex] + bare + [("c", 6, *s)] for s in chunk])
            for col in range(len(chunk)):
                box = self.lower(0, col)
                height, sole = self.sole(0, col)
                shift = self.lift(shot[box], self.bare_legs[box], height)
                seen = self.shoe_part(blobs(changed(shot[box], self.lifted(self.bare_legs[box], shift))), 0, col, shift)
                rows = np.where(seen.any(axis=1))[0]
                heights.append((round(float(sole - shift - rows[0]) / height, 3) if rows.size else 0.0, int(seen.sum())))
        return heights

    @staticmethod
    def raised(mask: np.ndarray, shift: int) -> np.ndarray:
        """A mask of a reference crop moved up by `shift` rows."""
        if not shift:
            return mask
        moved = np.zeros_like(mask)
        moved[:-shift] = mask[shift:]
        return moved

    @staticmethod
    def cloth(a: np.ndarray, b: np.ndarray, least: int) -> np.ndarray:
        """The cloth showing in two photos that differ only in one garment's colour: whatever changed
        colour is that garment, whatever didn't is something else (shoe, skin, wall)."""
        differs = np.abs(a.astype(np.int16) - b.astype(np.int16)).max(axis=2) > least
        return blobs(ndimage.binary_closing(differs, structure=np.ones((3, 3)))) & ~magenta(a)

    @staticmethod
    def between(inner: np.ndarray, outer: np.ndarray) -> np.ndarray:
        """The part of `inner` that has `outer` both above and below it in its column. Only the
        solid part of `outer` counts: a line of hem showing under a shoe, or a speck of boot
        through a trouser leg, doesn't put what is next to it "between"."""
        outer = ndimage.binary_erosion(outer, iterations=2)
        return inner & np.maximum.accumulate(outer, axis=0) & np.maximum.accumulate(outer[::-1], axis=0)[::-1]

    def legs_fit(self, legs: tuple, shoes: list, save: str = None, second: tuple = None, heights: list = None) -> list:
        """How shoes [(c6 drawable, texture), ...] go with one pair of trousers (c4 drawable, texture).
        Per shoe: {gap: [front, back], clip: [front, back], poke: [front, back]}.
          gap   see-through pixels: wall showing where the bare leg is, from the crotch down to the
                ankle (a hem that stops short of the shoe, a boot shaft with no leg in it)
          clip  biggest patch of something that isn't trouser showing with trouser both above and
                below it, at the height of the shoe: a boot poking through a trouser leg. A boot
                worn over trousers, or under them, has no such patch.
          poke  the other way round: biggest patch of trouser showing with shoe both above and below
                it: a wide leg poking through a boot. Trousers hanging over a boot have no boot above.
        What is trouser is found by photographing every pair twice, in two colours of the trousers
        (`second`: the same trousers in a very different colour): only the trousers change. Telling
        boot from cloth by its colour doesn't work (a brown boot under dark jeans, a tan one next
        to skin). Holes the trousers have anyway (rips at the knee, a chain) are found the same way
        without shoes and don't count. Without a second colour only `gap` is measured, and the entry
        says "weak".
        `heights`: how far up the leg each shoe reaches (fraction of the ped's height, shoe_heights).
        Shoes lift the ped by their sole or heel, so the photos without shoes are moved up to match
        before anything is compared. `save`: file name stem for marked-up crops (audit/holes)."""
        top = ABOVE[self.sex]
        plain = self.photo([top + [("c", 4, *legs), self.bare_feet]] * COLS)
        least, rips = DIFF, {}
        if second:
            plain_b = self.photo([top + [("c", 4, *second), self.bare_feet]] * COLS)
            # How far apart the two colours are sets what counts as "changed colour".
            box = self.lower(0, 0)
            apart = np.abs(plain[box] - plain_b[box]).max(axis=2)
            apart = apart[apart > 12]
            least = int(min(DIFF, max(16, 0.35 * float(np.median(apart))))) if apart.size else DIFF
            covered = []
            for row in range(2):
                for col in range(COLS):
                    box = self.lower(row, col)
                    inner = ~ndimage.binary_dilation(magenta(plain[box]), iterations=RIM + 2)
                    cloth = self.cloth(plain[box], plain_b[box], least) & inner
                    rips[(row, col)] = ndimage.binary_dilation(self.between(inner & ~cloth, cloth), iterations=3)
                    # Roughly where the trousers are (by their colour against bare legs): the two
                    # colours have to differ over nearly all of it, or the test can't see the cloth.
                    worn = blobs(changed(plain[box], self.bare_legs[box]) | changed(plain_b[box], self.bare_legs[box])) & inner
                    covered.append(float(cloth[worn].mean()) if worn.any() else 0.0)
            if min(covered) < COLOUR_COVER:
                second = None
        results = []
        for start in range(0, len(shoes), COLS):
            chunk = shoes[start:start + COLS]
            shot = self.photo([top + [("c", 4, *legs), ("c", 6, *s)] for s in chunk])
            shot_b = self.photo([top + [("c", 4, *second), ("c", 6, *s)] for s in chunk]) if second else None
            for col in range(len(chunk)):
                gap, clip, poke = [], [], []
                reach = heights[start + col] if heights else 0.45
                for row in range(2):
                    box = self.lower(row, col)
                    height, sole = self.sole(row, col)
                    cell = shot[box]
                    solid = ~magenta(cell)
                    shift = self.lift(cell, plain[box], height)
                    # See-through: wall inside the bare leg, down to the ankle (the foot itself is
                    # shaped by the shoe: a heel tips it).
                    body = self.raised(self.leg_body[(row, col)], shift).copy()
                    body[max(0, int(sole - shift - 0.035 * height)):, :] = False
                    holes_px = blobs(body & ~solid)
                    gap.append(int(holes_px.sum()))
                    clipped = poked = trousers = shoe = np.zeros_like(solid)
                    if second:
                        # (not the few pixels along the outline: the wall doesn't quite meet the ped there)
                        inner = ~ndimage.binary_dilation(~solid, iterations=RIM + 2)
                        trousers = self.cloth(cell, shot_b[box], least) & inner
                        # Where the shoe can be: from a little above its top down to the sole.
                        zone = np.zeros_like(solid)
                        zone[max(0, int(sole - shift - (reach + 0.04) * height)):, :] = True
                        shoe = inner & ~trousers & zone & ~self.raised(rips[(row, col)], shift)
                        clipped = blobs(self.between(shoe, trousers))
                        poked = blobs(self.between(trousers & zone, shoe))
                    clip.append(biggest(clipped))
                    poke.append(biggest(poked))
                    if save:
                        crop = cell.astype(np.uint8).copy()
                        crop[holes_px] = (0, 255, 0)      # see-through
                        crop[clipped] = (255, 255, 0)     # shoe through trousers
                        crop[poked] = (0, 255, 255)       # trousers through shoe
                        masks = np.zeros_like(crop)       # what the test took for what
                        masks[trousers] = (0, 0, 255)     # blue: trouser cloth
                        masks[shoe] = (255, 0, 0)         # red: shoe (or skin) at the shoe's height
                        OUT.mkdir(parents=True, exist_ok=True)
                        Image.fromarray(np.concatenate([cell.astype(np.uint8), crop, masks], axis=1)).save(
                            OUT / f"{save}_l{legs[0]}_s{chunk[col][0]}_{'front' if row == 0 else 'back'}.png")
                entry = {"gap": gap, "clip": clip, "poke": poke}
                if not second:
                    entry["weak"] = 1
                results.append(entry)
        return results


def run(sex: str, combos: list, name: str, grid: Grid = None, confirm: bool = True, hollow: bool = True) -> list:
    """Check [{label, parts, region}] combos; fills in gap/hollow/flagged. Flagged ones are photographed
    again before they count (a part that hadn't streamed in yet looks like a hole)."""
    own = grid is None
    grid = grid or Grid(sex)
    OUT.mkdir(parents=True, exist_ok=True)
    try:
        def batch(items):
            for start in range(0, len(items), COLS):
                chunk = items[start:start + COLS]
                outfits = [[tuple(p) for p in c["parts"]] for c in chunk]
                found = grid.check(outfits, [c.get("region", "upper") for c in chunk], hollow)
                for combo, result in zip(chunk, found):
                    combo.update(gap=result["gap"], hollow=result["hollow"], flagged=result["flagged"])
                    combo["_image"] = result["image"]
                print(f"  {min(start + COLS, len(items))}/{len(items)}", end="\r", flush=True)

        batch(combos)
        flagged = [c for c in combos if c["flagged"]]
        if confirm and flagged:
            time.sleep(1.0)
            batch(flagged)
        for combo in combos:
            picture = combo.pop("_image", None)
            if combo["flagged"] and picture is not None:
                safe = "".join(ch if ch.isalnum() or ch in "-_." else "_" for ch in combo["label"])[:80]
                picture.save(OUT / f"{name}_{safe}.jpg", quality=90)
    finally:
        if own:
            grid.close()
    return combos


def catalogue_tops(sex: str) -> list:
    """One combo per sold top garment (its first colour), from the shop catalogue, over the test
    trousers, or, for a top the rules don't allow with those (a blouse cut for high-waisted
    trousers is hollow at the waist over anything else), the first sold trousers they do allow."""
    from build_catalog import DATA_DIR
    rows = [line.split("\t") for line in (DATA_DIR / f"catalog_{sex}.tsv").read_text(encoding="utf-8").splitlines()
            if not line.startswith("#")]
    refused = {}
    for line in (DATA_DIR / f"rules_{sex}.tsv").read_text(encoding="utf-8").splitlines():
        f = line.split("\t")
        if f[0] == "nolegs":
            refused[int(f[1])] = {int(x) for x in f[2:]}
    legs = {}
    for f in rows:
        if f[1] == "c" and f[2] == "4":
            legs.setdefault(int(f[3]), int(f[4]))
    usual = next(part for part in BELOW[sex] if part[1] == 4)
    seen, combos = set(), []
    for f in rows:
        if f[1] != "c" or f[2] != "11" or int(f[3]) in seen or not f[12]:
            continue
        seen.add(int(f[3]))
        pair = lambda text: tuple(int(x) for x in text.split(":"))
        parts = [("c", 11, int(f[3]), int(f[4])), ("c", 3, *pair(f[12]))]
        if f[14]:
            parts.append(("c", 8, *pair(f[14])))
        below = list(BELOW[sex])
        if usual[2] in refused.get(int(f[3]), ()):
            allowed = next((d for d in sorted(legs) if d not in refused[int(f[3])]), None)
            if allowed is not None:
                below = [("c", 4, allowed, legs[allowed]) if part[1] == 4 else part for part in below]
        combos.append({"label": f"top{f[3]}_{f[6]}", "parts": parts + below, "region": "upper"})
    return combos


def arms_zones(sex: str, grid: Grid = None) -> dict:
    """{arms drawable: {zone: fraction covered}} for every arms drawable that isn't a glove."""
    from build_catalog import Sex
    data = Sex(sex)
    drawables = sorted({i.drawable for i in data.slots["c3"]} - data.gloves)
    own = grid is None
    grid = grid or Grid(sex)
    zones = {}
    try:
        base = [p for p in NUDE[sex] if (p[0], p[1]) != ("c", 3)]
        for start in range(0, len(drawables), COLS):
            chunk = drawables[start:start + COLS]
            for d, z in zip(chunk, grid.coverage([base + [("c", 3, d, 0)] for d in chunk])):
                zones[d] = z
    finally:
        if own:
            grid.close()
    return zones


def glove_arms(sex: str, grid: Grid = None) -> dict:
    """{glove drawable: the bare arms drawable it is a gloved version of}. Gloves live in the arms
    slot: every glove style exists once per arm shape, and the game data doesn't say which is which.
    A glove and its bare shape cover exactly the same skin above the wrist, so each glove is
    photographed and matched to the bare arms it differs least from there."""
    from build_catalog import Sex
    data = Sex(sex)
    gloves = sorted(data.gloves)
    bare = sorted({i.drawable for i in data.slots["c3"]} - data.gloves)
    own = grid is None
    grid = grid or Grid(sex)
    result = {}
    try:
        base = [p for p in NUDE[sex] if (p[0], p[1]) != ("c", 3)]

        def shapes(drawables):
            """{drawable: [front mask per column]} of body present above the wrists."""
            found = {}
            for start in range(0, len(drawables), COLS):
                chunk = drawables[start:start + COLS]
                shot = grid.photo([base + [("c", 3, d, 0)] for d in chunk])
                for col, d in enumerate(chunk):
                    box, body = grid.cells[0][col]
                    band = grid.band(body, "upper")
                    band[int(0.44 * body.shape[0]):, :] = False       # hands and below don't count
                    found[d] = (col, ~magenta(shot[box]) & ~green(shot[box]) & body & band)
            return found

        # Every bare shape in every column, so a glove is compared in the column it was photographed in.
        references = {}
        for d in bare:
            shot = grid.photo([base + [("c", 3, d, 0)]] * COLS)
            masks = []
            for col in range(COLS):
                box, body = grid.cells[0][col]
                band = grid.band(body, "upper")
                band[int(0.44 * body.shape[0]):, :] = False
                masks.append(~magenta(shot[box]) & ~green(shot[box]) & body & band)
            references[d] = masks
        for glove, (col, mask) in shapes(gloves).items():
            scores = sorted((int((mask ^ masks[col]).sum()), d) for d, masks in references.items())
            # Base shapes win ties: DLC bare shapes are copies of them.
            best = min(scores, key=lambda s: (s[0] > scores[0][0] + 15, s[1]))
            result[glove] = {"arms": best[1], "off": best[0], "next": scores[1][0] if len(scores) > 1 else None}
    finally:
        if own:
            grid.close()
    return result


def report(combos: list) -> None:
    flagged = [c for c in combos if c["flagged"]]
    for c in flagged:
        print(f"HOLE gap {c['gap']} hollow {c['hollow']}  {c['label']}")
    print(f"{len(flagged)} of {len(combos)} flagged; crops in {OUT}")


def main() -> None:
    cmd, sex = sys.argv[1], sys.argv[2]
    if cmd == "selftest":
        jacket = {"m": [("c", 11, 23, 0), ("c", 8, 15, 0)], "f": [("c", 11, 7, 0), ("c", 8, 14, 0)]}[sex]
        combos = [
            {"label": "bare body (expect clean)", "parts": NUDE[sex], "region": "all"},
            {"label": "starter top (expect clean)", "parts": ABOVE[sex] + BELOW[sex], "region": "all"},
            {"label": "open jacket, nothing under, neck-only arms (expect hollow)", "parts": jacket + [("c", 3, 1, 0)] + BELOW[sex]},
            {"label": "starter top with long-sleeve arms (expect a gap)", "parts": [("c", 11, 0, 0), ("c", 3, 1, 0)] + BELOW[sex]},
        ]
        for c in run(sex, combos, "selftest", confirm=False):
            print(f"gap {c['gap']} hollow {c['hollow']} flagged {c['flagged']}  {c['label']}")
    elif cmd == "tops":
        report(run(sex, catalogue_tops(sex), f"tops_{sex}"))
    elif cmd == "arms":
        zones = arms_zones(sex)
        saved = json.loads(ARMS_FILE.read_text(encoding="utf-8")) if ARMS_FILE.exists() else {}
        saved[sex] = {str(d): z for d, z in zones.items()}
        ARMS_FILE.write_text(json.dumps(saved, indent=1, sort_keys=True), encoding="utf-8")
        for d, z in zones.items():
            print(f"arms {d:3}  " + "  ".join(f"{k} {v:.2f}" for k, v in z.items()))
    elif cmd == "blanks":
        # Which base-game under-layers show nothing at all (rules.UNDER_BLANKS)?
        from build_catalog import Sex
        base = [p for p in NUDE[sex] if (p[0], p[1]) != ("c", 8)]
        candidates = sorted({i.drawable for i in Sex(sex).slots["c8"] if i.is_base})
        grid = Grid(sex)
        try:
            bare = grid.photo([NUDE[sex]] * COLS)
            for start in range(0, len(candidates), COLS):
                chunk = candidates[start:start + COLS]
                shot = grid.photo([base + [("c", 8, d, 0)] for d in chunk])
                for col, d in enumerate(chunk):
                    seen = sum(int(blobs(changed(shot[grid.wide(row, col)], bare[grid.wide(row, col)])).sum())
                               for row in range(2))
                    print(f"under-layer {d:2}: {'nothing' if seen < 30 else f'shows ({seen} px)'}")
        finally:
            grid.close()
    elif cmd == "gloves":
        found = glove_arms(sex)
        saved = json.loads(GLOVES_FILE.read_text(encoding="utf-8")) if GLOVES_FILE.exists() else {}
        saved[sex] = {str(g): v["arms"] for g, v in found.items()}
        GLOVES_FILE.write_text(json.dumps(saved, indent=1, sort_keys=True), encoding="utf-8")
        for g, v in found.items():
            print(f"glove {g:3} = arms {v['arms']:3}  (differs by {v['off']} px; next best {v['next']})")
    elif cmd == "run":
        combos = json.loads(Path(sys.argv[3]).read_text(encoding="utf-8"))
        combos = run(sex, combos, Path(sys.argv[3]).stem)
        Path(sys.argv[3]).with_suffix(".out.json").write_text(json.dumps(combos, indent=1), encoding="utf-8")
        report(combos)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
