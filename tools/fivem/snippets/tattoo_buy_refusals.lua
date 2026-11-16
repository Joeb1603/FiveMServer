-- DEV: everything pd_tattoo's server must refuse. Starts browsing at parlour 1, fires bad purchases and
-- removals straight at the server (exports.pd_tattoo:devBuy / devRemove) and reports what it said. Nothing
-- here should come back ok. Needs a male character who wears Top Dead Center (TAT_X7_003) and has the
-- Piston Sleeve (TAT_IE_004; or prefix OFF_LABEL = '<label>' for any tattoo bought and taken off) off.
--   python tools/fivem/devexec.py --file tools/fivem/snippets/tattoo_buy_refusals.lua
local OFF = OFF_LABEL or 'TAT_IE_004'
OFF_LABEL = nil
local out = {}
local function result(r)
    return (r.ok and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(type(r.result) == 'string' and r.result or '')
end
local function try(name, ...)
    out[name] = result(exports.pd_tattoo:devBuy(...))
    Wait(250) -- stay clear of the purchase cooldown, so every case reaches its own check
end

local worn = exports.pd_tattoo:devTattoo('TAT_X7_003', 'm')
local fresh = exports.pd_tattoo:devTattoo('TAT_FM_008', 'm')
local female = exports.pd_tattoo:devTattoo('TAT_FM_008', 'f')
local off = exports.pd_tattoo:devTattoo(OFF, 'm')
if not (worn and fresh and female and off) then return { error = 'test tattoos not found' } end

try('no session', fresh.key, fresh.price, 'x')

-- Too far from the chair, and wanted: the server refuses to start browsing.
local shop = exports.pd_tattoo:devShop(1)
local ped = PlayerPedId()
SetEntityCoords(ped, shop.browse.x + 12.0, shop.browse.y, shop.browse.z - 0.9)
Wait(2500)
TriggerEvent('pd_tattoo:client:devEnter', 1)
Wait(2500)
out['enter from too far'] = (exports.pd_tattoo:devState().inSession and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(exports.pd_tattoo:devState().notice)
SetEntityCoords(ped, shop.browse.x, shop.browse.y, shop.browse.z - 0.9)
Wait(2500)
SetPlayerWantedLevel(PlayerId(), 1, false)
SetPlayerWantedLevelNow(PlayerId(), false)
TriggerEvent('pd_tattoo:client:devEnter', 1)
Wait(2500)
out['enter while wanted'] = (exports.pd_tattoo:devState().inSession and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(exports.pd_tattoo:devState().notice)
ClearPlayerWantedLevel(PlayerId())
Wait(1500)

TriggerEvent('pd_tattoo:client:devEnter', 1)
Wait(6000)
local state = exports.pd_tattoo:devState()
if not state.inSession then return { error = 'could not start browsing', notice = state.notice, out = out } end

try('price too low', fresh.key, 1)
try('price zero', fresh.key, 0)
try('price negative', fresh.key, -fresh.price)
try('stale stock version', fresh.key, fresh.price, 'nope')
try('unknown tattoo', '1:2', 100)
try('the other body\'s tattoo', female.key, female.price)
try('a tattoo already worn', worn.key, worn.price)
try('a tattoo taken off, at its full price (the fee is due)', off.key, off.price)
try('non-text key', 12345, 100)
out['remove one not worn'] = result(exports.pd_tattoo:devRemove(fresh.key))
out['remove an unknown one'] = result(exports.pd_tattoo:devRemove('1:2'))

TriggerEvent('pd_tattoo:client:devLeave')
Wait(1500)
return out
