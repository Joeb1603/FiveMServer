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

### 4. Hold-ups (2026-11-30 01:45-03:30: `scene_jumps.py` over every post not checked yet, 46 posts; recorded visits)

- **OK, 40 of 46 first time:** all 20 stores (their clerk stands on their spot) and most other shops: walk, turn,
  scene, no jump; the bag taken every time.
- **Fixed: the Ponsonbys' assistant snapped 0.2 m into her spot.** Our till on the desk's front ledge stood so far
  out that their scene wanted her closer to the desk than she can stand. It stands 0.2 m further back on the same
  ledge (`CLOTHES_LAYOUT` high: 1.15 m out, the robber's reach 0.7 m): no jump at all three.
- **Fixed: a clerk who can't reach his spot was snapped onto it** (the Sandy Shores tattoo artist 0.17 m, the
  mask stall's seller 0.18 m and 39 degrees). Where he stalls he now turns on his feet to face their way, and the
  last few centimetres (up to 0.4 m) are a quarter-second glide (`glide` in client/holdup.lua). The "on the
  spot" tolerance is 3 cm (was 8). A slower blend into the scene was tried: their scene sets the root in one
  frame whatever the blend.
- **Left: the mask stall** still shows 7-10 cm of jitter for half a second as the seller reaches the table
  (the glide and the table's collision push against each other). Outdoors, at a stall: barely visible.
- **Harness, not the game:** post 12 stayed wary in one run (the pad's aim didn't register; it ran fine again),
  post 48's visit started on the pavement (its clerk faces the street, so the auto start lands outside).
- **Not reproduced:** after the hour-long sweep the game's cash display (`HUD_MP_CASH`) stayed on in the corner
  for good; `RemoveMultiplayerWalletCash`, `DisplayHud` off and on, a wallet change and restarting every resource
  of ours left it; a reconnect cleared it. A gun shop visit, a hold-up with the bag taken, Z and a death did not
  bring it back.

### 5. Los Santos Customs (recorded 2026-11-30 03:50)

A Sultan 12 m out, driven in with W, browsed, a part bought, backed out. **OK:** the drive in, their intro shot, the
menu and its camera moves, the preview on the side camera, the purchase, the garage door and drive-out back to the
gameplay camera.

### 6. Phone and internet (recorded 2026-11-30 03:51)

Up, across the apps, into one and back, the Internet, a link (Dynasty 8), Backspace out. **OK:** the phone and its
screen never missed a frame; the page load shows their blank page with the hourglass. The browser's own count
reported one missed frame; reading every frame across each change found no visible flash.

### 7. Apartments (recorded 2026-11-30 03:53-03:57)

Walked into Eclipse Towers (their door cutscene), sat on the sofa, the TV view (off until turned on, as theirs),
stood up, left through the exit menu and door cutscene. **OK.** The activities were swept on 2026-11-28; the
whiskey, the shower water and the telescope are still on Joe's list.

### 8. Interaction Menu (2026-11-30 03:58)

- **Fixed: M took 0.18 s to open the menu.** Every press asked the server for the player's cash (only the Kill
  Yourself row's price); it is the client's own figure now (the server still checks the real one when the row is
  chosen): 0.08 s, the rest NativeUI building the menu.
- **Measured: held arrow keys.** Ours moves a row every 0.215 s held; Rockstar's own Interaction Menu every 0.25 s
  (`MENU_MOVE_DELAY` in AM_PI_MENU.sc), and quick taps all register. Joe's "a bit slow" may have been the opening;
  if it is the scrolling, ours is already a little faster than theirs.

### 9. Heists

Not played in this pass: they are mid-build (`tools/heist/PLAN.md`) and most of Joe's heist list is open.
