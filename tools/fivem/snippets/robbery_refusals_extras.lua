-- CLIENT. pd_robbery: what the server must refuse, and allow, about the safe code and the search.
-- First fix the rolls and stand in front of an idle store that has a safe:
--   python tools/robbery/drive.py unarm + roll <post> honest unarmed + reopen <post> + goto <post> + wait 11500
-- then run this. It takes about 45 s, longer than the dev bridge waits for an answer, so it runs in the
-- background and leaves its result in the global ROB_EXTRAS: read it afterwards with
--   python tools/fivem/devexec.py "return ROB_EXTRAS"
-- { fails = {...}, checks = {...} }: `fails` must be empty. Leaves the post held up: `pd_robbery_reopen <post>`.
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
local function notes() return exports.ox_inventory:Search('count', 'stickynote') or 0 end

local near = exports.pd_robbery:devState()
if not near or near.state ~= 'idle' or not near.clerk then
    return { error = 'stand unarmed in front of a store whose clerk is idle', near = near }
end

ROB_EXTRAS = nil
CreateThread(function()
local id = near.post
local me = PlayerPedId()
local clerk = NetworkGetEntityFromNetworkId(state(id).net)
local pistol = joaat('WEAPON_PISTOL')

check('idle: no code', ask('demandCode', id) == false)
check('idle: no search', ask('searchStart', id) == false)

GiveWeaponToPed(me, pistol, 60, false, true)
SetCurrentPedWeapon(me, pistol, true)
Wait(900)
exports.pd_robbery:devAim(120000)
Wait(1600)
check('the hold-up starts', state(id).state == 'emptying')
check('emptying: no code', ask('demandCode', id) == false)
check('emptying: no search', ask('searchStart', id) == false)
local deadline = GetGameTimer() + 40000
while state(id).state == 'emptying' and GetGameTimer() < deadline do
    TriggerServerEvent(CLAIM, id, 'shout', 1.0)
    Wait(450)
end
check('he finishes', state(id).state == 'handsup')

-- The code is only for somebody aiming a weapon at him.
exports.pd_robbery:devAim(0)
Wait(1900)
check('not aiming: no code', ask('demandCode', id) == false)
SetCurrentPedWeapon(me, joaat('WEAPON_UNARMED'), true)
Wait(700)
exports.pd_robbery:devAim(3000)
Wait(1900)
check('unarmed: no code', ask('demandCode', id) == false)
SetCurrentPedWeapon(me, pistol, true)
Wait(900)
exports.pd_robbery:devAim(120000)
Wait(1200)

local before = notes()
check('aiming: he writes', ask('demandCode', id) == 'writing')
check('writing: not asked twice', ask('demandCode', id) == false)
check('writing: no search', ask('searchStart', id) == false)
Wait(7500)
check('one note arrived', notes() - before == 1)
check('asked again: already gave it', ask('demandCode', id) == 'already')
Wait(500)
check('still one note', notes() - before == 1)

-- The search is for somebody within reach.
check('search from the customer side refused', ask('searchStart', id) == false)
check('search end without a start refused', ask('searchEnd', id) == false)
local beside = GetOffsetFromEntityInWorldCoords(clerk, -0.9, 0.0, 0.0)
SetEntityCoordsNoOffset(me, beside.x, beside.y, beside.z, false, false, false)
Wait(900)
check('within reach: search starts', ask('searchStart', id) == true)
check('search ended at once refused', ask('searchEnd', id) == false)
check('search starts again', ask('searchStart', id) == true)
Wait(3200)
local found = ask('searchEnd', id)
check('search gives a result', type(found) == 'table' and found.weapon == nil)
check('second search refused', ask('searchStart', id) == false)

ROB_EXTRAS = { fails = fails, checks = checks, found = found }
end)
return 'started: read ROB_EXTRAS in about 50 s'
