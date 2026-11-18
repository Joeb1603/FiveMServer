# Play-test feedback

Joe's notes from play-testing, 2026-11-17, sorted by area. Wording is kept close to his. Items marked **(question)** ask how something should be (or how GTA does it) rather than report a bug. Tick an item off (`[x]`) once it is fixed and checked in game.

## Overnight pass (2026-11-17/18): where things stand

Fixed items are ticked, each with a note on what it was and how it was checked. Still open, each with a note and a question for you:

- Things I couldn't reproduce or see: lift doors, apartment garage doors, the camera/door at the exit, the LSC door from inside, the fallen telescope, the clothes shop robbery's line-up.
- Decisions for you: the bowtie over the open-collar shirt (Rockstar allows it), respray only after repair (GTA's rule), the mechanic's menu timing (GTA's), linking hair/beard/eyebrow colours (GTA doesn't), Dynasty 8's card label (the site can't do it).

Checked by eye on 2026-11-18 (OBS works through the virtual display): the LSC door now rolls up on camera; the head tattoo zoom frames the head (and Page Down now zooms on a keyboard, as the hint says); all seven barber circles sit on the floor. Masks and the Eclipse Towers window were fixed after that (see their items).

## Los Santos Customs (`pd_carmod`)

- [x] The car's wheels can still be turned (steered) while in the shop.
  - Steering and handbrake are off during the visit (held A: steering angle stays 0).
- [ ] **(question)** Is respray only available once the vehicle has been repaired? (Their `CMM_MAINTAIN` hides it until repair is paid: check that this is what GTA does.)
  - Yes: their menu hides Respray (and Benny's upgrades) while the car needs repairing; that's GTA's own rule, left as it is. Untick if you'd rather have it always shown.
- [x] Selling the vehicle just spits you out inside Los Santos Customs.
  - Now you're put outside the shop door under the fade (checked at Burton).
- [ ] The LSC door looks weird from the inside.
  - Recorded the drive-out with OBS (2026-11-18): the door was up before the picture came back; now it opens just after, and rolls up on camera (half up at 1.75 s, open at 2 s, car out at 4.5 s).
  - Looked at Burton's from inside, open: it's the map's own door, a flat panel tilted up under the ceiling. What looked wrong (a gap, flicker, half open, clipping)? The fixes to its timing above may have been it.
- [x] The garage door shuts very quickly, and there is no opening animation when you leave. Once the opening animation didn't play at all when it opened.
  - The door was snapped shut as soon as the car was accepted (still in view), and opened before the fade-out on leaving, so it was already up when the outro began. Now it rolls down at its own speed until the screen fades, and is only opened once the car is in place for the outro. The roll itself wasn't caught on camera (screenshots lag); look at it next time.
- [ ] The mechanic's menu doesn't come up until he has finished talking. Is that right? It should come up sooner.
  - The menu doesn't wait for him: it opens when their intro ends (the car has stopped and the intro camera has finished moving), as in GTA. Opening it earlier would cut the intro camera off. Left as GTA's; say if you want it earlier anyway.
- [x] Previewing horns is too short.
  - Every horn played 1 s; now their own length per horn (1 to 15 s).
- [x] Wheel colour just says "Free" before you have custom wheels. It should be greyed out, and if clicked say to get wheels first, if that is what real GTA does.
  - It is what GTA does: greyed out with "Fit custom wheels first." on stock wheels. And with custom wheels it now opens the colours (it never did: every car's menu was recorded on stock wheels). Checked: rim bought, colour page opened, colour bought.
- [x] The whole wheel menu seems bugged: every row shows a notification saying it'll be done next time you leave. That notification isn't wanted.
  - Gone (it followed every purchase on an owned car).

## Apartments and garages (`pd_property`)

### Doors, entering and leaving
- [ ] Elevator doors don't open and close properly.
  - Looked at both lift transitions in screenshots (garage to apartment and back): the doors open, you walk through, they shut. Couldn't see what goes wrong; tell me where (which property, which way) and what it looks like.
- [ ] Apartment garage doors are generally glitchy.
  - Not reproduced. The door scenes now play with the lift and garage fixed up (see above). Which door (the building's street door, the lift, the door to the stairs) and what it does?
- [x] Walking towards the apartment door makes you enter it automatically.
  - Online does walk you in; now it says "Press E to enter your apartment / garage" (door locate and buzzer marker). Driving into a garage stays automatic.
- [x] When you enter an apartment, the walls glitch: they go transparent for a second, then come back.
  - The apartment's mess entity sets were refreshed (RefreshInterior) every time you walked in, just after the fade, which reloads the interior for a moment. Now only refreshed when the mess actually changed (logged frame by frame: the interior no longer drops out).
- [x] The Exit Apartment menu doesn't go away when you walk away from the door.
  - It (and the building's buzzer menu) now closes when you walk 1.5 m away.
- [ ] Sometimes the camera or the door seems glitchy inside the apartment when walking towards the exit door.
  - Possibly the exit menu popping up as you reach the door (it now goes away when you step back), or the camera against the locked front door. If it happens again, which apartment and what the camera does.
- [x] Can't get out of the garage properly: you should be able to leave through the big garage doors, and enter by them, not by the elevator.
  - Yes, Online lets you walk out of the big door. Now: "Press E to leave through the garage door" at it, and coming in on foot from the street you stand just inside the big door (no lift scene).
- [x] Went into the stilt house garage, came down the lift and ended up in another garage of mine.
  - The other garage's cars leaking into the reused bucket (same fix). The lift itself goes to the right house: checked.
- [x] Leaving the garage on a bike is glitchy.
  - The scene's drive-to ran before this client controlled the new bike, so it sat in the doorway for 5 s; now it rolls out, then control comes back.
- [x] You don't automatically get out of the vehicle when you drive it into the garage.
  - Now you (and passengers) get out once the fade lifts. (Online leaves you sitting in it.)

### Garage cars
- [x] Duplication: two of the same bike in the garage.
  - Fixed: a garage car made after its instance closed (its spawn still waiting) was never deleted, and landed in the bucket the next instance got straight away. Spots are now reserved before the car is made, a late car is deleted, a closed bucket goes to the back of the queue, and a 10 s sweep deletes any garage car its instance doesn't know.
- [x] Another car duplicated when going back into the garage with the bike. (Same cause as above.)
- [x] **(question)** Should the personal vehicle always have a blip? After getting it back from Mors Mutual it couldn't be found on the map.
  - Yes, as in Online. The blip only existed while the car was streamed in (about 400 m); now it shows from anywhere (the server says where it is).

### Activities
- [x] Wine bottle is still there when you pick it up to drink.
  - Most activity props never made it: the server checked the objects before it had heard of them, the client read their network ids before they had one, and it searched for the map's bottles while you were still outside watching the door cutscene. The ones left out were never deleted either, so copies piled up in the bucket (a second bottle on the counter). All three fixed; leftovers are swept; checked in Eclipse Towers (whiskey) and the stilt house (wine: bottle, pour and glass all move).
- [x] Stilt apartment: the wine glass doesn't fill with wine. (Same cause: the pour prop was missing.)
- [x] Whiskey bottle doesn't move and whiskey doesn't go into the glass. (Same cause.)
- [x] The prompt to drink is still shown while you are drinking.
  - A frame between pressing E and the drink starting showed it again; fixed.
- [x] Using the bong while holding a gun: the gun should be put away.
  - The gun may be out in a property (2026-11-18, Joe), but every activity (drinks, bong, bed, shower, TV seat, radio) puts it away and it can't be drawn until the activity is over; a robbery search too. Checked with a pistol: the bed and the bong, real E, drawing it mid-animation is undone.
- [x] Shower door opens again too late.
  - Their own timing puts you outside the shower (phase 0.5 / 0.55) before its door opens (0.76 / 0.8); only their stilt houses wait until 0.89. Now 0.89 everywhere (ours), so the door opens first.
- [ ] The telescope had fallen over somehow.
  - Not seen again. Likely the piled-up activity props (above) knocking things about; those are gone now. Tell me if it happens again.
- [x] No floor circle for changing clothes, the shower etc. Ideally there should be one for every interaction.
  - The shops' blue circle now marks every apartment interaction: drinks, bong, shower, wardrobe, each bed side, each TV seat, each radio (the garage's too). Hidden while you use one; the test menu's circle switch turns them off too.

### Eclipse Towers
- [x] The view out of the window is janky: you can see the building ledge.
  - Ported their exterior hides (the roof vents and air-con units on the tower's lower roof, while you're inside; also one prop each at two stilt houses).
  - The floating balcony slab was the tower itself, half drawn round the apartment. Rockstar culls the building's own exterior models every frame while you're inside (`CULL_MODEL_NAMES_OF_BUILDING`, for every high-end, custom and stilt apartment), which wasn't ported. Now it is; checked from the telescope window: the slab is gone and the view down is clean, and walking out the tower is back.

## Wardrobe and clothes (`pd_clothing`)

- [x] Arrows still show under Bracelet in the wardrobe and it says "Owned": that doesn't make sense.
  - The arrows now count the colours you own ("2/4"); a single colour shows "-". The arrows themselves are NativeUI's on every list row; hiding them for single colours would mean a different row type throughout the menu. Say if it still bothers you.
- [x] Accessories should be split into categories, not all on one page.
  - The wardrobe now has the shop's groups (Gloves, Ties, Watches...), only those you own something in, each with its "None".
- [x] Maybe a "None" option for masks.
  - Always there now, in the wardrobe too.
- [x] You can still wear a bowtie with the white office shirt unbuttoned.
  - Done (2026-11-18): ties and bowties are locked over every Office Unbuttoned shirt ("Ties don't go with an unbuttoned collar."), and putting one of those shirts on takes the tie off. Checked in a shop.
  - Rockstar's own neck rules (which the shop copies) offer and keep the bowtie over White Office Unbuttoned, so GTA Online allows it. Blocking it would be a rule of ours, and the game data has no "open collar" mark to base it on. Do you want ties and bowties blocked over open-collar tops (I'd build the list from photos)?
- [x] The camera goes through the wall in the wardrobe menu.
  - It stops 0.3 m short of walls (shops too). Checked by turning it round behind you in the Eclipse Towers wardrobe.
- [x] Rename outfit doesn't work.
  - The key was read as an enabled control, which NativeUI switches off while its menu is up. Fixed; renamed an outfit with real keys. (On a keyboard the Rename key is Space: the button hints show it.)
- [x] Some very bad mask clipping.
  - Rockstar's rule was missing: while a mask tagged `SHRINK_HEAD` is on (145 masks per sex: balaclavas, ski masks and most of the rest), GTA Online gives the player the model's small default head and no face features, and puts the character's own head back when it comes off. Ported (`pd_clothing/client/headshrink.lua`); saves always keep the real head. Checked: the Black Tight Ski (52) covers the cheeks completely, on the player and in the mask shop's preview, and the real head comes back when the mask comes off.

## Interaction Menu (`pd_interaction`)

- [x] Option for an automatic bike helmet.
  - Interaction Menu: "Auto Bike Helmet" On/Off (On is the game's normal behaviour), kept per player.
- [x] Toggle for "safe" tattoos: when off, overlapping tattoos can be worn.
  - Interaction Menu: "Safe Tattoos" On/Off, per character; the parlour's server and menu follow it (off: nothing is taken off or hidden).
- [x] Quick GPS to owned properties.
  - Interaction Menu: "GPS" lists each of your properties' apartment and garage entrances; picking one sets the waypoint.

## Shop robberies (`pd_robbery`)

- [x] Ammu-Nation robbery is buggy: after walking around a bit, the clerk wasn't facing the register when getting the money out, and the till played no animation.
  - Once he started emptying the till he was never checked again, so a turn or a nudge left him at it facing the wrong way; now he squares up again (and stops watching you while he does it). In the shops without Rockstar's hold-up scene (Ammu-Nation, clothes, tattoo, barber) the map's till has no drawer to open: only the 24/7s, Rob's and LTD have the till animation, from their scene.
- [ ] Clothing shop robbery didn't line up, and the assistant got scared again once the till was emptied.
  - Ran one at Ponsonbys: she reaches into the counter by the screen, and when done puts her hands up (every hold-up ends that way, as GTA's). Was "scared again" the hands-up, or something else (a scream, the startled jump replaying)? And which shop didn't line up? The facing fix above (she squares up to the till again) may be what you saw.
- [x] Where a shop has several tills, make the second one robbable by the player.
  - 14 of the 20 hold-up stores have a second register (found in game, tools/robbery/second_tills.py; the Rob's Liquors have one). During a hold-up, stand behind it and press E: the same empty-it-by-hand scene and money as the first till by hand, once per robbery. Tried at the Strawberry 24/7.
- [x] Putting the gun away should let shopkeepers serve you again straight away; at the moment there seems to be a delay.
  - It was 10 s after the last time a weapon was seen; now 1 s after you put it away (the server checks).
- [x] Walking into a barber's with a gun drawn, the barber is completely unfazed and casually walks over and starts emptying the till.
  - Her wary animation was playing but barely shows; now a stressed face too, and in shops without their scene the walk to the till is a scared walk, a little faster.

## Tattoo parlours (`pd_tattoo`)

- [x] Looking at a head tattoo and zooming zooms into the chest.
  - Their zoom only lifts the shot 7 cm from chest height; ours aims it at the head. Not looked at in game yet.
- [x] No need for the "new item" stars. (Gone.)

## Barbers (`pd_barber`)

- [x] The floor circle at one of the barbers was in the air.
  - The floor was found from 1 m above the top of the shop's box, about ceiling height, so in some shops it found the ceiling. Now it looks from just above the floor. Not checked at every barber.
- [x] No need for the "new item" stars. (Gone.)
- [ ] **(question)** No eyebrows: has the character always had none, or did it happen when clicking the Eyebrows menu?
  - You have eyebrows: style 19, full opacity, black, both in the saved look and on the ped. Nothing took them off; style 19 may just be a thin one. The barber's Eyebrows menu can change them.
- [ ] **(question)** Should hair, beard and eyebrow colour be linked by default?
  - GTA Online keeps them separate (the creator and the barber each have their own colour). I can add a "match my hair colour" option if you want it.

## Phone and Dynasty 8 (`pd_phone`)

- [x] An owned property shows the OWNED banner but its card still says BUY: it should say SELL.
  - The movie reads that one label for every card when the site loads (tested: changing it later does nothing), so one card can't say SELL. Now, when you own any Dynasty 8 property, the cards say VIEW; your property's page then says SELL PROPERTY. With nothing owned they still say BUY.
  - Not possible the way the site works: the movie reads the cards' "BUY" text once for all cards when the site loads, so one card can't say something else. Its details page does say SELL PROPERTY.

## Ammu-Nation (`pd_guns`)

- [x] Option to buy the maximum number of sticky bombs.
  - On any throwable's hook, X / Space switches between one and as many as you can carry (the row shows "x10" and the total). Bought 25 sticky bombs that way.

## HUD and notifications

- [x] Notifications in the top right cover the money.
  - Two things: ox_lib's notifications now default to the top middle (anyone who picked a position keeps theirs), and the game's own "cash / bank" corner display the phone's browser switched on read GTA's stats ($0) and could stay on: it now shows your real money while browsing and always goes away after.
- [x] Annoying green pop-up when you spend money.
  - qbx_hud's cash/bank pop-up on every change is off.

## New features

- [x] With a pistol (any kind) out, a single-player-style carjacking at gunpoint when stealing a car.
  - With a pistol of any kind in hand, F at a slow car an NPC is driving: you hold the gun on the driver, they get out with a hand up and run, passengers too, and you get in. Any other weapon: GTA's usual pull-out jack. Tried on a parked Asea.
