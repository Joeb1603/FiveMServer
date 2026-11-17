# Play-test findings (2026-11-17)

Real keyboard input (`tools/fivem/input.py`) for walking, driving and menus; state read back through the dev exports; screenshots at the key frames. **Fixed** = changed and re-tested in this pass; **Open** = for Joe.

## Shop robberies (`pd_robbery`): all 59 posts

- **OK:** the 20 stores: clerk plays Rockstar's scene, the till drawer stands in for the map till, cash goes into the bag, the bag is thrown over the counter (it lands on the floor in front of the counter, as in their animation), hands up afterwards, cash taken.
- **Fixed:** in shops without their scene (clothes, Ammu-Nation, tattoo, barber, mask stall) the clerk only emptied the till when within 0.35 m of it and never turned to face it: at posts 21, 35, 46, 53 and 59 he stood 50-97° off, emptying the till with his back to it; in Paleto's tattoo parlour (48) he stopped 0.43 m short or wandered 5 m away. He now walks to the till, turns to it (within 15°) and then plays the till loop; re-tested at 21/46/48/53/59 (all within 4°). `pd_robbery/client/holdup.lua` `simpleEmptying`.
- **Open (polish):** Bob Mulét's salon (post 52): the hairdresser walks about 5 s to the reception till, so the server's emptying clock is nearly over when he gets there and he barely plays the till loop (1 of 6 samples). A spot nearer him, or starting the clock when he arrives, would fix it.
- Gun shops 36, 37, 40, 42, 43, 44 rolled "fights back" in the sweep: by design (armed clerks).

## Apartments and garages (`pd_property`): entry and exit at every building

Every building's front door (walking in with W, else the blue buzzer circle), the exit menu by walking into the exit, the exit cutscene, and the garage on foot both ways; ground under the player after each warp; map objects round the entrance before and after.

- **Fixed:** leaving property 15's garage on foot put the player inside the garage's own buzzer circle, and 2 s later they were taken straight back into the garage (and the client then thought it was inside while standing in the street). After leaving, refusals or backing out of a buzzer menu, a buzzer now waits until the player has stepped off it. `client/exterior.lua` (`buzzerHeld`), set wherever `buzzerCooldown` is.
- **Fixed:** leaving through the garage door left the gameplay camera where it pointed inside (you saw your own face). It is put behind the player, as on every other warp. `client/interior.lua` `exitToStreet`.
- **Fixed:** in a house's garage the row that goes up to the apartment read "Exit Apartment" (their label `MP_PROP_MENU2d`); it now reads "Enter Apartment".
- **Open (bug, needs a decision):** four stilt houses have **no interior** in this game build's map: 74 (2044 North Conker Ave), 75 (2868 Hillcrest Ave), 76 (2862 Hillcrest Ave), 79 (2866 Hillcrest Ave). `GetInteriorAtCoords` at their arrival spot is 0 and nothing is there, so the player falls ~16 m and lands outside (the client still thinks it is inside). The other 13 stilt houses are fine. Either their interiors need an IPL we don't load, or this build moved them; until then they shouldn't be sold.
- No missing or extra doors were found round any entrance after going in and out.
- Walking in with W didn't trigger at a few entrances where my test started in front of the door (4, 11, 18, 37, 39, 40 garages, 66, 69 garage, 73, 82); the buzzer circle took the player in at all of them. Probably my placement (3.5 m out along their heading, into a wall or step), not checked further.

## Apartment activities (`pd_property`)

One apartment of each kind (low 17, medium 10, high-end towers 1, stilt 66, custom 83), each activity started and ended with real keys.

- **Fixed:** the wardrobe stood the player with their root on Rockstar's floor point, so they were sunk to the hips in the floor and the camera (framed from the root) sat on the carpet. The spot now keeps the player's own height; the prompt's distance is measured flat (it was effectively 0.66 m because of the 1 m height difference). `client/rest.lua`.
- **Fixed:** the TV's Weazel channel (`PL_CINEMA_CARTOON`) stayed black; CNT played. The playlist only starts on this build when set to play from the start (`SetTvChannelPlaylist(..., true)`). `client/tv.lua`.
- **Fixed:** the TV showed nothing at all in the stilt houses and custom apartments (only black, though "Turn Off" was offered). Their TV is an AV unit model (`apa_mp_h_str_AvUnitS_*`) whose own screen carries the `tvscreen` target; the overlay put at the unit's origin (on the floor) never shows. The unit model is now linked too. Checked: stilt 77 and custom 83 play; low 17 and high 1 still play. `client/tv.lua`.
- **Fixed:** in the stilt houses the TV seats could never be sat in: their seat boxes are 1 m tall from the floor, and a standing ped's position (about 1 m up) is on the top edge, so the test never passed. Boxes get at least 2 m of height now (ours). `client/tv.lua` `nearestSeat`.
- **Fixed:** the mess (empty bottles and so on) never showed on the next visit: it was applied the moment the props came back, when the ped often isn't in the interior yet (`GetInteriorFromEntity` = 0), and it never tried again. It now waits for the interior (up to 10 s). Checked: 2 drinks in custom 83, out and back in → `Apart_Hi_Booze_A`. `client/activities.lua` `applyMess`.
- **OK (all five kinds, plus stilt 77):** every drink and the bong (high-end: wheatgrass, wine, old whiskey with E for a second glass and right mouse to stop, bong; custom and stilt: the new wine, whiskey, wheatgrass, bong), both bed sides (the "get out" prompt comes after 7-9 s of getting in; right mouse then gets out in 5-7 s; pressing earlier does nothing, as theirs), shower, wardrobe, TV, radio (1 or 3 units).
- Activities only answer once their props exist, a few seconds after arriving (a wine pressed straight after walking in did nothing). Not changed.
- **OK (low and medium):** beer (8 s) and bong (20 s, STONED effect) with their props, bed in and out (right mouse), shower in, steam, out (right mouse), wardrobe opens and closes, TV sit (E) / watch (E) / on / channel (D) / volume (S) / back / stand up, radio use / on (E) / next station (D) / off / leave (right mouse).
- The radio only changes station while it's on (their server rule), and the TV seat prompt only shows from in front of the sofa (standing on the cushion counts as the seat being taken).

## Car mod shops (`pd_carmod`): all six

Driven in with real W from 12 m out, backed out of the first page with real Backspace; the camera, doors and car logged throughout.

- **OK, every shop:** the car is held (frozen, engine running), the door is shut during the visit, open for the drive-out and locked again afterwards; the car ends outside, free. The intro and outro camera jumps all happen under a fade. Benny's first visit (talk + three shots) took 41 s and then opened the menu.
- **Fixed:** the "Repair vehicle" row was blank (no text, no price) and so were the Loss/Theft Prevention and Sell rows: they were put straight into NativeUI's item list, which skips what `AddItem` sets up. They are now added with `AddItem` and moved into place. `src/CarModShop/Repair.cs` (`InsertItem`), `Services.cs`. Checked: "Repair vehicle $260", paid with Enter (bank first), engine, body and window fixed.
- **Fixed:** a car that reached the shop on its roof stayed on its roof (seen at La Mesa after my test car flipped on the way in): placing the car only set its heading. It now sets the whole rotation upright. `pd_carmod/client/session.lua` `place`. (Their shop has no upright check either; an upside-down car normally can't drive in.)
- **Fixed:** at Beeker's (no intro: the car is worked on in the forecourt) the mechanic stood between the camera and the car and filled half the screen. While a visit is on he isn't drawn for that player when within 2 m of the camera (ours). `pd_carmod/client/mechanic.lua`.
- **OK:** Tracker with no garage → `CMOD_NOGAR`, nothing charged; Full Coverage locked without the tracker; selling a street Sultan ($5,565 to the bank, car gone, visit over); a second sale within 48 minutes → "Sorry - we don't need any vehicles right now."; spoiler bought ($750 from cash, fitted); a Muscle rim (wheel type and rim match the row, fitted badge); neon colour without a layout → "your vehicle must have Neon Layout".
- **Minor, not changed:** in the country shops a car stopped right against the garage door puts the front camera inside the wall (the camera has no collision). Driving in normally it stops further out and the view is fine.

## Clothes shops, Interaction Menu, other shops

- **OK (Ponsonbys, real Enter):** suit jackets explain what goes under them ("Goes over your White Tucked", "Comes with a White Shirt under it"); a sports coat bought ($1,800); the Valentines Blazer locked with these trousers (their tux rule); the Vest Tie and Loose Bow Tie locked under a sports coat; a USA bow tie bought and drawn on the collar; "No Jacket" puts the shirt back out with the bow tie still on.
- **Open (polish):** after "No Jacket" that row disappears and the highlight lands on the next jacket, which is previewed, so the player sees a jacket back on straight after taking it off (the saved look is right). Keeping the highlight on a "none" row, or not previewing until the player moves, would fix it.
- **Fixed:** the Interaction Menu's Outfit row said "Choose with left and right" with only one saved outfit (left and right do nothing then). It now says "Select to wear it." unless there are several. `pd_interaction/client/main.lua`.
- **OK:** the Interaction Menu draws no arrows anywhere; rows that don't apply (Helmet Visor, Hood, Jacket on this top, Earrings and Bracelets with none owned) are greyed.
- **OK:** dying in a clothes shop menu or a car mod visit ends it cleanly (not frozen, visible, not invincible, inventory free, no script camera); a wanted player at an apartment door is refused with their help text.
- **OK (one screenshot each):** the Ammu-Nation wall, the tattoo parlour's list and the barber's beard list: no text overlapping or outside its box.
- A shop refused a player teleported in from far away until its clerk had been created (dev teleports only; walking in, the clerk exists long before the door).

## Not covered

Anything needing a second player; the phone and browser (unchanged since their own check on 2026-11-17); gun, tattoo and barber purchases (only their menus were looked at); Benny's upgrade; garage drive-in and drive-out with a car (only on foot); the radio's heist-room unit.
