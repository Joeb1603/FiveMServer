"""The levels of their circuit hacking game (the phone hack of the Fleeca finale), asked of their own code.

    python -I tools/heist/circuit.py        writes pd_mission/data/circuit.json

Their INITIALISE_CIRCUIT_MINIGAME_LEVEL (shared/include/public/hacking_public.sch) fills the game's struct for a
level: where the head starts and which way it goes, its speed, the goal's rectangle, and the walls (centre and
size rectangles, in screen fractions). It is run here for each of their six levels and what it filled in is
written out, with the constants the game's logic uses. Needs the source folder; the output is committed.
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))

import fmmc  # noqa: E402

OUT = ROOT / "txData" / "Qbox_F38BD9.base" / "resources" / "[custom]" / "pd_mission" / "data" / "circuit.json"
LEVELS = 6
ASPECT = 16 / 9          # f_CurrentAspectRatio while a level is filled in: speedY is given as speedX times it


def listed(value) -> list:
    """An array as fmmc.plain gives it (a list, or a dict of the indices that were set) as a list."""
    if isinstance(value, dict):
        size = max((int(k) for k in value), default=-1) + 1
        return [value.get(str(i), value.get(i, {})) or {} for i in range(size)]
    return [v or {} for v in value]


def main() -> None:
    script = fmmc.new_script()
    e = script.enums
    levels = []
    drawn = []
    script.natives["DRAW_SPRITE"] = lambda sc, args, cells: drawn.append(list(args)) or 0
    snake = script.schema.default("SNAKE_DATA", [], None)
    for level in range(LEVELS):
        h = script.schema.default("S_HACKING_DATA", [], None)
        h["f_CurrentAspectRatio"] = ASPECT
        cell = fmmc.rscript.Cell({0: h}, 0)            # their `&hackingData`: passed by reference
        script.invoke("INITIALISE_CIRCUIT_MINIGAME_LEVEL", [(h, cell), (level, None)])
        d = {k.lower(): v for k, v in fmmc.plain(h).items()}
        sn = {k.lower(): v for k, v in d["s_snakedata"].items()}
        walls = []
        for w in ({k.lower(): v for k, v in w.items()} for w in listed(d["s_walldata"])):
            if w.get("f_width") or w.get("f_height"):
                walls.append([round(w.get("f_centerx", 0.0), 5), round(w.get("f_centery", 0.0), 5),
                              round(w.get("f_width", 0.0), 5), round(w.get("f_height", 0.0), 5)])
            else:
                walls.append(None)
        while walls and walls[-1] is None:
            walls.pop()
        # What their display draws for the level before the signal starts (UPDATE_GAME_DISPLAY_CIRCUIT_HACKING_MINIGAME,
        # with an aspect modifier of 1 so the places come out as written): the board, the two ports, their lights.
        drawn.clear()
        h["f_AspectRatioModifier"] = 1.0
        h["i_CircuitCurrentLevel"] = level
        h["i_CircuitBitSet"] = 1 << e["BIT_SET_CIRCUIT_BLOCK_DEBUG_OUTPUT_SPEW"]    # (their debug read-out is left out)
        script.invoke("UPDATE_GAME_DISPLAY_CIRCUIT_HACKING_MINIGAME", [(h, cell), (level >= 3, None), (False, None)])
        board = next(d for d in drawn if d[1].lower().startswith("cblevel"))
        ports = [d for d in drawn if d[1] == "GenericPort"]
        lights = [d for d in drawn if d[1] == "Light"]
        assert len(ports) == 2 and len(lights) == 4, (len(ports), len(lights))
        levels.append({"start": [sn["f_startx"], sn["f_starty"]], "direction": sn["i_startdirection"], "speed": sn["f_speedx"],
                       "end": [sn["f_endx"], sn["f_endy"], sn["f_endwidth"], sn["f_endheight"]],
                       "board": [board[0], board[1]],
                       "ports": [[round(v, 5) for v in d[2:7]] for d in ports],          # x, y, width, height, rotation
                       "lights": [[round(v, 5) for v in d[2:4]] for d in lights],        # start one, two; end one, two
                       "walls": [w or [0, 0, 0, 0] for w in walls]})
        print(f"level {level + 1}: start {levels[-1]['start']} dir {levels[-1]['direction']} speed {levels[-1]['speed']}, "
              f"{sum(1 for w in walls if w)} walls")
    out = {"levels": levels, "head": [snake["f_Width"], snake["f_Height"]], "maxWalls": e["NUM_MAX_WALLS"], "maxTail": e["NUM_MAX_TAIL_RECTS"],
           "defaultAspect": e["DEFAULT_ASPECT_RATIO_MODIFIER"], "unknown": dict(script.unknown)}
    OUT.write_bytes((json.dumps(out, separators=(",", ":")) + "\n").encode("utf-8"))
    print("wrote", OUT.relative_to(ROOT), "unknown calls:", dict(script.unknown))


if __name__ == "__main__":
    main()
