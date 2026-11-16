# GTA-style Los Santos Customs (`pd_carmod`)

## Context

Car mods today come from `qbx_customs`: an ox_lib menu in two zones (Burton and the airport), with its own prices, that saves the whole vehicle-properties table the client sends. The goal is the shop GTA itself has. You drive into the bay, the door shuts behind you and the camera goes round the car. A classic menu lists every category the car really has, and each part shows on the car as you scroll. Then you drive out of the other side, repainted and tuned.

Rockstar's own car mod script is in `stuff-for-claude/GTAV Source/script/dev_ng`:

- `singleplayer/scripts/shops/carmod_shop_core.sch` (88,000 lines: the shop, its menus and cameras);
- `singleplayer/include/private/shops/carmod_shop_private.sch` (16,600 lines: shop data, the entry and exit cutscenes, warp positions, the spray room, unlocks);
- `multiplayer/include/public/net_mod_value.sch` (13,800 lines: prices). `GET_SP_CARMOD_MENU_OPTION_COST` is the story-mode table and `GET_MP_CARMOD_MENU_OPTION_COST` the Online one, per price class `MPV_*`.

As with the clothes and the guns, none of it is copied. Our interpreter (`tools/clothing/rscript.py`) runs their functions against a dump of the game's vehicle data, and the answers become our own data files.

Decisions made:

| Topic | Decision |
|---|---|
| Prices | Story mode: their base table, with engine, brakes, transmission, turbo and armour multiplied by the car's own `GET_VEHICLE_MOD_PRICE_MODIFIER` (from the game data, so newer cars are priced too). Things story mode never sold (neon, Online paints, the newer slots) take their Online price times the median story/Online ratio, as the gun shop does |
| Cars | Any car except the ones their script refuses (emergency vehicles, mission vehicles, and the like). Mods on a car the character owns (`player_vehicles`) are saved; on a street car they last as long as that car does |
| Scope | Stock Los Santos Customs and Beeker's, plus the Online extras: neon kits and colours, xenon colours, Online paints (metals, chameleon, the newer classes), and the mod slots added after story mode |
| Left for later | Benny's (upgrades to custom models, lowrider/supermod menus), repair, and selling cars |

## What the player gets

- Every shop in their story-mode data, with a blip (sprite 72), at Rockstar's positions: Los Santos Customs at Burton, the airport, La Mesa (the underpass lockup) and Route 68, plus Beeker's Garage in Paleto Bay. `GET_CARMOD_SHOP_DATA` and `GET_CARMOD_ENTRY_COORDS` give the exact list. They replace the two `qbx_customs` zones.
- Drive into the entry area in a car you're driving: their intro (garage door, the car rolls to their warp position, fade), then the car stands on the lift with the engine off. On the way out, their outro: the car is placed at the exit and rolls out.
- One menu with the shop's banner (`shopui_title_carmod` / `shopui_title_carmod2`, Beeker's has its own). Only the categories this car has, as their `SHOULD_CARMOD_MENU_OPTION_BE_BLOCKED` / `BLOCK_*_MENU_OPTION` decide, grouped their way:
  - **performance:** armour, brakes, engine, suspension, transmission, turbo;
  - **body:** bumpers, exhaust, fenders, grille, hood, roof, skirts, spoiler, and the car's own extra slots (their `GET_CARMOD_MENU_FOR_MOD_SLOT` names them from the mod slot label: roll cage, engine bay, truck bed...);
  - **respray:** primary, secondary, pearlescent, wheel colour, interior and dashboard where the car has them; each as classic / metallic / matte / metals / chameleon... in their colour lists;
  - **wheels:** type, then rim, custom tyres, bulletproof tyres, tyre smoke colour;
  - **lights:** xenon and its colour, neon layout and colour;
  - window tint, plates (style), horns, liveries.
- Scrolling puts the part on the car. The camera moves to their angle for that category (`SETUP_CARMOD_CAM`, `GET_CARMOD_MENU_BONE_NAME`, `GET_CARMOD_MENU_CUSTOM_FOV`). Doors and the hood open where they open them. Horns play, and lights and neon switch on. Enter buys (cash, then bank). The row shows the price, or a tick for what's on the car now. Leaving a list puts back what's bought.
- A mechanic ped (their `S_M_M_AutoShop_01`) idles by the bay, as in their shop. No speech in the first version unless their contexts play on a local ped (checked in M0).
- An owned car comes out of the garage with its mods next time. A street car keeps them until it's gone.

## How it is built

A new resource, `txData/Qbox_F38BD9.base/resources/[custom]/pd_carmod/`, laid out like `pd_guns`. Lua owns the world, the server and saving. C# owns the menu, the camera and the previews.

| File | Job |
|---|---|
| `fxmanifest.lua` | deps `ox_lib`, `oxmysql`, `qbx_core`; `files { 'NativeUI.dll', 'data/*.tsv' }` |
| `data/shops.tsv` | Generated: shops, entry areas, warp/exit positions, intro/outro cameras, mechanic spot, banner, interior |
| `data/menus.tsv` | Generated: every menu of theirs (id, name label, parent, camera, bone, FOV, what it lists: a mod slot, a colour list, a toggle...) |
| `data/prices.tsv` | Generated: story price per menu and option, which menus take the car's price modifier, the Online-only prices already scaled |
| `data/colours.tsv`, `wheels.tsv` | Generated: their paint lists per paint type (label, colour index, price) and wheel types with names |
| `data/cars.tsv` | Generated, per car model: refused or not (and why), price modifier, mod kit type, bike/quad, which of their menus are blocked, how many options each mod slot has, extra-slot menu names, livery count, neon/xenon allowed |
| `shared/data.lua` | Reads the TSVs (one `version` row each, as `pd_guns`) |
| `server/main.lua` | `pd_carmod:enter` / `buy` / `leave` callbacks, one session per shop, prices worked out from the server's own data, saving to `player_vehicles` |
| `client/shops.lua` | Blips, entry areas (their angled boxes), the prompt |
| `client/session.lua` | Intro, lift, outro, freeze, HUD off, clean end on death, logout, resource stop, leaving the car; dev hooks `devEnter` / `devLeave` / `devState` |
| `client/vehicle.lua` | The car's own state: read the look when the session starts, apply a preview, put the committed look back, reapply after a change of network control |
| `client/bridge.lua` | Lua ↔ C# events; purchases go through server callbacks here, never from C# |
| `client/mechanic.lua` | Local mechanic ped per client near a shop |
| `CarModShop.net.dll` + `NativeUI.dll` | From new `src/CarModShop/`: `Catalog.cs` (reads the TSVs), `CarState.cs` (what is on the car, a copy for previews), `ShopCamera.cs`, `ShopMenu.cs` (menu, input, dev driver). Project file modelled on `src/GunShop` |

### Following their script

- **Which menus a car gets:** their menu list (`CARMOD_MENU_ENUM`), their blocking functions and their mod-slot-to-menu mapping, run per car model in `rockstar.py`. What only the vehicle itself can say comes from the dump: the number of options per slot (`GetNumVehicleMods`), mod labels (`GetModTextLabel`), slot names (`GetModSlotName`), wheel type, liveries, kit type and price modifier. What depends on the car's state at the moment, such as the parts already fitted, is worked out in C# from the same rules.
- **Price:** `GET_SP_CARMOD_MENU_OPTION_COST`, then `SET_CARMOD_MENU_OPTION_COST`'s story-mode multiplier for the performance menus, `fCarModShopMultiplier` at its default (1.0). Wheels are `GET_CARMOD_MENU_WHEEL_COST`, paints `GET_BASE_CARMOD_COLOUR_PRICE_FROM_TEXT_LABEL` and its story/Online variants. The build writes the final number; the server works the same number out again from the car model and refuses a mismatch.
- **Camera:** one scripted camera eased to their position for the open menu, relative to the car's bone (`GET_CARMOD_MENU_BONE_NAME`) with their offsets and FOV. Q/E orbit, like the clothing shop.
- **Intro / outro:** `GET_CARMOD_SHOP_INTRO_CUT_DATA` / `_OUTRO_CUT_DATA` (cameras, the car's path), `GET_CARMOD_WARP_POSITION` (the lift). The garage door is the map's own (`DoorSystem`, as their `door_system` calls, or left open if it doesn't move).

## Data pipeline (`tools/carmod/`)

1. `python tools/carmod/dump.py cars` (client needed): every vehicle model the game lists (`GetAllVehicleModels`). Each one is made as a hidden, frozen local vehicle high above the sea, with mod kit 0, and we read:
   - class, bike/quad/boat/plane flags, price modifier, mod kit type;
   - per mod slot: count, slot name and every option's label;
   - wheel types and rims per type, livery count, roof livery count, interior and dashboard colours available, whether neon and xenon take;
   - English text of every label.
   Stored gzipped in `tools/carmod/raw/` (committed). About 800 models; pacing by count, not `GetGameTimer` (see the clothing gotchas).
2. `python tools/carmod/rockstar.py all` (no client; needs the source folder): shops and their data, menus, cameras, the blocking functions per model, prices in story mode and in Online, colour lists → `rs_shops.json`, `rs_menus.json`, `rs_cars.json.gz`, `rs_prices.json` (committed). The interpreter needs more natives bound to the dump: the vehicle ones above, `IS_MODEL_POLICE_VEHICLE`, `IS_THIS_MODEL_A_BIKE`/`_QUADBIKE`, `GET_ENTITY_MODEL`, `HAS_VEHICLE_GOT_MOD`, `GET_MOD_SLOT_NAME`. The car is a stand-in "entity" whose answers come from that model's dump row. Model names in their source (`CASE DUNE`) are hash constants.
3. `python tools/carmod/build.py` merges both with `tools/carmod/carrules.py` (our own: the story/Online ratio, price overrides, cars or menus left out on purpose, the Online-only menus let into story mode) into `pd_carmod/data/*.tsv` and `tools/carmod/report.md`. The report covers every shop, every menu, a price table, every car refused and why, and the cars newer than the 2022 source (judged by the same rules: they have no `CASE` of their own).

Check the clothing and gun answers still come out the same after any interpreter change (`rockstar.py gloves m`, `hats f`, `toplegs m`, `tools/guns/rockstar.py all`, then `git status`).

## Server rules and saving

- `pd_carmod:enter(shop)`: character loaded, alive, not wanted, not cuffed, the driver of a car within the shop's entry area, the car not refused (`cars.tsv`), nobody else in that shop. One car per shop at a time, as GTA: another driver is told the shop is busy.
- `pd_carmod:buy(menu, option, expectedPrice, version)`: in a session at that shop, the car is the session's car (net id), the option exists for that model, the server's price matches, not already on the car (the client says what's fitted; on an owned car the server checks its saved record too), cash then bank checked explicitly, cooldown. Refund if saving fails.
- **Saving an owned car:** the car is owned when its plate is in `player_vehicles` for this character (`qbx_vehicles`' `GetPlayerVehicle`). The server changes only the bought field in its own copy of `mods`, in ox_lib's property names (`modEngine`, `color1`, `neonEnabled`...), and writes it back. It never stores the whole table the client sends (`qbx_customs` does). Qbox garages already spawn the car from that record.
- **Street cars:** nothing is saved. The mod is on the networked vehicle until it's deleted.
- **Leaving:** the client puts back the committed look before the outro. If the client drops mid-preview, an owned car's record is unchanged, so the garage fixes it next time. A street car may keep a preview it didn't pay for, until it despawns (noted in Known issues).

### Multiplayer

- Vehicle mods are synced by the game from whoever has network control of the car. The driver nearly always has it, but the session asks for control (`NetworkRequestControlOfEntity`) and waits before the menu opens. It also re-applies the committed look if control moves.
- Previews are seen by others nearby: GTA Online puts the shop in its own instance. Leave it, or hide the car for others while browsing (local `SetEntityVisible` on their side, through a state bag). Decided in M0.
- Passengers stay in their seats and see the same camera only if it's cheap to add; otherwise they see the normal game camera. They can't buy anything.
- Sessions are keyed by source and shop, and ownership by citizenid.

## Edits to existing files

- `qbx_customs/config/shared.lua`: `zones = {}` (backup in `backups/pre-pd-changes/`, `pd_core:` comment). The resource keeps running, because it streams `carcols_gen9.meta` / `carmodcols_gen9.meta` (the gen9 paints and mod colours), and something may call it. M0 checks what those files add and what depends on it.
- `pd_core/shared/testfeatures.lua`: the "Los Santos Customs" entry's setup and steps; the vMenu `[Test]` teleport.
- `qbx_mechanicjob` was removed (2026-11-15), so nothing else touches car parts.
- `CLAUDE.md`: a `pd_carmod` section, the layout table, the stock-file edit, Known issues. This plan gets a Status section when it's built.

## Order of work (one run, back to back)

I start the server and the client myself and leave the client connected throughout.

| Step | What | Done when |
|---|---|---|
| M0 Probe | In-game checks: `GetAllVehicleModels`, `GetVehicleModPriceModifier` on build 3258 (does it exist under that name?), mod labels resolve, the `MOD_MNU` / `CMOD_*` text block loads, a hidden local car can be modded and read, the banner textures, the garage door moves, a mechanic ped and his speech, what `qbx_customs`' streamed metas add, and how a preview looks to a second (local) viewer | Findings written here; each failed assumption has its fallback |
| M1 Data | Dump, interpreter bindings, `rockstar.py`, `carrules.py`, `build.py` | `report.md` has every shop, every menu with its camera, prices for a sample of cars (sedan, sports, SUV, bike, a 2023+ car), the refusals; clothing and gun answers unchanged |
| M2 Shell | Resource, blips, entry areas, enter/leave with their intro and outro, server sessions; `qbx_customs` zones off | Drive in and out of each shop through a dev hook; death, leaving the car and resource restart end the session cleanly |
| M3 Menu and camera | `src/CarModShop`, menus from data, previews, cameras, orbit; `tools/carmod/menu.py` driver, `deploy_menu.sh` | Screenshots of a sedan, a sports car, an SUV and a bike in every category look like GTA's shop |
| M4 Buying and saving | Buy callbacks, saving to `player_vehicles`, putting back on leaving | Buy engine, paint, rims and neon on an owned car; store it, restart server and client, take it out: all there. A street car keeps them while it exists |
| M5 Extras | Online paints, neon, xenon colours, newer slots with their scaled prices; mechanic | Seen at a city shop and at Beeker's |
| M6 Sweep | Every shop photographed with a car on the lift (`tools/carmod/shopcheck.py`); refusal snippets (wrong price, not in a session, wrong car, refused car, someone else's owned car, broke, twice) | Every refusal refuses |
| M7 Docs | CLAUDE.md, this plan's Status, test menu entry; lint clean | Committed only when you say so |

## Left out on purpose

- Benny's: model upgrades, the supermod menus, lowrider hydraulics.
- Repair, insurance, trackers, selling cars (Online only, and Qbox has its own garages and vehicle sales).
- Pay 'n' Spray (story mode's LSC also clears a wanted level you weren't seen getting; here the shop just refuses you while wanted, like the other shops). This is easy to add later, since their `PROCESS_PAY_N_SPRAY` is in the same file.
- Unlocks by rank, race wins or story progress: everything a car takes is for sale from the start.
- Crew colours and emblems, custom plate text (Online's needs a moderation service), mod shops in properties (office, hangar, bunker, Arena, the Avenger...).
- Aircraft and boats.

## Risks and fallbacks

- **Their menu code is stateful.** The menu builder reads globals set while the shop runs (`sData`, `g_ModVehicle`). We call the table-like functions (blocking, mapping, prices, cameras, names) one by one with those globals filled in for a stand-in car, not the whole menu loop. If one won't run, its table is entered by hand in `carrules.py` and marked so in the report.
- **`GET_VEHICLE_MOD_PRICE_MODIFIER` isn't on build 3258 or answers 0 for addon cars.** Fall back to their Online price class for the model (`GET_VEHICLE_MOD_PRICE_VARIATION_FOR_CATALOGUE`) times the story/Online ratio.
- **The intro/outro cutscene positions are off for a shop** (map changes since 2022). Measure the interior's origin as for the clothing shops and adjust in `carrules.py`.
- **Previewing on a networked car flickers or doesn't stick** after a migration. The session holds control for its length, and if it loses it, the menu closes and the committed look is put back.
- **qbx garages overwrite our saved field** with the client's props when storing the car. Check what `qbx_garages` writes on store (M0). If it writes the whole table, the mods it writes are what is really on the car, which is fine as long as previews were put back first.

## Verification

- `python tools/fivem/lint.py` after every Lua edit; `sh tools/carmod/deploy_menu.sh` builds and restarts.
- `python tools/carmod/menu.py enter <shop> + open Engine + down 2 + select + state --shot` drives the shop without a keyboard. Screenshots are read back.
- `devexec` checks the car's mods (`GetVehicleMod`, colours, neon) and the saved row (`db.py "SELECT mods FROM player_vehicles WHERE plate=..."`). A DB dump goes to `backups/db/` before the first purchase on a real record.
- `snippets/carmod_buy_refusals.lua`, `carmod_buy_money.lua`.
- Can't be verified with one client: two cars at one shop, what another player sees of a preview, control moving mid-session. These go under Known issues.

Run this at **high** effort.

## Status

Built: M0 to M7 in one run. What turned out differently from the plan:

- **Their whole menu is run, not just its tables.** The plan said to call the table-like functions one by one. Instead `crawl.py` runs their per-frame procedure (`UPDATE_CARMOD_SELECTION_AND_DRAW_HUD`) like a player: down and select answered by us, the car simulated, the menu and camera natives recorded, buying answered yes, and each select tried on a copy of their whole state. So every page, row, label, price and preview is theirs, for every land vehicle. Pages that look the same are stored once (4,188 different pages for 716 vehicles; 642 of them are modded, 74 refused by their script).
- **The price modifier is a script function**, not a native: `GET_VEHICLE_MOD_PRICE_MODIFIER` scales performance parts by the mod kit type (special 5x, sport 3.25x, SUV 2.5x, others 1x). The game data gives the kit type, so newer cars are priced like the rest.
- **The "Online extras" are already in their story-mode menu:** neon (layout and colour) and the newer cosmetic slots. Xenon colours are only offered in the Arena Workshop and the Car Meet in their script (`GET_MAX_NUM_LIGHTS_ALLOWED` is 1 elsewhere), and chameleon paints are a new-gen console feature, so neither is sold at LSC.
- **Their intro and outro drive the car along the game's waypoint recordings** (`carmod_01/05/06_intro/outro`): the car starts where their cut data puts it and stops at the end of the route, on the shop floor. The country shops have no cutscene, so the car is worked on where it stopped.
- **Their camera is an orbit**: the heading turned by the camera side (rear −180°, left +90°, right −90°) plus their angle, at their height above the ground and their distance.
- **Refusals are theirs:** `CAN_WE_USE_THIS_VEHICLE` turns away cop cars, and also the vehicles story-mode LSC never took (taxis, limos, ambulances, work vehicles), and the Online-only property vehicles.
- **Interpreter fixes** (shared): `^`, `*=`/`/=`, local `CONST_INT`, `#ENDIF )`, `# ENDIF`, and case-blind struct fields and script-level names (their code writes `sData` and `sdata`). The clothing answers are unchanged. The gun shop's Online prices for gilded finishes and some tints are now read (they used to be 0); the shop doesn't use them.

Checked in game (one client): driving in and out at Burton (intro and outro along their routes), Beeker's (no cutscene, its own banner), the menu's own text (`MOD_MNU`), a sedan, an SUV and a bike, spoilers, engine, respray (75 metallic colours), sport rims with their side camera, buying from cash, saving on an owned car (`player_vehicles.mods`), every shop photographed (`shopcheck.py`), and 14 server refusals (`snippets/carmod_refusals.lua`: no visit, unknown shop, not a vehicle, wrong shop, wanted, police car, unknown page, another car's page, row out of range, category row, wrong and negative price, stale data, a non-number row) plus a purchase with no money.

Not verified: see "Known issues" in `CLAUDE.md`.

Later: Benny's Original Motor Works was added as a sixth shop (`tools/carmod/BENNYS.md`). On the way, the entry (their heading rule, the halt, refusals as help text, doors locked unless someone is in), paying (cash then bank together) and the $350 placeholder rows (now their Online price) were put right for these five shops too.
