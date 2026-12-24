-- Mission peds that fly a route (their goto tasks, sAssociatedGotoTaskData: the Fleeca finale's Cargobob comes in
-- over the bridge and then creeps along the road for the Kuruma to drive under), and what a Cargobob does with a
-- vehicle delivered to it. Run by whichever client owns the pilot; how far along the route it is is on the ped
-- (state bag pdMissionRoute), so a new owner carries on from there.
-- Only helicopter pilots for now: peds that walk or drive their routes stay where they are placed (their ped
-- brain decides when those start, and it isn't built).

local ARRIVE = 18.0                 -- this near a point (on the map) the pilot has arrived
local ARRIVE_HIGH = 15.0
local DEFAULT_SPEED = 20.0
local MISSION_GOTO = 4
local MAINTAIN_HEIGHT = 4096        -- their HF_MaintainHeightAboveTerrain
local HANG_UNDER = -6.5             -- a lifted vehicle's place under the Cargobob when it is fixed there by hand
local ROPE_MS = 4000

local tasked = {}                   -- ped -> the target it was last given (to give a task once, not every look)
local HANG_MS = 2500
local hangs = {}                    -- ped -> since when it hangs still short of its point, though told to fly there
local lifting = {}                  -- vehicle index -> { at, hard } while this client hangs it under the Cargobob

--- Their TASK_PED_GOTO_ANY_MEANS for a pilot (FM_Mission_Controller_Peds_Body): with the mission's heli settings
--- (build.py heli_goto: the Fleeca Cargobob's), a fly height, the point's arrival height as the least height above
--- the terrain (or the ped's own), a 5 m arrival and their heli mode (HF_MaintainHeightAboveTerrain: it follows the
--- ground's rise and fall, as it must over the Zancudo bridge). Without them theirs is a go-to by any means, the
--- pilot at its own height: the point's height is its least height then.
local function fly(ped, heli, to, speed, height, h)
    local least = math.max(0, math.floor(height + 0.5))
    if h then
        TaskHeliMission(ped, heli, 0, 0, to.x, to.y, to.z, MISSION_GOTO, speed + 0.0, 5.0, -1.0, h.flyHeight or 0, h.minHeight or least,
                        -1.0, h.mode or 0)
    else
        TaskHeliMission(ped, heli, 0, 0, to.x, to.y, to.z, MISSION_GOTO, speed + 0.0, 5.0, -1.0, 0, least, -1.0, MAINTAIN_HEIGHT)
    end
    SetPedKeepTask(ped, true)
end

-- Off-screen (ours, as client/brain.lua's off-screen flight): far from every player GTA runs no flying AI or physics
-- (found 2026-12-23: the Signal's last police helicopter hung where it was made, 560 m off the island, and "Take out the
-- cops" waited on the four in it for good). One told to fly that doesn't move, beyond CARRY_FAR of the run's players and
-- this game's camera, is held and moved along its way every frame at the way's own speed; within CARRY_NEAR it is let
-- go at that speed and flies on.
local CARRY_FAR, CARRY_NEAR = 250.0, 230.0
local CARRY_STILL_MS = 2000
local CARRY_CLIMB = 15.0            -- m/s
local CARRY_LEAST = 10.0            -- over GTA's heightmap, whatever its way says
local carried = {}                  -- helicopter -> { ped, key, to, speed, height, h, t }
local stillAt = {}                  -- helicopter -> since when it hasn't moved

local function letGo(heli, c)
    carried[heli], stillAt[heli] = nil, nil
    if not DoesEntityExist(heli) or not NetworkHasControlOfEntity(heli) then return end      -- (its new owner lets it go)
    Entity(heli).state:set('pdAirHeld', nil, true)
    FreezeEntityPosition(heli, false)
    if GetPedInVehicleSeat(heli, -1) ~= c.ped or IsPedDeadOrDying(c.ped, true) then return end
    SetVehicleEngineOn(heli, true, true, false)
    SetHeliBladesFullSpeed(heli)
    local p = GetEntityCoords(heli)
    if #(vector2(c.to.x, c.to.y) - vector2(p.x, p.y)) > ARRIVE then SetVehicleForwardSpeed(heli, c.speed + 0.0) end
    fly(c.ped, heli, c.to, c.speed, c.height, c.h)
    tasked[c.ped] = c.key
end

--- Is this helicopter being carried to `to` (it is from now on, if it has to be)?
local function carry(ped, heli, key, to, speed, height, h)
    local c = carried[heli]
    if not c then
        -- (held by the game that had it until now: the hold is on the helicopter)
        local held = Entity(heli).state.pdAirHeld
        if not held then
            if GetEntitySpeed(heli) > 1.0 or M.nearestCrew(GetEntityCoords(heli)) < CARRY_FAR then
                stillAt[heli] = nil
                return false
            end
            stillAt[heli] = stillAt[heli] or GetGameTimer()
            if GetGameTimer() - stillAt[heli] < CARRY_STILL_MS then return false end
        end
        if not NetworkHasControlOfEntity(heli) then NetworkRequestControlOfEntity(heli) return false end
        c = { t = GetGameTimer() }
        carried[heli] = c
        FreezeEntityPosition(heli, true)
        if not held then Entity(heli).state:set('pdAirHeld', true, true) end
    end
    c.ped, c.key, c.to, c.speed, c.height, c.h = ped, key, to, speed, height, h
    return true
end

CreateThread(function()
    while true do
        for heli, c in pairs(carried) do
            if not DoesEntityExist(heli) or not NetworkHasControlOfEntity(heli) or not M.state or M.state.phase ~= 'running'
               or GetPedInVehicleSeat(heli, -1) ~= c.ped or IsPedDeadOrDying(c.ped, true) then
                letGo(heli, c)
            else
                local p, now = GetEntityCoords(heli), GetGameTimer()
                local dt = math.min(now - c.t, 500) / 1000
                c.t = now
                if M.nearestCrew(p) < CARRY_NEAR then
                    letGo(heli, c)
                else
                    local way = vector2(c.to.x - p.x, c.to.y - p.y)
                    local left = #way
                    local at = left > 0.5 and vector2(p.x, p.y) + way / left * math.min(left, c.speed * dt) or vector2(p.x, p.y)
                    local top = GetHeightmapTopZForPosition(at.x, at.y)
                    local z = math.max(c.to.z, top + c.height)
                    z = math.max(p.z + math.max(-CARRY_CLIMB * dt, math.min(CARRY_CLIMB * dt, z - p.z)), top + CARRY_LEAST)
                    if left < ARRIVE then z = c.to.z end               -- (there: its point's own height)
                    SetEntityCoordsNoOffset(heli, at.x, at.y, z, false, false, false)
                    if left > 1.0 then SetEntityHeading(heli, GetHeadingFromVector_2d(way.x, way.y)) end
                end
            end
        end
        Wait(next(carried) and 0 or 300)
    end
end)

local CARGOBOB = { [joaat('cargobob')] = true, [joaat('cargobob2')] = true, [joaat('cargobob3')] = true, [joaat('cargobob4')] = true }
local PICKUP_RANGE, PICKUP_HEIGHT = 120.0, 10.0

--- The run's car with somebody at the wheel nearest the helicopter on the map, within PICKUP_RANGE.
local function waitingCar(s, here)
    local best, bestD
    for idx in pairs(s.net.vehicles or {}) do
        local i = tonumber(idx)
        local d0 = M.mission.vehicles[i + 1]
        local car = d0 and d0.type ~= 'heli' and d0.type ~= 'plane' and M.entity('vehicles', i)
        if car and M.crewPed(GetPedInVehicleSeat(car, -1)) then          -- (the crew's, not whoever chases them)
            local p = GetEntityCoords(car)
            local dist = math.sqrt((p.x - here.x) ^ 2 + (p.y - here.y) ^ 2)
            if dist <= PICKUP_RANGE and (not bestD or dist < bestD) then best, bestD = car, dist end
        end
    end
    return best
end

--- A helicopter pilot still on its route isn't to be put into combat (client/peds.lua): found 2026-12-23, the Signal's
--- pilot dived at the crew for two seconds with its police on the ropes. A looping route ends in a fight, as theirs.
function M.flyingRoute(ped, d)
    local v = d and d.route and not d.route.loop and (d.vehicle or -1) >= 0 and (d.seat or -1) == -1
              and M.mission.vehicles[d.vehicle + 1]
    if not v or v.type ~= 'heli' or GetVehiclePedIsIn(ped, false) == 0 then return false end
    local at = Entity(ped).state.pdMissionRoute
    return not (at and at.ended)
end

local function pilot(d, ped, s)
    local heli = d.vehicle >= 0 and M.entity('vehicles', d.vehicle)
    if not heli or GetPedInVehicleSeat(heli, -1) ~= ped or IsPedDeadOrDying(ped, true) then return end
    local bag = Entity(ped).state
    local at = bag.pdMissionRoute                 -- { n = the point flown to (0-based), since = arrived at (the session's shared clock) }
    local here = GetEntityCoords(heli)
    -- Their secondary goto: once its team reaches its rule the pilot flies there instead (the Cargobob leaves).
    local sec = d.secondary
    local secOn = sec and s.rules and (s.rules[tostring(sec.team)] or -1) >= sec.rule
    if not at then
        -- Not started: theirs waits for a player inside the ped's activation range.
        local range = d.route.activation or 0
        -- (anybody of the run: the server marks it, server/brain.lua; this game may be the only one far away)
        if range > 0 and #(GetEntityCoords(PlayerPedId()) - here) > range and not bag.pdMissionNear and not secOn then return end
        at = { n = 0 }
        bag:set('pdMissionRoute', at, true)
    end
    if not Entity(heli).state.pdMissionFlying then
        Entity(heli).state:set('pdMissionFlying', true, true)
        FreezeEntityPosition(heli, false)                 -- (client/peds.lua held it in the air until now)
        SetVehicleEngineOn(heli, true, true, false)
        SetHeliBladesFullSpeed(heli)
        SetBlockingOfNonTemporaryEvents(ped, true)
    end
    -- (held off-screen by the game that had it until now: this one holds it on, and lets it go near a player, also while
    -- it waits at a point or its route is done)
    if Entity(heli).state.pdAirHeld and not carried[heli] then carry(ped, heli, 'held', here, DEFAULT_SPEED, 0.0, d.route.heli) end
    -- Ours: a Cargobob at the end of its route comes over the run's car waiting near it, 10 m up (found 2026-11-22:
    -- a bots' run, the Fleeca Cargobob's last point hangs over a hilltop 20 m above the road, out of a car's reach,
    -- and the run waited there for 15 minutes). The delivery is still theirs: the car within 8 m under it.
    if at.ended and not secOn and CARGOBOB[GetEntityModel(heli)] then
        local car = waitingCar(s, here)
        if car then
            local cp = GetEntityCoords(car)
            local key = ('pickup%d:%d'):format(math.floor(cp.x / 6), math.floor(cp.y / 6))
            if carry(ped, heli, key, vector3(cp.x, cp.y, cp.z + PICKUP_HEIGHT), 6.0, PICKUP_HEIGHT, nil) then return end
            if tasked[ped] ~= key then
                tasked[ped] = key
                fly(ped, heli, vector3(cp.x, cp.y, cp.z + PICKUP_HEIGHT), 6.0, PICKUP_HEIGHT, nil)
            end
        end
        return
    end
    local target, speed, height, key
    if secOn then
        target, speed, height, key = Mission.vec(sec.pos), DEFAULT_SPEED, sec.height or 20.0, 'secondary'
    else
        local pt = d.route.points[at.n + 1]
        if not pt then return end
        target, speed, height, key = Mission.vec(pt.pos), pt.speed > 0 and pt.speed or DEFAULT_SPEED, pt.height or 0.0, at.n
        local dx, dy = here.x - target.x, here.y - target.y
        if dx * dx + dy * dy < ARRIVE * ARRIVE and math.abs(here.z - target.z) < ARRIVE_HIGH then
            -- Arrived: wait there if the point says so, then on to the next (round again if the route loops).
            -- One whose crew ropes down hangs there until they are out and off the ropes (their ciPED_BS_HoverAtGoToDest,
            -- TASK_PED_HOVER_VEHICLE).
            if d.brain and d.brain.hover then
                if tasked[ped] ~= 'hover' then
                    tasked[ped] = 'hover'
                    TaskHeliMission(ped, heli, 0, 0, target.x, target.y, target.z, MISSION_GOTO, 1.0, -1.0, -1.0, 10, 10, 5.0, 0)
                    SetPedKeepTask(ped, true)
                end
                if not IsVehicleSeatFree(heli, 1) or not IsVehicleSeatFree(heli, 2) or IsAnyPedRappellingFromHeli(heli) then return end
            end
            if not at.since then
                at.since = GetNetworkTimeAccurate()      -- (each game's own timer starts when it was launched)
                bag:set('pdMissionRoute', at, true)
            end
            if GetNetworkTimeAccurate() - at.since >= (pt.wait or 0) then
                local nextN = at.n + 1
                if nextN >= #d.route.points then nextN = d.route.loop and 0 or nil end
                if nextN then
                    at = { n = nextN }
                    bag:set('pdMissionRoute', at, true)
                elseif not at.ended then
                    at.ended = true                       -- (the route is done: the pick-up above)
                    bag:set('pdMissionRoute', at, true)
                end
            end
            return
        end
    end
    if carry(ped, heli, key, target, speed, height, d.route.heli) then hangs[ped] = nil return end
    -- (told, and hanging still short of the point: told again. Found 2026-12-23: let go 230 m off, the Signal's second
    -- police helicopter hung there for good)
    if GetEntitySpeed(heli) > 1.0 then
        hangs[ped] = nil
    elseif tasked[ped] == key then
        hangs[ped] = hangs[ped] or GetGameTimer()
        if GetGameTimer() - hangs[ped] > HANG_MS then
            hangs[ped], tasked[ped] = nil, nil
            ClearPedTasks(ped)
            SetVehicleEngineOn(heli, true, true, false)
            SetHeliBladesFullSpeed(heli)
            SetVehicleForwardSpeed(heli, 5.0)
        end
    end
    if tasked[ped] ~= key then
        tasked[ped] = key
        fly(ped, heli, target, speed, height, d.route.heli)
    end
end

--- A vehicle the server says is lifted is hung under its Cargobob by the client that drives it: their pick-up
--- magnet takes it (ATTACH_VEHICLE_TO_CARGOBOB); if the rope hasn't got it after a few seconds it is fixed under
--- the helicopter by hand.
local function lift(i, by)
    local car, heli = M.entity('vehicles', i), M.entity('vehicles', by)
    if not car or not heli then return end
    if IsEntityAttachedToEntity(car, heli) or IsVehicleAttachedToCargobob(heli, car) then return end
    local driver = GetPedInVehicleSeat(car, -1)
    if driver ~= PlayerPedId() and not (driver == 0 and NetworkHasControlOfEntity(car)) then return end
    if not NetworkHasControlOfEntity(car) then NetworkRequestControlOfEntity(car) end
    if not NetworkHasControlOfEntity(heli) then NetworkRequestControlOfEntity(heli) end
    if not NetworkHasControlOfEntity(car) or not NetworkHasControlOfEntity(heli) then return end
    local l = lifting[i]
    if not l then
        l = { at = GetGameTimer() }
        lifting[i] = l
        if not DoesCargobobHavePickUpRope(heli) then                 -- their hook on its 4 m rope (the magnet is another mission's)
            CreatePickUpRopeForCargobob(heli, 0)
            SetPickupRopeLengthForCargobob(heli, 4.0, 4.0, false)
        end
        SetEntityNoCollisionEntity(heli, car, false)
        AttachVehicleToCargobob(heli, car, -1, 0.0, 0.0, -0.5)
    elseif not l.hard and GetGameTimer() - l.at > ROPE_MS then
        l.hard = true
        AttachEntityToEntity(car, heli, 0, 0.0, 0.0, HANG_UNDER, 0.0, 0.0, 0.0, false, false, true, false, 2, true)
    end
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission then
            for idx in pairs(s.net.peds) do
                local i = tonumber(idx)
                local d = M.mission.peds[i + 1]
                if d and d.route and d.vehicle >= 0 and (d.seat or -1) == -1 and M.mission.vehicles[d.vehicle + 1]
                   and M.mission.vehicles[d.vehicle + 1].type == 'heli' then
                    local ped = M.entity('peds', i)
                    if ped and NetworkHasControlOfEntity(ped) then pilot(d, ped, s) else tasked[ped or 0] = nil end
                end
            end
            for idx, by in pairs(s.lifted or {}) do lift(tonumber(idx), by) end
            Wait(400)
        else
            tasked, lifting, stillAt, hangs = {}, {}, {}, {}
            Wait(1000)
        end
    end
end)

exports('devRoutes', function()
    local out = {}
    local s = M.state
    for idx in pairs(s and s.net.peds or {}) do
        local ped = M.entity('peds', tonumber(idx))
        local r = ped and Entity(ped).state.pdMissionRoute
        if r then
            local veh = GetVehiclePedIsIn(ped, false)
            out[idx] = { n = r.n, since = r.since, pos = GetEntityCoords(ped), speed = veh ~= 0 and GetEntitySpeed(veh) or 0.0,
                         owned = NetworkHasControlOfEntity(ped) and true or false }
        end
    end
    return { routes = out, lifted = s and s.lifted, lifting = lifting }
end)
