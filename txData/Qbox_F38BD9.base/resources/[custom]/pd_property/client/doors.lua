-- The apartment's own doors, as AM_MP_PROPERTY_INT keeps them: every door their GET_PROPERTY_INTERIOR_DOORS
-- names with the default state DOORSTATE_LOCKED is locked shut while the player is inside (INIT_PROPERTY_DOORS:
-- the medium and low-end front doors, the garage doors). The high-end entrance (the one door their function
-- returns FALSE for) isn't in their door system: SERVER_CREATE_DOORS hides the map's door and puts a frozen copy
-- in its place. Locking the map's door in the door system gives the same shut, solid door. The garage elevator
-- doors (DOORSTATE_FORCE_OPEN_THIS_FRAME) are left to the map, and so is the bathroom door, which their script
-- leaves unlocked unless someone is alone in the bathroom.
-- The door system is per client (their bNetwork FALSE): each player locks the doors of the property they are in.

local LOCKED = 1          -- DOORSTATE_LOCKED
local MAX_DOORS = 12      -- MAX_DOORS_FOR_INTERIOR covers fewer; the recorded rows stop well before this

local current             -- 'property:variation' whose doors are in the system
local added = {}          -- door hashes we added

local function clear()
    for _, hash in ipairs(added) do
        if IsDoorRegisteredWithSystem(hash) then RemoveDoorFromSystem(hash) end
    end
    added = {}
    current = nil
end

local function lockDoors(property, variation)
    for door = 0, MAX_DOORS - 1 do
        local row = (variation and variation > 0 and Prop.t('GET_PROPERTY_INTERIOR_DOORS', property, door, variation))
            or Prop.t('GET_PROPERTY_INTERIOR_DOORS', property, door, -1)
        local d = row and row[2]
        if d and d.thedoordefaultstate == LOCKED and d.vcoords then
            local model = type(d.doormodel) == 'number' and d.doormodel or joaat(d.doormodel)
            local hash = joaat(('pd_property_door_%d_%d'):format(property, door))
            local c = d.vcoords
            if not IsDoorRegisteredWithSystem(hash) then
                AddDoorToSystem(hash, model, c.x + 0.0, c.y + 0.0, c.z + 0.0, false, false, false)
            end
            DoorSystemSetOpenRatio(hash, 0.0, false, true)
            DoorSystemSetDoorState(hash, LOCKED, false, true)
            added[#added + 1] = hash
        end
    end
end

CreateThread(function()
    while true do
        local property = Prop.me.stage ~= 'outside' and Prop.me.property or nil
        local want
        if property then
            local inst = LocalPlayer.state.pdProperty
            local variation = inst and inst.property == property and tonumber(inst.variation) or 0
            want = ('%d:%d'):format(property, variation or 0)
            if want ~= current then
                clear()
                lockDoors(property, variation)
                current = want
            end
        elseif current then
            clear()
        end
        Wait(500)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then clear() end
end)

--- Dev: the doors locked now ({ hash, state, open ratio }).
exports('devDoorsInside', function()
    local out = { current = current or false, stage = Prop.me.stage, property = Prop.me.property or false }
    for _, hash in ipairs(added) do
        out[#out + 1] = { hash = hash, state = DoorSystemGetDoorState(hash), ratio = DoorSystemGetOpenRatio(hash) }
    end
    return out
end)
