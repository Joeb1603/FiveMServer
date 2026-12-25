-- Test menu feature catalogue (data only). Shared by client and server.
--
-- The client only ever sends a feature id. The server looks the setup up in its own copy of this
-- file, so a client can't ask for items, money or jobs that aren't listed here.
--
-- Fields:
--   id, cat, label        unique id, category, menu label
--   setup                 what "Set me up" grants (all optional):
--     money = { cash = n, bank = n }   topped up to at least this much
--     time = hour                      game time set server-wide (Renewed-Weathersync)
--     pedWeapons = { 'WEAPON_X' }      plain GTA weapons on the wheel (given client-side)
--     special = 'name'                 extra server helper (see server/testmode.lua)
--   tp, extraTp           main teleport and extra { label, coords } spots (vec4)
--   steps                 how to test it, shown in an alert dialog
--   needs2p               needs a second player for part of it

PD = PD or {}

local robberyRestart = { 'pd_robbery' }
PD.testRestartable = robberyRestart

PD.testCategories = { 'Robberies', 'Property', 'Vehicles', 'Heists', 'Economy & misc' }

PD.testFeatures = {
    ---------------------------------------------------------------- Robberies
    {
        id = 'store_holdup', cat = 'Robberies', label = 'Store robbery: hold up the clerk',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(26.82, -1345.52, 29.5, 92.9),
        steps = {
            'Aim at the clerk: their hands go up. E while aiming robs the shop: they fill a bag from the till. Shouting into your mic or a shot near them hurries them up. Lower the gun within 4 s without pressing E and nothing has happened.',
            'They talk in subtitles, with their voice: when you walk in, when a gun comes out, when you aim, shout or shoot, when the bag is full, when they run or fight. Everybody in the shop reads the same words.',
            'Walk in with a mask or a closed helmet on, or a gun out: they tell you to take it off, put it away or leave, and call the police if you don\'t (1 star): two warnings 5 s apart for a mask, one for a gun. Do it, or leave, and nothing happens. The clothes shops and the mask stall don\'t mind masks. Masked with a gun out: no warning, just "get out", and a hand goes to the alarm.',
            'Watch their hands: masked with a gun out, or with nobody aiming at them for 2 s while their hands are up, one goes under the counter to the alarm. Aim at them within 1.5 s and they stop.',
            'When the bag is full, E by it takes the cash.',
            'Then, aiming at them: E sends them out into the open (not at the mask stall and one clothes shop), Q (d-pad left) puts them on their knees and lets them stand up. Look away and they run: after 3 s in the open, 8 s on their knees.',
            'The police only hear of it once they press the alarm, you leave, fire a loud shot, hang about for a minute, or somebody sees or gets away: then 1 star (more for a shot, a killing, a gun shop or several stores in a row), and they set off 18-28 s later. "Show wanted stars" on the main page shows it.',
            'Kill them or scare them off before the bag has anything in it, then go behind the counter: E at the till empties it by hand.',
            'Any other till in the shop (the 24/7s and clothes shops have two or three): go behind it during the hold-up, E empties it by hand and its drawer springs open.',
            'Stop aiming and a clerk with a hidden gun draws it and fights. There is nothing to do about that but keep them covered.',
            'Shops remember: each robbery makes them warier for everybody (one level, 3 at most, gone after 48 minutes each). Once: warned sooner. Twice: they may refuse until a shot lands near them. Three times: walk in masked and they pull a gun: leave or take the mask off and it goes away, draw yours and they shoot. Tools > "This shop has been robbed" sets it, "48 minutes pass" calms them down.',
            'Rob a shop with your face showing and they know you there for 96 minutes: come back and they go straight for the alarm or a gun. Rob it masked and they don\'t.',
            'The store is shut for 10 minutes afterwards; Tools > Reset robbery cooldowns reopens everything.',
        },
    },
    {
        id = 'street_holdup', cat = 'Robberies', label = 'Hold up anybody on the street',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(-1290.0, -1125.0, 6.6, 200.0),
        steps = {
            'On foot with a gun, aim at somebody within 8 m for half a second: their hands go up. E robs them ($10 to $80, once each), Q (d-pad left) puts them on their knees and lets them up.',
            'Lower the gun and they run after 3 s, on their knees after 8 s. About one in ten fights, one in seven runs at once; gang members and anybody armed mostly fight.',
            'The police hear of it (1 star) if somebody else saw it, or 8 s after they got away; not if you let go within 4 s without robbing them. Five pay in ten minutes; after that they have nothing on them.',
            'Nothing may happen with: the police, other players, taxi drivers, our mechanics and artists, anybody in a car, or while the police are after you or just after you fired.',
        },
    },
    {
        id = 'tattoo_holdup', cat = 'Robberies', label = 'Tattoo parlour: hold up the artist',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(320.9, 180.3, 103.59, 110.0),
        extraTp = { { label = 'Alamo Tattoo Studio, Sandy Shores', coords = vec4(1864.4, 3747.77, 33.04, 27.6) } },
        steps = {
            'Like a 24/7: aim at the artist, then E: they walk to the till, open it and fill a bag (the store clerk\'s own scene). Hands up, E by the bag takes the cash.',
            'They may have a gun (a 24/7 clerk\'s chance): stop aiming and they draw it.',
            'While it is going on (and until everyone has left), the parlour does not serve.',
        },
    },
    {
        id = 'barber_holdup', cat = 'Robberies', label = 'Barber: hold up the barber',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(134.16, -1709.3, 29.29, 330.8),
        extraTp = { { label = 'Bob Mulet salon, Rockford Hills (the hairdresser walks to reception)', coords = vec4(-817.34, -185.09, 37.57, 312.1) } },
        steps = {
            'Like a 24/7: aim at the barber, then E: they go to the till and fill a bag. Hands up, E by the bag takes the cash.',
            "They may have a gun (a 24/7 clerk's chance): stop aiming and they draw it.",
            'While it is going on (and until everyone has left), the shop does not cut hair.',
        },
    },
    ---------------------------------------------------------------- Heists
    {
        id = 'heist_mission', cat = 'Heists', label = 'Heist mission, solo (engine test)',
        setup = { special = 'mission', choose = { label = 'Mission', options = {
            { value = 'hK5OgJk1BkinXGGXghhTMg', label = 'Fleeca Job - Scope Out' },
            { value = 'V7yEdnL6TEyU3i-U1Rv_pQ', label = 'Fleeca Job - Kuruma' },
            { value = '33TxqLipLUintwlU_YDzMg', label = 'The Fleeca Job (finale)' },
        } } },
        steps = {
            "Set me up starts the mission for you alone in its own instance (Rockstar's mission file, their rules).",
            'The objective text is at the bottom, blips and GPS show where to go, yellow coronas mark locations and drop-offs.',
            'Scope Out: get in Lester\'s car, collect Lester, drive him to the Fleeca bank, then to his factory, then the Granger to your garage (own one for that rule).',
            'Dying uses a life and puts you back nearby (the bar bottom right shows the lives left); with none left the run fails.',
            'Alone on the finale the other team keeps pace by itself (it does nothing in the world): use the entry below for a bot in that role. Its police follow the rules: none during the robbery, 2 stars on the getaway.',
            'Not built yet (they say so in the server log): the other minigames (a hold of E stands in), mid-mission cutscenes.',
            'Console: pd_mission start <id> <root> [easy|normal|hard] [fill|<bots>] | skip <id> | end <id>.',
        },
    },
    {
        id = 'heist_bots', cat = 'Heists', label = 'Heist mission with bots',
        setup = { special = 'mission', bots = 'fill', choose = { label = 'Mission', options = {
            { value = '33TxqLipLUintwlU_YDzMg', label = 'The Fleeca Job (finale): a bot on the other team' },
            { value = 'hK5OgJk1BkinXGGXghhTMg', label = 'Fleeca Job - Scope Out' },
            { value = 'V7yEdnL6TEyU3i-U1Rv_pQ', label = 'Fleeca Job - Kuruma' },
        } } },
        steps = {
            "Set me up starts the mission with a bot on every team you are not on (blue blip, 'Crew 1'). It plays its team's rules: gets in the car, drives, hacks, masks up, shoots the cameras, holds the witnesses, drills, fights.",
            'Fleeca finale: you are the driller (team 0), the bot the other role. Walk to the Kuruma: a bot at the wheel waits for you, and moves over when you come to the driver door; F at another door puts you in beside it.',
            'If you sit as passenger with nobody at the wheel, the bot drives you where your rule wants (the bank, the pick-up, under the Cargobob).',
            'In the car the phone hack goes to whoever is not driving; the bot plays it for about half a minute.',
            'A bot that dies costs a team life as a player does and comes back near you 8 s later.',
            'A bot far from every player travels off-screen along the roads (GTA streams no collision there).',
        },
    },
    {
        id = 'heist_bots_alone', cat = 'Heists', label = 'Heist mission, bots alone (watch)',
        setup = { special = 'mission', watch = true, choose = { label = 'Mission', options = {
            { value = '33TxqLipLUintwlU_YDzMg', label = 'The Fleeca Job (finale)' },
            { value = 'hK5OgJk1BkinXGGXghhTMg', label = 'Fleeca Job - Scope Out' },
            { value = 'V7yEdnL6TEyU3i-U1Rv_pQ', label = 'Fleeca Job - Kuruma' },
        } } },
        steps = {
            'Set me up starts the mission with bots in every role and you only watching: hidden, unhurt, carried along with a bot, the camera on it.',
            'Left / right arrows switch which bot you watch.',
            "It plays to the end by itself: Scope Out about 12 minutes, Kuruma about 5, the finale about 10. The run's text and blips are the watched bot's team's.",
            'From the terminal, python tools/heist/drive.py botrun repeats this and reports each run (tools/heist/botrun.md).',
        },
    },
    {
        id = 'heist_console', cat = 'Heists', label = 'Heists from the games console (apartment TV)',
        setup = { special = 'heist', choose = { label = 'Heist', options = {
            { value = '1:setups', label = 'The Fleeca Job - setups to do' },
            { value = '1:finale', label = 'The Fleeca Job - finale ready' },
            { value = '2:setups', label = 'The Prison Break - setups to do' },
            { value = '3:setups', label = 'The Humane Labs Raid - setups to do' },
            { value = '4:setups', label = 'Series A Funding - setups to do' },
            { value = '5:setups', label = 'The Pacific Standard Job - setups to do' },
        } } },
        steps = {
            'Set me up gives you an apartment (Eclipse Towers) if you have none, puts you on that heist with $100,000 of heist money (only for the heists) and at the front door.',
            'Go in, sit on the sofa at the TV (E) and press G for the games console (or G while watching the TV).',
            'The console lists the five heists in Lester\'s order, greyed until the one before is done as leader; the first time you pick one, Lester\'s offer plays.',
            'A heist lists its setups and finale: pick one and Rockstar\'s planning board comes up full screen as the lobby (left / right difficulty, Space the Bots setting, Enter launches everyone in the apartment).',
            'Invite to Apartment is on the heist\'s list too: an invited player who comes in and opens the console sees your board, read-only.',
            'A heist run is sealed off: you get Online\'s kit (armour and snacks in the M menu\'s Inventory), and when it ends you are back in the apartment as you were. Pay goes to the heist money, never your bank.',
        },
    },
    ---------------------------------------------------------------- Property
    {
        id = 'apartment', cat = 'Property', label = 'Apartment or garage (GTA Online)',
        setup = { special = 'apartment', money = { bank = 500000 } },
        steps = {
            "Set me up asks which of Dynasty 8's 85 properties, gives it to you free (next empty slot) and puts you at its door.",
            'Walk in through the door (their door cutscene) or stand on the blue buzzer marker; drive into the garage entrance with a car.',
            'Inside: walk to the front door for Exit Apartment / Enter Garage. In the garage sit in a car and press accelerate to drive out.',
            'Buying for real: the For Sale sign at a building (E), or Dynasty 8 on the phone (Internet).',
        },
    },
    {
        id = 'propertybuy', cat = 'Property', label = 'Buy at a For Sale sign',
        setup = { money = { bank = 500000 } },
        tp = vec4(270.1, -151.15, 63.4, 70.0),
        steps = {
            'E at the sign: their BUY APARTMENT list, Enter twice to confirm (or pick a style for a custom apartment).',
            'Owning one already brings their Trade In Property menu (half what you paid back) and the Alert screen.',
            'After buying you are taken inside.',
        },
    },

    {
        id = 'aptactivities', cat = 'Property', label = 'Apartment activities (GTA Online)',
        setup = { special = 'apartment', money = { bank = 500000 } },
        steps = {
            'Set me up gives an apartment; walk in. Each has its own set (high-end towers, stilt houses and custom apartments the most).',
            'Drinks / bong: stand by them for their prompt, E (old whiskey: E again for another, right mouse stops). Ten drinks and you pass out.',
            'TV: walk to a seat, E sits, E watches (E on/off, A/D channel, W/S volume, V camera), Backspace back and up.',
            'Radio: E at it; A/D station, E on/off, right mouse to leave. Bed: E gets in, right mouse out. Shower: E in the bathroom, right mouse to stop.',
            'Wardrobe: E at it; owned clothes free, Outfits, Save Outfit (named on the keyboard; X rename, Y delete).',
            'Telescope (high-end towers, stilt houses, custom apartments): E on its circle; right stick or mouse looks, left stick or mouse wheel zooms, E or Esc leaves. Traffic below should be moving.',
        },
    },
    {
        id = 'interaction', cat = 'Property', label = 'Interaction menu (M)', needs2p = true,
        setup = { special = 'apartment', money = { cash = 5000, bank = 1000000 } },
        steps = {
            'M opens it. Appearance: Accessories (left/right, Enter), Outfit (saved at a wardrobe), Helmet Visor, Hood, Jacket (left/right then Enter; only for items that have another state).',
            'Kill Yourself: $500 and a 5-minute cooldown; greyed out inside a property.',
            'In your Eclipse Towers penthouse (83-85): Apartment Style: select to preview, again to confirm, again to buy.',
            'Inside your apartment: Invite to Apartment lists the other players; they get a message and press E to come in (needs 2 players).',
        },
    },

    ---------------------------------------------------------------- Vehicles
    {
        id = 'carsites', cat = 'Vehicles', label = 'Car websites (GTA Online)',
        setup = { money = { bank = 2000000 } },
        steps = {
            'Own a property with a garage first (Property > Apartment or garage).',
            'Phone (Up) > Internet > Travel and Transport: Legendary Motorsport, Southern San Andreas Super Autos, Benny\'s, Warstock, Pedal and Metal, Arena War.',
            'Open a car, click a colour, then the buy / order button: their garage picker (owning more than one property, or a full garage), then their SOLD page and a purchase notification.',
            'The car waits in the chosen garage (aircraft, boats and big vehicles need Pegasus, which is not here; hangar or facility vehicles need storage we do not have).',
        },
    },
    {
        id = 'garages', cat = 'Vehicles', label = 'Garages (GTA Online)',
        steps = {
            'Own a property with a garage (Property > Apartment or garage).',
            'Drive any street car into its garage entrance: it is saved in the next free spot (cop cars and the like are refused).',
            'In the garage get in a car and press accelerate: it comes out as your personal vehicle (blip; only one out at a time).',
        },
    },
    {
        id = 'mechanic', cat = 'Vehicles', label = 'Mechanic delivery: he leaves in a cab (ours)',
        steps = {
            'Own a property with a car in its garage (Property > Apartment or garage), stand by a road outside.',
            'Phone > Contacts > Mechanic, pick the garage and a car: about 5 s later he drives it over from out of sight and parks at the kerb nearby.',
            'He gets out, steps onto the pavement and phones for a cab; a Downtown Cab Co. taxi comes, he gets in the back and it drives off.',
            'Point a gun at him or hit him: he drops the phone and runs, and the cab drives off without him. The car is locked while he drives it.',
        },
    },
    {
        id = 'drivein', cat = 'Vehicles', label = 'Driving into a garage (their cutscenes)', needs2p = true,
        setup = { special = 'apartment', money = { bank = 500000 } },
        steps = {
            "Set me up asks for a property: the high-end towers (Eclipse Towers 1-4, 61, 83-85; 3 Alta St 5, 6; Del Perro Heights 7, 34, 62; Weazel Plaza 35-37; 4 Integrity Way 38, 39, 65; Richards Majestic 40, 41, 63; Tinsel Towers 42, 43, 64) and 1115 Blvd Del Perro (23) play Rockstar's real drive-in; every other garage plays their fake one.",
            'Drive any street car (or one of yours) into the garage entrance. Real: the camera inside the garage, the garage door opens, your car (a copy, with its damage) drives in past it, the door shuts. Fake: the copy slides between two camera shots.',
            'An APC with a roof part, a Caracara, Half-track, Insurgent Pick-Up Custom, Oppressor Mk II, Patriot Mil-Spec, Slamtruck, Ultralight Youga or Zhaba just fade out (theirs).',
            'With a second player as a passenger: they see the same scene on their screen and arrive in the garage with you. Someone watching from the street sees the car fade out at the entrance.',
            'A dented, shot car keeps its damage in the scene and in the garage. Dying mid-scene puts the car back where it was, and you respawn at the PD on your feet.',
            'Other players near the garage are hidden from the scene (theirs). After it you can walk, run, get in a car and fall over as normal.',
            'The car you drive in is the car itself (ours): in the garage it has every scrape, crack, torn panel and hanging bumper it had outside. Get out, walk round it, get back in and drive out: the garage door opens, it is still the same car.',
            'With a passenger: both arrive in it and both walk afterwards. A guest already in the garage sees it fade in on its spot; when the last of you who drove in leaves the garage it is put back from its record (the guest sees it blink for about a second).',
        },
    },
    {
        id = 'carjack', cat = 'Vehicles', label = "Story mode's jacks (gun and unarmed)",
        setup = { pedWeapons = { 'WEAPON_PISTOL', 'WEAPON_CARBINERIFLE' } },
        steps = {
            'M > Hijack Style: Story Mode (the default) or GTA Online.',
            'Story Mode: with a pistol or a rifle out, walk up to a stopped car with a driver (traffic at a red light) on its driver side and press F.',
            'You walk to the door, pull it open, point the gun at the driver, drag them out and get in; the door shuts. Sedans, sports cars and vans each have their own clips; a car none fits gets GTA\'s own jack.',
            'The driver runs off (a cop fights). A star only if police are within 25 m or it was a cop\'s car.',
            'Unarmed: M > Unarmed Hijack picks Franklin (the default), Michael, Trevor or GTA Online. F at a stopped car opens the door and plays that character\'s own jack (Trevor punches).',
            'Trucks: a pistol or a rifle at a Phantom, Mixer, Towtruck or Packer plays the truck clips.',
            'GTA Online style (either row), the passenger side, or a car that drives off: GTA\'s own jack (the driver pulled out by hand).',
        },
    },
    {
        id = 'vehdamage', cat = 'Vehicles', label = 'Vehicle damage that persists',
        steps = {
            'Own a property with a garage (Property > Apartment or garage) and drive a car of yours (or any street car) out.',
            'Crash it, shoot it, or use Tools > Vehicle damage: dent a side, break off a door, bonnet or boot, smash a window, burst a tyre, shoot holes, break a headlight, set engine / body / tank health.',
            'Drive it into your garage, leave, take it out again: the dents, glass, doors, tyres, headlights, bullet holes and health are as you left it.',
            'The same after logging off with it out, a server restart, the Mechanic bringing it, and the impound. Mors Mutual gives you a new car (no damage), as in Online.',
            "Scrapes come back where the car slid against something (a hidden RC car scratches them on again). Not kept (the game can't read or set them): cracked (not broken) glass, a hanging or missing bumper.",
            "LSC's Repair fixes it for good.",
        },
    },
    {
        id = 'customs', cat = 'Vehicles', label = 'Los Santos Customs (pd_carmod)',
        setup = { money = { bank = 100000 } },
        tp = vec4(-370.0, -131.0, 38.7, 250.0),
        extraTp = {
            { label = 'LSC Airport', coords = vec4(-1130.0, -1985.0, 13.2, 230.0) },
            { label = 'LSC La Mesa', coords = vec4(705.0, -1085.0, 22.4, 270.0) },
            { label = "Beeker's (Paleto)", coords = vec4(105.0, 6610.0, 31.9, 315.0) },
            { label = 'LSC Route 68', coords = vec4(1185.0, 2660.0, 37.8, 180.0) },
        },
        steps = {
            'Bring a car (any car but an emergency vehicle) and drive into the garage door as the driver: their intro drives it in.',
            "Rockstar's story-mode menu and prices: performance, body parts, respray, wheels, lights and neons, plates, windows, horns.",
            'Highlighting a row shows it on the car; Enter buys (cash first, then bank); Backspace goes back; backing out of the first page drives out.',
            'An owned car (from a car website or your garage) keeps what you buy in its saved record; a street car keeps it while it exists, and its performance parts go with it into a garage.',
            'Wanted: refused. A police car: refused.',
        },
    },
    ---------------------------------------------------------------- Economy & misc
    {
        id = 'ammunation', cat = 'Economy & misc', label = 'Ammu-Nation',
        setup = { money = { cash = 5000 } },
        tp = vec4(21.2, -1106.9, 29.8, 340.0),
        steps = {
            'pd_guns. Stand in front of the gun wall: "Press E to browse weapons". Arrow keys move from gun to gun, Enter buys.',
            'On a gun you own, Enter opens its list: ammo, attachments, tints. Space zooms, hold right mouse to turn the gun.',
            'The armour rack on the other side has its own prompt. What you buy is back after a reconnect or a death.',
        },
    },
    {
        id = 'tattoo', cat = 'Economy & misc', label = 'Tattoo parlours (pd_tattoo)', needs2p = true,
        setup = { money = { cash = 5000, bank = 50000 } },
        tp = vec4(323.58, 179.86, 103.59, 79.0),
        extraTp = { { label = 'Alamo Tattoo Studio, Sandy Shores (the other layout)', coords = vec4(1864.4, 3747.77, 33.04, 27.6) } },
        steps = {
            'Blazing Tattoo, Vinewood. You land in the box by the chair: "Press E to browse tattoos".',
            'A copy of you stands in its underwear (only you see it; others see you standing there dressed). Pick a body part, then a tattoo: it shows on the copy and the camera turns to it.',
            'Wrist, forearm and bicep tattoos: the copy holds the arm out. Right stick or drag with the left mouse button turns the camera; Left Shift (LT) zooms.',
            'Enter buys (cash first, then bank). A tattoo that overlaps one you wear replaces it (the row says which).',
            'Enter on a tattoo you wear takes it off for free; putting it back on later costs $25.',
            'Leave with Backspace: you wear what you bought. It is back after a reconnect, a death and a haircut at a barber (pd_barber).',
            'Needs 2 players: "the artist is busy with someone else", and what others see while you browse.',
        },
    },
    {
        id = 'barber', cat = 'Economy & misc', label = 'Barber shops (pd_barber)', needs2p = true,
        setup = { money = { cash = 5000, bank = 50000 } },
        tp = vec4(138.0, -1708.9, 29.29, 320.0),
        extraTp = { { label = 'Bob Mulet salon, Rockford Hills (the other layout)', coords = vec4(-816.6, -183.6, 37.57, 300.0) } },
        steps = {
            'Herr Kutz, Davis. You land in the box by the chair: "Press E to get a makeover". You sit down; the barber comes over.',
            'Pick a category, then a row: it shows on you (only you see the previews). LT/RT (Page Up/Down) change the colour, LB/RB (Q/E) the opacity; on hairstyles X (Space) switches LB/RB to the highlight.',
            'Enter buys (cash first, then bank) and she cuts it. On what you already have, in the same colours: "already have".',
            "Backspace from the first page: you get up. A hat goes back on only if it fits the new hair. The hairstyle's fade goes on with it.",
            'Needs 2 players: "the barber is busy with someone else", and others seeing you sit and get cut.',
        },
    },
    {
        id = 'clothing', cat = 'Economy & misc', label = 'Clothing shops (pd_clothing)', needs2p = true,
        setup = { money = { cash = 5000, bank = 50000 } },
        tp = vec4(425.3, -807.06, 29.49, 90.0),
        extraTp = {
            { label = 'Suburban, Hawick (mid)', coords = vec4(125.37, -223.68, 54.56, 340.0) },
            { label = 'Ponsonbys, Burton (expensive)', coords = vec4(-163.6, -304.05, 39.74, 250.0) },
            { label = 'Discount Store, Strawberry (cheap)', coords = vec4(75.65, -1392.09, 29.38, 270.0) },
        },
        steps = {
            'You land on the till circle of Binco, Textile City (cheap). E opens the shop: you are moved to the changing spot.',
            'Scrolling previews, left/right changes colour, Enter buys (cash first, then bank) or wears. Q/E turn the camera.',
            'Jackets: put one on over a T-shirt and the T-shirt stays underneath. Pick another T-shirt and it goes under the jacket.',
            '"No Jacket" (top of the jacket lists) takes the jacket off; "Nothing Under It" (shirt lists) wears it over a bare chest.',
            'Dress shirts and suit vests (Ponsonbys) only go on under a jacket that takes them: the row says why when locked.',
            'Boots: the game swaps between the tucked and untucked versions by itself; shoes that do not suit your trousers are locked.',
            'Gloves (Accessories): they stay on when you change top, and take off your watch and bracelet. "None" takes them off.',
            'Chains, necklaces, scarves and ties (Accessories): each goes with some tops only (a tie needs a collared shirt); it changes cut or comes off when you change top.',
            'Suit shop: a tux jacket is locked over jeans (the row says it does not go with your trousers). Buy suit trousers first.',
            'Wardrobe: everything you own, from any shop, free. Each tier (cheap, mid, expensive) has its own stock.',
            'Leaving (Backspace out of the menu) saves the look. Dying or /logout mid-shop ends the session cleanly.',
            'Needs 2 players: "someone is already using the changing room", and other players being hidden while you change.',
        },
    },
    {
        id = 'phone', cat = 'Economy & misc', label = 'Phone and internet (GTA Online)',
        steps = {
            'Up arrow (GTA\'s phone key) takes the phone out: your character holds it, the iFruit slides up. Arrows move, Enter opens, Backspace goes back / puts it away.',
            'First person (V): the phone in your hand shows the screen instead of the one in the corner.',
            'Email, Texts, Contacts, Quick Job, Job List and SecuroServ open empty. Settings works (theme, wallpaper, ringtone...) and is kept after a reconnect.',
            'Snapmatic: the camera viewfinder (selfie, filters, zoom); a photo only flashes, nothing is saved.',
            'Internet: the browser, full screen. Every site as in Online; buying anything ends on that site\'s "Purchase Failed" page.',
            'The phone won\'t come out while dead, underwater, aiming, or in a shop.',
        },
    },
    {
        id = 'gps', cat = 'Economy & misc', label = 'GPS app and the minimap on foot (ours)',
        steps = {
            'On foot the minimap is hidden. Up arrow, then the GPS app (bottom row, the radar icon): the minimap shows while it is open.',
            'Its list: None, your properties, your personal vehicle, then the nearest shop of each kind. Enter sets a GPS route (the tick moves to it); None removes it.',
            'Close the app or put the phone away: the minimap hides again, the route stays (it shows once you get in a vehicle).',
            'In any vehicle the minimap shows as normal; getting out hides it.',
            'Z on foot: cash and bank on and off, no big map. Z in a vehicle: cash, then the big map, then off.',
            'Main page switch "Minimap on foot only with the GPS app" turns the rule off (the minimap always shows); remembered per player.',
        },
    },
    {
        id = 'taxi', cat = 'Vehicles', label = 'Taxi: Downtown Cab Co. (GTA Online)',
        setup = { money = { cash = 2000, bank = 2000 } },
        tp = vec4(215.9, -810.2, 30.7, 160.0),
        steps = {
            'Phone > Contacts > Downtown Cab Co.: the dispatcher answers and a cab comes (40-120 m away); it honks and waits, blipped, once it has pulled over.',
            'In a cab or moving fast: nobody picks up (BUSY). Wanted: the dispatcher says why not. Calling from the PD lobby is allowed (as theirs).',
            'Hold F by the cab to get in the back (a tap is GTA\'s own entry). E by a passing cab that has dropped someone off hails it.',
            'Inside: the meter camera. A / D change the destination (the first press shows the meter), Enter goes. Backspace stops and starts, Space hurries ($1.80 instead of $1.20). The phone works; Snapmatic is greyed out.',
            'Arrived: the fare comes out of cash, then the bank for the rest. Jumping out of a moving cab or with no money: 2 stars and the driver flees.',
            'A long ride to one of the ten skip spots (LSIA, the pier, Sandy Shores...): Enter skips it for $1000 + fare (once per 48 min; gen9 only in Rockstar\'s).',
        },
    },
}

PD.testFeatureById = {}
for i = 1, #PD.testFeatures do
    PD.testFeatureById[PD.testFeatures[i].id] = PD.testFeatures[i]
end
