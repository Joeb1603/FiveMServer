-- DEV: what pd_carmod's server must refuse. Fires bad requests straight at the server through the
-- resource's dev exports and reports what it said. Nothing here should come back ok.
-- Two parts (the dev bridge waits 30 s at most for a client):
--   1. at the door: python tools/carmod/menu.py car 3 sultan, wait for the visit, menu.py leave, then
--      python tools/fivem/devexec.py --file tools/fivem/snippets/carmod_refusals.lua --timeout 40
--   2. in a visit:  python tools/carmod/menu.py car 3 sultan (drives in), then the same with a first
--      line PART = 'buys' (devexec "PART='buys' <file contents>")
local out = {}
local function said(r)
    return (r.ok and 'ACCEPTED (wrong!)' or 'refused') .. ': ' .. tostring(r.result or '')
end
local function buy(name, ...)
    out[name] = said(exports.pd_carmod:devBuy(...))
    Wait(300) -- stay clear of the purchase cooldown
end
local function enter(name, shop, net)
    out[name] = said(exports.pd_carmod:devEnterRaw(shop, net))
    Wait(200)
end

local ped = PlayerPedId()
local veh = GetVehiclePedIsIn(ped, false)
if veh == 0 then return { error = 'get in a car at shop 3 first (menu.py car 3 sultan)' } end
local net = NetworkGetNetworkIdFromEntity(veh)
local root = exports.pd_carmod:devPage(string.lower(GetDisplayNameFromVehicleModel(GetEntityModel(veh))))

if PART == 'buys' then
    if not exports.pd_carmod:devState().menu then return { error = 'not in a visit' } end
    buy('page that does not exist', 'nopage', 1, 100)
    buy('page of another car', exports.pd_carmod:devPage(PAGE_OF_OTHER or 'bati') or 'none', 1, 100)
    buy('row out of range', root, 999, 100)
    buy('a category row (opens a page)', root, 1, 0)
    buy('price too low', ENGINE_PAGE or root, ENGINE_ROW or 1, 1)
    buy('price negative', ENGINE_PAGE or root, ENGINE_ROW or 1, -100)
    buy('stale data version', ENGINE_PAGE or root, ENGINE_ROW or 1, ENGINE_PRICE or 100, 'nope')
    buy('not a number row', root, 'one', 100)
    return out
end

-- No visit yet.
buy('buy with no visit', root or 'x', 1, 100)
enter('unknown shop', 99, net)
enter('not a vehicle', 3, 0)
enter('car at another shop', 1, net)

-- Wanted.
SetPlayerWantedLevel(PlayerId(), 2, false)
SetPlayerWantedLevelNow(PlayerId(), false)
Wait(1500)
enter('while wanted', 3, net)
SetPlayerWantedLevel(PlayerId(), 0, false)
SetPlayerWantedLevelNow(PlayerId(), false)
Wait(1500)

-- An emergency vehicle at the door.
local police = joaat('police')
RequestModel(police)
local tries = 0
while not HasModelLoaded(police) and tries < 500 do Wait(10); tries = tries + 1 end
local here = GetEntityCoords(veh)
local cop = CreateVehicle(police, here.x, here.y, here.z + 3.0, GetEntityHeading(veh), true, false)
Wait(300)
SetPedIntoVehicle(ped, cop, -1)
Wait(500)
enter('a police car', 3, NetworkGetNetworkIdFromEntity(cop))
SetPedIntoVehicle(ped, veh, -1)
Wait(300)
SetEntityAsMissionEntity(cop, true, true)
DeleteVehicle(cop)

return out
