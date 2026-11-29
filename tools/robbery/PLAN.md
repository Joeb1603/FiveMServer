# Shop robberies, GTA Online style (`pd_robbery`)

## Context

Store robbery today is stock `qbx_storerobbery`: lockpick a register through ox_target, maybe get a sticky note, type the code at the safe. There is no clerk in the stores at all, the clothes shops have no clerk, and the gun shop clerk is a local, invincible ped on each client.

Joe wants hold-ups that work like GTA Online: point a gun at the clerk and he fills a bag from the till, or empty the till yourself. On top of that: demand the safe code (he writes a note, may not know, may lie), intimidate him, risk him pulling a hidden gun when you look away, search him. Clothes shops get a robbable clerk (no safe, never armed). Gun shops get a robbable clerk at higher risk.

Rockstar's own scripts in `stuff-for-claude/GTAV Source/script/dev_ng` already hold nearly all of it, and are used the same way as for clothing and guns (run by our interpreter, answers stored as our own data, nothing copied):

| Their file | What we take |
|---|---|
| `multiplayer/scripts/modes/freemode/Ambient/AM_HOLD_UP.sc` | The Online hold-up: per-store scene position, clerk look and voice by time of day, back-room cower spot, clerk state machine, the 20 s till-emptying synced scene (`mp_am_hold_up`: `holdup_victim_20s`, `_bag`, `_till`), speed-up by shouting and shots, attack roll and weapon table, cash-bag fill rule, manual till grab (`oddjobs@shop_robbery@rob_till`, with its camera), wanted-level rules |
| `multiplayer/include/public/net_hold_ups.sch` | The 20 hold-up points (10 24/7, 5 liquor, 5 gas): interior, rooms, store / behind-counter / back-room boxes, doors, store cooldown |
| `singleplayer/scripts/Ambient/ShopRobberies/ShopRobberies.sc` | The stubborn clerk who refuses until a shot is fired near him (our "liar"), aim-time check, clerk forgetting |
| `singleplayer/include/private/shops/clothes_shop_private.sch`, `shop_private.sch` | Clothes clerk models and positions (`FILL_CLOTHES_SHOP_DATA`), what counts as threatening staff |
| `singleplayer/scripts/shops/gunclub_shop.sc` (`PROCESS_GUN_SHOP_KICKOFF`) | The gun clerk fighting back: assault shotgun, defensive, 3 m area, always fights |

Joe's answers: intimidation = shots near him and talking into the mic (no extra button); a lying clerk may claim not to know **or** write a false code; the gun clerk sometimes surrenders; all three shop types, stores first.

## What the player gets

**Stores (20)**
1. A clerk stands behind the counter (shared: every player sees the same one). He greets you; buying still uses the existing counter target.
2. Draw a weapon and he gets wary. Aim at him and he empties the till into a bag (their scene). He works faster while aimed at, when you talk into your mic, and when a shot lands within 3 m (their numbers: rate 0.75 to 1.75).
3. The bag lands on the counter: E takes the cash. Their fill rule: nothing before half way, full from 80%. If he is dead, fled or cowering first, "empty the register yourself" (their till-grab scene, four grabs).
4. Register done, his hands are up. While aiming: **E to demand the safe code**. The server rolled beforehand whether he knows it and whether he is honest:
   - knows, honest: writes it down, you get a `stickynote` with the code.
   - doesn't know: says so. Intimidating changes nothing and may make him bolt.
   - liar: says he doesn't know, or writes a false code (the note looks the same).
   - After you intimidate him (shot within 3 m, or mic), a liar writes the real code. So intimidating first guarantees the truth, at the price of noise.
5. Hidden gun: their attack roll (1, 2 or 3 in 10 for 24/7, gas, liquor, plus up to 4 for stores robbed in quick succession). If it hits he draws the moment nobody is aiming at him. Dry-firing an empty gun makes him attack at once (their rule).
6. **Search**: within reach while his hands are up, hold E. Finds and takes his gun if he has one (you keep it as a ped weapon), sometimes wallet cash. Searching counts as covering him. A dead clerk can be searched too.
7. Cops: their rules. 2 stars when the hold-up starts, 3 from the third store in quick succession, 4 from the fifth, 3 for killing the clerk, 1 for brawling. Stars stay hidden as always. Player cops get the Qbox alert.
8. Afterwards the store is shut (no clerk, no buying) for their cooldown, then a new clerk appears.

**Clothes shops (14):** clerk at Rockstar's spot (their low/mid/high models). Aim: hands up; E to demand the cash; she empties the till, bag on the counter; or grab the till yourself. No safe, never armed, smaller payout. The shop won't serve while she is gone.

**Gun shops (11):** the existing clerk becomes shared and robbable. About half the time he grabs his shotgun the moment you aim (their gun-clerk combat setup). Otherwise he complies but is very likely to draw when not covered. Bigger payout, 3 stars from the start, no safe. Search disarms him.

## Design

### New resource `[custom]/pd_robbery` (Lua)

| File | Job |
|---|---|
| `data/stores.tsv`, `data/version` | Generated (see pipeline): one row per robbable post: kind (store/clothes/guns), scene position and rotation, resolved clerk / bag / till positions, clerk model, looks and voice for day and night, room keys, boxes, back-room spot, attack chance, cash range, linked qbx safe index, linked ox_inventory shop location |
| `shared/data.lua` | Reads the TSV for client and server |
| `server/clerks.lua` | One networked clerk per post, created when a player first comes near and removed when the area is empty. Marked with the entity state bag `pdClerk = <postId>`. Respawn after the cooldown |
| `server/robbery.lua` | The state machine per post (their `PROCESS_STAFF_BRAIN`): idle, wary, emptying, bag ready, hands up, writing, attack, flee, dead, closed. Holds every roll (knows / liar / armed / cash), the fill clock, cooldowns and the per-character "quick succession" counter. Publishes a small public state (`GlobalState['pd_rob:<id>']`: state, rate, start time). Secrets never leave the server |
| `server/callbacks.lua` | `pd_robbery:takeBag`, `:grabTill`, `:demandCode`, `:search`. Each checks post state, distance to the post, alive, armed where needed, and timing against the server's own clock (a bag can't be full sooner than the fastest rate allows). Money, note and weapon grants happen only here |
| `server/exports.lua` | `canServe(kind, id)` for pd_clothing / pd_guns; an ox_inventory `openShop` hook that refuses a shut store |
| `client/body.lua` | Their `PROCESS_STAFF_BODY`: runs on whichever client has network control of the clerk, re-applied after control migrates. Tasks per state, the synced scene with bag and till objects, flee / cower / attack sequences, weapon setup. Every client hides the map's own till locally (`CreateModelHide`) |
| `client/player.lua` | Their `PLAYER_ACTION_CHECKS`: per frame near a clerk, is the player armed, aiming at him from the front, firing near him, dry-firing, talking. Sends rate-limited claims to the server. Prompts, E handling, bag pickup, the till-grab scene and camera, the search, the head-additive aim anims, wanted level |
| `client/speech.lua` | Clerk voice lines (their voices `MP_M_SHOPKEEP_01_*_MINI_01`, contexts found in the M0 probe) |
| `client/dev.lua` | Dev hooks (`devClaim`, `devState`) so the flow can be driven from `devexec` (GTA ignores synthetic input) |

Reused as is: `stickynote` item (ox_inventory), the `client/text.lua` pattern from pd_guns for Rockstar's help labels (`FHU_HELP3`, `FHU_HELPM`, `FHU_MANR`), `lib.points` spawn ranges as in `pd_guns/client/clerk.lua`, the layout-frame transform in `pd_clothing/shared/shops.lua` (`toWorld`) to place the clothes clerk in all 14 shops from Rockstar's three base positions, `tools/clothing/rscript.py`.

### Edits to existing code

- **`qbx_storerobbery`** (stays running for the safes, keypad NUI and safecracker minigame): remove the register lockpicking (targets in `client/main.lua`, register events in `server/main.lua`), add export `PdSafeNote(safeIndex)` returning the note text the old code built. Originals to `backups/pre-pd-changes/`, `pd_core:` comments.
- **`pd_guns`**: `client/clerk.lua` stops creating its own ped and uses the shared one (`Guns.clerkPed()` looks it up by state bag; speech stays local, animations only on the owning client). `server/main.lua` `pd_guns:enter` asks `canServe`.
- **`pd_clothing`**: `server/main.lua` `pd_clothing:enter` asks `canServe`.
- **`pd_core`**: `shared/testfeatures.lua` store entries rewritten (hold-up, till grab, safe code, search), `robberyRestart` list gains `pd_robbery`; vMenu `[Test]` teleports regenerated.
- **`CLAUDE.md`**: new `pd_robbery` section, edits list, known issues. `tools/robbery/PLAN.md` holds this plan with a Status section, as the other features do.

### Data pipeline (`tools/robbery/`)

1. `rockstar.py` (no client; needs the source folder): runs `GOT_NEAREST_STORE_DATA` for each of the 20 points, once as day and once as night, plus `HOLD_UP_DETAILS*`, `HOLD_UP_DOOR_DETAILS`, the weapon table (`SETUP_STAFF_TO_ATTACK` with each random value), the clothes keeper data, and the tunable defaults (cash low / high, cap, store cooldown) from `MP_globals_Tunables.sch`. Natives are bound or recorded as in `tools/guns/rockstar.py`. Output `rs_holdups.json`, committed.
2. `dump.py` (client): resolves what only the game knows: `GetAnimInitialOffsetPosition/Rotation` for clerk, bag and till in each store, room keys, which till model stands there; for clothes shops the till position per layout (found with the existing `near_objects.lua`).
3. `build.py`: writes `pd_robbery/data/stores.tsv` and `report.md`; links each store to the nearest qbx safe and ox_inventory shop location and lists any store without one.
4. Our own numbers live in `robrules.py`: knows / liar odds, clothes and gun payout factors, gun clerk odds, search loot, bolt chance.

## Milestones

- **M0 Spikes and data.** Pipeline above, plus proving the uncertain parts before building on them:
  - a server-created clerk that persists and migrates between clients (fallback: the nearest client creates it and the server checks model and position);
  - the networked synced scene with ped, bag and till, and whether the rate set by the owner reaches other clients (fallback: every client sets it from the public state);
  - getting a wanted level from script at all (`CLAUDE.md` notes it failed from devexec, cause unknown; try `SetPlayerWantedLevelNow`, `ReportCrime`, and look for whatever clears it);
  - mic detection under pma-voice;
  - which speech contexts the clerk voices have.
- **M1 Clerks in the 20 stores:** spawn, look by time of day, idle, greeting, shut-store state. No robbery yet.
- **M2 Hold-up core:** aim, scene, bag, cash, speed-up, till grab, flee and cower, wanted level, cooldown, all server checks.
- **M3 The extras:** safe code with honest / clueless / liar clerks and the note, intimidation, hidden gun, search, the `qbx_storerobbery` patch, test menu entries.
- **M4 Clothes shops.**
- **M5 Gun shops** (shared clerk, pd_guns change).
- **M6 Docs and tests:** `CLAUDE.md`, `PLAN.md` status, refusal snippets.

Each milestone ends with a commit after its checks pass.

## Verification

- `python tools/fivem/lint.py` after every Lua edit; `rockstar.py` rerun leaves the clothing and gun answers unchanged (`git status`).
- Driving it live (client connected, launched by me): `python tools/robbery/drive.py goto <id> + aim + wait bag + take + demand + shoot + search + state` through the dev hooks and `devexec`, with `screenshot.py` shots of the scene, bag, note writing and the till-grab camera.
- Server refusals, `tools/fivem/snippets/robbery_refusals.lua`: take the bag with no hold-up, from too far, before it can be full, twice; grab a till while the clerk is serving; demand the code before the register is done; search without hands up; a second note; anything while dead or on cooldown. `robbery_money.lua` checks the cash and item really arrive once.
- Rolls: a console command `pd_robbery_roll <post> knows|liar|armed` (inert unless `pd_devbridge` is on) forces each branch so every path is seen: honest note opens the safe, false note doesn't, intimidated liar gives the real one, armed clerk draws when aim is dropped, search disarms him.
- Death mid-robbery, logout, and `restart pd_robbery` leave no stuck clerk, bag, camera or frozen player.
- Shops: `pd_clothing` and `pd_guns` refuse entry while their clerk is dead or fled and work again after the respawn; `tools/guns/menu.py` and `tools/clothing/menu.py` still pass a buy.

## Limits known in advance

- One client only: clerk control migrating between players, two robbers at once, and what a second player sees can't be verified live. They go in Known issues.
- Real key presses (E while aiming, hold E) and mic shouting need Joe in the game; the dev hooks stand in for them.
- "Aiming at the clerk" is the client's claim. The server checks position, weapon and timing, so a modified client gains little: payout is bounded per store by the cooldown and the fill clock.
- The bag goes to whoever picks it up (Rockstar splits it between everyone in the store).
- Clothes shops have no Rockstar hold-up scene: the clerk's till-emptying there is ours, built from their till-grab animations.

## Status

**2026-11-18: simplified (Joe's ask).** The safe-code demand, the notes, the stores' safes (`qbx_storerobbery` and `safecracker` were removed) and searching the clerk are gone. The clerk can still have a hidden gun and draw it; nothing takes it off him. `build.py` no longer reads qbx's safes (the safe columns of `stores.tsv` stay, empty), and `robrules.py` lost the code, liar, search and wallet numbers. The milestones below describe the full version; its code is in git history.

**M0 done (spikes and data).**
- Data: `rockstar.py holdups` runs their store set-up for the 20 hold-up points (day and night), boxes, doors, the weapon roll and the tunables; `dump.py scenes` asks the game where clerk, bag and till start in each scene and how long the animations run; `build.py` writes `pd_robbery/data/stores.tsv` and `report.md`. 19 of the 20 stores have a qbx safe; the Sandy Shores 24/7 (post 1) has none.
- The interpreter learned two things for their hold-up script: one-line `#IF X ... #ENDIF`, and a number added to a vector (it goes on every component). Clothing and gun answers are unchanged.
- A clerk made by the server (`CreatePed` server-side) exists with nobody near, is handed to the first client that comes near, and is found through his entity state bag. No fallback needed.
- Their till scene runs as a networked synchronised scene on that clerk with the bag and till drawer; `SetSynchronizedSceneRate` on the local scene id changes its speed (1.75 measured as 1.75x). Whether the rate reaches a second client is untested (one client).
- **Wanted levels were dead server-wide.** vMenu's own default for "Never Wanted" is on, and `vMenu/pd_session_reset.lua` wiped the saved settings back to that default every session, so vMenu cleared the wanted level every frame and dropped the cap to 0. The reset script now writes that setting as off. This was the unexplained "wanted level stays 0" in `CLAUDE.md`.
- The three clerk voices have every line their script uses (`SHOP_GREET`, `SHOP_SCARED`, `SHOP_HURRYING`, `SHOP_BRAVE`, `SHOP_THREATENED`, `SHOP_NO_COPS`, `SHOP_COPS_ARRIVED`, `SHOP_SELL`...), plus `GUN_BEG` and `APOLOGY_NO_TROUBLE`.
- Mic: `NetworkIsPlayerTalking` and `MumbleIsPlayerTalking` answer and Mumble is connected; real shouting is untested (needs a person at the mic).

**M1 done (clerks in the 20 stores).** `server/clerks.lua` makes and removes them by player distance, `client/clerks.lua` dresses them (their look for the time of day) on whichever client simulates them and has them greet. A dead clerk shuts the store (`server/exports.lua`: `canServe`, `canServeAt`, and an ox_inventory `openShop` hook) until the cooldown ends; `pd_robbery_reopen <post>` (console, dev) ends it early. Checked: `shopcheck.py` photographed all 20 behind their counters; `snippets/robbery_shop_ask.lua` was allowed while the clerk lived and refused once he was dead.

**M2 done (the hold-up).** `server/robbery.lua` holds the state machine, the clock and the money; `client/holdup.lua` acts the states out on the client simulating the clerk (wary, their till scene with bag and till drawer, hands up, the run to the back room); `client/player.lua` reports what the player does, shows the prompts (the game's own `FHU_*` texts), runs the till-by-hand scene and applies the stars. Driven with `tools/robbery/drive.py` through the dev hooks:
- weapon out: wary; aiming: the scene starts at 1.0x (0.75 + 0.25 aimed), 2 stars, 3 from the third store in a row; a shout claim pushed it to 1.55x; at the end hands up, "Press E to take cash", the bag paid its full roll ($1,738 of a $1,000-2,000 range).
- killed before the bag had anything in it: no bag, the till opens for emptying by hand (four grabs, $1,117; their camera). Hurt at 61% of the scene: he runs, the bag holds 36% ($364 of $1,005). A shot in the store before any demand: he runs to their back-room spot and cowers; the till can be emptied meanwhile. Shot dead by the player: 3 stars.
- `snippets/robbery_refusals.lua`: 19 checks, none failing (unarmed reports, a store far away, junk values, bag early / twice, till while a bag exists; a client claiming to shout flat out still took 13.9 s, their top speed being 12.6 s).
- Their "shout" drains fast (0.4 a second), so a single shot is a boost of under a second; only steady shouting keeps him quick. That is their tuning, kept.
- Not checkable from here: real aiming, real shots landing near him, the E key and the mic (the dev hooks stand in), and anything with a second player.

**M3 done (safe code, lying, hidden gun, search).** `server/extras.lua` rolls once per robbery whether he is armed (their roll) and whether he knows the safe code and will lie about it (ours); `client/extras.lua` has the prompts, the note-writing (a notepad scenario), the clerk drawing, and the search. `qbx_storerobbery` keeps the safes: its register lockpicking is switched off while `pd_robbery` runs and it gained the export `PdSafeNote(safe, fake)`. Each branch was forced with `pd_robbery_roll <post> ...` and driven with `drive.py`:
- honest: aiming + E (dev: `demand`) → he writes, a Sticky Note "Safe Code: 5062 / 24/7, Strawberry" arrives (the real code of that safe); asked again: "already gave it".
- liar: "doesn't know" → a shot near him → asked again he writes the real code. False-note liar: a note with a wrong code → shouted at after answering → the real one.
- clueless: "doesn't know"; intimidated, he bolted on the second shot (25% a time).
- armed: he drew within a few seconds of the aim dropping (pistol), and fights from the back room if he ran with it. Dry-firing makes any clerk fight. Searched first (stand next to him, E; dev: `near` + `search`), the gun is the player's and he stays put.
- A fighting clerk is in a group that hates players and likes cops (as theirs): in the game's plain "hates player" group the police who came for the robbery shot him.
- Refused as they should be: search from the customer side, a second search, ending a search never started, demanding from a dead clerk.
- The test menu's three store entries describe the new flow (`pd_core/shared/testfeatures.lua`), "Reset robbery cooldowns" restarts `pd_robbery` too, and the vMenu `[Test]` teleports were renamed to match.
- Not checked: opening a safe with the note (qbx's own keypad, unchanged), the wallet cash of a search (a 50% roll that missed both times), real key presses.

**M4 done (clothes shops).** `rockstar_clothes.py` runs their `GET_CLOTHES_SHOP_DATA` for the 14 shops (assistant model and spot, turned to each shop by their own alignment); the till and a place for the bag were measured in the game once per kind of shop, in the assistant's own frame (`CLOTHES_LAYOUT` in `robrules.py`), and `build.py` writes them as posts 21-34. Shops without their till scene share one plain flow (`Rob.hasScene` is false): she walks to the till and empties it with the hands-in-the-drawer loop, the bag is put on the counter, hands up; frightened off she cowers where she is (their `MAKE_SHOP_STAFF_COWER`).
- Different from the plan: aiming is the demand here too, as in the stores (the plan had hands up first, then E). One rule for every shop.
- Checked: `shopcheck.py 21..34` (all 14 behind their counters); a hold-up in each kind of shop with the bag on the counter (Discount Store, Suburban, Ponsonbys); the bag paid $810 (half a store's roll); a shot before any demand made her cower and the till gave $460 by hand; never armed (`rolls`: armed=False even on a streak); `pd_clothing:enter` answered "There is nobody to serve you." during the hold-up and let the player in again after the reopen.
- The Ponsonbys desk has a terminal instead of a till; she goes to that.

**M5 done (gun shops).** Posts 35-45 are the 11 Ammu-Nations: the clerk's model and spot come from `pd_guns/data/shops.tsv` (Rockstar's, via `tools/guns`), the till and a place for the bag were measured once (`GUNS_LAYOUT`; both interiors measure alike). The clerk is now `pd_robbery`'s shared ped; `pd_guns/client/clerk.lua` only gives him his manner (idle animations, greeting, remarks) while he is serving, through the client export `clerkAt`, and still makes its own invincible clerk when `pd_robbery` isn't running.
- Higher risk, as asked: half the time he goes for his assault shotgun the moment he is aimed at (their gun clerk's combat set-up); of the rest, 80% draw once nobody is aiming. Three times a store's cash, 3 stars at least.
- Checked: `shopcheck.py 35..45`; `pd_guns` greets and idles on the shared clerk and its wall still opens; forced `gives armed`: till emptied, hands up, $3,666 in the bag, shotgun out 4 s after the aim dropped; forced `fights`: shotgun at once; `pd_guns:enter` answered "There is nobody to serve you." meanwhile. The stores' 19 refusal checks still pass.
- Found on the way: natives answer `1`, not `true`, in this runtime (an `== true` test on one silently failed); a bag whose registration reached the server before the object did was never removed, so every client now also clears a taken bag, and anything left of a scene once the post is idle.

**M6 done (docs and tests).** `CLAUDE.md` has the `pd_robbery` section, the edits to stock files and the known limits. `snippets/robbery_refusals_extras.lua` adds 21 checks on the safe code and the search (none failing; the search also paid a $119 wallet): no code while idle or emptying, none for somebody not aiming or unarmed, one note only, "already" on asking again, no search from the customer side, none ended at once, none twice.

**Left for a person at the keyboard:** real aiming, shots, dry-fire, the E prompts and the mic (everything was driven through the dev hooks, which send what those would); opening a safe with a note; and anything with two players (control of the clerk changing hands mid-scene, two robbers, what a client that walks in half way sees).

**Numbers worth a second look** (all in `robrules.py`, rebuilt with `build.py`): the 10-minute cooldown (Rockstar's is 2), 70% of clerks knowing the code and 40% of those lying, the clothes (x0.5) and gun shop (x3) cash, the gun clerk's 50% / 80% odds.

## After the first play-test

Joe's notes, and what was changed for each:

- **"The police response is too big and too fast."** Their two scripts differ: Online reports the crime the moment a gun is aimed (2 / 3 / 4 stars) but holds the police back 18-28 s (`SET_LAW_RESPONSE_DELAY_OVERRIDE`); story mode gives 1 star, and only once the bag is on the counter. Ours had Online's stars with no delay at all. Now nobody is wanted until the police hear of it (`raiseAlarm`): a quiet hold-up in an empty store is reported when the robbers leave (15 m) or linger a minute; an unsilenced shot, a bystander, a clerk who fights or has run report it at once; a clerk who watched somebody stand about with a weapon out for 4 s reports it at once and the police come in half the time. Stars are 1 / 2 / 3 by stores in a row, +1 for loud shots, 3 at least for a dead clerk, 2 at least at a gun shop, and the police set off after their 18-28 s. Checked: no stars during a quiet hold-up and 1 on walking out; `suspicious` with a 12 s delay; a silenced shot raised nothing and a loud one did (+1 star); with one star and no delay police appeared after 15 s, with a 25 s delay none had after 23 s (`snippets/robbery_cop_delay.lua`).
- **"After the player dies the store should be reset."** A robbed store is put back as soon as every player is 30 m away for 5 s (died or left), not after ten minutes. To keep that from being a money tap, the till now fills up again over those ten minutes: robbed again after four, it held 45% of its roll. Checked: killed mid-robbery, the player respawned at the PD with no stars and the store was idle with a fresh clerk seconds later.
- **"Play the correct sound effects for emptying the register."** The till's sounds are in the audio bank `SCRIPT\MARKET_CASH_REGISTER`, which their script requests in a store and ours never did. It is requested near any post now (the request answers true); whether it sounds right needs ears.
- **"Don't show the prompt to buy weapons if it's not possible."** `pd_guns` and `pd_clothing` hide their "press E" prompt while the clerk isn't serving (new client export `servingAt`). Checked by photo at a gun shop before and during a hold-up.
- **"While searching, the weapon is still in the hand."** It is put away for the search and taken out again after. Checked.
- Also: three natives FiveM only has by hash (`0xB45EFF719D8427A6`, `0x0032A6DBA562C518`, `0x4669B3ED80F24B4E`); a shot that kills the clerk is still reported (the claim used to be dropped because he was already dead). Both refusal tests still pass (19 and 21).

## The shops play-test (2026-11-29)

Joe's list (ROADMAP.md section 3, "Shops"), and what was done for each (details in `CLAUDE.md`):

- **"The person emptying the till isn't always in the right spot ... no opening the till, and the till doesn't actually open."** Every shop with a till now plays Rockstar's own till scene on the till the map has there (the clothes shops, Ammu-Nations, tattoo parlours, barbers, the salon, the mask stall; the Ponsonbys get a till on the desk, Joe's choice), with a second scene for the till where its counter isn't at a store's height. The drawer opens and stays open.
- **"He sprinted to the till, a walk would be better."** Rockstar's shop staff walk (`PEDMOVEBLENDRATIO_WALK`, their own walk), round the counter on the navmesh: 1.5-1.7 m/s, was 2.1-2.8.
- **"Most the registers still can't be manually robbed."** The tills are found on the map in each shop's region (pd_core's `shared/regions.lua`), every one robbable by hand during a hold-up; the hand-made second-till list went. The clerk steps out of the aisle for a robber (Joe's choice). The prompt key was `INPUT_PICKUP` (LB on a pad): now their `INPUT_CONTEXT`.
- **"When robbing a till yourself, should it not open?"** It springs open as the hands reach it.
- Checked: `tools/playtest/rob_sweep.py` over all 59 posts, and recorded visits as a player (`tools/playtest/rob_visit.py`) at a 24/7, a clothes shop, the Ponsonbys, the mask stall, an Ammu-Nation, two tattoo parlours' layouts, a barber and the salon.
