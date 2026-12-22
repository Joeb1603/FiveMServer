-- The mission's doors (their sSelectedDoor), set on each member's own client through the game's door system: a door
-- starts locked, swinging free or held at an open ratio, and changes when its team reaches its update rule (the
-- Fleeca bank: the front doors unlock when the crew may go in, the vault door swings open after the hack).
-- Every door added here is taken out of the door system again when the run ends.

local added = {}                    -- door index -> { id, key } (the state applied last)
local LOCKED, UNLOCKED = 1, 0
local SWING_DEGREES = 90.0          -- a plain object standing in for a door: a full open ratio is a quarter turn
local SWING_MS = 2500

local function idOf(i) return joaat(('pd_mission_door_%d'):format(i)) end

local function apply(i, d, updated)
    local id = idOf(i)
    local key = updated and 'updated' or 'start'
    local have = added[i]
    if not have then
        if IsDoorRegisteredWithSystem(id) then RemoveDoorFromSystem(id) end
        AddDoorToSystem(id, d.model, d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, false, false, false)
        have = { id = id }
        added[i] = have
    end
    if have.key == key then return end
    have.key = key
    local ratio = (updated and d.ratioUpdated or d.ratio or 0.0) + 0.0
    local free = updated and d.freeUpdated or (not updated and d.free)
    local locked = not free and (not updated and d.locked or ratio ~= 0.0)
    if ratio ~= 0.0 then DoorSystemSetOpenRatio(id, ratio, false, false) end
    DoorSystemSetDoorState(id, locked and LOCKED or UNLOCKED, false, false)
    if free then DoorSystemSetHoldOpen(id, false) end
    have.ratio = ratio
    if have.want == nil then have.want, have.at = locked and LOCKED or UNLOCKED, GetGameTimer() end
end

--- Some of their doors are plain map objects the door system doesn't move (the Fleeca vault door: its state and
--- heading stayed as they were). Such an object is turned by hand: frozen, and swung to its open ratio of a
--- quarter turn over a couple of seconds. Its first heading is kept to put it back when the run ends.
local function swing(i, d)
    local have = added[i]
    if not have or have.system then return end
    local obj = GetClosestObjectOfType(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, 1.5, d.model, false, false, false)
    if obj == 0 then return end
    if have.system == nil then
        -- A real door takes the state it was given: told to lock, it reads locked a moment later. (Only a
        -- lock tells them apart; a door that never starts locked is left to the door system.)
        if have.want ~= LOCKED or GetGameTimer() - have.at < 1000 then return end
        have.system = DoorSystemGetDoorState(have.id) == LOCKED
        if have.system then return end
    end
    have.obj = obj
    have.heading = have.heading or GetEntityHeading(obj)
    local target = (have.heading + (have.ratio or 0.0) * SWING_DEGREES) % 360.0
    if have.moving then return end
    if have.swungTo == target then
        -- (the place streamed out and in again: the game makes the object anew, shut)
        if math.abs(((GetEntityHeading(obj) - target + 540.0) % 360.0) - 180.0) > 2.0 then
            FreezeEntityPosition(obj, true)
            SetEntityHeading(obj, target)
        end
        return
    end
    have.swungTo, have.moving = target, true
    CreateThread(function()
        FreezeEntityPosition(obj, true)
        local from, t0 = GetEntityHeading(obj), GetGameTimer()
        local delta = ((target - from + 540.0) % 360.0) - 180.0
        while DoesEntityExist(obj) and GetGameTimer() - t0 < SWING_MS do
            SetEntityHeading(obj, (from + delta * ((GetGameTimer() - t0) / SWING_MS)) % 360.0)
            Wait(0)
        end
        if DoesEntityExist(obj) then SetEntityHeading(obj, target) end
        have.moving = nil
    end)
end

local function clear()
    for i, have in pairs(added) do
        if have.obj and have.heading and DoesEntityExist(have.obj) then SetEntityHeading(have.obj, have.heading) end
        if IsDoorRegisteredWithSystem(have.id) then RemoveDoorFromSystem(have.id) end
        added[i] = nil
    end
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission and M.mission.doors then
            for n, d in ipairs(M.mission.doors) do
                local rule = s.rules and s.rules[tostring(d.team)]
                local updated = d.rule >= 0 and d.team >= 0 and rule ~= nil and rule >= d.rule
                apply(n - 1, d, updated)
                swing(n - 1, d)
            end
            Wait(400)
        else
            if next(added) then clear() end
            Wait(1000)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then clear() end
end)

exports('devDoors', function()
    local out = {}
    for i, have in pairs(added) do
        out[tostring(i)] = { key = have.key, state = DoorSystemGetDoorState(have.id), ratio = DoorSystemGetOpenRatio(have.id),
                             system = have.system, swungTo = have.swungTo }
    end
    return out
end)
