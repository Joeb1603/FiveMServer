# FiveM police-station gamemode (Qbox)

A Qbox (QBX) FiveM server turned into a single-player-style GTA sandbox with a police-station theme:

- One character per player. The first join opens a custom mugshot-room character creator. Later joins spawn straight at Mission Row PD.
- Normal GTA police. You can get a wanted level, but nothing on screen or in audio ever tells you.
- Dying respawns you at the PD instantly: no downed state, no hospital, nothing lost.
- Vanilla-feeling gameplay: no vehicle keys or hotwiring, no bleeding or injuries, the normal weapon wheel, weapon pickups, and vMenu.

## Layout

| Path | What it is |
|---|---|
| `UltimateQBX/` | FXServer binaries (`FXServer.exe` starts txAdmin) |
| `txData/default/` | txAdmin profile; logs in `txData/default/logs/` (`fxserver.log` = server console) |
| `txData/Qbox_F38BD9.base/` | **The live server data**: `server.cfg`, `ox.cfg`, `resources/` |
| `txData/Qbox_F38BD9.base/resources/[custom]/` | Our resources: `pd_core`, `CharacterCreator`, `vMenu`, `pd_devbridge` (dev only) |
| `tools/fivem/` | Dev tooling: RCON, devexec, log readers, lint (see "Live testing") |
| `tools/clothing/` | Clothing-shop data tooling: raw game dump, catalogue builder, report, and the approved plan (`PLAN.md`) |
| `src/CharacterCreator/` | C# source for the creator (built DLL is copied into `[custom]/CharacterCreator`) |
| `src/ClothingShop/` | C# source for the clothing shop menu (built DLL is copied into `[custom]/pd_clothing`) |
| `backups/pre-pd-changes/` | Untouched originals of every Qbox/ox/vMenu file we edited (same relative paths) |
| `backups/db/` | `mariadb-dump` snapshots taken before each DB wipe |
| `stuff-for-claude/` | Inspiration only (old CFX test server, original creator, vMenu copies, FOV mods). **Do not edit.** |

## Git

- Repo: https://github.com/Joeb1603/FiveMServer (private), branch `main`. The whole project folder is one repo.
- **Gitignored, never commit:**
  - `txData/Qbox_F38BD9.base/server.cfg` (licence key + DB string), `server.cfg.bkp` and `backups/pre-pd-changes/server.cfg`. `server.cfg.example` is the redacted copy: when you change `server.cfg`, mirror the change there.
  - `txData/admins.json` and `txData/default/` (txAdmin accounts and logs).
  - `backups/db/`, `UltimateQBX/`, `stuff-for-claude/`, server `cache/`/`db/`, and C# `bin/obj/.vs/packages`.
- `src/CharacterCreator` used to be its own repo (uni GitLab "menu-project"). That history was dropped, and it's now plain files in this repo.

## Running and testing

- **Start:** run `UltimateQBX\FXServer.exe` (from a shell: `Start-Process` it with that folder as the working dir; killing every `FXServer` process and relaunching is a full restart). txAdmin then auto-starts the server. Game: `localhost:30120`. Panel: http://localhost:40120.
- Make sure no other `FXServer` process is running first, or the ports clash.
- **Reload after changes:** run `restart <resource>` / `ensure <resource>` in the txAdmin console, or restart the whole server. Restart the whole server after editing `server.cfg`, `ox.cfg` or Qbox configs. For the creator, run `restart CharacterCreator` then `ensure pd_core`, then reconnect: the join flow only runs on connect.
- **Server errors** appear in `txData/default/logs/fxserver.log`.
- **Client errors** appear in the in-game F8 console, which is also written to `%LOCALAPPDATA%\FiveM\FiveM.app\logs\CitizenFX_log_*.log` (one file per game launch). Almost all our logic is client-side, so it can only be verified with a client connected.
- **Lint:** `python tools/fivem/lint.py` (luacheck + `.luacheckrc`, handles CfxLua `+=`). Run it after every Lua edit. There's no Lua interpreter, so this is the only offline check.

### Live testing from the terminal (`tools/fivem/`, see its README)
- `python tools/fivem/rcon.py "restart pd_core"`: runs console commands and prints the log lines they produced, so there's no need to ask Joe to type into txAdmin. Real RCON is refused under txAdmin (`txAdminServerMode`), so it goes through `pd_devbridge/inbox.txt`, which the resource runs with `ExecuteCommand` (`add_ace resource.pd_devbridge command allow` in `permissions.cfg`).
- `python tools/fivem/devexec.py "<lua>"` or `--file tools/fivem/snippets/<x>.lua`: runs Lua in the connected client (or `--target server`) via the `[custom]/pd_devbridge` resource and returns JSON. Use it to check state after a change (coords, wanted, state bags, entity ownership) and to trigger things (kill, teleport, set wanted).
- `python tools/fivem/logs.py client|server [--errors] [--grep re]`: read both logs yourself instead of asking for F8 output.
- `python tools/fivem/screenshot.py` prints a path to open with Read. It captures the game frame (no NUI: HUD icons, ox_lib menus, inventory and phone are missing) via the existing `[standalone]/screencapture` (which `provide`s screenshot-basic; npwd depends on it, so never add a second screenshot-basic). `--window` captures the desktop instead and needs the game window visible.
- Hot-restarting shared resources (`screencapture`, anything others depend on) crashed FXServer once. Restart only our own resources live; for anything else, do a full restart (kill every `FXServer` process, then relaunch `FXServer.exe`).
- **Never `restart pd_devbridge` through `rcon.py`**: the bridge restarting itself from its own inbox crashed FXServer (mono SIGSEGV), and txAdmin's auto-restart dropped the client. Do a full restart instead.
- `pd_core` depends on `CharacterCreator`, so `stop CharacterCreator` also stops pd_core (and `ensure CharacterCreator` doesn't bring it back). Bear this in mind when bisecting by stopping resources.
- `devexec` control/state samples only see what resources that tick *before* `pd_devbridge` in the frame did (`DisableControlAction` etc.). A resource restarted live moves after it, so compare against a fresh full restart, not a restarted resource.
- Needs `set pd_devbridge true` in `server.cfg` (the `rcon_password` there is unused under txAdmin). **Local dev only:** it's off in `server.cfg.example` and must be off on a public server. `devexec` is console-only; the bridge does nothing while the convar is false.
- A real client still has to be connected (Joe in-game). There's no headless client, and GTA ignores synthetic keypresses, so drive things through natives in `devexec`, not input.
- **Database:** MariaDB 13 (`C:\Program Files\MariaDB 13.0\bin\mariadb.exe`, `mariadb-dump.exe`). The connection string is in `server.cfg` (`mysql_connection_string`). The DB is `Qbox_F38BD9`.

### Resetting player data (to test the new-player creator)
1. Dump the DB to `backups/db/` first.
2. Clear the player tables: `TRUNCATE` `players`, `playerskins`, `users`, `player_*`, `pd_clothing_owned`, `ox_inventory`, `xt_prison*` and the `npwd_*` tables, plus `DELETE FROM properties WHERE owner IS NOT NULL` (use `SET FOREIGN_KEY_CHECKS=0` around it).
3. **Keep** `bank_accounts_new` (job and gang society accounts) and `ox_doorlock`.

## `pd_core` (Lua, `[custom]/pd_core`)

`config.lua` sets the PD spawn `vec4(441.79, -982.07, 30.69, 178.6)`, the creator room `vec4(402.9, -996.86, -99.0, 181.01)`, default nationality and birthdate, `respawnDelay`, and `copDrivebyMinWanted` (5).

| File | Job |
|---|---|
| `client/spawn.lua` | Helpers: fades, teleport with collision wait, `PD.spawnAtPd()` (fires `QBCore:Server/Client:OnPlayerLoaded`) |
| `client/join.lua` | Replaces Qbox multichar. Loads the first character via `qbx_core:server:getCharacters`/`loadCharacter` and spawns at the PD. If there is none, it teleports to the creator room and fires `OpenCharacterCreator`. Also handles `/logout` (`qbx_core:client:playerLoggedOut`) |
| `client/creator_bridge.lua` | `mugshotIntro`/`holdSign` anims. `pd_core:requestName` opens an ox_lib name dialog and answers `CharacterCreator:setName`. `CharacterCreator:finished(first, last, gender)` calls `qbx_core:server:createCharacter`, saves the look with `illenium-appearance:getPedAppearance` + `saveAppearance`, then spawns at the PD |
| `client/wanted.lua` | Every frame: hides wanted stars (HUD 1) and police radar blips, recolours the minimap wanted flash, disables wanted music, the police scanner and police reports |
| `client/death.lua` | `pd_core:client:localPlayerDied` (from patched `qbx_medical`) does an instant black fade, resurrects at the PD, full health, clears the wanted level. Also catches `qbx_medical` laststand/died events and has a dead-ped fallback loop |
| `client/police.lua` | Cops (ped types 6/27/29) in a vehicle can't drive-by (combat attribute 2) unless the player they're in combat with is at `copDrivebyMinWanted`+. Every client handles the cops it has network control of. Each client shares its wanted level as the player state bag `pdWanted` |
| `client/gta.lua` | Re-enables random cops and distant sirens and sets max wanted 5 (re-applied every 10s, because `qbx_ignore` hard-codes them off). Calls `exports.ox_inventory:weaponWheel(true)` so the GTA weapon wheel works, and disables GTA's number-key weapon select on 1-5 (controls 157/158/160/164/165) so those keys only use the ox_inventory hotbar. It only disables them on frames where one of those keys is held: disabling any weapon-select control makes GTA disable the whole group (16/17 scroll, 37 TAB wheel, 157-165), which broke the wheel |
| `shared/testfeatures.lua` | **Test menu catalogue** (data only): every Qbox feature with its setup (job/items/money/licences/time/ped weapons/special), teleports, steps and a 2-player flag. Add new features here |
| `server/testmode.lua` | Test menu server side. Every callback checks the `admin` ace + `exports.qbx_core:IsOptin`. The client sends only a feature id or tool name; the server grants from its own copy of the catalogue (items/money are topped up, not stacked). Specials: `jail` (xt-prison `PdJailPlayer`), `apartment` (qbx_properties `PdGrantApartment`), `dealer` (qbx_drugs `PdEnsureDealer`, dealer `PDTest`). Tools: heal, time, unemployed, jail release, restart robbery resources (needs `add_ace resource.pd_core` for `command.restart`, `command.stop` and `command.start`: restart runs stop + start internally), downed toggle, weed fast-grow |
| `client/testmenu.lua` | `/testmenu` or F6 (admin, after `/optin`). vMenu-style ox_lib menu: Tools + categories > feature > Set me up / Teleport / Steps / Tested tick. Ticks are client KVP `pd_test_<id>`. Backspace = back. "Allow downed state" sets the `pdAllowDowned` player state bag (server-set), which makes `death.lua` and the patched `qbx_medical/client/dead.lua` let stock last stand/death run for that player only |

## `pd_clothing` (in progress: GTA Online-style clothing shops)

The approved plan is `tools/clothing/PLAN.md` (milestones M0-M5). Done: M0 probe, M1 catalogue, M2 shop shell, M3 menu and buying, M4 part 1 (arm types, accessory rules, game-refused items, photo audits). Next in M4: jackets with chosen under-layers, ties, boots vs trousers, hood variants.

| File | Job |
|---|---|
| `shared/shops.lua` | The 14 shops (brand, tier, banner) and the 3 interior layouts. Till circle and changing spots are stored once per layout in the interior's own frame (interior origin + yaw) and turned into world coords here, so client and server use the same numbers |
| `server/catalog.lua` | Loads `data/catalog_<sex>.tsv`: tier, price, starter flag per item key |
| `server/main.lua` | Creates `pd_clothing_owned` (FK to `players`, cascades on character delete). Callbacks `pd_clothing:enter` (near the circle, on foot, alive, not wanted/cuffed, freemode model, claims a free changing spot) and `pd_clothing:buy` (session, catalogue version, item in this shop's tier, price matches, not owned, cash then bank checked explicitly, `INSERT IGNORE`, refund on DB failure). Sessions end on exit, drop and unload |
| `client/shops.lua` | Brand blips (sprite 73), floor circle (`lib.points`), GTA help prompt, E |
| `client/session.lua` | Enter/leave: fade, move to the changing spot, freeze + invincible + `invBusy`, hide and un-collide every ped near the spot (locally), open the menu, save the look via illenium when the menu changed it (also when cut short by death). Ends cleanly on death (`pd_core:client:localPlayerDied` + watchdog), logout and resource stop. Dev hooks: `pd_clothing:client:devEnter/devLeave` events, `devState`/`devShop` exports |
| `client/bridge.lua` | Glue to the C# menu: `pd_clothing:cs:open/buyResult/close` (Lua → C#), `pd_clothing:lua:opened/buy/dirty/closed` (C# → Lua). Purchases go through `lib.callback 'pd_clothing:buy'` here; the menu never talks to the server. Dev: `pd_clothing:client:devMenu` event, `devBuy` export |
| `ClothingShop.net.dll` + `NativeUI.dll` | The menu, built from `src/ClothingShop` (see below) |

- **Menu (`src/ClothingShop`, C#/NativeUI like the creator):** brand banner; Tops/Pants/Shoes/Hats/Glasses/Accessories split by group, then Wardrobe (everything owned, any shop, free). One row per garment, left/right cycles colours; row text = colour name, right = price or "Owned", clothes badge = worn. Scrolling previews, Enter buys (cash then bank) or wears, leaving a list puts back the committed look. Hats/glasses/watches/bracelets/earrings lists have a free "None" row. Each list opens on what you wear (or the first garment if that isn't sold there). Camera framing per list (`ShopCamera.cs`), Q/E (LB/RB) orbit. Money is drawn top right (the bottom right has NativeUI's key hints). Files: `Catalog.cs` (parses the TSV itself, one `Garment` per drawable), `Look.cs` (capture/apply/wear: a top also sets its arms, under-layer and decal), `ShopCamera.cs`, `ShopMenu.cs`.
  - **Build + deploy:** `sh tools/clothing/deploy_menu.sh` (msbuild Release, copy the DLL into `pd_clothing`, `restart pd_clothing`). Uses the creator's committed `packages/` and `NativeUI.dll`; C# 7.3.
  - **Driving it:** `python tools/clothing/menu.py enter <shopId>`, then `open Tops/Shirts`, `down 3`, `right`, `select`, `back`, `state`; add `--shot` for a screenshot. `snippets/clothing_buy_refusals.lua` and `clothing_buy_money.lua` (prefix `CASE='double'|'broke' KEY=... PRICE=...`) check the server's refusals.
  - **NativeUI quirks found here:** a menu built with an empty subtitle has no subtitle object (null). `GoDown()` does nothing in lists longer than 10 (NativeUI uses `GoDownOverflow`), so the dev driver sets `CurrentSelection`. The description box only refreshes on NativeUI's own key handling: call `UpdateDescription()` after changing a row. `UIMenuListItem` fires `OnListSelect`, not `OnItemSelect`. The C# API here has no `GetGameBuildNumber` (Lua passes the build in).
  - The menu polls which menu is visible and what is highlighted every frame instead of relying on NativeUI's events, and re-previews on any change.
- **Arms and gloves:** gloves live in the arms slot (c3 drawables tagged `GLOVES`: 165 male, 196 female). The catalogue build never gives a top gloved arms: base-game tops take the most common gloveless arms from Rockstar's outfits, DLC tops whose own data forces gloves are left out until gloves are sold. `BASE_TOP_OVERRIDES` in `rules.py` holds hand-checked arms (male 13 → 11, checked in-game; male 8 has no clean arms and stays out).
- **Arm types** (`tools/clothing/arms.py`): a top's sleeves are part of the top; the arms drawable (component 3) fills in the skin it leaves visible, so every top needs one "arm type", and tops sharing one look alike at the wrists and shoulders. Sold tops use only 13 arm types (male) / 21 (female), so checking each type once in-game covers every top. `arms.py types|disagree <sex>` lists them and the tops whose forced arms differ from Rockstar's outfits; the sold ones among those were checked side by side and look the same either way, so forced arms stay. Outfits only reveal which arm type ~40 of the glove drawables belong to, so there's no full glove ↔ arm type table yet.
- **Accessory rules** (top flags in the catalogue's `flags` column: 1 starter, 2 blocks chains, 4 blocks scarves, 8 covers wrists; plus `data/rules_<sex>.tsv`: each arms drawable's wrist class and which neck items are chains or scarves):
  - A top tagged `BLOCK_CHAINS` / `BLOCK_SCARFS` (or whose under-layer is) takes off a chain / scarf (neck slot c7 → 0). Rockstar's outfits never pair a chain with such a top.
  - A top covers the wrists if its arm type is in `WRISTS_COVERED_ARMS` or it's tagged `LONG_SLEEVE` (some female arm types carry both). Those tops take off the watch and bracelet, and while you wear one the Watches/Bracelets rows are locked ("Your sleeves cover your wrists"). The wrist classes were set from `audit.py armtypes` sheets (a watch vanishes into a long cuff, a bracelet pokes out over it). An arm type in neither set is treated as covered and listed in `report.md`.
  - Gloves are arms drawables, so any top takes them off (the row says so).
  - Each row says what it would take off ("Takes off your chain and watch."), and a notification confirms it when you wear it.
  - Entering a shop also fixes clashes you walk in with (worn before the rules, or put on with vMenu): `Look.RemoveClashes` runs when the menu opens, a notification says what came off, and the look is saved on leaving. Tops not in the catalogue only get the wrist check. Test: `snippets/clothing_entry_clash.lua` (`ENTRY_LOOK='clash'|'ok'`; save and restore the player's look around it). Ties aren't touched (no reliable tag for which tops allow them).
- **Items the game refuses** (`tools/clothing/wearable.py` → `tools/clothing/wearable.json`, committed): about 100 named, "valid" items per sex (mostly tops from drawable ~445 up, plus some trousers, shoes and hats) are silently refused by `SetPedComponentVariation` / `SetPedPropIndex` on build 3258, probably next-gen-console-only items. The ped keeps its old top while the arms change, which looks like the wrong body. The build leaves them out (and any top whose arms or under-layer are refused). Re-run `wearable.py` after a game-build change; `snippets/clothing_wearable.lua` does the check.
- **Photo audits** (`tools/clothing/audit.py armtypes|disagree|all|tops <sex>`): `snippets/clothing_studio.lua` stands a hidden local ped in the character-creator room (mugshot wall, steady light) with a scripted camera, dresses it through devexec, screenshots, and Pillow tiles the shots into `tools/clothing/audit/*.jpg` (gitignored) to review by eye. The player is parked in the room, hidden and frozen, and sent back to the PD afterwards. Use it before trusting any new rule.
- **Layouts:** low (Discount Store, Binco) changing spot is by the bench and mirror; high (Ponsonbys) is the fitting-room corridor behind the counter; mid (Suburban) has no reachable fitting room (its back door leads into the void), so the spot is on the shop floor facing the tills. Each shop has one changing spot; a second shopper is refused ("someone is already using the changing room").
- **Checking shops in-game:** `python tools/clothing/shopcheck.py <ids>` teleports onto each till circle, enters through the dev hook and prints screenshot paths. `tools/fivem/snippets/clothing_edge.lua` (set `EDGE_CASE`) tests death mid-shop, entering from too far and while wanted. The interior/till finders used to measure the layouts are `snippets/clothing_interiors.lua`, `near_objects.lua`, `topdown.lua`, `open_spots.lua`, `free_dirs.lua`.
- Teleporting with `SetEntityCoords` before collision loads can drop the player through the floor and kill them (pd_core then respawns them at the PD). Dev scripts should wait or use `PD.teleport`-style collision waits.

- **Dev jobs:** `python tools/fivem/rcon.py "pd_clothing_dev <probe|dump> [playerId] [m|f]"` runs a job on a connected client and writes `pd_clothing/dev_out/*.json` (gitignored). Console only, and inert unless `set pd_devbridge true`. Wait for `[pd_clothing dev] <job> complete` in the server log.
- **Pipeline:** `pd_clothing_dev dump` (about 2 minutes, both sexes, uses hidden local peds) → `python tools/clothing/collect.py` (gzips it into `tools/clothing/raw/`, committed) → `python tools/clothing/build_catalog.py` (writes the catalogue and `tools/clothing/report.md`). `python tools/clothing/census.py` explores the dump. The rules live in `tools/clothing/rules.py`.
- **What the game data holds (build 3258):**
  - `GetShopPedComponent` / `GetShopPedProp` fill a struct readable from Lua by passing `string.rep('\0', 256)`: lock hash @0, name hash @8, locate (Rockstar's menu group) @16, drawable @24, texture @32, cost @40, slot @48, character @64, text label @72. Every colour has its own hash, label and name (`GetLabelText`).
  - Real prices exist for only about 13% of items (the rest are 0 or the 9999 placeholder), and there is no cheap/mid/expensive shop field at all. Prices and tiers are therefore mostly our own.
  - Base-game items (the first ~16 drawables per slot) have no shop data. Their names come from labels `<prefix>_FMM|FMF_<drawable>_<colour>` (U tops, L legs, F feet, T neck, SP under-layer, M masks, HT hats, G glasses, W watches, D decals), which are loaded in the game text.
  - Forced / variant links are `{hash, value, slot}`. When the hash is `joaat("0")` the value is an index into that slot's base-game items counted drawable by drawable, colour by colour (so male under-layer 240 = drawable 15 = none). Most tops force their arms (slot 3) and many force their under-layer (slot 8).
  - The restriction-tag native ignores its third argument. The 475 tag names are in `pd_clothing/dev/tags.lua`.
  - 757 ready-made outfits per sex (`SETUP_SHOP_PED_OUTFIT_QUERY`) give known-good combinations.
- **Gotchas found the hard way:**
  - `GetGameTimer()` does not advance inside a frame. A long loop that paces itself with it never yields, freezes the game and gets the client dropped. Yield by counting items.
  - Queueing a large payload with `TriggerLatentServerEvent` gets the client kicked ("latent event packet overflow"). Send one chunk and wait for the server's ack before the next (`dev/dev_client.lua`).
  - A dropped client sits at an error screen and ignores `fivem://connect/...`; kill the `FiveM*` processes and launch the link again.

## CharacterCreator (C# / NativeUI, `src/CharacterCreator`)

- **Build:** `dotnet msbuild CharacterCreator.csproj -p:Configuration=Release` (in `src/CharacterCreator/CharacterCreator`). The NuGet `packages/` folder (CitizenFX.Core.Client) is committed, so no restore is needed. All the code is in `Main.cs`.
- **Deploy:** copy `bin/Release/CharacterCreator.net.dll` to `[custom]/CharacterCreator/`. `NativeUI.dll` and `stream/NativeUI.ytd` are already there.
- **Menus:** Sex, Name (ox_lib popup via pd_core), Heritage (mom/dad list + resemblance/skin sliders), Features (grid and line panels with style presets), Appearance (hair + colour/highlight pickers, overlays with opacity + colour panels, eye colour), Apparel (three preset outfits per sex, starting points to tune), Save & Continue.
- **Applying changes:** each part (heritage, features, hair, overlays, eyes, apparel) is applied only when its own state changes, so the head doesn't flicker.
- **NativeUI panel quirks** (found by disassembling `NativeUI.dll`; don't "simplify" this away):
  - Grid and line panels only align the circle with the grid on their first draw. After the panel moves, `CirclePosition` reads junk.
  - `UIMenuPercentagePanel.Percentage` is computed from the **current mouse X**, not a stored value.
  - `UIMenuColorPanel.CurrentSelection` is a real stored value and safe to read.
  - So the creator keeps its own values, reads a panel only while its private `Pressed` field is true (via reflection), and pushes the stored values back into the panels every frame (`SyncPanels`).
- Keep the descriptions of panel items very short (`"Grid"`, `"Slider"`, `"Hair"`). Long ones wrap and overlap the panel.
- The face-feature directions were checked against GTA's `SetPedFaceFeature` conventions (the first-named extreme is -1).

## Edits to stock Qbox, ox and vMenu files

Every edit is marked with a `pd_core:` comment, and the original is in `backups/pre-pd-changes/`.

- **`server.cfg`:** empty join/quit chat messages, `qbx:acknowledge true`, empty `qbx:motd`, `stop qbx_spawn`, `exec resources/[custom]/vMenu/config/permissions.cfg`, `ensure [custom]`, `setr scully_emotemenu:pointKey "SEMICOLON"` (B is seatbelt, Y is cruise control), `rcon_password` + `set pd_devbridge true` (dev tooling, off in the example).
- **`permissions.cfg`:** `add_ace resource.pd_core command.restart/stop/start allow` (test menu cooldown reset; `restart` alone is denied at its inner stop/start), `add_ace resource.pd_devbridge command allow` (dev bridge inbox).
- **`ox.cfg`:**
  - `inventory:weaponmismatch false`, so ped weapons aren't stripped.
  - `inventory:keys ["I","K","F1"]`, so TAB is free for the weapon wheel.
  - `inventory:suppresspickups 0`.
- **`qbx_core/config`:**
  - `client.lua`: `useExternalCharacters = true`, `startingApartment = false`.
  - `server.lua`: `defaultNumberOfCharacters = 1`.
  - `shared.lua`: `defaultSpawn` = PD, `starterItems = {}`.
- **`qbx_smallresources`:**
  - `qbx_disableservices/config.lua`: max wanted 5, police/SWAT/heli/boat dispatch on.
  - `qbx_entitiesblacklist/config.lua`: cop ped models removed from the blacklist.
  - `qbx_ignore/config.lua`: police vehicle scenario types removed, `ambience = false`.
  - `qbx_ignore/client.lua`: the `populationPedCreating` "don't drop weapons" handler is commented out.
  - `qbx_hudcomponents/config.lua`: weapon wheel, weapon icon and reticle shown, control 37 (TAB) no longer disabled. Wanted stars are still hidden.
  - `qbx_itempickup/config.json`: `disabledPickups` emptied.
- **`qbx_medical`:**
  - `fxmanifest.lua`: `client/damage/*.lua` and `client/wounding.lua` unloaded, so there's no bleeding, limping, injuries or injury alerts.
  - `client/pd_stubs.lua` (new): no-op versions of `EnableDamageEffects`, `DisableDamageEffects`, `EnableBleeding`, `DisableBleeding`, `MakePlayerBlackout`, `MakePlayerFadeOut` and `RemoveBleed`, because `qbx_ambulancejob` calls them.
  - `client/dead.lua`: the `gameEventTriggered` death handler hands off to `pd_core:client:localPlayerDied` while pd_core is running, so there's no last stand, unless the player's `pdAllowDowned` state bag is on (test menu EMS toggle).
- **`illenium-appearance/shared/config.lua`:** the 15 `type = "clothing"` stores removed from `Config.Stores` (pd_clothing runs clothing shops). Barbers, tattoo shops, the surgeon, the police locker room and all exports are unchanged.
- **`qbx_ambulancejob/config/server.lua`:** `wipeInvOnRespawn = false`.
- **`qbx_ambulancejob/server/main.lua`:** `registerArmory` retries until ox_inventory's `RegisterShop` export exists (it used to fail with "No such export RegisterShop" at startup, so the EMS armory never registered).
- **Test-menu fixes (features that were blocked or broken):**
  - `ox_inventory/client.lua`: the hotbar keys 1-5 and the F1 hotbar toggle no longer bail out when `EnableWeaponWheel` is on. `weaponWheel(true)` used to kill the whole hotbar; weapon and ammo items stay blocked, as intended.
  - `ox_inventory/data/items.lua`: added `markedbills`, `microwave`, `tablet`, `iphone`, `samsungphone`, `laptop`, `heavyarmor`, `police_stormram`, `medikit` (used by robbery rewards, pawnshop, police car items, Medicine shop).
  - `ox_inventory/data/shops.lua`: targets added for Medicine, BlackMarketArms, YouTool #2 and Liquor #7 (unreachable with `inventory:target true`).
  - `qbx_houserobbery/config/server.lua` `minimumPolice = 0`; `qbx_truckrobbery/config/server.lua` `numRequiredPolice = 0`.
  - `qbx_storerobbery/config/shared.lua`: registers 29-33 pointed one safe too far (33 pointed at a missing safe and errored); safe 3 was a duplicate of safe 2 and is now the Grove St safe (from the qb original).
  - `xt-prison`: `bridge/compat/server.lua` adds jail-time authorisation (`pdAuthorizeJail`/`pdConsumeJailAuth`) and the `PdJailPlayer` export; `server/sv_main.lua` `setJailStatus` only accepts the authorised time (clients could release themselves) and the cop count uses `utils.isCop` (was `config.policeJobs`, always 0); `server/sv_prisonbreak.lua` alarm and item-removal chances were inverted; `server/sv_commands.lua` authorises `/jail`.
  - `qbx_drugs`: `client/deliveries.lua` dealer zones ported from qb-target/PolyZone to ox_target/ox_lib zones, dealer shop is an ox_lib menu (was a qb-inventory event); `server/deliveries.lua` adds `qb-drugs:server:buyDealerItem` (validated purchase) and the `PdEnsureDealer` export.
  - `qbx_lapraces`: `server/main.lua` creators = the `admin` ace (was a `"PUTCID"` placeholder + qb permissions); new `client/pd_menu.lua` (`/races`) replaces the missing qb-phone racing app; `fxmanifest.lua` loads it.
  - `qbx_properties`: `server/apartmentselect.lua` body moved into `selectApartment()` + `PdGrantApartment` export (no first-character creator); `server/property.lua` rent thread gets the property id (rent was never charged); `config/shared.lua` `furnitured_midapart` commented out (model not streamed).
  - `qbx_weed/client/main.lua`: `invBusy` cleared after planting/feeding (it locked the inventory).
  - Key clashes: `qbx_hud` menu `I` → F10 (F9 is the vehicle radio toggle), NPWD phone `m` → F3 (`npwd/config.json`), `qbx_crouch` `K` → J (K is ox_inventory's second key), scully point B → `;` (`SEMICOLON`; B is seatbelt, Y is cruise control). FiveM saves a player's key per command name, so a changed default never reaches anyone who already joined. Every moved key therefore also gets a **renamed keybind**, so the new default applies to everyone and the old saved key goes dead: `qbx_hud/client/main.lua` `hud_menu` → `pd_hud_menu`, scully `client/modules/point.lua` `pointKey` → `pd_point`, `qbx_crouch` `crouch` → `pd_crouch`, npwd `toggleCommand` `phone` → `openphone` (so the chat command is `/openphone`). ox_inventory `client.lua` `inv` → `pd_inv` (stock Qbox saved F2, which is vMenu noclip) and `hotbar` → `pd_hotbar` (stock saved TAB, the weapon wheel). Do the same for any future key change; never ask players to rebind.
  - `[custom]/vMenu/config/locations.json`: `[Test] ...` teleports for each test-menu feature (generated from the catalogue).
- **`qbx_vehiclekeys/config`:**
  - `shared.lua`: default `noLock = true`, `shared = true`, so no keys, locks or hotwiring.
  - `client.lua`: `carjackEnable = false`.
  - The resource stays running because many resources call its exports.
- **`[custom]/vMenu/config/permissions.cfg`:** weather and time sync off (Renewed-Weathersync owns them). Permissions are **on** (`vmenu_use_permissions true`) so single features can be removed: the Voice Chat menu (pma-voice owns voice) and Misc → Restore Appearance / Restore Weapons (they fight pd_core's respawn) are commented out, and `vmenu_disable_spawning_as_default_character true`. The Time grants were fixed from `group.everyone` to `builtin.everyone`. With permissions on, a feature only appears if it has an `add_ace` grant. vMenu was copied from `stuff-for-claude/vMenu`, the newest copy (v3.3.1).
  - vMenu saves to client-side KVP, never to the DB. Saved peds/MP characters, saved vehicles and weapon loadouts are saved when you save them. Toggles (god mode, ignored by police, unlimited ammo, notifications…) are only saved when you press Misc → **Save Personal Settings**. Never Wanted is never saved.
  - `[custom]/vMenu/pd_session_reset.lua` (new, added to vMenu's `fxmanifest.lua` before the client DLL) deletes every `settings_*` KVP on resource start, so each session starts on vMenu defaults. It has to live inside vMenu because KVP is scoped per resource. It keeps `ped_`, `mp_ped_`, `veh_`, loadouts and the default character.
  - Weapon Loadouts only grants `Menu` + `Equip` (not `.All`), so "Equip on Respawn" never appears. vMenu never hands out weapons automatically.

## Conventions

- **Everything must work in multiplayer.** The gameplay *feels* single-player (one character, solo sandbox), but there can be several players on the server at once, and every change must behave correctly with them:
  - **Entity ownership:** natives that change an entity (`SetPedCombatAttributes`, tasks, health, vehicle mods…) only stick on the client that has network control of it, and control migrates between players. Run such logic on **every** client, for the entities that client owns (`NetworkHasControlOfEntity`), and keep re-applying it so the new owner applies it after a migration.
  - **Local vs shared:** HUD, audio, camera, fades and the local player's own ped are per-player and fine to do client-side. Anything other players should see, or that touches shared world state (other peds, vehicles, doors, weather), needs syncing (server events, state bags, or the ownership rule above).
  - **Per-player state:** never use one global for "the player". Key server state by source/citizenid. Events like death, respawn and wanted level must only affect the player they belong to.
  - **Server authority:** anything that grants items or money, or writes to the DB, goes through the server, and the server must validate it.
  - If something can only be done single-player, say so and note it in "Known issues" below.
- Put gameplay changes in `pd_core` where possible. Only edit Qbox files when there's no other way, and then:
  1. Back up the original to `backups/pre-pd-changes/` first.
  2. Add a `pd_core:` comment explaining the edit.
  3. Prefer config files over code.
- Don't stop core Qbox resources (`qbx_vehiclekeys`, `qbx_medical`, etc.). Other resources call their exports. Neutralise them through config or stubs instead.
- Weapons are plain GTA ped weapons on the wheel. Weapons in the ox_inventory aren't usable while the wheel override is on.
- Shell tip for this machine: Bash heredocs containing apostrophes sometimes fail to parse. Write scripts with the Write tool and run them (`python -I script.py`). `[bracket]` paths need `-LiteralPath` in PowerShell.

## Known issues and things tried

- **Test menu, needs 2 players:** cuffing/escort/jail of another player, EMS revive/treat of another player, boss menu hire. Single-player you can only test your own side.
- **pd_clothing, not verified live:** the "shop full" refusal and hiding other players need a second client. The menu was driven through the dev hook, not a keyboard or pad, so Q/E orbit is untested; only the male catalogue was tried in-game. Clothes you wore before the shops existed (creator/vMenu) show a price until the M5 migration marks them owned. Restarting `pd_clothing` while an item is being previewed leaves that preview on the ped (the C# side is already gone); it isn't saved.- **Hunger and thirst kill through invincibility:** at 0 hunger/thirst Qbox sets health directly, which `SetEntityInvincible` doesn't stop. A starving tester dies (and respawns at the PD) mid-test; top them up with `Functions.SetMetaData('hunger'/'thirst', 100)`. The wanted-level refusal couldn't be tested: `SetPlayerWantedLevel` / `ReportCrime` from devexec left the wanted level at 0 in this session (cause not found).
- **Pawnshop ban trap:** `qbx_pawnshop` server events permanently ban a player who fires them more than 5m from the shop. Never trigger them remotely (the test menu only teleports you there).
- **xt-prison is still client-authoritative for the countdown:** the client ticks its own `jailTime` state bag down and sets it on checkout. The callback route is fixed, but a modified client could still edit its state bag.
- **Drug corner selling / deliveries** use `animations:client:EmoteCommandStart` and `InteractSound_SV:PlayOnSource`, which aren't installed: no knock sound or delivery emote, otherwise works.
- **Not persisted:** ped weapons and vMenu appearance changes don't survive a disconnect. Car damage is partly saved by Qbox garages (health, windows, doors, tyres) but not dents.
- **Cop-car shotgun reward:** ox_inventory still blocks it with `DisablePlayerVehicleRewards` every frame inside its own code.
- **First-person FOV (all scrapped):**
  - There's no `SetGameplayCamFov` native.
  - A fake scripted first-person camera was tried and removed: the gameplay cam position goes stale while a script cam renders, and you could see inside your own head.
  - The `dsound.dll` FOV mods (`gta5fov`, the old `FOV` resource) patch GTA5.exe code. They can't run as server resources, their signatures are for build 1290 (the server enforces 3258), and they're anti-cheat risks.
  - `fpv-enforcer` and `fzt_fov` don't change on-foot FOV.
  - The only option is each player's own slider or `profile_fpsFieldOfView` in F8.
