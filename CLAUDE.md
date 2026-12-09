# FiveM police-station gamemode (Qbox)

A Qbox (QBX) FiveM server turned into a single-player-style GTA sandbox with a police-station theme:

- One character per player. The first join opens a custom mugshot-room character creator. Later joins spawn straight at Mission Row PD.
- Normal GTA police. You can get a wanted level, but nothing on screen or in audio ever tells you.
- Shops have clerks who can be held up, GTA Online style (`pd_robbery`).
- GTA Online's tattoo parlours (`pd_tattoo`), whose artists can be held up too.
- GTA Online's barber shops (`pd_barber`), whose barbers can be held up too.
- GTA Online's phone and internet (`pd_phone`): the iFruit on the Up key, held in the hand as in story mode; every website as in Online. Dynasty 8's apartments and garages and the car websites' cars can really be bought (`pd_property`); buying anything else ends on that site's "Purchase Failed" page. Ours on top: a GPS app, and on foot the minimap shows only while it is open (`pd_core/client/minimap.lua`; F6 switch).
- GTA Online's apartments and garages (`pd_property`): bought at the building's For Sale sign or on Dynasty 8, walked into through their door cutscene, each owner's copy in its own routing bucket; garages store any street car driven in (or bought on a car website) and give it back as your personal vehicle. There is no car dealer: cars come from the street and the websites, as in Online. Ours on top: properties can be sold (half what was paid) from the Interaction Menu inside or on Dynasty 8, and cars with no garage spot wait in vehicle storage.
- GTA Online's taxis (`pd_taxi`): Downtown Cab Co. on the phone, hailing, the meter, the fare and the console version's skip.
- GTA Online's Interaction Menu on M (`pd_interaction`), cut down: Apartment Style, Invite to Apartment, Style (Accessories, Outfit, Helmet Visor, Hood, Jacket) and Kill Yourself; plus ours: Sell Property, Vehicle Storage and Hijack Style (story mode's gunpoint jack and Michael's, Franklin's or Trevor's unarmed one, `pd_core`, or Online's).
- Dying respawns you at the PD instantly: no downed state, no hospital, nothing lost.
- Vanilla-feeling gameplay: no vehicle keys or hotwiring, no fuel, no bleeding or injuries, no hunger, thirst or stress, no paychecks, the normal weapon wheel and weapon pickups, GTA's own HUD and minimap (Z as in Online: cash and bank, then the big minimap). Only the core stock resources run: see "Stock resources" below (vMenu went on 2026-11-16, the rest of the stock features on 2026-11-18).

## Layout

| Path | What it is |
|---|---|
| `UltimateQBX/` | FXServer binaries (`FXServer.exe` starts txAdmin) |
| `txData/default/` | txAdmin profile; logs in `txData/default/logs/` (`fxserver.log` = server console) |
| `txData/Qbox_F38BD9.base/` | **The live server data**: `server.cfg`, `ox.cfg`, `resources/` |
| `txData/Qbox_F38BD9.base/resources/[custom]/` | Our resources: `pd_core`, `CharacterCreator`, `pd_clothing`, `pd_guns`, `pd_robbery`, `pd_carmod`, `pd_tattoo`, `pd_barber`, `pd_phone`, `pd_property`, `pd_interaction`, `pd_taxi`, `pd_mission` and `pd_heist` (heists, in progress), `pd_devbridge` (dev only) |
| `tools/fivem/` | Dev tooling: RCON, devexec, log readers, lint (see "Live testing") |
| `tools/clothing/` | Clothing-shop data tooling: raw game dump, the interpreter that runs Rockstar's shop rules, in-game photo measurements, catalogue builder, report, and the plan (`PLAN.md`) |
| `src/CharacterCreator/` | C# source for the creator (built DLL is copied into `[custom]/CharacterCreator`) |
| `src/ClothingShop/` | C# source for the clothing shop menu (built DLL is copied into `[custom]/pd_clothing`) |
| `tools/guns/` | Gun shop data tooling: game dump, what Rockstar's shop script answered, our rules, the builder, report, and the plan (`PLAN.md`) |
| `src/GunShop/` | C# source for the gun shop's wall, camera and menu (built DLL is copied into `[custom]/pd_guns`) |
| `tools/robbery/` | Shop robbery data tooling: what Rockstar's hold-up scripts answered, the game dump, our rules, the builder, the drive and photo scripts, and the plan (`PLAN.md`) |
| `tools/carmod/` | Car mod shop data tooling: the game dump, Rockstar's shop data, the crawler that walks their menu like a player, our rules, the builder, the drive and photo scripts, and the plan (`PLAN.md`) |
| `src/CarModShop/` | C# source for the car mod shop's menu, previews and camera (built DLL is copied into `[custom]/pd_carmod`) |
| `tools/tattoo/` | Tattoo parlour data tooling: the game's tattoo list, what Rockstar's tattoo shop script answered, our rules, the builder, the menu driver, report and plan (`PLAN.md`) |
| `src/TattooShop/` | C# source for the tattoo parlour's menu and camera (built DLL is copied into `[custom]/pd_tattoo`) |
| `tools/barber/` | Barber shop data tooling: what Rockstar's barber script answered, the game's colours, our rules, the builder, the menu driver, report and plan (`PLAN.md`) |
| `tools/property/` | Apartments and garages data tooling: the game's metadata positions (`dump.py`), Online's property table and every property data function and cutscene of theirs tabulated (`rockstar.py`), our rules, the builder, report and plan (`PLAN.md`) |
| `src/PropertyMenu/` | C# source of the generic script menu (one NativeUI menu the Lua fills; its events are named after the resource it runs in; the built DLL is copied into `[custom]/pd_property`, `[custom]/pd_interaction` and `[custom]/pd_heist`) |
| `tools/phone/` | Phone and browser data tooling: what Rockstar's phone and internet scripts send the game's movies (recorded), the game's DLC vehicle list, our rules, the builder, the drive script, report and plan (`PLAN.md`) |
| `tools/heist/` | GTA Online's 2015 heists (in progress; the engine core `[custom]/pd_mission` runs the setups' basic rules): the M0 probes, Rockstar's 33 heist mission files from their cloud (`cloud.py`, `raw/cloud/`), their own loader and saver run on them (`fmmc.py`, `missions/`, `report.md`), the heist data their code holds (`rockstar.py`, `rs_heists.json`: order, Lester's calls, fees, payouts), the builder of `pd_mission`'s and `pd_heist`'s data (`build.py`), what the missions use against what is built (`coverage.py`, `coverage.md`), and the plan (`PLAN.md`) |
| `tools/taxi/` | Taxi tooling: the survey of both versions (`PLAN.md`), the real-key phone call (`call.py`); the working specs of `AM_TAXI.sc` stay local (gitignored: they quote Rockstar's source) |
| `tools/playtest/` | End-to-end play-testing with real input: how it's done (`README.md`), what each pass found (`FINDINGS.md`), and the sweeps over every robbery post, property entrance, apartment activity and car mod shop |
| `src/BarberShop/` | C# source for the barber's menu, colour bar and browse camera (built DLL is copied into `[custom]/pd_barber`) |
| `backups/pre-pd-changes/` | Untouched originals of every stock file we edited that still runs (same relative paths). Originals of removed resources' files are in `deprecated/pre-pd-changes/` |
| `backups/db/` | `mariadb-dump` snapshots taken before each DB wipe |
| `deprecated/` | Stock resources we removed, under `resources/` with their old bracket folders (gitignored; their history is in git). **Don't look in here** unless you need to see how a removed feature worked to help build a new one |
| `backups/vmenu/` | vMenu as it ran here, config included (`resource/`), and everything it had saved in Joe's game client (`saves.json`). Committed. See "vMenu removed" in `STOCK.md` |
| `stuff-for-claude/` | Inspiration only (old CFX test server, original creator, vMenu copies, FOV mods). **Do not edit.** |
| `ROADMAP.md` | **The work in hand, in order:** the next item (a reworked police system), every play-test issue Joe has reported (fix and check each, then move it to Done), and how to play-test so they get caught. Read it at the start of a session; add every new report from Joe to it before starting work |
| `FUTURE.md` | Long-term goals Joe has parked (a gritty realistic world where actions have consequences, unscripted open-world heists, Rockstar's console heists (parked 2026-12-08), selling the clothes newer than build 3258, reading Rockstar's newer game files, the Eclipse Blvd Garage). **Not next steps:** don't start one unless he asks |

## Feature docs

Each feature's full notes (its files, data pipeline, dev drivers, what was found the hard way, known issues) are in its own `CLAUDE.md`, so they only load when they are needed. **Before working on a feature (its resource, its `tools/` folder or its C# source), read its doc.** Claude Code also loads a doc by itself once it reads a file in that doc's folder, but not from the feature's other folders.

| Feature | Doc |
|---|---|
| `pd_core`: join, spawn, death, wanted, police, money and the Z key, the test menu | `txData/Qbox_F38BD9.base/resources/[custom]/pd_core/CLAUDE.md` |
| `CharacterCreator` | `src/CharacterCreator/CLAUDE.md` |
| `pd_clothing` (and the shared interpreter, `tools/clothing/rscript.py`) | `tools/clothing/CLAUDE.md` |
| `pd_guns` | `tools/guns/CLAUDE.md` |
| `pd_robbery` | `tools/robbery/CLAUDE.md` |
| `pd_carmod` | `tools/carmod/CLAUDE.md` |
| `pd_tattoo` | `tools/tattoo/CLAUDE.md` |
| `pd_barber` | `tools/barber/CLAUDE.md` |
| `pd_phone` | `tools/phone/CLAUDE.md` |
| `pd_property` | `tools/property/CLAUDE.md` |
| `pd_interaction` | `txData/Qbox_F38BD9.base/resources/[custom]/pd_interaction/CLAUDE.md` |
| `pd_taxi` | `tools/taxi/CLAUDE.md` |
| Heists (`pd_mission`, `pd_heist`; in progress) | `tools/heist/CLAUDE.md` |
| Edits to stock Qbox and ox files, removed resources, vMenu | `STOCK.md` |

What every feature leans on, from `pd_core`:
- `client/death.lua` fires `pd_core:client:localPlayerDied` once per death (the shops, phone and properties end what the player was doing on it), respawns the player at the PD, then fires `pd_core:client:respawned`. A resource can take the respawn over (`takeRespawn` / `respawnDone` / `releaseRespawn`, as pd_mission does during a run).
- The test menu (F6 or `/testmenu`, admin after `/optin`): **every new feature gets an entry in `pd_core/shared/testfeatures.lua`.** Its "Show shop floor circles" switch (`exports.pd_core:shopCircles()`) is read by every shop's floor circle.
- Rockstar's MP cutscene state (`NETWORK_SET_IN_MP_CUTSCENE`) is safe to use (2026-12-08): left alone it can leave the player's ped fixed in place for good in FiveM; `pd_core/client/mpcutscene.lua` unfixes the player whenever one ends (details in pd_core's doc). Call `SET_LOCAL_PLAYER_VISIBLE_IN_CUTSCENE(..., TRUE)` before it and never hide the player by script during it: the after-cutscene pass that FiveM misses also clears a remote visibility override, and without these the player stays invisible to everyone else, or can't be hidden from them, for good.
- Regions (`pd_core/shared/regions.lua`, 2026-11-29): is a point / entity / player in an area (angled boxes, spheres, same interior), which objects of some models are in it (`Regions.tillsIn`: the map's tills). Include `'@pd_core/shared/regions.lua'` in a resource's `shared_scripts`, or call pd_core's exports `inRegion`, `entityInRegion`, `objectsInRegion`, `tillsInRegion`, `playersInRegion`. pd_robbery finds every shop's tills with it.
- Shops refuse a customer whose clerk isn't serving: `pd_robbery`'s `canServeAt` (server) and `clerkAt` / `servingAt` (client).
- What a shop says (refusals, "Item purchased.") goes through `PDNotice(inMenu, text)` (`pd_core/shared/notice.lua`, in each shop's `client_scripts` as `'@pd_core/shared/notice.lua'`): in the open menu's highlighted row description for 4 s, as Rockstar's shops do (`src/Shared/MenuNotice.cs`, linked into each shop's C# project; event `<resource>:cs:notice`; the money in the corner is the game's own display, `src/Shared/ShopCash.cs`), else as GTA's help text for 4 s, which the shop's own prompt waits for (`PDNoticeShowing()`). ox_lib's notifications are off (`pd:notifications` in `ox.cfg`). A shop's "press to browse" key is `INPUT_CONTEXT` (51), the key its prompt shows.

When a feature's doc changes (new files, a new pipeline step, something found the hard way), update that doc, not this file. Only what every task needs belongs here.

## Git

- Repo: https://github.com/Joeb1603/FiveMServer (private), branch `main`. The whole project folder is one repo.
- **Gitignored, never commit:**
  - `txData/Qbox_F38BD9.base/server.cfg` (licence key + DB string), `server.cfg.bkp` and `backups/pre-pd-changes/server.cfg`. `server.cfg.example` is the redacted copy: when you change `server.cfg`, mirror the change there.
  - `txData/admins.json` and `txData/default/` (txAdmin accounts and logs).
  - `backups/db/`, `UltimateQBX/`, `stuff-for-claude/`, server `cache/`/`db/`, and C# `bin/obj/.vs/packages`.
- `src/CharacterCreator` used to be its own repo (uni GitLab "menu-project"). That history was dropped, and it's now plain files in this repo.

## Running and testing

- **Game build:** 3889 (The Kortz Center Heist; `sv_enforceGameBuild` in `server.cfg`, raised from the template's 3258 on 2026-11-17). FXServer artifact 38435 supports it. Every shop's data was rebuilt from 3889 dumps, except that the clothes shops still sell only the garments 3258 had (`SELL_ONLY_BUILD` in `tools/clothing/rules.py`; the new clothes wait for their measuring, `FUTURE.md`).
- **Start:** run `UltimateQBX\FXServer.exe` (from a shell: `Start-Process` it with that folder as the working dir; a full restart is `stopgame.py`, then relaunching it: the server process itself is safe to kill). txAdmin then auto-starts the server. Game: `localhost:30120`. Panel: http://localhost:40120.
- Make sure no other `FXServer` process is running first, or the ports clash.
- **When you're done testing, shut the game and the server down** to save power: `python tools/fivem/stopgame.py` (`--keep-server` to leave the server up). It closes each game copy by typing `quit` into its F8 console and only then stops the server. **Never force-kill the game** (`Stop-Process` on `FiveM*`): twice on 2026-11-20 that left a game process half-dead, which froze the desktop's mouse and blocked every FiveM launch until Windows restarted. The script reports `STUCK` if that ever happens: tell Joe, and don't launch the game or send input. Leave things running only if Joe asks, or if more testing follows straight away in the same task.
- **Reload after changes:** run `restart <resource>` / `ensure <resource>` in the txAdmin console, or restart the whole server. After editing a resource's `fxmanifest.lua` (a new file), run `refresh` first: a plain restart keeps the old manifest, and the client never gets the new file. Restart the whole server after editing `server.cfg`, `ox.cfg` or Qbox configs. For the creator, run `restart CharacterCreator` then `ensure pd_core`, then reconnect: the join flow only runs on connect. Restarting `CharacterCreator` live drops a connected client anyway (it streams `NativeUI.ytd`): close the game (`stopgame.py --keep-server`) and launch `fivem://connect/localhost:30120` again.
- **Server errors** appear in `txData/default/logs/fxserver.log`.
- **Client errors** appear in the in-game F8 console, which is also written to `%LOCALAPPDATA%\FiveM\FiveM.app\logs\CitizenFX_log_*.log` (one file per game launch). Almost all our logic is client-side, so it can only be verified with a client connected.
- **Lint:** `python tools/fivem/lint.py` (luacheck + `.luacheckrc`, handles CfxLua `+=`). Run it after every Lua edit. There's no Lua interpreter, so this is the only offline check.

### Live testing from the terminal (`tools/fivem/`, see its README)
- `python tools/fivem/rcon.py "restart pd_core"`: runs console commands and prints the log lines they produced, so there's no need to ask Joe to type into txAdmin. Real RCON is refused under txAdmin (`txAdminServerMode`), so it goes through `pd_devbridge/inbox.txt`, which the resource runs with `ExecuteCommand` (`add_ace resource.pd_devbridge command allow` in `permissions.cfg`).
- `python tools/fivem/devexec.py "<lua>"` or `--file tools/fivem/snippets/<x>.lua`: runs Lua in the connected client (or `--target server`) via the `[custom]/pd_devbridge` resource and returns JSON. Use it to check state after a change (coords, wanted, state bags, entity ownership) and to trigger things (kill, teleport, set wanted).
- `python tools/fivem/logs.py client|server [--errors] [--grep re]`: read both logs yourself instead of asking for F8 output.
- **Recording the game (what moves):** `.venv/Scripts/python.exe tools/fivem/record.py setup|start|stop|frames VIDEO t1 t2 ...|frames VIDEO --every 0.5` drives OBS Studio (open on Joe's PC, WebSocket server on, port 4455; the script reads the password from OBS's own `plugin_config/obs-websocket/config.json`, never copies it). `setup` makes the OBS scene `PD Game` with one Window Capture of the game (Windows' own capture method: works with other windows on top or the game behind, not minimised); `start` switches OBS to it and records, `stop` puts OBS back on Joe's scene and prints the video's path (his recording folder, `G:/recording/videos`); `frames` pulls JPEGs at given seconds into `tools/fivem/frames/` (gitignored; tile them with Pillow into a contact sheet to read many at once). Unlike `screenshot.py` it doesn't lag and includes NUI. Time frames from a devexec thread's log started right after `start` (the log's 0 is about 1 s into the video). OBS's Game Capture doesn't work with FiveM (its hook loads and the capture stops at once: black video). Needs `obsws-python` and `imageio-ffmpeg` in `.venv` (the latter brings ffmpeg). Joe's OBS canvas is 2560x1440: the game frame is scaled to fill it, nothing of his set-up is changed but the added scene. **With the monitor off (Windows falls back to a 1024x768 desktop) the window capture records black**, whatever the window size: use per-frame logs and `screenshot.py` bursts then, tiled with `python tools/fivem/sheet.py OUT.jpg @list.txt` (one image path per line).
- Head close-ups: `snippets/face_cam.lua` (a camera at the player's face; `OFF=true`), `snippets/mask_clone.lua` (a frozen clone 2 m out with its own camera; prefix `MASK=52 BLEND=0.68 FINAL=true`).
- `python tools/fivem/screenshot.py` prints a path to open with Read. It captures the game frame (no NUI: HUD icons, ox_lib menus, inventory and phone are missing) via the existing `[standalone]/screencapture` (which `provide`s screenshot-basic; never add a second screenshot-basic: it would take the name and stop screencapture). `--window` captures the desktop instead and needs the game window visible.
- Hot-restarting shared resources (`screencapture`, anything others depend on) crashed FXServer once. Restart only our own resources live; for anything else, do a full restart (kill every `FXServer` process, then relaunch `FXServer.exe`).
- **Never `restart pd_devbridge` through `rcon.py`**: the bridge restarting itself from its own inbox crashed FXServer (mono SIGSEGV), and txAdmin's auto-restart dropped the client. Do a full restart instead.
- `pd_core` depends on `CharacterCreator`, so `stop CharacterCreator` also stops pd_core (and `ensure CharacterCreator` doesn't bring it back). Bear this in mind when bisecting by stopping resources.
- `devexec` control/state samples only see what resources that tick *before* `pd_devbridge` in the frame did (`DisableControlAction` etc.). A resource restarted live moves after it, so compare against a fresh full restart, not a restarted resource.
- Needs `set pd_devbridge true` in `server.cfg` (the `rcon_password` there is unused under txAdmin). **Local dev only:** it's off in `server.cfg.example` and must be off on a public server. `devexec` is console-only; the bridge does nothing while the convar is false.
- A real client still has to be connected (Joe in-game). There's no headless client. Most things are driven through natives in `devexec` and the resources' dev hooks (quick, and the game window needn't be in front).
- **Real keyboard and mouse:** `python tools/fivem/input.py e:1000 rmb:down wait:3000 lmb rmb:up backspace` sends real input (Windows `SendInput` with hardware scan codes) to the game window, bringing it to the front first (`--back` gives focus back). Use it to test what a player really presses. What makes GTA take it, all measured:
  - Keys are held (120 ms by default, `e:800` for longer): GTA reads input once a frame and drops an instant tap. Scan codes, not virtual-key codes.
  - After the window gets focus back the game ignores input for a moment: the script waits 0.8 s (0.3 s lost half a 500 ms press).
  - Keys and mouse buttons are exact (arrows, Enter, Backspace, Space, E, Left Shift, F6, both mouse buttons). **Mouse movement is not usable for the camera:** the cursor is clipped to the window, and the turn per count came out erratic (6-17°, sometimes the wrong way, up/down ignored). Set the camera with natives in `devexec` (`SetGameplayCamRelativeHeading` / `SetGameplayCamRelativePitch`) and use the real buttons. Moving the mouse while a button is held does work for the gun shop's turn. The game's own menu cursor (`INPUT_CURSOR_X/Y`) doesn't follow synthetic moves at all, so the LSC camera drag can only be tried with a real mouse; it does follow `SetCursorPos`, so a click on a menu row is `tools/fivem/clickat.py X Y` (2026-11-28, when relative moves didn't turn the gameplay camera at all either; the right stick did).
  - Seeing what was on screen: `screenshot.py` lags (two shots a second apart can be the same frame), and `--window` comes out black for this game. To check a camera, log `GetFinalRenderedCamCoord` / `GetFinalRenderedCamRot` / `GetFinalRenderedCamFov` from a devexec thread (that is how the LSC outro's 1° field of view was found). `snippets/topcam.lua` (prefix `OFF=nil X,Y,Z=...`, or `OFF=true` to remove it) looks down at a point, for floor markers. Menus drawn by NUI (ox_lib, the test menu) never show in screenshots: read their state through an export (`exports.pd_core:devTestMenu()`).
  - It takes over the desktop while it runs: the game window must stay in front, and Joe can't use the PC meanwhile.
  - **Two players:** a second game copy on this PC is `FiveM.exe -cl2 fivem://connect/localhost:30120`, started once the main copy's character has loaded. It is its own player with its own character (a dev-only switch in qbx_core, `STOCK.md`). `input.py --copy=2 ...` types into it, `devexec --target <its player id>` runs Lua in it (ids from `devexec --target server "return GetPlayers()"`). Its taps work (E), but held W didn't move it (2026-12-06; walk.py's pad would reach both games): walk it with `snippets/nav_probe.lua` on its id. `screenshot.py --target <id>` shows its view.
  - What it found that the dev hooks couldn't: right mouse is also NativeUI's "back" (GTA's cellphone/cursor cancel controls), so turning a gun left the gun shop; `pd_robbery`'s aim fallback and near-shot test never matched (see the next point).
- **A real pad:** `python tools/fivem/pad.py down up rstick:1,0:3000 lt:2000 lb a:800` plugs in a virtual Xbox 360 pad (the "Nefarius Virtual Gamepad Emulation Bus" driver, ViGEmBus; not the Oculus copy also on this PC), runs the steps and unplugs it (`wait:ms`, sticks `lstick`/`rstick:x,y:ms` from -1 to 1 with up = +y, triggers `lt`/`rt:ms`, buttons `a b x y lb rb back start ls rs`, the d-pad `up down left right`). It needs the `vgamepad` library from the repo's virtual environment: `python -m venv .venv` once (gitignored), then `source .venv/Scripts/activate` and `python -m pip install vgamepad`. What the game does with it, measured:
  - GTA only switches to the pad (`IsUsingKeyboard(2)` false, the button hints redrawn) on a button or a stick, not on a trigger alone: start a sequence with `down up` (harmless in every menu) before a trigger.
  - The pad's Back button leaves a shop menu (it is frontend cancel): don't use it to wake the pad.
  - Read what moved with natives while a step is held: run `pad.py` in the background, then `devexec` the camera (`GetFinalRenderedCamRot` / `Coord` / `Fov`) or `snippets/near_cam_rotations.lua` (prefix `RADIUS=12.0`; objects near the camera, for a gun turned in the gun shop).
  - The left stick at 0.35 or 0.5 only turns the ped on the spot; 0.7 walks (1.5-1.9 m/s), 1.0 runs.
  - **Moving the player for a test: `tools/fivem/walk.py`** (from `.venv`). It steers the pad's left stick to checkpoints, reading the position back ten times a second, and runs pad steps at each one: `walk.py run ROUTE --record` (routes in `tools/playtest/routes/`, laid out with `walk.py here ROUTE NAME` where the player stands), `walk.py to X,Y[,R] --pace walk|run|sprint`. In a car it steers and uses RT/LT. With two players, `--target ID` reads the position of the player whose game has the pad (it reads the lowest id otherwise). It stops and exits 1 if the player is stuck or out of time, and prints a timeline of seconds into the recording to pull frames at. Teleport only to the start; walk and drive the rest (Joe, 2026-11-28).
  - Our script cameras must read the right stick as their `GET_CONTROL_VALUE_OF_ANALOGUE_STICKS_UNBOUND` does: `INPUT_SCRIPT_RIGHT_AXIS_X/Y` (220/221), with the disabled value when the control is disabled. The LSC, tattoo and barber cameras read 195/196 (the left-stick frontend axes) until 2026-11-16, and the barber's read only enabled controls.
- **Test the transitions, not only where they end** (Joe's ask, 2026-11-17: the browser flashed off on every page change and the selfie camera visibly caught up after the shutter opened; both passed tests that only checked the end state). Whenever something changes screen or mode (a page or menu change, an app opening, a camera or mode switch, a fade, a cutscene cut, a model or prop swap), check the frames in between:
  - **Nothing drawn per frame may miss a frame.** A script that draws every frame (a scaleform, a marker, a camera) and then waits inside a helper (a scaleform return value, a text block, a model load, a callback) skips drawing for those frames: a flash. Keep drawing while waiting (pd_phone's `P.ask(movie, method, frame)`), or do the wait in another thread. pd_phone counts the frames its browser, phone screen and camera missed: `devState().gaps` (should stay 0 through a whole test).
  - **Nothing should move in view after the cover lifts.** A shutter, fade or cut must stay until the camera, ped and props are where they end up (their timings are usually in the source: the selfie switch's 166 + 1200 ms). Log `GetFinalRenderedCamCoord` / `Rot` every frame across the switch (`snippets/camlog.lua`) and check it stops changing before the cover opens.
  - Look at the frames across the switch: record it with `record.py` and pull frames at the log's moments (or take two or three screenshots, which lag: time them from the log, not by eye).
- After a reconnect the player's server id goes up (1, 2, 3...): server-side snippets should take `GetPlayers()[1]`, not `GetPlayer(1)`.
- The bridge waits 30 s for a client snippet. A longer one starts a thread, leaves its result in a global and is read by a second call (`snippets/barber_buy_refusals.lua`).
- The bridge has no ox_lib. `snippets/oxcb.lua` calls any ox_lib server callback the way `lib.callback.await` sends it (set `OXCB_EVENT='pd_carmod:repair' OXCB_ARGS={ 5000, 5000 }` in one call, run the file in the next): refusal tests for callbacks with no dev hook. Other snippets from the 2026-11-18 review: `storage_sale_limit.lua` (server: throwaway stored cars, the LSC sale clock), `garage_forged_parts.lua` (a street car by property 1's garage with parts fitted on the client only), `carjack_setup.lua` (a stopped car with an NPC driver at the player's hand, F with a pistol, `AT=vec4(...)` elsewhere; `carjack_traffic.lua` puts the player at a real stopped traffic car, `carjack_log.lua` logs the jack).
- **Not every Rockstar call is a native.** Many of their all-caps names are their own script procs (`SUPPRESS_CONTEXT_BUTTON_ACTIONS_THIS_FRAME` only sets a flag of theirs): `where.py NAME` says PROC or NATIVE. Lint doesn't know native names, so a wrong one only fails live (a nil call that killed Kill Yourself's thread with control off, 2026-12-05): check new ones with `devexec 'return type(NameHere)'` before the first run.
- Game natives answer `1`, not `true`, in this runtime (and `false` for false): test them for truth, never `== true`.
- **A Lua integer passed to a native's float parameter arrives as ~0** (its bits are read as a float). Numbers read from our TSVs come out as integers when they are whole (`45`, `3`, `50`): pass them as `x + 0.0`. `IsPedFacingPed(ped, clerk, R.aimAngle)` was facing within 0°, the 3 m radius of `IsBulletInArea` was 0, and the LSC outro camera's field of view (50) was 1°.
- To keep a test player alive use `SetEntityProofs` (`tools/robbery/drive.py safe`). `SetEntityInvincible` didn't hold while vMenu ran (it switched it off every frame); not re-checked since vMenu was removed. A wanted player standing still gets shot by the police who turn up.
- `powershell -ExecutionPolicy Bypass -File tools/fivem/gamewindow.ps1 [-Width 1920 -Height 1080]` reports the game window's size, or sets its client area (also beyond the desktop's size). The clothing measurements need a 1920x1080 frame: run it after every client launch.
- **Database:** MariaDB 13 (`C:\Program Files\MariaDB 13.0\bin\mariadb.exe`, `mariadb-dump.exe`). The connection string is in `server.cfg` (`mysql_connection_string`). The DB is `Qbox_F38BD9`. `python tools/fivem/db.py "SELECT ..."` runs a statement and `python tools/fivem/dbdump.py <name>` writes a dump to `backups/db/` (both read the connection from `server.cfg` and print nothing of it).

### Resetting player data (to test the new-player creator)
1. Dump the DB to `backups/db/` first.
2. Clear the player tables: `TRUNCATE` `players`, `playerskins`, `users`, `player_*`, `pd_clothing_owned`, `pd_guns_owned`, `pd_guns_ammo`, `pd_tattoo_owned`, `pd_clothing_outfits` and `ox_inventory` (use `SET FOREIGN_KEY_CHECKS=0` around it). `pd_property_owned` and `pd_property_vehicles` cascade on `players`.

## Rockstar's scripts

Most features follow GTA's own behaviour from Rockstar's script source (`stuff-for-claude/GTAV Source/script/dev_ng`; gitignored; Joe allowed using it as the source of rules). None of it is copied: `tools/clothing/rscript.py` is a small interpreter for their script language, each feature's `tools/<x>/rockstar.py` (and friends) binds the natives their functions call to our game dumps and asks those functions questions, and the answers are committed as our own data files, so a plain rebuild needs neither the source nor a client. The interpreter is shared by every tool: its gotchas are in `tools/clothing/CLAUDE.md` ("Interpreter gotchas"), and each feature's doc lists what was added to it for that feature. After changing `rscript.py`, check the other tools' answers come out the same (`rockstar.py gloves m`, `hats f`, `toplegs m` in `tools/clothing`, then `git status`).

**Copy them faithfully (Joe, 2026-12-04):** port everything a Rockstar function or scene does, not just its main part. Follow every helper it calls to the end, and list each native it runs: objects made, hidden or frozen, door states, sounds, particle effects, weapons and props given, cameras and timings. Port each one. Anything that looks too big gets Joe's OK before it is left out, and goes in `ROADMAP.md`, not only the feature's plan. Tests also cover what the player hears and what happens while standing still. Missed that day: the drive-in's scene 3, the 10-car garage's closed lift doors (`SERVER_CREATE_DOORS`), the apartment door's squeak, the pistol in Kill Yourself.

**Finding something in their source:** `python tools/clothing/where.py NAME [NAME...]` prints where a function, procedure, native (with its hash), struct, enum, constant or enum member is defined (file, first and last line, the first line; names case-blind, commented-out code left out), and `--body` prints just that definition (`--max` lines, 300 by default). `--like REGEX [--in PATH] [--kind FUNC,PROC]` lists definitions by name. Use it instead of grepping the whole tree, which also returns every call site, and read only the lines it names. Variables (globals, struct fields) aren't indexed: grep for those. The first run indexes the source into `tools/clothing/.where.sqlite` (gitignored, about 5 s; rebuilt by itself if the source changes).

## Stock resources

Only the core stock resources run (since 2026-11-18): `oxmysql`, `ox_lib`, `cfxlua-require`, `ox_inventory`, `qbx_core`, `qbx_vehicles`, `illenium-appearance`, `Renewed-Weathersync`, `bob74_ipl`, `screencapture`, `pma-voice`, and FiveM's `mapmanager` / `chat` / `spawnmanager` / `baseevents`. Everything else is ours (`[custom]`) or GTA's own (HUD, minimap, dispatch, the 5-star cap, traffic and peds). Every edit to a stock file is marked with a `pd_core:` comment, with the original in `backups/pre-pd-changes/`. What was changed and why, every removed resource, and how to bring vMenu back are in `STOCK.md`: read it before touching a stock resource or config.

## Conventions

- **Everything must work in multiplayer.** The gameplay *feels* single-player (one character, solo sandbox), but there can be several players on the server at once, and every change must behave correctly with them:
  - **Entity ownership:** natives that change an entity (`SetPedCombatAttributes`, tasks, health, vehicle mods…) only stick on the client that has network control of it, and control migrates between players. Run such logic on **every** client, for the entities that client owns (`NetworkHasControlOfEntity`), and keep re-applying it so the new owner applies it after a migration.
  - **Local vs shared:** HUD, audio, camera, fades and the local player's own ped are per-player and fine to do client-side. Anything other players should see, or that touches shared world state (other peds, vehicles, doors, weather), needs syncing (server events, state bags, or the ownership rule above).
  - **Per-player state:** never use one global for "the player". Key server state by source/citizenid. Events like death, respawn and wanted level must only affect the player they belong to.
  - **Server authority:** anything that grants items or money, or writes to the DB, goes through the server, and the server must validate it.
  - If something can only be done single-player, say so and note it under "Known issues" at the end of the feature's doc.
- Put gameplay changes in `pd_core` where possible. Only edit Qbox files when there's no other way, and then:
  1. Back up the original to `backups/pre-pd-changes/` first.
  2. Add a `pd_core:` comment explaining the edit.
  3. Prefer config files over code.
- Before removing a stock resource, check what calls it (`grep` for its name, its exports and events in `[custom]` and the stock resources left). Move it to `deprecated/resources/` (never delete), replace what it did for us first, and record it under "Removed stock resources" in `STOCK.md`.
- Our shops set `invBusy` replicated (`LocalPlayer.state:set('invBusy', v, true)`), so the shops' servers can refuse a customer who is busy elsewhere. A client state-bag assignment (`LocalPlayer.state.x = v`) stays on the client: the server never sees it.
- Weapons are plain GTA ped weapons on the wheel. Weapons in the ox_inventory aren't usable while the wheel override is on. Guns are bought at pd_guns' Ammu-Nations, which give ped weapons and save them per character.
- Shell tip for this machine: Bash heredocs containing apostrophes sometimes fail to parse. Write scripts with the Write tool and run them (`python -I script.py`). `[bracket]` paths need `-LiteralPath` in PowerShell.
- Line endings are LF (only `backups/vmenu/resource/config/locations.json` is CRLF). Python's `Path.write_text` on Windows writes CRLF and turns a small patch into a whole-file diff: change files with the Edit tool, or read and write bytes.

## Known issues and things tried

Each feature's own known issues (not verified live, by design) are at the end of its doc. These are the ones that belong to no feature:

- **Game client crashes seen on build 3889:** `ERR_GEN_MAP` from the clothing tools' bulk garment checks in the game's first minutes (see `wearable.py`; the shops are far below it), and once `poppedRuntime == runtime` (the event-in-event crash of the barber notes) as a property sweep started; the same sweep ran clean after a relaunch.
- **Not persisted:** ped weapons not bought at an Ammu-Nation (pickups, the test menu's guns) don't survive a disconnect. An owned car's damage persists (health, glass, doors, tyres, dents, headlights, bullet holes: `pd_property`, 2026-12-03) with its scrapes made again by a hidden car's sweep; glass cracked in a crash comes back broken, and the torn paint of an impact and a hanging or missing bumper aren't kept (only a real collision makes them).
- **Cop-car shotgun reward:** ox_inventory still blocks it with `DisablePlayerVehicleRewards` every frame inside its own code.
- **First-person FOV (all scrapped):**
  - There's no `SetGameplayCamFov` native.
  - A fake scripted first-person camera was tried and removed: the gameplay cam position goes stale while a script cam renders, and you could see inside your own head.
  - The `dsound.dll` FOV mods (`gta5fov`, the old `FOV` resource) patch GTA5.exe code. They can't run as server resources, their signatures are for build 1290 (the server enforces 3889), and they're anti-cheat risks.
  - `fpv-enforcer` and `fzt_fov` don't change on-foot FOV.
  - The only option is each player's own slider or `profile_fpsFieldOfView` in F8.
