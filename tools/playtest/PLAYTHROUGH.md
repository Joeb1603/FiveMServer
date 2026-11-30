# Playthrough (2026-11-30): everything, as Joe plays it

Joe: "Can you do a comprehensive test then of everything you have implemented. I want it all to be perfect when I
come to play test it. Pretend to be me play testing it." Each part is played from where a player starts it, with the
pad or real keys, recorded with OBS from before the first step to after the last, and read for what looks off as
well as what is broken (`ROADMAP.md` section 4, "Polish, not only does it work"). For each part: what was played,
what was found, what was fixed, and what still is not as good as it could be.

The checklist read on every recording:
- **Jumps and pops:** anything that moves more in one frame than it could (`tools/playtest/scene_jumps.py`,
  `tools/fivem/flicker.py`, a per-frame log of the thing that moves).
- **Clipping:** peds in walls, counters, chairs; clothes through clothes; props through furniture.
- **Cameras:** snaps, going through walls, a view that hides what matters, the HUD and minimap where they shouldn't be.
- **Timing and feel:** waits with nothing on screen, menus that lag on held keys, prompts that come late or stay.
- **Does it read like GTA:** would Rockstar show it this way (the animation, the sound, the text, the pacing)?
- **What a new character sees** (owns nothing), not only a character that owns everything.

## Parts

| # | Part | Status |
|---|---|---|
| 1 | Arrival at the PD: the spawn, HUD, minimap, Z for cash, the wanted level hidden, police, death and respawn, carjacking | |
| 2 | Clothes shops (cheap, mid, Ponsonbys, the mask stall): walk in, browse with keys and pad, head views, buy, wardrobe | |
| 3 | Barber, tattoo parlour, Ammu-Nation: walk in, browse, buy, leave | |
| 4 | Hold-ups: one of each kind played through and recorded; the jump check over every post | |
| 5 | Los Santos Customs: drive in, browse, preview, buy, drive out | |
| 6 | Phone and internet: Up key, every app, the websites, buying an apartment and a car | |
| 7 | Apartments and garages: the For Sale sign, the door cutscene, every activity, the wardrobe, the garage, selling | |
| 8 | Interaction Menu (M) | |
| 9 | Heists (in progress, `tools/heist/PLAN.md`): the board and Scope Out, as far as it goes | |

Already on Joe's list and still open (`ROADMAP.md` section 3), checked again on the way but not fixed in this pass
unless they are small: the M menu's speed, the mechanic and Mors menus, taxis, the GPS app, the whiskey, the
telescope, the shower water and camera, the heist items, the instinct mode, the minimap rules, the carjack animation.

## Findings

### 1. Arrival at the PD (recorded joins 2026-11-30 01:10, 01:14, 01:19; death 01:25; wanted 01:21, 01:26)

- **Fixed: "+$814230" on joining.** The first money figures after loading in set the game's wallet stat from
  nothing, and the game popped the whole wallet up as earnings under the cash. Now the cash, bank and that line
  stay hidden for 6 s after the first figures (`pd_core/client/money.lua`). The line is `HUD_MP_MESSAGE` (5), not
  `HUD_CASH_CHANGE` (13): found by changing the wallet by $1 with components hidden in turn
  (`tools/fivem/snippets/cash_change_probe.lua`). Real changes afterwards pop up as in Online.
- **Fixed: the world loading in plain view.** FiveM's loading screen ended as soon as the game had loaded, before
  our resources ran, and the game's scenic camera over the bridge showed for about 5 s: trees floating, hills
  popping in, then a cut from day to night when the weather sync arrived. Ours (`[custom]/pd_loadscreen`: black,
  GTA's busy spinner bottom right, "Loading") stays up until pd_core's spawn has the player in place.
- **Fixed: the GTA V artwork for a second.** With ours up, the game's own legacy loading screen was still open
  under it and showed for a second when both closed at the spawn; it is closed as the join starts now.
- **Fixed: the empty lobby.** The screen faded in on the PD lobby half a second before the player was there (the
  login swaps the model and dresses it): the spawn waits for the saved look (`PD.waitForLook`, 5 s at most).
- **OK:** Z shows cash and bank as Online does; the wanted level is hidden at two stars, standing and aiming,
  and in a hold-up; death cuts to black and the player stands in the PD lobby a quarter of a second later, full
  health, no wanted level.
- **Not reproduced:** wanted stars showed in some hold-up recordings of the long session started before Joe's
  play-test (2026-11-29). After a fresh join they never did. Likely the test menu's "Show wanted stars and police
  blips" switch, which lasts until a reconnect.
- **Open (Joe's list):** taking a car at gunpoint should use story mode's animation.

### 2-3. Clothes shop, tattoo parlour, barber, Ammu-Nation (recorded 2026-11-30 01:26-01:42)

Walked in from outside the door with the pad (`routes/binco_textile_walkin.json`, `tools/playtest/shop_visit.py`),
opened with the context button, browsed with the real arrow keys, bought with Enter (Gray Chinos), backed out with
Backspace, walked out.
- **Fixed: a glimpse of the changing area on leaving** (clothes, tattoo, Ammu-Nation). Backing out stopped the
  shop camera first and only then faded: for half a second the gameplay camera showed the player in the changing
  area (the clothes shop) or at the counter. The menu now hides, the shop's own view fades to black, and only then
  does the camera go (the C# menus' `Close(byPlayer)` leave the camera to Lua's close after its fade).
- **OK:** the floor circles and prompts, the fade into each menu, previews, the purchase and its message, the
  barber's intro shot and chair exit, the Ammu-Nation's wall camera.
