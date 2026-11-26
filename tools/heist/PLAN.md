# Plan: GTA Online's 2015 heists (pd_mission + pd_heist)

The full plan Joe approved on 2026-11-20 is in the session plan file; this file tracks where it stands.

**Goal:** The Fleeca Job, Prison Break, Humane Labs Raid, Series A Funding and The Pacific Standard Job, with every setup and finale.
- built from Rockstar's script source, with the Single Player Heists mod's data only where needed
- playable by several players or with bots in any role
- each run in its own routing bucket

## Joe's decisions
- **Starting:** Online's way. You need a high-end apartment. Lester calls in Online's order. You plan at the heist room board and invite the crew into the apartment.
- **Wanted:** the stars stay hidden. The objective text says "Lose the cops" when Online's would.
- **Bots:** they can fill any role, and they carry out the same mission rules players follow.
- **Mission data:** the game's offline copies first, then an anonymous fetch from Rockstar's cloud (needs a permission rule from Joe), hand-built only for what's left.

## Status
- **M0 (probes): done.** The second client has not joined yet (see "Second client" below). Results below.
- **A Windows restart was needed (2026-11-20):** after a kill of both game copies, their two processes stayed half-dead (one thread each, nothing ends them), every FiveM launch failed with "Failed to initialize LinkProtocolIPC, master is already initialized", and the desktop's mouse froze. Joe restarted the PC; the game runs again.
- **Mission data: done.** All 33 of Rockstar's mission files are in `raw/cloud/missions/` (see "Data outcome").
- **M1 (The Fleeca Job):**
  - **M1.1 (the converter): done** (2026-11-20). `fmmc.py convert --all` runs their loader and saver on all 33 files: `missions/<root id>.json.gz` and `report.md`. No type mismatches; every value their saver writes back differently is one of their own conversions; every file key the loader leaves alone has its reason (see `tools/heist/CLAUDE.md`). It covers every heist, not just Fleeca.
  - **M1.2 (their heist data): done** (2026-11-20): `rs_heists.json` holds the order, Lester's calls and delays, fees, takes, mocaps, setups with their variant groups, and the payout grid for all 33 missions. Every number checked matches GTA Online (see `tools/heist/CLAUDE.md`).
  - **M1.3 (the engine core): done** (2026-11-20).
    - `build.py` writes `pd_mission`'s data for all 33 missions.
    - `pd_mission` runs their rules on the server: runs in routing buckets 23000-23999, entities spawned and cleaned up by rule, go to / get and deliver / kill and every drop-off type the Fleeca setups use, objective timers, and the HUD (objective text, blips with GPS, coronas, the end message).
    - Test menu entry: Heists > "Heist mission, solo (engine test)".
    - Verified live, solo: Scope Out (13 rules) and Kuruma (6 rules) both pass.
    - Not verified: the finale (it needs the minigames, M1.6), and two players on one run (no second client).
  - **M1.4 (lives and respawn): first part passes in game** (2026-11-20). Lives as theirs (`server/lives.lua`), pd_core's respawn hold, the respawn near where the player fell, the lives bar. Scope Out on Normal (respawn, then fail) and Kuruma on Hard (fail at once) run as expected. Still to do in M1.4: checkpoints, quick restart, spectating.
  - **M1.8, the first piece: the payout** (`pd_heist/server/payout.lua`), checked on the server against all 2,697 of their answers.
  - **Coverage** (`coverage.md`): what all 33 missions need from the engine. Not built: protect, leave location, object get-and-deliver, minigames, capture, crowd control, get masks, photo, the property drop-off, and nearly all rule, ped and vehicle settings.
  - **Two players on one run: passes** (2026-11-20, see `tools/heist/CLAUDE.md`). Members now start 1.5 m apart (they stood on one spot).
  - **Teams and the finale's bank section** (2026-11-20, part of M1.6): teams, one team's progress moving another on, protect, leave location, masks, cameras, crowd control (no fear meter) and a hold standing in for the drill. Two players on two teams ran the Fleeca finale from Lester's factory to leaving the vault.
  - **M1.5 (police per rule) and the finale's getaway** (2026-11-20): suppress, set / add / force, can't-lose and "Lose the Cops"; the Kuruma delivered to a hovering Cargobob. Two players passed the Fleeca finale (the second half in a run skipped ahead to the getaway).
  - **M1.8, the planning room** (2026-11-20): `pd_heist` keeps progress per character, offers the next heist (Lester's call since 2026-11-20), launches setups and the finale from the apartment (a menu stands in for the board) and pays. Solo-tested for the Fleeca Job.
  - **More rule types for the other heists** (2026-11-20): enemies that fight once provoked, carried objects, the apartment drop-off, capture, a stand-in for the photo. 4 of the 20 objective types in use are still stand-ins or unbuilt (`coverage.md`).
  - **M1.4, the rest** (2026-11-20): checkpoints and the leader's retry after a fail. Spectating is not built.
  - **The Fleeca finale as theirs** (2026-11-20/21): the mission doors (the vault door swung open), the vault drill (their scenes, heat, pins and the box out), the missions' dialogue triggers (725 over the 33 missions: Lester's lines, help texts), the phone hack they start with their circuit game (its six boards asked of their code: `circuit.py`), Lester's offer and his word after a finale as phone calls (pd_phone gained incoming calls), helicopter pilots flying their routes, the Cargobob lifting the Kuruma, and the missions' end cutscenes (`MPH_TUT_EXT` played after the pass). Each tested live solo (see `tools/heist/CLAUDE.md`). The sweep of all 33 missions after this was clean (2026-11-21: 33 passed, nothing not made, no script errors on server or client).
  - **Two players on the finale with the new pieces** (2026-11-21): covered in parts. Unskipped from the start to the drill. From the bank to the end cutscene with the skip. The hack went to the passenger. Each game saw the other's mask and the drill's objects. Both were in the end cutscene and came back apart.
    - **Fixed on the way:** the unarmed bank staff fighting the crew after the alarm (they cower), the Cargobob flying into the ground past the bridge (their heli heights), the wanted level left after a run (cleared as theirs), and both players stood on one spot after the cutscene.
    - **Fixed after it, the same day:**
      - Their mission-critical entities fail the run when lost. A destroyed Cargobob failed it with "Vehicle destroyed".
      - The end cutscene starts on the server's go once every member has it loaded: two games 9 ms apart.
      - Retry tested with two players.
    - **Still open:** an unbroken start-to-pass run. The AI driver now reaches the pick-up, but it can't leave the road for the field the Cargobob waits over. It needs a person driving.
  - **M1.7 (bots), the first version** (2026-11-21; Joe: "Ours needs to be elite"): `pd_mission/server/bots.lua` (the brain) and `client/bots.lua` (the body), see "Bots" in `tools/heist/CLAUDE.md`. A bot is crew in every rule check and plays its team's rules from the same tables. Its in-world skills: ride, drive (road, then straight at an off-road target), yield the wheel, hack, mask, cameras, crowd control, drill, fight, deliver, travel off-screen. Tested live solo with one bot:
    - **The Fleeca finale, the bot on team 1:** the bot took the Kuruma's wheel and waited for the player; it moved over when the player came to the driver door. It played the phone hack (30 s), masked up, walked into the bank and shot all four cameras. It held the witnesses while the player drilled.
    - **The Fleeca getaway, the bot driving the player:** 4 km from the factory through traffic and police to the pick-up, then straight across the field under the Cargobob. The car was lifted, the run **passed**, and the end cutscene played.
    - **Off-screen travel:** a bot 4 km from the only player (no collision there) hopped the Kuruma along the roads to the bank in 3.5 minutes, then walked in.
    - **Scope Out, the bot on the player's team:** it collected Lester, got in his car with him, and waited for the player, who then took the wheel.
    - **A bot's death:** it cost its life (Scope Out: one each), and it came back in the player's car 8 s later.
    - **The rest of the Fleeca Job, the same day:** Scope Out launched from the planning board with real keys and passed with the bot driving every leg. Kuruma passed: the gang wasn't set off, the area drop-offs were driven, and the garage was reached. `fill` now fills each team to its crew size from their file. So all three Fleeca missions pass with one player and one bot (M1.7's first criterion).
    - **The Fleeca loose ends, the same day:**
      - A finale launched from the board with a bot paid the leader 70% ($140,875).
      - The end cutscene now dresses the crew as themselves (their streaming flags).
      - A player leaving a two-player run is replaced by a bot.
      - **The real planning board** replaced the menu (`pd_heist/client/board.lua`): their `heist_mp` movie on the wall, filled with their calls as the setup board and the finale board, with their highlight, keys, help and launch, at their camera spot.
    - **The finale board, 2026-11-22:** "The Plan" lists the highlighted crew member's tasks, with their numbered notes pinned on the map.
    - **The boards, 2026-11-22:** the setups' photos (Rockstar's own, fetched with Joe's OK), the setup board's map, and the crew's portraits (a bot's as it will look on the run).
    - **Bots alone, 2026-11-22** (M1.7's check, "bot-only runs pass 3/3"): a dev watcher lets the bots play every role with no player on the run (`drive.py botrun`, `client/watch.lua`). Scope Out, Kuruma and the finale each passed 3 of 3 (`botrun.md`), after the dozen fixes to the bots it found (`tools/heist/CLAUDE.md` "Bots alone").
    - **Warnings and Auto, 2026-11-22 (Joe's ask):** the board warns where a bot would play a role bots can't do yet (flying, guarding), and its Bots setting has Auto: a team of bots far from every player is simulated (`tools/heist/CLAUDE.md` "Bots: Auto"). With Auto, a bot "flies" the Prison Break plane as long as nobody watches.
    - **Not done yet:** role and cut changes, a bot alone on a team that has to fly or kill a gang (near a player; Auto covers it away from them).
  - **Next:** bots for the other heists' roles (flying, protect and escort, the minigames as theirs); peds walking and driving their routes and their ped brain (aggro, cover); the other minigames (thermite, sync lock, cash grab, the hacking computer); crowd control's fear meter; mid-mission mocaps and the apartment intro cutscenes; the real planning board (their scaleform); spectating.
- **M2 (The Prison Break): started 2026-11-22**, following "Bringing up the next heist" in `tools/heist/CLAUDE.md`.
  - **Step 1, what its missions need:** the sweep of its six missions was clean (every rule steps through, nothing not made, no script errors), so what's missing is behaviour:
    - their ped brain: nearly every ped has a route (the Wet Work prosecutors and Popov, the prison bus and its escort, the Vagos reinforcements, Rashkovsky, the prison guards), and only helicopter pilots flew theirs;
    - the Station's container lock, shot off to free the Casco (their `PROCESS_BLOW_OPEN_DOOR` on `PROP_CONTAINER_LD`, the doors and lock `CREATE_AND_ATTACH_CRATE_DOORS` makes), and its mid-mission mocap of the Casco driven off the ship;
    - mission pilots in planes (the finale's Lazer), and bots that fly (the Plane setup's pilot, the finale's Pilot and the Buzzard), protect and escort;
    - the finale's mid-mission cutscenes.
  - **The ped brain: built 2026-11-22** (`server/brain.lua`, `client/brain.lua`; "The ped brain" in `tools/heist/CLAUDE.md`), with their arrival results (a ped's route ending fails a team or moves it on). On the way: an object or ped GO_TO now uses the entity's own goto range (an object with none is picked up), `ON_COLLECTION` spawns at the rule's midpoint as theirs, and a lose-the-cops rule that gives no stars ends at once. Tested on Wet Work's sniper team (both the fail and the pass) and the Bus setup.
  - **The container: built 2026-11-22** (`client/container.lua`): the lock shot off (by a player, or a bot through its owner), the doors swung open, the Casco freed. Tested solo. Their mocap of the Casco driven out is not built (a fade).
  - **Regression:** the Fleeca bots-alone runs passed 3 of 3 with the brain in (Scope Out 12.3 min, Kuruma 5.1, the finale 8.6); Kuruma passed again after the brain fix (4.9 min, no script errors), and all three again after the flying work (Scope Out, Kuruma 4.3 min, the finale 9.2) and after the ground team's fight (2026-11-23: Scope Out 12.5, Kuruma 5.6, the finale 9.2, no bot deaths; the finale once stuck at its start before the 200 m rule in "The start"), and after the Plane setup's last fixes (2026-11-23: Scope Out 16.3, Kuruma 3.6, the finale 8.9), and after the mission pilots, the ground protect and the stuck-hop and boarding fixes (2026-11-23: Scope Out 11.4, the finale 10.1, the Plane setup 6.5; Kuruma once timed out with its driver unable to finish the rule 2 drop-off, then passed in 4.0. One Plane run before those fixes timed out with four of the last wave's Vagos never killed and a bot on one fight for 21 minutes, not seen since). After Wet Work's fixes and the stalls they turned up (2026-11-24: the pond, the Kuruma held where it is placed, the car park's ways of driving and its ground level, the big drop-off area, getting in, the Velum's taxi, the Alamo Sea's edge and the fight's ground): Kuruma 5 of 5 (3.3-6.3 min), Scope Out 12.5, the finale 10.0, the Plane setup 2 of 3 (12.6, 6.8; the third failed at 4.2 min with a crew member killed in the Vagos camp's opening gunfight, as one run had before the fight change).
  - **Flying bots: built 2026-11-22** (`client/flight.lua`; "Flying" in `tools/heist/CLAUDE.md`): planes take off, cruise, line up on their runways (LSIA, Sandy Shores, McKenzie), land and taxi in by script (the game's own taxiing doesn't move a plane here); helicopters fly over and land, or escort a vehicle they protect. Tested alone: the Velum from McKenzie's hangar into the LSIA hangar drop-off (481 s, undamaged), the Buzzard to a landing at Sandy Shores. In the Plane setup's bots' runs the pilot bot took the Velum out of the hangar, up and south every time, but a Velum shot up on the ground before take-off (engine 194-419) lost power on the way: once into the hills, once down on Del Perro pier. Delivering it in a run waits on the ground team protecting it. The board no longer warns that bots can't fly.
  - **Found in the Plane setup's bots' runs:** the ground team (three bots against some fifty Vagos and their reinforcements) dies within two minutes on Normal; a dev loop killing the Vagos let the run go on, and then they died of falls leaving McKenzie Field: off-screen travel off the roads lifted them 0.3 m a step into the air (fixed). A shot-up Velum flew into the hills west of Vinewood (the cruise is higher now).
  - **The ground team's fight: fixed 2026-11-22** ("What the Plane setup found" in `tools/heist/CLAUDE.md`): their ped setup (accuracy, health) for the Vagos; the crews at their team start; bots fighting the nearest enemy together from cover, holding their ground, hanging back 60 m from hands-on work among enemies; a fight no longer restarted each time its target moves; arrival held where the bot stands; long walks in navmesh legs (GTA's go-anywhere task warped them into the camp); a crew car for a bot-only team; out of sinking cars, off-screen hops and walks kept out of the Alamo Sea; the landing stopping short of the runway's end and a clear runway for take-off; GTA choosing whom a bot shoots, with a player's aim; fire held while the pilot sneaks in; a grounded aircraft left alone under fire; enemies on their way waited for; the watcher staying with the fight. In the bots' runs since, the pilot delivers the Velum to the LSIA hangar in most runs, and the ground team clears the first wave of nineteen Vagos in about two minutes and holds the field for up to ten.
  - **The Plane setup passes with bots alone on Normal: 2026-11-23** ("What the Plane setup found" in `tools/heist/CLAUDE.md`, from "Out of the water first" on): mission enemies engage at Rockstar's 299 m (the reinforcements sat idle 200-400 m out at our 120); mission peds stop and get out at their route's end (they circled the camp in their cars); no lift in a car with strangers in it or no seat for the bot; out of the water, and round what blocks a walk, on-screen and in the off-screen hops; cars given up when wedged or wrecked; engine off in a parked aircraft. First pass after about twenty failed runs, then 2 of 3, 2 of 3, 0 of 3, 2 of 3, and 3 of 3 in the last batch (9.0, 7.4, 10.4 min).
  - **Mid-mission mocaps: built 2026-11-23** ("Mid-mission mocaps" in `tools/heist/CLAUDE.md`): a cutscene rule that names a mocap plays it for the team's players together, with their end warps (a seat in a mission vehicle, or a place), and the Station's Casco special case (the deck camera, the held controls, the push off the ship's edge). Both of the Station's played through solo with a bot; the Fleeca finale's end cutscene played whole after the shared code changed. The other missions' mocaps are built but not played yet.
  - **Mission pilots: built 2026-11-23** ("Mission pilots defending or attacking" in `tools/heist/CLAUDE.md`): their defend / attack body for a pilot (the chase past 298 m, combat with the vehicle's weapons within it, the crash when the controls are shot out), aircraft with a pilot owned from 12 km, and their flight off-screen. The finale's Lazer, tested alone, takes off, catches the Velum and fights it.
  - **Protecting on the ground: built 2026-11-23** ("Protect a vehicle or a ped on the ground" in `tools/heist/CLAUDE.md`): a bot rides in what it protects, fights what threatens it, follows a vehicle someone else drives in a car of its own, guards anything else. The Station's ground team escorted the Casco from the docks through the city for six minutes.
  - **Wet Work, Popov's side: passed 2026-11-23** (player on the mansion team, bots on Auto; "What Wet Work's mansion side found" in `tools/heist/CLAUDE.md`), after six fixes to the bots (start points, arrival heights, two places on a rule, out of the car off-screen, their own team first, leaving an area).
  - **Played with a player and real input, 2026-11-24** ("Played with a player and real input" in `tools/heist/CLAUDE.md`): the Bus setup and the Plane setup (ground team) passed after three fixes (a grounded helicopter held as if in the air, bots in a wreck on escape, an off-screen aircraft held over its drop-off). The Station's team 0 is blocked by the run-wide alarm.
  - **The alarm per ped, 2026-11-24** ("Mission enemies" in `tools/heist/CLAUDE.md`), and **the Station and the finale played with real input** ("Played with a player and real input"): the Station passed (team 0 with a player, the ship team on Auto); the finale's team 0 was played from the bus to leading Rashkovsky out of the prison, the flight not yet. On the way: the mocaps no longer leave the player's ped unsimulated (`NETWORK_SET_IN_MP_CUTSCENE` dropped), cleanup keeps what a team's rules still use, the stand-off ends after 60 s, a simulated kill removes its target, and bots: own team's lifts, out-and-round when a shuffle fails, arrival level with the place, off-screen steps kept to the ground. Regression after it: Fleeca's finale passed (9.9 min); the Plane setup fell to 1 of 3 on a pond's edge and a fight with no one in sight, both fixed, then 3 of 3 (5.4-8.9 min).
  - **The finale passed with a player as the pilot, 2026-11-25/26** ("Played with a player and real input" in `tools/heist/CLAUDE.md`): the Velum boarded with a real F, the landing at Sandy Shores, the jump (`MPH_PRI_FIN_MCS2` built: everyone out with a chute, the plane taken away), the beach and the Buzzard, every team done. On the way: Auto's boarding (only a stopped vehicle, seated by the ped's owner, the bots seated for a simulated "get in"), a collected ped kept in a player's vehicle, bots kept out of another team's aircraft and the Buzzard's pilot to its helicopter, a simulated kill no longer deleting the bot driving the target, and a driver no longer waiting for those it is flying to.
  - **Bots alone on Auto, 2026-11-26** ("Bots alone" in `tools/heist/CLAUDE.md`): Fleeca's three passed again (no deaths); the Prison Break's Bus, Station and one Wet Work 3/3, the Plane 2/3, the other Wet Work 1/3, the finale 0/3. Fixed on the way: Lester's seat, the Velum let go in the air, the Station's crane fall and its protect deadlock (a cleaned-up entity no longer an objective). Every failure left is a fight the bots lost on Normal's pooled lives (McKenzie Field, the mansion's guards, and the finale's NOOSE in the prison yard, where the ground crew or Rashkovsky died 2.7 minutes in every run).
  - **The bots' fights, 2026-11-26 (later)** (Joe: armour as many times as a player could, a little hardier, cover and smart fighting): each bot carries a fully stocked Online player's kit (ten of each of the five armours, the snacks) and uses it as a player does, has 400 health, fights from cover without advancing, flanking or chasing, isn't knocked down by bullets, falls back to heal when badly hurt, and shoots first at whoever threatens a friend the crew must bring (Rashkovsky); mission peds now get their file's no-crits and proof flags. The NOOSE yard was cleared with no bot dying in every finale that reached it. Then about twenty Auto and off-screen faults of the finale and the Plane setup, fixed one at a time (`tools/heist/CLAUDE.md`, "The bots' fights and the finale on Auto"). Bots alone, Normal, Auto: the finale passed 4 times, the Bus, Station and both Wet Works passed with no deaths, the Plane setup 1 of 3 (its two Velum losses fixed, the second fix not yet run), Fleeca's Kuruma and finale passed.
  - **The remaining faults, 2026-11-26 (evening)** (Joe: sort all the remaining issues; `tools/heist/CLAUDE.md`, "The bots' fights and the finale on Auto", from "The watcher took the wanted stars" on): each failed bots-alone run traced (the Velum and every mission aircraft every 500 ms, then the Velum's tasks and who damaged it) and fixed. The ones that mattered most: the parked Velum's flight task coming back the moment it was let go (their `CLEAR_PRIMARY_VEHICLE_TASK` now takes it away) and its creep into a hangar (a parked plane is frozen); the Buzzard guarding the parked Velum from over it, its guns held near it; team 0's rule 14 waiting for good on the watcher's stars; Rashkovsky shot at the prison gate (the gate cleared first, with a time limit, and a fight that gets nowhere moves closer, a walk that had never run: wrong task hash); the Plane setup's shot-up Velum floating past LSIA's runway and out to sea (a go-around, helped down the second time); a sunk mission vehicle counting as lost; Rashkovsky left standing off-screen with no path to walk (put by his collector's side, as bots travel); the jumpers' parachute task overtaken by their next act (all three fell without one); a simulated fight putting the bots in the air by its enemy up on a walkway; Rashkovsky shot off-screen by an enemy while the bots with him stood frozen (only players can hurt him there now); bots dying of falls; the bus blowing up under its driver; and the batch runner relaunching the game after FiveM's own crash (outside the batch's process tree). Final code, bots alone, Normal, Auto: the finale 2 of 2 (13.6 and 16.0 min, no bot deaths; every failed run before them showed a fault of its own, now fixed), the Plane setup 3 of 3 (10.8-11.3 min, no deaths, the shot-up Velum landing on its second try each time; the last run on the final code, the first two before its last fixes), Scope Out 1 of 1 (10.9 min, before the last fixes).
  - **Next for M2:** Auto, the boards and the pay (the finale's end cutscene and pay after a pass weren't checked); the bots' plane-on-the-ground handling with a player as a passenger or taking the controls from a parked bot (not tried).
- **Interpreter changes** (`tools/clothing/rscript.py`, shared): `BREAKLOOP` / `RELOOP`, `To`, declared array sizes and type names, `Struct.blank()`. Every tool's Rockstar step was re-run afterwards (`clothing` gloves m, hats f and toplegs m; `guns`, `robbery`, `tattoo`, `barber`, `phone`, `property` with its activities and transitions): all answers unchanged. Two things showed up that predate this work, both left as committed:
  - `tools/clothing/toplegs_m.json` is stale. The same run with the old interpreter gives the same new answer, which adds the refusals for trousers 202-234 (newer than build 3258, and not sold).
  - `tools/robbery/rockstar.py` writes `rs_holdups.json` with `write_text`, so a re-run turns every line ending into CRLF (same content).

## M0 results (2026-11-20, build 3889)

### Offline copies: closed
FiveM blocks the whole data-file native family. `DATAFILE_LOAD_OFFLINE_UGC`, `..._FOR_ADDITIONAL_DATA_FILE`, `DATAFILE_GET_FILE_DICT`, `DATAFILE_CREATE`, `DATAFILE_DELETE` and `DATAFILE_SELECT_ACTIVE_FILE` all fail with "native is blocked" (`tools/fivem/snippets/heist_ugc_probe.lua`). The controls, which are files known to ship, failed the same way, so it's the native that's blocked, not missing files. The game can't load its offline mission copies for us.

The only other offline route is reading `update.rpf` (`common/data/ugc/`) directly. That needs CodeWalker, or our own RPF reader with the game's decryption keys. A third-party write-up says only 16 full creator missions ship there, so the 2015 heists probably don't. Not pursued unless the cloud fails.

### Candidate IDs
`python tools/heist/probe.py ids` lists 74 candidate content IDs from Rockstar's source, from four places:
- the finales
- the setup tables
- `GET_ROOT_CONTENT_ID_FOR_PLANNING_MISSION`, whose comments hold a second ID for each setup, probably the published content ID
- `net_heists_hardcoded.sch`

These are what the cloud step will resolve.

### Bucket probe: a heist bucket is a working world
Run with `snippets/heist_bucket_probe.lua` on the server and `heist_bucket_client.lua` on the client, in bucket 23999:
- **Ambient life:** comes back within seconds: 13 peds and 26 vehicles 8 s after entering, against 29 and 70 in bucket 0.
- **Police:** 3 stars brought 11 police and 11 police cars within 200 m in 25 s. Dispatch works in a non-zero bucket.
- **Server peds and ownership:** server-made peds in the bucket:

  | Ped | Distance | Culling radius | Owner |
  |---|---|---|---|
  | NEAR | 250 m | default | player |
  | FAR | 560 m | default | **none (-1)**, for the whole test |
  | FARCULL | 560 m | `SetEntityDistanceCullingRadius(ped, 2000)` | player, at once |

  So mission entities and bots stay simulated at range with a culling radius, as the plan assumed.

### Mocap probe: heist cutscenes take our peds
`snippets/heist_mocap_probe.lua` played `MPH_TUT_INT` (74.3 s) with the player's local `ClonePed` registered as `MP_1` and a freemode stand-in as `MP_2`. These are Rockstar's registrations: `CU_ANIMATE_EXISTING_SCRIPT_ENTITY` with flags 67, and `MP_3`/`MP_4` empty with `CU_DONT_ANIMATE_ENTITY`. Lester appears by himself. It started, played and ended cleanly, and the peds were removed.

Without `SET_CUTSCENE_ORIGIN` it plays at its authored spot (camera around -25, -603, 100, by 4 Integrity Way), in a void, because that interior isn't loaded. M1 plays it in the leader's apartment with the origin from `Move_Heist_Cutscene_To_Heist_Apartment`, and the playback list per apartment kind, as Rockstar does.

### Board probe: the planning-board movies draw in place
`snippets/heist_board_probe.lua` follows their `MAINTAIN_HEIST_BACKGROUND_BOARD` call: `DRAW_SCALEFORM_MOVIE_3D`, scale <<1,1,1>>, world size <<4.025, 2.3, 1>> for the board and <<3.815, 2.27, 1>> for the map, rotation <<180, -180, 0>>. Positions are elements 142 and 143 of the high-end base shell, which match property 1's `house.heistplanning` and `tools/property/raw/elements.json`.

In property 1's heist room, `heist_pre` (the pinned background board) and `heistmap_mp` (the blueprint map) appear where they belong on the wall, which is blank without them. No missed frames. (Corrected 2026-11-21: `heist_pre` is only their background clutter for when no heist is on; the planning board, setups and finale both, is `heist_mp`: see `pd_heist`'s board in `tools/heist/CLAUDE.md`.)

### Second client: possible, not run
`FiveM.exe -cl2 +connect localhost:30120` starts a second instance with its own profile.
1. On its first start it asks for the GTA V Legacy folder, because it found only GTA V Enhanced. Given `G:\Steam\steamapps\common\Grand Theft Auto V\GTA5.exe` (the main profile's `IVPath`), it starts its own game process.
2. It then stops at FiveM's Terms of Service ("Creator Platform License Agreement", with "I Accept"). Behind other windows this looks like the known INIT_CORE hang, because the log stops at "Done running INIT_CORE init functions!".

Joe asked for the terms to be accepted (2026-11-20), and they were, with `tools/fivem/desk.py` (the computer-use prompt comes back denied while he is away).
3. The launcher then needs "Connect to ... on LAN" clicked (`+connect` did nothing on that first run).
4. qbx_core refused it: "Duplicate Rockstar License Found" (same licence as the main copy). `qbx_core/server/pd_devlicense.lua` (dev only, `STOCK.md`) now reads a second copy's licence with its last character changed to `z`.
5. **Works** (2026-11-20): `FiveM.exe -cl2 fivem://connect/localhost:30120` joins by itself (no launcher click), as its own player with its own character.

## Data outcome
| Missions | Route |
|---|---|
| All 26 (5 finales, 21 setups) | Offline: **blocked in FiveM**. **Cloud: all found** (33 files, see below). Hand-built: not needed |

### Cloud (2026-11-20): every heist mission is still published
`tools/heist/cloud.py` (anonymous: no sign-in, no cookies, one request a second; Joe's permission rule is in `.claude/settings.local.json`, gitignored):
- **`resolve`:** asks `scapi.rockstargames.com/ugc/mission/details?title=gtav&contentId=ID` (headers `X-Requested-With`, `X-AMC`) about every candidate ID. 65 of the 74 resolved. The 9 that didn't are IDs that never existed (error 2004.109, mostly commented-out lines) or aren't IDs (5001.154: `sMissionHeaderVarsBlank`, and `IfUWqLSgyEapZzki83NBL`, a comment cut one character short).
  - The answer names the **published copy** (`content.id`), which differs from the root ID in Rockstar's source. Its image URL gives the file's folder: `prod.cloud.rockstargames.com/ugc/gta5mission/<4 digits>/<published id>/`.
  - It also carries the job page's map preview (`content.data.mission`: the sections with 2D positions only), not the mission.
  - **Every copy is the PS3 one** (`platform: "ps3"`, created February-March 2015). The API ignores `&platform=pc`, and its search lists each Rockstar job once, on a mixed platform. The PC copies can't be had this way. The content should match (heists launched on PS3 first and PC got them at launch), but anything Rockstar changed only on later copies is missing.
- **`list`:** HEAD requests (headers only) found the mission file at `0_0_en.json` (file 0, version 0, English) next to every image: **33 files, 2,980,573 bytes**, all `application/json`. Saved in `raw/cloud/list.json`.
- The 33 = the 5 finales + the 28 entries of `GET_ROOT_CONTENT_ID_FOR_PLANNING_MISSION` (`FMMC_Cloud_loader.sch` cases 0-27). Five setups have two or three entries: Key Codes (cases 2, 3), EMP (5, 6), Wet Work (17, 18), Trash Truck (20-22) and Bikers (23-25). Which one a run plays is for each heist's milestone to find in their source.
- **`fetch`:** saves each file byte for byte once it parses as JSON with a `mission` section, in `raw/cloud/missions/<published id>.json`. Joe OK'd the 33 downloads and they came down on 2026-11-20, all HTTP 200.

### Converted (M1.1)
`python -I tools/heist/fmmc.py convert --all`: see `tools/heist/CLAUDE.md` and `report.md`. Teams and rules per team, as their loader reads them: Fleeca 2 teams (11 and 13 rules), Prison Break 4 (17 / 14 / 17 / 14), Humane Labs 3 (15 / 15 / 17), Series A 2 (17 / 17), Pacific Standard 3 (11 / 10 / 6).

### What a mission file holds
Top level: `mission`, `meta` (the job page's summary: area names, vehicle models, the `mrule` rule-type list) and `debugOnlyVersion` (99). Every one of the 33 has the same 24 `mission` sections, the ones `PRAISE_MISSON_DATA` reads: `gen`, `rule`, `endcon`, `ene`, `veh`, `obj`, `goto`, `kill`, `prop`, `dprop`, `dhprop`, `door`, `cover`, `zone`, `weap`, `cuts`, `mocap`, `ddtrig`, `ddblip`, `vhrls`, `usj` and `dtmp`/`dtmp2`/`dtmp3`.

They are the real files, not previews. The Fleeca finale (`_T5Vz_ZV2kiIdfzRP3fJYQ`):
- `ene`: 35 peds, `veh`: 29 vehicles, `obj`: 10 objects, each with a 3D `loc` and `head`
- `gen`: 536 keys (min 2 players, 2 teams, the start point)
- `endcon`: 339 keys, the per-team rule data

## Next
M1.4: respawns, lives, spectate, checkpoints and quick restart (see "Status"). After that, as in the approved plan: M1.5 police, M1.6 the finale's specials and cutscenes, M1.7 bots, M1.8 Lester, the boards and the payout (`pd_heist`), M1.9 the playtest sweep.
