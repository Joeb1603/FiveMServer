-- DEV: everything pd_guns' server must refuse. Teleports to shop 1's gun wall, starts browsing, fires
-- bad purchases straight at the server (exports.pd_guns:devBuy) and reports what it said. Nothing here
-- should come back ok. Needs a character who owns the pistol but not the SMG.
--   python tools/fivem/devexec.py --file tools/fivem/snippets/guns_buy_refusals.lua
local out = {}
local function try(name, ...)
    local r = exports.pd_guns:devBuy(...)
    out[name] = (r.ok and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(type(r.result) == 'string' and r.result or '')
    Wait(250) -- stay clear of the purchase cooldown, so every case reaches its own check
end

try('no session', 'weapon', 'WEAPON_SMG', '', 1300, 'x', 0)

local shop = exports.pd_guns:devShop(1)
local a = shop.locates[0].areas[1]
SetEntityCoords(PlayerPedId(), (a.a.x + a.b.x) / 2, (a.a.y + a.b.y) / 2, math.min(a.a.z, a.b.z) + 0.2)
Wait(3500)
TriggerEvent('pd_guns:client:devEnter', 1, 0)
Wait(6000)
local state = exports.pd_guns:devState()
if not state.inSession then return { error = 'could not start browsing', notice = state.notice } end

local smg, pistol = exports.pd_guns:devWeapon('WEAPON_SMG'), exports.pd_guns:devWeapon('WEAPON_PISTOL')
local smgClip = smg.parts[2]
try('price too low', 'weapon', 'WEAPON_SMG', '', 1, nil, 0)
try('price zero', 'weapon', 'WEAPON_SMG', '', 0, nil, 0)
try('price negative', 'weapon', 'WEAPON_SMG', '', -smg.price, nil, 0)
try('stale stock version', 'weapon', 'WEAPON_SMG', '', smg.price, 'nope', 0)
try('unknown weapon', 'weapon', 'WEAPON_NOPE', '', 100, nil, 0)
try('unknown kind', 'gift', 'WEAPON_SMG', '', smg.price, nil, 0)
try('armour at the gun wall', 'armour', 'ARMOUR_4', '', exports.pd_guns:devWeapon('ARMOUR_4').price, nil, 0)
try('armour sold as a weapon', 'weapon', 'ARMOUR_0', '', exports.pd_guns:devWeapon('ARMOUR_0').price, nil, 0)
try('part of a gun not owned', 'comp', 'WEAPON_SMG', smgClip.name, smgClip.price, nil, 0)
try('part of another gun', 'comp', 'WEAPON_PISTOL', smgClip.name, smgClip.price, nil, 0)
try('tint of a gun not owned', 'tint', 'WEAPON_SMG', '1', 100, nil, 0)
try('tint that does not exist', 'tint', 'WEAPON_PISTOL', '99', 100, nil, 0)
try('ammo for a gun not owned', 'ammo', 'WEAPON_SMG', '', smg.ammoPrice, nil, 0)
try('a gun already owned', 'weapon', 'WEAPON_PISTOL', '', pistol.price, nil, 0)
try('ammo when full', 'ammo', 'WEAPON_PISTOL', '', pistol.ammoPrice, nil, 999999)
try('non-text key', 'weapon', 12345, '', 100, nil, 0)

local equip = exports.pd_guns:devEquip('WEAPON_SMG', smgClip.name, true)
out['fit a part of a gun not owned'] = (equip.ok and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(equip.result)
equip = exports.pd_guns:devEquip('WEAPON_PISTOL', 'tint:7', true)
out['fit a tint not owned'] = (equip.ok and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(type(equip.result) == 'string' and equip.result or '')

TriggerEvent('pd_guns:client:devLeave')
Wait(1500)
return out
