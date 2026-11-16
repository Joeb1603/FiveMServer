# GTA Online's barber shops (`pd_barber`), with robbable barbers

## Context

Haircuts today come from illenium-appearance's barbers: 7 stores that open a web panel, charge a flat $100 that the client sends itself, and let you pick any of the 12 head overlays and a hair "fade" by hand. That is nothing like GTA's barber. Joe wants GTA Online's barber shops, built the same way as the clothing, gun, car mod and tattoo shops: Rockstar's own shop script is *run* by our interpreter (`tools/clothing/rscript.py`), its answers become our data, and none of it is copied. Joe also wants the barbers robbable, like the tattoo artists.

Rockstar's script is in `stuff-for-claude/GTAV Source/script/dev_ng`: `singleplayer/scripts/shops/hairdo_shop_core.sch` (11,855 lines), `hairdo_shop_mp.sc`, `include/private/shops/hairdo_shop_private.sch` (5,555), with `shop_public.sch`, `shop_private.sch`, `ped_component_data.sch` and `ped_component_public.sch`. Here is what their code says (already read):

- **Shops:** 7 in Online (`HAIRDO_SHOP_01_BH` Bob Mulét's salon in `v_hairdresser`; `02_SC`, `03_V`, `04_SS`, `05_MP`, `06_HW`, `07_PB` barbers in `v_barbers`). Each interior's coordinates are written once and turned to each shop by `ALIGN_SHOP_COORD` / `_ROTATION` / `_HEADING`. The eighth station (`HAIRDO_SHOP_CASINO_APT`, the Casino Penthouse) is left out, because we have no penthouse. Data comes from `GET_HAIRDO_SHOP_DATA` (keeper model and idle spot), `GET_HAIRDO_SHOP_ANIM_POSITION` (the chair scene's origin), `GET_HAIRDO_SHOP_LOCATE_DATA` (angled entry box, browse spot), `GET_HAIRDO_SHOP_PLAYER_GO_TO_POS`, and `GET_SHOP_COORDS` / `GET_SHOP_INTERIOR_ORIENTATION`.
- **Keepers:** `S_F_M_FEMBARBER` in the barbers (components per shop, set in a block at core:2386-2438) and `s_m_m_hairdress_01` in the salon. Their scissors are `P_CS_SCISSORS_S`.
- **Entry:** help text `HAIR_BROWSE_NG` inside the angled box, then E.
- **The chair (Online):**
  - The real player walks to the chair and plays `player_enterchair` → `player_base` / idles. The keeper (`keeper_enterchair` → `keeper_base`, then cut anims) and the scissors play as **network synced scenes**, so everyone sees the haircut.
  - Locally, a non-networked clone (`CLONE_PED`) plays the same anims at the same spot and gets every preview, and the real player is made invisible for this player only (`SET_LOCAL_PLAYER_INVISIBLE_LOCALLY`).
  - Hats, glasses, masks, the beard-slot mask, hand items and a raised hood come off both peds when you sit down.
  - Anim dicts are `misshair_shop@barbers` and `misshair_shop@hair_dressers` (salon). The cameras are animated (`DEFAULT_ANIMATED_CAMERA` + `PLAY_CAM_ANIM`: `enterchair_cam`, `idle_a/b_cam`, `exitchair_cam`; the salon's are `cam_*`). While browsing, a scripted head camera (`UPDATE_HAIRDO_SHOP_BROWSE_CAM`) uses FOV 47 and zooms to 33 in the item lists; the right stick orbits it (+120/−150°) and moves it up and down (−0.1..0.8).
- **The cut:** Accept starts the cut scene (salon `keeper_hair_cut_a/b`, barbers `keeper_idle_a/b`, scissors following). At phase ~0.3 the effect `scr_barbers_haircut` plays on the head (hair only) with sound `Scissors` or `Makeup` (`Barber_Sounds`, bank `SCRIPT\Hair_Cut`). At 0.4 the item is put on the player and the clone and paid for. At ~0.5 the effect stops. At 1.0 you're back in the menu.
- **Menu (NGMP):** Hair, Beard, Eyebrows, Chest Hair, Contacts, Facepaint, and Makeup (Blusher / Eye / Lipstick). Women have no Beard or Chest Hair; men have no Blusher (`IS_NGMP_MENU_AVAILABLE_FOR_PED_MODEL`).
  - Rows are one hard-coded table, `GET_NGMP_MENU_OPTION_DATA`: label, price, a hair item (base hairs through `GET_MALE/FEMALE_HAIR`, DLC hairs through `GET_PED_COMP_ITEM_FROM_NAME_HASH`), or a head overlay slot, index and blend.
  - Colours use their `COLOUR_SWITCHER_01/02` scaleform. Hair gets a colour plus a highlight (X toggles it; the default highlight comes from `GET_DEFAULT_SECONDARY_TINT_FOR_BARBER`). The other slots get a colour plus an opacity slider (LB/RB, 0.15–1.0). Only barber tints are offered (`IS_PED_*_TINT_FOR_BARBER`), and `CAN_EDIT_NGMP_TINTS_OF_CURRENT_ITEM` decides which rows can be tinted.
  - Rows carry a "new" star, the current-item icon and a lock.
- **Prices:** written into each row: base number × tunable (`fhaircut_*_expenditure_tunable`, `fbeard_unlocks_*`, `iEyebrows_*`, `iContacts_*`, `iChest_Hair_*`, `iMakeup_*`, `fMale_and_Female_Hair_All_Hair`...). With `SHOULD_SHOP_SCRIPT_USE_BASKET_SYSTEM` answered no, their own table prices are used.
- **What a hairstyle brings:** `EQUIP_HAIR_OVERLAY_MP` → `GET_HAIR_OVERLAY` (ped_component_data:49159) puts on the hairstyle's own hair overlay (the "fade"): a decoration from `multiplayer_overlays` / `mpBeach_overlays`, or a DLC hair's forced DECL component. Contacts set the eye colour. Their code says setting makeup clears the blusher and the other way round; the data run checks this.
- **Leaving:** `player_exitchair` / `keeper_exitchair`. Your hat goes back on only if `DO_HAT_AND_HAIR_CHECK_MP` accepts it with the new hair (`RESTORE_HEAD_PROP`).
- **Speech:** `SHOP_GREET` / `SHOP_GREET_UNUSUAL` / `SHOP_NO_COPS`, `SHOP_HAIR_WHAT_WANT`, `SHOP_CUTTING_HAIR`, `SHOP_GOODBYE`, using the ped's own voice (in Online they never set one).
- **Robbery:** none in their scripts (`AM_HOLD_UP` covers 24/7, liquor and gas only), so the hold-up rules are ours.

## Decisions

| Topic | Decision |
|---|---|
| Robbery | Yes, like a 24/7 clerk (Joe): the 24/7 hidden-gun roll plus the streak, their weapon table, a store's cash and stars, no safe. The shop doesn't serve during a hold-up and reopens like the others |
| Prices | Online price × 0.248, rounded the gun shop's way, the same rule as the tattoo parlours (Joe) |
| Unlocks | Everything unlocked: no rank or award locks, as at the other shops |
| Hairstyles newer than their 2022 source | Sold after their rows, from the game's shop data (as tattoos and clothes are), at the middle Online hair price × 0.248. They get their hair overlay from the forced DECL component, which is their own rule for DLC hairs |
| Ownership | Nothing to own (in Online a haircut is just your current look). No DB table. The "new" stars are per character in resource KVP, as `pd_tattoo` does |
| Saving | As `pd_clothing`: the server charges, the client puts the item on and saves the look through illenium (`getPedAppearance` + `saveAppearance`). The props stripped at the chair are put back into the saved table first, so a save never loses your hat |
| Penthouse station, waiting sofa | Left out (no penthouse; a second customer is refused, as at the other shops) |

## What the player gets

- 7 shops with blips (Rockstar's barber sprite), the keeper at their idle spot, a floor circle in their entry box (the test menu's circle switch applies), `HAIR_BROWSE_NG`, E.
- **E:** the player walks to the chair and sits (their enter anim and camera). The keeper comes over, and hat, glasses, mask and hood come off. Then the menu opens over their head camera.
- **Browsing:** their categories and rows. Highlighting a row shows it on the clone. Colour, highlight and opacity use their colour bar and keys. The row text shows the price, or a scissors/makeup badge when it's what you have.
- **Enter:** the server charges (cash, then bank). The cut plays (their scene, effect and sound; the keeper's `SHOP_CUTTING_HAIR` line), and at their 0.4 phase the real ped gets it and the look is saved.
- **Backspace from the main menu:** the exit anim, the hat back on if it fits the new hair (else it stays off and you're told), `SHOP_GOODBYE`.
- The hairstyle's own fade is worn everywhere: after loading in, after a respawn, after the tattoo parlour, and on the creator's hairstyles too.
- **Robbery:** aiming at the barber works as at a tattoo artist (plain flow, no till scene). Barbers become posts 52-58.

## How it is built

### Data pipeline (`tools/barber/`, pattern of `tools/tattoo/`)

1. **Hair dump** (client): the clothing dump doesn't cover the hair slot. Add component 2 to `pd_clothing/dev/dump.lua` (`COMPONENTS`), with a slot filter so only `c2` is dumped, and to `tools/clothing/collect.py` `SLOTS`. That gives `raw/dump_<sex>_c2.json.gz` in the format clothing's `Rules` already reads (name hashes, labels, forced components, locks). Check that `build_catalog.py` output is unchanged afterwards (`git status` on `pd_clothing/data`).
2. **`dump.py`** (client, via `tools/clothing/live.py`, as `tools/tattoo/dump.py`): tint counts and colours (`GetNumHairColors`, `GetNumMakeupColors`, `GetPedHairRgbColor`, `GetPedMakeupRgbColor`), which tints are barber tints (the `IS_PED_*_TINT_FOR_BARBER` natives by hash), overlay counts (`GetPedHeadOverlayNum`), eye colour count, and the English text of every label their menu uses (their `HAR_MNU` text block, requested into a free slot). Writes `raw/dump.json`.
3. **`rockstar.py`** (no client; needs the source):
   - It builds on `tools/clothing/rockstar.py`'s `Rules`, so ped comp items, `GET_PED_COMP_ITEM_FROM_NAME_HASH` and `GET_MALE/FEMALE_HAIR` resolve against the dump. Tunables load as in `tools/guns/rockstar.py:118` and `tools/tattoo/rockstar.py:136`. It runs as Online, with unknown natives counted (`TattooScript` pattern).
   - Per shop it asks: `GET_HAIRDO_SHOP_DATA`, `_ANIM_POSITION`, `_LOCATE_DATA`, `_PLAYER_GO_TO_POS`, `GET_SHOP_COORDS`, room key, blip, the keeper's components (their block through `fragment()`, as the tattoo artist's outfit), the anim dict and anim/camera names, and one frame of `UPDATE_HAIRDO_SHOP_BROWSE_CAM` per menu (camera offset, look-at and FOV, as `camera_side()` does in `tools/tattoo/rockstar.py:397`).
   - Per sex and menu it asks: `IS_NGMP_MENU_AVAILABLE_FOR_PED_MODEL`, every row of `GET_NGMP_MENU_OPTION_DATA`, what applying it sets (`TRY_ON_NGMP_MENU_OPTION` run with `SET_PED_HEAD_OVERLAY` / `_TINT` / component / eye colour recorded: which slots, colour type, and what it clears), `CAN_EDIT_NGMP_TINTS_OF_CURRENT_ITEM`, the barber tint lists, the default highlight, what their Accept charges (a new item, and the current item with only its colour changed), and `GET_HAIR_OVERLAY` for every hair drawable (newer hairs through the forced DECL component).
   - Writes `rs_barber.json` and `rs_labels.json`. After touching `rscript.py`, check that the clothing, gun, carmod, tattoo and robbery answers are unchanged (`git status`).
4. **`build.py`** + **`barbrules.py`** (ratio, rounding, newer-hair price, left-out shop): writes `pd_barber/data/shops.tsv`, `menus.tsv` (`row <sex> <menu> <order> <label> <kind> <drawable|slot:index> <blend> <price> <tint palette> <clears>`), `overlays.tsv` (`hair <sex> <drawable> <collection> <preset>`) and `labels.tsv`, each with one `version` row. The report (`report.md`) gives counts per menu, newer hairs, the shops against illenium's 7 store coords, and whether every creator hairstyle has an overlay.

### New resource `[custom]/pd_barber` (pattern of `pd_tattoo`)

| File | Job |
|---|---|
| `fxmanifest.lua` | deps `ox_lib`, `qbx_core`, `illenium-appearance`; files `BarberShop.net.dll`, `NativeUI.dll`, `data/*.tsv` |
| `shared/data.lua` | Reads the TSVs (copy of `pd_tattoo/shared/data.lua`'s versioned reader). `Barber.overlayFor(model, drawable)` |
| `server/main.lua` | `pd_barber:enter`: loaded, freemode body, in range of the chair, on foot, alive, not wanted, not cuffed / `invBusy`, `pd_robbery` `canServeAt`, one customer per shop (checks copied from `pd_tattoo/server/main.lua:129`). `pd_barber:buy(menu, row, tint1, tint2, opacity, price, version)`: in a session, the row exists for this sex, tints are in that row's barber palette, opacity is one of their steps, price = the server's own copy, 150 ms cooldown + busy lock, `pay` cash then bank (`pd_tattoo` :101). Clean-up on exit, drop and unload. Export `sessionAt(shop)` |
| `client/text.lua` | Loads their `HAR_MNU` block for the visit (as `pd_tattoo/client/text.lua`) |
| `client/shops.lua` | Blips, angled box, circle, prompt, E (copy of `pd_tattoo/client/shops.lua`) |
| `client/session.lua` | Enter/leave, `setFrozen`, `finish(leave\|abort\|stop)`, death / logout / resource stop / keeper no longer serving → abort (`pd_tattoo/client/session.lua` pattern). Strips and remembers the head props, masks and hood on both peds; on leaving puts them back after the hat check. Saves the look (with those items put back into the table) |
| `client/chair.lua` | The scene: the walk to the chair, the player's networked synced scenes, the clone's local anims at the same origin, the keeper's and scissors' synced scenes, the animated cameras, the cut with its effect, sound and the 0.4-phase apply, the exit. The keeper's part needs network control: the customer asks for control of the shared keeper for the visit. If none comes, he plays his part locally (only the customer sees it) |
| `client/look.lua` | Puts a row on a ped (hair + tints, overlay + colour type + opacity + what it clears, eye colour), and the clone's re-dress (`exports.pd_tattoo:dress(clone)`, so the clone keeps the tattoos and gets the new fade) |
| `client/bridge.lua` | Lua ↔ C#: `pd_barber:cs:open/result/close/dev/cam`, `pd_barber:lua:opened/show/buy/notify/closed` |
| `client/keeper.lua` | The keeper's manner (`pd_tattoo/client/artist.lua` pattern: `followShared` through `exports.pd_robbery:clerkAt`, else a local invincible keeper with their components). Greeting, `SHOP_HAIR_WHAT_WANT`, `SHOP_CUTTING_HAIR`, goodbye, `SHOP_NO_COPS` |
| `BarberShop.net.dll` + `NativeUI.dll` | From new `src/BarberShop` (csproj copied from `src/TattooShop`): `Catalog.cs` (TSVs), `ShopCamera.cs` (their browse camera with their numbers), `TintBar.cs` (their `COLOUR_SWITCHER` scaleform driven with their method calls, swatches from the dump), `ShopMenu.cs` (main → categories → rows, previews, stars, badges, buy, money top right, dev driver + `csState`). `tools/barber/deploy_menu.sh`, `menu.py` as the tattoo shop's |

### The hairstyle's fade (and a bug fix)

illenium clears every decoration whenever it applies a look or a hairstyle, then fires `rcore_tattoos:applyOwnedTattoos`. `pd_tattoo` answers that event, and it's the only handler that knows which ped is being dressed (the player or a clone). So:
- `pd_tattoo/client/worn.lua` `add(ped, keys)` also puts on the overlay for the ped's current hair (`exports.pd_barber:hairOverlay(model, drawable)`, skipped if `pd_barber` isn't running). New export `dress(ped)`: dresses any ped with the player's worn tattoos plus its fade.
- This also fixes a bug found while planning: `Tattoo.dress` sets illenium's tattoo list to `{}`, so a fade chosen at illenium's barber vanished about a second after loading in. No saved character has one, so there's nothing to migrate. The header comment in `worn.lua` is corrected.

### Edits elsewhere

- **`illenium-appearance/shared/config.lua`:** the 7 `type = "barber"` stores removed, with a `pd_core:` comment, as was done for the clothing stores (the original is already in `backups/pre-pd-changes/`). The surgeon, `/pedmenu` and the exports are unchanged.
- **`pd_clothing`:** export `hatFits(sex, hair, hatDrawable, hatTexture)` from its `bhat` rows (`client/barber.lua` already reads them). `pd_barber` uses it when you leave the chair. `barber.lua`'s polling stays for other hair changes (admin `/pedmenu`).
- **`pd_robbery`:** posts 52-58, kind `barber`.
  - `tools/robbery/build.py` reads `pd_barber/data/shops.tsv`, as it does for tattoo parlours (`build.py:164-195`).
  - `robrules.py` gets `BARBER_LAYOUT` (till and bag per interior, measured with `snippets/tattoo_counter_objects.lua` / `robbery_clothes_probe.lua`) and `KIND_LABELS`.
  - `client/clerks.lua:111` also skips idle behaviour for `barber`.
  - The keeper's voice may lack robbery lines; `FALLBACK` covers that.
- **`pd_core/shared/testfeatures.lua`:** "Barber" and "Hold up a barber" entries (teleports, steps); the tattoo entry's "after a haircut" step now points at the new barber.
- **`CLAUDE.md`:** a `pd_barber` section, robbery posts 52-58, the illenium and `pd_tattoo` edits, known issues. `tools/barber/PLAN.md` holds this plan with a Status section.

## Milestones (a commit after each, once its checks pass)

- **M0 Data:** hair dump, `dump.py`, `rockstar.py`, build, report.
- **M1 Browsing:** shops, prompt, chair scene and cameras, clone, menu, previews, colour bar, keeper manner.
- **M2 Buying:** server checks, the cut, apply at 0.4, saving, fades through `pd_tattoo`, hat check on leaving, illenium's barbers removed.
- **M3 Robbery:** posts 52-58, both layouts measured, `shopcheck.py 52..58`, hold-ups in a barber and the salon.
- **M4 Tests and docs:** `snippets/barber_buy_refusals.lua`, test menu, `CLAUDE.md`, `PLAN.md` status.

## Verification

- `python tools/fivem/lint.py` after every Lua edit; the C# builds with `tools/barber/deploy_menu.sh`.
- Live (I launch the client; `gamewindow.ps1` 1920x1080): `python tools/barber/menu.py enter 2 + open Hair + down 3 + select + state + leave --shot` through the dev hooks, on both sexes, in a barber and in the salon. `snippets/camlog.lua` logs the animated and browse cameras. Screenshots of each category's camera.
- Buying: the cut plays and the real ped gets the item at the right moment. Cash, then bank, then refused. The colour, highlight and opacity are saved and come back after a reconnect. The fade is on after loading in, a death, the tattoo parlour and a clothes shop. Makeup and blusher clear each other as their code says. A hat comes back after a short cut, and stays off after a ponytail its rule refuses (female hair 4/6/11/15).
- Real input (`tools/fivem/input.py`): E, arrows, Enter, Backspace, X for the highlight, and the colour/opacity keys.
- `snippets/barber_buy_refusals.lua`: no session, wrong price, stale version, unknown row, other sex's row, a non-barber tint, bad opacity, broke, too far, wanted, keeper being robbed.
- Robbery: `tools/robbery/drive.py goto 52 + arm + aim 60000 + until handsup + take + state`, a till-by-hand run and a forced `armed` roll. `pd_barber:enter` is refused during it and allowed after the reopen. `snippets/robbery_refusals.lua` still passes.
- Unchanged elsewhere: `tools/clothing/menu.py`, `tools/tattoo/menu.py` and `tools/guns/menu.py` still pass a buy; the clothing build output is unchanged after the hair dump.
- Shut the game and the server down at the end.

## Limits known in advance

- One client: what others see (the networked haircut scene, the customer sitting while the clone is local, control of the keeper moving mid-cut or mid-robbery) can't be checked. This goes in Known issues.
- The right stick and mouse turning of the camera need real input. Synthetic mouse moves don't reach the game, so only the keys are tested.
- The colour bar is their scaleform: if a method their code calls doesn't draw from C#, NativeUI's colour panel (as in the creator) is the fallback, and this is noted.

## Status

**M0 done (data).** `pd_clothing_dev hair` dumps the hair slot (82 male, 86 female hairstyles) into `tools/clothing/raw/dump_<sex>_c2.json.gz`; `dump.py tints` reads the game's 64 hair and 64 makeup colours and the barber's own lists (48 hair, 42 lipstick, 33 blush, 64 face paint); `rockstar.py all` ran their whole shop: 7 shops, every menu row (men 43 hair, 30 beard, 35 eyebrows, 18 chest, 32 contacts, 93 face paint, 26 eye makeup, 11 lipstick; women 45 hair, 35, 32, 93, 8 blusher, 26, 11: the counts their own constants give), what their try-on puts on and takes off, the colours per menu, and the hair overlay of every hair item (178 of 185 male, 174 of 195 female; the rest have none by their code). `build.py` writes the data and `report.md`.
- Different from the plan: the hair dump is a separate dev job (`pd_clothing_dev hair`) stored next to the clothing dump, not part of `collect.py`, so the clothing tools never see it. Tunable arrays (the haircut multipliers, the hipster hair prices) get their defaults from the reset procedures' loops and indexed lines (`rockstar.py load_tunable_arrays`; the tattoo tool's loader only reads plain fields).
- Six hairstyles are newer than their source (men: Short Curls Fade, Curtains, Knotless Braids; women: Buzzcut, Baby Braids, Knotless Braids).

**M1 and M2 done (the chair, browsing, buying).** Checked in game through `tools/barber/menu.py` and real keys (`tools/fivem/input.py`):
- Davis (Herr Kutz) and the salon (Bob Mulét), the two layouts: the banner, the prompt, sitting down under their enter camera with the barber's enterchair and her scissors, the clone in the chair, their categories (men 7, women 5), the hairstyle, beard and lipstick lists with their prices and badges, previews on the clone, the browse camera (47, zooming to 33 in the lists), their colour bar (the game's `COLOUR_SWITCHER` scaleforms: colours, "Color (n of m)", the opacity slider).
- Real keys: Page Up moved the colour, Q the opacity (their 20 steps), Enter bought.
- Buying: Shorter Cut in auburn ($70), a Mustache in colour 9 at 0.66 opacity ($420): the cut played (their animated camera, the barber's cut, the sound), the item went on the player's own ped at their 0.4 and the look was saved (illenium's skin); cash, then bank; the menu came back.
- The hairstyle's fade is on after a haircut and after loading in; the hat came off in the chair and went back on when getting up; the mask too.
- As a woman (the model switched for the test, then put back): Beards and Chest gone, Blusher there, the makeup colours, a lipstick bought and saved.
- `snippets/barber_buy_refusals.lua`: 18 refusals, all refused (no session, prices, stale version, unknown menu or option, the other body's row, colours the barber doesn't offer, no colour where one is due, opacities off their bar, more than cash and bank, too far, wanted).
- Different from the plan: the hair dump is its own dev job (`pd_clothing_dev hair`), stored next to the clothing dump; previews go through a queue drained by a Lua thread (applying them inside the C# event crashed the game: dressing the clone goes pd_tattoo → illenium → pd_tattoo → pd_barber, nested inside the C# runtime's call); the colour bar sits 0.03 lower than theirs under NativeUI's shorter menu; their cut has no particles in the Online menu, so neither has ours.

**M3 done (robbery).** Posts 52-58 in `pd_robbery` (`build.py` reads `pd_barber/data/shops.tsv`; `BARBER_LAYOUT` in `robrules.py`, measured in Davis and the salon). Davis: aimed at, she emptied the till, hands up, the bag paid $1,400; `pd_barber:enter` answered "There is nobody to serve you." until the reopen, then seated again. The salon: the hairdresser walked to reception, the bag paid $1,381. While the barber is pd_robbery's, this client takes network control of her for the visit and her side of the chair is a networked scene.

**M4 done (tests and docs).** Test menu entries (`barber`, `barber_holdup`), `CLAUDE.md`.

Not checked: anything with a second player (others seeing the chair scenes, "the barber is busy", control of the barber moving mid-cut), the right stick and mouse drag on the camera, X for the highlight with a real key (the dev driver's `highlight` works), the shops other than Davis and the salon (same layouts, placed by their alignment).
