-- What a rule keeps the player from doing (their PROCESS_DISABLED_CONTROLS): getting out of the vehicle, or doing
-- anything at all. And a place that stops whoever drives into it (their IS_MY_VEHICLE_STOPPED, ciLoc_BS_StopVehicle).

local L = Mission.LOGIC
local EXIT = 75                      -- INPUT_VEH_EXIT
local NO_DRAG = 398                  -- PCF_PlayersDontDragMeOutOfCar
local BOAT_SLOW = 2.5                -- m/s
local ANCHORED_DRIVEN = 0xE3EBAAE484798530      -- SET_BOAT_REMAINS_ANCHORED_WHILE_PLAYER_IS_DRIVER
local NEAR_DROP, NEAR_DROP_UP = 10.0, 2.0

-- What still works with the controls off: looking round, talking, the radio and the horn, the landing gear, the map, the
-- phone and the pause menu (their DISABLE_PLAYER_CONTROLS_THIS_FRAME).
local STAYS = {}
for _, c in ipairs({ 0, 1, 2, 79, 80, 46, 245, 249, 81, 82, 85, 86, 113, 20, 48, 27, 19, 217 }) do STAYS[c] = true end
for c = 166, 181 do STAYS[c] = true end                 -- (F5 to F8, the phone)
for c = 187, 210 do STAYS[c] = true end                 -- (the frontend's own)

local DRIVING = { 71, 72, 76, 73, 59, 60, 75, 80, 68, 69, 70, 74, 86, 81, 82, 114, 107, 110, 89, 90, 87, 88, 113, 99, 100, 122, 115, 116,
                  129, 136, 131, 132, 123, 126, 128, 130, 133, 134 }

local function on(list, r) return list and list[r + 1] end

--- The mission vehicle this is (0-based), or nil.
local function missionVehicle(veh)
    local info = veh ~= 0 and Entity(veh).state.pdMission
    return info and info.kind == 'vehicles' and info.i or nil
end

local function nearDrop(c)
    local drop = c.s.drop
    if not drop then return false end
    for _, p in ipairs(drop.garages or { drop.pos }) do
        local at = Mission.vec(p)
        if #(c.at.xy - at.xy) <= (drop.radius or 3.0) + NEAR_DROP and math.abs(c.at.z - at.z) <= math.max(drop.radius or 3.0, 3.0) + NEAR_DROP_UP then return true end
    end
    return false
end

--- Is the player locked in their vehicle now?
local function lockedIn(c)
    if c.veh == 0 or not IsVehicleDriveable(c.veh, false) or IsEntityInWater(c.veh) and IsPedOnAnyBike(c.ped) then return false end
    local mine = missionVehicle(c.veh)
    local which = c.team.noExit[c.r + 1]
    if which ~= 0 and (not on(c.team.noExitMid, c.r) or c.mid) and (which == -1 or mine and which >> mine & 1 == 1) then return true end
    if on(c.team.noExitDrop, c.r) and mine and nearDrop(c) then return true end
    -- The next rule locks them in, and this one was about getting in: it holds already.
    if mine and c.r + 1 < c.team.rules and c.team.noExit[c.r + 2] ~= 0 then
        for _, ob in ipairs(c.s.objectives or {}) do
            if ob.kind == 'vehicles' and ob.logic == L.GO_TO and ob.i == mine then return true end
        end
        if c.mid and c.s.drop and c.s.drop.type == Mission.DROP.VEHICLE and c.s.drop.vehicle == mine then return true end
    end
    return M.state.lifted ~= nil and M.state.lifted[tostring(mine)] ~= nil      -- (hung under a Cargobob)
end

--- Is the player driving something into the drop-off that has to stop there (server/deliver.lua)? An aircraft is stopped
--- once it is down.
local function delivering(c)
    local how, drop = c.team.dropStop and c.team.dropStop[c.r + 1], c.s.drop
    if not how or how == 0 or not drop or drop.type == Mission.DROP.VEHICLE or not (c.carry or c.with) or c.waits or c.blocked then return nil end
    local d = { type = drop.type, radius = drop.radius, pos = drop.pos and Mission.vec(drop.pos), pos2 = drop.pos2 and Mission.vec(drop.pos2), garages = {} }
    for n, g in ipairs(drop.garages or {}) do d.garages[n] = Mission.vec(g) end
    if not Mission.inDrop(d, c.deliver == 'vehicles' and GetEntityCoords(c.veh) or c.at) then return nil end
    local model = GetEntityModel(c.veh)
    if (IsThisModelAHeli(model) or IsThisModelAPlane(model)) and IsEntityInAir(c.veh) then return nil end
    return { how[1], 1 }, ('%s:%s:%d:%d:drop'):format(c.s.sid, c.s.attempt, c.t, c.r)
end

--- The place the player has just driven into that stops them, as [metres, ms held], or nil. A vehicle still up in the air
--- (a helicopter coming in) isn't stopped: it has to land.
local function stopHere(c)
    if c.veh == 0 or GetPedInVehicleSeat(c.veh, -1) ~= c.ped then return nil end
    for _, ob in ipairs(c.s.objectives or {}) do
        local d = ob.kind == 'locations' and not ob.done and ob.logic == L.GO_TO and c.m.locations[ob.i + 1]
        if d and d.stop and not ob.places and Mission.inShape(d, c.at) and M.inNeededVehicle(c, d) then
            if IsEntityInAir(c.veh) then return nil end
            return d.stop, ('%s:%d:%d'):format(c.s.sid, c.r, ob.i)
        end
    end
    return delivering(c)
end

--- Is there a place of the rule to be in, and the player outside it? With the controls off for the whole rule they
--- could never get there (Lester's factory: a car that rolled on past the drop-off stood there for good).
local function outsidePlace(c)
    for _, ob in ipairs(c.s.objectives or {}) do
        local d = ob.kind == 'locations' and not ob.done and ob.logic == L.GO_TO and c.m.locations[ob.i + 1]
        if d and not ob.places and not M.inLocation(c, d) then return true end
    end
    return false
end

local still                          -- in a vehicle that is held after its delivery (client/deliver.lua)
local lock, frozen, stop             -- locked in; no controls; { veh, key, at, till } the vehicle being stopped
local dragged = false

--- Is this vehicle being held at a place for its driver (a boat by its anchor)?
function M.stopping(v) return stop ~= nil and stop.veh == v end

local function letGo()
    if stop and DoesEntityExist(stop.veh) then
        StopBringVehicleToHalt(stop.veh)
        SetVehicleHandbrake(stop.veh, false)
        if stop.anchored then
            Citizen.InvokeNative(ANCHORED_DRIVEN, stop.veh, false)
            SetBoatAnchor(stop.veh, false)
        end
    end
    stop = nil
end

CreateThread(function()
    local rule, ruleAt, stopped
    while true do
        local c = M.context()
        if c then
            local now = GetGameTimer()
            local key = ('%s:%s:%s:%s'):format(c.s.sid, c.s.attempt, c.t, c.r)
            if key ~= rule then rule, ruleAt = key, now end
            lock = lockedIn(c)
            still = M.heldStill()
            local ms = c.team.noControl[c.r + 1]
            frozen = ms == -1 and not outsidePlace(c) or ms > 0 and now - ruleAt < ms
            local how, where = stopHere(c)
            if how and not stop and stopped ~= where then
                stop = { veh = c.veh, key = where, at = now, hold = how[2] }
                -- (the handbrake first, as theirs: without it a car rolled out of a 3 m place before it stopped, 2026-12-23)
                SetVehicleHandbrake(c.veh, true)
                BringVehicleToHalt(c.veh, how[1] + 0.0, math.max(1, how[2] // 1000), false)
            end
            if not how then stopped = nil end           -- (driven off again)
            if stop and not stop.anchored and IsThisModelABoat(GetEntityModel(stop.veh)) and GetEntitySpeed(stop.veh) < BOAT_SLOW then
                stop.anchored = true                       -- (a boat is anchored once it is slow, as theirs)
                SetBoatAnchor(stop.veh, true)
                Citizen.InvokeNative(ANCHORED_DRIVEN, stop.veh, true)
            end
            if stop then
                -- Held until the place has counted it, for as long as the place says, 8 s at most when it doesn't come off.
                local over = stop.key ~= where and now - stop.at > stop.hold or now - stop.at > stop.hold + 8000
                if over or not DoesEntityExist(stop.veh) or GetVehiclePedIsIn(c.ped, false) ~= stop.veh then
                    stopped = stop.key
                    letGo()
                end
            end
        else
            rule, lock, frozen, still = nil, false, false, false
            if stop then letGo() end
        end
        if lock ~= dragged then
            dragged = lock and true or false
            SetPedConfigFlag(PlayerPedId(), NO_DRAG, dragged)
        end
        Wait(c and 100 or 500)
    end
end)

CreateThread(function()
    while true do
        if lock or frozen or stop or still then
            if lock then DisableControlAction(0, EXIT, true) end
            if stop or still then
                -- (one held after its delivery can still be got out of, as theirs)
                for _, k in ipairs(DRIVING) do if stop or k ~= EXIT then DisableControlAction(0, k, true) end end
            end
            if frozen then
                for k = 0, 360 do
                    if not STAYS[k] then DisableControlAction(0, k, true) end
                end
            end
            Wait(0)
        else
            Wait(50)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    letGo()
    if dragged then SetPedConfigFlag(PlayerPedId(), NO_DRAG, false) end
end)

exports('devLimits', function() return { lock = lock and true or false, frozen = frozen and true or false, stopping = stop ~= nil } end)
