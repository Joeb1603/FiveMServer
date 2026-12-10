# GTA Online's stash houses: survey and port plan (not started)

Joe, 2026-12-10: "do you have info on the gta online stash houses? Would be good to implement some stuff from that, assets and what bits." This is what we found that day; nothing is built. Parked in `FUTURE.md` ("Stash houses") until Joe picks it up.

The activity is Los Santos Drug Wars' (December 2022) daily Stash House: a random house each day, guarded by a gang; break in, kill the guards, find the code, open the safe, get away.

## Where it is

- **Rockstar's script source** (paths under `stuff-for-claude/GTAV Source/script/dev_ng/`): `multiplayer/scripts/modes/freemode/Ambient/Christmas2022/Missions/Stash_House/fm_content_stash_house_core.sch` (about 3,200 lines, "core" below) and `_structs.sch`, on the shared freemode content framework in `multiplayer/include/public/Freemode_Content_Generics/`. The daily pick and the 25 door positions: `SELECT_DAILY_STASH_HOUSE` and `GET_DAILY_STASH_HOUSE_COORD` (`multiplayer/include/public/net_include.sch:56348-56396`); the blip: `MLB_MAINTAIN_NEAR_STASH_HOUSE_BLIP` (`net_mission_launch_blip_data.sch`, from line 107); placement file names: `STASH_HOUSE_GET_MISSION_PLACEMENT_DATA_FILENAME` (`fm_content_public.sch:2993`).
- **The placement data is in the game we run** (build 3889): `update\update2.rpf\common\data\ugc\daily_stash_house_N_00.ugc`, N = 1-25, plain JSON in their freemode content format (the script loads it with `DATAFILE_LOAD_OFFLINE_UGC`, then `PARSE_FREEMODE_CONTENT_DATA` names every key; `keymap.txt` here lists the key to field mapping).
- **The shipped script** is `update\update2.rpf\x64\levels\gta5\script\script_rel.rpf\fm_content_stash_house.ysc`. It is newer than our source (see "The shipped version is newer").

## Files here

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools/stash/fetch.ps1   # raw/: the 25 .ugc, the .ysc, the game's file list
python tools/stash/srcnames.py            # raw/srcnames.txt: identifiers in Rockstar's source (hash name candidates)
python tools/stash/decode.py              # decoded.json: all 25 decoded (peds, props, vehicles, portals, ambush...)
python tools/stash/agg.py > tools/stash/agg.txt   # one line per house + totals
python tools/stash/zones.py               # zones.json: the map zone of each door (needs tools/zones/raw)
python tools/stash/mdtable.py > tools/stash/loctable.md   # the per-house table
python tools/stash/map.py                 # map.png: the 25 houses by gang (needs tools/zones/raw/roads.csv)
```

`hashnames.json` caches the model and weapon names found for the files' hashes (all 275 resolved), so `decode.py` runs without the two big name lists. `summary.py N...` prints houses from `decoded.json`, `tree.py FILE` prints a placement file's key tree, `yscstrings.py raw/fm_content_stash_house.ysc [REGEX]` lists the shipped script's strings (output stays in `raw/`: it is their text). Rebuilt from scratch on 2026-12-10: same table, same names.

## How it plays (from the source; the shipped version differs, below)

1. **The daily pick:** at the daily reset each player gets one of the 25 at random, never yesterday's, kept in a stat (per player, not per session).
2. **Finding it:** a short-range flashing blip; within 500 m a text from a contact and a help message; at the door a corona and an E prompt to break in. Not offered to CEO/MC members.
3. **Entry:** a short cutscene of the player's clone charging the door (a kick in the shipped version), with a fade, then a warp inside. **All 25 doors lead to one basement interior**, `reh_dlc_int_04_sum2` at about (850, -3000, -50), dressed by one of five entity sets (`entity_set_style_1`..`5`) per house.
4. **Guards:** 5 armed guards in idle scenarios who attack on entry; medium difficulty (accuracy 10, health 200, never lose their target).
5. **The safe:** a three-number dial (00-99 each) shown on the safe's screen (`digital_safe_display` scaleform); the code is on one of 10 note props (`xm3_prop_xm3_code_*`), chosen by the session's seed, so a house's code changes; each placement file places one note (five different codes across the 25, `loctable.md`'s "Code note"). A synced scene with an animated camera; the closed safe (`xm3_prop_xm3_safe_01a`) is swapped for the open one (`_01b`), the drug package (`xm3_prop_xm3_package_01a`) taken; sound set `Safe_Minigame_Sounds`.
6. **Escape:** out by the stairs, then about 300 m away; 2-3 ambush waves on the way, 4 gang members in 2-4 of the gang's own cars (`zombieb`, `gburrito`, `rebel`, `bfinjection`, `bifta`, `baller`, `faction2`, `fugitive`, `dubsta`...).
7. **Rules:** 30-minute limit; **wanted level capped at 0 throughout**; fails only on time-out before the exit.
8. **Reward** (core 2895-2954): a player with a business (bunker, MC businesses; Acid Lab in the shipped version) gets one resupplied at random and no cash; otherwise $30,000 and 1,000 RP. Helpers: $500 and 100 RP a minute, up to 10 minutes.

## The 25 houses

Full table in `loctable.md` (door and heading, style, guard models and weapons, safe position, ambush); map in `map.png`.

| Area | Houses (number, place, guards) |
|---|---|
| North | 1 Paleto Bay (Lost MC); 2 Chiliad wilderness (Altruist cult); 3 Grapeseed (hillbillies); 4 San Chianski (hillbillies); 5 Galilee (Lost MC) |
| Desert | 6 Sandy Shores (hillbillies); 7 Grand Senora (hillbillies); 8 Grand Senora (hippies); 9 Harmony (Lost MC); 10 Zancudo River (Lost MC); 11 Great Chaparral (hillbillies); 12 Grand Senora (hippies) |
| West and Vinewood | 13 Chumash (Armenians); 14 Downtown Vinewood (Ballas); 15 West Vinewood (Lost MC); 16 Rockford Hills (Ballas); 17 Alta (Lost MC) |
| City | 18 Mirror Park (Vagos); 19 Little Seoul (Korean mob); 20 Vespucci (Triads); 21 Strawberry (Families); 22 Cypress Flats (Vagos); 23 Murrieta Heights (Vagos); 24 Banning (`mp_g_m_pros_01` mercenaries); 25 La Puerta (Vagos) |

Guards are mostly pistols and micro SMGs; the city houses add SMGs, shotguns and rifles.

## Assets (checked in our game, 2026-12-10)

Present in build 3889, asked of the running game: the safes and package, `g_m_y_lost_01`, `mp_g_m_pros_01`, `a_m_y_acult_01`, the safe-crack dictionary `anim@scripted@player@freemode@ig5_safe_crack@male@`, the door entry `anim@scripted@player@freemode@ig6_stash_entry@door_trans@hinge_l@`, and the basement interior (an interior id at its coordinates). The survey also found in the game files: the 10 code notes (`mpchristmas3`), `digital_safe_display.gfx`, the `dlccm2022` audio bank, the `SH_*` / `DSH_*` text labels (not `SH_HT_MINIG_C` / `_K` or `FMC_MI_BSEMNT1`). `DSH_BLIP` was a guess and doesn't exist: the real label names are still to be checked in `raw/yscstrings.txt`. Nothing is gen9-only.

## The shipped version is newer than our source

The game's `.ysc` has what the 2022 source lacks: Acid Lab supplies, red "Dealer" blips on the guards with a take-out objective, six help texts for the safe dial, the kick entry (IG6 dictionaries), the `@HEELED@` safe crack, kick-door sounds, an alarm klaxon and an interior audio scene. Copying it faithfully means decompiling the `.ysc` (`FUTURE.md`, "Read Rockstar's newer game files", the code part) and following it where it differs.

## Port sketch (a new `pd_stash`)

- **Data:** `tools/stash/build.py` writes a TSV from `decoded.json` (door, style, guards with model, weapon, position, scenario; props; safe and note; ambush wave models and cars; leave area). No source text in it.
- **Server:** the daily pick per citizenid (never yesterday's), one run per player in its own routing bucket (`pd_property` already puts each owner's apartment in one), the payout checked on the server ($30,000; we have no businesses to resupply).
- **Client:** blip and E prompt at the door; the entry cutscene and fade into the bucketed basement with the house's entity set; guards and props from the TSV; the safe: note, dial scaleform on the safe's render target, synced scene and camera, sounds; exit, ambush waves around the player, the leave-area check; `pd_core:client:localPlayerDied` ends it.
- **Multiplayer:** helpers join the owner's bucket; guard AI applied by whichever client owns each guard (the ownership rule in `CLAUDE.md`).
- A test menu entry in `pd_core/shared/testfeatures.lua`.

## Hard parts and Joe's decisions

1. **The police:** Online caps the wanted level at 0 for the whole job; our police are normal (and being reworked). Keep the cap, or let a stash house raid bring the police?
2. **The reward:** $30,000 cash only (no businesses here), or drugs we could sell somewhere?
3. **Source or shipped version:** the source is enough for a working copy; the shipped extras (kick entry, alarm, dealer blips) need the decompile.
4. **One basement for 25 doors:** each run needs its own bucket, and the interior's entity sets are per client (set them on entering).
5. **The safe minigame:** synced scene, animated camera and a scaleform on a render target: the most work of it.
6. **Online's launch system** (mission blip, corona, the contact's text) is rebuilt by us, as the taxis' and properties' were.
7. **Ambush waves** spawned round a moving player, networked, kept working as control moves.
