-- Buzzing another player's apartment (AM_MP_PROPERTY_EXT's iRequestEntryBS, AM_MP_PROPERTY_INT's MAINTAIN_BUZZER):
-- the visitor picks an owner who is at home from the building's menu; the owner hears the buzzer, is told to walk to
-- the door and there lets them in or turns them away. Let in, they come in as a guest, as an accepted invite does.

local ANSWER_MS = 60000            -- ours: how long the owner has to get to the door
local COOLDOWN = 5000              -- their buzzer sounds at most every 5 s
local RANGE = 20.0                 -- metres from the entrance: the visitor is still at the door

local waiting = {}                 -- visitor src -> { owner, key, property, entrance, at }
local last = {}                    -- visitor src -> when they last buzzed

local function atDoor(src, property, entrance)
    local ent = Prop.entrances(property)[(entrance or 0) + 1]
    return ent ~= nil and #(GetEntityCoords(GetPlayerPed(src)) - Prop.vec(ent.ventrancemarkerloc)) <= RANGE
end

local function stop(src, why)
    local w = waiting[src]
    if not w then return end
    waiting[src] = nil
    TriggerClientEvent('pd_property:client:buzzStopped', w.owner, src)
    if why then TriggerClientEvent('pd_property:client:buzzAnswer', src, false, why) end
end

RegisterNetEvent('pd_property:server:buzz', function(owner, property, entrance)
    local src = source
    owner, property, entrance = tonumber(owner), tonumber(property), tonumber(entrance) or 0
    local now = GetGameTimer()
    if not owner or not property or owner == src or not Prop.SOLD[property] then return end
    if last[src] and now - last[src] < COOLDOWN then return end
    if Instances.of(src) or not Prop.serverAlive(src) or Prop.serverWanted(src) or not atDoor(src, property, entrance) then return end
    local inst = Instances.of(owner)
    if not inst or inst.property ~= property or inst.owner ~= Owned.citizenidOf(owner) then
        TriggerClientEvent('pd_property:client:buzzAnswer', src, false, 'NO_ANSWER')
        return
    end
    last[src] = now
    stop(src)
    local w = { owner = owner, key = inst.key, property = property, entrance = entrance, at = now }
    waiting[src] = w
    TriggerClientEvent('pd_property:client:buzzed', owner, src, GetPlayerName(src))
    CreateThread(function()
        while waiting[src] == w do
            Wait(1000)
            if waiting[src] ~= w then return end
            if not GetPlayerName(src) or Instances.of(src) or not atDoor(src, property, entrance) then stop(src) return end
            local home = Instances.of(owner)
            if GetGameTimer() - w.at > ANSWER_MS or not home or home.key ~= w.key then stop(src, 'NO_ANSWER') end
        end
    end)
end)

--- The owner's answer at the door.
RegisterNetEvent('pd_property:server:buzzAnswer', function(visitor, letIn)
    local src = source
    visitor = tonumber(visitor)
    local w = visitor and waiting[visitor]
    if not w or w.owner ~= src then return end
    local inst = Instances.of(src)
    if letIn == true and inst and inst.key == w.key and atDoor(visitor, w.property, w.entrance) then
        stop(visitor)
        Prop.letIn(visitor, w.key)
        TriggerClientEvent('pd_property:client:buzzAnswer', visitor, true, w.key)
    else
        stop(visitor, 'REFUSED')
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    stop(src)
    last[src] = nil
    for visitor, w in pairs(waiting) do
        if w.owner == src then
            waiting[visitor] = nil
            TriggerClientEvent('pd_property:client:buzzAnswer', visitor, false, 'NO_ANSWER')
        end
    end
end)
