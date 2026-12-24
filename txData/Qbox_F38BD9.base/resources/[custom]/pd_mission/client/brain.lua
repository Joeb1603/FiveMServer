-- Their ped body (FM_Mission_Controller_Peds_Body.sch) for the state the server's brain gives each mission ped
-- (server/brain.lua, state bag pdMissionTask), run by whichever client owns the ped and given again when ownership
-- moves or the ped stalls. A ped on its route walks or drives to the point as their TASK_PED_GOTO_ANY_MEANS does
-- (their speeds, driving modes and flags, the slowing on approach of GET_DRIVE_SPEED), a plane pilot flies it;
-- then its action: go to, defend, attack or aim at the rule's target, take cover, wander, hold its ground.
-- Combat itself is client/peds.lua's (the run's alarm and the ped's relation), which leaves a ped on a route to it
-- (theirs keeps driving, shooting from the car once spooked).

local given = {}                    -- ped -> { v = the task version given, at = when, from = where it stood }
local STALL_MS = 4000               -- a ped on a goto that hasn't moved for this long is given its task again

local SPRINT, RUN, WALK = 3.0, 2.0, 1.0          -- PEDMOVEBLENDRATIO_*
local DF = { SwerveAroundAllCars = 4, SteerAroundStationaryCars = 8, SteerAroundPeds = 16, SteerAroundObjects = 32,
             DriveIntoOncomingTraffic = 512, AdjustCruiseSpeedBasedOnRoadSpeed = 16384, UseShortCutLinks = 262144,
             ChangeLanesAroundObstructions = 524288, UseSwitchedOffNodes = 2097152, PreferNavmeshRoute = 4194304,
             ForceStraightLine = 16777216, ForceJoinInRoadDirection = 1073741824,
             STOPFORCARS = 786603, AVOIDCARS = 786469 }
local TGCAM = { IGNORE_VEHICLE_HEALTH = 1, CONSIDER_ALL_NEARBY_VEHICLES = 2, PROPER_IS_DRIVEABLE_CHECK = 4,
                REMAIN_IN_VEHICLE_AT_DESTINATION = 8, NEVER_ABANDON_VEHICLE = 16, NEVER_ABANDON_VEHICLE_IF_MOVING = 32,
                USE_AI_TARGETING_FOR_THREATS = 64 }
local PT = { EXIT_VEHICLE = 0, FORCENAVMESH = 3, IGNORE_NAVMESH = 4, NOSLOWDOWN = 5 }
local MISSION_GOTO, MISSION_ESCORT_REAR, MISSION_PROTECT = 4, 12, 23

local function truthy(v) return v == true or v == 1 end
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

--- The aircraft this ped flies (it is at the controls), and whether it is a plane.
local function aircraftOf(ped)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped then return nil end
    local model = GetEntityModel(veh)
    if IsThisModelAPlane(model) then return veh, true end
    if IsThisModelAHeli(model) then return veh, false end
    return nil
end

-- (by hash: FiveM's wrappers drop the last argument, the warp time and how near a vehicle stops; client/main.lua M.say)
local ANY_MEANS, ANY_MEANS_CRUISE = 0x1DD45F9ECFDB1BC9, 0xB8ECD61F531A7B02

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
            -- (both heights are whole numbers in their declaration: a decimal's bits read as over a billion metres)
            local least = math.floor((h and (h.minHeight or (pt and pt.height or 0)) or 50) + 0.5)
            TaskPlaneMission(ped, veh, 0, 0, to.x, to.y, to.z, MISSION_GOTO, cruise(d, t, pt, dist, true), 5.0, -1.0,
                             math.floor((h and h.flyHeight or 0) + 0.5), least, false)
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
        Citizen.InvokeNative(ANY_MEANS_CRUISE, ped, to.x, to.y, to.z, RUN, veh, dist >= 300.0, dm, shoot, 0.0, 10.0,
                                                        gotoFlags(d, t), cruise(d, t, pt, dist, false) + 0.0, arrive)
        return
    end
    local onFoot = b.sprint and Entity(ped).state.pdAggro and SPRINT or b.walk and WALK or RUN
    local speed = onFoot == SPRINT and SPRINT or b.walk and WALK or (t.spooked and RUN or WALK)    -- (their plain branch passes an unset speed)
    if veh ~= 0 then
        -- A passenger: theirs waits for the car to slow before giving the task (or it would leave a moving car).
        -- Ours also while its driver is still on the way there (found 2026-11-22: the Wet Work prosecutors were
        -- tasked in the car standing at its spawn, got out, and walked to City Hall ahead of it).
        if GetEntitySpeed(veh) >= 2.0 then return false end
        local driver = GetPedInVehicleSeat(veh, -1)
        -- (in the air with its pilot alive it only sits there, as theirs: found 2026-12-23, given the task in a helicopter
        -- just made, 450 m off, the Signal's police were put at the place itself, 25 m up, and fell to their deaths)
        local model = GetEntityModel(veh)
        if (IsThisModelAHeli(model) or IsThisModelAPlane(model)) and driver ~= 0 and not IsPedDeadOrDying(driver, true) then return false end
        local dt = driver ~= 0 and not IsPedDeadOrDying(driver, true) and Entity(driver).state.pdMissionTask
        if dt and dt.st == 'goto' and dist > 12.0 then return false end
        Citizen.InvokeNative(ANY_MEANS, ped, to.x, to.y, to.z, speed, veh, dist >= 300.0, DF.AVOIDCARS | DF.UseSwitchedOffNodes
                                         | DF.DriveIntoOncomingTraffic, shoot, 0.0, 10.0, gotoFlags(d, t), -1.0)
        return
    end
    if pt and hasBit(pt.bits, PT.IGNORE_NAVMESH) then
        SetBlockingOfNonTemporaryEvents(ped, true)
        TaskGoStraightToCoord(ped, to.x, to.y, to.z, onFoot, -1, GetHeadingFromVector_2d(to.x - here.x, to.y - here.y), 0.3)
        return
    end
    if b.onFoot or (prev and hasBit(prev.bits, PT.EXIT_VEHICLE)) then
        SetPedCombatAttributes(ped, 1, false)
        local tg = 0
        if b.keepIfMoving then tg = tg | TGCAM.NEVER_ABANDON_VEHICLE_IF_MOVING end
        if b.neverLeave then tg = tg | TGCAM.NEVER_ABANDON_VEHICLE end
        if shoot > 0 then tg = tg | TGCAM.USE_AI_TARGETING_FOR_THREATS end
        Citizen.InvokeNative(ANY_MEANS, ped, to.x, to.y, to.z, speed, 0, false, DF.AVOIDCARS | DF.UseSwitchedOffNodes
                                         | DF.DriveIntoOncomingTraffic, shoot, 100000.0, 10.0, tg, (b.warp or -1) + 0.0)
        return
    end
    SetPedCombatAttributes(ped, 1, true)
    Citizen.InvokeNative(ANY_MEANS, ped, to.x, to.y, to.z, speed, 0, dist >= 300.0, DF.AVOIDCARS | DF.UseSwitchedOffNodes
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

-- ---- aircraft: their DEFEND_ENTITY / ATTACK_ENTITY body for a pilot (FM_Mission_Controller_Peds_Body.sch) --------
-- Farther than 298 m from the target, TASK_PED_GENERAL_GOTO: a plane on the ground takes off towards it (their goto
-- by any means), in the air it chases the target's driver 20 m behind and 20 above (TASK_PLANE_CHASE, at the ped's
-- drive speed or 30). Nearer, TASK_PED_GENERAL_COMBAT as a driver: in a combat vehicle (their IS_COMBAT_VEHICLE)
-- with its own weapons, their accuracy 3 and shoot rate 50, the plane started up (INIT_PLANE), against hated
-- targets within 299 m (an attacking pilot goes for the target's driver itself: TASK_PED_COMBAT_PED).
local AIR_RANGE = 298.0
local MISSION_CRASH = 21
local COMBAT_VEHICLES = M.combatVehicles

--- Their INIT_PLANE: physics on, engine and rotors running.
local function initPlane(veh)
    SetEntityDynamic(veh, true)
    ActivatePhysics(veh)
    SetVehicleEngineOn(veh, true, true, false)
    SetHeliBladesFullSpeed(veh)
end

--- What an aircraft pilot's defend or attack calls for right now: 'combat' near the target, 'chase' a plane in the
--- air after it, 'goto' otherwise.
local function airMode(ped, veh, plane, target)
    local e = target and target.kind and M.entity(target.kind, target.i)
    local to = target and (target.pos and Mission.vec(target.pos) or (e and GetEntityCoords(e)))
    if not to then return nil end
    if #(GetEntityCoords(ped) - to) <= AIR_RANGE then return 'combat' end
    if plane and IsEntityInAir(veh) then return 'chase' end
    return 'goto'
end

local function airAct(ped, d, t, veh, plane)
    local mode = airMode(ped, veh, plane, t.target)
    if not mode then return false, nil end
    local e = t.target.kind and M.entity(t.target.kind, t.target.i)
    local targetPed = e and (IsEntityAPed(e) and e or (IsEntityAVehicle(e) and GetPedInVehicleSeat(e, -1))) or 0
    if mode == 'combat' then
        SetPedCombatAttributes(ped, 1, true)                       -- CA_USE_VEHICLE
        if COMBAT_VEHICLES[GetEntityModel(veh)] then
            SetPedAccuracy(ped, 3)
            SetPedShootRate(ped, 50)
            SetPedCombatAttributes(ped, 52, true)                  -- CA_USE_VEHICLE_ATTACK
        else
            SetPedCombatAttributes(ped, 52, false)
        end
        SetPedConfigFlag(ped, 447, true)                           -- PCF_DontHitVehicleWithProjectiles
        RemovePedDefensiveArea(ped, false)
        initPlane(veh)
        SetBlockingOfNonTemporaryEvents(ped, false)
        if t.st == 'attack' and targetPed ~= 0 and not IsPedDeadOrDying(targetPed, true) then
            TaskCombatPed(ped, targetPed, 0, 16)
        else
            TaskCombatHatedTargetsAroundPed(ped, 299.0, 0)
        end
    elseif mode == 'chase' and targetPed ~= 0 and not IsPedDeadOrDying(targetPed, true) then
        initPlane(veh)
        SetPedCombatAttributes(ped, 1, true)
        SetPedCombatAttributes(ped, 52, false)
        SetBlockingOfNonTemporaryEvents(ped, true)
        TaskPlaneChase(ped, targetPed, 0.0, -20.0, 20.0)
        local b = d.brain or {}
        SetDriveTaskCruiseSpeed(ped, ((b.driveSpeed or -1) ~= -1 and b.driveSpeed or 30) + 0.0)
    else
        local to = targetPos(t.target)
        if plane then
            initPlane(veh)
            goTo(ped, d, t, to, nil, nil)
        else                                                       -- their heli goto: TASK_HELI_MISSION to it
            SetBlockingOfNonTemporaryEvents(ped, true)
            TaskHeliMission(ped, veh, 0, 0, to.x, to.y, to.z, MISSION_GOTO, 30.0, 20.0, -1.0, 50, 40, -1.0, 0)
        end
    end
    return true, mode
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

--- Their ciTASK_TAKE_COVER: it stays in cover within its range of its place, turned to where it takes cover from. Looked at
--- again all the time, as theirs: one that is out of it goes back.
local TREVOR, RASHKOVSKY = -1686040670, 940330470              -- PLAYER_TWO, IG_RASHCOSVKI
local STAY_IN_COVER = joaat('SCRIPT_TASK_STAY_IN_COVER')

local function takeCover(ped, d)
    if IsPedInGroup(ped) or IsPedInCombat(ped, 0) then return end
    SetPedUsingActionMode(ped, true, -1, 'DEFAULT_ACTION')
    if not d.brain.alwaysCover then SetBlockingOfNonTemporaryEvents(ped, false) end
    if GetVehiclePedIsIn(ped, false) ~= 0 then return TaskLeaveAnyVehicle(ped, 0, 0) end
    local special = d.model == TREVOR or d.model == RASHKOVSKY
    local covered = IsPedInCover(ped, false)
    if GetScriptTaskStatus(ped, STAY_IN_COVER) ~= 7 then
        if special and covered then SetCombatFloat(ped, 5, 1.0) end                 -- CCF_STRAFE_WHEN_MOVING_CHANCE
        return
    end
    if M.trevorBusy and M.trevorBusy(ped) then return end                           -- (client/trevor.lua)
    local here = GetEntityCoords(ped)
    local near = nearestPlayerPos(here)
    if not near or #(near - here) > 250.0 then
        if d.model ~= RASHKOVSKY then SetPedToLoadCover(ped, false) end
        return
    end
    SetPedToLoadCover(ped, true)
    local at = d.brain.coverAt and Mission.vec(d.brain.coverAt) or here
    if not IsPedDefensiveAreaActive(ped, false) or d.brain.coverAt and #(GetPedDefensiveAreaPosition(ped, false) - at) > 0.5 then
        SetPedSphereDefensiveArea(ped, at.x, at.y, at.z, (d.range or 0) + 0.0, false, false)
    end
    if d.brain.coverFrom then
        local from = Mission.vec(d.brain.coverFrom)
        SetPedDefensiveAreaDirection(ped, from.x, from.y, from.z, false)
    end
    if d.model == RASHKOVSKY then
        SetCombatFloat(ped, 0, 1.0)                             -- CCF_BLIND_FIRE_CHANCE
        SetCombatFloat(ped, 3, 4.25)                            -- CCF_TIME_BETWEEN_BURSTS_IN_COVER
        SetPedCombatAttributes(ped, 12, true)                   -- CA_BLIND_FIRE_IN_COVER
    elseif d.model == TREVOR then
        SetPedConfigFlag(ped, 130, true)                        -- PCF_ForcePedToFaceRightInCover
    end
    if special and not covered then SetCombatFloat(ped, 5, 0.0) end
    SetPedCanPeekInCover(ped, false)
    if d.model == TREVOR and covered then return end
    TaskStayInCover(ped)
end

--- Waiting at a route point (their GET_PED_FMMC_GOTO_WAIT_SCENARIO_STRING): a stance by the weapon in hand, for as
--- long as the point says; in a vehicle, on the phone.
local GROUP_MELEE, GROUP_THROWN, GROUP_PISTOL = joaat('GROUP_MELEE'), joaat('GROUP_THROWN'), joaat('GROUP_PISTOL')

--- Theirs are scenarios of the heists' own data file, which FiveM leaves switched off (TaskStartScenarioInPlace does
--- nothing with their names): the same clips, in the scenario's order. Into the stance, standing in it, something small
--- every couple of seconds (its NextIdleTime), and out of it as the wait ends.
local STANCE = 'anim@amb@code_human_patrol@male@%s@%s'
local PARTS = { enter = { 'enter' }, base = { 'base' }, idle_a = { 'idle_a', 'idle_b', 'idle_c' }, exit = { 'exit' } }

local function stance(ped, hands, ms)
    local len, ready = {}, true
    for part in pairs(PARTS) do
        local dict = STANCE:format(hands, part)
        if not HasAnimDictLoaded(dict) then RequestAnimDict(dict) ready = false end
    end
    if not ready then return false end
    for part, clips in pairs(PARTS) do
        for _, c in ipairs(clips) do len[c] = math.floor(GetAnimDuration(STANCE:format(hands, part), c) * 1000) end
    end
    local seq = OpenSequenceTask(0)
    local function play(part, clip, dur, flags)
        TaskPlayAnim(0, STANCE:format(hands, part), clip, 4.0, -4.0, dur, flags, 0.0, false, false, false)
    end
    local left = ms - len.enter - len.exit
    if left > 0 then play('enter', 'enter', -1, 0) else left = ms end
    for _ = 1, 3 do
        local clip = PARTS.idle_a[math.random(3)]
        if len[clip] <= 0 or left < 2000 + len[clip] then break end
        play('base', 'base', 2000, 1)
        play('idle_a', clip, -1, 0)
        left = left - 2000 - len[clip]
    end
    if left > 0 then play('base', 'base', left, 1) end
    if ms > len.enter + len.exit then play('exit', 'exit', -1, 0) end
    CloseSequenceTask(seq)
    TaskPerformSequence(ped, seq)
    ClearSequenceTask(seq)
    return true
end

local function waitAt(ped, d, t)
    local pt = d.route and t.k ~= 'sec' and d.route.points[t.n + 1]
    local ms = pt and pt.wait or 0
    if ms <= 0 then return true end
    if IsPedInAnyVehicle(ped, false) then
        SetPedConfigFlag(ped, 242, false)                       -- PCF_PhoneDisableTextingAnimations
        SetPedConfigFlag(ped, 243, false)                       -- PCF_PhoneDisableTalkingAnimations
        TaskUseMobilePhoneTimed(ped, ms)
        return true
    end
    local has, weapon = GetCurrentPedWeapon(ped, true)
    local group = has and weapon ~= joaat('WEAPON_UNARMED') and GetWeapontypeGroup(weapon) or GROUP_THROWN
    if group == GROUP_MELEE or group == GROUP_PISTOL or weapon == joaat('WEAPON_MICROSMG') or weapon == joaat('WEAPON_STUNGUN') then
        return stance(ped, '1h', ms)
    elseif group ~= GROUP_THROWN then
        return stance(ped, '2h', ms)
    end
    TaskStandStill(ped, ms)
    return true
end

--- Give the ped what its state asks for. Returns false when it couldn't be given yet (try again next look), and
--- for an aircraft pilot's defend or attack the mode it was given (re-given when that changes).
--- Their IS_ANY_PED_ENTERING_VEHICLE: a driver sets off once those of the mission climbing in are in.
local function waitsForThem(ped)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped or GetEntitySpeed(veh) >= 5.0 then return false end
    for idx in pairs(M.state.net.peds) do
        local o = M.entity('peds', tonumber(idx))
        if o and not IsPedDeadOrDying(o, true) and GetVehiclePedIsEntering(o) == veh then return true end
    end
    return false
end

local function act(ped, d, t)
    local st = t.st
    if st == 'defend' or st == 'attack' then
        local veh, plane = aircraftOf(ped)
        if veh then return airAct(ped, d, t, veh, plane) end
    end
    if st == 'goto' and t.leave then
        -- Arrived where the car is to be left (server/brain.lua onRoute): their TASK_PED_STOP_VEHICLE until it has
        -- stopped, then TASK_PED_LEAVE_VEHICLE (out, and not back in to fight).
        local veh = GetVehiclePedIsIn(ped, false)
        if veh == 0 then return true end
        if t.leave == 'rope' then
            SetBlockingOfNonTemporaryEvents(ped, true)
            TaskRappelFromHeli(ped, 10.0)
            return true
        end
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
        if t.wait then return waitAt(ped, d, t) end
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
        takeCover(ped, d)
    elseif st == 'wander' then
        TaskWanderStandard(ped, 10.0, 10)
    elseif st == 'bail' then
        -- (their ciTASK_ABORT_GOTO_AND_FLEE: out of the car, then away on foot)
        SetPedFleeAttributes(ped, 1024, true)                       -- FA_DISABLE_COWER
        SetPedFleeAttributes(ped, 2, false)                         -- FA_USE_VEHICLE
        SetPedCombatAttributes(ped, 17, true)                       -- CA_ALWAYS_FLEE
        SetPedCombatAttributes(ped, 5, false)                       -- CA_ALWAYS_FIGHT
        SetPedCombatAttributes(ped, 1, false)                       -- CA_USE_VEHICLE
        SetBlockingOfNonTemporaryEvents(ped, true)
        if GetVehiclePedIsIn(ped, false) ~= 0 then
            TaskLeaveAnyVehicle(ped, 0, 0)
            return false                                            -- (again until out)
        end
        local from = nearestPlayerPos(GetEntityCoords(ped)) or GetEntityCoords(ped)
        TaskSmartFleeCoord(ped, from.x, from.y, from.z, 5000.0, -1, false, false)
    elseif st == 'hold' then
        local p = GetEntityCoords(ped)
        local r = math.max((d.range or 0) + 0.0, 5.0)
        SetPedSphereDefensiveArea(ped, p.x, p.y, p.z, r, false, false)
    end
    return true
end

local GOING = { ['goto'] = true, goto_target = true, defend = true }

-- Fighting its way to a point (their PED_ASSOCIATED_GOTO_TASK_TYPE_COMBAT_GOTO, TASK_PED_DEFENSIVE_AREA_GOTO; about a
-- hundred peds): on foot it isn't sent there, it is in combat with the point as the place it holds, and gets there from
-- cover to cover. Marked on the ped (pdStorm), so that whichever game owns it at the end lets it go.
local COMBAT_GOTO, STORM_RANGE, STORM_LEAST, HATED_RANGE = 2, 2.0, 0.75, 299.0
local CM_DEFENSIVE, CM_WILLADVANCE = 1, 2
local STYLE_DEFENSIVE = 1                                       -- ciPED_DEFENSIVE
local CA_STRAFE, CA_FRUSTRATED_ADVANCE, CA_CHARGE = 4, 28, 50   -- CA_CAN_USE_DYNAMIC_STRAFE_DECISIONS, ...

--- True while the ped fights its way to its point.
local function storms(ped, d, t)
    local pt = t and t.v and t.st == 'goto' and t.k == 'route' and not t.wait and not t.leave and d.route.points[t.n + 1]
    if not pt or not hasBit(pt.bits, COMBAT_GOTO) or GetVehiclePedIsIn(ped, false) ~= 0 or IsPedInGroup(ped) then
        if Entity(ped).state.pdStorm then
            Entity(ped).state:set('pdStorm', nil, true)
            if (d.brain and d.brain.style) ~= STYLE_DEFENSIVE then
                RemovePedDefensiveArea(ped, false)
                SetPedCombatMovement(ped, CM_WILLADVANCE)
                SetPedCombatAttributes(ped, CA_FRUSTRATED_ADVANCE, true)
                SetPedCombatAttributes(ped, CA_CHARGE, true)
            end
        end
        return false
    end
    local to = Mission.vec(pt.pos)
    if not IsPedDefensiveAreaActive(ped, false) or #(GetPedDefensiveAreaPosition(ped, false) - to) > 0.5
        or GetPedCombatMovement(ped) ~= CM_DEFENSIVE then
        local own = (pt.radius or 0) ~= 0 and pt.radius or (d.route.arrival or 0) ~= 0 and d.route.arrival or STORM_RANGE
        SetBlockingOfNonTemporaryEvents(ped, false)
        SetPedSphereDefensiveArea(ped, to.x, to.y, to.z, math.max(own, STORM_LEAST) + 0.0, true, false)
        SetPedCombatMovement(ped, CM_DEFENSIVE)
        SetPedCombatAttributes(ped, CA_STRAFE, true)
    end
    if not Entity(ped).state.pdStorm then Entity(ped).state:set('pdStorm', true, true) end
    if not IsPedInCombat(ped, 0) then TaskCombatHatedTargetsAroundPed(ped, HATED_RANGE, 0) end
    return true
end

-- Their ciTASK_GOTO_ENTITY for a driver with an escort range (iPedEscortRange: the Convoy's outriders): it drives up to its
-- target, then keeps behind it at the target's own speed, and drives up again once it has dropped 20 m further back.
local ESCORT_DROPPED = 20.0
local ESCORT_STYLE = DF.SwerveAroundAllCars | DF.SteerAroundStationaryCars | DF.SteerAroundObjects | DF.SteerAroundPeds | DF.UseShortCutLinks
                     | DF.ChangeLanesAroundObstructions | DF.DriveIntoOncomingTraffic | DF.UseSwitchedOffNodes
                     | DF.AdjustCruiseSpeedBasedOnRoadSpeed | DF.ForceJoinInRoadDirection
local escorting = {}                -- ped -> the vehicle it keeps behind

--- The road vehicle an escort keeps behind, how far off it is, and the escort's own; nil if it is no such ped.
local function escortOf(ped, d, t)
    local range = d and d.brain and d.brain.escort
    if not range or t.st ~= 'goto_target' then return nil end
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped or IsThisModelAPlane(GetEntityModel(veh)) then return nil end
    local e = targetEntity(t.target)
    local ahead = e and (IsEntityAVehicle(e) and e or IsEntityAPed(e) and GetVehiclePedIsIn(e, false)) or 0
    if ahead == 0 or ahead == veh then return nil end
    -- (theirs keeps behind who is in it)
    local who = IsEntityAPed(e) and e or GetPedInVehicleSeat(ahead, -1)
    if who == 0 or IsPedDeadOrDying(who, true) then return nil end
    return ahead, #(GetOffsetFromEntityInWorldCoords(veh, 0.0, 2.0, 0.0) - GetEntityCoords(ahead)), veh, math.max(range + 0.0, 15.0), who
end

local CHASE_CAREFUL = DF.STOPFORCARS | DF.DriveIntoOncomingTraffic | DF.UseSwitchedOffNodes
local CHASE_TASK = joaat('SCRIPT_TASK_VEHICLE_MISSION')
local chasing = {}                  -- ped -> who it drives after

--- A driver sent to somebody, or to a vehicle with somebody driving it, goes after them wherever they go, its speed by how
--- far off it is (their TASK_PED_GENERAL_GOTO). Told only the place they were at, the Convoy's escorts drove there, stopped
--- and were left behind (found 2026-12-23).
local function follows(ped, d, t)
    local e = t.st == 'goto_target' and targetEntity(t.target)
    local veh = GetVehiclePedIsIn(ped, false)
    if not e or veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped then chasing[ped] = nil return false end
    local m = GetEntityModel(veh)
    if IsThisModelAPlane(m) or IsThisModelABoat(m) then return false end
    local who = IsEntityAPed(e) and e or IsEntityAVehicle(e) and GetPedInVehicleSeat(e, -1) or 0
    local range = d.brain and d.brain.escort
    if who == 0 or who == ped or IsPedDeadOrDying(who, true) then
        -- (an escort whose leader has nobody alive at the wheel gets no more orders: theirs wants bPedTargetOK. Found
        -- 2026-12-23: the Convoy's truck went after its lead car, its driver shot, down the bank and into the river)
        if range and IsEntityAVehicle(e) then return true end
        if chasing[ped] then chasing[ped], given[ped] = nil, nil end
        return false
    end
    local dist, theirs = #(GetEntityCoords(ped) - GetEntityCoords(e)), GetEntitySpeed(who)
    local near = range or 10
    local speed = theirs
    if dist >= near + 20 then speed = math.max(theirs + 20.0, (d.brain and d.brain.driveSpeed or -1) + 0.0)
    elseif dist >= near + 10 then speed = theirs + 10.0
    elseif dist >= near then speed = theirs + 5.0 end
    if IsThisModelAHeli(m) then
        if chasing[ped] ~= who or GetScriptTaskStatus(ped, CHASE_TASK) == 7 then
            chasing[ped] = who
            initPlane(veh)
            SetPedCombatAttributes(ped, 1, true)                   -- CA_USE_VEHICLE
            SetPedCombatAttributes(ped, 52, false)                 -- CA_USE_VEHICLE_ATTACK
            SetBlockingOfNonTemporaryEvents(ped, true)
            local own = d.brain and d.brain.driveSpeed or -1
            TaskHeliMission(ped, veh, 0, who, 0.0, 0.0, 0.0, MISSION_PROTECT, (own ~= -1 and own or 60) + 0.0, 25.0, -1.0, 35, 35, -1.0, 0)
        end
        return true
    end
    if chasing[ped] ~= who or GetScriptTaskStatus(ped, CHASE_TASK) == 7 then
        chasing[ped] = who
        local careful = not t.spooked and dist < (range and range + 30.0 or 40.0)
        SetBlockingOfNonTemporaryEvents(ped, true)
        TaskVehicleMissionPedTarget(ped, veh, who, MISSION_GOTO, speed, careful and CHASE_CAREFUL or ESCORT_STYLE, 8.0, 10.0, true)
        SetPedKeepTask(ped, true)
    else
        SetDriveTaskCruiseSpeed(ped, speed)
    end
    return true
end

--- Behind its target already (nothing more to be told)? A fight takes it out of the escort (M.brainGoing).
local function escort(ped, d, t)
    local ahead, dist, veh, range, who = escortOf(ped, d, t)
    if not ahead then escorting[ped] = nil return false end
    if escorting[ped] == ahead then
        if dist > range + ESCORT_DROPPED then
            escorting[ped], given[ped], chasing[ped] = nil, nil, nil
            return false
        end
        local speed = GetEntitySpeed(ahead)
        SetDriveTaskCruiseSpeed(ped, dist > range and speed * 1.2 or speed)
        return true
    end
    if dist > range then return false end
    escorting[ped], chasing[ped] = ahead, nil
    if IsThisModelAHeli(GetEntityModel(veh)) then
        TaskHeliMission(ped, veh, 0, who, 0.0, 0.0, 0.0, MISSION_ESCORT_REAR, GetEntitySpeed(ahead), 0.0, -1.0, 30, 15, -1.0, 0)
    else
        TaskVehicleEscort(ped, veh, who, -1, GetEntitySpeed(ahead), ESCORT_STYLE, d.brain.escort + 0.0, 20, 5.0)
    end
    SetPedKeepTask(ped, true)
    return true
end

local GROUND_MAX = 15               -- ciCOLLISION_STREAMING_MAX
local grounded, groundedN = {}, 0   -- ped -> true while the ground is loaded about it
local meshed = false                -- one region of walking ground asked for

--- What of it the game holds still for want of ground (its vehicle, or itself), or nil.
local function waitsFor(ped)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 then return IsEntityWaitingForWorldCollision(veh) and veh or nil end
    return IsEntityWaitingForWorldCollision(ped) and ped or nil
end

-- The flag alone doesn't free one the game has already fixed: it loads no ground round a fixed entity, and keeps it fixed for
-- want of ground (found 2026-12-23: with everybody 700 m off at the ambush, the Convoy's truck and escort never left). So
-- the ground is asked for where it is, every frame until it has it; from there on the flag holds.
CreateThread(function()
    while true do
        local any = false
        for ped in pairs(grounded) do
            local e = DoesEntityExist(ped) and NetworkHasControlOfEntity(ped) and waitsFor(ped)
            if e then
                local c = GetEntityCoords(e)
                RequestAdditionalCollisionAtCoord(c.x, c.y, c.z)
                any = true
            end
        end
        Wait(any and 0 or 500)
    end
end)

--- One on its way with no ground loaded about it has it loaded (their LOAD_COLLISION_ON_PED_IF_POSSIBLE, and walking ground
--- for a group of more than five), let go once it has stopped going anywhere.
local function ground(ped, t)
    local going = t and (GOING[t.st] or t.st == 'attack' or t.st == 'combat') and not IsPedDeadOrDying(ped, true)
    if grounded[ped] then
        if not going then
            SetEntityLoadCollisionFlag(ped, false)
            grounded[ped], groundedN = nil, groundedN - 1
        end
        return
    end
    if not going or groundedN >= GROUND_MAX then return end
    if not waitsFor(ped) and not IsEntityWaitingForWorldCollision(ped) then return end
    SetEntityLoadCollisionFlag(ped, true)
    grounded[ped], groundedN = NetworkGetNetworkIdFromEntity(ped), groundedN + 1
    if meshed then return end
    local p, n, mine = GetEntityCoords(ped), 0, GetPedRelationshipGroupHash(ped)
    for idx in pairs(M.state.net.peds) do
        local o = M.entity('peds', tonumber(idx))
        if o and o ~= ped and GetPedRelationshipGroupHash(o) == mine and #(GetEntityCoords(o) - p) < 50.0 then n = n + 1 end
    end
    if n > 5 then
        AddNavmeshRequiredRegion(p.x, p.y, 125.0)
        meshed = true
    end
end

--- Those let go or gone give their place back.
local function sweepGround()
    for ped, net in pairs(grounded) do
        local there = DoesEntityExist(ped) and NetworkGetNetworkIdFromEntity(ped) == net
        if not there or Entity(ped).state.pdMissionReleased then
            if there then SetEntityLoadCollisionFlag(ped, false) end
            grounded[ped], groundedN = nil, groundedN - 1
        end
    end
end

local function ungroundAll()
    for ped in pairs(grounded) do
        if DoesEntityExist(ped) then SetEntityLoadCollisionFlag(ped, false) end
    end
    grounded, groundedN = {}, 0
    if meshed then RemoveNavmeshRequiredRegions() meshed = false end
end

local ENTER_NEAR, ENTER_SPEED = 15.0, 5.0
local ENTER_TASK = joaat('SCRIPT_TASK_ENTER_VEHICLE')
local boarding = {}                 -- ped -> the seat it is making for ('full': none free, 'in': it is in)

--- The seat it takes: the one its file names, if free (or its occupant dead), else the first such (the driver's only if
--- the file names that).
local function seatFor(veh, want)
    local function open(s)
        local o = GetPedInVehicleSeat(veh, s)
        return o == 0 or IsPedDeadOrDying(o, true)
    end
    if want and want >= 0 and open(want) then return want end
    for s = want == -1 and -1 or 0, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        if open(s) then return s end
    end
    return nil
end

--- Their ciTASK_GOTO_ENTITY at a vehicle: near it, with both all but still, the ped gets in. True while that is all it does.
local function boards(ped, d, t)
    local how = d.brain and d.brain.enter
    local veh = how and t.st == 'goto_target' and t.target and t.target.kind == 'vehicles' and targetEntity(t.target)
    if not veh then boarding[ped] = nil return false end
    if IsPedInVehicle(ped, veh, false) then
        if boarding[ped] ~= 'in' then
            boarding[ped] = 'in'
            if how.stay then
                SetPedCombatAttributes(ped, 3, false)              -- CA_LEAVE_VEHICLES
                SetBlockingOfNonTemporaryEvents(ped, false)
            end
        end
        return true
    end
    local own = GetVehiclePedIsIn(ped, false)
    local from = own ~= 0 and own or ped
    if #(GetEntityCoords(from) - GetEntityCoords(veh)) > ENTER_NEAR or GetEntitySpeed(from) > ENTER_SPEED or GetEntitySpeed(veh) > ENTER_SPEED then
        if boarding[ped] ~= nil then boarding[ped], given[ped] = nil, nil end      -- (told to go to it again)
        return false
    end
    local seat = seatFor(veh, how.seat)
    if not seat then boarding[ped] = 'full' return true end
    if boarding[ped] ~= seat or GetScriptTaskStatus(ped, ENTER_TASK) == 7 then
        boarding[ped] = seat
        SetBlockingOfNonTemporaryEvents(ped, true)
        SetPedCombatAttributes(ped, 1, true)                       -- CA_USE_VEHICLE
        if how.stay and (how.seat or -1) >= 0 then SetPedConfigFlag(ped, 184, true) end    -- PCF_PreventAutoShuffleToDriversSeat
        local pace = d.brain.sprint and Entity(ped).state.pdAggro and SPRINT or d.brain.walk and WALK or RUN
        -- (8, ECF_JACK_ANYONE: a dead ped is pulled out of the seat)
        TaskEnterVehicle(ped, veh, how.warp or -1, seat, pace, IsVehicleSeatFree(veh, seat) and 1 or 8, 0)
    end
    return true
end

local ROUTE_NOT_FOUND = 2           -- NAVMESHROUTE_ROUTE_NOT_FOUND
local BARRED_MS = 30000
local pushed = {}
local barred = {}                   -- ped -> when it last had no way there

--- An alarmed one on foot with no way to where it is going fights for half a minute before it is sent there again.
local function isBarred(ped, t)
    return t.spooked and barred[ped] and GetGameTimer() - barred[ped] <= BARRED_MS or false
end

--- On its way by the brain: a defensive guard with no way there comes forward instead, and a driver whose car can't
--- get to a road says so (server/brain.lua has it leave the car and run).
local function wayBarred(ped, d, t)
    local b = d.brain or {}
    if t.st ~= 'goto' then return end
    local veh = GetVehiclePedIsIn(ped, false)
    local lost = veh == 0 and GetNavmeshRouteResult(ped) == ROUTE_NOT_FOUND
    if lost and not isBarred(ped, t) then
        barred[ped] = GetGameTimer()
        if t.spooked then
            ClearPedTasks(ped)
            given[ped] = nil                                       -- (client/peds.lua has it fight: M.brainGoing)
        end
    end
    if lost and b.pushes and not pushed[ped] and GetPedCombatMovement(ped) == 1 then
        pushed[ped] = true
        SetPedCombatMovement(ped, 2)                               -- CM_WILLADVANCE
        SetPedCombatAttributes(ped, 28, true)                      -- CA_CAN_USE_FRUSTRATED_ADVANCE
        SetPedCombatAttributes(ped, 50, true)                      -- CA_CAN_CHARGE
        SetPedCombatAttributes(ped, 71, true)                      -- CA_PERMIT_CHARGE_BEYOND_DEFENSIVE_AREA
        RemovePedDefensiveArea(ped, false)
    end
    if b.bails and veh ~= 0 and not Entity(ped).state.pdStuck then
        local m = GetEntityModel(veh)
        -- (IS_CONTROLLED_VEHICLE_UNABLE_TO_GET_TO_ROAD)
        if not (IsThisModelABoat(m) or IsThisModelAPlane(m) or IsThisModelAHeli(m)) and truthy(Citizen.InvokeNative(0x3E38E28A1D80DDF6, ped)) then
            Entity(ped).state:set('pdStuck', true, true)
        end
    end
end

-- Off-screen flight (ours, as the bots' off-screen travel in client/bots.lua): GTA runs no flying AI or physics far
-- from every player (found 2026-11-23: the Prison Break finale's Lazer stood on Fort Zancudo's runway for minutes
-- with the only player 4 km off, and took off at once with them 250 m away). A pilot on its way to defend or attack,
-- beyond AIR_FAR of this game's camera and player, is held still and moved straight at its target at AIR_HOP_SPEED,
-- AIR_HOP_HEIGHT over the ground (GTA's heightmap, known everywhere); in range of a player it is let go at that
-- speed and given its task again.
local AIR_FAR = 250.0
local AIR_FAR_FLYING = 500.0
local AIR_NEAR = 180.0
local TAKE_MS = 4000                -- how long one is asked for (server/brain.lua handOver)
local AIR_HOP_SPEED, AIR_HOP_HEIGHT = 60.0, 150.0
local held = {}                     -- vehicle -> when it was last moved
local ghosted = {}                  -- vehicle -> true while it has no collision (held well up)

--- The nearest of the run's players this game knows of (and its camera) to a place.
local function nearestCrew(p)
    local best = math.min(#(GetFinalRenderedCamCoord() - p), #(GetEntityCoords(PlayerPedId()) - p))
    for src in pairs(M.state and M.state.crew or {}) do
        local pl = GetPlayerFromServerId(tonumber(src))
        if pl ~= -1 then best = math.min(best, #(GetEntityCoords(GetPlayerPed(pl)) - p)) end
    end
    return best
end
M.nearestCrew = nearestCrew             -- (client/routes.lua carries its helicopters by it too)

local function farFlight(ped, t)
    local veh = aircraftOf(ped)
    if not veh or not NetworkHasControlOfEntity(veh) then return false end
    -- (held by the game that flew it until now: the hold is on the aircraft)
    if not held[veh] and Entity(veh).state.pdAirHeld then
        held[veh] = GetGameTimer()
        ghosted[veh] = GetEntityCollisionDisabled(veh) and true or nil
    end
    local to = (t.st == 'defend' or t.st == 'attack' or t.st == 'goto_target') and targetPos(t.target) or nil
    if not to and not held[veh] then return false end
    local p = GetEntityCoords(veh)
    -- (one already let go and flying is taken back only from AIR_FAR_FLYING: found 2026-11-23, held again at 267 m
    -- in the middle of its pursuit, the Lazer's pilot bailed out of the frozen jet and fell into the sea)
    local limit = (not held[veh] and IsEntityInAir(veh) and GetEntitySpeed(veh) > 20.0) and AIR_FAR_FLYING or AIR_FAR
    local far = to ~= nil and nearestCrew(p) > limit
    if far then
        local now = GetGameTimer()
        if not held[veh] then
            FreezeEntityPosition(veh, true)
            held[veh] = now
            Entity(veh).state:set('pdAirHeld', true, true)
        end
        -- (and no collision while held well up, as the bots' own: client/bots.lua grounded; found 2026-11-26, the
        -- police Maverick held 180 m off the Velum parked at Sandy Shores, in the way of its take-off)
        local high = GetEntityHeightAboveGround(veh) > 30.0
        if high ~= (ghosted[veh] == true) then
            SetEntityCollision(veh, not high, true)
            ghosted[veh] = high or nil
        end
        local flat = vector2(to.x - p.x, to.y - p.y)
        local left = #flat
        -- (in to AIR_NEAR of its target, inside the player's AIR_FAR when the target is theirs: found 2026-11-23, held
        -- at its 298 m it shadowed the Velum frozen for a minute and a half, never near enough to be let go)
        -- (nearer, the higher it is: found 2026-12-23, Series A Funding's helicopters held 180 m off and 190 m up, 264 m
        -- from the crew, and never let go)
        local up = math.min(math.abs(p.z - to.z), AIR_FAR - 30.0)
        local stop = math.min(AIR_NEAR, math.sqrt((AIR_FAR - 20.0) ^ 2 - up * up))
        if left > stop then
            local step = math.min(left - stop, AIR_HOP_SPEED * math.min(now - held[veh], 2000) / 1000)
            local dir = flat / left
            local at = vector2(p.x, p.y) + dir * step
            local z = math.max(GetHeightmapTopZForPosition(at.x, at.y) + AIR_HOP_HEIGHT, to.z)
            SetEntityCoords(veh, at.x, at.y, z, false, false, false, false)
            SetEntityHeading(veh, GetHeadingFromVector_2d(dir.x, dir.y))
        end
        held[veh] = now
        return true
    end
    if held[veh] then
        held[veh] = nil
        Entity(veh).state:set('pdAirHeld', nil, true)
        if ghosted[veh] then
            SetEntityCollision(veh, true, true)
            ghosted[veh] = nil
        end
        FreezeEntityPosition(veh, false)
        initPlane(veh)
        if IsThisModelAPlane(GetEntityModel(veh)) and IsEntityInAir(veh) then
            ControlLandingGear(veh, 3)                               -- (gear up: it was moved into the air)
            SetVehicleForwardSpeed(veh, AIR_HOP_SPEED)
        end
        return 'released'
    end
    return false
end

--- Their PROCESS_PED_BODY: a pilot of a plane in the air whose controls are shot out crashes it (MISSION_CRASH,
--- with the broken parts no longer spoiling its handling, so it can).
local crashing = {}
local function crashIfBroken(ped)
    local veh, plane = aircraftOf(ped)
    if not veh then return end
    -- (an aircraft this game flies from far off, server/session.lua piloted: the ground under it while it is on it)
    if not IsEntityInAir(veh) then
        local p = GetEntityCoords(veh)
        if #(p - GetFinalRenderedCamCoord()) > 300.0 then RequestCollisionAtCoord(p.x, p.y, p.z) end
    end
    if not plane or crashing[ped] or not IsEntityInAir(veh) or ArePlaneControlPanelsIntact(veh, true) then return end
    if not NetworkHasControlOfEntity(veh) then NetworkRequestControlOfEntity(veh) return end
    crashing[ped] = true
    Citizen.InvokeNative(0xC361AA040D6637A8, veh, true)         -- SET_VEHICLE_BROKEN_PARTS_DONT_AFFECT_AI_HANDLING (not there by name)
    local p = GetEntityCoords(ped)
    TaskPlaneMission(ped, veh, 0, 0, p.x, p.y, p.z, MISSION_CRASH, GetEntitySpeed(veh), 0.0, -1.0, 0, 0, false)
end

--- The server hands this game an aircraft another one holds near its player (server/brain.lua handOver): asked for until
--- it comes, and put where it really is. This game's copy of one held out of its owner's sight stays where it was last
--- seen; from there farFlight goes on with it: let go near the player.
RegisterNetEvent('pd_mission:client:take', function(net, pos)
    if not (M.state and M.state.phase == 'running') or not NetworkDoesNetworkIdExist(net) then return end
    local veh = NetworkGetEntityFromNetworkId(net)
    local ends = GetGameTimer() + TAKE_MS
    while DoesEntityExist(veh) and not NetworkHasControlOfEntity(veh) and GetGameTimer() < ends do
        NetworkRequestControlOfEntity(veh)
        local pilot = GetPedInVehicleSeat(veh, -1)
        if pilot ~= 0 then NetworkRequestControlOfEntity(pilot) end
        Wait(0)
    end
    if not DoesEntityExist(veh) or not NetworkHasControlOfEntity(veh) then return end
    if #(GetEntityCoords(veh) - pos) > 30.0 then SetEntityCoords(veh, pos.x, pos.y, pos.z, false, false, false, false) end
    held[veh] = GetGameTimer()
    ghosted[veh] = GetEntityCollisionDisabled(veh) and true or nil      -- (farFlight gives it back as it lets go)
end)

--- Is this ped the brain's to move (and not another script's)?
--- Is it on its way down a rope? Left alone then (their PROCESS_CANCELLING_RAPPEL_TASK: it falls when its helicopter is lost).
function M.roping(ped)
    return GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_RAPPEL_FROM_HELI')) <= 1
end

local function ropes(ped, d)
    if not (d.brain and d.brain.rope) or IsPedDeadOrDying(ped, true) or not M.roping(ped) then return false end
    local heli = (d.vehicle or -1) >= 0 and M.entity('vehicles', d.vehicle)
    if IsEntityInAir(ped) and GetVehiclePedIsIn(ped, false) == 0 and (not heli or not IsVehicleDriveable(heli, false)) then
        ClearPedTasks(ped)
        SetPedToRagdoll(ped, 10000, 20000, 0, false, true, false)
        return false
    end
    return true
end

local function brainPed(s, idx, ped, d)
    if d and (ropes(ped, d) or Entity(ped).state.pdDropFlee) then return false end
    if not d then return false end
    if s.collected[idx] then
        -- (one that keeps to its tasks while it follows somebody: none now, so it follows)
        local t = d.brain and d.brain.grouped and Entity(ped).state.pdMissionTask
        if not t or t.st == 'collected' then
            if t and given[ped] then
                given[ped] = nil
                ClearPedTasks(ped)
            end
            return false
        end
    end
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
            sweepGround()
            for idx in pairs(s.net.peds) do
                local i = tonumber(idx)
                local ped = M.entity('peds', i)
                local d = M.mission.peds[i + 1]
                if ped and not M.crowdHolds(i) and NetworkHasControlOfEntity(ped) and brainPed(s, idx, ped, d) then
                    local t = Entity(ped).state.pdMissionTask
                    local flying = t and t.v and farFlight(ped, t)
                    if flying == 'released' then given[ped], chasing[ped], escorting[ped] = nil, nil, nil end
                    local g = given[ped]
                    if t and t.v and t.spooked and escorting[ped] and M.brainGoing(ped) == false then
                        escorting[ped] = nil                    -- (client/peds.lua has it fight)
                    elseif storms(ped, d, t) then
                        given[ped] = nil
                    elseif t and t.v and flying ~= true and not isBarred(ped, t) and not escort(ped, d, t) and not boards(ped, d, t) and not follows(ped, d, t) then
                        local stalled = g and g.v == t.v and GOING[t.st] and not t.wait and now - g.at > STALL_MS
                                        and #(GetEntityCoords(ped) - g.from) < 1.0 and not IsPedInCombat(ped, 0)
                        -- an aircraft pilot's defend or attack changes task with its distance and flight
                        local air = g and g.air and (function()
                            local veh, plane = aircraftOf(ped)
                            return veh and airMode(ped, veh, plane, t.target) or nil
                        end)()
                        if not g or g.v ~= t.v or g.pending or stalled or (g.air and air and air ~= g.air) then
                            local ok, mode = false, nil
                            if not (GOING[t.st] and waitsForThem(ped)) then ok, mode = act(ped, d, t) end
                            given[ped] = { v = t.v, at = now, from = GetEntityCoords(ped), pending = not ok, air = mode }
                        elseif t.st == 'cover' then
                            takeCover(ped, d)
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
                    ground(ped, t)
                    if t and t.v then wayBarred(ped, d, t) end
                    crashIfBroken(ped)
                elseif ped then
                    given[ped], chasing[ped], escorting[ped], boarding[ped] = nil, nil, nil, nil
                    if grounded[ped] then grounded[ped], groundedN = nil, groundedN - 1 end
                    -- An aircraft another game is moving along off-screen, in sight of this player: this game flies it now.
                    local veh = GetVehiclePedIsIn(ped, false)
                    if veh ~= 0 and not NetworkHasControlOfEntity(veh) and Entity(veh).state.pdAirHeld
                        and #(GetEntityCoords(PlayerPedId()) - GetEntityCoords(veh)) < AIR_FAR then
                        NetworkRequestControlOfEntity(veh)
                        NetworkRequestControlOfEntity(ped)
                    end
                    held[veh], ghosted[veh] = nil, nil
                end
            end
            Wait(500)
        else
            ungroundAll()
            given, held, ghosted, crashing, escorting, boarding, pushed, barred, chasing = {}, {}, {}, {}, {}, {}, {}, {}, {}
            Wait(1000)
        end
    end
end)

--- The state's own name for client/peds.lua: a ped going somewhere for the brain isn't to be put into combat.
function M.brainGoing(ped)
    local t = Entity(ped).state.pdMissionTask
    if t == nil or not GOING[t.st] then return t ~= nil and t.st == 'bail' end
    if isBarred(ped, t) then return false end
    if t.spooked and boarding[ped] == 'full' then return false end      -- (no seat left for it: it fights)
    -- (an escort with its target that has noticed the crew fights, as theirs)
    if t.spooked and t.st == 'goto_target' then
        local info = Entity(ped).state.pdMission
        local ahead, dist, _, range = escortOf(ped, info and M.mission and M.mission.peds[info.i + 1], t)
        if ahead and dist <= range + ESCORT_DROPPED then return false end
    end
    return true
end

exports('devBrainBody', function()
    local out = {}
    for ped, g in pairs(given) do
        local info = Entity(ped).state.pdMission
        local t = Entity(ped).state.pdMissionTask
        out[tostring(info and info.i or ped)] = { v = g.v, st = t and t.st, n = t and t.n, pending = g.pending, air = g.air,
                                                   speed = GetEntitySpeed(ped), inCar = GetVehiclePedIsIn(ped, false) ~= 0 }
    end
    return out
end)
