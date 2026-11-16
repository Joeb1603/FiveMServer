-- DEV: everything pd_barber's server must refuse. Sits down at shop 2 (Davis), fires bad purchases straight at
-- the server (exports.pd_barber:devBuy) and reports what it said. Nothing here should come back ok. Needs a
-- male character with less than the dearest face paint's price in cash and bank together.
-- It takes about 40 s (longer than the bridge waits), so it runs in a thread and leaves its result in a global:
--   python tools/fivem/devexec.py --file tools/fivem/snippets/barber_buy_refusals.lua
--   (wait 45 s) python tools/fivem/devexec.py "return BARBER_REFUSALS"
BARBER_REFUSALS = 'running'
CreateThread(function()
local out = {}
local function result(r)
    return (r.ok and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(type(r.result) == 'string' and r.result or '')
end
local function try(name, ...)
    out[name] = result(exports.pd_barber:devBuy(...))
    Wait(250) -- stay clear of the purchase cooldown, so every case reaches its own check
end

local beard = exports.pd_barber:devRow('m', 'HME_NGMP_BEARD', 10)          -- Mustache: colour and opacity bars
local hair = exports.pd_barber:devRow('m', 'HME_NGMP_HAIR', 1)             -- Buzzcut: colour and highlight
local blusher = exports.pd_barber:devRow('f', 'HME_NGMP_MAKEUP_BLUSHER', 1) -- women only
local hairPalette = exports.pd_barber:devPalette('m', 'HME_NGMP_HAIR')
if not (beard and hair and blusher and hairPalette) then BARBER_REFUSALS = { error = 'test rows not found' } return end
local notBarber -- a hair colour the barber doesn't offer
for t = 0, 63 do
    local found = false
    for _, p in ipairs(hairPalette) do if p == t then found = true end end
    if not found then notBarber = t break end
end
local good = hairPalette[1]

try('no session', 'HME_NGMP_BEARD', beard.option, good, -1, 1.0, beard.price, nil)

-- Too far from the chair, and wanted: the server refuses to seat you.
local shop = exports.pd_barber:devShop(2)
local ped = PlayerPedId()
local c = shop.anim.pos
SetEntityCoords(ped, c.x + 12.0, c.y, c.z, false, false, false, false)
Wait(2500)
TriggerEvent('pd_barber:client:devEnter', 2)
Wait(2500)
out['enter from too far'] = (exports.pd_barber:devState().inSession and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(exports.pd_barber:devState().notice)
local m = (shop.entry.a + shop.entry.b) / 2
SetEntityCoords(ped, (m.x + c.x) / 2, (m.y + c.y) / 2, c.z, false, false, false, false)
Wait(2500)
SetPlayerWantedLevel(PlayerId(), 1, false)
SetPlayerWantedLevelNow(PlayerId(), false)
TriggerEvent('pd_barber:client:devEnter', 2)
Wait(2500)
out['enter while wanted'] = (exports.pd_barber:devState().inSession and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(exports.pd_barber:devState().notice)
ClearPlayerWantedLevel(PlayerId())
Wait(1500)

TriggerEvent('pd_barber:client:devEnter', 2)
Wait(12000)
local state = exports.pd_barber:devState()
if not state.inSession then BARBER_REFUSALS = { error = 'could not sit down', notice = state.notice, out = out } return end

try('price too low', 'HME_NGMP_BEARD', beard.option, good, -1, 1.0, 1)
try('price zero', 'HME_NGMP_BEARD', beard.option, good, -1, 1.0, 0)
try('price negative', 'HME_NGMP_BEARD', beard.option, good, -1, 1.0, -beard.price)
try('stale version', 'HME_NGMP_BEARD', beard.option, good, -1, 1.0, beard.price, 'nope')
try('unknown menu', 'HME_NOPE', 1, good, -1, 1.0, 100)
try('unknown option', 'HME_NGMP_BEARD', 999, good, -1, 1.0, 100)
try('non-number option', 'HME_NGMP_BEARD', 'x', good, -1, 1.0, beard.price)
try('the other body\'s row (blusher)', 'HME_NGMP_MAKEUP_BLUSHER', blusher.option, good, -1, 1.0, blusher.price)
try('a colour the barber does not offer', 'HME_NGMP_BEARD', beard.option, notBarber, -1, 1.0, beard.price)
try('no colour where the row has one', 'HME_NGMP_BEARD', beard.option, -1, -1, 1.0, beard.price)
try('a highlight the barber does not offer', 'HME_NGMP_HAIR', hair.option, good, notBarber, 1.0, hair.price)
try('opacity off their bar', 'HME_NGMP_BEARD', beard.option, good, -1, 0.5, beard.price)
try('opacity below theirs', 'HME_NGMP_BEARD', beard.option, good, -1, 0.05, beard.price)
try('opacity above theirs', 'HME_NGMP_BEARD', beard.option, good, -1, 1.5, beard.price)
-- More than cash and bank together.
local dearest
for _, r in ipairs(exports.pd_barber:devRows('m', 'HME_NGMP_FACEPAINT')) do
    if not dearest or r.price > dearest.price then dearest = r end
end
try('more than you have', 'HME_NGMP_FACEPAINT', dearest.option, -1, -1, 1.0, dearest.price)

TriggerEvent('pd_barber:client:devLeave')
Wait(9000)
BARBER_REFUSALS = out
end)
return 'started: read BARBER_REFUSALS in 45 s'
