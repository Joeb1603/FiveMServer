# Long-term goals

Ideas Joe has parked for later. None of them is a next step: don't start one unless he asks.

## Record the game window to test what moves (noted 2026-11-17)

**Why.** `tools/fivem/screenshot.py` lags (two shots a second apart can be the same frame), so the middle of a scene, a camera cut or a one-frame flash is rarely caught: the property transitions (`pd_property/client/transitions.lua`) were checked through a camera and position log instead, and the lift doors sliding were never seen. A recording of the game frames, with frames pulled out at the moments the log marks, would show them.

**The work.**

1. OBS Studio is installed on Joe's PC (no ffmpeg). Joe turns on its WebSocket server once (*Tools > WebSocket Server Settings*) and gives the password (or switches authentication off).
2. Through the WebSocket: a scene with only a **Game Capture** source on the FiveM game window (it reads the game's own frames, so other windows on top or the game not being in front don't matter, as long as it isn't minimised; it also gets the whole 1920x1080 frame although most of the window lies off the 1024x768 desktop), output at 1920x1080. Window Capture struggles with a window partly off screen; desktop capture of this game comes out black (as `screenshot.py --window` does).
3. `tools/fivem/record.py start|stop|frames <video> <ms...>`: start and stop the recording over the WebSocket, then pull frames at given times with ffmpeg (`imageio-ffmpeg` in the repo's `.venv` brings its own), for reading with Read.
4. Use it for the "test the transitions" rule in CLAUDE.md: record a transition while a devexec thread logs the camera, then look at frames at the scene start, its middle, each cut and the hand-back. First job: every apartment type's transitions (only Eclipse Towers Apt 31 was tried).

## Sell the clothes newer than build 3258 (noted 2026-11-17)

**Why.** The server runs build 3889 since 2026-11-17, but the clothes shops still sell only the garments build 3258 had (`SELL_ONLY_BUILD = 3258` in `tools/clothing/rules.py`). The four later updates added about 85 tops, 33 trousers, 13 shoes, 26 hats, 98 decals and more per sex; none of them has been measured, and Rockstar's rule tables (`mix_`, `swaps_`, `neck_`...) don't know them.

**The work.**

1. Teach the rules the tags the 3889 dump now reports on old items too (`HELMET`, `GLASSES`, `HOOD_HAT`, `BACKWARDS_HAT`, `WATCH`, `FULL_FACE`, `ALT_HELMET`, `EARRING`, `BLOCK_GLASSES`, `CUFF`, `SHRINK_HAIR`...): `HANDLED_TAGS` / `BENIGN_TAGS` in `rules.py`, then the hair-shrinker rows (`shrinker`/`shrink`), which only come once `SHRINK_HAIR` is read.
2. Set `SELL_ONLY_BUILD = None`, run the photo measuring for the new garments (`fit.py classes`, `fit.py run`, `fit.py prefer`, `legfit.py run`, `holes.py arms|gloves|blanks`; they resume and skip what is measured), then Rockstar's rule steps and `equipcheck.py`: "Everything from scratch" in CLAUDE.md is the full list. About 4 hours of the game measuring per sex.
3. `wearable.py` over the new drawables: one of the new tops crashed the game (`ERR_GEN_MAP`) when swapped quickly; it now waits a frame per drawable, which held for the old ones.

## Read Rockstar's newer game files (noted 2026-11-16)

**Why.** Our rules come from Rockstar's script source, which stops around 2022: items newer than that are judged by the old tag rules plus our photos. The newer rules are in the game itself. This helps on 3258 as well as after a build change.

- **Data:** the DLC packs' clothing meta files list every item's restriction tags (as hashes), forced components and alternate versions. Reading them directly (CodeWalker, OpenIV) gives every tag on every item. Their scripts name each tag they test (`HASH("SHRINK_HAIR")`), so the hash is enough, and the dump's tag-name problem goes away (it only finds tags it asks for by name, and 119 were missing). This works on 3258 as well.
- **Code:** the game's compiled scripts (`.ysc` files in `update.rpf`: `freemode`, the shop scripts) can be decompiled with community tools. The output has no names (functions are `func_1234`, globals are numbers, enums are plain numbers), so `rscript.py` can't run it as it is. Two ways:
  - (a) Use it as a reference: find our source's functions in it by the natives, strings and hashes they use, see what changed since 2022 (new tag checks, new item tables such as their gloves table), and update our copy of the rules. Start here.
  - (b) Run the newer code itself (an interpreter for the decompiled code or for the bytecode), so every answer comes from the new build.
- The newest files are probably already on Joe's PC: the GTA V install keeps itself up to date, and FiveM keeps its own copy of the build the server asks for. Not checked.

## The Eclipse Blvd Garage (noted 2026-11-16)

**Why.** It is GTA Online's 50-car garage (property 129, `SIMPLE_INTERIOR_MULTISTOREY_GARAGE`) and the one Dynasty 8 property `pd_property` doesn't have (M12 in `tools/property/PLAN.md`).

**Why it wasn't ported.** Rockstar's 2022 script source has it half-written: `iMULTISTOREY_GARAGE_COST = 696969 // TODO: placeholder values` (`MP_globals_Tunables.sch`), floor style costs `111111`, `GET_MP_PROPERTY_ORIGINAL_VALUE` "TODO: placeholder value", and nothing places the 50 cars (no `PROP_GARAGE_SIZE_50` spots, no saved-vehicle display slots for it) or sells the floors. What is there: the interior (`AM_MP_MULTISTOREY_GARAGE.sc`), its floor / style / tint entity sets (`net_realty_multistorey_garage.sch`), the entrances, exits, spawn points, blip and the lift scene (`net_simple_interior_multistorey_garage.sch`).

**The work.** Record what exists through the interpreter (entrances, entity sets, lift scene); measure the 50 parking spots in game; take the prices from Joe (Online's live ones aren't in the source); then build it on `pd_property`'s garage code (instances, saved cars, driving in and out), with the floor picker in the lift.
