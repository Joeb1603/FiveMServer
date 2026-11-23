-- Their ped body (FM_Mission_Controller_Peds_Body.sch) for the state the server's brain gives each mission ped
-- (server/brain.lua, state bag pdMissionTask), run by whichever client owns the ped and given again when ownership
-- moves or the ped stalls. A ped on its route walks or drives to the point as their TASK_PED_GOTO_ANY_MEANS does
-- (their speeds, driving modes and flags, the slowing on approach of GET_DRIVE_SPEED), a plane pilot flies it;
-- then its action: go to, defend, attack or aim at the rule's target, take cover, wander, hold its ground.
-- Combat itself is client/peds.lua's (the run's alarm and the ped's relation), which leaves a ped on a route to it
-- (theirs keeps driving, shooting from the car once spooked).

local given = {}                    -- ped -> { v = the task version given, at = when, from = where it stood }
local STALL_MS = 4000               -- a ped on a goto that hasn't moved for this long is given its task again

local RUN, WALK = 2.0, 1.0          -- PEDMOVEBLENDRATIO_*
local DF = { SwerveAroundAllCars = 4, SteerAroundStationaryCars = 8, SteerAroundPeds = 16, SteerAroundObjects = 32,
             DriveIntoOncomingTraffic = 512, AdjustCruiseSpeedBasedOnRoadSpeed = 16384, UseShortCutLinks = 262144,
             ChangeLanesAroundObstructions = 524288, UseSwitchedOffNodes = 2097152, PreferNavmeshRoute = 4194304,
             ForceStraightLine = 16777216, ForceJoinInRoadDirection = 1073741824,
             STOPFORCARS = 786603, AVOIDCARS = 786469 }
local TGCAM = { IGNORE_VEHICLE_HEALTH = 1, CONSIDER_ALL_NEARBY_VEHICLES = 2, PROPER_IS_DRIVEABLE_CHECK = 4,
                REMAIN_IN_VEHICLE_AT_DESTINATION = 8, NEVER_ABANDON_VEHICLE = 16, NEVER_ABANDON_VEHICLE_IF_MOVING = 32,
                USE_AI_TARGETING_FOR_THREATS = 64 }
local PT = { EXIT_VEHICLE = 0, FORCENAVMESH = 3, IGNORE_NAVMESH = 4, NOSLOWDOWN = 5 }
local MISSION_GOTO = 4

local function hasBit(v, b) return ((v or 0) >> b) & 1 == 1 end

--- Their GET_DRIVE_SPEED: slower the nearer the point (unless the point says not to slow down).
local function slowed(speed, dist, pt)
    if pt and hasBit(pt.bits, PT.NOSLOWDOWN) then return speed end
    if dist <= 15 then return math.min(speed, 5.0) end
    if dist <= 30 then return math.min(speed, 8.0) end
    if dist <= 50 then return math.min(speed, 15.0) end
    if dist <= 80 then return math.min(speed, 20.0) end
    return speed
end

--- The cruise speed their TASK_PED_GOTO_ANY_MEANS gives: the point's own vehicle speed, else the ped's drive speed,
--- else 30 when spooked (70 a plane), else 15 (35 a plane); a car slows on the approach.
local function cruise(d, t, pt, dist, plane)
    local b = d.brain or {}
    local speed
    if pt and (pt.speed or -1) > -1 then speed = pt.speed + 0.0
    elseif (b.driveSpeed or -1) ~= -1 then speed = b.driveSpeed + 0.0
    elseif t.spooked then speed = plane and 70.0 or 30.0
    else speed = plane and 35.0 or 15.0 end
    speed = math.min(speed, 119.0)                              -- cfMAX_SPEED_PED_VEH
    if not plane and t.k then speed = slowed(speed, dist, pt) end
    return speed
end

local function shootRange(d, t)
    return (t.spooked or (d.brain and d.brain.shootOnGoto)) and 100.0 or -1.0
end

local function gotoFlags(d, t)
    local b = d.brain or {}
    local f = TGCAM.IGNORE_VEHICLE_HEALTH | TGCAM.CONSIDER_ALL_NEARBY_VEHICLES | TGCAM.PROPER_IS_DRIVEABLE_CHECK
    if not t.out then f = f | TGCAM.REMAIN_IN_VEHICLE_AT_DESTINATION end
    if b.keepIfMoving then f = f | TGCAM.NEVER_ABANDON_VEHICLE_IF_MOVING end
    if b.neverLeave then f = f | TGCAM.NEVER_ABANDON_VEHICLE end
    if shootRange(d, t) > 0 then f = f | TGCAM.USE_AI_TARGETING_FOR_THREATS end
    return f
end

--- Their TASK_PED_GOTO_ANY_MEANS to a place.
local function goTo(ped, d, t, to, pt, prev)
    local b = d.brain or {}
    local here = GetEntityCoords(ped)
    local dist = #(here - to)
    local veh = GetVehiclePedIsIn(ped, false)
    local shoot = shootRange(d, t)
    if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped then
        local model = GetEntityModel(veh)
        SetBlockingOfNonTemporaryEvents(ped, true)
        SetPedCombatAttributes(ped, 1, true)                   -- CA_USE_VEHICLE
        if IsThisModelAPlane(model) then
            -- Their TASK_PLANE_MISSION (custom heli gotos) or a go-to by any means; both fly it at its own height.
            local h = d.route and d.route.heli
            local least = h and (h.minHeight or math.floor((pt and pt.height or 0) + 0.5)) or 50
            TaskPlaneMission(ped, veh, 0, 0, to.x, to.y, to.z, MISSION_GOTO, cruise(d, t, pt, dist, true), 5.0, -1.0,
                             (h and h.flyHeight or 0) + 0.0, least + 0.0, false)
            return
        end
        local dm
        local arrive = (pt and (pt.vehRadius or 0) ~= 0) and pt.vehRadius + 0.0 or 4.0
        if (b.driveSpeed or -1) ~= -1 or t.spooked or (pt and (pt.speed or -1) > -1) then
            dm = DF.SwerveAroundAllCars | DF.SteerAroundStationaryCars | DF.SteerAroundObjects | DF.SteerAroundPeds
                 | DF.UseShortCutLinks | DF.ChangeLanesAroundObstructions | DF.UseSwitchedOffNodes
                 | DF.AdjustCruiseSpeedBasedOnRoadSpeed | DF.ForceJoinInRoadDirection | DF.DriveIntoOncomingTraffic
            if pt and hasBit(pt.bits, PT.FORCENAVMESH) then
                dm = dm | (hasBit(pt.bits, PT.IGNORE_NAVMESH) and DF.ForceStraightLine or DF.PreferNavmeshRoute)
            end
        else
            dm = DF.STOPFORCARS | DF.UseSwitchedOffNodes | DF.AdjustCruiseSpeedBasedOnRoadSpeed | DF.DriveIntoOncomingTraffic
            if pt and hasBit(pt.bits, PT.FORCENAVMESH) then dm = dm | DF.PreferNavmeshRoute end
        end
        TaskGoToCoordAnyMeansExtraParamsWithCruiseSpeed(ped, to.x, to.y, to.z, RUN, veh, dist >= 300.0, dm, shoot, 0.0, 10.0,
                                                        gotoFlags(d, t), cruise(d, t, pt, dist, false), arrive)
        return
    end
    local speed = b.walk and WALK or (t.spooked and RUN or WALK)    -- (their plain branch passes an unset speed)
    if veh ~= 0 then
        -- A passenger: theirs waits for the car to slow before giving the task (or it would leave a moving car).
        -- Ours also while its driver is still on the way there (found 2026-11-22: the Wet Work prosecutors were
        -- tasked in the car standing at its spawn, got out, and walked to City Hall ahead of it).
        if GetEntitySpeed(veh) >= 2.0 then return false end
        local driver = GetPedInVehicleSeat(veh, -1)
        local dt = driver ~= 0 and not IsPedDeadOrDying(driver, true) and Entity(driver).state.pdMissionTask
        if dt and dt.st == 'goto' and dist > 12.0 then return false end
        TaskGoToCoordAnyMeansExtraParams(ped, to.x, to.y, to.z, speed, veh, dist >= 300.0, DF.AVOIDCARS | DF.UseSwitchedOffNodes
                                         | DF.DriveIntoOncomingTraffic, shoot, 0.0, 10.0, gotoFlags(d, t), -1.0)
        return
    end
    if pt and hasBit(pt.bits, PT.IGNORE_NAVMESH) then
        SetBlockingOfNonTemporaryEvents(ped, true)
        TaskGoStraightToCoord(ped, to.x, to.y, to.z, b.walk and WALK or RUN, -1, GetHeadingFromVector_2d(to.x - here.x, to.y - here.y), 0.3)
        return
    end
    if b.onFoot or (prev and hasBit(prev.bits, PT.EXIT_VEHICLE)) then
        SetPedCombatAttributes(ped, 1, false)
        local tg = 0
        if b.keepIfMoving then tg = tg | TGCAM.NEVER_ABANDON_VEHICLE_IF_MOVING end
        if b.neverLeave then tg = tg | TGCAM.NEVER_ABANDON_VEHICLE end
        if shoot > 0 then tg = tg | TGCAM.USE_AI_TARGETING_FOR_THREATS end
        TaskGoToCoordAnyMeansExtraParams(ped, to.x, to.y, to.z, speed, 0, false, DF.AVOIDCARS | DF.UseSwitchedOffNodes
                                         | DF.DriveIntoOncomingTraffic, shoot, 100000.0, 10.0, tg, -1.0)
        return
    end
    SetPedCombatAttributes(ped, 1, true)
    TaskGoToCoordAnyMeansExtraParams(ped, to.x, to.y, to.z, speed, 0, dist >= 300.0, DF.AVOIDCARS | DF.UseSwitchedOffNodes
                                     | DF.DriveIntoOncomingTraffic, shoot, 0.0, 10.0, gotoFlags(d, t), -1.0)
end

local function targetEntity(target)
    if not target or not target.kind then return nil end
    return M.entity(target.kind, target.i)
end

local function targetPos(target)
    if not target then return nil end
    if target.pos then return Mission.vec(target.pos) end
    local e = targetEntity(target)
    return e and GetEntityCoords(e) or nil
end

local function nearestPlayerPos(here)
    local best, bestD
    for _, pl in ipairs(GetActivePlayers()) do
        local p = GetEntityCoords(GetPlayerPed(pl))
        local dist = #(p - here)
        if not bestD or dist < bestD then best, bestD = p, dist end
    end
    return best
end

--- Give the ped what its state asks for. Returns false when it couldn't be given yet (try again next look).
local function act(ped, d, t)
    local st = t.st
    if st == 'goto' and t.leave then
        -- Arrived where the car is to be left (server/brain.lua onRoute): their TASK_PED_STOP_VEHICLE until it has
        -- stopped, then TASK_PED_LEAVE_VEHICLE (out, and not back in to fight).
        local veh = GetVehiclePedIsIn(ped, false)
        if veh == 0 then return true end
        if GetPedInVehicleSeat(veh, -1) == ped and GetEntitySpeed(veh) > 1.0 then
            TaskVehicleTempAction(ped, veh, 27, 3000)
            return false                                            -- (again on the next look, until stopped)
        end
        if GetEntitySpeed(veh) > 1.0 then return false end
        SetPedCombatAttributes(ped, 1, false)                       -- CA_USE_VEHICLE
        TaskLeaveVehicle(ped, veh, 0)
        return true
    end
    if st == 'goto' then
        if t.wait then return true end                              -- (waiting at the point: nothing to do)
        local pt, prev, to
        if t.k == 'sec' then
            to = Mission.vec(d.secondary.pos)
        else
            pt, prev = d.route.points[t.n + 1], d.route.points[t.n]
            if not pt then return true end
            to = Mission.vec(pt.pos)
        end
        return goTo(ped, d, t, to, pt, prev) ~= false
    elseif st == 'goto_target' then
        local to = targetPos(t.target)
        if not to then return false end
        return goTo(ped, d, t, to, nil, nil) ~= false
    elseif st == 'defend' then
        local to = targetPos(t.target)
        if not to then return false end
        if #(GetEntityCoords(ped) - to) > 10.0 then return goTo(ped, d, t, to, nil, nil) ~= false end
        SetPedSphereDefensiveArea(ped, to.x, to.y, to.z, 10.0, false, false)
        TaskGuardCurrentPosition(ped, 10.0, 10.0, true)
    elseif st == 'attack' then
        local e = targetEntity(t.target)
        if not e then return false end
        if IsEntityAPed(e) then
            TaskCombatPed(ped, e, 0, 16)
        else
            local driver = IsEntityAVehicle(e) and GetPedInVehicleSeat(e, -1) or 0
            if driver ~= 0 then TaskCombatPed(ped, driver, 0, 16) else TaskShootAtEntity(ped, e, -1, joaat('FIRING_PATTERN_FULL_AUTO')) end
        end
    elseif st == 'aim' then
        local e = targetEntity(t.target)
        if not e then return false end
        TaskAimGunAtEntity(ped, e, -1, false)
    elseif st == 'cover' then
        local from = nearestPlayerPos(GetEntityCoords(ped))
        if not from then return false end
        TaskSeekCoverFromPos(ped, from.x, from.y, from.z, -1, false)
    elseif st == 'wander' then
        TaskWanderStandard(ped, 10.0, 10)
    elseif st == 'hold' then
        local p = GetEntityCoords(ped)
        local r = math.max((d.range or 0) + 0.0, 5.0)
        SetPedSphereDefensiveArea(ped, p.x, p.y, p.z, r, false, false)
    end
    return true
end

local GOING = { ['goto'] = true, goto_target = true, defend = true }

--- Is this ped the brain's to move (and not another script's)?
local function brainPed(s, idx, ped, d)
    if s.collected[idx] or not d then return false end
    if Entity(ped).state.pdMissionCarried then return false end
    local v = d.vehicle and d.vehicle >= 0 and M.mission.vehicles[d.vehicle + 1]
    if d.route and v and v.type == 'heli' and (d.seat or -1) == -1 then return false end    -- (client/routes.lua flies it)
    return not IsPedDeadOrDying(ped, true)
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission then
            local now = GetGameTimer()
            for idx in pairs(s.net.peds) do
                local i = tonumber(idx)
                local ped = M.entity('peds', i)
                local d = M.mission.peds[i + 1]
                if ped and NetworkHasControlOfEntity(ped) and brainPed(s, idx, ped, d) then
                    local t = Entity(ped).state.pdMissionTask
                    local g = given[ped]
                    if t and t.v then
                        local stalled = g and g.v == t.v and GOING[t.st] and not t.wait and now - g.at > STALL_MS
                                        and #(GetEntityCoords(ped) - g.from) < 1.0 and not IsPedInCombat(ped, 0)
                        if not g or g.v ~= t.v or g.pending or stalled then
                            local ok = act(ped, d, t)
                            given[ped] = { v = t.v, at = now, from = GetEntityCoords(ped), pending = not ok }
                        elseif GOING[t.st] and t.k and not t.wait then
                            -- Their drive speed is set again as the ped nears the point (SET_DRIVE_TASK_CRUISE_SPEED).
                            local veh = GetVehiclePedIsIn(ped, false)
                            if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped and not IsThisModelAPlane(GetEntityModel(veh)) then
                                local pt = t.k == 'route' and d.route.points[t.n + 1] or nil
                                local to = pt and Mission.vec(pt.pos) or Mission.vec(d.secondary.pos)
                                SetDriveTaskCruiseSpeed(ped, cruise(d, t, pt, #(GetEntityCoords(ped) - to), false))
                            end
                            if #(GetEntityCoords(ped) - g.from) >= 1.0 then g.from, g.at = GetEntityCoords(ped), now end
                        end
                    end
                elseif ped then
                    given[ped] = nil
                end
            end
            Wait(500)
        else
            given = {}
            Wait(1000)
        end
    end
end)

--- The state's own name for client/peds.lua: a ped going somewhere for the brain isn't to be put into combat.
function M.brainGoing(ped)
    local t = Entity(ped).state.pdMissionTask
    return t ~= nil and GOING[t.st] == true
end

exports('devBrainBody', function()
    local out = {}
    for ped, g in pairs(given) do
        local info = Entity(ped).state.pdMission
        local t = Entity(ped).state.pdMissionTask
        out[tostring(info and info.i or ped)] = { v = g.v, st = t and t.st, n = t and t.n, pending = g.pending,
                                                   speed = GetEntitySpeed(ped), inCar = GetVehiclePedIsIn(ped, false) ~= 0 }
    end
    return out
end)
