# Map zones, population and gangs (tools/zones)

What GTA's own files say about its map zones: the named areas, how rich or poor each is, how fast and by whom the police respond, who walks the streets at each hour, and where gang members hang out. Built on 2026-12-10, when Joe asked for the zones on a map while thinking about a zone layer for gang turf, rich and poor areas and police dispatch (`ROADMAP.md` section 2, "The zone layer"; `FUTURE.md`, "A living world"). Nothing in the game uses this yet: it is the groundwork.

The maps are in `maps/` (open them to see it all at once):

| Map | Shows |
|---|---|
| `zones_names.png`, `zones_names_city.png` | Every named zone (93), whole map and Los Santos, over the road network |
| `zones_wealth.png` | Each zone's scumminess, Posh to Scum |
| `zones_police.png` | Who answers (city police, county sheriff, army) and how fast |
| `gangs_zones.png` | Zones whose street population has gang members: story mode's setup next to Online's |
| `gangs_spots.png`, `gangs_spots_city.png` | The 1,165 hand-placed gang scenario points, by gang and by story mode / Online |

## Files and how to rebuild

Every input is a game file read through CodeWalker (`tools/fivem/gamefile.ps1`); `raw/` is gitignored (Rockstar's files), `data/` and `maps/` are ours and committed.

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools/zones/fetch.ps1   # ~2 min: raw/ from the Legacy install
python tools/zones/ganggroups.py   # data/ganggroups.json: every gang ped group and its models
python tools/zones/gangs.py        # data/gangs.json: each zone box's two schedules, each schedule's gang share
python tools/zones/gangpoints.py   # data/gangpoints.json: every gang scenario point
python tools/zones/render.py       # maps/zones_*.png
python tools/zones/render_gangs.py # maps/gangs_*.png
```

- `fetch.ps1`: `popzone.ipl`, `mapzones.xml`, `popcycle.dat`, `ambientpedmodelsets.meta`, `scenarios.meta`, `zonebind.ymt` and `popgroups.ymt` (as CodeWalker's XML too), the 62 scenario point files (`levels\gta5\scenario\*.ymt`, as XML in `raw/scen/`), the road nodes (`roads.ps1`: every path node of the 274 `nodes*.ynd` as points; their links don't resolve when the files are read one by one) and the zones' display names (`gametext.ps1` on popzone's label column).
- `tools/fivem/snippets/popschedule_probe.lua`: asks the running game which schedule, zone and scumminess it uses at some points (`POINTS = {{x, y, z}, ...}`), and with `PEDS=true` counts the peds within 80 m by model.

## What the files say

**Zones (`popzone.ipl`, update.rpf's copy).** 1,321 axis-aligned boxes (id, min and max corner, text label, a 0/1 flag set only on Chamberlain Hills), 93 labels. A named area is many boxes; boxes overlap, and the maps draw the smallest on top (assumed to be how the game picks; not checked). 92 labels have text in the game; `BANHAMCA` (a sliver of Banham Canyon) has none. `mapzones.xml` is something else: a few hand-drawn hulls (`Terr1`...), unused here.

**Each box's settings (`zonebind.ymt`, keyed by the box id):**
- `spName` / `mpName`: the population schedule in story mode and in Online (a name or a hash of one; 1,305 of 1,310 boxes differ between the two). One hash, `7D143EDB`, matches no schedule.
- `scumminessLevel`: POSH, NICE, ABOVE_AVERAGE, BELOW_AVERAGE, CRAP, SCUM (`GET_ZONE_SCUMMINESS`). Odd in places: Pillbox Hill, Legion Square and Mission Row are SCUM; most of the countryside is BELOW_AVERAGE.
- `lawResponseTime`: only MEDIUM (746 boxes, the city) and SLOW (564, the county); no FAST anywhere. `lawResponseType`: DEFAULT (city police, 433), COUNTRYSIDE (sheriff, 855), ARMY_BASE (Fort Zancudo, 22).
- `specialZoneAttribute`: AIRPORT on 21 boxes. `mpGangTerritoryIndex`: -1 everywhere (Online's gang territory slot is unused).
- Also dirt on peds and cars, the vfx region, the plants texture set.

**Who walks the streets (`popcycle.dat`).** 116 schedules, each with 12 two-hour rows: max ambient and scenario peds, cars, parked cars, the % of cop cars and cop peds, then a weighted mix of ped groups and car groups. Davis's story-mode row is 40% Davis civilians, 50% Davis gang, 10% tramps; Banning's tramps go from 40% at night to 20% by day. Groups are lists of ped models in `popgroups.ymt` (lower-case names; flags `POPGROUP_IS_GANG`, `AMBIENT`, `SCENARIO`).

**FiveM uses Online's schedules** (checked in the game 2026-12-10, `popschedule_probe.lua`): Davis and Rancho both answered schedule 77, `NET_DOWN_TOWN` (story mode's would be 11 and 49); `NetworkIsGameInProgress` is true. In Grove Street there were 8 Ballas (`g_m_y_ballaorig_01`, `g_m_y_ballaeast_01`: scenario points) among South Central civilians.

**Gangs on the streets, by zone (`data/gangs.json`):**

| Zone | Story mode | Online (what we get) |
|---|---|---|
| Davis | `davis_gang`: Ballas, 10-50% of peds | none |
| Rancho | `rancho_gang`: Vagos, 10-50% | none |
| Strawberry, Chamberlain Hills | `strawberry_gang`, `chamberlain_gang`: Families (+ street punks), 10-50% | none |
| Murrieta Heights (+ one El Burro box) | `murrieta_gang`: Marabunta (`g_m_y_salvagoon`), up to 30% | none |
| Stab City | `gang_biker`: Lost MC, 30% | `NET_SLAB`, 40% |
| Two small East Vinewood boxes | none | `NET_LOST_GANG`, 50-60% |

Online also has `NET_FAMILIES_GANG` and `NET_VAGOS_GANG` (50-60% gang) that no box uses: for its scripts to switch on, presumably (not found in our source copy). Little Seoul's group is scenario-only.

**Hand-placed gang points (`data/gangpoints.json`).** Scenario point files hold every point a designer placed: type (hang out, smoke, drink, deal drugs, drive...), a ped model set (`PedModelSetNames`, an ambient model set or a popgroup), hours, and `uAvailableInMpSp` (read as 0 both, 1 story mode only, 2 Online only). Points whose set is a gang's: Vagos 465, Lost MC 316, Ballas 235, Families 55, Armenians 39, Marabunta 39, Koreans 16 (628 both modes, 143 story only, 394 Online only). The Ballas crowd Grove Street (Davis Megamall's file); Online adds Lost MC and Vagos across the city, Paleto Bay and Sandy Shores; the Del Perro Beach loop is a Lost MC riding route.

## What a zone layer could use (ideas; Joe decides)

- **Reading:** `GET_ZONE_AT_COORDS`, `GET_ZONE_POPSCHEDULE` (returns the schedule index in `popcycle.dat`'s order), `GET_ZONE_SCUMMINESS`, `GetNameOfZone`; or our own copy of the boxes from these files (no client needed).
- **Changing who spawns:** `OVERRIDE_POPSCHEDULE_GROUPS(schedule, group, percent)` / `CLEAR_POPSCHEDULE_OVERRIDE` and `OVERRIDE_POPSCHEDULE_VEHICLE_MODEL` (Rockstar's `AM_IMP_EXP.sc` uses the vehicle one on the rich schedules). That could bring story mode's gang streets back (Ballas in Davis, Vagos in Rancho) or move a gang into turf it took. Untried. Streaming replacement `popgroups` / scenario files is the heavier option.
- **Police:** response speed and responder per zone are already in `zonebind` (city / county / army, medium / slow); scumminess could weigh witness behaviour and patrol density.

## Gotchas

- `ambientpedmodelsets.meta` items are `<Item type="CAmbientModelSet">`: a regex on `<Item>` finds none.
- `zonebind`'s schedule names come either as `hash_XXXXXXXX` or as a plain lower-case name; match both case-blind.
- Point and set names in the scenario files are hashes; name them with joaat over candidate lists (the scripts do).
