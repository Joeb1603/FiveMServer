# Play-testing

How the game is play-tested end to end, as a player would meet it, and the scripts that do it. The findings of each pass go in `FINDINGS.md` (the first pass: 2026-11-17).

Everything here needs the server running and a client connected (see "Running and testing" in `CLAUDE.md`), with `set pd_devbridge true` and the game window at 1920x1080 (`tools/fivem/gamewindow.ps1 -Width 1920 -Height 1080`). The sweeps press real keys, so the game window comes to the front and the PC can't be used while they run. Output (screenshots, `results.jsonl`) goes to `tools/playtest/out/<sweep>/` (gitignored); results are appended, so delete the folder for a fresh run.

## Method

- **Real input for what the player does.** Walking, driving, E, Enter, Backspace, right mouse and menu keys are sent with `tools/fivem/input.py` (or `tools/fivem/pad.py` for a pad). Getting from place to place is `tools/fivem/walk.py`: the pad's stick steered to checkpoints (`routes/`), recorded with `--record`, its frames read across every transition. Only setting up is done by code: teleporting in front of a door, granting a property, spawning a car, clearing the wanted level. Something that only works through a dev hook isn't tested.
- **First person** (2026-12-05): the ped faces the camera, and the walker can arrive walking backwards (Eclipse Towers' door at heading 275 instead of 0; the apartment's exit at 90 instead of 270), so a door's prompt or menu that checks the heading doesn't come up. Before the button, set both `SetEntityHeading` and `SetGameplayCamRelativeHeading(0.0)` (the ped alone turns back to the camera), and check the prompt is up (`IsHelpMessageBeingDisplayed`, the menu's dev export).
- **State read back, not eyeballed.** After each step a devexec probe reads what really happened: the resource's `devState` / dev exports (stage, menu rows, session flags, money), the ped (position, heading, frozen, visible, attached objects, the animation playing), the ground under the player (a down probe: falling through a floor shows as no ground), doors (`devDoors`), objects round a door before and after. Every check is a field in `results.jsonl`, so a whole sweep can be read back with the report scripts.
- **Transitions, not only end states** (see "Test the transitions" in `CLAUDE.md`). Cameras are logged every frame from a devexec thread (`GetFinalRenderedCamCoord` / `Rot` / `Fov` plus the fade state); a jump of more than 1.5 m is flagged, and it must fall inside a fade. Clerks and bags are logged the same way (`snippets/rob_clerklog.lua`, `rob_baglog.lua`).
- **Screenshots only at key frames** (mid-scene, inside, outside, menu open), tiled into one contact sheet per sweep (`contact_sheet.py`) and looked at by eye for what state can't say: clipping, a prop in the wrong place, text outside its box, a camera in a wall.
- **Every location where it differs per location** (robbery posts, property entrances, car mod shops); **one thorough pass where it is the same everywhere** (menus, the clothes rules).
- **Breaking it on purpose:** dying mid-session (shop menu, chair, car mod visit, apartment activity), being wanted at every entrance, refusals (Tracker with no garage, a second sale, neon colour without a kit), backing out at each step.
- **Fix, then re-test the same way.** A fix counts once the same sweep (or the same steps) passes on it; `FINDINGS.md` says Fixed / Open / OK.

## Scripts

| Script | What it does | Time |
|---|---|---|
| `rob_sweep.py [posts]` | Holds up every `pd_robbery` post (default all 59) through `tools/robbery/drive.py`: goto, safe, arm, aim, then samples the clerk once a second (state, scene phase, playing the scene / till loop / wary / hands up, heading to the player, bag and till drawer) until hands up, takes the bag, checks cash and wanted, reopens the post. Screenshots mid-scene and at the end from a view camera (it can end up outside a small shop: use `snippets/counter_cam.lua` to look). Since 2026-11-29 also: the scene till and the hidden map till, every other till of the shop emptied by hand through `devTill(i)` (state, drawer, money) with a photo from above, and nothing left after reopening | ~1 min a post |
| `rob_visit.py 247\|post:N [--roll=unarmed\|gives] [--kill]` (from `.venv`) | A hold-up as a player, recorded with OBS from before the first step to after the last: the pad walks in (`walk.py`), LT aims with the camera kept on the clerk, the bag is walked to and taken with the d-pad (E), a named visit's other tills are walked to and emptied, then out. Logs the clerk's walking speed and a timeline of the video. `--kill` kills him while wary (dev hook) and empties his till by hand. Clears the police around first (an earlier run's wanted level brought a cop in) and waits for the post to reopen | ~1-2 min |
| `scene_jumps.py POST... [--context]` (from `.venv`) | Holds posts up as a player (`rob_visit.py`, not recorded, the clerk's roll fixed to "gives") with the clerk logged every frame (`snippets/clerk_track.lua`), and lists every frame he jumps more than 6 cm or 8 degrees while he walks to the till and starts their scene: the pop a player sees. `--context` prints the frames round each. Also `rob_sweep.py`'s `bagReach` (the bag on the floor, a clear line from the robber to it) | ~1 min a post |
| `damage_run.py out\|back [--vid N] [--slot S] [--no-record]` (from `.venv`) | Vehicle damage that persists, recorded, at Eclipse Towers' garage (property 1): `out` walks in (pad), stills of the car from fixed cameras (`snippets/vdmg_view.lua`) and its state (`snippets/vdmg_state.lua`: dents, glass, doors, tyres, headlights, holes, health), gets in (Y) and drives it out (RT), stills outside, damages it with F6 > Tools > Vehicle damage through the real keyboard (dent the front, smash a window, burst a tyre, shoot holes, break off the boot), stills, drives back in (`routes/damage_drive_loop.json`, falling back to `damage_drive_in.json` from the approach), stills, walks out through the big door; `back` (after a reconnect or a server restart) walks in, stills, drives out, stills. Prints each step's time in the recording | ~4.5 min `out`, 2 min `back` |
| `prop_sweep.py [buildings]` | Every `pd_property` building (default all), its lowest property granted: at each entrance (front door and garage on foot) places the player 3.5 m out along the entrance heading and walks in with W (falls back to the blue buzzer circle and records that), waits for inside + interior, checks the ground, walks into the exit, uses the exit menu with real Enter (garage of a house: down, Enter), checks the ground outside and the objects round the door (missing / new) | ~1 min an entrance |
| `prop_report.py` | One line per entrance from `prop_sweep`, with flags: `buzzer=`, `NOT_INSIDE`, `exitWalkNoMenu`, `NOT_OUT`, `inGround=` / `outGround=` (no floor or far above it), `DEAD` / `FROZEN` / `FADED`, `missing=` objects | |
| `act_sweep.py [properties]` | Every apartment activity in one apartment of each kind (default 17 low, 10 medium, 1 high-end towers, 66 stilt, 83 custom): each drink and the bong from its box with E (old whiskey: E for a second, right mouse to stop), both bed sides, the shower, the wardrobe, a TV seat (sit, watch, on, channel D, volume S, back, stand), the radio (use, on, next station, off, leave), then out and back in for the mess sets | ~6 min an apartment |
| `act_report.py` | `act_sweep`'s results per apartment | |
| `telescope_test.py [--no-record] [--esc]` (from `.venv`) | Inside an apartment with a telescope (from apartment 31's entry spot, after `walk.py run eclipse_enter`): walks `routes/eclipse_telescope`, E, the pad's sticks to every turn and zoom limit, RB, then E (or Esc) out; recorded, with the camera every frame and the telescope's sounds whenever they change (`tools/fivem/snippets/tele_sounds.lua`: which of Turn / Turn_Limit / Zoom / Zoom_Limit play and how often each started) | ~2 min |
| `whisky_test.py ROUTE [--no-record]` (from `.venv`) | Walks ROUTE to an apartment's whiskey (`eclipse_whisky`, `stilt73_whisky`), E, another E, right mouse; recorded, with the old whiskey's amber overlay glass logged (`snippets/whisky_overlay_log.lua`) | ~1 min |
| `whisky_glass_cam.py [SHOTS]` (from `.venv`) | Standing in the whiskey's box: E, a camera on the amber overlay glass, SHOTS more shots (E once `SA_SHOT2` shows), right mouse; recorded, with the overlay's log | ~45 s |
| `bed_timing.py <side>` | Inside an apartment: when the bed's get-out help shows and how long right mouse takes to get up | ~30 s |
| `carmod_sweep.py [shops]` | Every `pd_carmod` shop (default 1-6): a Sultan 12 m out facing in (`tools/carmod/menu.py car`), real W into the entry box, the camera logged throughout the intro (jumps outside a fade), doors and the held car during the visit, real Backspace off the first page, the outro camera, doors after, the car outside and free | ~1.5 min a shop (Benny's first visit ~1 min more) |
| `contact_sheet.py <dir> <glob> <out.jpg>` | Tiles screenshots six across with their names | |
| `snippets/rob_clerklog.lua` | devexec (`--file`): logs the post's clerk (position, heading, till loop, script tasks) every 200 ms for 25 s into `CLERKLOG`; read it with a second call `return CLERKLOG` | |
| `snippets/rob_baglog.lua` | Logs the bag (position, visible, scene phase) every frame after phase 0.83 for 45 s into `BAGLOG` | |
| `snippets/stilt_interiors.lua` | Whether each stilt house's arrival spot has an interior (found 74, 75, 76, 79 without one) | |

Run them with the repo's Python from anywhere: `python tools/playtest/prop_sweep.py 15 16`. Run long sweeps in the background and leave the client alone; a stopped sweep's `python` children keep running until killed by hand.

## Done by hand (no script)

Done with the shop drivers and `input.py` directly, the steps are in `FINDINGS.md`:

- Car mod menus: `tools/carmod/menu.py` (`find`, `select`, `back`), damage set by natives for the repair row, and real keys for the Tracker, Full Coverage, Sell, spoiler, rims and neon refusals.
- Clothes: `tools/clothing/menu.py` at Ponsonbys, buying with real Enter (suit, ties, bow tie, No Jacket).
- Interaction Menu: M and the arrows with `input.py`, rows read with `exports.pd_interaction:devState()`.
- Gun, tattoo and barber menus: one screenshot each for the layout.
- Dying in a session: `SetEntityHealth(PlayerPedId(), 0)` then the session state, `IsEntityPositionFrozen`, `IsEntityVisible`, `LocalPlayer.state.invBusy`, the rendering camera.

## Not covered yet

Anything needing a second player; the phone and browser; gun, tattoo and barber purchases; Benny's upgrade; driving a car into and out of a property garage; the heist-room radio. Good candidates for the next sweeps.
