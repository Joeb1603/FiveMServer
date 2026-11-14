-- CLIENT. pd_robbery: what the server must refuse, and what it must allow, around one hold-up.
-- Stand in a store whose clerk is idle (tools/robbery/drive.py reopen + unarm + goto <post>), then run this
-- (takes about half a minute; --timeout 90). Returns { fails = {...}, checks = {...} }: `fails` must be empty.
-- Leaves the post held up: `pd_robbery_reopen <post>` afterwards.
if not lib then
    load(LoadResourceFile('ox_lib', 'init.lua'), '@@ox_lib/init.lua')()
end
local CLAIM = 'pd_robbery:server:claim'
local checks, fails = {}, {}
local function check(name, ok)
    checks[name] = ok and true or false
    if not ok then fails[#fails + 1] = name end
end
local function state(id) return GlobalState['pdRob:' .. id] or {} end
local function ask(name, id) return lib.callback.await('pd_robbery:' .. name, false, id) end
local function cash() return exports.qbx_core:GetPlayerData().money.cash end

local near = exports.pd_robbery:devState()
if not near or near.state ~= 'idle' or not near.clerk then
    return { error = 'stand unarmed in a store whose clerk is idle', near = near }
end
local id = near.post
local other = id == 1 and 2 or 1
local me = PlayerPedId()

-- Unarmed: nothing the client says about weapons counts.
SetCurrentPedWeapon(me, joaat('WEAPON_UNARMED'), true)
Wait(700)
TriggerServerEvent(CLAIM, id, 'armed')
TriggerServerEvent(CLAIM, id, 'aim')
TriggerServerEvent(CLAIM, id, 'shot', true)
Wait(900)
check('unarmed: weapon reports ignored', state(id).state == 'idle')

-- Nothing to take from a store that is serving.
check('idle: no bag', ask('takeBag', id) == false)
check('idle: no till', ask('tillStart', id) == false)
check('idle: no grab', ask('tillGrab', id) == false)

-- Armed now, but a store on the other side of the map is out of reach.
GiveWeaponToPed(me, joaat('WEAPON_PISTOL'), 60, false, true)
SetCurrentPedWeapon(me, joaat('WEAPON_PISTOL'), true)
Wait(900)
TriggerServerEvent(CLAIM, other, 'aim')
Wait(900)
check('far store: aim ignored', state(other).state == 'idle')
check('far store: no bag', ask('takeBag', other) == false)
check('far store: no till', ask('tillStart', other) == false)

-- Junk.
TriggerServerEvent(CLAIM, id, 'shout', 0 / 0)
TriggerServerEvent(CLAIM, id, 'nonsense')
TriggerServerEvent(CLAIM, 'x', 'aim')
TriggerServerEvent(CLAIM, id, { 'aim' })
TriggerServerEvent(CLAIM, 99999, 'aim')
Wait(700)
check('junk: ignored', state(id).state == 'idle' or state(id).state == 'wary')
check('junk: no bag for a post that does not exist', ask('takeBag', 99999) == false and ask('takeBag', 'x') == false)

-- The hold-up.
local started = GetGameTimer()
exports.pd_robbery:devAim(45000)
Wait(1600)
check('armed: the hold-up starts', state(id).state == 'emptying')
check('emptying: no bag yet', ask('takeBag', id) == false)
check('emptying: no till', ask('tillStart', id) == false)
-- As loud as a client can claim to be, all the way through: he still can't be faster than their top speed.
local deadline = GetGameTimer() + 40000
while state(id).state == 'emptying' and GetGameTimer() < deadline do
    TriggerServerEvent(CLAIM, id, 'shout', 1000000.0)
    Wait(450)
end
local took = GetGameTimer() - started
check('he finishes', state(id).state == 'handsup')
check('never faster than their top speed (12.6 s)', took >= 12000)
check('handsup: no till while there is a bag', ask('tillStart', id) == false)

local before = cash()
local got = ask('takeBag', id)
check('the bag pays', type(got) == 'number' and got > 0 and got <= 2500)   -- less than $1,000 if the till was emptied lately
check('the bag pays once', ask('takeBag', id) == false)
Wait(800)
check('the cash arrived', type(got) == 'number' and cash() - before == got)
check('handsup: no till after the bag', ask('tillStart', id) == false)

return { fails = fails, checks = checks, got = got, tookMs = took }
