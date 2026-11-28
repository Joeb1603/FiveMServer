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

## 2. Joe's play-test list (2026-11-28): nothing done yet

Joe played and sent this list. **None of it has been fixed.** Fix each one, check it in the game the way a player would (see section 3), then move it to "Done". His words are kept as he wrote them, grouped by area.

### Interaction Menu (M)
- "m menu is a bit slow when using arrow keys."

### Phone, contacts and services (pd_property `client/contacts.lua`, `services.lua`; pd_phone)
- "show mechanic menu as soon as he starts talking, same with mors mutual."
- "would be cool if you see the mechanic get out the vehicle and call a taxi. actually, are taxis implemented? They should be, as an exact clone of singleplayer or multplayer" (taxis: check Rockstar's source for Online's and story mode's taxi; not built here).
- "Can get rid of quick join and job list and securo serve from phone. add a gps app. minimap only shows up on foot if that app is currently open. have a toggle in f6 menu"

### Apartments (pd_property)
- "whiskey doesn't seem to appear in the glass"
- "telescope should work. and a test to make sure you can see stuff going on in the world outside the apartment from inside the apartment" (bucket population: is the world outside the window alive?)
- "some of the circles for the couch are on top, some underneath" (pd_property `client/circles.lua`, the TV seat circles' heights)
- "circle on floor for taking shower in wrong place"
- "no water in shower. camera leaving is a bit buggy and janky"
- "can't move mouse when on menu to leave apartment" (the exit menu: PropertyMenu has NativeUI's mouse controls off)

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
- "When you turn your head in a shop and go out of the head mode the head is still turned"
- "blips for corner shops gone"
- "animation in non corner shops of the person emptying the till isn't always in the right spot, and they just do the pulling money out animation, no opening the till, and the till doesn't actually open. and they are often in the wrong spot. somehow lock them to the correct spot."
- "robbed a tattoo shop and he sprinted to the till, a walk would be better."
- "Also most the registers still can't be manually robbed. the second register in the corener shop can. not the other ones. make a smart way of knowing. could even use regions or something, and in general these might come in handy. knowing if a player is in a region, detecting till models in a region etc" (a shared regions helper: is a player in a region, which till models are in a region)
- "When robbing a till yourself, should it not open? should the animation not show the till opening animation"

### Los Santos Customs (pd_carmod)
- "car entered los santos customs empty. door didin't open when I got close. LSC still seems like a buggy mess despite you fixing it. it should be a simple garage doors open when you are close, when you drive close enough it plays the animation of you driving in then happy days. check the source code"

### World, HUD and realism (pd_core)
- "having an instinct mode, so when you hold down alt police units are highlihghted visuall in blue, vehicles and foot units, with black outlines maybe, and maybe different colours for cars and people to make them distinct. red for any enemies agro'd on you, orange for any that aren't, and maybe green for any civilians." (Left Alt is pma-voice's key now: check for a clash)
- "When you kill someone there is a screen effect, there shouldn't be. going for realism"
- "Minimap shouldn't show how regardless of how far you are from it. only maybe vehicle should do that. shouldn't z make the minimap bigger or is my key binding just wrong" (Z: pd_core `client/money.lua` shows cash and bank on `INPUT_MULTIPLAYER_INFO`; in Online Z also expands the minimap)
- "taking car at gunpoint is wrong, should use the singleplayer animation" (pd_core `client/carjack.lua`)
- "The notificaitons at the top middle of the screen aren't neccasary and should have been removed in the big clean up we did. maybe they will be useful later but not now"

### Joe's questions, to answer when work resumes
- "How is stuff this buggy when you literally have the source code"
- "Why is your play testing not picking up any of these playability items. it must be flawed in some way. you have access to so many tools, screenshots screen recording virual kb+m and controller. Do you need more help? Do you need codex to analyse videos and pictures you take?"
- "are you keeping track in a file of all the playability issues and stuff i tell you to fix to try and avoid them" (this file, from 2026-11-28, is the answer to that)

---

## 3. How to play-test so these get caught (what went wrong)

Most of Joe's list comes from tests that checked state instead of play. Fix that before (and while) fixing the list:
- **The test that passed but was wrong:** the heist console's board was seen in a screenshot on 2026-11-28 with no cork board behind it, and it was judged "acceptable". Joe found it "weird and stretched". Anything that looks off in a frame is a bug to fix or ask about, not to accept.
- **Start where a player starts.** Not teleports, `devEnter`, `devTv('seat')` or devexec triggers: walk in, sit with E, press the real keys. The dev hooks skip exactly the parts Joe trips over: walking to a circle, mouse use in menus, menu speed, camera on the way out.
- **Look at every transition and every screen in between,** recorded (`tools/fivem/record.py`) with frames pulled and read, not only the end state. Check each frame for: the camera, the HUD and minimap (should they be there?), prompts and floor circles (in the right place, above the floor), props and effects (a glass with whiskey in it, water in the shower), the UI's layout and proportions, and where the player ends up standing.
- **Play the whole thing through** (a heist from the console to the pay), not one rule at a time with the dev skip.
- **Feel:** menu speed with held arrow keys, mouse in menus, how the camera moves. Time them.
- **Keep this file current:** everything Joe reports goes in section 2 before any work starts.

---

## 4. The heists: what's left of M3 (`tools/heist/PLAN.md`)
- H1 (the wall), H2 (back to the apartment) and H3 (the TV console) are done; the two-player test passed (commit c49765f).
- H4: the docs are mostly done. Still to do: a finale's pay into the heist money; the owner disconnecting mid-run (the guest should go to the building's front door); the board's look (section 2).
- Then M2's leftovers, then the later heists. Joe wants a recorded full play-through first (section 2).

---

## Done
- (nothing yet)
