# GTA Online's phone and web browser (`pd_phone`), with story mode's phone in the hand

## Context

Joe wanted the stock phone gone and GTA Online's own phone in its place: the iFruit on screen, its home screen, apps and sounds, and a working internet browser whose sites look and behave like Online's, all the way to the final "buy" click, which ends on an error page. The apps don't need to do anything yet. On top of Online, the character takes the phone out and looks at it, as in story mode.

The stock phone (npwd 3.15 with `qbx_npwd` and two apps) was still starting on every boot; it only looked gone because it needed a `phone` item nobody gets.

Both the phone and the browser are the game's own movies (`cellphone_ifruit`, `web_browser`), and every website, with its vehicle pages, property pages and confirm / success / error pages, lives inside the game's site movies. Rockstar's script only fills in prices and listings and reacts to page changes. So "exactly like Online" means driving those movies exactly as their scripts do: their behaviour is followed in Lua, and what their code sends the movies is recorded by running it in our interpreter (`tools/clothing/rscript.py`), as the shops' data is. Nothing is copied.

## Decisions

| Topic | Decision |
|---|---|
| Phone in the hand | Story mode's: the ped's phone flags stay off, so the game plays the texting animation; story mode's first-person rule hides the screen phone and uses the phone in the hand. Everything else is Online's. The one deliberate difference (Joe) |
| Snapmatic | Working viewfinder (Joe): their landscape turn, rear and selfie camera, filters, the game's zoom, their buttons. A photo flashes and plays the shutter; nothing is saved |
| Apps with data | Open to their empty screens; only Settings works |
| Settings | Per character in qbx metadata `pd_phone`, written by the server after checking each value against their lists |
| Website prices | Online's own (Joe), tunable defaults, everything unlocked. Cars newer than their script: made-up prices (Joe: "just make it up for now"), `MADE_UP` in `phonerules.py` |
| Buying on the web | Every purchase ends on that site's own failure page with their "can't buy right now" reason. No money moves |
| Browsing | As theirs: the phone goes away and the browser is full screen |
| npwd | Removed with `qbx_npwd` and both apps (Joe). Mails wait for the Email app; the `npwd_*` tables stay |
| Language | Lua only (no NativeUI) |

## Status (2026-11-16)

Built and checked in game (one client, driven by the dev hooks; screenshots in `tools/phone/audit/`, gitignored):

- **M0:** both movies work in FiveM (iFruit on the render target, the ped holding the phone, the in-hand phone in first person; `web_browser` with Online's skin, clicks, the page ID natives, a site's own error page).
- **M1:** npwd, `qbx_npwd` and `[npwd-apps]` removed (local copies in `backups/removed-resources/`); `server.cfg` / `.example`; test menu entries (`phone`, `dealer`, `scrapyard`).
- **M2:** `rockstar.py` (phone: home screen, app screens, settings table and every settings screen; web: every vehicle site's prices, purchase / error / confirm pages and failure path, the property sites' listings and every property kind's failure, Eyefind), `dump.py vehicles|labels`, `build.py` + `phonerules.py`, `report.md`. The interpreter learned five things (see CLAUDE.md); the other tools' answers were re-run and are unchanged.
- **M3:** the phone: takeout and put away with their movement and sounds, the home screen and navigation, the in-hand phone (third and first person), every app's empty screen, Settings (theme Gray applied and saved, checked in the DB).
- **M3b:** Snapmatic: landscape, the viewfinder with their buttons, selfie mode, filters, the shot, back to the home screen.
- **M4:** the browser: Eyefind with their weather / zone / day / news / adverts; Legendary Motorsport with Online's prices; a whole purchase (Zeno, red, Order) ending on Legendary's own "Purchase Failed" page; Dynasty 8's listing (86 properties, map pins, prices); close and controls back.

- **Follow-up (same day):** cars newer than their script get made-up prices (Legendary's Featured tab: Pipistrello, Coquette D1, Euros X32...; buying the Pipistrello fails like any other car). Dynasty 8's custom apartments work: the interiors page and "Purchase Property" were always the movie's own; the dev click was too quick for its hover (it now waits 250 ms, presses, and releases 150 ms later). Eclipse Towers Penthouse 3, Moody, Purchase Property → Dynasty 8's "Purchase Failed" page.

Left out or not done:

- The Executive and Foreclosures purchases follow their triggers but weren't clicked through.
- Real prices for the newer cars: reading the site movies (FUTURE.md) would say which page is which car.
- The Eyefind email inbox (Social Club email), the Maze Bank account site's balance pages, the stock-market sites (blocked in Online anyway), yacht naming (an onscreen keyboard in their configurator).
- Online's quick-launch of Snapmatic (a second Up press while the phone slides up), the long press that opens the latest text or invite, the mouse wheel on the home screen.
- Anything with a second player; a pad; a real mouse in the browser.
