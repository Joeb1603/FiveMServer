# Shop robberies, the next level: the plan

Written 2026-12-24 for `ROADMAP.md` section 4c (Joe's ideas of 2026-12-21). **Joe agreed the plan on 2026-12-24. Built so far: M0 (today's robberies made solid) and M1 (`pd_core`'s `reportCrime`), both 2026-12-24; M2 (the clerk talks), M3 (how you walk in) M4 (the silent alarm) and M5 (E to rob, and orders), all 2026-12-25.** Order agreed: this first, then the police rework (`ROADMAP.md` section 2).

How sure each thing is:

- **[code]**: read in our code.
- **[theirs]**: read in Rockstar's scripts or the engine source.
- **[exists]**: the native is in FiveM's own list for the client. That says it can be called, not that it does what we want.
- **[assumed]**: not checked. Everything assumed is gathered under "To try in the game" (section 7).

No game or server was used for this plan.

## The short version

1. Today's robberies are **not** rock solid yet. Five of Joe's reports are still open, and reading the code turned up two more bugs. Those come first.
2. Then, in small steps: every crime reported through one place; the clerk talks; the clerk reacts to masks and guns; a silent alarm you can stop; aim for hands up and press E to rob; shops that remember; and last, any ped at gunpoint.

## 1. What robberies do today

59 clerks: 20 stores, 14 clothes shops, 11 Ammu-Nations, 6 tattoo parlours, 7 barbers and the mask stall. The server makes each clerk when a player comes within 80 m, and one player's game runs him. The server decides everything that matters (state, money, alarm); the players' games send it claims ("I'm aiming at him"), which it limits by rate, distance (15 m) and the weapon it sees in their hand. [code]

A hold-up, step by step [code]:

1. **You walk in.** He greets you.
2. **You take a gun out.** He goes wary and the shop stops serving. After 4 s of that his finger is on the button.
3. **You aim at him.** That alone is the demand. He empties the till into a bag, faster if you keep aiming, shout into the mic or shoot near him. At an Ammu-Nation, half the time he goes for his gun instead.
4. **The bag lands on your side** and he puts his hands up. E picks it up. The other tills can be emptied by hand.
5. **If he has a hidden gun** he draws it as soon as nobody is aiming at him, from 1.5 s after the till is done. The chance is 1 to 3 in 10 by kind of store, up to 4 more if you have just robbed others. Clothes shops never have one; four in five of the Ammu-Nation clerks who didn't fight at once do.
6. **The police** only hear of it when something tells them: a loud shot, a bystander, a clerk who fights or got away, a clerk who was already suspicious, you leaving, or you hanging about for a minute. Then everybody who took part gets their (hidden) stars, and the police set off 18-28 s later, or in half that if he was suspicious.
7. **The shop resets** once every player is 30 m away for 5 s. The till refills over 10 minutes.

What a shop remembers: nothing about you. Only how many stores *you* robbed in a row (12 minutes, lost when the server restarts).

### Is it rock solid? No

Still open from Joe's play-tests (`ROADMAP.md` section 3; no commit since then fixes them):

| Report | What reading the code suggests (not seen happening) |
|---|---|
| Cash sometimes falls behind the register | Our "throw it where they can reach it" fix skips the 20 stores, and gives up if no landing spot passes. A clerk who dies or runs with the bag half full leaves it wherever his hand was, which is behind the counter |
| Robbing one register glitched for a moment | Opening a till swaps the map's till for one with a drawer. If the hide and the new till aren't on the same frame, there are two tills or none |
| Barber: a cash register disappeared | The same swap. The barbers also have a till we move, so a third copy is involved |
| An Ammu-Nation clerk went for his gun a couple of times, then stopped | Whenever he isn't fighting, his tasks are cleared and the fight started again every 250 ms. If the fight ends early, he starts over and over |
| The camera goes weird at a second till | The camera only checks its two end points for walls, not the way between them |

Two more found while reading [code]:

- **A clerk's fight breaks when another player's game takes him over.** The new game sets him up as a peaceful clerk again and, because he already has his gun, skips the part that makes him hostile.
- **A robber who dies can set the alarm off for their partner.** Respawning is instant, so the server can miss the death and see a robber who "left".

Never tried live: control of the clerk changing in the middle of the till scene, somebody walking in on an open till, the empty-gun click, and the mic.

So milestone 0 is fixing these.

## 2. Joe's ideas, one by one

### 2.1 The clerk talks

**You see:** a line of text when he says something, along with his voice where the game has a fitting line.

> *"Take the mask off, or I'm calling the police."*
> *"Okay, okay! I'm opening it!"*

**How it works**
- One table of moments, each with a few lines of our own (none of Rockstar's words) and the name of a spoken line. One function shows them, so the text can move from subtitles to above his head, or later to the AI voice, without touching anything else.
- The server already sends a "cue" for each moment of a hold-up [code]. New moments become new cues, so everybody in the shop gets the same line at the same time. The server picks which line.
- **Where it shows (decided, D2, Joe, 2026-12-24):** subtitles, `BeginTextCommandPrint` / `EndTextCommandPrint` [exists], already used by the heists [code].

**Spoken lines the clerks' voices have:** greeting, scared, "no cops", hurrying, brave, threatened, cops arrived (checked in the game in November, `PLAN.md`). Named in Rockstar's scripts but not checked on our clerks [theirs]: `SHOP_RECOGNISE` (knows your face), `SHOP_STUBBORN` (refuses), `SHOP_NO_ENTRY`, `SHOP_CLOSED`, `SHOP_GAVE_YOU_EVERYTHING`. `pd_guns` already uses `SHOP_NO_WEAPON` and `SHOP_SHOOTING`. **I found no spoken line about masks or helmets**, so those warnings are text, perhaps over a general line. `DoesContextExistForThisPed` [exists] says whether a voice has a line.

**Several players:** only those in the shop, or within about 15 m of the counter, see the text.

**What could go wrong:** two lines at once (the newest wins); text over a heist's or taxi's subtitles (clerks stay quiet for a player on a run); the Ammu-Nation clerk's own remarks about a drawn gun saying the same thing twice (those move into this table).

### 2.2 He reacts to how you walk in

| You walk in | He does |
|---|---|
| Normally | Greets you |
| In a mask or closed helmet | Warns you: take it off or leave, or he calls the police. Every time you walk in masked. Two warnings, 5 s each (Joe, 2026-12-25; it was 15 s) |
| With a gun in your hand | The same warning, once: put it away or leave. 5 s |
| Masked, and then pull a gun | No warning: "get out" (Joe, 2026-12-25), and his hand is already on the alarm (2.3): aim at him within about a second to stop him |
| Already aiming at him | He freezes. No time for the alarm |

Do as he says, or leave, and it's forgotten. Ignore him and he calls the police: 1 star, with the usual 18-28 s before they set off.

**How it works**
- Your own game looks at what you wear and hold, and tells the server when that changes. The server runs the countdown, for each player rather than for the shop, so your friend without a mask isn't warned.
- He has to see you: in the shop's main room, with a clear line (`HasEntityClearLosToEntityInFront` [exists]).
- **Mask:** Rockstar reads the mask slot of a character (`GetPedDrawableVariation`, component 1) and treats nearly all of them as covering the face, with a short list of open ones [theirs]. We do the same with our own list.
- **Helmet:** only closed ones. Rockstar counts just two full-face helmets [theirs]. Our Interaction Menu already works out visor up or down [code], so visor up means no warning.
- Hats, hoods and glasses don't count.
- A mask warning doesn't close the shop. A drawn gun does, as now.

**The awkward cases**
- Players keep a bike helmet on after riding. Hence closed helmets only, and time to take it off.
- The clothes shops and the mask stall sell masks and let you try them on. No mask warning there. In the others the countdown waits while a shop menu is open (the server can already see that: `invBusy` [code]).
- Popping in and out of the door: the warning comes again, but the countdown carries on from where it was for a minute.
- The server can't be sure what a player wears, so it takes the client's word. Somebody cheating could only skip a warning.

### 2.3 The silent alarm

**You see:** when he gets the chance, he moves a hand under the counter. That takes about 1.5 s. Aim at him in that time and he stops, hands up. Miss it and the police know, though nothing tells you except what he did.

**When he goes for it**
- Masked customer pulls a gun, or somebody has stood about with a gun out for 4 s (today's "suspicious").
- During a hold-up, nobody has aimed at him for about 2 s, if he has no hidden gun. (If he has one, he draws it, as now.)
- Never while somebody aims at him, and only once per robbery.

**How it works:** the server holds a time when the press finishes. An aim claim from any robber before that cancels it. When the time comes, it makes one crime report (section 3). All of today's reasons stay; this only adds a way for the player to see it coming and stop it.

**The animation is ours to find:** I found no "press the alarm" animation for a clerk in Rockstar's scripts. To try: the start of their hands-at-the-till clip, or a reach from `random@shop_robbery` (both files are in the game). If nothing looks right, he looks down and one arm drops.

**Several players:** one robber covering him is enough. He's played by one player's game, but the deadline is the server's, so a change of control in the middle only affects how the reach looks.

**What could go wrong:** lag. You aim in time on your screen but the claim comes late. The server allows an extra 300 ms or so.

### 2.4 Shops remember

**You see:** a shop robbed often gets harder.

| Level | How he is |
|---|---|
| 0 Calm | As today |
| 1 On edge | Greets you nervously, warns sooner (say 7 s, not 10), hidden gun more likely |
| 2 Fed up | Gun much more likely. May refuse until you fire a shot near him, like story mode's stubborn clerk |
| 3 Armed | Walk in masked and he pulls a gun and tells you to get out. Lower yours or leave and he lets you. Draw yours, or aim, and he shoots |

- Each robbery adds one level, up to 3. One wears off every 48 minutes, a day in the game's own clock (decided, D3, Joe, 2026-12-24).
- **Everybody meets the same clerk**: the level belongs to the shop, not to the player.
- **He only knows your face if he saw it.** Rob him with no mask and he recognises you for about 96 minutes: a line, then he goes straight for the alarm or his gun. Story mode does this for two in-game days [theirs]. Rob him masked and he doesn't know it was you, but masks make him nervous.
- Today's "how many stores you robbed in a row" stays, and still decides your stars. The shop's level decides how the clerk behaves, and takes over the "more likely to be armed" part.
- Clothes shops stay unarmed at every level. They go for the alarm instead.

**How it works:** a small table in the database, one row per shop (level, last robbery) and one per face he knows (shop, character, when). `pd_guns` makes its own tables the same way [code]. The server works out the fading from the time that has passed. It is read once at start and written when a robbery ends.

**The standoff** (level 3): `TaskAimGunAtEntity` [exists] at the masked player, with a warning line. This is where you can talk him down: gun lowered, and he only wants you gone. The server keeps who he's warning. He fires if that player draws, aims or shoots, and puts the gun away once they leave. This needs the milestone 0 fix for clerks who change hands, or he'd freeze with his gun up.

**What could go wrong:** shops near the PD being at level 3 all the time on a busy server (48 minutes is the number to change); one player making every shop angry for the others (hence the cap, and no gun on an unmasked customer he doesn't know).

### 2.5 How you rob

**Decided (D1, Joe, 2026-12-24): aiming gets his hands up, and E makes it a robbery.**

1. Aim: hands up, he stops what he's doing. "Press E to rob".
2. **E while aiming:** he empties the till, exactly as today from there on.
3. After the till is done, still aiming: **E** moves him out from behind the counter into the open; a **second key** puts him on the ground, and gets him up again.
4. Stop aiming too long at any point and he takes his chance: alarm, gun, or runs.

Why: pointing a gun by accident isn't a robbery any more, and with only "aim" there is no room for other orders. The cost is one key press, and it's less like Online.

"Aim is the demand" stays in as one setting in the code, so going back is one line. I'd rather not have it as a player switch: every test would need doing twice.

**How it works:** one new state, "held", between wary and emptying. The server accepts the E only from somebody who is aiming at him now, in range, with a weapon out. Hands up is `TaskHandsUp` [exists]; the engine carries it over when another player's game takes the ped [theirs]. On the ground: `random@arrests` has kneeling with hands on the head [theirs]. Walking him out uses the same walk as today's "step out of the aisle" [code].

**Aiming at him still isn't free:** he is scared, and a bystander who sees it still reports it. So that a held clerk isn't a free pass, an aim that lasts 4 s counts as a crime even without E.

**What could go wrong:** E while aiming may also switch a gun's torch on, and the second key may clash with cover on a keyboard [assumed]; tested on both keyboard and pad before settling on keys. E also picks up the bag: standing by the bag, E is the bag; anywhere else, it's the order (the prompt always says which). Two robbers giving different orders: the last one wins.

### 2.6 Any ped at gunpoint

**You see:** aim at somebody on the street, close up, and they put their hands up. Keys as for the clerk: E to rob them (they hand over a little cash, once), the second key to put them on the ground. Lower the gun and they run after a few seconds.

**How it works**
- On foot, within about 8 m, on a person who isn't in a vehicle. Your game asks for control of them (`NetworkRequestControlOfEntity` [exists]) and stops them reacting by themselves (`SetBlockingOfNonTemporaryEvents` [exists]). Without that, the game makes them flee or raise their hands on its own [theirs].
- The server keeps who is held and by whom, so two players can't both rob the same person, and pays: a random $10-$80, once per ped, with a limit per player per few minutes.
- When it's over they are given back to the game (`SetPedAsNoLongerNeeded` [exists]).
- Some don't play along: gang members, anybody armed, and a few brave ones fight or run.
- **Never:** players, police, clerks (they have their own rules), and peds belonging to another feature (taxi drivers, mechanics, tattoo artists, heist peds). The rule is "only peds the game itself made".
- The same poses as the clerk's, in one shared file.
- Reported as a crime only if somebody else saw it, or once the victim has got away.

**What could go wrong:** this is the riskiest part, so it comes last.
- The game removing a held ped, or refusing control of them.
- The player who holds them dying, leaving or crashing: the server lets the ped go after 5 s without a sign of life.
- Aiming near a crowd during a shoot-out grabbing people by accident: only after half a second of aiming at the same person, and never while police are shooting at you.
- Farming money: small sums, once each, limited.

## 3. One place where crimes are reported

Today the robbery works out the stars itself and tells the player's game to set them [code]. New: one function on the server in `pd_core`:

```lua
exports.pd_core:reportCrime({
    kind = 'robbery',           -- robbery, mugging, masked, ...
    coords = post.def.clerk,    -- where the police should go
    stars = { [src] = 2 },      -- how bad, per player involved
    delay = 22,                 -- seconds before the police set off
    by = 'alarm',               -- who told them: alarm, clerk, witness, shots
    seen = { [src] = { masked = true } },
})                              -- gives back an id; calling again with that id makes it worse
```

- **Now:** it does what happens today: hidden stars, and the police held back for the delay. The robbery keeps deciding *when* and *how bad*. The code that sets the stars moves from `pd_robbery` to `pd_core`.
- **Later:** the police rework replaces what's inside. `coords`, `by` and `seen` do little today, but they are what its search and its "description of the suspect" will need.
- A report can't be cancelled once made. What can be stopped is the clerk pressing the button, and that is the robbery's business.
- The carjacking and the impound also set stars themselves [code]. They stay as they are; the rework can move them over. The heists' police stay separate.
- Worth settling in the rework: Joe's note there puts a robbery at 2 stars, and today the first two are 1.

## 4. Decisions for Joe

| | Question | My suggestion | Why |
|---|---|---|---|
| D1 | Aim to rob, or press E? | **Decided (Joe, 2026-12-24): aim gets hands up, E robs** | No robbery by accident, and it makes room for other orders. Easy to undo |
| D2 | Where do his words show? | **Decided (Joe, 2026-12-24): subtitles at the bottom** | GTA's own look, readable on a TV, and never off screen when you stand close. Above the head suits a crowd better; the chat box is too easy to miss |
| D3 | How long does a shop remember? | **Decided (Joe, 2026-12-24): one level wears off every 48 minutes; your face for 96** | An evening of robbing the same shop gets hard, and the next day is a fresh start |
| D4 | Does a mask hide you? | **Yes: he can't recognise you later, but he's nervous at once** | Makes a mask a real choice, not only a downside |
| D5 | You ignore the mask warning. Then what? | **1 star after 15 s** (Joe, 2026-12-25: 10 s for a mask, 5 s for a gun) | He said he would call. Leaving or taking it off always ends it |
| D6 | Long guns on the back (holstering)? | **Not part of this** | It isn't in the game now and touches every weapon. Its own item, later; the clerk's check gets a place for it |
| D7 | Any ped at gunpoint: in this, or later? | **In, but last** | The riskiest part, and everything before it is finished without it |

D1, D2 and D3 are settled. The rest can stay as suggested unless Joe minds.

## 5. Milestones

Each is its own branch and pull request, can be merged by itself, and leaves the game working. Every one of them also gets: lint and a code review, an entry in the test menu (`pd_core/shared/testfeatures.lua`), its notes in `CLAUDE.md`, a recorded play-through with the pad, and a pass with two game copies.

**M0. Make today's robberies solid.** The five reports and the two extra bugs.
- *Test:* first make each one happen on a recording, then fix it, then show it gone. Every till in every shop emptied by hand with the camera's position logged each frame. Every kind of shop robbed ten times, checking where the bag ends up. An Ammu-Nation clerk made to fight ten times, half of them with the second player's game taking him over.
- *Wrong things:* kill him at each stage of the scene; walk out mid-scene; die mid-scene with a partner inside; start shooting while the drawer is opening.
- If one can't be made to happen, it stays open and Joe is told so.
- This also covers `ROADMAP.md` 4b's "a clerk who can be robbed or shoots back": the Ammu-Nation clerk does both already, once his fight is fixed.

**M1. One place to report a crime. Built 2026-12-24** (`tools/playtest/rob_alarm.py`). Nothing should look different.
- *Test:* each reason the police hear of a robbery, before and after: same stars, same delay. Two robbers, one of whom dies.

**M2. The clerk talks. Built 2026-12-25** (`tools/playtest/rob_lines.py`, `rob_lines_wrong.py`; how it works: `CLAUDE.md`, "The clerk's lines"). Text and voice for everything he already does.
- *Test:* each moment once per kind of shop, by day and by night (different voices). The second player inside sees the same line; one across the road sees none.
- *Wrong things:* skip quickly through the stages; two shops' clerks near each other; die while he's talking.

**M3. How you walk in. Built 2026-12-25** (`tools/playtest/rob_walkin.py`, `rob_walkin_wrong.py`; how it works: `CLAUDE.md`, "How you walk in"). Mask, helmet and gun warnings.
- *Test:* a sweep over every mask and helmet we sell, to check the list. The warning, then each way out of it: take it off, leave, ignore it.
- *Wrong things:* in and out of the door; mask on while he's watching; ride a bike in; browse a menu masked; two players, one masked; get to 14 s and then obey.

**M4. The silent alarm. Built 2026-12-25** (`tools/playtest/rob_button.py`, `rob_walkin_wrong.py`; how it works: `CLAUDE.md`, "The silent alarm"). Not as planned: he doesn't try it while filling the bag, only once his hands are up.
- *Test:* each reason he goes for it, stopped in time and not. The police arrive when they should.
- *Wrong things:* aim away and back over and over; one robber covering while the other loots; shoot him mid-reach; a slow connection.

**M5. E to rob, and orders. Built 2026-12-25** (`tools/playtest/rob_orders.py`, `rob_keys.py`; how it works: `CLAUDE.md`, "Hands up, E to rob, and orders"). Hands up, till, out into the open, on the ground.
- *Test:* a full robbery on keyboard and on pad in each kind of shop.
- *Wrong things:* aim and never press; press while not aiming; spam both keys; order him about while he's walking; run out of ammo; switch weapon mid-order; two robbers giving different orders.

**M6. Shops remember. Built 2026-12-25** (`tools/playtest/rob_memory.py`; how it works: `CLAUDE.md`, "Shops remember" and "The standoff"). Levels, faces and the standoff.
- *Test:* rob one shop four times and watch it change; the test menu sets a level directly and skips time forward. Restart the server: it still remembers.
- *Wrong things:* rob masked, come back unmasked, and the reverse; two players in the standoff; draw, then put it away; a different player at an angry shop.

**M7. Any ped at gunpoint. Written 2026-12-25, not yet run in the game** (`tools/playtest/rob_street.py`; how it works: `CLAUDE.md`, "Any ped at gunpoint").
- *Test:* walkers, shop customers, gang members, somebody armed.
- *Wrong things:* aim at police, players, taxi drivers and heist peds (nothing may happen); two players on one ped; quit the game while holding somebody; walk 100 m away; drive off; rob the same person twice; grab one in the middle of a shoot-out.

A script that does the "wrong things" by itself, like the taxi's `taxi_wrong.py`, grows with each step, so later milestones re-check the earlier ones.

What only Joe can judge: whether it's fun, whether 15 s and 1.5 s feel right, and the mic.

## 6. Left out, and why

- **Sending somebody to a spot you choose.** Needs a way to point at a place and peds who find their way there under threat. "Out into the open" covers most of it. Easy to add after M5.
- **Long guns on the back.** See D6.
- **Talking out loud to the clerk with an AI.** Parked in `FUTURE.md`. The table of lines and the fixed set of orders are what it would plug into.
- **Real witnesses who phone the police, and police who look for your clothes or car.** That's the police rework. This only passes along what it will need.
- **Different clerks by neighbourhood.** Waits for the zone layer (`tools/zones/`).
- **Safes, safe codes and searching the clerk.** Joe took them out on 2026-11-18.
- **Peds in vehicles at gunpoint.** Carjacking already covers that.
- **Robbing other players.** Nobody asked for it.

## 7. To try in the game

None of this is known yet. Each is checked at the start of the milestone that needs it.

| What | For |
|---|---|
| ~~Which clerk voices have the unchecked lines~~ Checked 2026-12-25: only the stores' clerks, and they have all but "closed". Everywhere else those moments are text over a general line | M2 |
| Whether the subtitles read well on a TV (they do in a 1920x1080 screenshot) | M2 |
| ~~Which of our masks and helmets count as closed~~ Checked 2026-12-25: `pd_robbery/shared/faces.lua`, and the game's own tags for helmets | M3 |
| ~~An animation that looks like pressing a button under the counter~~ Found 2026-12-25: the store clerk's reach for the cigarettes | M4 |
| ~~Which keys are free while aiming, on keyboard and pad~~ E and Q (d-pad right and left), with cover and the gun's torch off while a prompt is up | M5 |
| ~~How the kneeling clips look on the shop staff, and whether they survive a change of control~~ Checked 2026-12-25: well, and they do | M5 |
| Whether a clerk aiming a gun keeps his aim when another player's game takes him over | M6 |
| Whether control of a street ped comes quickly enough, and whether the server can tell a ped the game made from one of ours | M7 |
| Whether FiveM drops the last argument of any native used here (`tools/fivem/dropped.py`, needs a running game) | all |

## 8. Where things are

- Our code: `pd_robbery/server/robbery.lua` (states, money, `raiseAlarm`), `server/clerks.lua`, `server/extras.lua` (hidden gun), `client/clerks.lua`, `client/holdup.lua` (scene, bag, hands up), `client/player.lua` (aiming, prompts, stars, till by hand), `client/extras.lua` (his fight), `client/tills.lua`.
- Rockstar's: `AM_HOLD_UP.sc` (Online), `ShopRobberies.sc` (story mode: recognising, stubborn, armed), `crowd_control.sch` (hostages who get braver when nobody aims at them: a good model for "takes his chance").
- Animation files confirmed in the game's archives: `mp_am_hold_up`, `random@arrests`, `random@arrests@busted`, `random@robbery`, `random@shop_robbery`, `oddjobs@shop_robbery@rob_till`, `random@mugging1` to `5`.
- `tools/robbery/CLAUDE.md` says gun shops give "3 stars at least" in one line and 2 in another; the code gives 2. M0 corrects the note.
