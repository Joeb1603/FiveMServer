-- DEV: what pd_carmod's server must refuse around Benny's. Fires bad requests straight at the server
-- through the resource's dev exports and reports what it said. Nothing here should come back ok.
-- Two parts (the dev bridge waits 30 s at most for a client):
--   1. outside any visit, in a car at Benny's door (shop BENNYS, default 6):
--      python tools/fivem/devexec.py --file tools/fivem/snippets/carmod_bennys_refusals.lua --timeout 40
--   2. in a Benny's visit with an upgradable car (drive a faction in): the same with PART = 'visit'
--      (devexec "PART='visit' <file contents>"); in an LSC visit with PART = 'lsc' (upgrade asked at LSC).
local out = {}
local function said(r)
    return (r.ok and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(r.result or '')
end
local function upgrade(name, ...)
    out[name] = said(exports.pd_carmod:devUpgrade(...))
    Wait(300)
end
local function buy(name, ...)
    out[name] = said(exports.pd_carmod:devBuy(...))
    Wait(300)
end

local bennys = BENNYS or 6
local ped = PlayerPedId()
local veh = GetVehiclePedIsIn(ped, false)
if veh == 0 then return { error = 'get in a car first' } end
local model = string.lower(GetDisplayNameFromVehicleModel(GetEntityModel(veh)))

if PART == 'visit' then
    local state = exports.pd_carmod:devState()
    if not state.menu or state.kind ~= 'bennys' then return { error = "not in a Benny's visit" } end
    local rows = exports.pd_carmod:devUpgradeRows(state.model)
    if #rows == 0 then return { error = 'this car has no upgrade: drive a faction / chino / sultan in' } end
    local up = rows[1]
    upgrade('price too low', up.page, up.index, 1)
    upgrade('price negative', up.page, up.index, -up.price)
    upgrade('stale data version', up.page, up.index, up.price, 'nope')
    upgrade('row out of range', up.page, 999, up.price)
    upgrade('page of another car', exports.pd_carmod:devPageOf('bennys', 'chino') or 'none', 0, 185000)
    upgrade('an ordinary part as an upgrade', exports.pd_carmod:devPageOf('bennys', state.model), 25, 0)
    buy('an upgrade bought as a part', up.page, up.index, up.price)
    -- The right price without the money (only asked when the player really can't pay: it would upgrade).
    local money = exports.qbx_core:GetPlayerData().money
    if money.cash + math.max(money.bank, 0) < up.price then
        upgrade('right price, not enough money', up.page, up.index, up.price)
    else
        out['right price, not enough money'] = ('skipped: the player has %d'):format(money.cash + money.bank)
    end
    return out
end

if PART == 'lsc' then
    local state = exports.pd_carmod:devState()
    if not state.menu or state.kind ~= 'lsc' then return { error = 'not in an LSC visit' } end
    local rows = exports.pd_carmod:devUpgradeRows('faction')
    upgrade('an upgrade asked at LSC', rows[1] and rows[1].page or 'none', 0, rows[1] and rows[1].price or 0)
    buy("a Benny's page bought at LSC", exports.pd_carmod:devPageOf('bennys', state.model) or 'none', 1, 0)
    return out
end

-- No visit.
upgrade('upgrade with no visit', 'x', 0, 100)
out['car accepted at the door'] = said(exports.pd_carmod:devEnterRaw(bennys, NetworkGetNetworkIdFromEntity(veh)))
out.model = model
return out
