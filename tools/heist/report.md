# Heist missions: Rockstar's loader on their files

Written by `python tools/heist/fmmc.py convert --all`. Each mission file from Rockstar's cloud
(`raw/cloud/missions/`) is run through their loader (`PRAISE_MISSON_DATA`) and their saver (`SAVEOUT_DATA`);
`missions/<root id>.json.gz` keeps what the loader filled in (only what differs from the declared starts).

| Mission | Root ID | Peds | Vehicles | Objects | Rules per team | File keys not read |
|---|---|---|---|---|---|---|
| Series A Funding | `7r5AKL5aB0qe9HiDy3nW8w` | 58 | 23 | 4 | 17 / 17 | 85 |
| The Fleeca Job | `33TxqLipLUintwlU_YDzMg` | 35 | 29 | 10 | 11 / 13 | 85 |
| The Humane Labs Raid | `a_hWnpMUz0-7Yd_Rc5pJ4w` | 57 | 25 | 5 | 15 / 15 / 17 | 88 |
| The Pacific Standard Job | `hKSf9RCT8UiaZlykyGrMwg` | 18 | 4 | 11 | 11 / 10 / 6 | 58 |
| The Prison Break | `A6UBSyF61kiveglc58lm2Q` | 58 | 16 | 4 | 17 / 14 / 17 / 14 | 93 |
| Fleeca Job - Kuruma | `V7yEdnL6TEyU3i-U1Rv_pQ` | 29 | 24 | 0 | 6 | 83 |
| Fleeca Job - Scope Out | `hK5OgJk1BkinXGGXghhTMg` | 4 | 2 | 3 | 13 | 52 |
| Humane Raid - Deliver EMP | `v-8OOQYzxE-Zvqj5xO03DQ` | 22 | 12 | 3 | 9 | 52 |
| Humane Raid - EMP | `qRsMyKTHCEaL0qJQJR7JKQ` | 58 | 20 | 0 | 11 | 83 |
| Humane Raid - EMP | `nSWwSwAf3EaHZWsk449lBg` | 58 | 20 | 0 | 11 | 83 |
| Humane Raid - Insurgents | `6k6LOpnf2E-GG38OhjS-TA` | 46 | 23 | 0 | 9 | 83 |
| Humane Raid - Key Codes | `BWsCWtmnvEWXBrprK9hDHA` | 7 | 12 | 4 | 6 / 5 / 5 / 4 | 91 |
| Humane Raid - Key Codes | `CvGcgHoGwUuA_1hEo-f8Hg` | 53 | 18 | 2 | 7 / 7 / 7 / 7 | 61 |
| Humane Raid - Valkyrie | `ciWN4gwmakid4lW-nSllcA` | 55 | 27 | 0 | 8 | 54 |
| Pacific Standard - Bikes | `Y4zpRQDfvkawfFDR1Uxi2A` | 44 | 28 | 0 | 2 | 83 |
| Pacific Standard - Convoy | `Cy2OZSwCt0-mSXY00o4SNw` | 36 | 18 | 0 | 5 | 83 |
| Pacific Standard - Hack | `OiSO3Z0YdkCaEqVHhhkj4Q` | 40 | 15 | 1 | 10 / 13 | 57 |
| Pacific Standard - Signal | `6ClY8ZA_DkuBUdZ_fPn6Rw` | 48 | 26 | 0 | 11 | 84 |
| Pacific Standard - Vans | `zCxFg29teE2ReKGnr0L4Bg` | 4 | 4 | 3 | 4 / 4 | 85 |
| Prison Break - Bus | `oSXhVwaHH0KDOzg0rfIj3Q` | 11 | 5 | 0 | 5 | 83 |
| Prison Break - Plane | `7-w96-PU4kSevhtG5YwUHQ` | 55 | 28 | 4 | 5 / 8 | 56 |
| Prison Break - Station | `QS6WYcjJFk2YxqYDMN8mjQ` | 36 | 11 | 4 | 10 / 8 | 57 |
| Prison Break - Wet Work | `JJ9OzPbPo02eQbaniO8E3g` | 30 | 13 | 5 | 9 / 9 | 55 |
| Prison Break - Wet Work | `opjT3-kJLUOJt16LHNtbUw` | 30 | 13 | 5 | 9 / 9 | 55 |
| Series A - Bikers | `3tYmphlR1ka7IB37wNw45A` | 37 | 23 | 1 | 7 | 82 |
| Series A - Bikers | `kNqG_EaEpUm-F411W5AyIQ` | 37 | 22 | 1 | 7 | 82 |
| Series A - Bikers | `PPnsIR0v2U2COyRbED87gw` | 36 | 23 | 1 | 7 | 82 |
| Series A - Coke | `20Lu41Px20OJMPdZ6wXG3g` | 39 | 8 | 9 | 4 / 4 | 55 |
| Series A - Steal Meth | `Fo168mMjCUCeN_IKmL4VnA` | 50 | 13 | 0 | 4 | 83 |
| Series A - Trash Truck | `-zZdcIxFfU6zmPJyUqu6zw` | 53 | 24 | 12 | 11 / 11 | 85 |
| Series A - Trash Truck | `6UzZkstFeEeCkvs2lrF_6A` | 51 | 22 | 12 | 11 / 11 | 85 |
| Series A - Trash Truck | `NuWMXoqFB0OxtRXY9AEOfQ` | 52 | 23 | 12 | 11 / 11 | 85 |
| Series A - Weed | `z49DSS9db0i_vh6A2e-Q-g` | 58 | 25 | 5 | 11 / 10 / 10 | 88 |

Type mismatches (a native asked for a type the file doesn't hold): 0.
Calls nothing answers (all in their saver: the job page's zone names, the uploader's name): `GET_NAME_OF_ZONE` 2122, `GET_PLAYER_NAME` 33.

## Values their saver writes back differently

| Where | Missions | Why |
|---|---|---|
| `/mission/cuts/bits2[n]` | 10 | their fix for old files whose second cutscene bitset copied the first ("ClearingFilthyCloudData") |
| `/mission/dprop/model[n]` | 2 | a heist-era prop swapped for its PC model on load (CONVERT_SAVED_MODEL_TO_PROP_MODEL) |
| `/mission/gen/num` | 33 | their saver writes the player count plus one for legacy missions (GET_CORRECT_MAX_FOR_UGC); the loaded count is the file's |
| `/mission/gen/numRounds` | 33 | not in the file: rounds start at 1 |
| `/mission/gen/ownerid` | 33 | the uploader's handle, not mission data (their saver writes "0") |
| `/mission/weap/pal` | 33 | the old weapon palette index, converted on load (GET_WEAPONTYPE_FROM_OLD_INDEX) |

**Not explained: 0.**

## File keys the loader leaves alone

Keys of the downloads their loader never reads, or reads and their saver doesn't write back, by why.

| Key | Missions | Why |
|---|---|---|
| `/meta` | 33 | the job page's summary, not mission data |
| `/mission/ddtrig/dbs#` | 4 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/dspk` | 9 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/dspk#` | 13 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/fcsped` | 14 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/fid` | 1 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/mgveh` | 13 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/panim` | 14 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/prerq` | 11 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/prty` | 1 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/tpnt` | 7 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ddtrig/vehtg` | 8 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/dprop/obref` | 33 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/endcon/delpos` | 33 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/endcon/destv#` | 60 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/endcon/mcgbs` | 33 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/endcon/mcpbs` | 33 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/endcon/rpgbs` | 33 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/endcon/swpop#` | 60 | nowhere in their 2022 code |
| `/mission/endcon/swptm#` | 60 | nowhere in their 2022 code |
| `/mission/ene/actv` | 2 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/actv#` | 67 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/agrd#` | 143 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/ags#` | 83 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/agvr#` | 94 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/aht#` | 159 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/avrad` | 20 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/awl#` | 160 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/awlr#` | 99 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/awr#` | 76 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/awt#` | 125 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/ene/ntsk` | 33 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/gen/alttype` | 33 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/gen/area` | 33 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/gen/camp` | 33 | read only for the job's header or playlist, not by the mission loader |
| `/mission/gen/ecebs#` | 660 | nowhere in their 2022 code |
| `/mission/gen/menubs#` | 30 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/gen/min` | 33 | read only for the job's header or playlist, not by the mission loader |
| `/mission/gen/numRounds` | 33 | read only on a branch these missions don't take (GET_GENERAL_DATA) |
| `/mission/gen/ownerid` | 33 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/gen/pvh#` | 528 | nowhere in their 2022 code |
| `/mission/gen/pvp#` | 528 | nowhere in their 2022 code |
| `/mission/gen/rad` | 33 | not read here (the name is read for another part of the file: GET_DIALOGUE_TRIGGER_DATA) |
| `/mission/gen/trainbs` | 33 | nowhere in their 2022 code |
| `/mission/gen/trainep` | 33 | nowhere in their 2022 code |
| `/mission/gen/trainsp` | 33 | nowhere in their 2022 code |
| `/mission/mocap/mcebs#` | 9 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/mocap/pcvid` | 33 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/mocap/pvpdi` | 19 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/mocap/pvpdi#` | 6 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/mocap/pvpds` | 19 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/mocap/pvpds#` | 6 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/mocap/pvpls` | 19 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/mocap/pvpls#` | 6 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/obj/hlt` | 10 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/obj/rsprd` | 33 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/obj/stg` | 33 | only their saver names it: the 2022 loader no longer reads it |
| `/mission/veh/vbs#` | 9 | read; their 2022 saver writes it back in a newer layout, not under this key |
| `/mission/veh/vrrd` | 33 | only their saver names it: the 2022 loader no longer reads it |
