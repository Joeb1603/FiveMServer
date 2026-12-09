# Taxis (Downtown Cab Co.): what Rockstar's are, and the port

Joe, 2026-11-28: "would be cool if you see the mechanic get out the vehicle and call a taxi. actually, are taxis implemented? They should be, as an exact clone of singleplayer or multplayer". Not built yet. This is the survey of both versions in their source (`stuff-for-claude/GTAV Source/script/dev_ng`, 2026-12-09), to pick one.

## The two versions

| | Story mode | GTA Online |
|---|---|---|
| Scripts | `singleplayer/scripts/Ambient/Misc/taxiLauncher.sc` (3,672 lines: the call, hailing, the cab coming, getting in), `taxiService.sc` (6,205: the ride); shared `singleplayer/include/private/Ambient/taxi_functions.sch` (3,981) | `multiplayer/scripts/modes/freemode/Ambient/AM_TAXI.sc` (8,337, from Online's launch; host/client, up to 8 cabs), sharing `taxi_functions.sch`; airport ranks in `NET_TAXI.sch` |
| Call | Contacts > Downtown Cab Co.: a 3-line call (`TAXISAU`: the player's line per character, the dispatcher `TX_2`, `TX_3`), or the decline `TX_2A` (a cab already coming, airborne, over 50 m from a road, restricted area) | `MPTXIAU` `MPTXI_P1`; refusals `MPTXI_N1-4` or engaged (no free cab, wanted, on a mission, moving 6 m/s+, in a property, far from a road, one already booked); `TXM_H03` with no cash |
| The cab coming | After 10 s at least: `TAXI` with an `A_M_Y_STLAT_01` driver, taxi light on, spawned unseen 20-300 m out on a road node (hand-placed spots for awkward places), drives over (speed 12), pulls over, horn 2.5 s, a blip flashing 10 s | The same models and approach; the calling player's game finds the spot, the host makes it |
| Hailing | Any traffic `TAXI` within 35 m: "Press E to hail a Taxi" (`TXM_H01`), the hail animation and shout, the hint camera on it 4 s; the driver waves and pulls over, or the player gives up (`FORGET_IT`) if it has a fare | Only its own cabs, cruising after a drop-off, within 20 m (traffic taxis can't be hailed) |
| Getting in | Hold F for the back seat (`TX_H02`; the engine's rear-passenger flag 251 on the driver), F tapped jacks him | The same |
| Choosing where | The meter prop in the cab (`Prop_TAXI_METER_2`, scaleform `taxi_display` on its screen), an interior camera on it, a list of up to 40 destinations from the map's blips (waypoint first), their button bar: Exit, Change destination, Select, Stop/Start, Hurry, Skip | The same meter, camera and buttons; the list from Online's blips (shops, garages, apartments...) |
| The drive | Speed 12, careful (stops at lights and for peds); Hurry: 25, swerving, through lights, fare rate doubled; the driver leans over to the meter | The same flags; Hurry ×1.5 fare |
| Fare | +$0.22 every 5 s and every 50 m, rounded up, no base fare; from the bank when you get out; free if you own the Taxi Lot | +$1.20 every 10 s and every 50 m, ×1.5 hurrying, capped at $5,000; cash; not paying: 2 stars max and `TXI_HWRUN` / `TXI_HNMON` |
| Skip | Any destination 50 m+ away: the cost (distance × fare rate × a markup) added to the fare; fade out 250 ms with the world muted, the cab moved there, the area loaded and filled with traffic, fade in; the clock goes forward (distance / 100 minutes) | Next-gen only (Dec 2022): only to 10 fixed points (LSIA, Del Perro Pier, Observatory, Terminal, Legion Square, Chumash, Tongva Hills, Sandy Shores, Grapeseed, Paleto Bay), $1,000 + fare paid first, one every 48 minutes; fade, the cab parked out of sight, 8 s to stream, fade in. No time passes |
| Trouble | Any wanted level, the driver or cab hurt, stuck, a shot or explosive nearby: the ride ends, the driver flees; jumping out moving or no money: 1 star | The same except a wanted level doesn't end the ride |
| Speech | Driver contexts `TAXID_WHERE_TO`, `BEGIN_JOURNEY`, `BANTER` (after 68 s), `ARRIVE_AT_DEST`, `CLOSE_AS_POSS`, `GET_OUT_EARLY`, `RUN_AWAY`, `NO_MONEY`...; the player names the zone (`LOCATION_*`) and asks for radio stations | `TAXI_D_*` contexts and `MPTXIAU` lines (no player voice) |

Not natives (their own script procs, ours to write): the phone call (`IS_CALLING_CONTACT`, their conversation procs: through pd_phone as the Mechanic's call is), the context prompt, the button bar, the bank debit. Story-mode-only parts that wouldn't apply here: the three characters' voices and stats, switching, drop-offs at mission and minigame triggers, the Taxi Lot discount; its clock skip would fight the server's synced time.

## Size

Both are big: about 10,000 lines (story) and 8,800 (Online) of script, 160-200 procs. Online's is about 40% network bookkeeping that becomes a small server part here; story mode's is about half character / mission material that drops out. A faithful port of either is medium-to-large: roughly 1,500-2,500 lines of Lua and a server part (the fare and cash, who has which cab), plus a build step for their destination list and lines. The hard parts: the road-node pickup and drop-off search with its special cases, the meter's render target and scaleform, the interior camera and minimap, the call's conversation, and many state changes to play-test.

## Afterwards

The Mechanic walking off to a taxi after a delivery (Joe's idea) comes once the taxi works.
