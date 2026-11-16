# GTA Online's apartments and garages (`pd_property`), with personal vehicles

## Context

Joe wants GTA Online's apartments and garages: buying them, going in, and storing cars, done exactly as Online does it. Existing systems may be binned. Today housing is `qbx_properties` (6 apartments handed out by the test menu, its own stash/wardrobe points), garages are `qbx_garages` (public lots, job garages, depots), cars come from `qbx_vehicleshop`'s PDM dealer, and the phone's Dynasty 8 and car websites end on "Purchase Failed". The DB has one character and no cars or properties, so nothing needs migrating.

As with the shops, Rockstar's own code (`stuff-for-claude/GTAV Source/script/dev_ng`) is *run* by our interpreter (`tools/clothing/rscript.py`) for everything that is data, and the per-frame behaviour is written in Lua following their procedures (their numbers and labels). Nothing is copied. The main pieces of their code:

- `multiplayer/scripts/modes/freemode/Ambient/AM_MP_PROPERTY_EXT.sc` (16k lines): entrances, buzzer, entry menu (`SETUP/HANDLE_PROPERTY_OPTIONS_MENU` 2195/4603), for-sale sign purchase (`HANDLE_PURCHASE_LOCATE` 10777, `PURCHASE_PROPERTY` 4085), driving in (`IS_PLAYER_DRIVING_INTO_PROPERTY_GARAGE` 1156, `HANDLE_WARP_INTO_GARAGE` 8580), walk/drive-in cutscenes.
- `AM_MP_PROPERTY_INT.sc` (75k; also offices/clubhouses/yacht, mostly unneeded): exit menu (21724), garage cars (`MAINTAIN_CUSTOM_CARS` 29607, `CREATE_MODDED_CAR_FOR_GARAGE` 29250), driving out (`CAN_PLAYER_DRIVE_OUT_OF_GARAGE` 31542, `CREATE_VEHICLE_WHEN_LEAVING` 23074), elevator (`MOVE_PLAYER_BETWEEN_GARAGE_AND_HOUSE` 23443), buzzer (60894), activities (50424), TV (45569), shower (62226), exterior model hides (24680).
- `include/public/net_realty_new.sch`: instancing (11271/11428), blips, replace-property menu (3934/4611), garage-full replace-vehicle menu (2553), custom apartment IPLs (8059), `IS_VEHICLE_SUITABLE_FOR_PROPERTY` (14553: refuses cop cars and other invalid PV models, another player's PV, trailers, NPC passengers, and website "premium" cars unless they are your PV, pointing to their site).
- `net_realty_details.sch` (62k, data): `GET_MP_PROPERTY_DETAILS_FULL` (32060) fills `mpProperties[]` (struct `MP_Property_Global_Common.sch:781`), `GET_BUILDING_EXTERIOR_DETAILS_FULL` (26416), `GET_BASE_INTERIOR_LOCATION` (1369), `GET_GARAGE_DETAILS_FOR_SIZE` (17746), `GET_FOR_SALE_DETAILS` (37417), doors (34621), fake drive-in data (38263), values (30160). Inside positions are stored once per base shell and rotated onto each property (`GET_POSITION_AS_OFFSET_FOR_PROPERTY` 15816); the shipped game reads them from metadata (`GET_BASE_ELEMENT_LOCATION_FROM_METADATA_BLOCK`), the source also has them as debug tables (`*_FOR_GENERATING_XML`).
- Cutscenes: `net_realty_1..6_scene_public.sch` (walk in, on foot into garage, drive in, walk out, on foot out of garage, drive out): literal pans, cuts, walk markers per building and entrance.
- Saved vehicles and the personal vehicle: `net_saved_vehicles.sch` (13 display slots per owned slot: 10 cars + 3 bike brackets, `MP_Globals_Saved_General.sch:84-183`), `net_ambience.sch` (`MAINTAIN_MP_SAVED_VEHICLE` 9292), `AM_CONTACT_REQUESTS.sc` (Mechanic 10334, Mors Mutual 13164), `net_impound.sch` (`MAINTAIN_PV_IMPOUND` 656).
- Buying: `appInternet.sc` `BUY_MP_PROPERTY_FROM_WEBSITE` (20132, trade-in at half the stored value) and `DO_BIGASS_VEHICLE_BUY` (12588). Owned slots for apartments/garages: `PROPERTY_OWNED_SLOT_APT_1..10` (0-4, 7, 23, 24, 27, 28).
- LSC's Online pages: `carmod_shop_core.sch` `CMM_INSURANCE` ("Loss/Theft Prevention") and `CMM_SELL`.

## Decisions

| Topic | Decision |
|---|---|
| What is sold | Everything Dynasty 8 lists: properties 1-85 (low/mid/high apartments, stilt houses, standalone 2/6/10-car garages, the Eclipse Towers custom apartments with their 8 styles), plus the Eclipse Blvd Garage (129, its own system) as the last milestone |
| How many | Their apartment/garage owned slots (up to 10). Buying another goes through their replace menu: trade one in for half what was paid |
| Where you buy | Dynasty 8 on the phone, and the for-sale sign at the building, as Online |
| Prices | Online's own (Dynasty 8 already shows them). No daily utility bills or mechanic wage (Joe) |
| Spawning | Unchanged: joining and dying both put you at the PD (Joe) |
| Getting cars | Street cars driven in, by their rule. The car websites sell for real and deliver to a garage with their garage picker and replace menu (Joe). `qbx_vehicleshop` (PDM) is removed (Joe); Larry's used-car lot (`qbx_vehiclesales`) goes with it (not in Online; Online sells cars at LSC) |
| Personal vehicle | Online's: the blip, one out at a time, back to its spot when another comes out, destroyed / insured state. Mechanic and Mors Mutual as phone contacts, LSC's Loss/Theft Prevention and Sell pages (Online values, since the cars cost Online prices), the police impound (Joe) |
| Activities | Wardrobe, bed, shower, TV and radio, seats, whiskey, cigarettes, bong and the mess they leave (Joe). No heist board or strippers |
| Instances | FiveM routing buckets, one per (owner, owned slot): Online's script instance + concealing, but cars stay apart too (the low/mid shells and the three garages are shared coordinates) |
| Friends / crews | FiveM has neither: every player counts as a friend in their menus, and nobody is taken inside without pressing the key themselves |
| Menus | Their script menus (`menu_public.sch` "custom menu") rebuilt in C#/NativeUI from recorded `ADD_MENU_ITEM_TEXT` rows, as `pd_carmod` does |
| Interaction menu (M) | Online's, cut down (Joe): only the apartment rows (Apartment Style in your custom apartment, Invite to Apartment inside your apartment), Style's clothing rows (Accessories, Outfit, Helmet Visor, Hood, Jacket) and Kill Yourself. Everything else in it (Quick GPS, Inventory, Vehicles, Services, Action/Walk/Mood, Passive...) left out. `qbx_radialmenu` (ox_lib radial, Z) stays; it overlaps a little (its clothing commands) |
| Changing a custom apartment's style | As Online: from inside, interaction menu > Apartment Style. Selecting a style previews it live (fade, IPLs swapped), selecting it again asks to confirm and charges that style's price (`GET_MP_PROPERTY_INTERIOR_VALUE`); nothing back for the old style (`am_pi_menu_header.sch` 20229, 35350) |
| Public parking, job garages, depots | Gone with `qbx_garages` (Online has none) |

## What the player gets

- **Outside:** blips for owned properties (their sprites), for-sale signs, each building's entrances with their markers and help text. On foot at the door: their entry menu (enter your apartment, the garage, buzz another owner). Driving up to the garage door: their checks and refusal help, then their drive-in (a real or "fake" drive-in by size type) into your garage.
- **Inside:** the right shell (shared low/mid studio, per-apartment high-end shells in the real towers with live windows, stilt houses, the custom style IPLs), their exterior model hides, exits through their exit menu with their walk-out scenes, the elevator between apartment and garage.
- **Garage:** your stored cars on their spots (bikes on the brackets) with their overhead text. Get in and drive to the door: their drive-out scene, and the car is your personal vehicle. Garage full when driving in: their replace-a-vehicle menu.
- **Personal vehicle:** its blip, only one out (taking another out sends the first back), destroyed state. Mechanic on the phone brings a stored car to you; Mors Mutual replaces a destroyed insured car; LSC sells insurance/tracker and buys cars; the police impound takes a personal vehicle as their rules say, and you pay at the yard to get it back.
- **Buying:** Dynasty 8 purchases go through (success page, money taken, trade-in menu over the browser when needed); car sites deliver to a garage. Failures show their own reasons.
- **Guests:** buzz an owner from the door; the owner accepts from inside, or invites players from the interaction menu (the invite reaches them as Online's, in the phone); guests leave when the owner drops or the property is traded in (their kick texts).
- **Interaction menu (M, GTA's own `INPUT_INTERACTION_MENU`, read directly like the phone key):** Online's menu with the player's name as title, showing only: Apartment Style (owner, in a custom apartment), Invite to Apartment (owner, inside), Style > Accessories (put on / take off owned hats, glasses, masks, earrings, watches, bracelets through pd_clothing's try-on rules), Outfit (outfits saved at the wardrobe), Helmet Visor, Hood (down / up / tucked), Jacket (open / closed), and Kill Yourself (their animation, their healthcare cost and 5-minute cooldown; death then goes through pd_core's respawn at the PD).

## How it is built

### Data pipeline (`tools/property/`, pattern of `tools/phone/` and `tools/carmod/`)

- **`dump.py`** (client): `elements` (the metadata native for every base shell × element, called by hash like pd_phone's unnamed natives), `labels` (English text of every label used), `doors`/interior checks as needed.
- **`rockstar.py`** (no client; needs the source): subclasses `tools/phone/rockstar.py`'s `Phone` (Online mode, tunables, `fill_properties()` at :478) and writes:
  - `rs_property.json`: every property and building (entrances, locates, buzzers, garage spots/exits/elevator, house elements via their offset maths, shells, IPLs and entity sets per style, model hides, for-sale signs, doors, blips, values, size types), cross-checking the metadata dump against their script tables.
  - `rs_scenes.json`: `Private_Get_NET_REALTY_n_SCENE` for scenes 1-6 × building × entrance.
  - `rs_menus.json`: entry, exit, replace-property and replace-vehicle menus recorded under simulated states (carmod's menu recorder, `tools/carmod/crawl.py:355`).
  - `rs_vehicles.json`: `IS_VEHICLE_SUITABLE_FOR_PROPERTY` per model on a simulated car (natives from `tools/carmod/raw/dump.json.gz`), `IS_VEHICLE_SUITABLE_FOR_DISPLAY_SLOT`, premium site per model, placement offsets.
  - `rs_buy.json`: `BUY_MP_PROPERTY_FROM_WEBSITE` and `DO_BIGASS_VEHICLE_BUY` success paths and each failure reason, the PV/mechanic/Mors/impound numbers.
- **`proprules.py`** (ours: bucket base, slot order, anything their code leaves to the game server), **`build.py`** → `pd_property/data/*.tsv` (buildings, properties, elements, garages, scenes, vehicles, menus, labels; a `version` row each) and `report.md`. **`drive.py`** drives it live (`goto`, `sign`, `buy`, `enter`, `garage`, `drivein`, `driveout`, `pv`, `instance`, `state`, `--shot`).
- After any `rscript.py` change, re-run the other tools' answers and check `git status` is clean (clothing, guns, carmod, tattoo, barber, phone), as CLAUDE.md asks.

### `[custom]/pd_property`

- `shared/data.lua` (readers, display-slot ranges, angled areas).
- `server/`: `db.lua`, `owned.lua` (buy, trade-in, exports `owned`, `buyFromWeb`, `devGrant`), `instances.lua`, `garage.lua` (display slots, garage cars, drive in/out), `pv.lua` (personal vehicle, destroyed, insurance, impound), `buzzer.lua`, `contacts.lua` (mechanic and Mors Mutual requests), console `pd_property_owned`.
- `client/`: `text.lua`, `exterior.lua`, `entry.lua` (scenes 1-3), `interior.lua` (shells, IPLs, styles, mess, hides, exits, elevator), `garage.lua` (car rules, scenes 5-6), `pv.lua`, `activities/*.lua`, `bridge.lua` (queues C# work for a Lua thread: the barber's `TRIGGER_EVENT_INTERNAL` crash), `dev.lua`.
- `src/PropertyMenu` (C#/NativeUI) → `PropertyMenu.net.dll`: entry/buzzer, exit, purchase + style, replace property (also over the browser), replace vehicle, garage picker.

### Interaction menu (`[custom]/pd_interaction`)

- Their code: `multiplayer/scripts/modes/freemode/Ambient/AM_PI_MENU.sc` and `include/public/freemode/am_pi_menu_header.sch` (`INITIALISE_MENU_ORDER` 8343 sets the rows; style toggles ~14641: `SET_HOODED_JACKET_STATE` then their combo check; apartment style 20229/35350; Kill Yourself `freemode_header.sch` `CAN_PLAYER_USE_KILL_YOURSELF` 8897 / `INIT_KILL_YOURSELF` 9097).
- C#/NativeUI menu (`src/InteractionMenu`), Lua bridge. Rows are offered by the resources that own them: pd_property (apartment rows), pd_clothing (Style rows: its C# `Look` resolver already runs Rockstar's try-on and combo check), itself (Kill Yourself).
- **pd_clothing learns the alternate forms:** `tools/clothing/rockstar.py` asks their `SET_HOODED_JACKET_STATE` / jacket toggle for every sold top (which drawable each state is, and the arms / under-layer their combo check then gives), the build writes `hood` / `jacket` rows, owning a top means owning all its forms, `Look.Normalized` and `client/fix.lua` keep a worn alternate form, and the shop lists jackets in the state you wear (their rule, already noted in CLAUDE.md). The photo checks run on the new forms (`fit.py run` resumes), and `equipcheck.py` shows nothing else moved.
- Outfits: saved at the apartment wardrobe (their wardrobe's outfit slots), per character on the server, worn from here or the wardrobe.

### Instancing

- Bucket per `citizenid:slot` from a pool (20000+n), players moved with `exports.qbx_core:SetPlayerBucket`, population on (traffic through high-end windows), player state bag `pdProperty = {key, property, part}`.
- Opens on the owner's entry (or an accepted guest); members leave on exit, death (pd_core's respawn under its black fade), logout, drop, resource stop. Owner drops → guests get their kick and walk out; empty → garage cars deleted, bucket freed.
- **Garage cars:** made by the server (`qbx.spawnVehicle` in the bucket, props applied by the owner client) only once someone is in the garage part, with state bags `vehicleid` (qbx/ox_inventory/pd_carmod convention) and `pdGarageCar`. The controlling client re-applies their freeze/lock rules.
- **Bucket changes never move a seated ped:** driving out deletes the garage car, moves driver and passengers to bucket 0, spawns the PV at their weighted exit spot with them seated, then plays scene 6. Driving in is the reverse (scene 3 in bucket 0, car saved and deleted, bucket change, garage car with them in it).
- The server alone tracks whether a car is in its spot or out, so a car never exists twice.

### Database and server checks

- `pd_property_owned`: `citizenid` (FK players, cascade), `slot` (their owned-slot index), `property`, `variation` (custom style), `value` (paid: trade-in is half), `bought_at`; PK `(citizenid, slot)`.
- `pd_property_vehicles`: `vehicle_id` (PK, FK `player_vehicles.id`, cascade), `citizenid`, `display` (their display slot number or NULL), `flags` (their OUT_GARAGE, DESTROYED, IMPOUNDED, INSURED, TRACKER bits). `player_vehicles` stays the record of model, plate and mods (`qbx_vehicles`, ox_inventory trunks, pd_carmod); its `state`/`garage` are mirrored for other resources.
- Every action is a server callback that re-checks: character loaded, position in the right locate, on foot / driver as needed, alive, not wanted, not cuffed, membership of the instance, ownership, price worked out on the server, cash then bank with a refund on a failed write, cooldowns. Refusal snippets cover each one.

### Edits elsewhere

- **pd_phone:** `tools/phone/rockstar.py` also records the success paths (`buying=False`); `client/browser.lua:174-186` calls `pd_property` instead of replaying the failure (property id from `noteSelection` :248, style from page 27), opens the replace menu while browser input is paused, then replays success or the matching failure. Vehicle sites (:167-172) buy through `pd_property` with their garage picker. Contacts app: Mechanic and Mors Mutual rows, the call screen and their call flow (dialogue as pd_carmod's mechanic does it).
- **pd_carmod:** Online's `CMM_INSURANCE` and `CMM_SELL` pages crawled in Online mode (`crawl.py`), added to the LSC menu for the cars their code offers them; buying sets the PV flags, selling pays their value and deletes the car (their sale cooldown). Benny's swapping an owned car tells `pd_property`. `garage_takeout.lua` retired.
- **bob74_ipl:** stop its loads of the interiors `pd_property` manages (the Eclipse Towers custom styles and the apartment mess entity sets); `pd_core:` comment, original backed up.
- **pd_core:** test menu entries (Apartments, Garages, Personal vehicle, Car websites) replace the old apartment/house/realtor/garages ones; `specials.apartment` calls `exports.pd_property:devGrant`.
- **Removed** (to `backups/removed-resources/`): `qbx_properties`, `qbx_garages`, `qbx_vehicleshop`, `qbx_vehiclesales`; `qbx_core` `characterDataTables` loses the `properties` line; their tables dropped after a dump. `qbx_vehicles` stays.
- **CLAUDE.md:** `pd_property` section, layout row, removed resources, the bob74 and qbx_core edits, known issues.

## Milestones (each checked in game before the next)

1. **M0 feasibility:** metadata native vs their script tables; every shell type loads with collision (low, mid, three garages, a high-end tower, both stilt types, a penthouse in each style); a server-made car in another bucket (who owns it, props, trunk); a seated ped changing bucket; traffic through a window; NativeUI over the browser movie; building doors. Snippets `property_m0_*.lua`.
2. **M1 data:** `tools/property/` pipeline and `report.md`.
3. **M2 server core:** tables, ownership, buy from the sign and dev grant, trade-in, instances; `snippets/property_refusals.lua`.
4. **M3 outside:** blips, sign purchase and style picker, entrances, entry menu, walk-in (scene 1), on foot into the garage (scene 2), buzzer.
5. **M4 inside and garage:** shells, styles, hides, exit menu, walk-out (scene 4), elevator; garage cars, drive-in (scene 3 or fake), replace-vehicle menu, drive-out (scene 6), on foot out (scene 5), passengers.
6. **M5 personal vehicle:** blip, one out, back to its spot, destroyed and insured state, cleanup on death/logout/stop.
7. **M6 buying online:** real Dynasty 8 purchase with the replace menu over the browser; car sites delivering to a garage; `qbx_vehicleshop` and `qbx_vehiclesales` removed.
8. **M7 phone contacts:** Mechanic (deliver a stored car) and Mors Mutual (claim).
9. **M8 LSC:** Loss/Theft Prevention and Sell.
10. **M9 impound.**
11. **M10 activities:** wardrobe (pd_clothing's owned clothes and their outfit slots), bed, shower, TV/radio, seats, whiskey, cigarettes, bong, mess.
12. **M11 interaction menu:** `pd_interaction` on M with Kill Yourself and the apartment rows (Apartment Style with preview and purchase, Invite to Apartment); then pd_clothing's alternate forms and the Style rows (Accessories, Outfit, Helmet Visor, Hood, Jacket).
13. **M12 Eclipse Blvd Garage** (property 129).
14. **M13 cleanup:** remaining removals, test menu, CLAUDE.md, `tools/property/PLAN.md` with a Status section.

## Verification

- `python tools/fivem/lint.py` after every Lua edit; deploy scripts build the C# menu.
- `tools/property/drive.py` end to end: buy an apartment on Dynasty 8 (`tools/phone/drive.py web` + `click`), walk in, elevator to the garage, steal a street car and drive it in (real W via `tools/fivem/input.py`), drive it out, check the blip and `pd_property_vehicles` / `player_vehicles` in SQL (`tools/fivem/db.py`), destroy it (snippet), claim on Mors Mutual, have the mechanic deliver another, sell one at LSC, get one impounded and pay it out, buy a car on Legendary and find it in the garage, trade the apartment in for a stilt house and check the cars moved.
- Interaction menu with real keys (M, arrows, Enter via `input.py`): preview and buy another style in a custom apartment, hood up / down and jacket open / closed on a sold hoodie and jacket (then `menu.py worn` and a screenshot), put on an outfit saved at the wardrobe, Kill Yourself (charged, respawned at the PD, refused again inside the cooldown).
- Cameras through `snippets/camlog.lua`; refusals through `property_refusals.lua` (threaded, like `robbery_refusals_extras.lua`).
- Not checkable with one client (to list in Known issues): guests, the buzzer answered by another player, two instances of one shell, what others see of the scenes, voice across buckets.

## Risks to check first (M0)

- The metadata native may answer nothing in FiveM: fall back to their script tables.
- A server-made car in a bucket with no client near gets no owner (no props): cars are made only when someone is in the garage.
- Timing of delete → bucket change → spawn-with-driver against `qbx.spawnVehicle`'s owner timeout.
- Bucket side effects: pma-voice (no bucket handling), ox_inventory drops, weather sync.
- Cars made by other resources (Benny's) must be handled as personal vehicles with no spot; cars newer than their 2022 source have no premium-site answer.

## Status

- **M0 (2026-11-16), checked in game with one client:**
  - `GET_BASE_ELEMENT_LOCATION_FROM_METADATA_BLOCK` (by hash `0x8fbc59b07727a89e`) answers in FiveM: blocks 0-4 (the apartment shells) 617 elements each, blocks 5-9 more (yacht, offices, clubhouses). `dump.py elements` stores blocks 0-4 in `raw/elements.json` (`snippets/property_m0_meta.lua`).
  - Every shell type loads with collision when teleported into (`snippets/property_m0_shell.lua`): low studio, medium, the 2/6/10-car garages, an original and a heists-era high-end apartment, both stilt-house shells, the custom penthouse.
  - Routing buckets (`snippets/property_m0_bucket.lua`): a car the server makes in bucket 20001 with the player in it is owned by that player within 300 ms; a player moved to another bucket while seated is left standing and the car stays behind with no owner. So the drive-out deletes the garage car, moves the player, then makes the personal vehicle with them seated.
  - A bucket with population enabled fills with traffic and pedestrians (18 cars, 2 peds within 400 m of a high-end tower after 8 s), so the high-end windows show a live city.
  - Script drawing (rect + text) shows over the phone's `web_browser` movie: the trade-in menu can sit over Dynasty 8.
- **M1 (done):** `rockstar.py data` (85 properties, 67 buildings, 68 data functions tabulated per argument, 24 s) and `rockstar.py scenes` (six scenes per building / entrance, 18 s) → `build.py` → `pd_property/data/property.json`. The interpreter learned two things their compiler accepts: keywords in any case (`BREAk`; it used to fall through, which had named Dynasty 8 Executive's fourth office "Clubhouse 1": the phone data was rebuilt) and `120.00.7307` read as 120.0. Data is one JSON (the plan said TSVs): their tables are nested structs.
- **M2 (done):** `pd_property_owned`, `pd_property_vehicles`; ownership, their owned slots and trade-in (half the paid value), purchases from the sign and from Dynasty 8, `devGrant`, instances (one bucket per citizenid + slot from 20000, population on), the owner's drop closing the instance. `property_refusals.lua` is not written yet.
- **M3 (mostly done):** blips (owned and other players'), for-sale signs and their blips, the sign's BUY APARTMENT menu with confirm, style picker and trade-in menu and Alert screen, the entrance loop (walk-in locates, buzzer markers, the building menu for owners of several), the front-door scene in (clone + door copy, transition cam, scene 1's pan). Left: scene 2 (on foot into the garage: a fade for now), the buzzer answered from inside (`pd_property:server:buzz` has no server side yet).
- **M4 (mostly done):** inside at entrance 0, the exit menu (Exit Apartment / Enter Garage; the garage's "Exit Garage" row is ours until their label is found), walk-out scene, moving between apartment and garage (a fade: their elevator and the interior arrival animations are not ported), garage cars on `garage.vCarLoc`, drive-in (their locate + heading + speed check, the fake drive-in for every size; scene 3 proper is left), drive-out (accelerate/brake as theirs, scene 6's cut and drive), passengers in and out (written; one client). Left: exterior model hides, custom style IPLs, the replace-vehicle menu when full, bike brackets, their per-model vehicle table.
- **M5 (part):** the PV blip, one out, back to its spot when another comes out or the owner leaves. Destroyed / insured state not yet.
- **Checked in game (one client, 2026-11-16):** walk-in and walk-out at Eclipse Towers, Enter Garage, a street Sultan driven in (saved, display 0), driven out (PV, flagged out), driven back in; the sign purchase at 1162 Power St; a trade-in at Spanish Ave through the Alert screen (charged price minus half the old price); the Dynasty 8 handshake driven by event (into an empty slot).
- **Retired:** `qbx_properties` and `qbx_garages` (to `backups/removed-resources/`; empty tables dropped after a dump), qbx_core's `properties` row in `characterDataTables`, the test menu's realtor / house entries (Property > Apartment or garage now grants any of the 85 through `devGrant`).
- **M6 (done, 2026-11-16):** the car websites sell for real. `rockstar.py vehicles` runs their pickers, `SET_VEHICLE_DEFAULT_COLOUR`, `CONFIGURE_STRUCT_FOR_BUYABLE_VEHICLE`, `SET_CUSTOM_VEHICLE_EXTRAS_FOR_BUYABLE_VEHICLE`, price and storage rules for every vehicle the sites list (`rs_vehicles.json.gz`); the build turns their set-up into ox_lib properties (`data/vehicles.json`, server only). 463 vehicles go to a garage; 77 are Pegasus deliveries and 40 need a hangar, facility, bunker or warehouse (refused with their texts). The browser sends the site, page and buttons clicked; `server/web.lua` replays their colour logic and checks; `client/webcar.lua` shows their replace menu (SELECT PROPERTY, SELECT VEHICLE POSITION, CONFIRM) and their feed message. The phone tool records the error text per reason (`vehicleReasons`). Their bike brackets are display slots start+10..12 (fixed in the garage code). `qbx_vehicleshop` and `qbx_vehiclesales` removed, their empty tables dropped after a dump; the test menu's PDM / Larry's entries became "Car websites (GTA Online)". Checked in game: a Comet bought through the browser with real keys into a chosen property (SOLD page, feed message, the car in that garage in red), the auto-pick with one free garage, a full garage's CONFIRM (Yes replaces, No goes back), "Insufficient funds"; `snippets/property_web_refusals.lua` (10 checks) passes. Not done: their text message from the site (no texts in the phone yet).
- **M5 + M7 (done, 2026-11-16):** destroyed / insured / must-pay states and their rules; pd_phone has a contact list and calls (their call screen, dial tone, phone to the ear, lines as a phone conversation); the Mechanic (garages, cars, their refusals, the delivery 5 s later on a road 25-100 m away) and Mors Mutual (claims per garage, premium from `rockstar.py values`, Claim All, the car at their lot or back in the garage). Checked in game: the contact list, a call to each, a Z-Type delivered, blown up by the player (flags destroyed + must pay), claimed for its $11,875 premium and found at the Mors Mutual lot; an uninsured Sultan destroyed and gone from the database. Not done: their text after a claim, the cooldowns.
- **M8 (done, 2026-11-16):** LSC's Online pages in pd_carmod's menu (`pd_property/server/lsc.lua`, `pd_carmod/client/services.lua`, `src/CarModShop/Services.cs`): Tracker, Full Coverage, Sell with their values and refusals. Checked in game at Burton: a street Sultan tracked ($2,000; saved, out as the PV), insured ($1,500; flag set), sold for $5,565 to the bank (record gone, visit ended, player outside). Not tried live: the 48-minute sale gap and the under-$50 refusal (server rules only).
- **M9 (done, 2026-11-16):** the police impound (`net_impound.sch`): server `impound.lua` (Online impounds only on Kill Yourself while wanted in your PV, so the trigger is the export `impound` for M11), client `impound.lua`, `shared/impound.lua`. Ours: an impounded car waits in the yard while its owner is in the game with no other car out (Online's PV is always out); slot 9 of their table is the same spot as 8 and isn't used with 8 taken; times impounded are counted per session on the server. Checked in game with the Z-Type: impounded and moved to the yard after death, their pay prompt drawn at the window, E paid $250 from the bank, collected with no stars; impounded again, 2 stars in the yard, stolen back (impound cleared); impounded a third time with the clock set past 96 minutes: destroyed and insured. Not tried: the 3/4-star escalation (needs 4-5 impounds in a session), towing out, the "impound full" case.
- **M10 part 1 (done, 2026-11-16): drinks and the bong.** `activities.py` runs their interior script (MANAGE_SAFEHOUSE_ACTIVITIES with the activity procedures recorded, each procedure, GET_ACTIVITY_SCENE_DETAILS, LOAD_NEW_ACTIVITY_PROPS / HIDE_OLD_ACTIVITY_PROPS with the object natives recorded) for every apartment and style; the client follows idleActivity / runSyncActivity / runSyncNewWheatActivity; `client/drunk.lua` keeps their hit counts. Checked in game with real E (and Tab): high-end tower (whiskey twice then stop, wine, wheatgrass to full health, bong with flame and smoke), low-end (beer), stilt house (new whiskey), custom apartment (bong; anim/dummy props swap back). Not done yet: their drunk and high effects (`drunk.sc`: walk, camera, time cycle), the mess the drinks and smoking leave (their APT drink / smoke counters), a second player using the props.
- **M10 part 2 (done, 2026-11-16): their drunk system and the mess.** `client/drunk.lua` ports drunk_public.sch / drunk.sc / drunk_controller.sc for the player (camera, time cycle, walk by level, steering, drunk-driving star, the pass-out at 10 drinks waking at the PD); the mess counters per owned property with their entity sets per tier (recorded from PRE_SET_INTERIOR_ENTITY_SETS) and their weekly cleaner. Checked in game: 4 drinks (very drunk walk, DRUNK time cycle, camera shake), 10 drinks (ragdoll, fade, awake at the PD, sober), a messy low-end apartment (Booze A-C, Smoke A-B on), a beer counted. Not checked: the walk's level steps over time, steering while driving, the drunk-driving star, the cleaner after 7 game days.
- **Next:** M10 part 3 (TV and radio, bed, shower, wardrobe); then M11-M13.
