# Long-term goals

Ideas Joe has parked for later. None of them is a next step: don't start one unless he asks.

## A gritty, realistic real world: actions have consequences (noted 2026-11-28)

**Why.** Joe's direction for the game outside the heists. With the heists sealed behind the apartment TV console (`tools/heist/PLAN.md`, M3), the real world can become more realistic without breaking them. The theme is that actions have consequences. Nothing is designed yet: what "realistic" changes (police, money, death, injuries, an inventory...) is Joe's to decide when he picks it up.

## A living world (noted 2026-12-10)

**Why.** Joe, 2026-12-10: "Is something like this feasible for a future feature: https://www.nexusmods.com/reddeadredemption2/mods/10967". That is enRAGE, a living world and nemesis system for RDR2's story mode, in the gritty theme above. My answer: feasible, a large feature built in stages. Nothing is designed.

**What the mod does** (from its Nexus page, read 2026-12-10):
- **Nemeses:** people you wrong (rob, beat, insult, shoot their horse, kill their friends) keep a hidden score. Past a breaking point they become your nemesis: named, with a temper, traits and a life story. Hate climbs from fists to a knife to wanting you dead. Kindness lowers the score.
- **Masks:** a man who never saw your face can't hold a grudge, but taking the mask off in front of a witness gives you away.
- **Lasting harm:** a shot nemesis may survive scarred, crippled or angrier. Kill a man and his kin and friends hear of it within hours or days.
- **Gangs:** eight gangs run their own affairs (leaders, ranks, camps, money, supplies, wars and truces) whether you are watching or not.
- **The rest:** interrogation, officers with weekly routines, funerals, town reputation (good deeds raise it where they happen), telegrams (make peace, threaten, pay off, pen pals) and a newspaper reporting what happened.
- **How it's made:** a script mod on game natives, like ours. Its code isn't public (compiled DLLs), so ours would be our own design inspired by it, with no Rockstar source to follow: Joe decides how each part behaves.

**Why it carries over:**
- RDR2 and GTA V share an engine, so the natives are nearly the same.
- **Gangs:** Los Santos has ready-made factions (Ballas, Families, Vagos, Lost MC, Marabunta, Aztecas, Armenians, plus the police, army and Merryweather), with their areas and hangout points in the game data (`tools/zones/CLAUDE.md`).
- **Remembering a face:** we already save and rebuild a ped's look (clothing shops, the creator), so the same person can come back later.
- **Grudges:** they hang off events we already catch: hold-ups (pd_robbery), carjacks, damage, kills.
- **News and telegrams:** they map onto our phone (pd_phone): news on a website, threats, pay-offs and pen pals as texts and calls.
- **Interrogation:** it maps onto hands up, holding a gun on someone, and cuffs.

**Multiplayer helps.** The world simulation (gang strength, wars, grudges, history) runs on the server, saved in the database, so "it happens whether you're watching or not" comes naturally. Each player's nemeses follow that player's character, and encounters are created near the player they belong to.

**Hard parts:** making ambushes, gang fights and road encounters feel natural rather than scripted (GTA's ped behaviour needs a lot of tuning); simulating a whole gang world without spawning hundreds of peds; tying it into the police rework, since police and gangs interact.

**A sensible order:**
1. Named strangers who remember you.
2. Grudges and nemesis encounters.
3. Gangs as real factions with strength and turf, on the zone layer (`ROADMAP.md` section 2, "The zone layer"). Turf that changes hands could also move who walks the streets (`OVERRIDE_POPSCHEDULE_GROUPS` on the game's population schedules).
4. Wars between gangs.
5. Interrogation, routines, funerals and the news.

## Stash houses (noted 2026-12-10)

**Why.** Joe: "do you have info on the gta online stash houses? Would be good to implement some stuff from that, assets and what bits." Los Santos Drug Wars' daily stash house: one of 25 doors a day leads to one shared basement with 5 gang guards, a safe opened with a code found inside, then ambush waves while you get away; $30,000. Surveyed, not built: the flow, the 25 houses decoded from the game's own placement files, the assets (all present in build 3889) and a port plan with Joe's decisions (the police cap, the reward, decompiling the newer shipped script) are in `tools/stash/PLAN.md`.

## An inventory overhaul (noted 2026-11-28)

**Why.** Joe: "at somepoint I'm going to overhaul the inventory system, make it nice." Today ox_inventory runs underneath (guns are plain ped weapons on the wheel; cash is an item). Nothing is designed; it may tie in with the gritty-world inventory above.

## Unscripted open-world heists (noted 2026-11-28)

**Why.** Heists in the real world that aren't Rockstar's scripted missions, fitting the gritty theme above. They come after the console heists. Whatever the console's wall (M3) puts in place must not block them: they would use the real world's money, weapons and police, not the sealed heist balance.

## Sell the clothes newer than build 3258 (noted 2026-11-17)

**Why.** The server runs build 3889 since 2026-11-17, but the clothes shops still sell only the garments build 3258 had (`SELL_ONLY_BUILD = 3258` in `tools/clothing/rules.py`). The four later updates added about 85 tops, 33 trousers, 13 shoes, 26 hats, 98 decals and more per sex; none of them has been measured, and Rockstar's rule tables (`mix_`, `swaps_`, `neck_`...) don't know them.

**The work.**

1. Teach the rules the tags the 3889 dump now reports on old items too (`HELMET`, `GLASSES`, `HOOD_HAT`, `BACKWARDS_HAT`, `WATCH`, `FULL_FACE`, `ALT_HELMET`, `EARRING`, `BLOCK_GLASSES`, `CUFF`, `SHRINK_HAIR`...): `HANDLED_TAGS` / `BENIGN_TAGS` in `rules.py`, then the hair-shrinker rows (`shrinker`/`shrink`), which only come once `SHRINK_HAIR` is read.
2. Set `SELL_ONLY_BUILD = None`, run the photo measuring for the new garments (`fit.py classes`, `fit.py run`, `fit.py prefer`, `legfit.py run`, `holes.py arms|gloves|blanks`; they resume and skip what is measured), then Rockstar's rule steps and `equipcheck.py`: "Everything from scratch" in CLAUDE.md is the full list. About 4 hours of the game measuring per sex.
3. `wearable.py` over the new drawables: one of the new tops crashed the game (`ERR_GEN_MAP`) when swapped quickly; it now waits a frame per drawable, which held for the old ones.

## Read Rockstar's newer game files (noted 2026-11-16)

**A way in (2026-12-10):** CodeWalker 30_dev48 (`stuff-for-claude/CodeWalker30_dev48.zip`, from CodeWalker's Discord) opens both installs on this PC from a script: its library loads the keys and every archive's index in about 10 s (Enhanced: 5,407 archives, 397,448 files). `tools/fivem/gametext.ps1` uses it for text labels and `tools/fivem/gamefile.ps1` lists or extracts any file (`-Xml` converts meta and resources; used for `tools/zones` and `tools/stash` on 2026-12-10); the same `RpfManager.GetFileData` / `GetFile<T>` reach the meta files and the `.ysc` scripts below. GTA V Enhanced is at `H:\SteamLibrary\steamapps\common\Grand Theft Auto V Enhanced`, Legacy at `G:\Steam\steamapps\common\Grand Theft Auto V`.

**Why.** Our rules come from Rockstar's script source, which stops around 2022: items newer than that are judged by the old tag rules plus our photos. The newer rules are in the game itself. This helps on 3258 as well as after a build change.

- **Data:** the DLC packs' clothing meta files list every item's restriction tags (as hashes), forced components and alternate versions. Reading them directly (CodeWalker, OpenIV) gives every tag on every item. Their scripts name each tag they test (`HASH("SHRINK_HAIR")`), so the hash is enough, and the dump's tag-name problem goes away (it only finds tags it asks for by name, and 119 were missing). This works on 3258 as well.
- **Code:** the game's compiled scripts (`.ysc` files in `update.rpf`: `freemode`, the shop scripts) can be decompiled with community tools. The output has no names (functions are `func_1234`, globals are numbers, enums are plain numbers), so `rscript.py` can't run it as it is. Two ways:
  - (a) Use it as a reference: find our source's functions in it by the natives, strings and hashes they use, see what changed since 2022 (new tag checks, new item tables such as their gloves table), and update our copy of the rules. Start here.
  - (b) Run the newer code itself (an interpreter for the decompiled code or for the bytecode), so every answer comes from the new build.
- The newest files are probably already on Joe's PC: the GTA V install keeps itself up to date, and FiveM keeps its own copy of the build the server asks for. Not checked.

## Rockstar's console heists (parked 2026-12-08)

Joe, 2026-12-08: "with the heists I think I got ahead of myself, they're further down the line if I even keep working on that at all." What was built stays (`pd_mission`, `pd_heist`, `tools/heist/`; the wall, the return to the apartment, the TV console, every mid-mission mocap). What was left when they were parked, moved here from `ROADMAP.md`:

### What was left of M3 (`tools/heist/PLAN.md`)
- H1 (the wall), H2 (back to the apartment) and H3 (the TV console) are done; the two-player test passed (commit c49765f).
- H4: the docs are mostly done. Still to do: a finale's pay into the heist money; the owner disconnecting mid-run (the guest should go to the building's front door); the board's look (below).
- Then M2's leftovers, then the later heists. Joe wants a recorded full play-through first (below).

### Joe's play-test reports (2026-11-28), not fixed
- "ui for heist screen is weirf and stretched" (the board drawn full screen on the TV console, `pd_heist/client/board.lua` `drawConsole`; it has no cork board behind it, and its aspect is off)
- "Sometime we need to do a recorded playthrough of the heists you can analyse."
- "first thing though, why doers lesters blue dot stay when in the car, and why no weaypoint to the abnk" (Scope Out: Lester's blip should go once he is in the car, and the GPS route to the bank should show)
- "bit buggy taking drivers seat from bot, but works. well until it punched me out the drivers seat"
- "in a heist mission the world should be as if it was the game world of gta online, no buying houses or stuff or using your phone" (the wall, M3 H1, seals off purchases, but the phone itself still opens on a run)
- "when you get to the bank on the stakeout the camera is messed up and teh minimap is still there when it shouldn't be" (Scope Out's scripted cutscene at the bank)
- "When you exit it you are standing on top of your couch" (the return to the apartment after a run puts the player at the sofa seat's spot, ON the couch: `pd_mission/client/wall.lua` restores the coords noted at the start, which is the seat)
- "stoped playtesting the heist there becasue of how buggy it was."

## Instinct mode (noted 2026-11-28, parked 2026-12-06)

Joe's idea: hold Left Alt and police (cars and on foot) are highlighted in blue, enemies aggro'd on you red, others orange, civilians green. Parked by Joe ("don't worry that feature doesn't really matter"). Found when asked: Left Alt is pma-voice's radio push-to-talk (unused here: no radio channel is joined) and GTA's character wheel key; the game's outline natives (`SET_ENTITY_DRAW_OUTLINE`) take one colour for all outlined entities at once, so several colours need markers or icons instead.

## Talking to NPCs out loud, with an AI (noted 2026-12-21)

Joe: eventually an AI behind an API, so the player speaks to a shopkeeper (or any NPC held up) and they answer out loud, with the voice generated locally. Grows from the text dialogue in `ROADMAP.md` section 4c. The pieces: speech to text from the player's mic (pma-voice already captures it), an AI that answers in character and picks the clerk's action (comply, alarm, shoot), and local text to speech played from the ped. To keep the game's rules in our code, the AI should choose from the actions we allow, never run them itself.

## Anti-cheat: client mods and client-side logic (noted 2026-12-20)

**Now.** `sv_pureLevel` is unset (commented out in `misc.cfg`), so players' own file mods in `FiveM.app\mods` load: graphics mods like NaturalVision, but also see-through or no-foliage textures, bright player models and edited metas. Joe chose to leave it that way for now.

**The options.** `set sv_pureLevel 1` in `misc.cfg` blocks most file mods but still allows some graphics and audio ones; level 2 blocks nearly all (Joe's own visual mods too). File mods run no code: cheat menus come from injectors, which FiveM's anti-cheat catches only in part. Against those, the server must stay in charge of what matters: money, items and DB writes already go through it (CLAUDE.md), but much gameplay runs on the client (robbery clerks, wanted level, death), and an injector could fake some of it. Matters little while the server feels single-player; more if strangers join.

## The Eclipse Blvd Garage (noted 2026-11-16)

**Why.** It is GTA Online's 50-car garage (property 129, `SIMPLE_INTERIOR_MULTISTOREY_GARAGE`) and the one Dynasty 8 property `pd_property` doesn't have (M12 in `tools/property/PLAN.md`).

**Why it wasn't ported.** Rockstar's 2022 script source has it half-written: `iMULTISTOREY_GARAGE_COST = 696969 // TODO: placeholder values` (`MP_globals_Tunables.sch`), floor style costs `111111`, `GET_MP_PROPERTY_ORIGINAL_VALUE` "TODO: placeholder value", and nothing places the 50 cars (no `PROP_GARAGE_SIZE_50` spots, no saved-vehicle display slots for it) or sells the floors. What is there: the interior (`AM_MP_MULTISTOREY_GARAGE.sc`), its floor / style / tint entity sets (`net_realty_multistorey_garage.sch`), the entrances, exits, spawn points, blip and the lift scene (`net_simple_interior_multistorey_garage.sch`).

**The work.** Record what exists through the interpreter (entrances, entity sets, lift scene); measure the 50 parking spots in game; take the prices from Joe (Online's live ones aren't in the source); then build it on `pd_property`'s garage code (instances, saved cars, driving in and out), with the floor picker in the lift.
