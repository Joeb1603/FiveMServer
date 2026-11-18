-- The shops' garage doors, as their script runs them: registered with the door system (their door data:
-- model, place, automatic rate 25), locked shut while a car is being worked on (their intro), forced
-- open while it drives out (their outro). The server says which (GlobalState 'pdCarmod:door:<shop>' =
-- 'shut' | 'open') and every client near the shop applies it to its own door system.
-- Otherwise their CHECK_CARMOD_SHOP_ENTRY keeps the door locked (so a refused or wanted car faces a shut
-- door) unless someone is in: a player inside the shop, the player's last car inside, or a player's car
-- in the doorway while the door is open (IS_CARMOD_VEHICLE_INTERSECTING_SHOP_DOOR). Online shares that
-- through a shop flag; here every client works it out for the players it can see.

local DOOR_UNLOCKED, DOOR_LOCKED = 0, 1
local NEAR = 90.0

local registered = {} -- door hash -> true
local applied = {}    -- shop id -> the state last applied ('none' for nil)
local snapPending = {} -- shop id -> true: 'shut' waits for the fade to snap the door closed

local function hashOf(shopId, i) return joaat(('pd_carmod_door_%d_%d'):format(shopId, i)) end

local function apply(shopId, state)
    for i in ipairs(Carmod.shops[shopId].doors) do
        local h = hashOf(shopId, i)
        if state == 'open' then
            DoorSystemSetDoorState(h, DOOR_UNLOCKED, false, true)
            DoorSystemSetHoldOpen(h, true)
        elseif state == 'shut' then
            DoorSystemSetHoldOpen(h, false)
            DoorSystemSetDoorState(h, DOOR_LOCKED, false, true)
            -- Theirs snaps it shut (ratio 0) under the intro's fade. The server says 'shut' as the car is
            -- accepted, while it is still braking in view: snapping then made the door slam down (feedback
            -- 2026-11-17). Until the screen is faded, it rolls down at its rate; the thread snaps it then.
            if IsScreenFadedOut() then DoorSystemSetOpenRatio(h, 0.0, false, true) else snapPending[shopId] = true end
        elseif state == 'locked' then
            DoorSystemSetHoldOpen(h, false)
            DoorSystemSetDoorState(h, DOOR_LOCKED, false, true)
        else
            DoorSystemSetHoldOpen(h, false)
            DoorSystemSetDoorState(h, DOOR_UNLOCKED, false, true)
        end
    end
    applied[shopId] = state
end

local interiors = {} -- shop id -> interior id (found from the mechanic's spot, inside the shop)

local function inShop(shop, id, entity)
    if not interiors[id] or interiors[id] == 0 then interiors[id] = GetInteriorAtCoords(shop.keeper.pos.x, shop.keeper.pos.y, shop.keeper.pos.z) end
    return interiors[id] ~= 0 and GetInteriorFromEntity(entity) == interiors[id]
end

local function inDoorway(shop, id, veh)
    local min, max = GetModelDimensions(GetEntityModel(veh))
    local door = shop.doors[1]
    return #(GetEntityCoords(veh) - door.pos) <= (max.y - min.y) and DoorSystemGetOpenRatio(hashOf(id, 1)) > 0.1
end

-- Their rule for a door nobody is being served behind: free while someone is in, else locked.
local function freeOrLocked(shop, id)
    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        if inShop(shop, id, ped) then return 'free' end
        local veh = GetVehiclePedIsIn(ped, false)
        if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped and inDoorway(shop, id, veh) then return 'free' end
    end
    local last = GetPlayersLastVehicle()
    if last ~= 0 and DoesEntityExist(last) and IsVehicleSeatFree(last, -1)
        and (inShop(shop, id, last) or inDoorway(shop, id, last)) then
        return 'free'
    end
    return 'locked'
end

local function register(shopId, shop)
    for i, door in ipairs(shop.doors) do
        local h = hashOf(shopId, i)
        if not registered[h] then
            if not IsDoorRegisteredWithSystem(h) then
                AddDoorToSystem(h, door.model, door.pos.x, door.pos.y, door.pos.z, false, false, true)
            end
            DoorSystemSetAutomaticRate(h, door.rate + 0.0, false, false)
            registered[h] = true
            applied[shopId] = nil
        end
    end
end

local function unregister(shopId)
    for i in ipairs(Carmod.shops[shopId].doors) do
        local h = hashOf(shopId, i)
        if registered[h] then
            DoorSystemSetHoldOpen(h, false)
            RemoveDoorFromSystem(h)
            registered[h] = nil
        end
    end
    applied[shopId] = nil
end

-- A state this client applies at once, ahead of the server's (the outro's open door), for up to 3 s.
local local_ = {}
function Carmod.doorNow(shopId, state)
    local_[shopId] = { state = state, untilMs = GetGameTimer() + 3000 }
    if registered[hashOf(shopId, 1)] then apply(shopId, state) end
end

CreateThread(function()
    while true do
        local here = GetEntityCoords(cache.ped)
        for id, shop in pairs(Carmod.shops) do
            if #shop.doors > 0 then
                if #(here - shop.doors[1].pos) < NEAR then
                    register(id, shop)
                    local state = GlobalState['pdCarmod:door:' .. id] or freeOrLocked(shop, id)
                    if local_[id] and (local_[id].untilMs < GetGameTimer() or state == local_[id].state) then local_[id] = nil end
                    if local_[id] then state = local_[id].state end
                    if applied[id] ~= state then snapPending[id] = nil apply(id, state) end
                    if snapPending[id] and applied[id] == 'shut' and IsScreenFadedOut() then
                        for i in ipairs(shop.doors) do DoorSystemSetOpenRatio(hashOf(id, i), 0.0, false, true) end
                        snapPending[id] = nil
                    end
                elseif applied[id] then
                    unregister(id)
                end
            end
        end
        Wait(250)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for id in pairs(Carmod.shops) do unregister(id) end
end)

-- Dev: the door state as this client sees it.
exports('devDoors', function(shopId)
    local out = {}
    for i in ipairs(Carmod.shops[shopId].doors) do
        local h = hashOf(shopId, i)
        out[i] = { registered = IsDoorRegisteredWithSystem(h), state = DoorSystemGetDoorState(h), ratio = DoorSystemGetOpenRatio(h) }
    end
    return { server = GlobalState['pdCarmod:door:' .. shopId], applied = applied[shopId], doors = out }
end)
