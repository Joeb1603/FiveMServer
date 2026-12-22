# Taxis: Downtown Cab Co. (`pd_taxi`)

GTA Online's taxi (`AM_TAXI.sc`), ported to Lua (Joe chose Online's over story mode's, 2026-12-09; the survey of both is `PLAN.md`):

- Call Downtown Cab Co. from the phone's Contacts. The dispatcher answers (`MPTXI_P1`) or turns you down (`MPTXI_N1-4`), or nobody picks up (the engaged call). If no spawn point is found within 30 s, the dispatcher calls back (`MPTXI_E1`).
- A `TAXI` with an `A_M_Y_StLat_01` driver drives over, pulls over, sounds the horn and flashes its blip.
- Hold F for the back seat (`TXM_H02` help). Tapping F jacks the driver, as the engine does.
- Hail with E (no prompt, as theirs) any of our cabs that is wandering after a drop-off, within 20 m. Traffic taxis can't be hailed, as in Online.
- The meter prop, its `taxi_display` screen and the interior camera on it:
  - the destination list (the waypoint first, then the map's blips);
  - the button bar: Pause, Choose / Change Destination (A D), Exit (F), and in the ride Hurry, Stop / Start, Skip.
- The fare is $1.20 every 10 s and every 50 m, ×1.5 when hurrying, at most $5,000.
  - Paid when you get out or arrive: from cash first, then the bank for the rest (ours, Joe 2026-12-10).
  - Jumping out above 5 m/s, or not having the money, gives 2 stars, and the driver flees (`MPTXI_RA` / `MPTXI_NM`).
- The skip (theirs is gen9 only; we keep it, Joe's call):
  - 10 fixed points (sprite-162 rows on the meter), $1,000 plus the fare, one every 48 minutes per character;
  - an 800 ms fade, the cab moved via 30 m under the road to the point's first free node, 8 s in the dark, the fade in, the driver's arrive line, out of the cab.

## Files

| Path | What it is |
|---|---|
| `[custom]/pd_taxi/shared/config.lua` | Their numbers: models, distances, speeds, drive modes, the fare, the meter and camera offsets, the line labels, the skip's points and nodes |
| `[custom]/pd_taxi/shared/areas.lua` | Their area tests as data (no natives, so the server can use them too): the restricted areas (no call), the special drop-off areas, dead-end-safe zones, the fixed creation points (`NET_TAXI.sch`), the unhailable area |
| `[custom]/pd_taxi/server/main.lua` | The host: 8 slots (`T`), the players (`P`), reservations, `CONTROL_TAXI_BRAIN`'s state machine, the participant checks, the fare and payment, the skip's charge and cooldown (resource KVP `warp:<citizenid>`, the server's clock), the line relay. Publishes `GlobalState.pdTaxis` |
| `[custom]/pd_taxi/client/main.lua` | Shared client state, the driver's lines (`PLAY_FM_TAXI_DIALOGUE`, block `MPTXIAU` loaded in slot 14), the client loop |
| `[custom]/pd_taxi/client/body.lua` | `CONTROL_TAXI_BODY` for the cabs this machine owns: the driver's tasks per state, the spawn search and creation (by the caller's machine, networked), the pick-up, pull-over and drop-off spots, `facts` sent to the server |
| `[custom]/pd_taxi/client/ride.lua` | The nearest cab for the local player: getting in, hailing, inside the cab, payment, the blip |
| `[custom]/pd_taxi/client/meter.lua` | The meter, its screen, the destination list, the camera, the buttons, the in-cab controls |
| `[custom]/pd_taxi/client/call.lua` | The phone call (`IS_PLAYER_ABLE_TO_MAKE_CALL`'s answers 0 / 9 / n), via pd_phone's contact calls |
| `[custom]/pd_taxi/client/warp.lua` | The skip |
| `[custom]/pd_taxi/client/dev.lua` | `exports.pd_taxi:devState()` (client: `taxis`, `L`, `M` the meter with its `list` and each row's `dist`, `W` the skip stage and cooldown); the server has its own `devState` |
| `tools/taxi/call.py` | Calls Downtown Cab Co. with real keys (Up, Contacts, the row) and reads the phone's cursor between steps |
| `tools/taxi/spec_*.md` | **Local only, gitignored.** The working specs of `AM_TAXI.sc` the port was written from. They quote Rockstar's source, so they are never committed. Look anything up with `tools/clothing/where.py` instead |
| `tools/fivem/snippets/taxi_watch.lua` | A per-250 ms log of every cab and the local ride in `TAXI_LOG` (read with `return table.concat(TAXI_LOG, '\n')`) |
| `tools/fivem/snippets/taxi_clean.lua` | Deletes every cab and driver within 300 m |
| `tools/fivem/snippets/taxi_natives.lua` | Checks that every native name pd_taxi calls exists in this runtime |
| `tools/fivem/snippets/label_probe.lua` | Asks the game whether text labels exist (`LABELS={...}`, default the skip's), also with extra text blocks loaded (`BLOCKS={...}`) |
| `tools/fivem/snippets/taxi_gen_probe.lua` | Calls `GENERATE_VEHICLE_CREATION_POS_FROM_PATHS` from the node nearest the player, five times, and reports each spot (distance, lane offset, seen, a car there) |

Test menu: Vehicles > "Taxi: Downtown Cab Co. (GTA Online)" (money, a spot in Legion Square, the steps).

## How it is split (multiplayer)

- **The server is their script host.** It holds `serverBD`'s taxi data and runs the brain. Clients read the cabs from `GlobalState.pdTaxis` and send what they did as events (`pd_taxi:server:set`, `spot`, `call`, `line`).
- **The machine that owns the cab and driver runs the body.** That is the player it is reserved for, then the player in charge. It reports what only it can see (task states, `IS_VEHICLE_STOPPED`, at the lights) in `facts`.
- **The calling player's machine finds the spawn spot and creates the cab and driver** (their host creates them where the caller's machine found room). The server takes them on `pd_taxi:server:created`.
  - It waits up to 3 s for the entities to reach it.
  - If the server never takes them, the client deletes them after 6 s.
- **The fare runs on the server**, from the in-charge player's own position (theirs runs on that passenger's machine), and so does the money.
- **Their staggered host loop is kept.** One pass runs the participant checks and publishes; 250 ms later another runs the brains (then sets far / can-wander) and publishes. Without the gap, a state set by the participant checks (`FLEE_IN_TAXI` on a run-off) was moved on by the brain's far check before any client saw it.

## Found the hard way

- **Natives under another name or only a hash in FiveM** (Rockstar's source gives newer hashes than the PC game's; check new names with `snippets/taxi_natives.lua`). Until 2026-12-10 six of these were thought missing and left out: they are in the game under their PC hash, which FiveM lists only as `N_0x...`. alloc8or's native database (`gta5-nativedb-data`, `natives.json`) gives each Rockstar name its PC hash. `body.lua`'s `TX.N` holds them, called with `Citizen.InvokeNative`:

  | Their name | Here |
  |---|---|
  | `REQUEST_PATH_NODES_IN_AREA_THIS_FRAME` | `RequestPathsPreferAccurateBoundingstruct` |
  | `GET_POSITION_BY_SIDE_OF_ROAD` | `GetPointOnRoadSide` |
  | `GENERATE_VEHICLE_CREATION_POS_FROM_PATHS` | `0xA4822F1CF23F4810`. Its search point is read through a pointer, which FiveM's wrapper only treats as output: it is passed as a string holding a script vector (x, y, z at 8-byte steps, more than 40 bytes so Lua doesn't share it), and the result and lane direction are read back from two more such strings. Checked 2026-12-10: spots 51-59 m out, 1.5-2.4 m off the node (in a lane), out of sight. If the call ever errors, the old stand-in (a random 8th-80th closest node) takes over and prints so |
  | `FORCE_CAMERA_RELATIVE_HEADING_AND_PITCH` | `SetGameplayCamRelativeHeading(0)` and `SetGameplayCamRelativePitch(0, 1.0)` |
  | `SET_VEHICLE_WILL_FORCE_OTHER_VEHICLES_TO_STOP` | `0xBE5C1255A1830FF5` |
  | `SET_ENTITY_SHOULD_FREEZE_WAITING_ON_COLLISION` | `0x3910051CCECDB00C` (FiveM's `SetEntityCleanupByEngine`, a wrong guess at its name) |
  | `SET_CLEAR_FREEZE_WAITING_ON_COLLISION_ONCE_PLAYER_ENTERS` | `0xB2E0C0D6922D31F2` |
  | `SET_VEHICLE_RESPECTS_LOCKS_WHEN_HAS_DRIVER` | `0x2311DD7159F00582` |
  | `SET_DONT_ALLOW_PLAYER_TO_ENTER_VEHICLE_IF_LOCKED_FOR_PLAYER` | `0xDBC631F109350B8C` |

- **Facts must be booleans.** Natives answer `1`, and the server compared `== true`, so the cab sat in `PULL_OVER` for good. The client sends `x and true or false`.
- **The brain must not clear a reservation while its cab is being made.** A slot in `CLEANUP` with no cab yet returned early and dropped the reservation, so the created cab was never taken.
- **The enter help timer starts with the script** (their line 3618). Started at the first approach, the help took 20 s to show.
- **The phone in the cab:** theirs calls `DISABLE_CELLPHONE_CAMERA_APP_THIS_FRAME_ONLY` every frame of the ride. That is pd_phone's `disableCameraThisFrame` export (Snapmatic greyed out, its launch voided, an open camera put away), not `disableThisFrame`, which kept the whole phone away.
- **Street names on the meter come from `GET_STREET_NAME_AT_COORD` at the blip, as theirs.** A far destination can show a street the engine has loaded nearby (Paleto Bay's skip point showed "Lake Vinewood Est" from Mission Row). That is the engine's answer, not ours.
- **F at the driver's door jacked the driver** (Joe, 2026-12-10). Their driver is made undraggable (`SET_PED_CAN_BE_DRAGGED_OUT` FALSE, ours too), which the engine respects (`CanDisplacePed`: tapped F then walks the player round into a back seat). But pd_core's own carjack (Hijack Style: Franklin's unarmed jack by default, the gunpoint jack with a gun) took F at any NPC driver and never checked it, so it threw him out. It now skips a driver with `CPED_CONFIG_FLAG_DontDragMeOutCar` (26) or `PlayersDontDragMeOutOfCar` (398) unless injured, as the engine does, and our driver carries the entity state `noJack` for other players' machines (the flag is the owner's). Checked with real keys from 3.4 m: no jack, the player in the back, the driver at the wheel (`tools/playtest/taxi_wrong.py jack`).
- **The meter camera stuck after a change of destination in first person** (Joe, 2026-12-10: "stuck in that camera until you click v"). Theirs keeps the camera while the vehicle view is 4 (`VEHICLE_ZOOM_LEVEL_BONNET`, written before first person; first person is 4 now) and on leaving it puts back the view it stored when the change began. The first choice puts back 1 (the stored default, theirs too), so a player who presses V back into first person and then changes destination stores 4, gets 4 "restored", and the camera stays until V. Rockstar's own flaw. Ours (`meter.lua`, `interiorCam`): with a stored 4 the camera stays only while a change is being chosen. Checked with real keys: the camera shows while choosing and hands back to first person on Enter and on the 5 s time-out (`taxi_wrong.py change_fp`).
- **A first-person ride left the next ride in first person** (found by `taxi_wrong.py`, 2026-12-11). Their stored view is a script local that starts over with each launch of AM_TAXI; ours stays loaded, so a 4 from one ride made the next ride's first choice switch to first person. `TX.meterRelease` (the end of each ride's clear) now puts it back to 1. Checked: a third-person ride straight after a first-person one stays in third.
- **input.py can drop the first key after refocusing the game:** send a whole sequence in one call, starting with `wait:300`.

## Faithful, though they may look like bugs

- Calling from the PD lobby is allowed: their `AC_DOWNTOWN_POLICE` areas don't cover it.
- D goes backwards through the destination list: their `NEXT_DESTINATION` takes one off the highlight.
- The first A/D press only switches to the meter camera; later presses step. Enter chooses, and the choice times out after 5 s.
- After a drop-off or a run-off the cab wanders. Once nobody is within 300 m it goes to `CLEANUP` and is released to the world.

## Not as theirs

- **Payment** (Joe, 2026-12-10): cash first, then the bank for the rest, and the two together must cover it (the call's `TXM_H03` and the skip count both). Theirs needs the fare in cash alone (`GET_PLAYER_CASH`) and then takes it from the bank first. Checked: a $42 fare with $5 cash and $2,000 in the bank took the $5, then $37 from the bank; the skip took $1,000 from cash.
- **The skip's text is added by us** (`warp.lua`, `AddTextEntry` under their own labels): `TXS_IB_SKIP`, `TXS_HT_SKIP_IF(M)` and `TXS_HT_SKIP_CD(M)` aren't in the game FiveM runs (Legacy, build 3889; checked live 2026-12-10 with `snippets/label_probe.lua`: all five absent while the taxi's `TXM_*` labels answer). The skip is gen9 only (`FEATURE_GEN9_EXCLUSIVE`), so its text is only in GTA V Enhanced: `update2.rpf/x64/data/lang/american_rel.rpf/global.gxt2`, read with `tools/fivem/gametext.ps1` (CodeWalker's library; Enhanced's archives are encrypted, a raw byte scan finds nothing). The words are Enhanced's own. Their code shows the `M` help lines while GTA+ content is enabled (`IS_GTAO_MEMBERSHIP_CONTENT_ENABLED`, true on Enhanced PC), so ours does too (`MEMBERSHIP_CONTENT`): the lines without the GTA+ advert. Checked: "Skip ($1000)" on the button bar, and "You have insufficient funds to skip to destination." with $10.
- **The skip's cooldown** uses the server's clock and a resource KVP per character (theirs is the cloud time and a character stat).
- **The `MPTXI_E1` call-back:** theirs happens once per session and then keeps the reservation for good. Ours drops the reservation every time, with the call only the first time.
- **A skip left before the cab went is paid back** (2026-12-22, `dropSkip` in the server): the request used to stay and take over the next ride. Only while the skip hasn't started, or nobody is left in the cab.
- **A hail stands for 5 s** (`Taxi.HAIL_TIME`): theirs keeps it until a cab takes it, which blocked every later hail.
- Their passengers' peds are tasked out of the cab by the host. In FiveM only a ped's own machine can task it, so each player gets themself out.

## Checked in game (2026-12-09, real keys, recorded)

- The call, the cab spawning, driving in, pulling over, the blip.
- The enter help, holding F into the back.
- The meter camera and screen, the button bar.
- Hurry (runs lights, faster fare), Stop / Start, Change Destination.
- Arriving: paid from the bank, out, cab released.
- A run-off: 2 stars, the driver flees.
- The wanted refusal line.
- Calling from inside the cab: engaged ("BUSY" after 4 s).
- The phone in the cab: Snapmatic greyed out and its launch voided.
- The skip to Paleto Bay: fades, 8 s in the dark, $1,003 charged, the 48-minute cooldown, the cab wandering off.
- Hailing a wandering cab with E: the hail animation, the cab reserved and stopped.

## Known issues (not checked)

- The first choice of destination puts a first-person player in third person (theirs: the stored view starts at `VEHICLE_ZOOM_LEVEL_MEDIUM`). Left as theirs.

- Two players: sharing a cab, the in-charge passenger, a second player hailing or calling while a cab is busy, ownership migrating mid-ride.
- The driver's lines were seen to play but not listened to.
- The no-money payment.
- `TXM_H03` (no cash when calling).
- The `MPTXI_E1` call-back.
- A cab stuck on the way.
- The flee on foot after damage to the driver or cab.
