-- Test menu feature catalogue (data only). Shared by client and server.
--
-- The client only ever sends a feature id. The server looks the setup up in its own copy of this
-- file, so a client can't ask for items, money or jobs that aren't listed here.
--
-- Fields:
--   id, cat, label        unique id, category, menu label
--   setup                 what "Set me up" grants (all optional):
--     job = { name, grade, duty }      exports.qbx_core:SetJob (+ SetJobDuty)
--     items = { name = count }         topped up to at least this many
--     money = { cash = n, bank = n }   topped up to at least this much
--     licences = { weapon = true }     merged into metadata.licences
--     time = hour                      game time set server-wide (Renewed-Weathersync)
--     pedWeapons = { 'WEAPON_X' }      plain GTA weapons on the wheel (given client-side)
--     special = 'name'                 extra server helper (see server/testmode.lua)
--   tp, extraTp           main teleport and extra { label, coords } spots (vec4)
--   steps                 how to test it, shown in an alert dialog
--   needs2p               needs a second player for part of it

PD = PD or {}

local robberyRestart = { 'qbx_bankrobbery', 'qbx_jewelery', 'qbx_houserobbery', 'qbx_storerobbery', 'qbx_truckrobbery', 'pd_robbery' }
PD.testRestartable = robberyRestart

PD.testCategories = { 'Jobs', 'Robberies', 'Drugs', 'Property', 'Vehicles', 'Economy & misc' }

PD.testFeatures = {
    ---------------------------------------------------------------- Jobs
    {
        id = 'bus', cat = 'Jobs', label = 'Bus driver',
        setup = { job = { 'bus', 0 } },
        tp = vec4(462.22, -641.15, 28.45, 175.0),
        steps = { 'E at the depot to take a bus. The NPC route starts automatically.', 'Pick up and drop off at each stop; you are paid cash per pickup.' },
    },
    {
        id = 'garbage', cat = 'Jobs', label = 'Garbage collector',
        setup = { job = { 'garbage', 0 }, money = { bank = 1000 } },
        tp = vec4(-322.24, -1546.02, 30.02, 0.0),
        steps = { 'Talk to the NPC (ox_target): Request Route ($250 deposit).', 'Collect the bags at each stop, then return the truck and Collect Paycheck (deposit refunded).' },
    },
    {
        id = 'taxi', cat = 'Jobs', label = 'Taxi',
        setup = { job = { 'taxi', 0, true } },
        tp = vec4(895.3, -179.35, 75.0, 240.0),
        steps = { 'E at the garage to take a cab.', 'Radial (Z) > Taxi: NPC mission, meter on/off.', 'Drive the NPC to the destination to get paid. Return the cab in the parking zone.' },
    },
    {
        id = 'tow', cat = 'Jobs', label = 'Tow truck',
        setup = { job = { 'tow', 0 }, money = { bank = 1000 } },
        tp = vec4(471.39, -1311.03, 29.21, 115.0),
        extraTp = { { label = 'Flatbed rental', coords = vec4(489.65, -1331.82, 29.33, 300.0) } },
        steps = { 'Rent a flatbed at the rental zone ($250, refunded on return).', '/npc (or radial) toggles NPC jobs. /tow attaches the car; deliver to the drop-off.', 'Collect your payslip at HQ.' },
    },
    {
        id = 'trucker', cat = 'Jobs', label = 'Trucker',
        setup = { job = { 'trucker', 0 }, money = { bank = 1000 } },
        tp = vec4(153.0, -3211.68, 5.91, 270.0),
        extraTp = { { label = 'Truck storage', coords = vec4(141.12, -3204.31, 5.85, 270.0) } },
        steps = { 'Rent a truck at the storage marker ($250).', 'Drive to each store: E at the back of the truck to take a box, E at the store to deliver.', 'Do not change job mid-route: trucker events kick players who are not truckers.' },
    },
    {
        id = 'news', cat = 'Jobs', label = 'News reporter',
        setup = { job = { 'reporter', 0 } },
        tp = vec4(-598.4, -929.85, 24.0, 90.0),
        extraTp = {
            { label = 'Van garage', coords = vec4(-557.0, -925.25, 24.0, 270.0) },
            { label = 'Helipad', coords = vec4(-583.08, -930.55, 36.83, 90.0) },
        },
        steps = { 'Take the van or the helicopter.', '/newscam, /newsmic, /newsbmic.' },
    },
    {
        id = 'recycle', cat = 'Jobs', label = 'Recycling centre',
        tp = vec4(56.0, 6471.9, 31.0, 45.0),
        steps = { 'Walk into the entrance (it teleports you inside).', 'E to clock in, pick up packages, drop them at the drop point for materials.' },
    },
    {
        id = 'vineyard', cat = 'Jobs', label = 'Vineyard',
        setup = { job = { 'vineyard', 0 } },
        tp = vec4(-1877.0, 2132.0, 128.0, 0.0),
        extraTp = { { label = 'Processing', coords = vec4(-1928.8, 2059.75, 141.0, 0.0) } },
        steps = { 'E at the grape spots to pick grapes.', 'At processing: 16 grapes make grape juice, 23 grape juice makes wine.' },
    },
    {
        id = 'diving', cat = 'Jobs', label = 'Diving (coral)',
        setup = { items = { diving_gear = 1, diving_fill = 2 } },
        tp = vec4(-1684.13, -1068.91, 13.15, 0.0),
        steps = { 'Use the diving gear item to put it on (diving fill refills it).', 'The coral area is random (check the blip / message). E on each coral.', 'Sell coral to the NPC where you land.' },
    },
    {
        id = 'bossmenu', cat = 'Jobs', label = 'Boss menu (management)', needs2p = true,
        setup = { job = { 'police', 4, true }, special = 'bossmenu' },
        steps = {
            'Set me up makes you police Chief and opens the boss menu.',
            'Employee list, change grade, fire. Hiring needs a second player nearby.',
            'Society money is in Renewed-Banking (bank / ATM, society account).',
        },
    },
    {
        id = 'cityhall', cat = 'Jobs', label = 'City hall (job centre + ID)',
        setup = { licences = { weapon = true }, money = { cash = 500 } },
        tp = vec4(-262.79, -964.18, 30.22, 200.0),
        steps = { 'E at the clerk.', 'Job centre: take any public job.', 'Licences: ID card, driver licence and weapon licence cards ($50 cash each).' },
    },

    ---------------------------------------------------------------- Robberies
    {
        id = 'store_holdup', cat = 'Robberies', label = 'Store robbery: hold up the clerk',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(26.82, -1345.52, 29.5, 92.9),
        steps = {
            'Aim at the clerk: he fills a bag from the till. Shouting into your mic or a shot near him hurries him up.',
            'When his hands go up, E by the bag takes the cash. 2 stars, more for stores robbed in a row.',
            'Kill him or scare him off before the bag has anything in it, then go behind the counter: E at the till empties it by hand.',
            'Stop aiming and a clerk with a hidden gun draws it. Stand next to him while his hands are up and E searches him: that takes the gun.',
            'The store is shut for 10 minutes afterwards; Tools > Reset robbery cooldowns reopens everything.',
        },
    },
    {
        id = 'tattoo_holdup', cat = 'Robberies', label = 'Tattoo parlour: hold up the artist',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(320.9, 180.3, 103.59, 110.0),
        extraTp = { { label = 'Alamo Tattoo Studio, Sandy Shores', coords = vec4(1864.4, 3747.77, 33.04, 27.6) } },
        steps = {
            'Like a 24/7: aim at the artist and he goes to the till and fills a bag. Hands up, E by the bag takes the cash.',
            'He may have a gun (a 24/7 clerk\'s chance): stop aiming and he draws it. Search him first (E next to him) to take it.',
            'No safe in a parlour. While it is going on (and until everyone has left), the parlour does not serve.',
        },
    },
    {
        id = 'barber_holdup', cat = 'Robberies', label = 'Barber: hold up the barber',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(134.16, -1709.3, 29.29, 330.8),
        extraTp = { { label = 'Bob Mulet salon, Rockford Hills (the hairdresser walks to reception)', coords = vec4(-817.34, -185.09, 37.57, 312.1) } },
        steps = {
            'Like a 24/7: aim at the barber and she goes to the till and fills a bag. Hands up, E by the bag takes the cash.',
            "She may have a gun (a 24/7 clerk's chance): stop aiming and she draws it. Search her first (E next to her) to take it.",
            'No safe. While it is going on (and until everyone has left), the shop does not cut hair.',
        },
    },
    {
        id = 'store_safe_keypad', cat = 'Robberies', label = 'Store robbery: safe code and keypad safe',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(31.19, -1339.27, 29.5, 270.0),
        extraTp = { { label = 'The clerk', coords = vec4(26.82, -1345.52, 29.5, 92.9) } },
        steps = {
            'Hold up the clerk. Once the register is done, keep aiming and press E: he writes the safe code on a note (Sticky Note in your inventory).',
            'He may say he does not know, or write a wrong code. Fire a shot near him (or shout at him once he has answered) and ask again: a liar then gives the real one. A clerk who really does not know may run.',
            'E at the safe, type the code. Codes change every 20 minutes.',
        },
    },
    {
        id = 'store_safe_padlock', cat = 'Robberies', label = 'Store robbery: padlock safe',
        setup = { pedWeapons = { 'WEAPON_PISTOL' } },
        tp = vec4(-1220.85, -916.05, 11.33, 120.0),
        extraTp = { { label = 'The clerk', coords = vec4(-1222.83, -906.01, 12.33, 215.9) } },
        steps = { 'Hold up the clerk of this store and make him write the combination down.', 'E at the safe: safecracker minigame (rotate to each number).' },
    },
    {
        id = 'fleeca', cat = 'Robberies', label = 'Fleeca bank',
        setup = { items = { electronickit = 1, trojan_usb = 1 } },
        tp = vec4(146.92, -1046.11, 29.36, 250.0),
        extraTp = {
            { label = 'Fleeca Alta (Hawick Ave)', coords = vec4(311.15, -284.49, 54.16, 250.0) },
            { label = 'Fleeca Burton', coords = vec4(-353.82, -55.37, 49.03, 250.0) },
            { label = 'Fleeca Del Perro', coords = vec4(-1210.77, -336.57, 37.78, 300.0) },
            { label = 'Fleeca Great Ocean', coords = vec4(-2956.55, 481.74, 15.69, 0.0) },
            { label = 'Fleeca Route 68', coords = vec4(1175.96, 2712.87, 38.09, 90.0) },
        },
        steps = {
            'Use the electronic kit standing at the vault panel (where you land). The trojan USB is used with it.',
            'Win the mhacking minigame; the vault door opens after a delay.',
            'E on the 8 lockers inside (no drill needed at Fleeca).',
            'One bank robbery at a time server-wide. Tools > Reset robbery cooldowns to repeat.',
        },
    },
    {
        id = 'paleto', cat = 'Robberies', label = 'Paleto bank',
        setup = { items = { security_card_01 = 1, thermite = 2, lighter = 1, drill = 1 } },
        tp = vec4(-105.61, 6472.03, 31.62, 45.0),
        extraTp = { { label = 'Thermite gate', coords = vec4(-106.11, 6475.36, 31.62, 45.0) } },
        steps = { 'Use the security card (red) at the panel to open the vault.', 'Use thermite at the gate (needs a lighter), win the minigame.', 'Drill the lockers (E, hold for 15s+).' },
    },
    {
        id = 'pacific', cat = 'Robberies', label = 'Pacific Standard',
        setup = { items = { security_card_02 = 1, electronickit = 1, trojan_usb = 1, thermite = 3, lighter = 1, drill = 1 } },
        tp = vec4(261.95, 223.11, 106.28, 250.0),
        extraTp = {
            { label = 'Vault hack (downstairs)', coords = vec4(253.25, 228.44, 101.68, 70.0) },
            { label = 'Thermite door 1', coords = vec4(252.55, 221.15, 101.68, 160.0) },
            { label = 'Thermite door 2', coords = vec4(261.15, 215.21, 101.68, 160.0) },
        },
        steps = {
            'Use the blue security card at the upstairs door.',
            'Downstairs: electronic kit at the vault panel, win mhacking.',
            'Thermite the two inner doors, drill the 10 lockers.',
        },
    },
    {
        id = 'powerstation', cat = 'Robberies', label = 'Power stations (blackout)',
        setup = { items = { thermite = 13, lighter = 1 } },
        tp = vec4(708.92, 117.49, 80.95, 0.0),
        extraTp = {
            { label = 'Station 2', coords = vec4(670.23, 128.14, 80.95, 0.0) },
            { label = 'Station 3', coords = vec4(692.17, 160.28, 80.94, 0.0) },
            { label = 'Station (Palmer-Taylor)', coords = vec4(2835.24, 1505.68, 24.72, 0.0) },
        },
        steps = { 'Use thermite within 1.5m of a station and win the minigame.', 'Each hit disables bank alarms; 13 hits cause a city blackout for 10 minutes.' },
    },
    {
        id = 'jewelery', cat = 'Robberies', label = 'Vangelico jewellery store',
        setup = { items = { electronickit = 1 }, pedWeapons = { 'WEAPON_PUMPSHOTGUN' } },
        tp = vec4(-624.3, -215.22, 52.54, 118.0),
        extraTp = { { label = 'Inside (vitrines)', coords = vec4(-626.83, -235.35, 38.05, 30.0) } },
        steps = {
            'E at the electrical box on the roof (where you land): voltlab minigame, unlocks the door.',
            'Inside, hold a shotgun/SMG/rifle and press E at each vitrine to smash it.',
            'First smash triggers the alarm. Resets after 45 min (or Reset robbery cooldowns).',
        },
    },
    {
        id = 'houserobbery', cat = 'Robberies', label = 'House robbery',
        setup = { items = { lockpick = 3, advancedlockpick = 2, screwdriverset = 1 }, time = 23 },
        tp = vec4(495.25, -1823.31, 28.87, 50.0),
        extraTp = {
            { label = 'House 7 (Vespucci)', coords = vec4(-884.14, -1072.51, 2.53, 30.0) },
            { label = 'House 16 (Vinewood Hills)', coords = vec4(-1009.5, 479.12, 79.59, 330.0) },
            { label = 'House 22 (mansion)', coords = vec4(-174.65, 502.47, 137.42, 190.0) },
        },
        steps = {
            'Only works between 22:00 and 05:00 (Set me up sets 23:00).',
            'Use the lockpick (needs the screwdriver set) or advanced lockpick within 3m of the door.',
            'Inside: E at search spots and on loose props. (Its police alert after ~20-30s went to player cops; there is no police job now.)',
            'A house stays robbed until the resource restarts.',
        },
    },
    {
        id = 'truckrobbery', cat = 'Robberies', label = 'Armoured truck',
        setup = { job = { 'unemployed', 0 }, money = { bank = 2000 }, items = { WEAPON_STICKYBOMB = 1 } },
        tp = vec4(960.78, -216.25, 75.25, 1.8),
        steps = {
            'Cops can\'t do this mission: Set me up makes you unemployed.',
            'ox_target the dealer: start the mission ($500 bank). Drive to the blip; the truck spawns within 250m.',
            'Kill the 4 guards, plant the sticky bomb on the back (from inventory), wait 30s, loot.',
            '45 minute cooldown (Reset robbery cooldowns to repeat). The guards count as cops, so expect stars.',
        },
    },
    {
        id = 'prison', cat = 'Robberies', label = 'Prison (jail + breakout)',
        setup = { special = 'jail' },
        steps = {
            'WARNING: jailing confiscates your inventory and makes you unemployed. Checkout returns items; breaking out loses them.',
            'Set me up jails you for 5 minutes and then gives you 2 trojan USBs for the breakout.',
            'Inside: canteen, doctor, /jailtime. Breakout: hack the terminals (ox_target), then leave the area.',
            'Tools > Release me from jail ends it early.',
        },
    },

    ---------------------------------------------------------------- Drugs
    {
        id = 'cornerselling', cat = 'Drugs', label = 'Corner selling',
        setup = { items = { ['weed_white-widow'] = 20, cokebaggy = 10 } },
        steps = {
            'Go somewhere with pedestrians (e.g. Grove Street).',
            'Radial (Z) > Corner Selling. NPCs walk up; accept or decline offers.',
            'Stay within 10m of where you started. (Its 15% police alert per sale went to player cops; there is no police job now.)',
        },
    },
    {
        id = 'dealer', cat = 'Drugs', label = 'Dealer deliveries + shop',
        setup = { special = 'dealer' },
        steps = {
            'Set me up creates the test dealer "PDTest" where you are standing (open all day), or moves you to it.',
            'E to knock. Then E = dealer shop (cash), G = start a delivery mission.',
            'Blocked for now: the delivery address comes by mail, and nothing receives mail since npwd was removed (the phone\'s Email app is not hooked up yet).',
            'Deliver within 5 minutes (E at the spot) to get paid and gain dealer rep (unlocks more stock).',
        },
    },
    {
        id = 'weed', cat = 'Drugs', label = 'Weed growing',
        setup = { items = { ['weed_og-kush_seed'] = 2, weed_nutrition = 5, empty_weed_bag = 32 } },
        steps = {
            'Use a seed on open ground (or inside your property).',
            'Use nutrition on it to feed it.',
            'Growing takes ~2 real days, so use Tools > Fast-grow my plants (within 15m).',
            'At the final stage, harvest (E) with at least 16 empty weed bags.',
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
            'An owned car (bought at PDM) keeps what you buy in its garage record; a street car keeps it while it exists.',
            'Wanted: refused. A police car: refused.',
        },
    },
    {
        id = 'carwash', cat = 'Vehicles', label = 'Car wash',
        setup = { money = { cash = 100 } },
        tp = vec4(25.29, -1391.96, 29.33, 270.0),
        steps = { 'Drive a dirty car into the wash point and press E ($20).' },
    },
    {
        id = 'scrapyard', cat = 'Vehicles', label = 'Scrapyard',
        setup = { special = 'scrapcar' },
        tp = vec4(2403.51, 3127.95, 48.15, 250.0),
        extraTp = { { label = 'Scrap point', coords = vec4(2351.5, 3132.96, 48.2, 0.0) } },
        steps = {
            'E at the list point: the wanted list comes by mail, which nothing receives for now (npwd removed; the phone\'s Email app is not hooked up yet).',
            'Set me up spawns a car that is on the current wanted list next to you.',
            'Drive it into the scrap zone and press E. Owned cars can\'t be scrapped.',
        },
    },
    {
        id = 'streetrace', cat = 'Vehicles', label = 'Street race',
        setup = { money = { cash = 2000 } },
        steps = { 'Set a waypoint more than 500m away, then /createrace <stake>.', 'Other players press H within 15m of the start to join.', '/startrace, /stoprace, /quitrace.' },
    },
    {
        id = 'laprace', cat = 'Vehicles', label = 'Lap races',
        steps = {
            '/races opens the lap race menu.',
            'Create track (admin): the editor shows its keys on screen; place checkpoints, then save.',
            'Set up a race on a track, Join it, drive to the start, Start my race.',
        },
    },

    ---------------------------------------------------------------- Economy & misc
    {
        id = 'bank', cat = 'Economy & misc', label = 'Banks + ATMs',
        tp = vec4(149.46, -1042.09, 29.37, 340.0),
        steps = { 'ox_target the teller or any ATM.', 'Deposit, withdraw, transfer, society accounts. /givecash to give cash to a nearby player.' },
    },
    {
        id = 'pawnshop', cat = 'Economy & misc', label = 'Pawn shop',
        setup = { items = { goldchain = 3, rolex = 2, diamond_ring = 2, ['10kgoldchain'] = 2 } },
        tp = vec4(412.34, 314.81, 103.13, 210.0),
        steps = { 'Walk into the shop zone: sell items or melt jewellery into gold bars / diamonds.', 'Prices are random per server start.' },
    },
    {
        id = 'shops', cat = 'Economy & misc', label = '24/7, liquor, YouTool',
        setup = { money = { cash = 500 } },
        tp = vec4(25.7, -1347.3, 29.5, 270.0),
        extraTp = {
            { label = 'Liquor (Morningwood)', coords = vec4(-1393.41, -606.62, 30.32, 120.0) },
            { label = 'YouTool (Strawberry)', coords = vec4(342.99, -1298.26, 32.51, 170.0) },
        },
        steps = { 'ox_target the counter to open the shop.' },
    },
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
        id = 'blackmarket', cat = 'Economy & misc', label = 'Black market (arms)',
        setup = { items = { black_money = 100000 } },
        tp = vec4(309.09, -913.75, 56.46, 0.0),
        steps = { 'ox_target the spot. Paid in black money.' },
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
        id = 'gadgets', cat = 'Economy & misc', label = 'Fireworks, binoculars, harness',
        setup = { items = { firework1 = 2, firework2 = 2, firework3 = 2, firework4 = 2, lighter = 1, binoculars = 1, harness = 1 } },
        steps = {
            'Fireworks: use one (needs the lighter), it fires after 5s.',
            'Binoculars: use the item, BACKSPACE to exit.',
            'Seatbelt: B in a car. The harness item is a better seatbelt (loses durability).',
        },
    },
    {
        id = 'ui', cat = 'Economy & misc', label = 'Radial, emotes, scoreboard, HUD',
        steps = {
            'Z: radial menu. F5 or /e <name>: emotes (X cancels, H hands up, Y point, U ragdoll).',
            'HOME: scoreboard. F9: HUD settings. J: crouch.',
        },
    },
}

PD.testFeatureById = {}
for i = 1, #PD.testFeatures do
    PD.testFeatureById[PD.testFeatures[i].id] = PD.testFeatures[i]
end
