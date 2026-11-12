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
| `txData/Qbox_F38BD9.base/resources/[custom]/` | Our resources: `pd_core`, `CharacterCreator`, `vMenu` |
| `src/CharacterCreator/` | C# source for the creator (built DLL is copied into `[custom]/CharacterCreator`) |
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

- **Start:** run `UltimateQBX\FXServer.exe`. txAdmin then auto-starts the server. Game: `localhost:30120`. Panel: http://localhost:40120.
- Make sure no other `FXServer` process is running first, or the ports clash.
- **Reload after changes:** run `restart <resource>` / `ensure <resource>` in the txAdmin console, or restart the whole server. Restart the whole server after editing `server.cfg`, `ox.cfg` or Qbox configs. For the creator, run `restart CharacterCreator` then `ensure pd_core`, then reconnect: the join flow only runs on connect.
- **Server errors** appear in `txData/default/logs/fxserver.log`.
- **Client errors** only appear in the in-game F8 console. Almost all our logic is client-side, so it can only be verified in-game.
- No Lua interpreter is installed locally, so Lua can't be syntax-checked here.
- **Database:** MariaDB 13 (`C:\Program Files\MariaDB 13.0\bin\mariadb.exe`, `mariadb-dump.exe`). The connection string is in `server.cfg` (`mysql_connection_string`). The DB is `Qbox_F38BD9`.

### Resetting player data (to test the new-player creator)
1. Dump the DB to `backups/db/` first.
2. Clear the player tables: `TRUNCATE` `players`, `playerskins`, `users`, `player_*`, `ox_inventory`, `xt_prison*` and the `npwd_*` tables, plus `DELETE FROM properties WHERE owner IS NOT NULL` (use `SET FOREIGN_KEY_CHECKS=0` around it).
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
| `client/gta.lua` | Re-enables random cops and distant sirens and sets max wanted 5 (re-applied every 10s, because `qbx_ignore` hard-codes them off). Calls `exports.ox_inventory:weaponWheel(true)` so the GTA weapon wheel works |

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

- **`server.cfg`:** empty join/quit chat messages, `qbx:acknowledge true`, empty `qbx:motd`, `stop qbx_spawn`, `exec resources/[custom]/vMenu/config/permissions.cfg`, `ensure [custom]`.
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
  - `client/dead.lua`: the `gameEventTriggered` death handler hands off to `pd_core:client:localPlayerDied` while pd_core is running, so there's no last stand.
- **`qbx_ambulancejob/config/server.lua`:** `wipeInvOnRespawn = false`.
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

- **`qbx_ambulancejob` startup error:** `No such export RegisterShop in resource ox_inventory`. It was there before our changes and only affects the EMS armoury shop.
- **Not persisted:** ped weapons and vMenu appearance changes don't survive a disconnect. Car damage is partly saved by Qbox garages (health, windows, doors, tyres) but not dents.
- **Cop-car shotgun reward:** ox_inventory still blocks it with `DisablePlayerVehicleRewards` every frame inside its own code.
- **First-person FOV (all scrapped):**
  - There's no `SetGameplayCamFov` native.
  - A fake scripted first-person camera was tried and removed: the gameplay cam position goes stale while a script cam renders, and you could see inside your own head.
  - The `dsound.dll` FOV mods (`gta5fov`, the old `FOV` resource) patch GTA5.exe code. They can't run as server resources, their signatures are for build 1290 (the server enforces 3258), and they're anti-cheat risks.
  - `fpv-enforcer` and `fzt_fov` don't change on-foot FOV.
  - The only option is each player's own slider or `profile_fpsFieldOfView` in F8.
