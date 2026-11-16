# Benny's Original Motor Works, as in GTA Online

## Context

`pd_carmod` runs the five story-mode Los Santos Customs, from Rockstar's own car mod script run by our interpreter (`tools/clothing/rscript.py`, `tools/carmod/`). Joe wants Benny's added, exactly as in GTA Online. Benny's is the same script (`carmod_shop_core.sch`) with `eShop = CARMOD_SHOP_SUPERMOD`, but it is Online-only:
- its prices, gates and first-visit flag come from Online tunables and stats;
- its signature feature is the upgrade that turns a base car into its custom model (Faction → Faction Custom), which replaces the vehicle.

**Decisions (Joe):**
- Online prices for every row at Benny's.
- Benny's-only parts not sold elsewhere.
- Custom models only through Benny's: removed from the PDM dealer.
- In-car hydraulics as a last stage.

**Found while planning:**
- Their "blocked outside Benny's" check (`SHOULD_CARMOD_MENU_OPTION_BE_BLOCKED`, C 44832) is not Online-only, so our LSC already blocks Benny's-only parts on custom cars. The one page that leaks (`CMM_SUPERMOD_INTERIOR2`) Online allows at LSC too. The other `CMM_SUPERMOD_*` pages at LSC belong to cars Online also sells them for at LSC (Tuner cars: zr350, calico, kanjo...).
- Those rows cost a flat $350, story mode's placeholder (`GET_SP_CARMOD_MENU_OPTION_COST` has no case for them). Plan: give rows story mode doesn't price their Online price, the rule pd_guns already uses for items story mode never sold.
- Benny's interior (`lr_supermod_int`) is base map data: no IPL needed (to confirm in M0).

**Source keys** (paths under `stuff-for-claude/GTAV Source/script/dev_ng/`; files abbreviated as C, P, V, NMV, T, BCP):
- **C** = `singleplayer/scripts/shops/carmod_shop_core.sch`:
  - entry check 16521;
  - upgrade stage `DO_STAGE_SUPERMOD` 70845;
  - conversion `PROCCESS_SUPERMOD_VEHICLE_UPGRADE` 46623 and `CONFIGURE_SUPERMOD_VEHICLE` 19484;
  - first-visit cutscene `PROCESS_CUTSCENE_BENNYS_GARAGE` 19016;
  - dialogue 18008-18138;
  - audio scenes 22997, 69586-69739;
  - hydraulics 84102, 74204.
- **P** = `singleplayer/include/private/shops/carmod_shop_private.sch`: Benny 472, entry 1178, intro 1231/1464, outro 1539, warps 1892, lamp frame 2179/2209.
- **V** = `shared/include/public/vehicle_public.sch`:
  - eligible models `IS_VEHICLE_MODEL_SAFE_FOR_SUPERMOD_GARAGE` 3876;
  - base → custom `GET_VEHICLE_SUPERMOD_MODEL` 4202;
  - upgrade price `GET_SUPERMOD_UPGRADE_COST` 16083.
- **NMV** = `multiplayer/include/public/net_mod_value.sch`: MP prices, including Benny's slots 6398-6503, hydraulics 6915, liveries 6929.
- **T** = `multiplayer/globals/MP_globals_Tunables.sch`: tunable defaults.
- **BCP** = `singleplayer/include/private/building_control_private.sch`: door 583.

## Approach: one resource, two kinds of shop

Benny's becomes shop 6 of `pd_carmod`, with a `kind` (`lsc` / `bennys`). It reuses the menu, camera, previews, buying, saving, doors, cutscene code and dev tools. What differs comes from their script run in Online mode for `CARMOD_SHOP_SUPERMOD`, kept in separate data (`menus_bennys.tsv`) so the LSC data is untouched.

### M0: Probe the game (client; nothing built yet)

`tools/carmod/dump.py bennys` checks:
- the `lr_supermod_int` interior at the shop coords;
- the door prop at (-205.70, -1310.69, 30.30);
- the `IG_BENNY` model, the `ShopUI_Title_Supermod` texture dictionary, the timecycle `INT_smshop_inMOD`;
- the waypoint recordings `carmod_SM_intro/outro`, the `lr_prop_supermod_lframe` prop;
- the audio scenes and upgrade sound banks (`Lowrider_Super_Mod_Garage_Sounds`, `DLC_JA16/MOD_SHOP_*`).

Dialogue: does Benny's text block `LOWBEAU` (speaker 3 "BENNY", roots `LOWBE_WANT/WASTE/WELC/SCENE`) load and play through the conversation natives the mechanic already uses (`client/mechanic.lua`), with `RequestAdditionalTextForDlc` if the plain request fails?

Hydraulics: on a Faction Custom with `MOD_HYDRO` set, do the game's own hydraulics controls work with real keys (`tools/fivem/input.py`)? This sets M6's scope.

### M1: Their script in Online mode (`tools/carmod/rockstar.py`, `crawl.py`)

- **Shop as a parameter.** `CarMod.use(model, shop=...)` and `Crawler(model, shop, online)`. Today `CARMOD_SHOP_06_BT1` is hard-coded (rockstar.py:184,187; crawl.py:81). Walk caches and output files are keyed by shop, so a Benny's walk never reuses an LSC page (their camera branches on Benny's, C 24586-29397).
- **Online answers.** `CarMod(online=True)` is already wired (`NETWORK_IS_GAME_IN_PROGRESS`, `g_bInMultiplayer`) but never used. Add answers for the Online-only things the agent listed:
  - `MP_STAT_HAS_WATCHED_BENNY_CUTSCE`: true for menu walks;
  - the shop-available bit and `IS_DLC_PRESENT` (true);
  - personal-vehicle checks: the car is my current PV, with the `Player_Vehicle` decorator;
  - `DOES_PLAYER_OWN_VEHICLE_STORAGE_FOR_VEHICLE_MODEL`: true;
  - catalogue, discount and dupe checks: no-ops;
  - transaction state: immediate success;
  - arena garage: false.

  Tunables already load from `T` (rockstar.py:159). Unknown natives keep raising, so every gap is found and answered on purpose.
- **Shops.** `cmd_shops` adds `CARMOD_SHOP_SUPERMOD`, asked in Online mode:
  - entry box, keeper (`IG_BENNY`), intro/outro cuts, 12 warps, door (`GET_SHOP_DOOR_NAME` / `GET_DOOR_DATA`);
  - lamp-frame prop and its map hide (P 2179-2216);
  - name `S_MO_09`, banner, blip `RADAR_TRACE_BENNYS` at their parking spot.

  `carrules.SHOPS` gains the entry, with routes `carmod_SM_intro/outro` and `kind = "bennys"`.
- **Benny's crawl:** `crawl.py all --shop SUPERMOD`.
  - Cars: every land model, refused with their reason unless `IS_VEHICLE_MODEL_SAFE_FOR_SUPERMOD_GARAGE` accepts it. That is about 100 cars, about 5 minutes on 14 cores; output `rs_menus_bennys.json.gz`.
  - The upgrade page (`CMM_SUPERMOD`, `CMM_SUPERMOD_TWO`): fill their `eSupermodModel[]` the way they do (C 71006/78862) and answer `GET_DISPLAY_NAME_FROM_VEHICLE_MODEL` from the dump. Selecting a row isn't walked into: the crawler records it as an upgrade (target model from their `GET_VEHICLE_SUPERMOD_MODEL`, price as their menu charges it).
  - **Per page, what their code does to the car while it is open:** boot, bonnet and left door opened (`OPEN_BOOT/BONNET/DOORL_FOR_SUPERMOD_MENU`), the rear raised (`RAISE_REAR_SUPERMOD...`), audio scenes. The simulated car records these and the page carries them as a `pose`.
  - **The conversion copy list:** run their `CONFIGURE_SUPERMOD_VEHICLE` on the simulated car pair, recording what it sets on the new car from the old one. Store it per target model (Sultan RS and Tornado special cases included), so the client copies exactly what theirs copies.
  - **First-visit cutscene:** record the camera calls of `PROCESS_CUTSCENE_BENNYS_GARAGE` (3 shots, positions, FOV, durations, shake) into `rs_shops.json`.
- **LSC prices.** Rows story mode leaves at its $350 placeholder (no case in `GET_SP_CARMOD_MENU_OPTION_COST`) take the Online price. The crawl asks `GET_MP_CARMOD_MENU_OPTION_COST` for them on the same walk. Re-crawl LSC (about 30 minutes) and check that only those rows' prices change (diff `rs_menus.json.gz`).

### M2: Build and data (`tools/carmod/build.py`, `pd_carmod/shared/data.lua`)

- `shops.tsv`:
  - `shop` rows get a `kind` column;
  - new rows `prop` (lamp frame plus hide), `cutscene` (Benny's first-visit shots), `warp`.
- `menus_bennys.tsv`, in the same row format as `menus.tsv`:
  - page `pose`;
  - row effect `up=<model>` for upgrades;
  - `copy <target model> <keys>` rows for the conversion.

  Pages identical to LSC's share an id (hash of content). `labels.tsv` gets the new labels (display names, `CMOD_SMOD_CONF`, `CMOD_AFF_SM`, `CMOD_SUPERMOD2`, refusal texts `CMOD_FTRIG_S`, `CMOD_FTRIG_WEB`, ...).
- `data.lua`:
  - `Carmod.cars[kind][model]`;
  - `Carmod.reaches(kind, model, page)`, with the cache key including kind;
  - shops carry `kind`.
- `report.md`: a Benny's section listing eligible cars, refusals, upgrade prices against their tunables, and Online LSC price fills.

### M3: The visit (resource)

- **Server** (`server/main.lua`):
  - the session carries `kind`;
  - entry uses that shop kind's cars and their refusals;
  - money reason "Benny's Original Motor Works";
  - one car at a time; door state as now.
- **Client** (`client/session.lua`, `shops.lua`, `doors.lua` unchanged):
  - blip 446;
  - their entry help on foot (`CMOD_FTRIG_WEB`);
  - their intro/outro (cuts recorded in M1; their outro skip and warp rules when another player is within 60 m or a car is at the door);
  - timecycle `INT_smshop_inMOD` pushed and popped as theirs;
  - entry and exit audio scenes, radio forced to `HIDDEN_RADIO_09_HIPHOP_OLD` and restored;
  - nearby vehicles hidden while browsing;
  - lamp-frame prop swapped in.
- **Benny** (`client/mechanic.lua` → per-kind keeper):
  - `IG_BENNY` with his props (`ANCHOR_EYES` 0, `ANCHOR_LEFT_WRIST` 0) at P 472;
  - their idle and random corona idles every 10 s (C 17629);
  - their lines: `LOWBE_WANT` on arrival, `LOWBE_WASTE` (75%) or `SHOP_GOODBYE` on leaving, `LR_*` purchase barks, `LR_UPGRADE_SUPERMOD` after an upgrade.
- **First visit:** per character (qbx metadata `pd_bennys_seen`, set by the server):
  - the drive-in lines `LOWBE_SCENE` / `BSESCE_SCEN2`, then their 3-shot cutscene;
  - never again for that character.
- **C# menu** (`src/CarModShop`):
  - banner `ShopUI_Title_Supermod` (already passed in);
  - their Benny's camera numbers come from the crawl;
  - `ShopCamera` interior `lr_supermod_int`: no turn limits, as theirs;
  - page `pose` applied when a page opens and undone on leaving it (boot, bonnet, door, rear raise, audio scene).

### M4: The upgrade (their `PROCCESS_SUPERMOD_VEHICLE_UPGRADE`)

- **Menu:** the upgrade row opens their confirm (`CMOD_SMOD_CONF` + model name, Yes/No). It shows `CMOD_AFF_SM` if you can't afford it, and `CMOD_HAVE` / car icon for the model you already have.
- **Server** (`pd_carmod:upgrade(page, row, price, version)`):
  - validates the session kind, that the row is an upgrade, the price, the model's base, and money (cash then bank);
  - creates the new model at the old car's place (`CreateVehicleServerSetter`), same plate;
  - hands the net id to the driver's client.
- **Driver's client:**
  - applies the copy list (from M1) from the old car;
  - warps the player in and deletes the old car;
  - moves the `vehicleid` state bag;
  - plays their post-effect `MP_corona_switch_supermod` and the model's upgrade sound, a 450 ms camera blend, the hydraulic bounce, and Benny's line.
- **Saving:**
  - **Owned car:** `UPDATE player_vehicles SET vehicle, hash, mods`, with props worked out server-side from the stored props and the copy list.
  - **Street car:** as in Online (their tracker step), it becomes the character's own through `qbx_vehicles:CreatePlayerVehicle`.
  - Refund if the save fails.
- **Session:** server and client switch to the new net id, model and root. The menu reopens on the main page for the new car, as theirs.
- **Owned or premium custom cars driven in** follow their rules (`CMOD_FTRIG3` etc. map to "not your car").

### M5: Dealer (Qbox edit)

Add every custom model from their `GET_VEHICLE_SUPERMOD_MODEL` table (written by the build as a list) to `qbx_vehicleshop/config/shared.lua`'s blocklist:
- back up the file to `backups/pre-pd-changes/`;
- add a `pd_core:` comment;
- full restart.

Owned custom cars keep working (garages spawn by `props.model`).

### M6: In-car hydraulics (scope set by M0)

If the game's own controls work, port their help (`PROCESS_VEHICLE_HYDRAULICS_HELP`, AM_PI_MENU.sc 12013) and whatever of their interaction-menu settings (`PROCESS_MENU_PV_HYDRAULICS_SELECTION`, am_pi_menu_header.sch 26655) has no equivalent. Make sure no resource of ours disables the hydraulics controls. If the controls don't work, report back before going further.

## Files

- **Tooling:** `tools/carmod/rockstar.py`, `crawl.py`, `build.py`, `carrules.py`, `dump.py`, `menu.py` (a `kind` and `upgrade` command), `shopcheck.py` (shop 6), `PLAN.md` (Benny's status).
- **Resource:** `txData/Qbox_F38BD9.base/resources/[custom]/pd_carmod/`:
  - `shared/data.lua`, `server/main.lua`;
  - `client/session.lua`, `shops.lua`, `mechanic.lua`, `bridge.lua`, `doors.lua` (no change expected);
  - `data/*.tsv`, `fxmanifest.lua`.
- **C#:** `src/CarModShop/Catalog.cs`, `CarState.cs` (`up=`, copy list, pose), `ShopCamera.cs`, `ShopMenu.cs` (confirm, reopen on a new car).
- **Qbox:** `[qbx]/qbx_vehicleshop/config/shared.lua` (blocklist).
- **Docs:** `CLAUDE.md`: the pd_carmod section, Qbox edits, known issues.

**Reused as is:**
- `Carmod.parseEffect`, `applyToProps` (server), `CarState.Apply/Has`;
- `ShopCamera`, `doors.lua`, `cutscene()` / `drive()` in `session.lua`, `converse()` in `mechanic.lua`;
- `deploy_menu.sh`, `tools/fivem/input.py`, `devexec`, `snippets/topcam.lua`, the final-rendered-camera logging.

## Verification (thorough, with the tools)

1. **Offline:**
   - `rockstar.py shops` and the Benny's crawl run with no unknown natives;
   - `report.md` checks: upgrade prices equal their tunable defaults (Chino Custom $185,000, Faction Custom $335,000 ...); a slot price spot-checked by hand against NMV (plate holder option 2 = floor(3300 × 1.7) = 5610); eligible and refused cars match their list;
   - the LSC re-crawl diff only touches the $350 rows;
   - `python tools/fivem/lint.py`; msbuild clean.
2. **In game, real input** (`input.py`):
   - drive to Benny's and in with W: door shuts, intro on their cut, Benny's line;
   - first visit: their cutscene; a second visit: none;
   - browse with arrows / Enter / Backspace; Left Shift zoom;
   - pose pages: boot, bonnet and door open (screenshot), rear raised;
   - buy a slot part, cash drops by their price;
   - leave: door opens, outro camera checked by logging `GetFinalRenderedCam*`, Benny's waste or goodbye line.
3. **Upgrade:**
   - an owned Chino: confirm, the car becomes a Chino Custom with the copied mods, plate kept, the menu reopens for it;
   - `player_vehicles` shows `chino2`, the new hash and the mods (`tools/fivem/db.py`);
   - park and take it out at a garage, still the custom with the parts;
   - repeat with a street Faction: it becomes the character's own;
   - not enough money gives `CMOD_AFF_SM`.
4. **Refusals** (new `snippets/carmod_bennys_refusals.lua`):
   - an ineligible car;
   - on foot (help text);
   - someone else's car;
   - wanted;
   - wrong price or version;
   - an upgrade row at an LSC shop;
   - a Benny's-only page asked for at LSC;
   - an upgrade with too little money.
5. **LSC regression:** `menu.py` through a Sultan at Burton: prices unchanged except the former $350 rows; doors, outro and lines as now.
6. **Dealer:** PDM no longer lists the custom models; base models still sold.
7. **Hydraulics** (M6): on an upgraded lowrider with hydraulics bought, the controls with real keys (and the right stick on a virtual pad if ViGEmBus is installed by then).
8. **Not verifiable alone (to note in Known issues):** a second player watching the conversion, two players at Benny's, control migration mid-upgrade.

Shut the game and server down when done (CLAUDE.md rule).

## Status

Built as planned (M0-M6), with these findings and differences:

- **Their crawl in Online mode:** 57 of 716 land vehicles accepted, 1,286 pages, no unknown natives. 25 custom models from 27 upgrade rows (the Faction offers both the Faction Custom and the Donk; the three Tornados all become the Tornado Custom). Prices are their tunable defaults: Chino Custom $185,000, Faction Custom $335,000, Donk $695,000, Sultan RS $795,000, Banshee 900R $565,000, Elegy Retro Custom $904,000...
- **Their Summer Special customs** (Glendale, Manana, Peyote Custom, Yosemite Rancher, Youga Classic 4x4, Gauntlet Classic Custom) are accepted for modding, but their bases aren't (Online sells those customs directly), so they stay at the dealer. The blocklist is only the 25 models Benny's makes.
- **Entry, as theirs (found in testing):** no speed limit but a heading rule, and the car is brought to a halt. Refusals are their help texts, shown while the car is in the box. The doors are locked unless someone is in. All of it applies to the five LSC shops too.
- **Paying:** cash first, the rest from the bank, as their `NETWORK_CAN_SPEND_MONEY` (the server used to take the whole price from one account, so an upgrade you could pay for with both was refused). Applies to LSC too.
- **qbx names:** qbx_core writes its own vehicle names over the game's labels, and four were wrong ("Faction Rider"...). Corrected in `qbx_core/shared/vehicles.lua`.
- **Hydraulics:** the game's own controls work in the car (hold X raises the front: raise factor 0 → 1). Online's key-fob hydraulics are an Interaction Menu feature (Tuners) with no home here: left out.
- **LSC re-crawl:** the walk now also records page poses and the Online price of each row, which the build gives to rows story mode leaves at $350 (4,363 rows).
- **Two old crawler bugs, found by diffing the LSC re-crawl against the committed data** (both in the shipped LSC data too):
  - Pages are shared between cars, and a category page looks the same on many cars, so a car got the whole subtree of the car its worker had walked before it: the Baller8 had the Baller7's bumpers, the Sultan the Asea's headlight prices and no xenon effect at all, the Adder lacked five tyre options. Now only lists (no row opens a submenu) are shared between cars.
  - A row's effect is measured against the car that walked the page first, so a row setting what that car already had lost it for everyone: rim pages walked by a car of that wheel type carried no wheel type (an SUV previewing Sport rims would have shown the SUV rim of that number). Rim rows now always carry their page's wheel type, and a key most rows of a page set is filled in on the others. Checked in game: a Baller's Sport rim switches to the Sport wheel type.
  - Which car went first depended on the worker count, so both bugs moved around between crawls. LSC now has 6,365 pages (4,188 before); 607 of 716 cars' menus changed, the changes checked by kind (`$350` fills, labels and prices that were another car's, rows that were missing).

Tested in game, with real keyboard input where a player would press keys:
- driving in with W (halt, door, intro);
- the first visit (Benny's drive-in talk and their three shots, checked from the rendered camera) and a second visit (none);
- the main menu, the boot pose on the Hydraulics page, buying an engine part and a pump;
- the upgrade of an owned Chino (with its engine part carried over) and of a street Faction (now the character's own; the old car deleted, the menu reopened on the new car);
- leaving (outro cameras, door, Benny's line);
- the wanted refusal at a shut door, then entry once the cops were lost;
- on-foot help at Benny's and LSC;
- the hydraulics in the car;
- a garage taking the upgraded car out as the custom.

Refusals: `carmod_bennys_refusals.lua` (no visit, `PART='visit'`, `PART='lsc'`): 11 bad requests, all refused.

Not verified (one client): a second player watching the conversion or at Benny's at the same time, network control moving mid-upgrade, someone else's car at the door.
