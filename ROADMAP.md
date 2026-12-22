# Roadmap

What's next, in order. Joe asked for this on 2026-11-28 so nothing gets lost across context clears. `FUTURE.md` holds the long-term goals he has parked (not next steps); this file holds the work in hand.

Keep every item until it is done and checked in the game. When one is done, move it to the top of `ROADMAP-done.md` with the date and the commit.

---

## 1. Vehicle damage that persists: done (2026-12-03, see `ROADMAP-done.md`)

The plan, what GTA keeps and how it is put back are in `tools/property/VEHICLES.md` ("Vehicle damage that persists" and "Found the hard way"). Scrapes: Joe chose option 3 (2026-12-03), done: logged while the car is out and made again by a hidden RC car's sweep.

---

## 2. A reworked police system (Joe, 2026-11-28; he will elaborate more later): not started

**Comes after section 4c** (Joe, 2026-12-21: the shop robbery ideas "should be done before police rework").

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

- **Where the police come from** (Joe, 2026-12-10): "it would be good if the game didn't spawn police out its ass maybe? like what if they had to come from the patrols and the police station? Might make it too easy though?" Units responding should be real ones: patrols already on the map (the patrol simulation below) and cars leaving the nearest station, not GTA's dispatch conjuring cars out of view near the player. To weigh when building: response times get longer, so escaping could get too easy; possible balances are more patrols in rich or high-crime zones (the zone layer), the station closest to the crime sending first, and helicopters still arriving fast.

- **Balance and the pursuit AI** (Joe, 2026-12-10: "whats the best way to balance to to stop the game pulling cars out its ass conviniently infront of where you are driving, but also not make it too easy. make it more realistic. maybe make the pursuit ai better. How about you look into the game files to see how police spawning works"). How GTA really does it (its data files and engine source), where the "out of thin air" comes from, the natives to change it, and my plan, are in `tools/police/CLAUDE.md`. In short: block the engine's creation of units and keep its recruiting of cops already in the world; units come from patrols, stations and helipads; difficulty comes from radio, containment, the helicopter and long searches from the last seen position, not from spawning ahead and the search centre secretly tracking the player.

### Suggestions (mine; Joe, 2026-12-08: "I like your suggestions for police": agreed, the plan to build from)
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

### The zone layer (Joe, 2026-12-10: "This probably needs a zone system right, zoning out the city into both gang/faction areas, and maybe as a bonus like poor medium rich areas? This could also help with police dispatch stuff"; to build first, before the cases)
- **What the game already has** (`tools/zones/CLAUDE.md`, maps in `tools/zones/maps/`): 93 named zones made of 1,321 boxes. Each box carries a scumminess (Posh to Scum), a police response (city police / county sheriff / army; medium in the city, slow in the county, no fast anywhere) and its population schedule. **FiveM uses Online's schedules** (checked in the game): no gang members walk the streets anywhere but Stab City and a corner of East Vinewood. Gangs only stand at 1,165 hand-placed points, such as the Ballas in Grove Street.
- **The layer (my suggestion):** one shared lookup in pd_core, like `shared/regions.lua`, used by the server and the client. For any point it answers: which zone, how rich, city or county, whose turf, and what police strength. Police, gangs, encounters and robberies all ask the same thing.
  - **The base** is the game's own boxes and settings, built offline into a data file by `tools/zones`.
  - **City or county** can also come from `GET_HASH_OF_MAP_AREA_AT_COORDS`.
  - Anything the game's ratings get wrong is corrected on top (Joe's call; Pillbox Hill is "Scum").
- **Gang turf is ours, not the game's:** GTA has no ownership map, and its zones are too big for one (one Davis block can be Families and the next Ballas). Draw turf with pd_core's region shapes, stored as data like our other features. The server holds who owns what, saved in the database, so a gang war or the player clearing a gang out can move the borders.
- **Order:** build the layer first with rich/poor and city/county, since the police use those first. Add gang turf when the living world starts (`FUTURE.md`, "A living world").
- **What the police would use it for:** who responds (city / county), how fast (the game's own delay per zone, which we can tune), where units come from, patrol density, and how readily witnesses call (fewer calls in gang turf?). Fast and heavy in Rockford Hills, slower in Davis, the sheriff in Blaine County.
  - **Dispatch natives for this:** `ENABLE_DISPATCH_SERVICE`, `CREATE_INCIDENT`, `SET_DISPATCH_SPAWN_LOCATION`, `SET_DISPATCH_IDEAL_SPAWN_DISTANCE`, `SET_DISPATCH_TIME_BETWEEN_SPAWN_ATTEMPTS`, `SET_DISPATCH_COPS_FOR_PLAYER`.
- **Gangs on the streets:** `OVERRIDE_POPSCHEDULE_GROUPS` can put a gang's ped group back into a zone's Online schedule (story mode's Ballas in Davis, Vagos in Rancho, Families in Strawberry), or move it with the turf. Untried.

---

## 3. Joe's play-test list (2026-11-28): batch 1 done

Joe played and sent this list. Batch 1 (quick removals and placement) is fixed and in `ROADMAP-done.md`; the rest is open. Fix each one, check it in the game the way a player would (see section 4), then move it to `ROADMAP-done.md`. His words are kept as he wrote them, grouped by area.

### Interaction Menu (M)
- "m menu is a bit slow when using arrow keys." (2026-11-30: M now opens it in 0.08 s, was 0.18 s: a server round trip on every press. Held arrows move a row every 0.215 s, Rockstar's own menu every 0.25 s: ask Joe whether it still feels slow)

### Phone, contacts and services (pd_property `client/contacts.lua`, `services.lua`; pd_phone)
- Section 3's phone items are done (see `ROADMAP-done.md`).

### Heists
- Parked (Joe, 2026-12-08): his reports are in `FUTURE.md`, "Rockstar's console heists".

### Shops (pd_clothing, pd_guns, pd_tattoo, pd_barber, pd_robbery)
- (batch done 2026-11-29, see `ROADMAP-done.md`)
- (Joe's three reports after the batch, 2026-11-29 evening: done, see `ROADMAP-done.md`)

### World, HUD and realism (pd_core)
- (Carjack reopened: done 2026-12-07, see `ROADMAP-done.md`)

### More from Joe (2026-11-28, evening)

- **Garage cars' saved damage changed during the 2026-12-05 tests** (found while testing the garage restore side-effects fix, in `ROADMAP-done.md`; not reported by Joe). (1) The Rhapsody (vehicleid 30), the car the drive tests drove, lost its broken windows 0, 1, 2 and its three dents from its saved record somewhere in a stretch of harness failures (car teleports, respawns with it outside, pd_property restarted with it out); not pinned to one step, so it may need a real-play repro: drive an owned car with broken glass out, die or reconnect with it out, check its record. (2) Earlier the same day, a dev test with the dents skipped saved the Rhapsody and the Shinobi (18) as repaired, losing their holes, scrapes, lights and dents for good (no dump then); the reports now pause while any restore kind is skipped. Every car's record was put back from `backups/db/pre-garage-marks-tests-20261205-203909.sql`, so (2) is the only loss. (3) The Dominator's scrape sweeps now and then dent it (one point 151 mm over its record in 2 of 9 walk-ins); not saved in the walk-ins.
- **Scrapes, from the engine source** (2026-12-04). `stuff-for-claude/GTAV Source/src/dev_ng` is the game's C++ (about 25,800 files), not only scripts: missed until Joe asked. Found so far: a car's scrapes come from `CVfxMaterial::DoMtlScrapeFx` (game/vfx/systems/VfxMaterial.cpp), a trail laid on the car with a decal render setting from the material table for the two surfaces; `ADD_DECAL` (game/script/commands_graphics.cpp) makes a GENERIC decal, and the type table (game/vfx/decals/DecalManager.cpp `g_typeSettings`) lets GENERIC_SIMPLE_COLN land only on map and buildings, GENERIC_COMPLEX_COLN (`useComplexColn` true) on vehicles too. Tried with it true on a test car: still nothing on the car (ids 3010-3017, 4010, 4020, 5000-5021). Next: read `CDecalManager::AddGeneric` and the trail path to see what keeps a script decal off a car, and find the scrape render-setting ids (the material table). Also still to do: fresh street cars don't log scrapes before their first garage trip (Joe's scrape wasn't saved, a fresh car).
- **Dents, from the engine source** (2026-12-04). A car's dents are a per-car damage texture (`CVehicleDeformation`, game/Vehicles/vehicleDamage.h: read / write / add pixel, circular area, reset); no native writes it. `SET_VEHICLE_DAMAGE` (game/script/commands_vehicle.cpp:7868) is really (offset, damageAmount, deformationScale, localDamage): our "radius" 1000 is a deformation multiplier, and the push always points from the offset to the car's centre. A smaller deformationScale with finer hits may restore closer in fewer rounds. The network syncs only six damage levels per car (VehicleSyncNodes.h), so others' games approximate dents.
- **Driving into a garage has no cutscene**: done 2026-12-07 in b4e3eae, see `ROADMAP-done.md`.
- **Keep the real car when driving into a garage**: done 2026-12-07, see `ROADMAP-done.md`.
- **Keep "Press E to enter your apartment"** (Joe, 2026-12-04: first "i was wrong about having to click ok to walk into appartment", then "i've decided I do like the press e to enter your apartment"). Ours stays: no change. (The garage's big door walking you out as theirs is still in section 4b.)
- **Lift scenes: they do play** (Joe, 2026-12-04: "Ok I was wrong there is an animation for lifts"). No fault.
### More from Joe (2026-12-10): the taxi bugs fixed 2026-12-11; crash damage not started ("not now")

- **Taxi: F at the driver's door steals the cab: fixed 2026-12-11.** Not the taxi's code: pd_core's carjack (Hijack Style, Franklin's unarmed jack by default) took F at any NPC driver without checking whether he can be dragged out; Rockstar's driver can't be, and the engine respects that. The carjack now leaves such a driver to the engine (its `CanDisplacePed` rule; the state `noJack` for other players' machines), and tapped F walks the player round into the back. Reproduced and checked with real keys (`tools/playtest/taxi_wrong.py jack`; `tools/taxi/CLAUDE.md`).
- **Taxi: stuck in the meter camera after changing destination: fixed 2026-12-11.** Only in first person: the first choice switches the view to third (theirs), V back to first person, then a change stores view 4, which their camera code reads as "keep the meter camera" (4 was the bonnet view before first person existed): Rockstar's own flaw. Ours keeps the camera with a stored 4 only while a change is being chosen. Reproduced and checked with real keys (`taxi_wrong.py change_fp`): the camera shows while choosing and hands back on Enter and on the time-out.
- **Found by the new pass, fixed 2026-12-11:** after a first-person ride, the next ride's first choice put the player in first person (the meter's stored view outlived the ride).
- **Why the earlier taxi tests missed both:** they did what the player is meant to do (hold F at the back door, choose once, in third person) and checked where things ended. Now `taxi_wrong.py` does the unexpected with real keys and checks the game is back to normal after each case (`tools/playtest/normal.py`).
- **Crashes should wreck a car much more easily** (Joe: "want to way ramp up car crashes though, make it easy to fuck your car"). Vehicle damage per collision raised a lot; fits the realism goal and section 1's damage that persists (a wrecked car stays wrecked). Ideas to try then: a collision damage multiplier per car class (handling's `fCollisionDamageMult` / `fDeformationDamageMult` through `SetVehicleHandlingFloat` on the client that owns the car), engine damage on big impacts. Joe's to tune by feel.

### More from Joe (2026-12-11): shop robberies: fixed and checked (2026-12-11)

- **A shop checkout that couldn't be robbed** (Joe: "I found one that couldn't"; he didn't say which, so the search was ours). `tools/playtest/till_audit.py` went to all 59 posts and listed every till-like object of any model in the game's archives (`gamefile.ps1`: 12 models, not our 5) within 30 m, against what each post finds. Every Ammu-Nation's second till (6 m from the clerk's; Pillbox Hill's and Cypress Flats' range counters a third at 12 m) and every Discount Store's third (5.2 m) were outside the 5 m the posts looked in: about 20 checkouts. Now 13 m in the till's interior (`Rob.region`, `shared/data.lua`); the audit finds every one, and only the shop next door's tills are left out. Played: Pillbox Hill's second till robbed with the pad and E after the hold-up ($3,434, the till marked empty).
- **The clerk freezing at the throw and filling the bag again** (Joe: "the teller not dropping the bag properly and then doing the fill animation a second time"). Reproduced at Davis' barber with the scene logged every frame (`snippets/rob_scenelog.lua`): where our code turns the bag's throw (every shop but the 20 stores, when their landing is out of reach), taking the bag into its own scene stopped the clerk's scene (the bag had their `ON_ABORT_STOP_SCENE`) at 0.86, before the server's 0.92; then either the held drawer took the scene's network id and passed for his scene, or nothing did and the fill started from 0 (Joe's case). Fixed in `client/holdup.lua`: that bag without the flag, his scene only the one he plays their anim in, and no fill ever started from 0 again. `tools/playtest/rob_scenecheck.py` held up all 59 posts with the scene logged every frame: none leaves his scene before his hands up or goes back (it fails the log from before the fix).
- **Why the sweeps missed both:** they checked where things ended (money, drawer, the bag in reach) and the tills of our own list. Now the list is checked against the map, and the scene against every frame.

### More from Joe (2026-12-12): play-test list, recorded to discuss first ("Dont do anything yet, but record these and discuss them with me")

**A guided test menu** (Joe: "ideally i need a testing menu that makes it easy for me to test everything"):
- In F6, a "Start / continue tests" button: sets the player up and teleports to the next test, every location and every scenario of every feature (each robbery post and its scenarios, e.g. "point a gun at the cashier, have them empty the till in front of them, then rob the other by hand" or "kill the cashier and rob both by hand"; every garage and apartment for animations and the rest; every mod shop).
- Each test shows what to do and the expected behaviour. On-screen keys: pass, fail, skip (Joe skips any he thinks unneeded); pass and skip go to the next test.
- Fail takes the player somewhere safe, offers ticks for the common failure kinds (any number) and a free-text box.
- Results saved for me to read.

**Mechanic (Mors / the mechanic's car delivery):**
- He waits by the car for his taxi: walk him away first, further (Joe: "this time mechanic walked further from car, maybe make it even further").
- He sprinted away when Joe walked near. Does he actually get a taxi? If a taxi comes at all, make it quicker.

**Clothes, tattoo, barber:**
- Mask categorisation isn't very good.
- Tattoo parlour: zooming in on the head goes above the head.
- Barber: moving the camera is glitchy; a cash register disappeared.

**Robbery:**
- Cash sometimes falls behind the register.
- Robbing one register glitched visually for a moment.
- An Ammu-Nation clerk went to get a gun out a couple of times, then stopped, when robbed.

**Guns:**
- No way to equip armour (is there one in Online's gun shop flow, or the Interaction Menu?).
- Labels clip when looking at guns after buying something.

**Apartment radio:** options to change its volume (Joe, 2026-12-12).

**Apartment and garage (Joe, 2026-12-12, later):**
- The green juice is gone from the apartment.
- The telescope's circle only shows close up.
- The apartment TV is broken ("you've somehow broken the apartment tv").
- The whiskey is clunky and doesn't fill the glass like it should.
- Smashing sounds going from the apartment to the garage, and walking in from the street to the garage (glass smashing).
- The garage door's roll-up sound is out of sync with its animation. The car should drive further out of the garage, as in Online ("surely this is in the code"). Joe didn't move the car, the garage door came down, and he was stuck.

**Buying a Comet on Legendary Motorsport froze the player (2026-12-12):** the page sat on "Purchase pending..." with the phone up; no garage-choice menu open and no script errors. Joe hadn't picked a garage yet, so it was waiting in the garage pick (`client/webcar.lua` `pickSpot`), but that menu wasn't on screen (the browser over it, or never drawn; `devState().menu` read false) and nothing told him to choose. Escape closed the phone and freed him. Likely the same thing as the earlier flicker when switching between the car and the property: make the garage choice show above the browser every time. Joe's later lead: earlier he had started buying a car and backed out (no room in his garages); after restarting the game the purchase worked. So backing out may leave the garage pick in a state where its menu never comes up again until a restart.

**More (Joe, 2026-12-12, later):**
- Websites: scrolling straight away loads the images slowly.
- Taxi: Start and Stop on the meter aren't clear.
- Carjack with a pistol in first person: the pistol is still visible for a second once the hand is on the steering wheel.
- Carjack with a pistol: the camera was a bit weird.
- The smashing sound glitches while standing in the garage too (not only on the way in).
- Joe couldn't put an Infernus in his garage: checked, it costs $440,000 and he had about $107,000 (cash and bank); Eclipse Towers' 10 spaces were full, property 73 had room. Check the refusal says which it was ("not enough money" vs "no space").

**Benny's and the car mod shops (Joe, 2026-12-12):**
- The camera angle was low driving the Comet into Benny's.
- No first-person view of the interior in Benny's.
- Remove Plate should remove the whole plate, not just the text. (Benny's no longer lists it: it is only sold at Los Santos Customs, 2026-12-22.)
- Secondary colour: add a "Copy Primary" item in the colour groups menu.
- Is Trim Colour listed twice in Benny's?
- Leaving Benny's briefly goes into first person before the leaving animation plays.

**Other:**
- The camera goes weird robbing the second till at one location (which shop not said; likely one of the new second tills from 2026-12-11).
- "Press E to access boot" shows on random cars.

**Death:** the black screen should last longer, then fade in slowly from black at the respawn.

**Phone:** open on the last app used; Joe doesn't like the heart on the GPS icon.

**Websites and cars:**
- Why can't the Elegy be bought?
- Benny's website doesn't let you buy cars.
- Going back a page should keep the scroll position.
- Buying a car and choosing the property: switching between the two flickers the top text (a visual glitch as it refreshes).

**Garages:**
- Driving into a garage takes a while: does it start loading while the cutscene plays?
- Drove in, got out of the car and couldn't move; teleported out and still couldn't; Kill Yourself was greyed out. Seen live: the player was fixed by the network (`CAN_PED_RAGDOLL` false), pd_core's watcher had last run while seated (`devMpCutscene`: `last = "seated"`, which does nothing else), and pd_property's state still said inside the garage after the teleport out. Freed by hand with `exports.pd_core:unfixPlayer()`. Then Joe couldn't enter his apartment: the teleport out had skipped the exit, so the server still had him in the garage's routing bucket (20000) with `pdProperty` set, and the client's stage was still `inside`. Put right by hand: the `pd_property:leave` callback (`snippets/oxcb.lua`), then the client's `pd_property:client:handOff`. To fix: a player who ends up far outside their property (any teleport, the test menu's included) should be taken out properly; and the unfix after a seated drive-in must hold once they get out.
- A car was on fire when going into the garage (Joe found it funny; check whether a damaged car's engine fire carries in).

### Joe's questions, to answer when work resumes
- **Vehicle damage, after Joe's own test (2026-12-04: "I will test it in game sometime first and come back to you").** Offered, not started, in this order: (1) the streaming gap: a personal vehicle that streams out (driven far away) and back in gets a new local handle, so the game that restored it stops reporting it (`mine` in `pd_property/client/damage.lua`) and its scrape / hole log and dent floor are lost until it next goes through a garage (unverified); (2) sharper dents (sampling every 15 cm, more and harder recipe rounds); (3) crash-cracked windscreens (log a hard front hit at windscreen height, crack it on restore with a harmless bullet); (4) scrapes tuned to their logged strength. Not possible: the torn paint and bonnet peel of a hard hit, a hanging or missing bumper, the exact crumple. Joe declined keeping the same car entity through the garage (2026-12-04).
- **Vehicle scrapes and scuffs (2026-12-03):** answered: option 3 (log each collision, make a scrape there again). Done, see `ROADMAP-done.md`.
- "How is stuff this buggy when you literally have the source code"
- "Why is your play testing not picking up any of these playability items. it must be flawed in some way. you have access to so many tools, screenshots screen recording virual kb+m and controller. Do you need more help? Do you need codex to analyse videos and pictures you take?"
- "are you keeping track in a file of all the playability issues and stuff i tell you to fix to try and avoid them" (this file, from 2026-11-28, is the answer to that)

---

## 3b. Code review fixes not yet seen working (2026-12-22)

The whole-code review of 2026-12-22 found 245 problems; the fixes are merged (pull requests 6 to 13). These ones have not been seen working in the game. Check each, fix what fails, then take it off the list; when the list is empty, move the section to `ROADMAP-done.md`.

### Needs two players
- [ ] Two players using one mod shop at the same time (PR 6).
- [ ] The clerk passing to another player's game while he fills the bag: he goes on where he was (PR 8).
- [ ] The heist container doors with both players standing at them (PR 11).
- [ ] A vehicle or enemy the heist holds still passing to another player's game (PR 11).
- [ ] A guard who hates one team, seen by both teams (PR 11; the relations were checked, not a fight).
- [ ] A crew member far away as a mid-mission cutscene starts: their stand-in in it (PR 11).
- [ ] More players in the apartment than the mission has places for: the launch is refused (PR 13).

### A player beside the heist bots (PR 12)
- [ ] A bot at the wheel doesn't drive off to lose the cops without the wanted player.
- [ ] A bot that dies while the player flies comes back in the aircraft.
- [ ] F at a crewmate's car gets the player in, and doesn't go for the crewmate's seat.
- [ ] A car held still for a bot is let go when a player takes the wheel.
- [ ] A bot that waited in its car for over a minute drives on, and isn't put at its goal at once.
- [ ] A bot shoots a camera out from the spot it picked.
- [ ] A bot runs from its own car when that burns.
- [ ] Pacific Standard - Signal to its end (they board the Seasharks and set off; stopped there).

### One player
- [ ] Dynasty 8 sells the apartment in the style picked (PR 10).
- [ ] Calling back a missed call (PR 10).
- [ ] A taxi hail that expires doesn't block the next one (PR 10).
- [ ] A frightened cab driver reports the player once, with no extra stars (PR 10).
- [ ] The helmet visor setting is saved (PR 10).
- [ ] A bot's portrait on the heist board when the game has no free slot: asked again, no hidden peds left (PR 13).
- [ ] Watching a bots-alone run: it closes by itself after the end cutscene (it hadn't 12 s after the pass, when it was restarted).

### Only when something breaks (has to be forced, as the failed heist launch was)
- [ ] A database error on joining, on a purchase in each shop, and as a heist pays out.
- [ ] A shop purchase whose answer never comes: the menu lets go by itself.
- [ ] A drive out of a garage whose outside car can't be made: everyone stays in the garage (PR 7).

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

### The plan from 2026-12-12 (Joe: "I don't want to have to spend hours testing every little thing")

Why his ~45 reports got past me: the tests did the intended path from a clean start, checked where things ended, never chained features, and called features tested that were only checked against Rockstar's code. The aim now: the machine finds most of it; Joe judges only what needs a person, in minutes. In this order:

1. **A watchdog** (dev only, in every test and while Joe plays): every few frames, flags what should never happen and logs what led up to it: fixed by the network on foot (`CAN_PED_RAGDOLL` false), in a property's routing bucket or `stage = inside` while on the street, a flow waiting on a menu that isn't on screen, a script camera on with nothing owning it, `invBusy` stuck, a purchase pending over 10 s. Today it would have caught the garage freeze, the rogue property state and the stuck Comet purchase.
2. **Clips saved automatically** (Joe: "Could the 30 second clip thing be triggered by a test failure or something maybe when I manually review"): OBS's replay buffer keeps the last 30-60 s and is saved, with the watchdog's state, whenever (a) the watchdog flags something, (b) an automated test check fails, (c) Joe presses Fail in the guided test menu (the clip is what he just saw, attached to his ticks and text), or (d) Joe presses a "something's off" key while playing. The game can't reach OBS itself: a small watcher on the PC picks up the game's request (through the dev bridge's files) and calls OBS's WebSocket (`StartReplayBuffer` / `SaveReplayBuffer`, as `record.py` already drives OBS). Needs OBS open and the monitor on (a window capture records black with it off).
3. **Long unattended random sessions:** a bot plays with real input (pad, keys), chaining features at random: buy and back out, drive into a garage, teleport, die mid-way, change its mind, first and third person. The watchdog flags anything stuck. Finds the bugs that need something else first.
4. **Glitch detectors in every test, not a few:** per-frame camera log (jumps, a first-person flash, a low angle), objects vanishing for a frame or showing when they shouldn't (the register, the pistol), cash landing out of sight or reach.
5. **Our menus and behaviour checked against Rockstar's own lists, feature by feature:** what Benny's offers (Trim Colour twice, Tyre Design doing nothing), how far a car drives out of a garage, when the door sound plays.
6. **The guided test menu** (above), kept short: only sound, feel and "clunky".
- Already built: the wrong-things pass and the back-to-normal check (`tools/playtest/taxi_wrong.py`, `normal.py`), the till audit against the map. They go on every feature.
- Weak spot: sound. Timing against an animation can be measured from a recording (as the horns were); a wrong sound (glass smashing) needs a person, or a detector for objects breaking or colliding.

## 4b. Rockstar pieces left out (audit of every feature doc, 2026-12-04; Joe to pick)

Joe: copy GTA Online exactly; nothing gets left out without his OK. From the docs' "left out" / "still to do" / "not done" lines:

**Put back (2026-12-08):** the drive-in's `NETWORK_SET_IN_MP_CUTSCENE(TRUE, TRUE)` and `SET_LOCAL_PLAYER_VISIBLE_IN_CUTSCENE(FALSE, TRUE)` and the same `NETWORK_SET_IN_MP_CUTSCENE` in pd_mission's mocaps (their `RUN_MOCAP_CUTSCENE`, left out 2026-11-24 for the same freeze; see Done). **Changed (Joe OK'd 2026-12-08: "If you think it's fine then it's fine"):** the mocaps' `SET_LOCAL_PLAYER_VISIBLE_IN_CUTSCENE` is `(FALSE, TRUE)`, theirs `(TRUE, FALSE)` (local: ours plays a copy of the player; remote: theirs left the player invisible to everyone else for good in FiveM, and nothing clears it). The run's members still hide each other's real peds during it.

**Left out of the drive-in (2026-12-07; none applies here; Joe OK'd leaving them out the same day):** the heist-only parts of their scene 3 (the `Heist_Veh_ID` crate checks, the Granger's speech), the office garage's audio scene, their older entry branch without `bUseNewEntryAnims`.

**Not built yet (Rockstar has it, it could be built here):**
- Property: scene 2, on foot into the garage from the street (a fade); the drive-out's clone; walking out of the 10-car garage's lift when coming in from the street; the garage's big door walks you out as you step in (ours: Press E); the apartment entrance walks you in (ours: Press E, Joe now wants theirs, see section 3); the buzzer answered from inside and guests; exterior model hides; custom apartment style IPLs; the replace-vehicle menu when the garage is full; getting on a bicycle from its bracket; their per-model vehicle table; the text messages after a purchase or a claim (the phone keeps no texts); the Mechanic's and Mors Mutual's cooldowns and their spawn search; the impound's "your vehicle was destroyed" calls; the TV's CCTV / spectate channels and the radio; the shower's singing meter and the bathroom door lock.
- Car mod: Pay 'n' Spray (theirs is in the same file); LSC's sell value minus the repair cost.
- Guns: the gun light rig (one shop); a clerk who can be robbed or shoots back; picking guns with the mouse.
- Robbery: the plain till-emptying flow for a post with no till on the map.
- Barber: the penthouse station and the waiting sofa.
- Phone: the Eyefind email inbox, Maze Bank's balance pages, yacht naming, Snapmatic quick launch (second Up), the long press for the latest text, the mouse wheel on the home screen; real prices for the newer website cars.
- Clothing: the clothes newer than build 3258 (FUTURE.md); masks, one-piece suits and mission gear.
- Heists (parked 2026-12-08, `FUTURE.md`): what isn't built is in `tools/heist/coverage.md` (protect, minigames as theirs, crowd control, spectating, the aggro rules, the Casco mocap...).

**Left out because it has no home here (Joe's design, or the place doesn't exist):** rank / award / story unlocks, sales and discounts (everything is for sale from the start); crews (colours, emblems); the tattoo parlour in the LS Car Meet; mod shops in offices, hangars, bunkers, the Arena, the Avenger; aircraft and boats at LSC; Mk II weapons (a bunker workshop), the shooting range, parachute bags and smoke trails; Online's key-fob hydraulics (Interaction Menu > Vehicles); custom plate text (needs their moderation service); the Interaction Menu cut down to Joe's rows; the Eclipse Blvd Garage (their source is unfinished); the stock-market sites (blocked in Online too).

## 4c. Shop robberies, the next level (Joe, 2026-12-21): ideas, once the robberies as they are now are known to be rock solid

Not started. The order: the robbery reports in section 3 fixed and checked, then this, then the police rework (section 2) (Joe, 2026-12-21: "these should be done before police rework"). So the alarm and the "police will be called" warning work on today's wanted level, and the police rework later moves them onto its dispatch. Joe will settle the details (my suggestions of 2026-12-21: memory that fades, prompts, subtitles, talking the clerk down) when the work starts. Joe's ideas, grouped (his words, lightly tidied):

**The clerk talks.** More dialogue from the shopkeeper. For now as text: above their head, and maybe in the chat window or a box on screen (Joe: "idk", to decide).

**The clerk reacts to how you walk in:**
- Wearing a mask or helmet: they warn you to take it off or the police get called. Every time you walk in masked (Joe, 2026-12-21: "fair").
- A gun out: the same warning. If long-arm holstering comes back, a long gun on the back counts too.
- Masked, then pulling a gun: they may already have a hand on a silent alarm and trigger it.
- Walking in already aiming: no time to reach the alarm.

**Shops remember being robbed:** a shop robbed often gets more aggressive and more likely to have a gun. With a mask on, its clerk might pull a gun and warn you; pull yours and they start shooting.

**How you rob (Joe is 50/50):** keep it as now (aim and the clerk reacts, as in Online), or aim at the clerk and press E to rob ("Press E to rob" while aiming). Maybe another key to make them walk slowly away from the register into open space.

**Any ped at gunpoint:** while aiming at an NPC, a key to make them get on the ground, or to rob them. Maybe a way to send them to a chosen spot. The same for the shopkeeper once they're out from behind the counter.

**Notes (mine, for when it starts):**
- It overlaps the police rework (section 2): the silent alarm and the "police will be called" warning are a report with a delay, like its witnesses. Since this comes first, keep the alarm's "report the crime" step in one place, so the rework can swap the wanted level for its dispatch there.
- "Robbed often" needs per-shop memory on the server (robbery count and when), so every player sees the same clerk.
- Section 4b's "a clerk who can be robbed or shoots back" (the Ammu-Nation clerk) belongs here too.
- Long-arm holstering isn't in the game now: it would be its own item first.
- The later, voiced version (talking to them out loud with an AI) is in `FUTURE.md`.

---

## 5. The heists: parked (Joe, 2026-12-08)
- "I think I got ahead of myself, they're further down the line if I even keep working on that at all." What was left is in `FUTURE.md`, "Rockstar's console heists".

---

## Done
Finished items are in `ROADMAP-done.md` (newest first), kept out of this file so it stays cheap to read at the start of a session. When an item here is done and checked in the game, move it to the top of that file with the date and the commit.
