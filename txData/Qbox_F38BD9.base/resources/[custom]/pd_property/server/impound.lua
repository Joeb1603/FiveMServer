-- The police impound (net_impound.sch, freemode_header.sch IMPOUND_PV_ON_KILL_YOURSELF):
--   * a personal vehicle is impounded when its owner, wanted, kills themself in it (Impound.start, the
--     export `impound`, for the interaction menu's Kill Yourself);
--   * once nobody alive sits in it, it is taken to a random free spot of their 16 in the yard on Davis Ave
--     (GET_PARKING_SLOT_INFO; their MP_SAVED_VEH_FLAG_IMPOUNDED_WARP), and it waits there as the personal
--     vehicle whenever its owner is in the game and has no other car out (Online's PV is always in the session);
--   * the $250 fee (iCar_impound_fee) is paid at their windows (bank first, then cash), on foot, not wanted;
--     getting into it then clears the impound; getting in without paying clears it too (stolen back: the
--     client gives 2 stars); a car towed out of the yard is no longer impounded;
--   * after 96 minutes played (their 48 game hours, MP_STAT_TOTAL_PLAYING_TIME) with the owner over 100 m
--     from it, it is destroyed (SET_SAVE_VEHICLE_AS_DESTROYED: insured, Mors Mutual replaces it; else gone).
-- The player state bag pdImpound = { since, paid, times, warp } tells the client (client/impound.lua): help,
-- the pay prompt, their wanted rules, the scenario groups.


local FEE = 250                    -- g_sMPTunables.iCar_impound_fee
local SCRAP_MINUTES = 96           -- "48 ingame hours~"
local SCRAP_RANGE = 100.0
local OCCUPIED_GRACE = 3000        -- ours: the owner is still in it, alive, for a moment after the impound

-- GET_PARKING_SLOT_INFO: their 16 spots (8 and 9 are the same spot in their table: 9 is never used with 8
-- taken, so two cars don't stand in each other).
local SPOTS = {
    { vector3(396.8110, -1643.6652, 28.2928), 140.0127 }, { vector3(401.2413, -1648.0807, 28.2928), 139.3439 },
    { vector3(411.1246, -1655.9967, 28.2928), 139.9064 }, { vector3(418.3765, -1646.2842, 28.2940), 229.6834 },
    { vector3(419.9710, -1641.7426, 28.2903), 266.1893 }, { vector3(421.0552, -1635.9493, 28.2928), 269.4205 },
    { vector3(419.6233, -1629.6582, 28.2928), 319.6136 }, { vector3(410.8506, -1636.7677, 28.2928), 231.3992 },
    { vector3(373.3945, -1623.8993, 28.2928), 138.3859 }, { vector3(373.3945, -1623.8993, 28.2928), 138.3859 },
    { vector3(393.5292, -1608.7450, 28.2928), 230.8697 }, { vector3(389.3376, -1613.0973, 28.2928), 228.0681 },
    { vector3(402.6421, -1615.9017, 28.2928), 228.3702 }, { vector3(398.3390, -1620.8989, 28.2928), 231.9081 },
    { vector3(394.6593, -1625.9562, 28.2928), 231.1938 }, { vector3(385.6364, -1634.1802, 28.2928), 140.7528 },
}

local has = Garage.has
local impounds = {}      -- citizenid -> { id, src, since, warp, paid, slot, entity, startedAt }
local times = {}         -- citizenid -> times impounded this session (MPGlobals.VehicleData.iTimesImpounded)

local function publish(citizenid)
    local imp = impounds[citizenid]
    if not imp or not GetPlayerName(imp.src) then return end
    Player(imp.src).state:set('pdImpound', { since = imp.since, paid = imp.paid, warp = imp.warp,
        times = times[citizenid] or 0, fee = FEE }, true)
end

local function setImpounded(id, on)
    if on then
        MySQL.query.await('UPDATE pd_property_vehicles SET flags = (flags & ~?) | ?, impound_minutes = 0 WHERE vehicle_id = ?',
            { Garage.FLAG_IMPOUND_PAID, Garage.FLAG_IMPOUNDED, id })
    else
        MySQL.query.await('UPDATE pd_property_vehicles SET flags = flags & ~?, impound_minutes = NULL WHERE vehicle_id = ?',
            { Garage.FLAG_IMPOUNDED + Garage.FLAG_IMPOUND_PAID, id })
    end
end

local function livingOccupant(veh)
    for seat = -1, 6 do
        local ped = GetPedInVehicleSeat(veh, seat)
        if ped ~= 0 and GetEntityHealth(ped) > 0 then return ped end
    end
    return nil
end

local function freeSlot()
    local used = {}
    for _, imp in pairs(impounds) do
        if imp.slot then used[imp.slot] = true end
    end
    -- FIND_A_RANDOM_FREE_IMPOUND_SLOT: from a random start, the next free one.
    local start = math.random(0, #SPOTS - 1)
    for i = 0, #SPOTS - 1 do
        local s = (start + i) % #SPOTS + 1
        if not used[s] and not (s == 10 and used[9]) and not (s == 9 and used[10]) then return s end
    end
    return nil
end

--- The impound is over (paid and collected, stolen back, towed out, or the car is gone).
local function clear(citizenid, how)
    local imp = impounds[citizenid]
    if not imp then return end
    impounds[citizenid] = nil
    setImpounded(imp.id, false)
    if imp.src and GetPlayerName(imp.src) then
        Player(imp.src).state:set('pdImpound', nil, true)
        if how then TriggerClientEvent('pd_property:client:impoundRetrieved', imp.src, how, imp.paid == true) end
    end
end

--- The impounded car is no more (replaced by a website purchase).
function Impound.drop(citizenid, id)
    if impounds[citizenid] and impounds[citizenid].id == id then clear(citizenid, nil) end
end

--- IMPOUND_PV_ON_KILL_YOURSELF: the player, wanted, in their personal vehicle. True when it was impounded.
function Impound.start(src, anyWanted)
    local citizenid = Owned.citizenidOf(src)
    local pv = citizenid and PV.of(citizenid)
    if not pv or not DoesEntityExist(pv.entity) then return false end
    if not anyWanted and (Player(src).state.pdWanted or 0) <= 0 then return false end
    if GetVehiclePedIsIn(GetPlayerPed(src), false) ~= pv.entity then return false end
    if impounds[citizenid] then return false end
    setImpounded(pv.id, true)
    times[citizenid] = (times[citizenid] or 0) + 1
    impounds[citizenid] = { id = pv.id, src = src, since = os.time(), warp = true, paid = false, startedAt = GetGameTimer() }
    publish(citizenid)
    return true
end
exports('impound', function(src) return Impound.start(src) end)

--- Take the car to the yard (or bring it back there for an owner who has no other car out).
local function toYard(citizenid, imp)
    local slot = imp.slot or freeSlot()
    if not slot then
        -- GET_IMPOUND_COORDS_FOR_SAVED_VEHICLE: impound full, so it is not impounded after all.
        clear(citizenid, nil)
        return
    end
    local car = Services.allCars(citizenid)[imp.id]
    if impounds[citizenid] ~= imp then return end
    if not car then clear(citizenid, nil) return end         -- sold or gone
    local spot = SPOTS[slot]
    local veh = Services.bringOut(imp.src, citizenid, car, spot[1], spot[2], true)   -- a body in it goes with it
    if not veh or impounds[citizenid] ~= imp then return end
    imp.slot, imp.entity, imp.warp = slot, veh, false
    Entity(veh).state:set('pdImpounded', true, true)
    publish(citizenid)
end

--- Destroyed after their 48 game hours (SET_SAVE_VEHICLE_AS_DESTROYED).
local function scrap(citizenid, imp)
    impounds[citizenid] = nil
    local pv = PV.of(citizenid)
    if pv and pv.id == imp.id then
        if DoesEntityExist(pv.entity) then DeleteEntity(pv.entity) end
        PV.forget(citizenid)
    end
    local row = MySQL.single.await('SELECT flags FROM pd_property_vehicles WHERE vehicle_id = ?', { imp.id })
    if row and has(row.flags, Garage.FLAG_INSURED) then
        MySQL.query.await([[UPDATE pd_property_vehicles SET flags = (flags & ~?) | ?, impound_minutes = NULL
            WHERE vehicle_id = ?]], { Garage.FLAG_OUT + Garage.FLAG_IMPOUNDED + Garage.FLAG_IMPOUND_PAID + Garage.FLAG_MUST_PAY, Garage.FLAG_DESTROYED, imp.id })
        MySQL.query.await('UPDATE player_vehicles SET state = 1 WHERE id = ?', { imp.id })
    else
        MySQL.query.await('DELETE FROM player_vehicles WHERE id = ? AND citizenid = ?', { imp.id, citizenid })
    end
    if imp.src and GetPlayerName(imp.src) then Player(imp.src).state:set('pdImpound', nil, true) end
end

--- fn(citizenid, imp) for each impounded car, one failing not stopping the rest. Over a copy: each may wait on
--- the database while others are impounded or collected.
local function each(fn)
    local list = {}
    for citizenid, imp in pairs(impounds) do list[#list + 1] = { citizenid, imp } end
    for _, e in ipairs(list) do
        if impounds[e[1]] == e[2] then
            local ok, err = pcall(fn, e[1], e[2])
            if not ok then print(('^1[pd_property] impound of %s: %s^7'):format(e[1], tostring(err))) end
        end
    end
end

-- Every second: MAINTAIN_PV_IMPOUND's warp and recovery, UPDATE_CHECK_IMPOUND_VEHICLE_IS_STILL_IN_IMPOUND.
CreateThread(function()
    while true do
        Wait(1000)
        each(function(citizenid, imp)
            local pv = PV.of(citizenid)
            local mine = pv and pv.id == imp.id and DoesEntityExist(pv.entity) and pv.entity or nil
            if imp.warp then
                if mine then
                    local who = livingOccupant(mine)
                    if not who then
                        toYard(citizenid, imp)
                    elseif GetGameTimer() - imp.startedAt > OCCUPIED_GRACE then
                        clear(citizenid, nil)       -- "vehicle is not empty clearing impound request"
                    end
                elseif not pv then
                    toYard(citizenid, imp)          -- no car out: it waits in the yard
                end
            elseif not mine then
                imp.entity, imp.slot = nil, nil
                if not pv then imp.warp = true end  -- deleted (another car came out, then went back)
            else
                local owner = GetPlayerPed(imp.src)
                if GetPedInVehicleSeat(mine, -1) == owner or GetVehiclePedIsIn(owner, false) == mine then
                    Entity(mine).state:set('pdImpounded', nil, true)
                    clear(citizenid, 'collected')
                elseif not Impound.inYard(GetEntityCoords(mine)) then
                    Entity(mine).state:set('pdImpounded', nil, true)
                    clear(citizenid, 'towed')
                end
            end
        end)
    end
end)

-- Every minute played: their impound clock; destroyed at 96 with the owner away from it.
CreateThread(function()
    while true do
        Wait(60000)
        each(function(citizenid, imp)
            MySQL.query.await('UPDATE pd_property_vehicles SET impound_minutes = impound_minutes + 1 WHERE vehicle_id = ?', { imp.id })
            local row = MySQL.single.await('SELECT impound_minutes FROM pd_property_vehicles WHERE vehicle_id = ?', { imp.id })
            local minutes = row and row.impound_minutes or 0
            if minutes > SCRAP_MINUTES then
                local far = not imp.entity or not DoesEntityExist(imp.entity)
                    or #(GetEntityCoords(imp.entity) - GetEntityCoords(GetPlayerPed(imp.src))) > SCRAP_RANGE
                if far then scrap(citizenid, imp) end
            end
        end)
    end
end)

--- Paying at the window (MAINAIN_PV_GATE_FINE / PV_GATE_FINE_TRANSACTION).
lib.callback.register('pd_property:impoundPay', function(src)
    local citizenid = Owned.citizenidOf(src)
    local imp = citizenid and impounds[citizenid]
    if not imp or imp.paid then return { ok = false } end
    local ped = GetPlayerPed(src)
    if GetEntityHealth(ped) <= 0 or GetVehiclePedIsIn(ped, false) ~= 0 then return { ok = false } end
    if (Player(src).state.pdWanted or 0) > 0 then return { ok = false } end
    if not Impound.inFine(GetEntityCoords(ped)) then return { ok = false } end
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return { ok = false } end
    local bank, cash = player.PlayerData.money.bank or 0, player.PlayerData.money.cash or 0
    if bank + cash < FEE then return { ok = false, label = 'MP_IMPOUND_CASHB' } end
    local fromBank = math.min(FEE, bank)
    if fromBank > 0 and not player.Functions.RemoveMoney('bank', fromBank, 'pd-property-impound') then return { ok = false } end
    if FEE - fromBank > 0 and not player.Functions.RemoveMoney('cash', FEE - fromBank, 'pd-property-impound') then
        if fromBank > 0 then player.Functions.AddMoney('bank', fromBank, 'pd-property-refund') end
        return { ok = false }
    end
    imp.paid = true
    publish(citizenid)
    local okSaved, err = pcall(MySQL.query.await, 'UPDATE pd_property_vehicles SET flags = flags | ? WHERE vehicle_id = ?',
        { Garage.FLAG_IMPOUND_PAID, imp.id })
    if not okSaved then
        print(('^1[pd_property] impound fee not saved for %s: %s^7'):format(citizenid, tostring(err)))
        imp.paid = false
        publish(citizenid)
        if fromBank > 0 then player.Functions.AddMoney('bank', fromBank, 'pd-property-refund') end
        if FEE - fromBank > 0 then player.Functions.AddMoney('cash', FEE - fromBank, 'pd-property-refund') end
        return { ok = false }
    end
    return { ok = true, label = 'MP_IMPOUND_OK' }
end)

-- Loading in: an impounded car waits in the yard (their PV creation sets IMPOUNDED_WARP for it).
local function load(src)
    local citizenid = Owned.citizenidOf(src)
    if not citizenid or impounds[citizenid] then return end
    local row = MySQL.single.await([[SELECT vehicle_id, flags FROM pd_property_vehicles WHERE citizenid = ? AND flags & ? <> 0
        AND flags & ? = 0 LIMIT 1]], { citizenid, Garage.FLAG_IMPOUNDED, Garage.FLAG_DESTROYED })
    if not row or impounds[citizenid] or not GetPlayerName(src) then return end
    impounds[citizenid] = { id = row.vehicle_id, src = src, since = os.time(), warp = true, paid = has(row.flags, Garage.FLAG_IMPOUND_PAID), startedAt = GetGameTimer() }
    publish(citizenid)
end

RegisterNetEvent('QBCore:Server:OnPlayerLoaded', function() load(source) end)

local function forget(src)
    for citizenid, imp in pairs(impounds) do
        if imp.src == src then impounds[citizenid] = nil times[citizenid] = nil end
    end
end
AddEventHandler('playerDropped', function() forget(source) end)
AddEventHandler('QBCore:Server:OnPlayerUnload', function(src) forget(src) end)

CreateThread(function()
    DB.wait()
    Wait(1000)
    for _, id in ipairs(GetPlayers()) do load(tonumber(id)) end
end)

-- Dev: impound the player's personal vehicle as Kill Yourself would, wanted or not.
exports('devImpound', function(src) return Impound.start(src, true) end)
exports('devImpoundState', function(src)
    local citizenid = Owned.citizenidOf(src)
    local imp = citizenid and impounds[citizenid]
    return imp and { id = imp.id, slot = imp.slot, warp = imp.warp, paid = imp.paid, times = times[citizenid],
                     net = imp.entity and DoesEntityExist(imp.entity) and NetworkGetNetworkIdFromEntity(imp.entity) or nil } or false
end)
