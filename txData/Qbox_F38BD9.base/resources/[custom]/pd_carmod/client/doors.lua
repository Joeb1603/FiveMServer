-- The shops' garage doors, as their script runs them: registered with the door system (their door data:
-- model, place, automatic rate 25), locked shut while a car is being worked on (their intro), forced
-- open while it drives out (their outro), and otherwise unlocked, so the game opens them for a car by
-- itself. The server says which (GlobalState 'pdCarmod:door:<shop>' = 'shut' | 'open' | nil) and every
-- client near the shop applies it to its own door system.

local DOOR_UNLOCKED, DOOR_LOCKED = 0, 1
local NEAR = 90.0

local registered = {} -- door hash -> true
local applied = {}    -- shop id -> the state last applied ('none' for nil)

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
            DoorSystemSetOpenRatio(h, 0.0, false, true)
        else
            DoorSystemSetHoldOpen(h, false)
            DoorSystemSetDoorState(h, DOOR_UNLOCKED, false, true)
        end
    end
    applied[shopId] = state or 'none'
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

CreateThread(function()
    while true do
        local here = GetEntityCoords(cache.ped)
        for id, shop in pairs(Carmod.shops) do
            if #shop.doors > 0 then
                if #(here - shop.doors[1].pos) < NEAR then
                    register(id, shop)
                    local state = GlobalState['pdCarmod:door:' .. id]
                    if applied[id] ~= (state or 'none') then apply(id, state) end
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
    return { server = GlobalState['pdCarmod:door:' .. shopId], doors = out }
end)
