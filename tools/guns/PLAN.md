# GTA-style Ammu-Nation (`pd_guns`)

## Context

Ammu-Nation today is an ox_inventory shop: a web panel at 9 counters selling a knife, a bat, a pistol and 9mm ammo as inventory items, which can't even be used while the weapon wheel is on. The goal is the shop GTA itself has: the guns hang on the wall, you move from gun to gun, the highlighted one floats out and can be turned, a classic menu shows its name, price and stat bars, you buy attachments, tints and ammo, and the clerk greets you and comments.

Rockstar's own shop script is in `stuff-for-claude/GTAV Source/script/dev_ng/singleplayer` (`scripts/shops/gunclub_shop.sc`, `include/private/shops/gunclub_shop_private.sch`, about 41,000 lines). It holds, as plain tables, everything needed: every gun's wall position and rotation in both shop interiors, how far it moves out when selected, which gun is left/right/up/down of which, the camera per wall section, prices, attachments, tints, the clerk's position, animations and speech lines. As with the clothes, none of it is copied: our interpreter runs their functions and the answers become our data files.

Decisions made:

| Topic | Decision |
|---|---|
| Weapons | Stay plain GTA weapons on the wheel (no inventory items) |
| Ownership | What you buy is saved per character and comes back on joining and after dying |
| Prices | Story-mode prices. Guns that only have an Online price take it scaled by the usual story/Online ratio |
| Licence | None |
| Stock | GTA Online's wall (it is the fuller one: story mode's guns plus the DLC wall and cabinets) |

## What the player gets

- 11 Ammu-Nations with blips (today 9): the two big ones with a range (Pillbox Hill, Cypress Flats) and the nine small ones.
- Walk up to the gun wall: "Press E to browse weapons". A second spot at the armour rack: "…browse body armour". Same places and prompts as GTA.
- Browsing: the camera sits where GTA's does. Arrow keys / d-pad move from gun to gun along the wall and cabinets. The highlighted gun glides out from its hook, bobs slightly, and can be turned (right stick, or hold right mouse and move). A zoom key brings the camera close.
- Menu with the Ammu-Nation banner: section name, the weapon's name, price or "Owned", its description, and bars for damage, fire rate, accuracy and range.
- Enter buys (cash first, then bank). On a gun you own, Enter opens its list: ammo, each attachment (magazines, scope, suppressor, grip, flashlight, finishes) and tints. Scrolling the list shows each part on the gun on the wall before you buy it. Owned parts can be put on and taken off for free.
- Grenades and other throwables are bought one at a time; body armour is put on when bought; the parachute and jerry can are sold too.
- The clerk stands behind the counter, idles, greets you when you walk in, comments on what you look at, reacts to a purchase and says goodbye. With a wanted level he refuses to serve you.
- Guns you buy show on the weapon wheel straight away, with your attachments and tint, and are there again after a reconnect or a death.

## How it is built

One new resource, `txData/Qbox_F38BD9.base/resources/[custom]/pd_guns/`, laid out like `pd_clothing`: Lua owns the world and the server, C# owns the menu, the camera and the guns on the wall.

| File | Job |
|---|---|
| `fxmanifest.lua` | deps `ox_lib`, `oxmysql`, `qbx_core`; `files { 'NativeUI.dll', 'data/*.tsv' }` |
| `data/shops.tsv`, `wall.tsv`, `weapons.tsv`, `components.tsv`, `tints.tsv` | Generated (below). One version string across them; the server refuses a client on another version |
| `shared/data.lua` | Reads the TSVs for client and server |
| `server/main.lua` | Tables, sessions, `pd_guns:enter`, `pd_guns:buy`, `pd_guns:equip`, `pd_guns:loadout`, ammo sync. Pattern of `pd_clothing/server/main.lua` |
| `client/shops.lua` | Blips (sprite 110), the two browse spots per shop (Rockstar's angled areas), help prompt, E |
| `client/session.lua` | Enter/leave: checks, freeze + invincible + `invBusy`, hide own ped and nearby peds locally, HUD off, clean end on death, logout, resource stop. Pattern of `pd_clothing/client/session.lua` |
| `client/bridge.lua` | Lua ↔ C# events; purchases go through server callbacks here, never from C# |
| `client/loadout.lua` | Gives owned weapons, attachments, tints and ammo on loading in and after a respawn; reports ammo counts |
| `client/clerk.lua` | The clerk: ped, idle and reaction animations, speech, head tracking |
| `dev/` | Console-only data dump job, inert unless `set pd_devbridge true` (transport copied from `pd_clothing/dev`) |
| `GunShop.net.dll` + `NativeUI.dll` | Built from new `src/GunShop/`: `Catalog.cs` (reads the TSVs), `Wall.cs` (wall objects), `ShopCamera.cs`, `ShopMenu.cs` (menu, stat bars, input, dev driver). Project file modelled on `src/ClothingShop/ClothingShop.csproj` |

How the pieces follow Rockstar's script:

- **Wall (`Wall.cs`)**: when browsing starts, hide the map's own wall props (`CreateModelHide`, their list: `v_ilev_gc_weapons`, `v_ilev_gc_handguns`, wall hooks, grenade cabinet…) and create one display object per slot with `CreateWeaponObject` (props for armour, parachute, knife and a few others, as they do). All local to the browsing player; put back on leaving. The selected gun moves to its "selected" offset by their easing (25% of the remaining distance per frame, 35% on the way back, made frame-rate independent), bobs 3 mm, and follows the stick/mouse within their limits (±64° pitch, ±35° yaw).
- **Camera**: one scripted camera eased toward the section's position, rotation and field of view from their table, with their per-weapon nudge; the zoom key switches to their close-up framing.
- **Moving between guns**: their neighbour table (which slot is left/right/up/down of which), precomputed.
- **Menu**: NativeUI with the `shopui_title_gunclub` banner. On the wall it is one row that changes with the selected gun; the attachment and tint lists are normal lists. Names and descriptions are the game's own text labels, read at run time (so they follow the player's game language). Stat bars are drawn by us from `GetWeaponHudStats` (NativeUI's panels are unreliable, see CLAUDE.md).
- **Clerk**: a local, invincible ped per client (`s_m_y_ammucity_01`, `s_m_m_ammucountry` in the countryside) at their position, playing their idle sequence from `random@shop_gunstore` and their speech contexts (`SHOP_GREET`, `SHOP_BROWSE_GUN/MELEE/THROWN/BIG/ARMOUR`, `SHOP_SELL`, `SHOP_GOODBYE`, `SHOP_NO_COPS`, `SHOP_NO_WEAPON`).

## Data pipeline (`tools/guns/`)

1. `python tools/fivem/rcon.py "pd_guns_dev dump"` (needs a client): what only the game knows. The DLC weapon list with costs, clip sizes and attachments (`GetNumDlcWeapons`, `GetDlcWeaponData`, …), and per weapon: model, group, ammo type, max ammo, tint count, HUD stats, whether the game accepts it and each attachment, and whether each text label exists. `collect.py` stores it in `tools/guns/raw/` (committed).
2. `tools/guns/rockstar.py` (no client; needs the source folder) runs their functions through `tools/clothing/rscript.py` and writes our own JSON files (committed):
   - shops: the 11 locations, interior type, clerk position, browse areas (`GET_GUNCLUB_SHOP_DATA`, `GET_GUNCLUB_SHOP_LOCATE_DATA`, with their `ALIGN_SHOP_COORD` moving the base layout to each shop);
   - wall: every group/slot per shop (`INITIALISE_GUNSHOP_DLC_WEAPONS`, `GET_GUNCLUB_WEAPON_DATA_FOR_GROUP_SLOT`), neighbours (`GET_GUNSHOP_WEAPON_IN_THIS_DIRECTION`), cameras (`GET_GUNCLUB_SHOP_BROWSE_CAM_DATA_WITH_WEAPON_HINT`), section names;
   - catalogue: prices and ammo (`GET_GUNSHOP_WEAPON_COST`, run in story mode and in Online mode), attachments and their prices (`GET_GUNCLUB_WEAPON_COMP_DATA`, `GET_GUNSHOP_WEAPON_COMPONENT_COST`), tints (`GET_GUNCLUB_WEAPON_TINT_DATA`), text labels.
   - The interpreter needs three additions for this: vector literals and vector maths, `HASH_ENUM` / `HASH("…")` enum values (weapon types are hashes), and the Online tunables' default values read from `MP_globals_Tunables.sch`. Natives are bound to the dump, as `tools/clothing/rockstar.py` does.
3. `tools/guns/build.py` merges both with `tools/guns/rules.py` (weapons to leave out, the story/Online price ratio, price overrides) into `pd_guns/data/*.tsv` and `tools/guns/report.md`: every wall slot per interior, what is sold at what price, and what was left out and why.

Their source stops in 2022 and the game is build 3258, so a few newer guns reach the DLC wall through the game's own list without their script knowing them. The report lists those; `rules.py` blocks the ones that make no sense in a shop.

## Server rules and saving

- `pd_guns:enter`: character loaded, on foot, alive, not wanted, not cuffed, within range of that shop's browse spot. No limit on how many players browse at once (everything on the wall is local).
- `pd_guns:buy(kind, key, expectedPrice, version)`: in a session, item in the catalogue, price matches, not already owned (or ammo/armour not already full), cash then bank checked explicitly, insert, refund if the insert fails, cooldown. Same shape as the clothing purchase. Armour is set by the server.
- `pd_guns:equip`: put an owned attachment or tint on or off, free, ownership checked.
- Tables, created on start with a foreign key to `players` (cascade on character delete), falling back to no key like `pd_clothing_owned`:
  - `pd_guns_owned (citizenid, weapon, item, equipped)`: `item` empty for the gun itself, else an attachment name or `tint:<n>`.
  - `pd_guns_ammo (citizenid, ammo_type, amount)`.
- Loading in and respawning: the client asks for its loadout and gives itself what is missing; nothing the ped already carries is removed (pickups and vMenu guns stay for the session, as now). A small event `pd_core:client:respawned` is added at the end of pd_core's respawn so the loadout is re-applied then.
- Ammo: the client reports its counts for owned ammo types (once a minute when changed, and on leaving a shop); the server keeps them, clamped to the game's maximum. This trusts the client for a number vMenu hands out free anyway; noted under Known issues.
- Multiplayer: sessions keyed by player, ownership by citizenid, weapons on the ped are synced by the game, wall/camera/clerk are local per client.

## Edits to existing files

- `ox_inventory/data/shops.lua`: the `Ammunation` shop removed (backup in `backups/pre-pd-changes/`, `pd_core:` comment). Police Armoury and the rest untouched.
- `pd_core/client/death.lua`: fire `pd_core:client:respawned`. `pd_core/shared/testfeatures.lua`: the Ammu-Nation entry's setup and steps.
- `server.cfg` needs nothing (`ensure [custom]` already starts it).
- `CLAUDE.md`: a `pd_guns` section, the layout table, the stock-file edit, Known issues. The plan is kept as `tools/guns/PLAN.md` with a Status section, like the clothing one.

## Order of work (one run, back to back)

I start the server and the game client myself and leave the client connected throughout.

| Step | What | Done when |
|---|---|---|
| M0 Probe | In-game checks of what the plan assumes: `GUN_MNU` text block and `WT_`/`WTD_`/`WCT_` labels resolve; DLC weapon natives and struct layout; a weapon object takes attachments and tints; model hides remove the wall props in both interior types; clerk model, animation and speech work on a local ped; HUD stats native; banner texture | Findings written into `tools/guns/PLAN.md`; any failed assumption has its fallback chosen |
| M1 Data | Interpreter additions, dump job, `rockstar.py`, `build.py`, `rules.py` | `report.md` lists every slot of both interiors with weapon, price, attachments; clothing's `rockstar.py` still gives the same answers (interpreter not broken) |
| M2 Shell | Resource, blips, browse spots and prompt, enter/leave session, server sessions; old ox shop removed | Enter and leave at one shop of each type through a dev hook; death and logout end the session cleanly |
| M3 Wall and menu | `src/GunShop`, wall objects, camera, moving between guns, turning, zoom, one-row menu with stat bars; `tools/guns/menu.py` dev driver and `deploy_menu.sh` | Screenshots of several guns selected in both interior types look like GTA's shop |
| M4 Buying and saving | Tables, buy/equip, attachment and tint lists with preview, ammo, throwables, armour, loadout on join and respawn, ammo sync | Buy a gun with a scope and a tint; kill and relaunch the client; the gun, scope, tint and ammo are back. Same after a death |
| M5 Clerk | Ped, idles, greeting, browse lines, purchase and goodbye reactions, head tracking, wanted refusal | Seen and heard at a city and a countryside shop |
| M6 Sweep | All 11 shops photographed with the wall open; refusal snippets (wrong price, not in a session, too far, twice, broke); resource restart while browsing | Every shop's guns sit on their hooks; every refusal refuses |
| M7 Docs | CLAUDE.md, PLAN.md status, test menu entry; lint clean | Committed only when you say so |

## Left out on purpose

- Mk II weapons and upgrades (in GTA they are a bunker/MOC workshop, not Ammu-Nation), the shooting range, parachute bags and smoke trails.
- Rank and story unlocks, discounts and sales: everything on the wall can be bought from the start.
- A clerk who can be robbed or killed or who shoots back (that needs a server-synced ped; the local one is invincible and ignores threats, apart from his speech lines).
- Picking guns with the mouse cursor (keys and pad only).
- Saving weapons that weren't bought here.

## Risks and fallbacks

- **A script function won't run in the interpreter.** Only table-like functions are needed, the kind it already runs for clothes. If one resists, its table is entered by hand in `rules.py` and marked as such in the report.
- **Wall props don't hide, or guns sit off their hooks in some shop** (their hide radius is 1 mm and positions are rotated from a base shop). Widen the hide radius; if a shop is off, measure that interior's origin and yaw in-game (`snippets/clothing_interiors.lua` does this) and align from that.
- **A text label doesn't resolve.** The build keeps an English name taken at dump time for every label and the menu falls back to it.
- **Clerk speech doesn't play on a local ped.** Use the voice-name variant of the speech native; failing that the clerk is silent and it is listed under Known issues.
- **Something strips weapons on load** (ox_inventory, qbx). The loadout is applied after pd_core's spawn and checked again a few seconds later.

## Verification

- `python tools/fivem/lint.py` after every Lua edit; `sh tools/guns/deploy_menu.sh` builds and restarts.
- `python tools/guns/menu.py enter <shop> + right 2 + select + state --shot` drives the shop without a keyboard (GTA ignores synthetic keys); screenshots are read back.
- `python tools/fivem/devexec.py` checks state: weapons, attachments, tint and ammo on the ped; server snippets (`tools/fivem/snippets/guns_buy_refusals.lua`, `guns_buy_money.lua`) call the callbacks with bad arguments.
- Database: `SELECT` on `pd_guns_owned` / `pd_guns_ammo` after purchases; a DB dump to `backups/db/` before the first table is created.
- Can't be verified with one client: two players browsing the same wall at once, and what others see of a browsing player. Listed under Known issues.

Run this at **high** effort.

## Status

Built: M0 to M7, in one run. What turned out differently from the plan:

- **The dump is driven from the terminal** (`tools/guns/dump.py`, through the dev bridge) instead of a console job inside the resource: the data is small enough.
- **The wall also needs two props of Rockstar's**: in GTA Online the map's wall guns and hooks are hidden and a backboard and a grenade cabinet are put in their place. Their `SET_GUNSHOP_WEAPON_VISIBILITY` is run with recording natives, so the list of what to hide and what to add per shop is theirs too.
- **The stun gun is not sold**: their Online layout drops it (the machine pistol hangs on its hook).
- **Two Christmas items are kept off the DLC wall** (`LEFT_OUT` in `gunrules.py`), so its 20 hooks go to guns: without that the battle rifle and stun rod fell off the end.
- **Ammo costs the same per round for every gun of an ammo type** (the cheapest story-mode gun's rate). In story mode it differs by gun, which would only mean buying it through the cheapest one.
- **Parachutes are not saved** (they are used up when opened), and body armour is put on when bought and not saved either.
- **The gun light rig** of their script is only used in one shop and was left out.
- **Prices of the seven weapons newer than the 2022 script source**, the pipe bomb and the Assault SMG are our own (`PRICE_OVERRIDES`).

Checked in-game (one client): all 11 shops photographed with the wall open (`shopcheck.py`); buying a gun, ammo, attachments, a gilded finish preview, a tint, grenades, armour, the parachute, the jerry can and a knuckle-duster variant; switching parts on and off; the saved state after a full server restart and reconnect, and after a death; ammo counts reported and saved; 19 purchases the server must refuse, buying with no money, and the same gun twice in one frame (charged once); dying while browsing and restarting the resource while browsing (the player is released and the shop's own wall comes back); the clerk's animations and speech lines.

Left out on purpose: see "Left out on purpose" above. Not verified: see "Known issues" in `CLAUDE.md`.
