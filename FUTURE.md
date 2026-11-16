# Long-term goals

Ideas Joe has parked for later. None of them is a next step: don't start one unless he asks.

## Move to the newest game build (noted 2026-11-16)

**Why.** The server is locked to build 3258 (`sv_enforceGameBuild` in `server.cfg`): Bottom Dollar Bounties, summer 2024. `bob74_ipl` 2.7.1 already carries the interiors of the four updates after it (Agents of Sabotage 3407, Money Fronts 3570, A Safehouse in the Hills 3717, The Kortz Center Heist 3889) and skips them on this build (`bob74_ipl/client.lua`). A newer build brings those, plus the clothes, cars, guns, tattoos and hairstyles those updates added.

**What a newer build does to our shops.** Their places, interiors and Rockstar's rules don't change (the rules come from their 2022 script source). The item lists do, and every shop's data was built from a dump of 3258:

- **`pd_clothing` closes.** The menu refuses a catalogue built on another build (`src/ClothingShop/ShopMenu.cs`: "The shop stock was made for a different game build.") and `client/fix.lua`'s repair skips itself. That is on purpose: a garment, in the catalogue and in every saved look, is a drawable number in the game's list for its slot. Updates add to the end of those lists, so the old numbers should stay put, but a shift would point every row and saved outfit after it at another garment. `tools/clothing/wearable.json` (items the game refuses) was measured on 3258 too.
- **`pd_carmod`:** cars newer than 3258 have no `car` row, so Los Santos Customs and Benny's turn them away. Old cars are fine.
- **`pd_guns`:** keeps working, but new weapons aren't on the wall. The DLC wall's 20 hooks are filled from the game's DLC weapon list, so new weapons may reshuffle that wall, and they need prices (`PRICE_OVERRIDES` in `tools/guns/gunrules.py`).
- **`pd_tattoo`, `pd_barber`:** keep working; the new tattoos and hairstyles aren't sold.

**The work, smallest first.**

1. Check which builds this FXServer offers. Raise `sv_enforceGameBuild` (mirror it in `server.cfg.example`). Every client downloads the build once (several GB).
2. Clothing, minimum: `pd_clothing_dev dump`, `collect.py`, then compare the old drawables' name hashes with the 3258 dump (they must be unchanged), `wearable.py`, build. To find out first: what the build does with garments nobody has measured (sells them, locks them or leaves them out).
3. Clothing, the new garments: the photo runs (`fit.py run` and `legfit.py run` resume and skip what is already measured, but `fit.py classes` and the under-layer groups are worked out over every garment, so expect some re-measuring), Rockstar's rule steps, `equipcheck.py`. The full from-scratch run in CLAUDE.md ("Everything from scratch") is the cautious version: about 4 hours of the game measuring per sex, plus a few hours of rule runs.
4. Car mods: `dump.py cars|colours|menus`, `crawl.py all`, `crawl.py all --shop SUPERMOD`, `crawl.py upgrades`, `build.py` (about an hour, mostly without a client). Any new Benny's customs go on the dealer's blocklist.
5. Guns, tattoos, barbers: their dumps and builds, prices for the new items. Then `python tools/robbery/build.py` if any shop moved.
6. Recheck the facts CLAUDE.md pins to 3258: `CLO_SHOP_NONE` = 11, the struct offsets read with `string.rep('\0', 256)` (clothing, guns, tattoos), the items the game refuses.

The next goal (reading Rockstar's newer game files) would make step 3 cheaper and its answers Rockstar's own.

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
