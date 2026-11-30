# Roadmap

What's next, in order. Joe asked for this on 2026-11-28 so nothing gets lost across context clears. `FUTURE.md` holds the long-term goals he has parked (not next steps); this file holds the work in hand.

Keep every item until it is done and checked in the game. When one is done, move it to "Done" with the date and the commit.

---

## 1. Vehicle damage that persists (next; Joe: "really crucial for this server, it wouldn't be the same without it")

**Goal:** an owned car keeps all its damage: scratches, dents, bullet holes, everything. It fits the "actions have consequences" theme: a car you crashed or got shot up stays that way until you pay to fix it. **Not started: Joe said don't build it yet.**

### How GTA V damage works (worked out 2026-11-28)
- **Two separate layers.** Health numbers decide whether the car works; deformation (dents) only changes how it looks.
- **The health numbers:**
  - engine health: 1000 down to -4000. It smokes when low and loses power; fire below 0; explodes at -4000. At 0 or below the car is "undriveable" (Rockstar's `IS_VEHICLE_DRIVEABLE`; pd_mission uses the same test).
  - petrol tank health: 1000 down to -1000. Leaks below about 700; fire below 0, then an explosion (how bullets blow cars up).
  - body health: 1000 to 0. Mostly a tally; it barely changes driving, and 0 doesn't destroy the car.
  - entity health: usually 1000; a poor guide for cars (the armoured Kuruma drove fine at 0).
  - Per-part states: each window (intact or smashed), each door, bonnet and boot (on or broken off), each tyre (fine, burst, on the rim), bumpers, lights; rotor health on helicopters.
- **How damage gets applied:** the engine does it. A collision, bullet or explosion gives an impact point, force and type; it takes away from the pools near the hit (front crash: engine; near the fuel cap: tank; everything: body), breaks parts past a threshold (windows, doors and bumpers are separate pieces of the model), and adds dents round the impact. Natives: `SetVehicleEngineHealth`, `SetVehicleBodyHealth`, `SetVehiclePetrolTankHealth`, `SmashVehicleWindow`, `SetVehicleDoorBroken`, `SetVehicleTyreBurst`, `SetVehicleDamage(veh, x, y, z, force, radius, ...)` (a dent at a point), `SetVehicleFixed` / `SetVehicleDeformationFixed`.
- **Multiplayer:** the game that owns the car simulates its damage and syncs the health numbers and part states. The server can read them (`GetVehicleEngineHealth` etc. on the server). Dents sync only roughly (as far as is known: a coarse damage level per side of the car, not the exact shape), so another player's crashed car can look a little different on your screen.
- **Dents** aren't health. As far as is publicly known, each car keeps a small deformation map, and the renderer bends the model by it. There is no native to read or set the whole map. `GetVehicleDeformationAtPos(veh, offset)` reads the dent at one point.
- **Scratches and scuffs** are drawn from the same damage as the dents, not stored separately.
- **Bullet holes are NOT synced state.** Each player's game sees the shot and draws the hole itself. A player who joins later, or a car that comes out of a garage, has no holes: there is no hole list anywhere to read. (Joe's point that other players see the damage is right for health, parts and rough dents, but not for holes.)
- **GTA itself saves no damage:** it lives on the car only while the car is in the world.

### What the project saves today
- `Garage.wear` in `pd_property/server/garage.lua` (about line 388), when a car goes into a garage. The server reads engine, body and tank health and the dirt level from the synced car. The driver's game reports smashed windows, missing doors and burst tyres (`lib.getVehicleProperties`). All of it goes into the car's props in `pd_property_vehicles`, and ox_lib's `setVehicleProperties` puts it back when the car comes out.
- **Not saved:** dents, scratches, bullet holes, bumpers, lights.
- **Not checked in the game:** whether the saved windows, doors and tyres really come back. Joe thinks the garage doesn't keep damage ("it doesn't right?"). Treat it as unverified until it has been checked.

### The plan (Joe agreed it sounds possible; build when he says)
1. **An F6 test-menu damage tool** (`pd_core/shared/testfeatures.lua` and the test menu's tools): break a door off (each door, bonnet, boot), smash a window, burst a tyre, dent a side, set engine, body and tank health, shoot holes. So Joe can test the saving by hand.
2. **Check the garage really keeps what it claims** (health, windows, doors, tyres) with that tool. Fix it if it doesn't.
3. **Dents:** when the car is saved, sample `GetVehicleDeformationAtPos` at a fixed set of points over the car's model box (a few dozen: the corners, the middle of each side, the roof, the bonnet, the boot). Store the vectors with the car's props. When it comes back, `SetVehicleDamage` at each point, read again, and repeat until the reading matches. Close, not exact: dents in the right places at about the right depth, not the same crumple. Community resources already do this.
4. **Scratches** should come back with the dents (same damage map). Check.
5. **Bumpers hanging or off, broken lights:** readable (natives like `IsVehicleBumperBrokenOff` and the headlight-damaged checks). Putting them back probably means a hard hit at the exact spot. Needs testing.
6. **Bullet holes:** record each hit while the car is out. The game that owns the car logs every bullet impact on it (the offset on the car and the direction it came from) and the list travels with the car. When the car comes back, fire a harmless script bullet (`ShootSingleBulletBetweenCoords`, no damage) at each saved spot from its direction, so the game makes the real hole again. A trick: prove it in the game first.
7. **Save whenever an owned car leaves the world,** not only in a garage: the owner logging off, the car being cleaned up from the street, the mechanic or Mors bringing it, impound, vehicle storage. Street cars nobody owns stay as GTA treats them.
8. Remove the "not dents" line from CLAUDE.md's known issues once dents persist.

---

## 2. A reworked police system (Joe, 2026-11-28; he will elaborate more later): not started

**Goal:** more realistic police, in the "actions have consequences" spirit, but still a bit cinematic in a chase. It must work smoothly with several players on the server. Joe's words are kept below; my suggestions are marked as such and are Joe's to accept or not.

### What the game does now (the starting point)
- GTA's own wanted levels, dispatch, the five-star cap, random cops, sirens: `pd_core/client/gta.lua` keeps max wanted 5 on.
- The stars and police radar blips are hidden (`pd_core/client/wanted.lua`); each client shares its level as the player state `pdWanted` (`pd_core/client/police.lua`).
- Cops in a vehicle can't drive-by below `copDrivebyMinWanted` (5, `pd_core/config.lua`), re-applied by whichever client owns each cop.
- pd_mission holds the max wanted level lower on heist rules with no police (`exports.pd_core:policeOverride`). Heists are sealed off from the real world (`tools/heist/PLAN.md` M3), so the heists keep Online's police whatever the real world does.

### Joe's spec (his words, grouped)
- **Crimes need a witness:** "i want crimes to have to be reported by some witness, and the severity of the reported crime will dictate the response."
- **The response by level** ("This is roughly similar to the current system right, so makes it easier and less room for bugs"):
  - 1 star: "an assault or fight might be a single car (1 star right) with no lethal force allowed unless escalated."
  - 2 stars: "a couple of police cars, not sure what that would be for. maybe a mugging or robbery or something."
  - 3 stars: "a helicopter response".
  - 4 stars: "the same but more units, maybe 2 choppers".
  - 5 stars: "noose".
- **Arrest:** "the police should be able to arrent the player. keep it simple for now, play animation then fade the camera to the police station."
- **Shooting from vehicles:** "they already can't shoot from cars which is good. maybe i set it to be able to at a certain level, but they should never do this. only exception is noose hanging from the car." Helicopters: "at 3 stars no shooting from helicopter, maybe at 4, but probablky not, but definitely at 5."
- **Accuracy:** "make police accuracy more realistic. so normal police officers less accurate ... it should also be a bit cinematic during police chases, bullets flying around you while you flee and stuff, not just instant headshot. but noose are highly trained and should be accurate."
- **Responding to the scene and searching:** "when you get a wanted level the police will need to respond to the scene of the crime, and search that area. if you have driven far away they should not just magically teleport to you though, they will search a realistic area size for you." "The search in the area they are looking could last quite a while."
- **Memory of the suspect:**
  - "Can you make them have memoery of known vehicle and apearance. They will notice vehicele from a distance, especially if it is quite badly damaged."
  - "close up if you are wearing a mask still they will think this is suspicous."
  - Outfit: "realistically they dont have time to analyse the outfits of everyone driving past. so maybe just have outfit mostly for people outside a vehicle, and focus on the vehicle condition and if it is recognised."
  - "any highly damaged vehicle may be suspicous (potentially even if you didn't commit the crime)."
  - "if the officer is already suspicous then the outfit would compound. idk, just be smart and realistic with it."
  - "With espcially bad crimes/wanted levels, even officers patroling outside that area might notice a beat up car that matches the description, but probably that's it."
- **Suspicion vs confirmed:** "if they are in shooty mode, obviously they shouldn't shoot if they only have a suspicion. they should only shoot if it is confirmed in one way or another. they can order you to stop the vehicle and get out though."
- **Patrols:** "have patroling officers. maybe just have it simulated most the time, until a player is close enough to actually spawn the unit, if the player is close. maybe best way to do this is replace an existing vehicle in traffic that isn't being looked at by anyone, to avoid sketchy spawning logic creating buggy stuff."
- **Speeding:** "if you speed past a officer you will get 1 stars and they will pursue. but probably fairly easy to lose them, shouldn't be a big deal. just a but of a thrill hearing the sirens go on."
- **Unsafe cars:** "they should probably pull over very damamged vehicles which look unsafe to drive, and give the driver a fine and impound the car." (Ties to section 1: damage that persists.)
- **Always able to comply:** "Its imoirtatnt that the player is always able to surrender/comply with police. make it so often its better to comply and maybe get a speeding ticket than to risk it. although for speed like i said, probably pretty easy to get away."
- **ANPR:** "if you are close enough to a police car, if your car is stolen it will ping anpr. if its stolen this could trigger a 2 star response, maybe 3 if you think its really neccasasry, dont know where the balance is there."
- **Multiplayer:** "this also needs to work smoothly in a multiplayer context, somehow."
- "Aside from this, anything else you could think of would be good."

### Suggestions (mine, for Joe to pick from; not agreed)
- **The model:** a server-side "case" per crime: what happened, where, when, its severity, the suspect description the witness gave (vehicle model, colour, plate if seen, damage, mask, clothes), and who it belongs to (the citizenid). Wanted level, search area and police memory all hang off the case, so several players each have their own cases, and two players in one car share one.
- **Witnesses:** a crime only counts once a ped that saw it (line of sight, distance, not dead) gets away and "phones it in" after a delay. Killing or scaring the witness before they call stops it. A phone animation on the ped makes it visible and gives the player a chance. Cameras in shops could be witnesses too (pd_robbery already knows the shops).
- **The search area:** a circle round the last known position that grows with time since the report, the last seen direction biasing it. Units are sent to search points in it (GTA's own search behaviour, or our tasks), not to the player. The area shrinks to the player when a unit actually sees them.
- **Being seen:** "suspicion" builds per officer from what they can see (vehicle match, damage, mask, clothes when on foot, driving style) against the case's description. Suspicion leads to a stop (lights, "pull over", the order to get out); a confirmed match (plate read, face seen, caught in the act) turns it into a pursuit. Confirmation is the only thing that unlocks shooting.
- **Escalation within a case:** fleeing a stop, ramming or aiming at officers, shooting: the case's level goes up by those acts. Complying lowers it: a stop ends in a ticket (money), an impound (section 1's damage, the existing impound in pd_property), or an arrest.
- **Arrest:** hands up (`X` or similar) to surrender at any level below "lethal confirmed"; handcuff animation, fade, the PD with a fine or time. What happens to carried guns and cash on arrest is Joe's call (realism says confiscated).
- **Losing the police:** once no unit has seen the suspect for long enough, the search ends, but the case and the description stay for a while (the vehicle stays "wanted" for ANPR, cooling down). Changing the car, its colour (LSC) or the plate, or the clothes, breaks the match.
- **Patrol simulation:** the server keeps a patrol list per area, moving on the map in the abstract (no entities). Near a player, a traffic car out of view is turned into the patrol car (Joe's idea) on the client that owns it, so the cops are real only where someone can see them.
- **Multiplayer:** the server owns cases, search areas and the patrol simulation. Each client only does what its own eyes and entities do (witness checks for peds it owns, officers it owns judging what they see), and reports to the server, which decides. Cop behaviour (accuracy, no drive-by, tasks) is applied on whichever client owns each cop, re-applied after control moves (the CLAUDE.md ownership rule).
- **Accuracy:** per-unit accuracy and shoot rate: street cops fairly inaccurate (they can and do hit you, just not too often), so a chase has bullets flying round you; NOOSE accurate. `SetPedAccuracy`, `SetPedShootRate`, combat ability and firing pattern per unit type. (Joe, 2026-11-28: normal cops are capable of hitting, not always missing.)
- **No police scanner lines** (Joe, 2026-11-28: don't bring them back; `pd_core/client/wanted.lua` keeps them off).
- **The heists stay as they are:** a run keeps Online's police (sealed off). The new system only runs outside runs.

---

## 3. Joe's play-test list (2026-11-28): batch 1 done

Joe played and sent this list. Batch 1 (quick removals and placement) is fixed and in "Done"; the rest is open. Fix each one, check it in the game the way a player would (see section 4), then move it to "Done". His words are kept as he wrote them, grouped by area.

### Interaction Menu (M)
- "m menu is a bit slow when using arrow keys." (2026-11-30: M now opens it in 0.08 s, was 0.18 s: a server round trip on every press. Held arrows move a row every 0.215 s, Rockstar's own menu every 0.25 s: ask Joe whether it still feels slow)

### Phone, contacts and services (pd_property `client/contacts.lua`, `services.lua`; pd_phone)
- "show mechanic menu as soon as he starts talking, same with mors mutual."
- "would be cool if you see the mechanic get out the vehicle and call a taxi. actually, are taxis implemented? They should be, as an exact clone of singleplayer or multplayer" (taxis: check Rockstar's source for Online's and story mode's taxi; not built here).
- "Can get rid of quick join and job list and securo serve from phone. add a gps app. minimap only shows up on foot if that app is currently open. have a toggle in f6 menu" (the removal is done, see "Done"; the GPS app, the minimap rule and the F6 toggle are left)

### Apartments (pd_property)
- "whiskey doesn't seem to appear in the glass"
- "telescope should work. and a test to make sure you can see stuff going on in the world outside the apartment from inside the apartment" (bucket population: is the world outside the window alive?)
- "no water in shower. camera leaving is a bit buggy and janky"

### Heists (pd_mission, pd_heist)
- "ui for heist screen is weirf and stretched" (the board drawn full screen on the TV console, `pd_heist/client/board.lua` `drawConsole`; it has no cork board behind it, and its aspect is off)
- "Sometime we need to do a recorded playthrough of the heists you can analyse."
- "first thing though, why doers lesters blue dot stay when in the car, and why no weaypoint to the abnk" (Scope Out: Lester's blip should go once he is in the car, and the GPS route to the bank should show)
- "bit buggy taking drivers seat from bot, but works. well until it punched me out the drivers seat"
- "in a heist mission the world should be as if it was the game world of gta online, no buying houses or stuff or using your phone" (the wall, M3 H1, seals off purchases, but the phone itself still opens on a run)
- "when you get to the bank on the stakeout the camera is messed up and teh minimap is still there when it shouldn't be" (Scope Out's scripted cutscene at the bank)
- "When you exit it you are standing on top of your couch" (the return to the apartment after a run puts the player at the sofa seat's spot, ON the couch: `pd_mission/client/wall.lua` restores the coords noted at the start, which is the seat)
- "stoped playtesting the heist there becasue of how buggy it was."

### Shops (pd_clothing, pd_guns, pd_tattoo, pd_barber, pd_robbery)
- (batch done 2026-11-29, see "Done")
- (Joe's three reports after the batch, 2026-11-29 evening: done, see "Done")

### World, HUD and realism (pd_core)
- "having an instinct mode, so when you hold down alt police units are highlihghted visuall in blue, vehicles and foot units, with black outlines maybe, and maybe different colours for cars and people to make them distinct. red for any enemies agro'd on you, orange for any that aren't, and maybe green for any civilians." (Left Alt is pma-voice's key now: check for a clash)
- "Minimap shouldn't show how regardless of how far you are from it. only maybe vehicle should do that. shouldn't z make the minimap bigger or is my key binding just wrong" (Z: pd_core `client/money.lua` shows cash and bank on `INPUT_MULTIPLAYER_INFO`; in Online Z also expands the minimap)
- "taking car at gunpoint is wrong, should use the singleplayer animation" (pd_core `client/carjack.lua`)

### More from Joe (2026-11-28, evening)

### Joe's questions, to answer when work resumes
- "How is stuff this buggy when you literally have the source code"
- "Why is your play testing not picking up any of these playability items. it must be flawed in some way. you have access to so many tools, screenshots screen recording virual kb+m and controller. Do you need more help? Do you need codex to analyse videos and pictures you take?"
- "are you keeping track in a file of all the playability issues and stuff i tell you to fix to try and avoid them" (this file, from 2026-11-28, is the answer to that)

---

## 4. How to play-test so these get caught (what went wrong)

Most of Joe's list comes from tests that checked state instead of play. Fix that before (and while) fixing the list:
- **The test that passed but was wrong:** the heist console's board was seen in a screenshot on 2026-11-28 with no cork board behind it, and it was judged "acceptable". Joe found it "weird and stretched". Anything that looks off in a frame is a bug to fix or ask about, not to accept.
- **Start where a player starts.** Not teleports, `devEnter`, `devTv('seat')` or devexec triggers: walk in, sit with E, press the real keys. The dev hooks skip exactly the parts Joe trips over: walking to a circle, mouse use in menus, menu speed, camera on the way out.
- **Look at every transition and every screen in between,** recorded (`tools/fivem/record.py`) with frames pulled and read, not only the end state. Check each frame for: the camera, the HUD and minimap (should they be there?), prompts and floor circles (in the right place, above the floor), props and effects (a glass with whiskey in it, water in the shower), the UI's layout and proportions, and where the player ends up standing.
- **Play the whole thing through** (a heist from the console to the pay), not one rule at a time with the dev skip.
- **Feel:** menu speed with held arrow keys, mouse in menus, how the camera moves. Time them.
- **Keep this file current:** everything Joe reports goes in section 3 before any work starts.
- **Play with the pad, and record every test** (Joe, 2026-11-28): "you can control the game with a controller, why are you not testing the game like this? can still use teleporting, but can't you do stuff like walking in a straight line and all that with a controller. or make mini checkpoints purely for testing, so you walk forward witha  controller till you get to one point and so on." "i think you need to be recording your testing sessions to look at animations and stuff, make sure the camera is not being buggy or other things like that, make sure the transitions are smooth as butter."
  - Teleporting is fine for getting near the start. From there the player moves with the pad (`tools/fivem/pad.py`): walking, driving, sitting, menus, cameras on the right stick.
  - The checkpoint walker: `tools/fivem/walk.py` (built 2026-11-28; walking, running, sprinting and driving checked in the game, recorded). Each test gets a route of test-only points in `tools/playtest/routes/`; the pad's left stick steers to each in turn, then the real button for the action there (A to sit, the menu keys).
  - Joe, evening of 2026-11-28: "Everything you implement you should test as if you were a player. It should be recorded and analysed. If you need a third party tool or something to analyse the videos just let me know, but at the minute it seriously isn't good enough. What you produce should be polished." He saw a car upside down in a garage during a stretch of a test that wasn't recorded. **Record the whole test, setup to exit, with no unrecorded gaps** (start the recording before the first step and stop it after the player is back out), and read every recording.
  - Every test is recorded (`tools/fivem/record.py`) and its frames read across each animation, camera move and transition: jumps, pops, flashes, a camera snapping or going through walls, the HUD or minimap when it shouldn't be there, a ped sliding or sprinting where it should walk.
- **Polish, not only "does it work"** (Joe, 2026-11-29): "In general, whenever you implement something the player can see, record it and check for clipping and polish and any other weirdness. Dont think does this feature work, think, how can i improve the polish and look and playability of this feature. think of improvements that can be made not just issues." Every recording gets a second pass for clipping (peds in walls and counters, clothes through clothes), flicker, pops, and what would make it look or play better; list those improvements to Joe with the work.

---

## 5. The heists: what's left of M3 (`tools/heist/PLAN.md`)
- H1 (the wall), H2 (back to the apartment) and H3 (the TV console) are done; the two-player test passed (commit c49765f).
- H4: the docs are mostly done. Still to do: a finale's pay into the heist money; the owner disconnecting mid-run (the guest should go to the building's front door); the board's look (section 3).
- Then M2's leftovers, then the later heists. Joe wants a recorded full play-through first (section 3).

---

## Done
Batch 1 of section 3 (2026-11-28, commit 3f6c490). Each was checked in the game with real input (pad walker routes in `tools/playtest/routes/`, real keys and clicks), recorded, and the frames read across the change:
- **Phone apps** ("get rid of quick join and job list and securo serve"): off the home screen, the rest move up (Email, Texts, Contacts / Settings, Snapmatic, Internet). The movie won't move its highlight into an empty slot, so a press across the empty row sets it directly; checked with Up and the arrows every 0.25 s of the recording (the highlight followed every press, no missed frames).
- **Top-middle notifications:** ox_lib's notify draws nothing while `pd:notifications` is false (`ox.cfg`); a qbx and an ox_lib notification fired, none on screen.
- **Money pop-up:** ox_inventory's item box (`inventory:itemnotify false`). The game's own Online-style "cash / -$1" pop-up stays (Joe: that one is fine; it was briefly removed in 3f6c490 and put back). $1 removed: Online's pop-up only.
- **Kill screen effect:** the game's own 0.6 s washed-out flash (a post effect no script of theirs names), stopped from the game's kill report (`pd_core/client/killfx.lua`). Measured frame by frame (1/60 s): brightness flat through the kill, where it had jumped from 129 to 165.
- **Corner-shop blips:** the 20 stores' blips back, as Online makes them ("Store", sprite 52, short range); seen on the minimap walking up to the Strawberry 24/7.
- **One GPS row per property:** Eclipse Towers and 3655 Wild Oats Drive are one row each (were two each); the waypoint lands on the front door.
- **Couch circles:** were at the middle of each seat's box, on or under the sofa; now on the floor in front of each seat (all six on the rug in the towers, top-down view), and sitting from one with the real button works.
- **Shower circle:** the circle was on their trigger, but our prompt tested the bathroom's middle; the prompt now uses their trigger. Walked onto the circle, the prompt came up, showered and got out with the real buttons.
- **Mouse in the exit menu:** their PC menus take the cursor; ours had NativeUI's mouse off. Now the cursor shows on keyboard and mouse, a click moves the highlight and a click on the highlighted row chooses it: "Enter Garage" and back up "Enter Apartment" were clicked with the real left button (`tools/fivem/clickat.py`). Same in the Interaction Menu (same DLL).
- **Money pop-up, corrected:** Joe: the Online-style cash pop-up is fine, the one he meant was ox_inventory's item box; Online's is back (070c8c1).
- **Shop messages after the notifications went** (Joe's ask, 2026-11-28, commit 49bd894): switching ox_lib's notifications off had left the shops' refusals silent ("You can't afford that." in LSC). Now every shop (LSC, clothes, guns, tattoo, barber) says them as Rockstar's do: in the highlighted row's description for 4 s while the menu is up, GTA's help text otherwise. Checked with real keys and recorded: LSC's "You already have this." and, with $10, "You can't afford that."; Binco's "Bought ... (cash)." after a purchase (it survives the page rebuilding); the refusal at Binco's till while wanted, held over the shop's prompt.
- **Found on the way:** the clothes, gun, tattoo and barber shops opened on control 38 (`INPUT_PICKUP`: E on a keyboard, LB on a pad) under a prompt showing the context button (d-pad right on a pad), so a pad couldn't open them. They take 51 (`INPUT_CONTEXT`) now; Binco opened with the pad's d-pad right.
- **Money in the shops' corner** (Joe: "why when shopping does it say bank then a number, that's not what it looks like in gtao, that's aftermarket"): our five shop menus drew their own white "$X / BANK $Y"; they now show the game's own cash and bank display, as Rockstar's shops do (`SET_MULTIPLAYER_WALLET_CASH` / `BANK_CASH`, the cash, MP cash, message and cash-change HUD components every frame; `src/Shared/ShopCash.cs`). Checked recorded in LSC (driven in and out) and Binco (walked in, opened with the pad).
- **The car upside down at LSC** (Joe: "Literally in one of your tests the car was in the garage upside down", at La Mesa, under the bridge near the police station and the gun shop) and **the LSC door** ("car entered los santos customs empty. door didin't open when I got close. LSC still seems like a buggy mess despite you fixing it. it should be a simple garage doors open when you are close, when you drive close enough it plays the animation of you driving in then happy days. check the source code"): reproduced at La Mesa with every vehicle's rotation logged every 250 ms and the visit recorded from before the spawn. The door stayed shut as the car came (ours only unlocked it once someone was inside), the car was let in on entering the entry box, which reaches the door, and the door then rose under its nose and threw it onto its roof under the fade; the intro then showed an empty workshop for 7 s and the menu camera ended up inside the car. Now (`pd_carmod/client/doors.lua`) the door unlocks for a car driving up within 20 m facing in and not wanted, opens by itself with their 25 m automatic distance (it is fully up before the car arrives), stays up while a car is coming in or in the doorway, and rolls shut once the car is inside. Re-tested recorded at La Mesa and the airport: door up on arrival, no bounce, the intro shows the car driving in upright, the menu camera on the car, nothing tipped, the door rolling up in view for the drive out.
- **LSC batch 2** (Joe's play-test list, 2026-11-29, commit 8ffd31f). Each checked with real keys and the pad, driven in with the walker at La Mesa, recorded from before the drive-in to after the drive-out, frames read across each change (details in `tools/carmod/CLAUDE.md`, "Previews" and "Remove Plate"):
  - **Paint bleed** ("apply metalic black paint then preview gold then back out and the black paint has a metalic gold shine"): a paint row's type brings its own pearlescent, and only the row's own keys were put back. Now every layer a row can touch is noted and restored (paint, wheels, neons, xenon, smoke, mod variations). Bought Metallic Black (pearl 7), previewed Pure Gold (pearl 160), backed out: pearl 7. The pearlescent a bought paint brings is now saved with the car too.
  - **Bonnet invisible for a frame** ("its going invisiable for a milisecond"): parts are preloaded as theirs do and fitted in one frame once loaded, and a part already on is never re-fitted. 1,200 frames at 60 fps over every Brigham bonnet: no frame without a bonnet.
  - **Side-exit exhaust camera** ("when changing an exhaust to a side exit one the camera isn't moving"): an exhaust whose name says "side" turns the camera to the car's side (their side-exit camera), and back for the others. Recorded on the Brigham; the pad's right stick still turns it.
  - **Horns** ("Horns still aren't playing when you hover over them"): the player's own input cut every preview after one frame. Now held for the horn's time; heard in the recordings (+6 to +10 dB in the horn's band over each preview), the first horn of a visit included.
  - **Remove Plate** ("add option in lsc to remove reg plate"): Plate page, $500 (Joe's price), leaves a blank plate; Refit Plate (free) puts the registration back. Saved with an owned car and kept blank when it comes out of a garage.
  - **Found on the way:** after the drive-out the gameplay camera kept its old angle (at La Mesa, side-on behind the building's corner); it is now straight behind the car, as theirs.
  - **Garage door sound** ("leave lsc garage door opens instantly, no animation or sound"): it rolls up in view (recorded 2026-11-28 and 2026-11-29). It stays silent, as theirs (their script plays no door sound and the door system moves it silently; Joe: "If there's no sound then fine", 2026-11-29).
- **Shops batch** (Joe's play-test list, 2026-11-29, commit 6d7054b). Checked with `tools/playtest/rob_sweep.py` over all 59 posts and recorded visits as a player (`tools/playtest/rob_visit.py`: pad walk in, LT, d-pad E, OBS from before the walk in to after the walk out) at a 24/7, a clothes shop, the Ponsonbys, the mask stall, an Ammu-Nation, a tattoo parlour, a barber and the salon; frames read across the clerk's walk, his spot, the drawer, the grab and the head views (details in `tools/robbery/CLAUDE.md`, `tools/playtest/FINDINGS.md`):
  - **Clerk at the till** ("isn't always in the right spot ... the till doesn't actually open"): every shop with a till plays Rockstar's own till scene on the till the map has there (as their hold-up does in the stores): locked to it, their drawer opens and stays open. A counter at another height gets the till its own scene at its real height. The Ponsonbys had no till (a card terminal): one on the desk's ledge (Joe's choice).
  - **Tattoo artist sprinting** ("a walk would be better"): Rockstar's shop staff walk (`PEDMOVEBLENDRATIO_WALK`, his own walk; navmesh round the counter): 1.5-1.7 m/s, was 2.1-2.8.
  - **Every till robbable** ("make a smart way of knowing ... regions"): `pd_core/shared/regions.lua` (is a point, entity or player in a region; which objects of some models are in it; `tillsIn`), included by pd_robbery and exported by pd_core. Each shop's tills are found on the map in its region; every one can be emptied by hand during a hold-up. The clerk steps out of the aisle for a robber (Joe's choice).
  - **The till opening when robbed by hand:** it springs open as the hands reach it (theirs leaves it as the clerk left it).
  - **Head view still turned:** the clothes shop's head view (Q/E), the tattoo parlour's zones and the barber's lists: the camera comes back straight on leaving the view.
  - **Bag arrow** (Joe, after the batch: "a little blue floating arrow above the bag just to show it can be picked up"): their objective arrow, in the HUD's blue, bobbing over the bag until it is taken. Recorded at the Strawberry 24/7 and the Strawberry clothes shop: it shows as the bag lands and goes with the cash pop-up.
  - **Found on the way:** the bag and till prompts read LB on a pad (`INPUT_PICKUP`), now the context button; three barbers dropped through the floor as their scene ended (kept in the interior now); the salon's scene till came through the desk; the till camera was inside the mask stall.
- **After the shops batch** (Joe played it, 2026-11-29 evening). Each checked on recordings read frame by frame for clipping and polish, not only "does it work":
  - **"The shop keeper in one of the clothes shops is flickering":** the clerk was retained in the shop's interior every 250 ms (`RETAIN_ENTITY_IN_INTERIOR`), and each call drops him from the interior for a frame. Now once per clerk, as theirs. `tools/fivem/flicker.py` on a 60 fps recording of the Hawick Suburban: 15 single-frame drop-outs in 10 s before, none after. On the way: the clothes menu hid the shop assistant herself (within 6 m of the changing spot in the Suburbans and Ponsonbys) and she popped out of sight as the menu opened; she stays now, as in Online.
  - **"The outfit is glitchy"** (Gray Vest over a T-shirt): owning nothing but the T-shirt, the menu's copy of Rockstar's combo check swapped the chosen vest back off, leaving the T-shirt over its own under-cut with the vest's arms. Rockstar's code on the same try-on keeps the vest (`tools/clothing/equip.py try`). A top put on now stays on, a jacket over an under-layer our photos didn't measure gets its own back, and a closed top whose under-layer emptied gets its forced one (all 11 Binco vests previewed over a T-shirt: the Fleece Gilet had no upper arms, fixed the same way). `equipcheck.py` against their code: unchanged within 1-2 choices in 7,000.
  - **"She dissapeared then came back inside the wall"** (the barbers): their till scene stands the clerk 1.1 m behind the till, and the six one-room barbers' till is 0.8 m from the wall. `tools/robbery/scene_fit.py` measures every post; the build moves a till along its counter where the scene doesn't fit (the six barbers: 0.6 m along the case, 0.3 m at Paleto Bay's), never turned (Joe: "Rotating the till 90 degrees looks ridiculous"). Their bag throw then landed behind the case or past the wall: where theirs lands out of the robber's reach, the bag finishes their arc turned towards the robber. `rob_sweep.py` over the barbers, tattoo parlours, a Ponsonbys, an Ammu-Nation, the mask stall and two clothes shops: every bag on the floor in reach, no leftovers; recorded visits at Hawick, the salon (its till left where it was: moved, it came through the desk) and the Ponsonbys.
  - **More polish** (Joe: "More polish is more good", 2026-11-30): the clerk's scene no longer starts mid-walk (the Hawick barber popped 0.22 m and 62 degrees onto its start: he now walks onto the spot, turns on it, then the scene; `tools/playtest/scene_jumps.py` found no jump at six shops); the salon's office chair is pushed back as the hairdresser reaches the desk (she stopped short against it and was snapped the last 0.4 m); clerks keep their head on the robber while they walk to the till; the men's Fleece Gilets are worn as Rockstar's shop does, over bare arms (arms 113, nothing under; they take a watch).
- **Full playthrough as Joe would play it** (Joe: "Pretend to be me play testing it", 2026-11-30; `tools/playtest/PLAYTHROUGH.md` has each part, what was found, fixed and left): a clean arrival (our loading screen until the spawn, no "+$814230" pop-up, no empty lobby, no GTA V artwork flash), the shop menus fading out from their own view, no clerk pop into the till scene at any of the 59 posts (the Ponsonbys' till moved 0.2 m back, a stalled clerk turns and glides), the M menu opening in 0.08 s. LSC, the phone, an apartment visit and the shops' purchases played clean. Heists not played (mid-build). Not reproduced: a stuck cash display after an hour-long automated sweep (cleared by a reconnect).
