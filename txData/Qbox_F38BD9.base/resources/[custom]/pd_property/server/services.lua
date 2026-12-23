-- The phone services for saved cars (AM_CONTACT_REQUESTS.sc, net_vehicle_drop.sch, net_saved_vehicles.sch):
--   * a destroyed personal vehicle (SET_SAVE_VEHICLE_AS_DESTROYED): insured, it waits for a Mors Mutual claim
--     (flagged destroyed; the owner pays the premium only when they destroyed it themselves:
--     SET_MUST_PAY_OWN_INSURANCE); not insured, it is gone (cleared from the inventory);
--   * the Mechanic (their garage list, the cars in a garage, SAFE_TO_USE_PERSONAL_VEHICLE_WITH_INT's reasons):
--     the chosen car comes to the player as the personal vehicle, 5 s after the call (VD_DELIVERY_DELAY),
--     parked on a road 25-100 m away (VD_VEHICLE_MIN / MAX_SPAWN_RANGE), no driver;
--   * Mors Mutual (their claim list per garage, the premium from GET_VEHICLE_VALUE when the owner must pay):
--     a claimed car is no longer destroyed; with no personal vehicle out it is waiting at Mors Mutual as the
--     personal vehicle (MP_SAVED_VEHICLE_RECREATE_AT_MORS_MUTUAL), otherwise back in its garage.
-- Which contacts are in the phone book (ours, from their unlocks): the Mechanic once you own a garage, Mors
-- Mutual once a car of yours is insured.

local values = (json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/values.json') or '{}') or {}).models or {}
Garage.FLAG_MUST_PAY = 16     -- MP_SAVED_VEHICLE_MUST_PAY_INSURANCE

local DELIVERY_DELAY = 5000                   -- VD_DELIVERY_DELAY
local MIN_RANGE, MAX_RANGE = 25.0, 100.0      -- VD_VEHICLE_MIN / MAX_SPAWN_RANGE
local PERSONAL_RANGE = 200.0                  -- VD_PERSONAL_RANGE: "your vehicle is already nearby"
-- Mors Mutual's lot: their two spawn searches, west side then east side.
local MORS_SPOTS = { vector3(-145.7451, -1167.9371, 24.2819), vector3(-234.9622, -1171.1130, 21.8657) }

local has = Garage.has
local pending = {}                            -- src -> { id, at }: a delivery the mechanic agreed to
local PENDING_MS = 30000                      -- a delivery nothing came of (the client's answer was lost)

local function onTheWay(src)
    local p = pending[src]
    if p and GetGameTimer() - p.at > PENDING_MS then pending[src] = nil end
    return pending[src] ~= nil
end

local function modelOf(car)
    if car.model and car.model ~= '' then return car.model:lower() end
    local info = car.hash and exports.qbx_core:GetVehiclesByHash(car.hash)
    return info and info.model and info.model:lower() or ''
end

--- Every saved car of a citizen with its owned slot: { [id] = car + slot } (no slot: in vehicle storage).
local function allCars(citizenid)
    local out = {}
    for _, car in ipairs(Storage.rows(citizenid)) do out[car.id] = car end
    for slot in pairs(Owned.get(citizenid)) do
        for _, car in ipairs(Garage.vehiclesOf(citizenid, slot)) do
            car.slot = slot
            out[car.id] = car
        end
    end
    return out
end

-- ---- destroyed ------------------------------------------------------------------------------------------

-- Written-off personal vehicles still in the world (the wreck): the insurance or the loss has been settled, so
-- a wreck a client puts right again is nobody's and can't be saved, tracked or sold as a car (Garage.writtenOff).
local writtenOff = {}   -- vehicle entity -> true
function Garage.writtenOff(veh) return writtenOff[veh] == true end
function Garage.writeOff(veh) writtenOff[veh] = true end
exports('writtenOff', function(veh) return writtenOff[veh] == true end)
AddEventHandler('entityRemoved', function(entity) writtenOff[entity] = nil end)

--- Can the server see it wrecked? The client reports IS_ENTITY_DEAD, which the server can't ask. An exploded car
--- has no health left; a sunk one keeps its health (measured 2026-11-18: engine 989, body 991 at 13 m under the
--- sea) and the server has no water natives.
local function wrecked(veh)
    return GetEntityHealth(veh) <= 0 or GetVehicleEngineHealth(veh) <= 0.0 or GetVehiclePetrolTankHealth(veh) <= 0.0
end

local function occupied(veh)
    for seat = -1, 6 do
        if GetPedInVehicleSeat(veh, seat) ~= 0 then return true end
    end
    return false
end

--- A personal vehicle was destroyed, seen by its owner's client or by the one that controls it (its owner may be
--- across the map). killer: the server id of the player who did it, or 0; the owner pays when it was them.
RegisterNetEvent('pd_property:server:pvDestroyed', function(netId, killer)
    local src = source
    local veh = NetworkGetEntityFromNetworkId(tonumber(netId) or 0)
    if veh == 0 or not DoesEntityExist(veh) then return end
    local citizenid = Entity(veh).state.pdPV
    local pv = citizenid and PV.of(citizenid)
    if not pv or veh ~= pv.entity then return end
    if src ~= pv.src and NetworkGetEntityOwner(veh) ~= src then return end
    local bySelf = tonumber(killer) == pv.src
    -- The sync of the last hit can trail the client's event: a moment for the wreck to show.
    local deadline = GetGameTimer() + 3000
    while not wrecked(veh) and GetGameTimer() < deadline do
        Wait(250)
        if not DoesEntityExist(veh) then return end
    end
    if PV.of(citizenid) ~= pv then return end      -- settled meanwhile (a second report)
    -- Anyone but the owner is believed only about a wreck the server sees too.
    if src ~= pv.src and not wrecked(veh) then return end
    -- A wreck the server can see stays where it is, written off. One it can't (a sunk car, or a car that is fine
    -- and a client that says otherwise) is removed once nobody sits in it: under water nobody sees it go, and a
    -- false report can't leave its owner the car as well as the claim.
    if not wrecked(veh) then
        local car = veh
        CreateThread(function()
            local until_ = GetGameTimer() + 60000
            while DoesEntityExist(car) and occupied(car) and GetGameTimer() < until_ do Wait(1000) end
            if DoesEntityExist(car) then DeleteEntity(car) end
        end)
    end
    local row = MySQL.single.await('SELECT flags FROM pd_property_vehicles WHERE vehicle_id = ?', { pv.id })
    if not row then return end
    PV.forget(citizenid)
    writtenOff[veh] = true
    if DoesEntityExist(veh) then
        Entity(veh).state:set('pdPV', nil, true)
        Entity(veh).state:set('vehicleid', nil, true)
    end
    if has(row.flags, Garage.FLAG_INSURED) then
        local add = Garage.FLAG_DESTROYED + (bySelf and Garage.FLAG_MUST_PAY or 0)
        MySQL.query.await('UPDATE pd_property_vehicles SET flags = (flags & ~?) | ? WHERE vehicle_id = ?',
            { Garage.FLAG_OUT + Garage.FLAG_MUST_PAY, add, pv.id })
        MySQL.query.await('UPDATE player_vehicles SET state = 1 WHERE id = ?', { pv.id })
    else
        MySQL.query.await('DELETE FROM player_vehicles WHERE id = ? AND citizenid = ?', { pv.id, citizenid })
    end
end)

-- ---- the phone book -----------------------------------------------------------------------------------

lib.callback.register('pd_property:contacts', function(src)
    local citizenid = Owned.citizenidOf(src)
    if not citizenid then return {} end
    local insured = MySQL.scalar.await('SELECT COUNT(*) FROM pd_property_vehicles WHERE citizenid = ? AND flags & ? <> 0',
        { citizenid, Garage.FLAG_INSURED }) or 0
    return { mechanic = next(Owned.get(citizenid)) ~= nil, mors = insured > 0 }
end)

-- ---- the Mechanic ---------------------------------------------------------------------------------------

--- Their garage list and each garage's cars (SETUP_GARAGES_LIST_MENU, SETUP_PERSONAL_VEHICLE_LIST_MENU): per
--- owned slot { slot, property, ok, cars = { { id, hash, status } } }; bicycles aren't brought.
lib.callback.register('pd_property:mechanicGarages', function(src)
    local citizenid = Owned.citizenidOf(src)
    if not citizenid then return {} end
    local list = Owned.get(citizenid)
    local out = {}
    for _, slot in ipairs(Prop.APT_SLOTS) do
        local entry = list[slot]
        if entry then
            local g = { slot = slot, property = entry.property, ok = false, cars = {} }
            local s = Garage.rangeOf(slot)
            local cars = Garage.vehiclesOf(citizenid, slot)
            table.sort(cars, function(a, b) return a.display < b.display end)
            for _, car in ipairs(cars) do
                if car.display - s < Garage.BIKE_INDEX then
                    local status = ''
                    if has(car.flags, Garage.FLAG_DESTROYED) then status = 'des'
                    elseif has(car.flags, Garage.FLAG_IMPOUNDED) then status = 'imp' end
                    g.cars[#g.cars + 1] = { id = car.id, hash = car.hash, status = status }
                    g.ok = true
                end
            end
            out[#out + 1] = g
        end
    end
    return out
end)

--- SAFE_TO_USE_PERSONAL_VEHICLE_WITH_INT for one car: 0, or their reason number (BB_PVUNA<n>).
local function unsafe(src, citizenid, car)
    if not car then return 1 end
    if has(car.flags, Garage.FLAG_DESTROYED) then return has(car.flags, Garage.FLAG_INSURED) and 12 or 13 end
    if has(car.flags, Garage.FLAG_IMPOUNDED) then return 8 end
    if Instances.of(src) then return 9 end
    if onTheWay(src) then return 7 end
    local pv = PV.of(citizenid)
    if pv and pv.id == car.id and DoesEntityExist(pv.entity) then
        for seat = -1, 6 do
            local ped = GetPedInVehicleSeat(pv.entity, seat)
            if ped ~= 0 and ped ~= GetPlayerPed(src) then return 3 end
        end
        if #(GetEntityCoords(pv.entity) - GetEntityCoords(GetPlayerPed(src))) < PERSONAL_RANGE then return 2 end
    end
    return 0
end

lib.callback.register('pd_property:mechanicRequest', function(src, id)
    local citizenid = Owned.citizenidOf(src)
    if not citizenid then return { ok = false, reason = 1 } end
    local car = allCars(citizenid)[tonumber(id)]
    if car and not car.slot then car = nil end       -- in storage: he only brings cars from a garage
    local why = unsafe(src, citizenid, car)
    if why ~= 0 then return { ok = false, reason = why } end
    pending[src] = { id = car.id, at = GetGameTimer() }
    return { ok = true, delay = DELIVERY_DELAY, model = modelOf(car) }
end)

-- There was nowhere to leave it (the client's spawn search): he can be asked again.
RegisterNetEvent('pd_property:server:mechanicFailed', function() pending[source] = nil end)

local function waitCreated(veh)
    local t = GetGameTimer() + 3000
    while not DoesEntityExist(veh) and GetGameTimer() < t do Wait(0) end
    return DoesEntityExist(veh)
end

--- The car made outside as the personal vehicle at pos (dressed by whichever client gets it: pdDress).
--- force: the car out now goes even with somebody (a body) in it.
local function bringOut(src, citizenid, car, pos, heading, force)
    if not car then return nil end
    local pv = PV.of(citizenid)
    if pv then PV.returnToGarage(citizenid, force) end
    Garage.removeParked(car.id)
    local veh = Garage.makeCar(car.hash ~= 0 and car.hash or car.model, pos, heading, 0)
    if not veh or not waitCreated(veh) then return nil end
    SetVehicleNumberPlateText(veh, car.plate)
    local st = Entity(veh).state
    st:set('vehicleid', car.id, true)
    Damage.made(veh, car.props)
    st:set('pdDress', { id = car.id, props = car.props }, true)
    PV.taken(src, citizenid, car, veh)
    if not GetPlayerName(src) then                     -- they left the game meanwhile
        PV.returnToGarage(citizenid, true)
        return nil
    end
    return veh
end

--- The delivery itself: the client found the spot (their spawn search near the player).
lib.callback.register('pd_property:mechanicDeliver', function(src, pos, heading)
    local p = pending[src]
    pending[src] = nil
    if not p or type(pos) ~= 'table' then return false end
    local citizenid = Owned.citizenidOf(src)
    local car = citizenid and allCars(citizenid)[p.id]
    if not car or unsafe(src, citizenid, car) ~= 0 then return false end
    pos = vector3(tonumber(pos.x) or 0.0, tonumber(pos.y) or 0.0, tonumber(pos.z) or 0.0)
    local dist = #(pos - GetEntityCoords(GetPlayerPed(src)))
    if dist < MIN_RANGE * 0.5 or dist > MAX_RANGE * 1.5 then return false end
    local veh = bringOut(src, citizenid, car, pos, tonumber(heading) or 0.0)
    return veh and NetworkGetNetworkIdFromEntity(veh) or false
end)

-- ---- Mors Mutual ----------------------------------------------------------------------------------------

local function premiumOf(car)
    if not has(car.flags, Garage.FLAG_MUST_PAY) then return 0 end
    local v = values[modelOf(car)]
    return v and v.premium or 0
end

--- Their claim menus: per owned slot with something to claim { slot, property, cars = { { id, hash, cost } } }.
lib.callback.register('pd_property:morsClaims', function(src)
    local citizenid = Owned.citizenidOf(src)
    if not citizenid then return {} end
    local list = Owned.get(citizenid)
    local out = {}
    -- Ours: cars in vehicle storage, a group with no property.
    local stored = { cars = {} }
    for _, car in ipairs(Storage.rows(citizenid)) do
        if has(car.flags, Garage.FLAG_DESTROYED) and has(car.flags, Garage.FLAG_INSURED) then
            stored.cars[#stored.cars + 1] = { id = car.id, hash = car.hash, cost = premiumOf(car) }
        end
    end
    for _, slot in ipairs(Prop.APT_SLOTS) do
        local entry = list[slot]
        if entry then
            local g = { slot = slot, property = entry.property, cars = {} }
            local cars = Garage.vehiclesOf(citizenid, slot)
            table.sort(cars, function(a, b) return a.display < b.display end)
            for _, car in ipairs(cars) do
                if has(car.flags, Garage.FLAG_DESTROYED) and has(car.flags, Garage.FLAG_INSURED) then
                    g.cars[#g.cars + 1] = { id = car.id, hash = car.hash, cost = premiumOf(car) }
                end
            end
            if #g.cars > 0 then out[#out + 1] = g end
        end
    end
    if #stored.cars > 0 then out[#out + 1] = stored end
    return out
end)

--- Takes the money: true, and what gives it back should the claim not be saved.
local function charge(src, amount)
    if amount <= 0 then return true, function() end end
    local player = exports.qbx_core:GetPlayer(src)
    local cash, bank = player.PlayerData.money.cash or 0, player.PlayerData.money.bank or 0
    if cash + bank < amount then return false end
    local fromBank = math.min(amount, bank)
    if fromBank > 0 and not player.Functions.RemoveMoney('bank', fromBank, 'pd-property-insurance') then return false end
    if amount - fromBank > 0 and not player.Functions.RemoveMoney('cash', amount - fromBank, 'pd-property-insurance') then
        if fromBank > 0 then player.Functions.AddMoney('bank', fromBank, 'pd-property-refund') end
        return false
    end
    return true, function()
        if fromBank > 0 then player.Functions.AddMoney('bank', fromBank, 'pd-property-refund') end
        if amount - fromBank > 0 then player.Functions.AddMoney('cash', amount - fromBank, 'pd-property-refund') end
    end
end

--- A claim: one car (id) or several (id = a list of them, the menu's Claim All), which all go back to their garages.
--- { ok, where = 'mors' | 'garage', net } or { ok = false, reason = 'NO_MONEY' | 'NOT_SAFE' }.
lib.callback.register('pd_property:morsClaim', function(src, id, spot)
    local citizenid = Owned.citizenidOf(src)
    if not citizenid then return { ok = false, reason = 'NOT_SAFE' } end
    local cars = allCars(citizenid)
    local claim, total = {}, 0
    local several, ask = type(id) == 'table', {}
    for _, one in ipairs(several and id or { id }) do ask[tonumber(one) or 0] = true end
    for cid, car in pairs(cars) do
        if ask[cid] and has(car.flags, Garage.FLAG_DESTROYED) and has(car.flags, Garage.FLAG_INSURED) then
            claim[#claim + 1] = car
            total = total + premiumOf(car)
        end
    end
    if #claim == 0 then return { ok = false, reason = 'NOT_SAFE' } end
    local paid, giveBack = charge(src, total)
    if not paid then return { ok = false, reason = 'NO_MONEY' } end
    -- (all the cars at once: saved, or the money goes back)
    local ids, marks = { Garage.FLAG_DESTROYED + Garage.FLAG_MUST_PAY + Garage.FLAG_OUT }, {}
    for i, car in ipairs(claim) do ids[i + 1], marks[i] = car.id, '?' end
    local okSaved, err = pcall(MySQL.query.await,
        ('UPDATE pd_property_vehicles SET flags = flags & ~? WHERE vehicle_id IN (%s)'):format(table.concat(marks, ', ')), ids)
    if not okSaved then
        print(('^1[pd_property] claim not saved for %s: %s^7'):format(citizenid, tostring(err)))
        giveBack()
        return { ok = false, reason = 'NOT_SAFE' }
    end
    for _, car in ipairs(claim) do
        -- Their claim gives a new car: none of the wreck's damage comes with it.
        local okClear, why = pcall(Damage.clear, car.id)
        if not okClear then print(('^3[pd_property] car %s claimed, its damage not cleared: %s^7'):format(car.id, tostring(why))) end
        car.props.pdDamage, car.props.windows, car.props.doors, car.props.tyres = nil, {}, {}, {}
        car.props.bodyHealth, car.props.engineHealth, car.props.tankHealth, car.props.dirtLevel = 1000, 1000, 1000, 0
    end
    -- One car, and no personal vehicle out: it waits at Mors Mutual as the personal vehicle.
    if not several and not PV.of(citizenid) and not Instances.of(src) then
        local car = claim[1]
        car.flags = 0
        local at = MORS_SPOTS[1]
        if type(spot) == 'table' and spot.x then
            local s = vector3(tonumber(spot.x) or 0.0, tonumber(spot.y) or 0.0, tonumber(spot.z) or 0.0)
            for _, m in ipairs(MORS_SPOTS) do
                if #(s - m) <= 50.0 then at = s end
            end
        end
        local veh = bringOut(src, citizenid, car, at, tonumber(spot and spot.h) or 0.0)
        if veh then return { ok = true, where = 'mors', net = NetworkGetNetworkIdFromEntity(veh) } end
    end
    return { ok = true, where = 'garage' }
end)

AddEventHandler('playerDropped', function() pending[source] = nil end)

-- For the impound (server/impound.lua): the same car-making and lookup.
Services = { bringOut = bringOut, allCars = allCars }
