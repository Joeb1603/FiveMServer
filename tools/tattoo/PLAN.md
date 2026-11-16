# GTA Online tattoo parlours (`pd_tattoo`) and robbable tattoo artists

## Context

Tattoos today come from illenium-appearance: six "tattoo" stores with a web panel, a hand-kept list of 743 tattoos (older than build 3258), a flat $100 per tattoo that the client sends itself, and an opacity slider. Nothing like GTA's parlour. Joe wants GTA Online's tattoo parlour, and the artist robbable like the other shop clerks.

Rockstar's shop script is in `stuff-for-claude/GTAV Source/script/dev_ng` (`singleplayer/scripts/shops/tattoo_shop.sc` 6,643 lines, `include/private/shops/tattoo_shop_private.sch` 3,043, `include/private/tattoo_private.sch` 2,883, `include/globals/tattoo_globals.sch`). As for clothes, guns and LSC, our interpreter (`tools/clothing/rscript.py`) runs their functions and the answers become our data; nothing is copied. What their code says, already read:

- **Shops:** six parlours (`TATTOO_PARLOUR_01_HW` .. `06_GOH`) in two interiors (`v_tattoo`, `v_tattoo2`), turned to each shop by `ALIGN_SHOP_COORD`. The seventh (`07_CCT`, inside the LS Car Meet) is left out: that interior isn't reachable here.
- **Entry:** their angled locate box; help `TAT_TRY_TAT` ("Press ~INPUT_CONTEXT~ to browse tattoos."); E starts browsing. The intro cutscene (artist finishing a customer) only runs in story mode (`AND NOT g_bInMultiplayer`), so Online has none.
- **Browsing in Online:** a local, non-networked clone of the player (`CLONE_PED`) stands at their browse spot, stripped to underwear (`PREPARE_PLAYER_FOR_TATTOO`: top/arms/under-layer 15, legs 14 (m) / 15 (f), shoes 5, no gloves, decal, mask, props). Tattoos are previewed on the clone only; the real player is hidden locally and stays clothed for everyone else (`SETUP_PLAYER_FOR_MP_SHOP_CUTSCENE(FALSE, TRUE)`). Their orbit camera (`UPDATE_TATTOO_BROWSE_CAM`: one camera, offset `<<-0.1, 1.3129, 0.5072>>` looking at the ped + 0.25 m, both 0.8058 lower for legs, FOV 52; it turns itself to the tattoo's facing (front 0, back 190, left 310, right 70, plus their per-label overrides) on a cosine ease of 0.05 a frame; the right stick turns it 0.05 × stick a frame, the mouse × 400; zoom blends FOV to 34 torso / 36 arms / 38 legs / 30 head, head zoom 0.07 higher). Arm poses for wrist, upper-bicep and inner-forearm tattoos (`UPDATE_TATTOO_BROWSE_ANIM`, `MISSTATTOO_PARLOUR@SHOP_IG_4BPLAYER`, `LEFT/RIGHT_ARM_INTRO/BASE/OUTRO`).
- **No tattooing animation or seat:** a purchase applies at once with a sound and a line; banner textures `ShopUI_Title_Tattoos` (HW), `…2` (SS, PB), `…3` (VC), `…4` (ELS), `…5` (GOH).
- **Menu (`BUILD_TATTOO_SHOP_MENU`):** zones Torso Back / Back Full / Chest / Stomach, Head, Left Arm, Right Arm, Left Leg, Right Leg (shown only if they hold anything; star while it has unviewed tattoos). Items newest first (`GET_FIRST_AVAILABLE_SORTED_ITEM`: DLC list from the end, then base tattoos). Hair overlays and torso decals are never sold; crew emblems are blocked.
- **Buying (`PURCHASE_TATTOO_ITEM` and the browse loop):** Enter on a tattoo you don't wear buys it; one you bought before and took off costs their re-application fee (`iPURCHASED_TATTOO_APPLICATION_FEE`, 100); Enter on a tattoo you wear takes it off for free. A purchase takes off every worn tattoo whose position overlaps (`REMOVE_TATTOOS_IN_SAME_UPGRADE_GROUP` / `ADD_TATTOOS_NO_OVERLAP` with `GET_TATTOO_GROUP_FROM_LABEL` + `DO_TATTOO_GROUPS_OVERLAP`); a preview hides them the same way. Sounds `Tattooing_Oneshot` / `_Remove` (`TATTOOIST_SOUNDS`), `PURCHASE` / `ERROR` (`HUD_FRONTEND_TATTOO_SHOP_SOUNDSET`, bank `HUD_TATTOO_SHOP`).
- **Artist:** `U_M_Y_Tattoo_01` (voice `U_M_Y_TATTOO_01_WHITE_MINI_01`, outfit per shop), their spot per interior. No idle animations in their shop (the `random@shop_tattoo` loader is never called): he head-tracks and turns to face the customer. Ambient speech: `SHOP_GREET` (within 5 m, facing within 45°; `SHOP_NO_COPS` when wanted), `SHOP_BANTER` / `SHOP_BROWSE_TATTOO_MENU` 50/50 on starting to browse, `SHOP_SELL` / `SHOP_TATTOO_APPLIED` 50/50 on a purchase, `SHOP_GOODBYE` on leaving.
- **Robbery:** none in their scripts (`AM_HOLD_UP` covers only 24/7, liquor and gas), so the hold-up rules are ours.
- **Catalogue:** base Online tattoos are a table in `GET_TATTOO_DATA` (collection, preset, Online price × tunable, facing, upgrade group); DLC tattoos come from the game (`GET_NUM_TATTOO_SHOP_DLC_ITEMS` / `GET_TATTOO_SHOP_DLC_ITEM_DATA`, faction 3 male / 4 female), zones from `GET_PED_DECORATION_ZONE_FROM_HASHES`, the price shown from `GET_TATTOO_DISPLAY_PRICE`.

Decisions made:

| Topic | Decision |
|---|---|
| Prices | Online price × 0.248 (the gun shop's story/Online ratio), rounded the gun shop's way; the re-application fee too ($100 → $25) |
| Unlocks | Everything unlocked (no rank, award or heist locks), as at the other shops. Crew emblems left out (no crews) |
| Robbery | The artist is like a 24/7 clerk: Rockstar's 24/7 hidden-gun roll (plus the streak bonus), their weapon table, a store's cash, normal stars. No safe (qbx has none in a parlour) |
| Storage | Our own table, not illenium's skin (below) |

## How tattoos are stored and worn

- New table `pd_tattoo_owned (citizenid, tattoo, current)`, FK to `players` with cascade, like `pd_guns_owned`. Bought = a row; worn = `current = 1`. The server is the only writer.
- illenium already has a switch for an outside tattoo shop: `Config.RCoreTattoosCompatibility = true` in `illenium-appearance/shared/config.lua` hides its tattoo stores, blips and zones, drops tattoos from its menus, and fires `rcore_tattoos:applyOwnedTattoos` every time it has cleared and re-applied decorations (appearance loaded, hair changed at the barber, `setPedTattoos`). One config line instead of removing six store blocks. `pd_tattoo` listens to that event and adds the worn tattoos. The live DB has no illenium tattoos (both skins `"tattoos": []`), so nothing to migrate.
- Applied with `AddPedDecorationFromHashes` from the catalogue's hashes. Decorations on the player's own ped reach other players through the game's appearance sync (illenium relies on the same).
- The clone is dressed through illenium too, so it keeps the hair fade: `exports['illenium-appearance']:setPedTattoos(clone, <illenium's own list from getPedAppearance>)` clears it, puts the fade on, fires the event; our handler then adds the preview set to whichever ped it was told to dress (a module variable set just before the call; local `TriggerEvent` runs synchronously).
- Also applied after `pd_core:client:respawned` if a respawn turns out to drop decorations (checked live in M2).

## What the player gets

- Six parlours with blips (their tattoo sprite, 75), the artist behind the counter, a blue floor circle in their locate box (the test menu's circle switch applies), their prompt, E.
- Browsing: fade, the camera on the stripped clone at their browse spot; the real player frozen, invincible, hidden locally, `invBusy`, HUD off. Zones as theirs; scrolling a row shows the tattoo on the clone, the camera turns to its facing, arm tattoos get their arm pose. Row: name, price / tattoo badge when worn / the fee when bought but off; description says what it replaces ("Replaces your Skull and Snake.") Q/E or the right stick turn the camera, zoom key as theirs. Money top right.
- Enter buys (cash, then bank), Enter on a worn tattoo takes it off. The artist says his line, their sound plays. Backspace from the zone list leaves; the real player gets the new tattoos at once.
- Robbery: a hold-up at the artist works as at a 24/7 (plain flow without the till scene, like the clothes and gun shops): aim → he empties the till into a bag → hands up → E takes it; or empty the till by hand; hidden gun by the store roll; search. The parlour doesn't serve meanwhile and reopens as the others do.

## How it is built

### New resource `[custom]/pd_tattoo` (pattern of `pd_guns`)

| File | Job |
|---|---|
| `fxmanifest.lua` | deps `ox_lib`, `oxmysql`, `qbx_core`, `illenium-appearance`; `files { 'NativeUI.dll', 'data/*.tsv' }` |
| `data/shops.tsv`, `tattoos.tsv`, `overlap.tsv`, `labels.tsv` | Generated (pipeline below), one `version` row each; the server refuses a client on another version |
| `shared/data.lua` | Reads the TSVs (copy of `pd_guns/shared/data.lua`'s `rows()` reader) |
| `server/main.lua` | Table creation (FK-or-plain, as `pd_guns/server/main.lua:41`), per-citizen cache, `pd_tattoo:enter` (loaded, in the locate within range, on foot, alive, not wanted → `'cops'`, not cuffed / `invBusy`, `pd_robbery` `canServeAt` the artist, one customer per parlour), `pd_tattoo:buy(key, price, version)` (session, tattoo exists for this ped's sex, price = their price or the fee, `pay` cash-then-bank, record owned + current and clear `current` on overlapping ones from `overlap.tsv`, refund on failure, 150 ms cooldown + busy lock), `pd_tattoo:remove(key)` (worn → off, free), `pd_tattoo:worn` (list on loading in). Exit / drop / unload clean-up. Console `pd_tattoo_owned [id]` |
| `client/text.lua` | Requests their `TAT_MNU` text block into a free slot near a shop / while browsing (as `pd_guns/client/text.lua`) |
| `client/worn.lua` | `Tattoo.apply(ped, keys)`; the `rcore_tattoos:applyOwnedTattoos` handler; asks `pd_tattoo:worn` on `QBCore:Client:OnPlayerLoaded` and resource start; dev export `devWorn` |
| `client/shops.lua` | Blips, angled-area locate, circle, `TAT_TRY_TAT` prompt, E (pattern of `pd_guns/client/shops.lua`, `servingAt` + `shopCircles`) |
| `client/session.lua` | Enter/leave as `pd_guns/client/session.lua` (`setFrozen`, `finish(leave|abort|stop)`, hide own ped and nearby peds locally, death / logout / resource-stop clean-up); makes and strips the clone (their `PREPARE_PLAYER_FOR_TATTOO` components for each sex), dresses it for a preview, plays the arm pose; deletes it at the end. Dev events `devEnter/devLeave`, exports `devState/devShop` |
| `client/bridge.lua` | Lua ↔ C#: `pd_tattoo:cs:open/result/close/dev`, `pd_tattoo:lua:opened/preview/buy/remove/notify/closed` (purchases only through the server callbacks here) |
| `client/artist.lua` | His manner while serving, through `exports.pd_robbery:clerkAt` (as `pd_guns/client/clerk.lua`): their outfit for the shop and voice, greeting, browse remark, applied line, goodbye, `SHOP_NO_COPS`; while someone browses he looks at and turns to face them (their `UPDATE_TATTOO_ARTIST`; tasks only on the client that controls him, speech per player). Its own local invincible artist when `pd_robbery` isn't running |
| `TattooShop.net.dll` + `NativeUI.dll` | From new `src/TattooShop` (csproj copied from `src/GunShop`): `Catalog.cs` (TSVs, owned/worn state as text lines), `ShopCamera.cs` (their browse camera), `ShopMenu.cs` (zones, rows, previews, buy/remove, money, stars, dev driver). `tools/tattoo/deploy_menu.sh` as the gun shop's |

### Data pipeline (`tools/tattoo/`)

1. `dump.py tattoos` (client): for factions 3 and 4 every DLC item (lock, collection, preset, cost, facing, update group, label; struct read from Lua as `string.rep('\0',256)`, offsets 0/8/16/24/32/40/48/56, native `0xFF56381874F82086`), its zone (`GetPedDecorationZoneFromHashes`), whether the content is locked, and the English text of every label; the zones of the base tattoos' collection/preset pairs (from step 2's list). Writes `tools/tattoo/raw/dump.json` (committed). Template: `tools/guns/dump.py` + `tools/clothing/live.py`.
2. `rockstar.py` (no client; needs the source): `GunScript`-style subclass (unknown natives counted), tunables loaded as `tools/guns/rockstar.py:118`, `fCameraPointHeading` added to `script_globals`, run as Online (`g_bInMultiplayer`, `NETWORK_IS_GAME_IN_PROGRESS`). Asks, per shop: `GET_TATTOO_SHOP_DATA`, `GET_TATTOO_SHOP_LOCATE_DATA`, `GET_SHOP_COORDS`, room key, blip; per sex: `BUILD_AVAILABLE_TATTOO_ITEMS` for each zone/subzone (what their menu lists, natives answered from the dump), `GET_TATTOO_DATA` for every base tattoo, `GET_TATTOO_DISPLAY_PRICE` for every listed tattoo, `GET_TATTOO_GROUP_FROM_LABEL` per tattoo and `DO_TATTOO_GROUPS_OVERLAP` per group pair, and which arm pose each arm tattoo gets. Unlock natives answered yes, crew label checks no. `SHOULD_SHOP_SCRIPT_USE_BASKET_SYSTEM` answered no, so prices come from their tunable table (`iDLC_*_TATTOOS_*` defaults) rather than the PC game-server catalogue; the Criminal Enterprise starter-pack tattoos their code makes free (`TAT_BI_000`-`060`) take that table's price; families their switch doesn't name (Tuner and newer) keep the game data's cost. `ALIGN_SHOP_COORD` is called directly for the artist's counter spot, which their data leaves unaligned. Writes `rs_tattoo.json`.
3. `build.py`: writes `pd_tattoo/data/*.tsv` (`tattoo <key> <sex> <menu group> <label> <collection hash> <preset hash> <price> <facing> <group> <arm pose> <order>`; key = `<collection hash>:<preset hash>`, stable across builds) and `tools/tattoo/report.md` (counts per zone and sex, tattoos their price function refuses (-1/0: left out, listed), items newer than their source, and a cross-check that every one of illenium's 743 tattoos is in the catalogue). Our rules in `tattrules.py` (ratio, rounding, fee, left-out list).

### `pd_robbery`: six new posts

- `tools/robbery/rockstar_tattoo.py` (as `rockstar_clothes.py`) or read `pd_tattoo/data/shops.tsv` the way `build.py` reads `pd_guns/data/shops.tsv`: artist model and spot, room, door. Posts 46-51, appended after the gun shops so 1-45 keep their ids.
- `robrules.py`: `TATTOO_LAYOUT` (till and bag in the artist's frame, measured once per interior with `snippets/robbery_clothes_look.lua` / `robbery_clothes_probe.lua`), `KIND_LABELS["tattoo"]`. `attack` column = Rockstar's 24/7 chance from `rs_holdups.json`. Cash factor 1.0 and stars need no code (`R[kind..'Cash'] or 1.0`, `starsFor`).
- `client/clerks.lua:110`: the idle behaviour skips `tattoo` posts too (pd_tattoo gives him his manner). `Rob.hasScene` already sends any other kind down the plain flow; `server/extras.lua` needs no branch (no safe, store roll, their weapon table).
- His voice may lack the robbery lines: check with the existing speech probe; `FALLBACK` in `client/clerks.lua` covers missing ones.

### Edits elsewhere

- `illenium-appearance/shared/config.lua`: `Config.RCoreTattoosCompatibility = true` with a `pd_core:` comment (original already in `backups/pre-pd-changes/`).
- `pd_core/shared/testfeatures.lua`: "Tattoo parlour" and "Hold up a tattoo parlour" entries; vMenu `locations.json` `[Test] Tattoo parlour` teleport (CRLF file).
- `CLAUDE.md`: `pd_tattoo` section, robbery posts 46-51, the illenium edit, known issues. `tools/tattoo/PLAN.md` holds this plan with a Status section.

## Milestones (a commit after each, once its checks pass)

- **M0 Data:** dump, `rockstar.py`, build, report. Interpreter fixes already known: `rscript.read_enums` doesn't evaluate `X = OTHER + 1` (it takes the running counter, so `TATTOO_NAME_ENUM` values 87-128 come out one low, the hair fuzz among them), and `MAX_NUMBER_OF_TATTOO_BITSETS` (4), `MAX_NUMBER_OF_TATTOOS` (127), `MAX_DLC_TATTOOS_IN_SHOP` (1568) are expressions to evaluate or seed. After touching the interpreter, re-check that `rockstar.py gloves m`, `hats f`, `toplegs m`, the gun answers and the robbery answers come out unchanged (`git status`).
- **M1 Browsing:** shops, prompt, session, clone, camera, menu, previews, arm poses, artist manner.
- **M2 Owning:** DB, buy / remove / fee, overlap, illenium switch and the apply hook, loading in, respawn.
- **M3 Robbery:** posts 46-51, layout measured, `shopcheck.py 46..51`, hold-ups in both interiors.
- **M4 Tests and docs:** refusal snippet, test menu, vMenu teleport, `CLAUDE.md`, `PLAN.md` status.

## Verification

- `python tools/fivem/lint.py` after every Lua edit; the C# builds with `deploy_menu.sh`.
- Live (I launch the client; `gamewindow.ps1` 1920x1080): `tools/tattoo/menu.py enter <shop> + open "Left Arm" + down 3 + select + state + leave --shot` through the dev hooks; screenshots of each zone's camera and the arm poses on both sexes; `GetFinalRenderedCam*` logs for the camera.
- Owning: buy → the real ped wears it after leaving, after a reconnect, after the barber (illenium re-applies), after death and respawn; buying an overlapping tattoo takes the old one off; taking one off and putting it back charges the fee; cash then bank.
- `snippets/tattoo_buy_refusals.lua`: outside a session, wrong price, wrong version, the other sex's tattoo, unknown key, twice, broke, from too far, while wanted, while the artist is being robbed.
- Robbery: `tools/robbery/drive.py goto 46 + arm + aim 60000 + until handsup + take + state`, a till-by-hand run, a forced `armed` roll; `pd_tattoo:enter` refused during it and allowed after the reopen; `snippets/robbery_refusals.lua` still passes.
- Clothing untouched: `tools/clothing/menu.py` and `tools/guns/menu.py` still pass a buy; illenium's barber still works and keeps the tattoos.
- Shut the game and the server down at the end.

## Limits known in advance

- One client: what other players see (the tattoos on the real ped, the clothed player standing while browsing, the shared artist moving control mid-robbery) can't be checked; noted in Known issues.
- The right stick and mouse turning of the camera need real input (`input.py` does keys; mouse moves don't reach the camera).
- vMenu ped changes still drop tattoos until the next load (as for its appearance changes today).

## Status

**M0 done (data).** `dump.py items|zones|labels` read the game's list (1,511 male and 1,522 female items, hair overlays and t-shirt prints among them), `rockstar.py pairs|all` ran their shop: 6 parlours, 741 tattoos for men and 744 for women in their nine zone rows, 87 overlap groups, their $100 fee. `build.py` writes the data and `report.md`. 1,420 of illenium's 1,427 old tattoo/body pairs are sold; the others aren't in the game's list or their menu.
- The interpreter's enum reader now evaluates `X = OTHER + 1` and constants made of other constants (`rscript.const_value`, `resolve_consts`). Every other tool's enum values were compared before and after: only tattoo enums changed (the hair fuzz was one off).
- 135 tattoos per body have no price in their code: the hipster tattoos' tunable array has no default (the game data's own cost is taken), and event/reward tattoos newer than the source (the Christmas `TAT_X6`, the `TAT_X7` car tattoos, two casino ones) take the middle Online price of their menu row. Then × 0.248, rounded: $25 to $18,500.
- Different from the plan: their artist spot in the Sandy Shores layout is at standing height, not floor height; the build puts it on the floor.

**M1 and M2 done (browsing and owning).** Checked in game through `tools/tattoo/menu.py`:
- All six parlours (banner, clone at their browse spot, the artist on the floor); in Vinewood and Sandy Shores (the two layouts), male and female: the banner per shop, the zone rows with their stars, the clone in their underwear at their browse spot, the camera turning to the back for a back tattoo and to the side for arm tattoos, the arm held out for a wrist tattoo (Padlock), the zoom.
- Buying ($3,100 from cash), the overlap rule (a sleeve replaced the forearm tattoo, which then showed the $25 fee), taking a worn one off (free), putting one back on ($25), paying from the bank when cash is short, refusing when neither covers it.
- The player's own ped wears what was bought straight away; illenium's re-dressing (appearance, hairstyle) puts it back without duplicates; after a reconnect and after a death both tattoos are back.
- `snippets/tattoo_buy_refusals.lua`: 14 checks, all refused (no session, prices, stale version, unknown key, the other body's tattoo, already worn, full price where the fee is due, removals, too far, wanted).
- Different from the plan: the server sends every worn tattoo and the client puts on those of the ped's body (at loading in the ped isn't a freemode one yet, so asking by body gave nothing).

**M3 done (robbery).** Posts 46-51 in `pd_robbery` (`build.py` reads `pd_tattoo/data/shops.tsv`; `TATTOO_LAYOUT` in `robrules.py` per interior, measured with `snippets/tattoo_counter_objects.lua` and `robbery_clothes_probe.lua`). Vinewood: aimed at, he walked to the till, emptied it, hands up, the bag paid $1,653; `pd_tattoo:enter` answered "There is nobody to serve you." until the reopen. Sandy Shores with the gun rolled on: he drew once nobody aimed at him. The stores' 19 refusal checks still pass.

**M4 done (tests and docs).** Test menu entries (`tattoo`, `tattoo_holdup`), vMenu `[Test] Tattoo parlour (pd_tattoo)`, `CLAUDE.md`.

Not checked: anything with a second player (what others see of a browsing player and of the tattoos, the artist busy with someone else, control of the artist moving mid-robbery), the right stick and mouse drag on the camera (no real pad or mouse moves), and a hold-up in the other four parlours (their browse spot, banner and artist were checked there; the till and bag come from the same two measured layouts, placed by their alignment).
