# Dev tooling: driving the live server from the terminal

Python 3.9+, stdlib only. Run from the repo root.

| Script | What it does |
|---|---|
| `rcon.py "<cmd>"` | Runs a server console command (`restart pd_core`, `ensure x`, ...) and prints the server log lines it produced. Under txAdmin, RCON refuses everything (`txAdminServerMode`), so it writes the command to `pd_devbridge/inbox.txt` and the resource runs it with `ExecuteCommand`. Real RCON is tried first if `rcon_password` is set. |
| `devexec.py "<lua>"` / `--file x.lua` | Runs Lua in a connected client (`--target first`, the default, or a player id) or on the server (`--target server`) through the `pd_devbridge` resource, and prints the JSON result. Exit 1 if it errored. Code given with `--file` runs first (a snippet's settings: `devexec.py "POST=57 SECS=60" --file snippets/clerk_track.lua`); globals stay set between calls, so set a snippet's switches every time (`READ=nil`). |
| `logs.py client\|server [--lines N] [--grep re] [--errors]` | Tails the newest client log (= F8 console, `%LOCALAPPDATA%\FiveM\FiveM.app\logs\CitizenFX_log_*.log`) or `txData/default/logs/fxserver.log`. |
| `lint.py [paths]` | luacheck over `[custom]` + snippets (or the given files). Handles CfxLua `+=`. Needs `tools/bin/luacheck.exe` (lunarmodules/luacheck v1.2.0 release, gitignored). |
| `dropped.py natives.json [resource ...]` | Native calls of ours whose last arguments FiveM's wrapper leaves out (the game reads 0), or that do not exist by name at all (a nil call, which lint cannot see). Needs a client, and `natives.json` from alloc8or's database. Run it on a resource before its pull request. |
| `gamewindow.ps1 [-Width w -Height h]` | PowerShell (`-ExecutionPolicy Bypass -File ...`): prints the game window's position and client size; with a size, resizes the client area to exactly that, even beyond the desktop's size (the clothing photo measurements need 1920x1080). |
| `screenshot.py [--target id] [--window]` | Prints the path of a screenshot to open with Read. Default: the game's own frame from the server's `[standalone]/screencapture` (via `devshot` in pd_devbridge), which works with the game fullscreen, minimised or covered, but contains no NUI (HUD icons, ox_lib menus, inventory, phone). `--window` captures the FiveM window from the desktop (it must be visible). Keeps the last 20 in `pd_devbridge/results/`. |
| `desk.py windows\|shot OUT [HWND]\|click X Y\|key NAME\|type TEXT` | The desktop, for windows that aren't the game: a second game copy's launcher, its terms screen, error dialogs. `shot` saves the desktop or one window as an image to Read; `click` is a real left click at a desktop pixel. Needs Pillow (the system Python has it). It never attaches its input queue to another window's thread (`AttachThreadInput`): after an earlier version did, two game processes could not be ended and no FiveM started until Windows restarted. |
| `stopgame.py [--keep-server]` | Closes every game copy the way a player does (`quit` typed into its F8 console, one copy at a time, waited for), then the server. Use it instead of killing `FiveM*` processes: a force-killed game process twice stayed half-dead and froze desktop input until Windows restarted. `ExecuteCommand('quit')` from a client script and a window-close message don't close the game. Prints `STUCK` and exits 1 if a half-dead process is left |
| `walk.py run ROUTE [--record]` / `to X,Y[,R]` / `here ROUTE NAME` | Walks, runs, sprints or drives the player to checkpoints with the virtual pad (from `.venv`), steering from the position read back about every 0.1 s (`devexec(..., quick=True)`: straight into the bridge's inbox, unechoed). Routes are JSON in `tools/playtest/routes/` (`start` is teleported to; each point can run pad steps on arrival). `--record` records with OBS and prints the video and a timeline to pull frames at. Exit 1 when stuck or out of time. `--target ID` reads that player's position (with two game copies: the one whose game has the pad). See its docstring. |
| `input.py <steps>` | Real keyboard and mouse input to the game window (SendInput, hardware scan codes, keys held 120 ms; brings the window forward first, `--back` returns focus). Steps: `e`, `e:800` (hold), `shift+e`, `wait:500`, `lmb` / `rmb[:down\|up\|ms]`, `move:dx,dy[,ms]`, `wheel:-1`. Takes over the desktop while it runs. Mouse movement doesn't steer the camera reliably: set it with natives. Before a button step it puts the cursor in the middle of the game window: a click goes to the window under the cursor, and with it off the game (2026-11-24, at the desktop's right edge) no button reached the game. |
| `db.py "<sql>"` / `dbdump.py [name]` | Run a statement against the server's database and print the result / dump the database to `backups/db/<name>-<time>.sql`. Both read the connection from `server.cfg` and print nothing of it. |
| `clickat.py X Y [X Y ...]` | A real left click at a point of the game window (0-1 of its client area): the OS cursor is put there with `SetCursorPos`, which the game's menu cursor follows (relative SendInput moves don't move it), then the button. For clicking menu rows; the cursor only shows in keyboard-and-mouse mode (any key or mouse input after the pad). |
| `killfx.py "TRY = ..."` | The kill-flash bisect: a ped 6 m in front killed by a player-owned shot (`snippets/killfx_try.lua`) with `TRY` run every frame, recorded, the frames' brightness printed per 0.1 s (`snippets/killfx_log.lua` logs the plain case). |
| `flicker.py VIDEO FROM TO [--box x0,y0,x1,y1] [--sheet OUT.jpg]` | (from `.venv`) Every frame of a stretch of a recording, the change inside a box of the picture from the frame before, and the frames where something drops out for a frame and comes back (a flicker). `--sheet` tiles each one's frame before, itself and after. Found the shop clerks blinking four times a second (2026-11-29). |
| `audiolevels.py VIDEO [--step 0.1] [--from S] [--to S]` | (from `.venv`) The loudness of a recording's audio track over time (dBFS per step, with a bar): a sound shows as a rise over the room tone. Pair it with a dev log of what played (pd_property's `devSounds`): on 2026-12-05 every lift and door sound matched its logged time, 1.85 s offset. |
| `audio_diff.py VIDEO ON0-ON1 ... [--gap 0.3]` | (from `.venv`, needs numpy) Is a quiet sound there at all? Each ON window's spectrum against the same length just before it, per band (dB louder). A sound under the room tone still shows as a band that rises every time; repeat the sound for 8 s windows (1 s ones swing ±5 dB). Found the telescope's `Turn_Limit` at +9 to +16 dB, 2.4-9.6 kHz (2026-12-06). |
| `audio_peaks.py VIDEO [T0-T1] [--band 2400-9600] [--db 8]` | (from `.venv`, needs numpy) Short events in one band: 25 ms frames standing out from the 2 s around them. In an apartment the room tone has such clicks about twice a second, so it can't single out a quiet click on its own. |
| `snippets/*.lua` | Ready-made checks: `whereami`, `wanted`, `kill` (death → PD respawn), `copattrs`, `resources`. Frame-by-frame loggers (run, then `return LOG` in a second call): `kill_log` (Kill Yourself: weapon in hand, the anim, the shot), `lift_doors_log` (the garage lift's doors), `clone_log` (freemode peds near the player: a left-behind walk-in clone), `heist_hud_log` (what the heist HUD shows on each rule, for `tools/heist/hudcheck.py`). |

## Enabling (local dev only)
In `txData/Qbox_F38BD9.base/server.cfg` (see `server.cfg.example`), then restart the server:

```
set pd_devbridge true
```

and `permissions.cfg` needs `add_ace resource.pd_devbridge command allow` (already there; it does nothing while the convar is false).

`devexec` code is tried as `return <code>` first, so expressions work directly. Snippets can `Wait()`.
Vectors come back as `{x,y,z}`; `nil` returns as the string `"nil"`.

## Security
`pd_devbridge` runs any console command written to its inbox and arbitrary Lua on clients.
Before running a public server set `pd_devbridge false` (and remove `rcon_password` if you set one).
`devexec` only accepts the console (source 0); clients can only answer requests the server sent them.

## Gotchas
- `screencapture` provides `screenshot-basic` (pd_devbridge's `devshot` uses it). Never add a separate screenshot-basic: it wins the name and stops screencapture.
- `ensure <provided name>` restarts the provider (and stops its dependents). After adding a resource folder, run `refresh` first.
- Hot-restarting resources other resources depend on crashed FXServer once (Mono SIGSEGV). For anything beyond our own resources, prefer a full restart.

## pad.py

Measured 2026-11-20: the left stick walks, `lt` aims, `rt` fires (from the hip, or with `lt:down ... lt:up` held around it). In one game session `rt` never fired, held or pressed, although the game read the attack control (24) at 1.0 and nothing disabled it; after a relaunch the same sequences fired 8 times out of 8, also with the phone out and after mouse input, so the cause was never found. If it happens again, relaunch the game before looking further. To check a shot, compare `GetAmmoInPedWeapon` before and after (`IsPedShooting` lasts one frame); `snippets/firelog.lua` logs the attack control, aiming and ammo every frame, `aimlog.lua` and `padlog.lua` coarser. Don't wake the pad with `up`: the d-pad up takes the phone out. `lt:down` / `lt:up` (and the same for buttons) hold one across other steps.

A virtual Xbox 360 pad (ViGEmBus + `vgamepad`, from the repo's `.venv`: `source .venv/Scripts/activate`). `python tools/fivem/pad.py down up rstick:1,0:3000 lt:2000` plugs it in, runs the steps and unplugs it. See its docstring and CLAUDE.md ("A real pad").
