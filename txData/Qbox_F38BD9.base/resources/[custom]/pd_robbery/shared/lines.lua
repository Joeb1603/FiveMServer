-- What the shops' staff say: one entry per moment, with the spoken line the game has for it (`voice`) and what the
-- player reads (ours, none of it Rockstar's words). A kind of shop can have its own words (`guns = { ... }`) and its
-- own spoken line (`voices`). The server picks which text (server/robbery.lua, `cue`), so everybody in the shop reads
-- the same one; client/lines.lua shows it. Rockstar's lines are recorded with other words, so the texts keep to what
-- fits any of them. Texts are at most 99 characters (one text component).
-- Which voices have which line: tools/robbery/CLAUDE.md ("The clerk's lines").

local LINES = {
    -- to one player only (client/clerks.lua and the shops' own staff scripts)
    greet = {
        voice = 'SHOP_GREET',
        'Hey. Let me know if you need anything.', 'Hi there. Come on in.', 'Welcome. Have a look around.',
        guns = { 'Welcome. Look all you like, just ask before you touch.', 'Hey there. After something with a bit of kick?', 'Come on in. Everything on the wall is for sale.' },
        tattoo = { 'Hey. Got something in mind, or just looking?', 'Come in. Fresh needles, steady hands.' },
        barber = { 'Hi. Take a seat when you are ready.', 'Hello. Looking for a change?' },
    },
    greet1 = {      -- robbed once lately (server/memory.lua)
        voice = 'SHOP_GREET',
        'Oh. Hi. Sorry, we had some trouble here.', 'Hello. Please keep your hands where I can see them.', 'Hi. It has been a rough day in here.',
    },
    greet2 = {      -- and more than once
        voice = 'SHOP_GREET',
        'Buy something or get out. I\'ve had enough today.', 'I\'m watching you. Make it quick.', 'What do you want? No trouble, I warn you.',
    },
    noCops = {      -- walking in with the police after you
        voice = 'SHOP_NO_COPS',
        'I can hear those sirens. Not in here, please.', 'Whatever you did, take it somewhere else.', 'You brought the police to my shop? Out.',
    },
    bye = {
        voice = 'SHOP_GOODBYE',
        'Take care.', 'See you next time.', 'Thanks for coming in.',
    },
    -- to everybody in the shop
    mask = {        -- walked in with the face covered (server/warnings.lua)
        voice = 'SHOP_NO_ENTRY',
        'Take the mask off, or I\'m calling the police.', 'No masks in here. Take it off or leave.', 'Let me see your face, or get out of my shop.',
    },
    helmet = {
        voice = 'SHOP_NO_ENTRY',
        'Helmet off, or I\'m calling the police.', 'No helmets in here. Take it off or leave.', 'Lift that visor or get out of my shop.',
    },
    scared = {      -- a weapon is out
        voice = 'SHOP_SCARED', voices = { guns = 'SHOP_NO_WEAPON', tattoo = 'SHOP_NO_WEAPON', barber = 'SHOP_NO_WEAPON' },
        'Whoa, whoa. Put that away or leave, please.', 'Is that real? Put it away, I don\'t want trouble.', 'Easy now. Put it away and nobody gets hurt.',
        guns = { 'Hey! Nobody waves a gun around in here but me. Put it away.', 'Put that away or get out.', 'Holster it or leave, friend. House rules.' },
    },
    getout = {      -- a weapon in a masked hand: no warning, and a hand goes to the alarm
        voice = 'SHOP_NO_ENTRY',
        'Get out! Get out of my shop!', 'A mask and a gun? Out! Now!', 'No. Out. Get out of here!',
    },
    last = {        -- the second warning about a mask
        voice = 'SHOP_STUBBORN',
        'Last chance. I\'m reaching for the phone.', 'I mean it. I\'ll call the police.', 'I\'m not joking. Do it now, or I\'m calling.',
    },
    again = {       -- a face they know from a robbery
        voice = 'SHOP_NO_ENTRY',
        'You! I know that face. Get out!', 'You\'re the one who robbed me!', 'You again? Not this time.',
    },
    standoff = {    -- a gun on somebody with a mask on
        voice = 'SHOP_BRAVE',
        'See this? Turn round and walk out.', 'Not again! Out, or I shoot!', 'That\'s far enough. Get out of my shop!',
    },
    gone = {        -- they left: the gun goes away
        voice = 'GENERIC_INSULT_MED',
        'And stay out!', 'Don\'t come back.', 'That\'s right. Keep walking.',
    },
    stubborn = {    -- told to empty the till, and won't
        voice = 'SHOP_STUBBORN',
        'No. I\'ve paid enough of you already.', 'You won\'t shoot. Get out.', 'Forget it. Not one more dollar.',
    },
    called = {      -- he has had enough, and reaches for the alarm
        voice = 'SHOP_THREATENED',
        'That\'s it. I\'m calling the police.', 'Fine. The police can deal with you.', 'I warned you. I\'m calling them now.',
    },
    thanks = {      -- the mask is off, the gun away
        voice = 'GENERIC_THANKS',
        'Thank you. Now, what can I get you?', 'That\'s better. Have a look around.', 'Thanks. No hard feelings.',
    },
    held = {        -- aimed at: hands up
        voice = 'APOLOGY_NO_TROUBLE',
        'Okay, okay! My hands are up!', 'Don\'t shoot! What do you want?', 'Whoa! Easy! I\'m not moving!',
    },
    begging = {     -- a shot, with their hands up
        voice = 'GUN_BEG',
        'Please! I\'m not moving!', 'Don\'t! I\'ll do what you want!', 'Stop! Just tell me what you want!',
    },
    out = {         -- sent out into the open
        voice = 'SHOP_HURRYING',
        'All right, I\'m coming out. Easy.', 'Okay, I\'m walking. Don\'t shoot.', 'I\'m coming. Look, no tricks.',
    },
    down = {        -- on their knees
        voice = 'GUN_BEG',
        'I\'m getting down! Don\'t shoot!', 'Okay! I\'m on my knees!', 'Down, okay. Please don\'t hurt me.',
    },
    up = {          -- and on their feet again
        voice = 'APOLOGY_NO_TROUBLE',
        'Okay, I\'m getting up. Slowly.', 'All right, I\'m up. Easy.',
    },
    begin = {       -- told to: the till
        voice = 'SHOP_HURRYING',
        'Okay, okay! I\'m opening it!', 'Don\'t shoot! I\'m getting the money!', 'All right! Take it easy, it\'s yours!',
    },
    hurry = {       -- a shot near him while he fills the bag
        voice = 'SHOP_HURRYING',
        'I\'m going as fast as I can!', 'I\'m hurrying, I\'m hurrying!', 'Stop shooting! Nearly there!',
    },
    shout = {       -- shouted at
        voice = 'SHOP_REACT_TO_SHOUT',
        'Okay! No need to shout!', 'I heard you! I\'m doing it!', 'Please, my hands are shaking!',
    },
    done = {        -- the bag is full, his hands are up
        voice = 'GUN_BEG',
        'That\'s all of it. Please, just go.', 'There\'s nothing left. Take it and leave!', 'That\'s everything I have. Don\'t hurt me!',
    },
    panic = {       -- he runs
        voice = 'GENERIC_FRIGHTENED_HIGH',
        'Oh no, no, no!', 'Somebody help me!', 'Don\'t kill me!',
    },
    brave = {       -- he goes for his gun
        voice = 'SHOP_BRAVE',
        'That\'s it. Not today!', 'You picked the wrong shop!', 'I\'ve got one of those too!',
        guns = { 'You\'re robbing a gun shop? Really?', 'Wrong counter, pal!', 'You have any idea how many of these I own?' },
    },
}

--- The texts of a moment at a post.
local function texts(post, moment)
    local line = LINES[moment]
    return line and (line[post.kind] or line)
end

--- One of a moment's texts, by number; never the one said last time (`last`) if there is another.
function Rob.pickLine(post, moment, last)
    local n = #(texts(post, moment) or {})
    if n < 2 then return n end
    if not last or last > n then return math.random(n) end
    local i = math.random(n - 1)
    return i >= last and i + 1 or i
end

--- What is read and what is heard for a moment at a post; nil for a moment there is no line for.
function Rob.line(post, moment, i)
    local line = LINES[moment]
    if not line then return nil end
    return texts(post, moment)[i], line.voices and line.voices[post.kind] or line.voice
end
