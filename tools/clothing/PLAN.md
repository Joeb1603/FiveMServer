# GTA Online-style clothing shops (`pd_clothing`)

## Context

The clothing shops today are 15 entries in illenium-appearance's config: a flat $100, a web-style editor, numbered items ("Drawable 214") and no rules about what can be worn together. The goal is to replace them with shops that behave like GTA Online's: every item has its real name and price, cheap brands sell cheap clothes and Ponsonbys sells expensive ones, nothing clips or shows through, and you browse from a changing room with a third-person camera, in a classic GTA menu that matches the character creator.

Decisions you've made:

| Topic | Decision |
|---|---|
| Ownership | Buy once, own forever (per character) |
| Unnamed items | Left out of the shops |
| Buying | Like GTA Online: scrolling previews, Enter buys the highlighted item and you wear it |
| Masks | Later, as their own shop (not in this plan) |
| Saved outfits | Later (not in this plan) |
| vMenu's free clothing menu | Stays for everyone |
| Menu style | Same NativeUI look as the character creator |

## What the player gets

- 14 shops with brand blips: Discount Store ×5 and Binco ×2 (cheap), Suburban ×4 (mid), Ponsonbys ×3 (expensive). Each tier has its own stock; all colours of a garment sell in the same tier.
- A floor circle by the till. Standing in it shows the GTA help prompt "Press E to browse clothes".
- Pressing E fades out, puts the character in that shop's changing area in their saved look, and fades in on a third-person camera that zooms to the part being browsed (head for hats, feet for shoes…). Two keys orbit the camera.
- Menu with the shop's brand banner: Tops (split by type: T-Shirts, Shirts, Hoodies, Jackets…), Pants, Shoes, Accessories (neckwear, watches, bracelets, earrings), Hats, Glasses, Wardrobe (everything you own, from any shop, free to put on).
- Each row is one garment; left/right cycles its colours. The row text is the colour's real name; the right side shows the price, or "Owned". The worn item has a clothes badge, and each list opens on what you're wearing. Hats, glasses and accessories have a free "None" row.
- Enter on an unowned item buys it (cash first, then bank) and puts it on. Enter on an owned item puts it on. Backing out of a list puts back anything you were only previewing.
- Leaving the menu fades back to the circle, wearing what you chose. The look is saved.
- Not sold in this version: masks, bags, body armour, gloves, and garments that replace several slots at once (dresses, one-piece suits). Hood-up versions of hoodies come with the layering step.

## Architecture

One new resource, `txData/Qbox_F38BD9.base/resources/[custom]/pd_clothing/`, restartable without touching pd_core. Lua owns the world and the server; C# owns the menu, camera and the ped's clothes while the menu is open.

| File | Purpose |
|---|---|
| `fxmanifest.lua` | deps `ox_lib`, `oxmysql`, `qbx_core`, `illenium-appearance`; `files { 'NativeUI.dll', 'data/*.tsv' }`; Lua scripts + `ClothingShop.net.dll` |
| `shared/shops.lua` | The 14 shops: brand, tier, banner texture, blip, circle position, changing spots (vec4 list), camera notes. Final world coordinates, so the server can distance-check with the same numbers |
| `data/catalog_m.tsv`, `catalog_f.tsv`, `rules_m.tsv`, `rules_f.tsv` | Generated catalogue and compatibility tables (below) |
| `server/catalog.lua` | Parses the catalogue into `{key = {tier, price}}` per sex, plus its version |
| `server/main.lua` | Ownership table, sessions, changing-spot allocation, the callbacks, owned cache, cleanup on drop/logout |
| `server/migrate.lua` | Console-only `pd_clothing_migrate`: marks catalogue items found in existing saved looks as owned (one-off at switch-over) |
| `client/shops.lua` | Blips (sprite 73, named by brand), `lib.points`, floor marker, help text, E |
| `client/session.lua` | Enter/leave sequence: checks, fade, teleport, freeze, invincible, hide nearby players, save, watchdog, stop handler |
| `client/bridge.lua` | Passes C# events to server callbacks and back |
| `dev/dump_client.lua`, `dev/dump_server.lua` | Data dumper, only active while the `pd_devbridge` convar is true |
| `ClothingShop.net.dll` + `NativeUI.dll` | Built from the new `src/ClothingShop/` (`Main`, `Catalog`, `ShopMenu`, `Resolver`, `ShopCamera`, `DevDriver`). References the creator's `packages/` and `NativeUI.dll` by HintPath |

Notes:

- **Why not inside the CharacterCreator DLL:** pd_core depends on it, so every shop restart would stop pd_core and force a reconnect. The creator's camera code (`Main.cs:120-184, 207-345, 435-442`) is copied and adapted instead; it's tied to creator state.
- **No extra texture file:** `NativeUI.ytd` is only used by grid panels, which the shop doesn't have. The creator's panel workarounds aren't needed either.
- **C# reads the catalogue itself** (`LoadResourceFile`, tab-split, parsed in slices over a few frames). Nothing large crosses events; the owned list goes over as one newline-joined string.
- **C# ticks are attached when the menu opens and removed when it closes**, unlike the creator's four permanent ticks.
- **Dev driver:** GTA ignores synthetic key presses, so the menu gets a dev event (open group, highlight, select, back) and a debug-state export. That lets me drive and screenshot it through `devexec` without you pressing keys.
- **Saving the look** reuses the creator's route: `exports['illenium-appearance']:getPedAppearance` + `illenium-appearance:server:saveAppearance` (`pd_core/client/creator_bridge.lua:82-83`), on exit only and never overlapping (illenium's save is three separate statements). illenium-appearance keeps running for loading the look on join, barbers, tattoos, the surgeon and the police locker room.

### Lua ↔ C# local events

| Direction | Event | Args |
|---|---|---|
| Lua → C# | `pd_clothing:cs:open` | shopId, brand, bannerDict, tier, mode (`shop`), sex, catalogVersion, ownedKeys, cash, bank |
| Lua → C# | `pd_clothing:cs:buyResult` | reqId, ok, key, reason, cash, bank |
| Lua → C# | `pd_clothing:cs:close` | reason (forced abort: revert preview, close menu and camera) |
| Lua → C# | `pd_clothing:cs:dev` | cmd, arg |
| C# → Lua | `pd_clothing:lua:opened` | — (Lua fades in; aborts after 5 s without it) |
| C# → Lua | `pd_clothing:lua:buy` | reqId, key, price |
| C# → Lua | `pd_clothing:lua:closed` | — (ped is in its committed look) |

## Where names, prices and clipping data come from

Nothing in the project has this data. It's pulled out of the game once and turned into the catalogue by a Python build step in `tools/clothing/`.

1. **Probe** (small `devexec` snippets). Confirms on build 3258 what the game's shop data really holds, by reading `GetHashNameForComponent` → `GetShopPedComponent` (a 136-byte struct, read in Lua with `string.blob`) for items you're wearing. Settles: which struct fields are price and shop tier and whether they're real numbers; the third argument of the restriction-tag native; whether base-game items return hash 0; whether a local non-networked ped gives the same answers as your own ped; whether the outfit and collection natives work; the "no under-layer" drawable for each sex; the brand banner textures.
2. **Dump** (`dev/dump_*.lua`, started with `python tools/fivem/rcon.py "pd_clothing_dump <id>"`). For both freemode models, for every drawable and texture of every clothing and prop slot: unique name hash, label, real name (`GetLabelText`), price, tier, menu "locate" value, forced components and props, variant components, and which of the 475 known restriction tags it carries. It also dumps Rockstar's own ready-made outfits. Sent to the server in numbered chunks and written per sex and slot; the raw dump is kept (gzipped) under `tools/clothing/raw/` so the catalogue can be rebuilt offline.
3. **Base-game names.** The oldest freemode clothes (basic tees, jeans, trainers) have no shop data; their names are hardcoded in Rockstar's scripts. Those names come from the community dataset `root-cause/v-clothingnames`, pinned to one commit and used only where the game returns no hash. **This is a download from GitHub and needs your OK when we get there.**
4. **Build** (`build_catalog.py` + `overrides.json` + `understood_tags.txt`). Produces the four data files and `tools/clothing/report.md`.

### Build rules

| Rule | Detail |
|---|---|
| Named only | No real name → excluded |
| Understood only | An item carrying any restriction tag that isn't on the `understood_tags.txt` allowlist is excluded. A missing tag is never treated as proof that something is safe. The report ranks unknown tags by how many items they block |
| Price | The game's own price where it has one; otherwise a fallback table per garment type. A multiplier is applied at build time, so client and server always see the same number |
| Tier | Per garment (median of its colours): the game's shop tier where the probe shows it's meaningful, otherwise price rank within the garment type. Formal wear always goes to Ponsonbys |
| Starter clothes | The creator's six outfits (`Main.cs:103-114`) are price 0 and always owned |
| Keys | Each item gets an opaque key made only in Python (`h` + 8 hex digits of the game's name hash; `bm.c11.5.2` style for base items, sex included). Lua and C# never build a key themselves |
| Header | Each file records game build and a version hash. The shop refuses to open if the running game build differs |

### Catalogue columns

`key`, `kind` (component/prop), `slot`, `drawable`, `texture`, `gxt`, `name`, `group`, `tier`, `price`, `flags`, `torso`, `decal`, `under` (this top's under-jacket version), `outerClass`, `innerClass`, `alt`, `collection`, `localIndex`.

`rules_<sex>.tsv`: `kind` (top-under, top-neck, legs-feet), `classA`, `classB`, `allow`, `action`.

## How clipping and see-through are prevented

The player only picks whole garments. The parts that cause holes when mismatched are never chosen directly; they're precomputed in the build and the C# resolver just looks them up.

| Hidden part | How it's decided |
|---|---|
| Arms / torso under a top | The game's single "forced component" for that top; a small hand-checked table for base-game tops. None or ambiguous → the top is excluded |
| Under-layer | Closed tops get "none". Jacket-type tops only pair with under-layers the rules table allows, using the game's own under-jacket version of that shirt |
| Decals / logos | Cleared, unless the top forces one |

Combination rules:

- Picking a top that can't take the current tie, chain, scarf or hat removes that accessory and says so.
- An item that can't go with a core garment you're wearing (say knee-high boots with wide trousers) shows as locked, with the reason.

The meaning of each tag isn't documented, so it's inferred with evidence, not guessed:

1. **Tag census:** for each tag, which slots carry it, example names, and what forced/variant data goes with it.
2. **Rockstar's outfits as known-good examples:** for each top, what it's worn with in Rockstar's own outfits (which under-layers, which arms, which neckwear, which shoes with which trousers). That gives the jacket, tie and shoe tags a tested meaning.
3. **Each accepted rule becomes a build assertion** with a count of items it covers.
4. **Regression:** the build must reproduce the arms, under-layer and decal of every Rockstar outfit from its top alone, or it fails.

A **hole audit** (`tools/clothing/hole_audit.py`) backs this up: it dresses frozen peds in each garment shape, screenshots them against a plain backdrop from four sides, and flags body areas that show background. It's a triage tool: it catches missing arms and neck or waist gaps, but not one garment poking through another, and it needs an image library (Pillow, **needs your OK to install**). The data rules and the outfit regression are the real safety net; contact sheets of jacket/under-layer samples get checked by eye.

## Server

Table, created on start (falls back to adding it to `characterDataTables` in `qbx_core/config/server.lua:62` if the foreign key can't be created):

```sql
CREATE TABLE IF NOT EXISTS `pd_clothing_owned` (
  `citizenid` VARCHAR(50) NOT NULL,
  `item` VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  `price` INT UNSIGNED NOT NULL DEFAULT 0,
  `bought_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`citizenid`, `item`),
  CONSTRAINT `fk_pd_clothing_owned_player` FOREIGN KEY (`citizenid`)
    REFERENCES `players` (`citizenid`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

| Callback | Validation | Returns |
|---|---|---|
| `pd_clothing:enter(shopId)` | Character loaded; shop exists; server-side ped within 4 m of the circle; freemode model (gives the sex); on foot; not dead, cuffed or wanted; a changing spot is free (allocated before any DB wait) | ok/reason, spot, owned keys, catalogue version, cash, bank, saved clothes |
| `pd_clothing:buy(key, expectedPrice, version)` | In a session; one purchase at a time per character; version matches; item exists for the session's sex; item's tier is this shop's tier; price matches and is above 0; not owned; enough cash, else enough bank (checked explicitly, since bank can go negative) | ok/reason, cash, bank |
| `pd_clothing:server:exit` (event) | Session exists | Frees the spot |
| `playerDropped`, logout | — | Frees the session and cache |

Ownership is inserted with `INSERT IGNORE`; if the insert fails after charging, the money is refunded. The server guarantees money and ownership are right. It doesn't police the final look, which is already client-trusted (illenium's save event, vMenu).

## Multiplayer

- Camera, menu, fades and previews are local to the shopper. Clothes on a player's ped sync to others on their own.
- The server gives each shopper in a shop a different changing spot, and refuses entry when all are taken.
- The shopper locally hides and un-collides other players standing within a few metres of their spot. No shared state is used for this, so nobody can make themselves invisible with it.
- While shopping the player is frozen, can't be hurt, and has the inventory blocked.
- Death (`pd_core:client:localPlayerDied` plus a watchdog), `/logout` and resource stop all end the session cleanly: preview reverted, camera off, unfrozen, screen faded in. On death the shop never teleports; `death.lua` owns that.

## Changes to existing files

| File | Change |
|---|---|
| `[standalone]/illenium-appearance/shared/config.lua` (177-374) | Remove the 15 `type = "clothing"` stores when the shop shell goes in, so two E prompts never overlap. Backup to `backups/pre-pd-changes/` first, `pd_core:` comment |
| `[custom]/pd_core/shared/testfeatures.lua` | New "Clothing shop" test entry: tops up money, teleports to one shop of each tier |
| `.luacheckrc` | Allow CfxLua's `string.blob` if the linter flags it |
| `CLAUDE.md` | `pd_clothing` section, stock edits, `pd_clothing_owned` in the player-data reset list, known issues |

## Milestones

Anything client-side needs you connected in-game. The server isn't running right now, so nothing could be probed during planning.

| # | Milestone | What I check | What I need from you |
|---|---|---|---|
| M0 | **Probe** | The probe snippets above; a short report of what the game data really contains | Connected for about 10 minutes |
| M1 | **Dump and catalogue** | Lint; dump row counts in the server log; build assertions and outfit regression; `report.md` (stock per shop and group, exclusions and why, price spread) | Connected and idle for a few minutes. **Checkpoint: you look at the report** and decide on unlock-only award items (sell or exclude) and the price scale |
| M2 | **Shop shell** | Remove the old stores; resource, table, 14 shops with blips and circles; changing spots found per interior layout with `devexec` + screenshots; enter/leave with the camera; kill, logout and restart mid-session all recover; "shop full" refusal | A real E press; camera feel |
| M3 | **Menu and buying** | msbuild; drive the menu with the dev driver and screenshot it; buy and check the DB row; refusals by calling the callbacks directly (wrong tier, no session, stale price, double buy, no funds). Sells closed tops, pants, shoes, hats, glasses, watches, bracelets, earrings, Wardrobe | A keyboard pass; reconnect to confirm look and ownership persist |
| M4 | **Layering rules** | Jackets with under-layers (automatic first, then player-chosen), neckwear, boots and heels against trousers, hood variants; hole audit; contact sheets; unknown-tag report | Idle in-game 30-60 minutes for the audit; review the flagged sheets |
| M5 | **Finish** | `pd_clothing_migrate`; test-menu entry; `CLAUDE.md` | A second client: both in one shop, shop full, hiding, shooting a shopper, disconnect mid-shop |

Commands used throughout:

- `python tools/fivem/lint.py` after every Lua edit.
- `dotnet msbuild src/ClothingShop/ClothingShop.csproj -p:Configuration=Release`, copy the DLL into `[custom]/pd_clothing/`, then `python tools/fivem/rcon.py "refresh"` (first time) and `"ensure pd_clothing"`.
- `python tools/fivem/devexec.py`, `screenshot.py` (NativeUI is drawn in the game frame, so it shows) and `logs.py` to read state and errors.

## Risks and unknowns

- **The game's price and tier fields may be placeholders for some items.** M0 settles it; the fallback (price table per garment type, tier by price rank) covers it either way.
- **Tag meanings are inferred.** This is the riskiest part and the reason for the allowlist, the outfit regression and the audit. The first catalogue will be smaller than GTA Online's and grow as tags are understood.
- **Two resources each loading `NativeUI.dll`** is expected to work (each resource has its own script domain); confirmed at M2 by opening the creator and the shop in one session. If the C# runtime causes trouble, the fallback is a Lua port of NativeUI.
- **vMenu and the apartment wardrobe still change clothes for free** and ignore ownership and clipping rules. Entering a shop puts you back in your saved look, so vMenu clothes stay temporary as they are today. The apartment wardrobe does save.
- **Base-game item keys depend on drawable numbers**, fixed while the server enforces build 3258 and has no add-on clothing. Changing either means re-running the dump.
- **Needs your OK when reached:** downloading `v-clothingnames` from GitHub, and installing Pillow for the audit.

## Later (not in this plan)

Mask shop at Vespucci Movie Masks; saved outfits; turning the apartment wardrobe into an owned-clothes wardrobe; gloves; dresses and one-piece suits; shop clerk peds.

## Status

Built: M0-M4 and the M5 migration command, test-menu entry and docs. What M4 turned into:

- **Rockstar's own rules are the first source** for what goes with what. Their shop script source was made available partway through, and `rscript.py` / `rockstar.py` run its functions against our game dump (see `CLAUDE.md`, "Rockstar's rules"). The tag inference this plan describes is only the fallback now.
- **In-game photo measurements check every rule on this game build** and decide where their rules say nothing: jackets over under-layers (`fit.py`), boots against trousers (`legfit.py`), every sold top as the catalogue dresses it (`holes.py tops`), and contact sheets to look at (`audit.py`). The "hole audit" of this plan became `holes.py`.
- Jackets with a chosen shirt under them, dress shirts and suit vests, boots and trousers in two versions, gloves, chains, necklaces, scarves and ties, tops that don't go with some trousers: all sold and resolved by the menu.
- Looks saved before the rules existed are repaired when a shop opens and once after loading in.

Left out on purpose:

- **Hood-up versions** of hoodies (in GTA Online that is an interaction-menu toggle, not a shop item) and the open/closed twins of some jackets: only the first version is sold.
- **Hats against hairstyles** beyond Rockstar's own rule, which only knows four base-game hairstyles (taken over as `nohat` rows). The game shrinks hair under hats by itself.
- **Masks, one-piece suits, mission gear**, and items with no official name.
- Anything that needs a second client to verify (shop full, hiding other players): see "Known issues" in `CLAUDE.md`.
