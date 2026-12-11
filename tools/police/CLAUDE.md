# How GTA's police really work (tools/police)

Read from the game's data files and Rockstar's engine source on 2026-12-10, for Joe's question: "whats the best way to balance to stop the game pulling cars out its ass conviniently infront of where you are driving, but also not make it too easy. make it more realistic. maybe make the pursuit ai better." Groundwork for `ROADMAP.md` section 2 (the police rework); nothing built.

FiveM is a network game (`NetworkIsGameInProgress` true, checked 2026-12-10), so Online's (multiplayer) values and code paths are the ones that apply.

## The files

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools/fivem/gamefile.ps1 -Extract "update\update.rpf\common\data\dispatch.meta,update\update.rpf\x64\data\tune\dispatchtuning.ymt,update\update.rpf\x64\data\tune\wantedtuning.ymt" -Xml -Out tools/police/raw
```

`raw/` is gitignored (Rockstar's files).

- **`dispatch.meta`** holds:
  - first-spawn delays per zone response (`LawSpawnDelayMin/Max`: SLOW 20-30 s, MEDIUM and FAST 10-20 s; `tools/zones` gives each zone's response);
  - order distances (a unit drops its order beyond 350 m in a vehicle, 200 m on foot);
  - wanted thresholds;
  - the multiplayer wanted radius (217 / 341 / 450 / 645 / 1275 m for levels 1-5);
  - `MultiplayerHiddenEvasionTimes` (30 / 37.5 / 40.5 / 50.6 / 74.25 s unseen to lose levels 1-5);
  - the vehicle sets (`police3` + `S_M_Y_Cop_01` in the city, `SHERIFF` in the county, `crusader` and marines at the army base, `fbi2` SWAT, `polmav`, roadblock cones, the `policet` spike strip);
  - the response per level.

  **Response per level** (peds to spawn, per service; a police car costs 2):

  | Level | Response |
  |---|---|
  | 1 | Cars: 4 peds (2 cars). Boats: 3 |
  | 2 | Cars: 6. Boats: 3 |
  | 3 | Cars: 8. Heli: 3. Roadblocks: 2 (cars, spike strip). Boats: 6 |
  | 4 | Cars: 6. SWAT cars: 6. Heli: 3. SWAT heli: 5. Roadblocks: 4 (adds the riot van). Boats: 6 |
  | 5 | As level 4, boats 9 |
- **`dispatchtuning.ymt`**:
  - `IdealSpawnDistance` 250;
  - `MinDotForInFront` 0.707 (45°);
  - `MinSpeedToBeConsideredEscapingInVehicle` 10 m/s;
  - view checks only within `MaxDistanceFromCameraForViewportChecks` 125 (150 in the engine default);
  - the search helpers' radius over time (in a car: 100 m shrinking to 15 m over 60 s, at 20 m/s);
  - eight "enclosed search regions" and one blocking area (Mount Chiliad);
  - a heli every 30 s at most, none for 30 s after one is destroyed.
- **`wantedtuning.ymt`**: a difficulty value per level (0.1 at level 1 up to 0.75 at level 5, plus distance) that scales:
  - spawn scoring weights (distance, direction, randomness);
  - the ideal distance (350 down to 300 m);
  - `ChancesToForceWaitInFront` (25% up to 75%);
  - the despawn thresholds;
  - cop senses (60 m on foot, 90 m in a car, 150 m in a heli; identification 20 / 90 / 150 m);
  - accuracy: cops 0.12-0.24 on foot, 0.06-0.12 in a car, 0.03-0.06 in a heli; SWAT a little higher;
  - shoot rates;
  - the car speed modifier (0.5 up to 1).
- **`police_station_0N_carpark.ywr`** (6 files) are routes into station car parks, for Online's Import/Export drop-off cutscenes. They are not used by dispatch.

## The engine (paths under `stuff-for-claude/GTAV Source/src/dev_ng/game/`)

**Where cops come from.**
1. **Recruiting existing cops first:** `CDispatchService::ManageResourcesForIncidents` (Dispatch/DispatchServices.cpp:1592) calls `FindFreeResources` (1244). That takes random cops on foot or in cars already in the world before anything is spawned.
2. **Spawning on road nodes:** `CDispatchAdvancedSpawnHelper` (Dispatch/DispatchHelpers.cpp).
   - It works from a "dispatch node" (the car node nearest the incident) and probes one of 16 directions a frame, at the ideal distance along the road (`FindNodeInDirection`; it may travel ×3).
   - `ScoreSpawnPoints` (1744) weighs distance from other units, **direction (the player's heading, when they drive faster than 10 m/s)** and randomness.
   - `CanSpawnAtPosition` (234) rejects a point that is on screen within 150 m of the camera, visible to any remote player, or inside a blocking area. **Beyond 150 m nothing checks the view.**
3. **"Wait in front":** `SpawnVehicleInFront` (592) follows the road ahead along the player's velocity and spawns a car pulled over at the roadside, or already cruising (10% each; cruising 25% on a highway, 60% above 7.5 m/s). It forces one with `ChancesToForceWaitInFront`. This is the most visible "out of thin air".
4. **Recycling:** `MarkDispatchVehiclesForDespawn` (1595) deletes off-screen chasers that lag behind (over 250 m) or clump together. Order distances shrink behind a fast player "so new ones spawn in front" (`GetIsEntityValidForOrder`, DispatchServices.cpp:703).
5. **The heli:** `CHeli::FindSpawnCoordinatesForHeli` (Vehicles/Heli.cpp:4092) spawns it 250 m out at a random angle, 40 m up, off screen.

**Counts.** Hard caps per level in `CWanted::UpdateWantedLevel` (Wanted.cpp:1124). Cars / cops / roadblock chance:

| Level | Cars | Cops | Roadblock chance |
|---|---|---|---|
| 1 | 1 | 1 | 0% |
| 2 | 2 | 3 | 0% |
| 3 | 2 | 4 | 12% |
| 4 | 2 | 6 | 18% |
| 5 | 3 | 10 | 30% |

Map-wide caps: 12 cars, 3 helis. A spawn attempt every 2 s × the difficulty modifier. Nearby players share the highest level's budget and take turns spawning (Incidents.cpp:492, 1010).

**The chase.** Orders run in `CTaskPoliceOrderResponse` (task/Service/Police/TaskPolicePatrol.cpp):
- the unit drives to the dispatch point with the siren on;
- a waiting car sits pulled over for up to 60 s, or cruises and matches the target's speed;
- the order hands over to combat.

The car chase is `CTaskVehicleChase` (task/Combat/Subtasks/TaskVehicleChase.cpp):
- **States:** close the distance, pursue at 15 m, then an aggressive move: ram (weight 2), block, PIT (spin out) or pull alongside (1 each).
- **Conditions for a move:** within 25 m, lined up, the target steering straight, after a 3-5 s random delay. Never against big vehicles.
- **Rubber-banding:** "cheat power" up to 10× in Online, though not while pursuing.
- **Driving:** may use oncoming lanes and switched-off nodes. It goes off-road only with the combat flag `BF_AllowedToAvoidOffroadDuringVehicleChase`.
- `VehicleChaseDirector.cpp` spreads several chasers (not read).

**Losing them.**
- **Being seen:** cops seeing the player report it (`CWanted::ReportPoliceSpottingPlayer`, Wanted.cpp:2958), which resets the hidden-evasion timer and marks the car hot.
  - In a car the police don't know, the player is only spotted within 20 m (Peds/PedGeometryAnalyser.cpp:4433). The same holds hidden in a bush.
  - Fast driving seen for over 10 s at level 1 raises it to level 2.
- **Losing the level:** it clears after the hidden evasion time unseen. Radius evasion is off.
- **The search cheats** (`UpdateCurrentSearchAreas`, DispatchServices.cpp:165):
  - every frame the search centre creeps toward the player's real position;
  - every 2 s in a car there is a 70% chance it is thrown 15-450 m ahead along the player's heading.
- **Search points** are random inside a radius that shrinks from 100 m to 15 m. The units don't cover exits or junctions.

**Stations.** The engine has none. Units come only from recruited cops or road-node spawns.

## The knobs (natives; check each exists in FiveM with `devexec 'return type(Name)'` before use)

- **Creation:**
  - `BLOCK_DISPATCH_SERVICE_RESOURCE_CREATION(service, true)` stops the engine creating units, while recruiting existing cops still works.
  - `ENABLE_DISPATCH_SERVICE` turns a service off entirely.
- **Where spawns go:**
  - `SET_DISPATCH_SPAWN_LOCATION` / `RESET_DISPATCH_SPAWN_LOCATION` moves the dispatch node (to a station, say).
  - `SET_DISPATCH_IDEAL_SPAWN_DISTANCE` / reset.
  - `ADD_DISPATCH_SPAWN_ANGLED_BLOCKING_AREA` / `SPHERE`, `REMOVE_` / `RESET_DISPATCH_SPAWN_BLOCKING_AREAS` (up to 10).
- **How often:** `SET_DISPATCH_TIME_BETWEEN_SPAWN_ATTEMPTS(_MULTIPLIER)`.
- **How many:** `SET_WANTED_RESPONSE_NUM_PEDS_TO_SPAWN`.
- **Ambient cops:** `SET_CREATE_RANDOM_COPS` (`_ON_SCENARIOS`, `_NOT_ON_SCENARIOS`).
- **Losing the level:** `SET_WANTED_LEVEL_HIDDEN_ESCAPE_TIME`, `SET_WANTED_LEVEL_DIFFICULTY`, `SUPPRESS_LOSING_WANTED_LEVEL_IF_HIDDEN_THIS_FRAME`, `FORCE_START_HIDDEN_EVASION`, `REPORT_POLICE_SPOTTED_PLAYER`, `SET_PLAYER_WANTED_CENTRE_POSITION`.
- **The chase:**
  - `TASK_VEHICLE_CHASE`;
  - `SET_TASK_VEHICLE_CHASE_BEHAVIOR_FLAG` (can't block / ram / spin out / pull alongside, continuous ram);
  - `SET_TASK_VEHICLE_CHASE_IDEAL_PURSUIT_DISTANCE`;
  - `SET_DRIVER_ABILITY`, `SET_DRIVER_AGGRESSIVENESS`;
  - `SET_PED_COMBAT_ATTRIBUTES` (off-road, navmesh).
- **Hard-coded:** the 10% / 10% / 60% pulled-over and cruising chances have no native. Only `ChancesToForceWaitInFront` (data) or blocking creation avoids them.

## The plan this points to (my suggestion, 2026-12-10; Joe to agree)

**Stop the conjuring:**
- Block the engine's creation of police cars, roadblocks and helis.
- Keep its recruiting of cops already in the world.
- Units come from:
  - **patrols:** the simulated patrol list of section 2, made real by turning an out-of-view traffic car into the patrol car near players;
  - **the nearest station:** cars leave its car park after the zone's own delay (10-30 s);
  - **helis from helipads** (Mission Row's roof, Vespucci, Sandy Shores).
- Nothing appears ahead of the player that didn't drive there.

**Keep it hard through realism, not cheating:**
- **More patrols where it matters:** patrol density per zone from the zone layer: dense downtown and in rich areas, sparse in the county.
- **Radio:** every unit learns the case's vehicle description at once. Patrols already near the escape route head for it, and the nearest ones cut across to junctions ahead on the road graph (containment) instead of being spawned there.
- **The heli as the eye from 3 stars:** while it sees you, units are steered to you. Breaking its line of sight (tunnels, car parks, under bridges) is the real way out.
- **Last seen, not real position:** searches start from the last seen position and grow over time with the direction of travel, never from the player's real position. The level is lost after a long unseen search (minutes at high levels, not Online's 30-74 s).
- **Recognisable cars:** a hot car stays recognisable (ANPR, damage, Joe's crash damage), so swapping cars matters.

**Better pursuit:**
- **Driving:** keep `CTaskVehicleChase`, with off-road allowed and cheat power kept low or off.
- **Escalation per level:** at 1-2 stars follow and box in only; PIT and ramming from 3; roadblocks are real units that drove to a junction ahead.
- **Roles:** one car pursues, the others intercept on parallel roads, through our own coordinator on the server.

**The dials to balance by feel:** patrol counts per zone, station delay, how far radio pulls units, heli availability, search length. Each is one number, so too easy or too hard is a tuning pass, not a rewrite.
