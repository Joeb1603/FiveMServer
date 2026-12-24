# The heists: what is left (parked again 2026-12-24)

Joe, 2026-12-24: "maybe finish up the heists when you can. I'm probably not really going to play them, at least for a while. Just make sure to document in a lot of detail what still needs to be done". So nothing here is a next step until Joe asks. This file is the one list of what is open; how things work is in `CLAUDE.md` (the console, the boards, pay, tools), `ENGINE.md` (the mission engine) and `PLAN.md` (history and decisions). **When something here is done, take it off this list and write what was learnt in `ENGINE.md` or `CLAUDE.md`.**

Contents:
1. Where it stands
2. Every mission: its state
3. If Joe wants to play: try this first
4. Known problems
5. Joe's own play-test reports of 2026-11-28
6. Not built, or knowingly different from Rockstar
7. Built, but never seen working
8. Two real players
9. The bots
10. Picking it up again

## 1. Where it stands

- **All 33 missions of the five 2015 heists are in, plus the Pacific Standard finale's second half** (the getaway, in its police and NOOSE versions): 35 mission files. They start from the TV console in an owned apartment, with the setups' order, fees, pay and Lester's calls.
- **Ported from Rockstar's controller, area by area (2026-12-23 and 24):** markers, blips, routes and objective text; what finishes and fails an objective; gang chases; the enemies (when they come, notice, fight, flee, come back); the rules' other options (guns, clock, police, traffic, weather, music, deliveries); the minigames; the scenes in the middle and at the end; scenery; voice lines and animations; retry and results screens; the Elite Challenges.
- **How it has been tested:** mostly by bots playing whole missions alone, and by one player stepping through objectives. **Nobody has played a whole mission by hand on this code.** Bots know where to go without markers or prompts, so a bots' pass proves that a mission can be finished, not that it looks or plays right.
- **Never literally the same as Online:** much of Rockstar's controller serves other modes or their own online system. What is knowingly different is in section 6.

## 2. Every mission: its state

"Bots" = a run with every role a bot, unless noted on Easy. "Sweep" = one player stepped through every rule with the dev skip and there were no script errors. **All 60 roles were swept on 2026-12-23 (`hudcheck.py`, for PR 17); only 15 of them again on the code of 2026-12-24**, and neither getaway.

| Heist | Mission | Root | Bots, last result | Open |
|---|---|---|---|---|
| Fleeca | Scope Out | `hK5OgJk1BkinXGGXghhTMg` | passed 2026-11-26 (Normal, 10.9 min) | Joe's reports (section 5) |
| Fleeca | Kuruma | `V7yEdnL6TEyU3i-U1Rv_pQ` | passed 2026-12-23 (5.9 min) | third vehicle a deck too low (section 4) |
| Fleeca | The Fleeca Job | `33TxqLipLUintwlU_YDzMg` | passed 2026-12-23 (11.9 min) | |
| Prison Break | Plane | `7-w96-PU4kSevhtG5YwUHQ` | passed 2026-12-23 (9.6 min) | seated enemies (section 4) |
| Prison Break | Bus | `oSXhVwaHH0KDOzg0rfIj3Q` | stuck on 2026-12-23 (ended by hand after 25 min); passed 2026-11-26 on Auto; not run on the last code | aerial escort (section 4) |
| Prison Break | Station | `QS6WYcjJFk2YxqYDMN8mjQ` | passed 2026-12-24 (8.7 min) | Casco lost once (section 4) |
| Prison Break | Wet Work | `opjT3-kJLUOJt16LHNtbUw`, `JJ9OzPbPo02eQbaniO8E3g` | first copy passed 2026-11-26; second failed 2026-12-23 in 2 min | Popov gets away (section 4) |
| Prison Break | The Prison Break | `A6UBSyF61kiveglc58lm2Q` | passed 2026-11-26 (Normal, on Auto) | not played since |
| Humane Labs | Key Codes, part 1 | `BWsCWtmnvEWXBrprK9hDHA` | not run by bots | |
| Humane Labs | Key Codes, part 2 | `CvGcgHoGwUuA_1hEo-f8Hg` | passed 2026-12-24, 4.3 min, no deaths (bots alone) | |
| Humane Labs | Insurgents | `6k6LOpnf2E-GG38OhjS-TA` | not run by bots | |
| Humane Labs | EMP | `nSWwSwAf3EaHZWsk449lBg`, `qRsMyKTHCEaL0qJQJR7JKQ` | bots alone can't: rule 9 needs the jets shot down | a person must fly the Hydra |
| Humane Labs | Valkyrie | `ciWN4gwmakid4lW-nSllcA` | not run by bots | |
| Humane Labs | Deliver EMP | `v-8OOQYzxE-Zvqj5xO03DQ` | bots alone fail at rule 4 of 0-8 (2026-12-24, 5.9 min): the guards raise the alarm (section 4). Not tried with a player | |
| Humane Labs | The Humane Labs Raid | `a_hWnpMUz0-7Yd_Rc5pJ4w` | bots alone don't finish (2026-12-24, four tries): as far as rule 2, the ground team down by parachute and at the door, the Valkyrie still high up (section 4). Nothing past that seen; not tried with a player | |
| Series A | Coke | `20Lu41Px20OJMPdZ6wXG3g` | bots alone don't finish (2026-12-24, stopped after 7 min on the yacht with 3 of its 9 packages taken): section 4. Not tried with a player | |
| Series A | Trash Truck | `-zZdcIxFfU6zmPJyUqu6zw`, `NuWMXoqFB0OxtRXY9AEOfQ`, `6UzZkstFeEeCkvs2lrF_6A` | not run by bots | |
| Series A | Bikers | `3tYmphlR1ka7IB37wNw45A`, `PPnsIR0v2U2COyRbED87gw`, `kNqG_EaEpUm-F411W5AyIQ` | not run by bots | delivery not checked |
| Series A | Weed | `z49DSS9db0i_vh6A2e-Q-g` | bots alone fail on the clock, twice on 2026-12-24 (10.0 and 10.5 min): two of the three trucks arrive, the last bot goes the long way round by the west coast (over -2700,2280) and is still 2.4 km off. A driving fault of the bots; not tried with a player | |
| Series A | Steal Meth | `Fo168mMjCUCeN_IKmL4VnA` | not run by bots | |
| Series A | Series A Funding | `7r5AKL5aB0qe9HiDy3nW8w` | not run in full | |
| Pacific Standard | Vans | `zCxFg29teE2ReKGnr0L4Bg` | not run by bots | |
| Pacific Standard | Signal | `6ClY8ZA_DkuBUdZ_fPn6Rw` | bots alone: passed (20.6 min) and failed on the clock (20.3 min) on 2026-12-24, no deaths in either (section 4); 4 of 7 on the days before | |
| Pacific Standard | Hack | `OiSO3Z0YdkCaEqVHhhkj4Q` | not run by bots | |
| Pacific Standard | Convoy | `Cy2OZSwCt0-mSXY00o4SNw` | bots alone fail, twice on 2026-12-24 (3.4 min each): the truck is lost before it is on the road. Not tried with a player at the wheel | turning the truck (section 4) |
| Pacific Standard | Bikes | `Y4zpRQDfvkawfFDR1Uxi2A` | passed 2026-12-23 (2.3 min) | |
| Pacific Standard | The finale (bank) | `hKSf9RCT8UiaZlykyGrMwg` | passed 2026-12-24, the bank and the getaway in one go (18.9 min, one death), the first time the two were ever joined. Four faults on the way fixed the same day: nobody was sent into the bank, the first scene left the crew outside its locked doors, the bots' cars came into the bank with them, and the run froze as the getaway began | goes on into the getaway |
| Pacific Standard | Getaway, police | `4nyFvNlY70ukS43v0Og9DA` | passed 2026-12-24 (12.5 min with the ending, no deaths) | only ever played by bots |
| Pacific Standard | Getaway, NOOSE | `ubEd4iDWfUKOvdrDieKLaw` | passed 2026-12-24 (16.2 min with the ending, one death); the run before it ran out of time with one hung under its parachute (fixed) | only ever played by bots |

## 3. If Joe wants to play: try this first

One heist by hand, recorded, start to end, is worth more than any further bot run. **The Fleeca Job** is the most tested one: Scope Out, Kuruma, the finale, with a friend or with Bots on. Look for:
1. Is there always a marker, a blip and an objective line for the next thing to do, and do they go when it is done?
2. Do the prompts come where they should (seats, doors, minigames), and no others?
3. Can you skip nothing by accident, and get stuck nowhere?
4. After dying, after a failed run and its retry, and after leaving: is everything back to normal (HUD, minimap, controls, clothes, guns, money, where you stand)?
5. The things of section 5 that he reported in November.

Record it (`tools/fivem/record.py`) and go through the video afterwards, as he asked in November ("Sometime we need to do a recorded playthrough of the heists you can analyse").

## 4. Known problems

- **Prison Break - Bus:** bots alone stop for good at "Take out the aerial escort" (team 0 rule 3), sitting in their vehicles near 1920, 2603 and 1840, 2683 with the helicopter 80-240 m off (2026-12-23). A player shoots it down. Start: why the bots don't get out or fire at an aircraft from their seats (`server/bots.lua`, the kill rule).
- **Prison Break - Wet Work:** bots alone fail within 2 minutes: Popov gets where he is going (`LPEDARV`) while his team's bots are held near the mansion, out of the watching player's sight, who is with the other team at City Hall (5 runs of 5). A run with the player on Popov's side passed in November (`wetwork_mansion.ps1`).
- **Pacific Standard - Signal:** with Avi ashore (rule 9, 540 s from rule 7 on) the bots' car drove to and fro between Paleto Bay (-454, 5845) and the coast road (-990, 5391) four times in the last four minutes, at up to 39 m/s, till the clock ran out. Not looked into; suspects: the way in legs against a clock (`M.legs` in `client/ways.lua`, asked anew at every new intent) and the drop-off being a big area, whose nearest point moves as the car does (`dropPoint` in `server/bots.lua`). The fight with the cops before it took 5 min of the run (one bot 238 s on one spot).
- **The Humane Labs Raid:** told to lower the altitude (rule 2, a ring 81 m up, held 2 min), a bot at the Valkyrie's controls hovers right over it and sinks about 12 m a minute from 640 m, so it never gets there: with a player on the ground team the helicopter that is to cover and fetch them stays up there. Fly it yourself. Wanted: a real way down for a helicopter over its goal (`TaskHeliMission` GOTO in `client/flight.lua` only closes in on the map). The ground bots held still at the door meanwhile, since the watching player was 570 m above them (too far for this game to run them). Fixed on the way that day: the ground bots stayed aboard instead of jumping; one of them took the pilot's seat; the pilot and gunner jumped after them.
- **Humane Raid - Deliver EMP:** after the scene at the gate the way to the bay has to be cleared quietly ("Clear a path to the bay"). Bots don't: all four get into the Insurgent and drive it past the guards, who notice from 25 s on, and 14 s later the run fails as it should (`WAGGROCUST`, by 3527, 3673). Wanted: bots that go ahead on foot with silenced guns there, the driver last.
- **Series A - Coke:** on the yacht (rule 2) the bot with the first three packages fell overboard by -2051, -1047 and swam against the hull under a package it can't reach from the water (-2070, -1023, 3); its mate stood on 'hold' at a package's place on another deck (-2052, -1025) without taking it; the helicopter's two never got out, sent to land at a package inside the yacht (-2084, -1013, 6), and circled. Wanted: a way back aboard by the stern, and the helicopter put down on its pad before its crew look for packages.
- **Pacific Standard - Convoy:** bots circled on the narrow shelf near -115, 4290 turning the truck round until the enemy helicopter destroyed it (2026-12-24, before the bots' new way of driving). With the new driving, the same day: the truck went off the shelf into the river (found under water at -104, 4220, 27) about 85 s after they took it.
- **Prison Break - Station:** once, on 2026-12-23, the Casco was destroyed 16 s after leaving its container. The cause was never found; it didn't happen in nine later runs. The log now says what state a lost vehicle was in.
- **Kuruma setup:** the third vehicle ended a deck lower in the car park in three runs of three.
- **Enemies in vehicles don't drop what they do to fight** (Rockstar's `CancelTasksToCombatPlayers`: 11 peds in Convoy, 9 in Plane, some elsewhere); only those on foot do. Needs Joe's OK, as it makes those missions harder.
- **A crewmate more than about 420 m away reads as not wanted** to the dialogue (`client/dialogue.lua` `watchWanted`) and the bots (`client/bots.lua` `anyoneWanted`): a client knows no wanted level of a player it hasn't got. Fix: send it from the server.
- **Interaction Menu open doesn't stop the focus camera** (R).
- **A held weapon is kept into a second part** where theirs goes back to the one before (`previousMissionWeapon`).
- **pd_phone `calls.lua`** calls `TaskUseMobilePhone(ped, true)` without its last argument (FiveM's wrapper drops it, the game reads 0): see `tools/fivem/dropped.py`. The shops' and the carjack's speech is said without its sync argument for the same reason, and `NetworkFadeInEntity` without its flash one.
- **FiveM's own client crash** ("productId != ProductID::INVALID", after 2-7 hours open) still happens on long batches.

## 5. Joe's own play-test reports of 2026-11-28

His words, from the last time he played ("stoped playtesting the heist there becasue of how buggy it was"). None has been confirmed fixed by him.

| Report | Now |
|---|---|
| "ui for heist screen is weirf and stretched" (the board full screen on the TV console) | **Open.** `pd_heist/client/board.lua` `drawConsole`: no cork board behind it, and its aspect is off |
| "why doers lesters blue dot stay when in the car, and why no weaypoint to the abnk" (Scope Out) | Blips and routes were rewritten to Rockstar's rules in PR 17. **This case wasn't looked at by itself: check it** |
| "bit buggy taking drivers seat from bot, but works. well until it punched me out the drivers seat" | The bots yield the wheel to a player (`yieldWheel`, `client/bots.lua`). **Check with a real F key** |
| "in a heist mission the world should be as if it was the game world of gta online, no buying houses or stuff or using your phone" | Buying is shut off by the wall. **The phone still opens on a run**; some missions need it (Trackify, the photo, the hack) |
| "when you get to the bank on the stakeout the camera is messed up and teh minimap is still there" | Scope Out's scripted looks were redone (camera scenes, the front-seat look seen working). **Check the whole scene once** |
| "When you exit it you are standing on top of your couch" | **Probably open.** `pd_mission/client/wall.lua` puts back the coords noted at the start, which is the sofa seat |
| "Sometime we need to do a recorded playthrough" | **Not done** |

## 6. Not built, or knowingly different from Rockstar

### The console, boards and money (`pd_heist`)
- Changing a member's role or cut on the finale board; outfits; the crew's ready state (everyone shows as ready).
- The heist's intro and the finale's intro cutscenes in the apartment.
- A finale's pay into the heist money of the board.
- The owner disconnecting in the middle of a run: their guest should come out at the building's front door.
- Tunables are their script's defaults, not Online's live values (Pacific on Hard is held at $1.5M).
- RP and job points pages of the results screen: there are no ranks here.

### Rules
- The rules' fake wanted level (`iFakeWantedLevel`), no-helicopter rules, and the one-star difference between Easy and Hard outside the areas that give stars only.
- A dead player comes back near where they fell; the missions' own respawn points are used only in part.
- `iDisabledRestrictedAreasBitSet` 8.
- The rest of what the files set and we don't read is in `coverage.md`, the rows with "no" (326 of them on 2026-12-24). **Most need nothing:** the ones listed for all 35 missions are defaults of other modes (arena, King of the Hill, bomber mode, turf war). Read from the rows that name only a few missions.

### Dialogue
- Lines that wait for witnesses killed in crowd control, the bits about who carries and is wanted, their trip-skip flags; lines go by the local player's wanted level, not the team's.

### Enemies
- `IgnoreProximitySenaryRule`: nothing in their source was found to read it.
- `LGSpawnOnly` 4 (Steal Meth).
- The ped in Pacific's opening scene (`PAC_WIT`) never flees.
- Someone sent on foot turning hostile when no path is found, and pausing while the alarm's timer runs.

### Scenes
- Trevor's Bodhi in the finale of Series A, and Trevor's default clothes and tattoo there.
- `PRI_STA_MCS2` is probably also played in the apartment.
- The weapon wheel's controls in `PAC_FIN_MCS0` and `1`.
- Crates fixed to vehicles show in scenes where theirs are hidden.

### Sound and looks
- `TOGGLE_STRIPPER_AUDIO`, `ciTURN_OFF_PRISON_YARD_AMB`, the labs' `lab_none_dark` light at the EMP.
- Hacking: the others don't see the hacker's phone in their hand; the drill uses the plain bag animations also with armour on.

## 7. Built, but never seen working

Each of these is in the code and passed lint and a review, but nobody has watched it. Ordered by what a player would notice first. To see one: start its mission with `pd_mission:start`, go to the rule with `devSkip` (section 10).

### The Pacific Standard finale as one job
- With a player: past the first scene (a real player was taken into the bank, 2026-12-24; from there on only bots have played it, whole); crowd control's two going to teams of their own; the longer exit scene after a lost crowd.
- The two boxes of armour by the bikes breaking open; the Elite Challenge over both parts; a retry in the second part (starts at its rule 5); pay and progress counted once.

### Dying, retry and the end
- The retry's scene: its wide 10 s cameras, a one-handed gun, unarmed, a female character, after a death, a second retry, Key Codes' second part.
- After a retry: enemies that stay hidden until they fight; scenery built again; peds' own restart places (Funding, ped 27); a burnt gate whole again.
- The results screen for a setup, as leader and as crew; the medals' tally; two members; the Elite Challenge's lines; Lester's call afterwards; failing while in a vehicle.
- The lives counter (red at 0), and the `pool` and `team` lives with more than one player.
- A failed Mors Mutual claim's refund (from the December review, `pd_property`).

### Getting about
- A player riding with a bot in the Casco off the ship; Avi getting out of the boat for a real player; a beached boat put afloat; stopping at an indoor goal.
- The trip skip's new start; the garage route at building 4; a marker at a garage door; Bikers' delivery.
- The mission's roads switching off in an all-player crew, and on again when a bot joins.
- The door opening on its own (forced exits: Coke's third place, Pacific's second); the scene of getting off the bus.
- A player at the controls of a plane a bot parked.

### The HUD
- Vehicle health bars, counters and dots, the clock on rules that hide the HUD, the licence plate's text (Vans), Trackify after its last rewrite, three crew messages, prompts hidden in scenes, Spectate Crew beyond a pass.

### Enemies and people
- Guards: hearing noise and touch, a crash, being wanted, one alerting all, being called by name, watching the nearest player; the prisoner dropping his act; friendly gunfire; people who heard shots.
- Coming back in vehicles: Funding 28 and 38 (heli 16), 39 and 40 (heli 12), The Prison Break 21, Humane 45 and 55, Convoy 26. Fleeing from a drop-off. Fighting their way into position.
- Taking another seat because a body holds theirs; waiting while a player is in their car; hurt while hunting (Wet Work, ped 6); seats on the ground given back.
- Gang chases: where they give up, flee and are tidied away; strength by the mission's size; cars with the new lift.
- Missions' own: Plane 36 and 37, Humane 41 and 42, Scope Out's ped 0, Convoy's car 17, Rashkovsky's grouped tasks, alarmed breakouts.
- Arriving at death (Key Codes, Wet Work); a collected person's behaviour after `351547f`; aircraft's homing rockets (`00a28ab`).

### Minigames and objects
- Edge cases of every minigame (getting hurt, killed or wanted in the middle; two at once); Scope Out's forced failure of the hack; crowd control with nobody afraid, or all.
- The drill with a real mouse (synthetic movement read the same both ways); colours of the drill's, thermite's and lighter's effects.
- Weapon parts on the guns lying about (Bikers); Wet Work's deposition carried by ped 29; a briefcase's look.

### Scenes and sound
- Pacific's opening scene; a far-off player brought in; Hack's seats in the van; Wet Work's ranges; the scenes' casts in general; EMP, Pacific and Humane details; midpoints shared by roles (Coke, Key Codes); Scope Out begun from a second building.
- Radio off and on again, cars mended, the Velum's gear, the pass sound once only, chimes on arrival and pick-up, flares, sirens, searchlights, the EMP's hum, a boot opening, vehicles shut to one team, alarms by ear.
- The crashing plane, traffic density, phone poses, the ready stance with one hand, idling after 60 s, taking cover by EMP 13, Station 28 and Rashkovsky.
- Scenery: a rocket hitting it, underwater flares, how it is cleaned up, zones, cover points, rooms of objects.
- Lester's and the clerks' other lines: a second and third visit, at gunpoint.
- `pd_core`: the loading spinner at a first join (`client/spawn.lua`, `0b4f025`).

## 8. Two real players

The rules run on the server and each client plays its own part, but on the code of 2026-12-24 **no mission has been played with two real players**. The last two-player runs were on 2026-11-20 and 21 (Fleeca) and 2026-12-22 and 23 (single checks from the review). Most likely to break:
1. An enemy passing from one game to the other in the middle of something: just alarmed, seated, roping down, escorting, being collected.
2. Both starting a cutscene together, everybody visible in it, and controls back for both.
3. One dead, spectating or far away when an objective finishes, a scene starts or the run ends.
4. Whole-team places and needed vehicles with one of the two missing.
5. Minigames with a role each: the Humane Labs' two card readers, the bank's crowd and thermite.
6. The leader leaving; the retry vote; the skip vote; both paid once.

How: `FiveM.exe -cl2 fivem://connect/localhost:30120` once the first copy is in; `devexec --target 2` for the second. Close the second first.

## 9. The bots

They matter to a player: with Bots on, a crew's empty roles are theirs, and a slow one can lose a mission with a clock. On the police getaway the last of them got into the dinghy with about a minute left on the clock.
- **They never attack an aircraft with one of ours,** only get away: the EMP setup needs a person in the Hydra.
- **Far from every player they don't drive or walk,** they are moved along; so a bots' run says little about places no player was near. In the police getaway's pass nobody was seen to jump: two were moved down off-screen, one stood at the cliff's edge for some 25 s and was then put in the boat, and one fell from the trail, went under the map (z -149) and was put back by the water. In the NOOSE one a bot did jump and glide down (by the position log, not seen on screen), landed 300 m short and walked.
- **Driving:** GTA knows only the roads near the player. Against a clock the whole way's roads are loaded and the way is given a kilometre at a time (`client/ways.lua`). At first a bot may stand by a place for 12 s (clock) or 60 s (none) if enemies hold it.
- **Every drive that wedged so far was fixed for its own place** (yards, hairpins, shelves, ramps). New places will wedge again: find them with the position log and `botrun`'s "longest still".
- **A bot can't lead,** and shows no drill scenes of its own.

## 10. Picking it up again

**Read first:** `tools/heist/CLAUDE.md`, then the part of `ENGINE.md` in question, and `tools/fivem/CLAUDE.md` before testing in the game.

| To do | How |
|---|---|
| Play a mission with bots alone | `python -u tools/heist/drive.py botrun ROOT --repeat 1 --difficulty easy --minutes 30`, standing outside, not in an apartment. Journal in `botrun/` (gitignored). `botrun.md` is rewritten: don't commit it by accident |
| Step one player through every rule of a role, with what the HUD shows | `python tools/heist/hudcheck.py ROOT:TEAM`. Without arguments all 60: about an hour or more. Never beside a botrun |
| Start one by hand | server: `exports.pd_mission:start(root, {src}, {difficulty = 'easy', teams = {[src] = 0}, bots = 'fill'})`; `devSkip(src, team)`, `devState(src)`, `devEnd(src)` |
| Load changed code | `refresh`, `restart pd_mission`, `ensure pd_heist` through `rcon.py`, one command a call, with no run going. Then look for "Failed to load script" in the client's log |
| Change what the missions say | `tools/heist/build.py` makes `pd_mission/data/`; then `python -I tools/heist/coverage.py` |
| See what Rockstar does | `python tools/clothing/where.py NAME --body`; their controller is `FM_Mission_Controller_*.sch`. The 2015 heists take the branch that is not `IS_CONTENT_IN_OR_AFTER_DLC(ciDLC_CASINO_HEIST)` |

**A good order,** if it is ever wanted "done":
1. Joe plays Fleeca by hand, recorded; fix what he finds (sections 3 and 5).
2. Two players through Fleeca and one setup of each other heist (section 8).
3. The role sweep of the 45 roles and the two getaways not swept on the last code.
4. The missions bots never finished or never ran (section 2), then section 4.
5. Section 7 as the missions come up, section 6 only what Joe misses.

**Don't trip over:**
- Lua allows 200 local names at the top of a file; `client/bots.lua` is near it, and a file over it simply isn't there. Lint says so. New bot code goes in a file of its own.
- FiveM's wrappers drop some natives' last argument (`tools/fivem/dropped.py`).
- A whole number given to a float parameter arrives as 0.
- Test results here belong to the code of their day: check the date before relying on one.
