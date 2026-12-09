-- The cab's owner (AM_TAXI.sc): CONTROL_TAXI_BODY (4756) and what it needs.
--   * the spawn search of the player who called (CONTROL_TAXI_CREATION_CLIENT 7733, SPAWN_TAXI_NEAR_PLAYER_MP 2024,
--     GENERATE_MP_TAXI_SPAWN_POS_AND_HEADING_TO_PLAYER 1929) and the cab and driver (CREATE_MP_TAXI 1802: their host
--     makes them where the caller's machine found room; here the caller's machine makes them, networked);
--   * who owns the cab and driver (UPDATE_TAXI_NETWORK_CONTROL_MIGRATE_FLAGS 7530): the player it is reserved for,
--     then the player in charge; everyone else lets them go;
--   * the driver's tasks per state, the pick-up spot (2274), the pull-over side (2403), the drop-off spot (2492);
--   * SHOULD_TAXI_DRIVER_FLEE (4617);
--   * what only this machine can see, sent to the server (`facts`).

local S = TX.S
local L = TX.L
local O = {}           -- [i] = the owner's own biPT_ task bits and searches for that cab (their PT)
TX.O = O
local DICT = 'ODDJOBS@TAXI@DRIVER'
local LEAN = { 'leanover_enter', 'leanover_idle', 'leanover_exit' }

local TASK = {
    PERFORM_SEQUENCE = joaat('SCRIPT_TASK_PERFORM_SEQUENCE'),
    DRIVE_TO_COORD = joaat('SCRIPT_TASK_VEHICLE_DRIVE_TO_COORD'),
    VEHICLE_MISSION = joaat('SCRIPT_TASK_VEHICLE_MISSION'),
    VEHICLE_PARK = joaat('SCRIPT_TASK_VEHICLE_PARK'),
    SMART_FLEE_PED = joaat('SCRIPT_TASK_SMART_FLEE_PED'),
    SMART_FLEE_POINT = joaat('SCRIPT_TASK_SMART_FLEE_POINT'),
    LEAVE_ANY_VEHICLE = joaat('SCRIPT_TASK_LEAVE_ANY_VEHICLE'),
    LEAVE_VEHICLE = joaat('SCRIPT_TASK_LEAVE_VEHICLE'),
}
TX.TASK = TASK
local PERFORMING, FINISHED = 1, 7
local MISSION_STOP, MISSION_FLEE = 5, 8
local PARK_PARALLEL, PARK_PULL_OVER = 0, 3

local function status(ped, task) return GetScriptTaskStatus(ped, task) end
local function performing(ped, task) return status(ped, task) == PERFORMING end
--- IS_SCRIPT_TASK_RUNNING_OR_STARTING
local function runningOrStarting(ped, task)
    local s = status(ped, task)
    return s == 0 or s == PERFORMING
end
TX.runningOrStarting = runningOrStarting

local function own(i)
    O[i] = O[i] or { nodeSearch = -1, pickupSearch = -1 }
    return O[i]
end

local function playingLean(drv)
    for _, a in ipairs(LEAN) do
        if IsEntityPlayingAnim(drv, DICT, a, 3) then return a end
    end
end

--- CLEAR_TAXI_DRIVER_TASKS (4718)
function TX.clearDriverTasks(drv, force, clearLookAt)
    if drv == 0 or not NetworkHasControlOfEntity(drv) or IsPedInjured(drv) then return end
    if clearLookAt then TaskClearLookAt(drv) end
    if not force and playingLean(drv) then return end
    ClearPedTasks(drv)
end

-- ---- road nodes ------------------------------------------------------------------------------------------

-- FiveM's names: REQUEST_PATH_NODES_IN_AREA_THIS_FRAME is RequestPathsPreferAccurateBoundingstruct,
-- GET_POSITION_BY_SIDE_OF_ROAD is GetPointOnRoadSide (checked against FiveM's native list)
local function requestNodes(x1, y1, x2, y2)
    RequestPathsPreferAccurateBoundingstruct(x1 + 0.0, y1 + 0.0, x2 + 0.0, y2 + 0.0)
    return AreNodesLoadedForArea(x1 + 0.0, y1 + 0.0, x2 + 0.0, y2 + 0.0) and true or false
end

--- GET_POSITION_BY_SIDE_OF_ROAD
local function sideOfRoad(p, dir)
    local ok, out = GetPointOnRoadSide(p.x, p.y, p.z, dir)
    return ok, out
end

--- GENERATE_VEHICLE_CREATION_POS_FROM_PATHS has no entry in FiveM's native list (nor does its hash): ours picks
--- a road node at least minR from the search point among the nearest 80, at random, and its direction.
local function creationPosFromPaths(search, minR, flags)
    for _ = 1, 4 do
        local n = math.random(8, 80)
        local ok, node, heading = GetNthClosestVehicleNodeWithHeading(search.x, search.y, search.z, n, flags, 3.0, 0.0)
        if ok and #(node - search) >= minR then
            local r = math.rad(heading)
            return true, node, vector3(-math.sin(r), math.cos(r), 0.0)
        end
    end
    return false
end

local function cityFlags(p)
    -- NF_INCLUDE_SWITCHED_OFF_NODES, plus NF_IGNORE_SWITCHED_OFF_DEADENDS outside the countryside
    return TaxiAreas.deadEndZone(GetNameOfZone(p.x, p.y, p.z)) and 1 or 9
end

local function obscured(p, veh)
    return IsPointObscuredByAMissionEntity(p.x, p.y, p.z, 3.0, 3.0, 3.0, veh or 0)
end

--- GET_MP_TAXI_PICK_UP_PLAYER_DESTINATION (2274): 2 nodes a frame, 50 at most.
local function pickupSpot(o, dest, veh)
    local flags = cityFlags(dest)
    if not requestNodes(dest.x - 250.0, dest.y - 250.0, dest.x + 250.0, dest.y + 250.0) then return false end
    local c, h = TaxiAreas.specialTitleUpdate(dest, 1)
    if not c then c, h = TaxiAreas.special(dest, 1) end
    if c then return true, c, h end
    if o.pickupSearch < 0 then o.pickupSearch = 0 end
    local zMult = dest.z == 1.0 and 0.0 or 3.0
    local stopAt = o.pickupSearch + 2
    while o.pickupSearch < stopAt do
        local ok, node, heading = GetNthClosestVehicleNodeWithHeading(dest.x, dest.y, dest.z, o.pickupSearch, flags, zMult, 2.5)
        local id = ok and GetNthClosestVehicleNodeId(node.x, node.y, node.z, 1, flags, 3.0, 0.0) or 0
        o.pickupSearch = o.pickupSearch + 1
        if ok and IsVehicleNodeIdValid(id) and (TaxiAreas.sameLevel(dest, node) or math.abs(dest.z - node.z) < 0.5)
            and not obscured(node, veh) then
            return true, node, heading
        end
        if o.pickupSearch >= 50 and ok then return true, node, heading end
    end
    return false
end

--- GET_TAXI_PULL_OVER_FOR_PLAYER_INFO (2403): the kerb on the cab's side of the road, facing its way.
local function pullOverInfo(taxiPos, nodePos, nodeHeading)
    local flags = cityFlags(nodePos)
    local id = GetNthClosestVehicleNodeId(nodePos.x, nodePos.y, nodePos.z, 1, flags, 3.0, 0.0)
    if not IsVehicleNodeIdValid(id) then return false end
    local node = GetVehicleNodePosition(id)
    local okF, fwd = sideOfRoad(node, 0)
    local okB, back = sideOfRoad(node, 1)
    if okF and okB then
        local v1 = fwd - node
        local v2 = vector3(-v1.y, v1.x, 0.0)
        local v3 = taxiPos - nodePos
        if v2.x * v3.x + v2.y * v3.y < 0.0 then return true, fwd, nodeHeading end
        return true, back, TaxiAreas.wrap(nodeHeading + 180.0, 0.0, 360.0)
    end
    local ok, any = sideOfRoad(node, -1)
    if ok then return true, any, nodeHeading end
    return false
end

--- GET_MP_TAXI_PULL_IN_SPOT_NEAR_COORDS (2492): a kerb spot by the destination.
local function pullInSpot(o, dest, veh)
    local flags = cityFlags(dest)
    if not requestNodes(dest.x - 1000.0, dest.y - 1000.0, dest.x + 1000.0, dest.y + 1000.0) then return false end
    if o.nodeSearch < 0 then o.nodeSearch = 0 end
    local zMult = dest.z == 1.0 and 0.0 or 3.0
    local stopAt = o.nodeSearch + 2
    local pos, head
    while o.nodeSearch < stopAt do
        local ok, node, heading, lanes = GetNthClosestVehicleNodeWithHeading(dest.x, dest.y, dest.z, o.nodeSearch, flags, zMult, 2.5)
        pos, head = node, heading
        local id = ok and GetNthClosestVehicleNodeId(node.x, node.y, node.z, 1, flags, 3.0, 0.0) or 0
        o.nodeSearch = o.nodeSearch + 1
        if ok and IsVehicleNodeIdValid(id) then
            local okRoad, _, _, lanesSouth, lanesNorth, reservation = GetClosestRoad(node.x, node.y, node.z, 1.0, 1, true)
            if okRoad then
                local south = heading < 90.0 or heading >= 270.0
                local sideLanes = south and lanesSouth or lanesNorth
                local oneWay = lanes == sideLanes
                local offset = 0.0
                if reservation >= 0.0 and not GetVehicleNodeIsSwitchedOff(id) and GetVehicleNodeIsGpsAllowed(id) then
                    if oneWay then
                        offset = 4.5 * sideLanes * 0.5
                        if sideLanes > 2 then offset = offset + (sideLanes - 2) * 1.0 end
                    else
                        offset = 4.5 * sideLanes
                        if sideLanes > 1 then offset = offset + (sideLanes - 1) * 1.0 end
                    end
                    local _, _, props = GetVehicleNodeProperties(node.x, node.y, node.z)
                    props = props or 0
                    if props & 64 ~= 0 then offset = offset + 0.9 * reservation end
                    if props & 4 ~= 0 then offset = offset - 0.7 end
                end
                if TaxiAreas.sameLevel(dest, node) or math.abs(dest.z - node.z) < 0.5 then
                    local kerb = GetOffsetFromCoordAndHeadingInWorldCoords(node.x, node.y, node.z, heading, offset + 0.0, 0.0, 0.0)
                    if not obscured(kerb, veh) then
                        local c, h = TaxiAreas.specialTitleUpdate(kerb, 1)
                        if not c then c, h = TaxiAreas.special(kerb, 1) end
                        if c then return true, c, h end
                        return true, kerb, heading
                    end
                end
            end
        end
        if o.nodeSearch >= 50 then return true, dest, head or 0.0 end
    end
    return false, pos, head
end

-- ---- the spawn (SPAWN_TAXI_NEAR_PLAYER_MP 2024) ------------------------------------------------------------

--- IS_POINT_OK_FOR_NET_ENTITY_CREATION, as far as one machine can tell (theirs also asks every player's view).
local function pointOk(p, vehR, pedR, objR, viewR)
    return not IsAnyVehicleNearPoint(p.x, p.y, p.z, vehR) and not IsAnyPedNearPoint(p.x, p.y, p.z, pedR)
        and not IsAnyObjectNearPoint(p.x, p.y, p.z, objR, false) and GetNumberOfFiresInRange(p.x, p.y, p.z, 2.5) == 0
        and not IsSphereVisible(p.x, p.y, p.z, viewR)
end

--- IS_SPAWN_POSITION_SAFE_FOR_MP_TAXI (1879)
local function spawnSafe(player, p, maxD, minD)
    local d = #(player - p)
    if d >= maxD or d <= minD then return false end
    if IsSphereVisible(p.x, p.y, p.z, 2.5) then return false end
    if obscured(p) then return false end
    return not TaxiAreas.restricted(p, false)
end

--- GENERATE_MP_TAXI_SPAWN_POS_AND_HEADING_TO_PLAYER (1929)
local function generateSpawn(playerPos, flags, minR)
    if IsPedInjured(PlayerPedId()) then return false end
    local ok, node = GetNthClosestVehicleNodeWithHeading(playerPos.x, playerPos.y, playerPos.z, L.nodeSearch, flags, 100.0, 2.5)
    if not ok then
        L.nodeSearch = L.nodeSearch + 1
        return false
    end
    if #(playerPos - node) <= 50.0 then
        for _ = 1, 5 do
            local got, at, linkDir = creationPosFromPaths(node, minR, flags)
            if got then
                local heading = TaxiAreas.wrap(-math.deg(math.atan(linkDir.x, linkDir.y)), 0.0, 360.0)
                if spawnSafe(playerPos, at, Taxi.START_WANDER_DISTANCE, minR) then
                    -- (their IS_POINT_OK_FOR_NET_ENTITY_CREATION here tests the zero vector, not this point:
                    -- it passes, so it isn't run)
                    local ahead = GetOffsetFromCoordAndHeadingInWorldCoords(at.x, at.y, at.z, heading, 0.0, 1.0, 0.0)
                    local a, b = ahead - at, node - at
                    if GetAngleBetween_2dVectors(a.x, a.y, b.x, b.y) > 60.0 then
                        heading = TaxiAreas.wrap(heading + 180.0, 0.0, 360.0)
                    end
                    return true, at, heading
                end
            end
        end
    end
    L.nodeSearch = L.nodeSearch + 1
    return false
end

local function spawnNearPlayer()
    RequestModel(Taxi.MODEL)
    RequestModel(Taxi.DRIVER)
    if not HasModelLoaded(Taxi.MODEL) or not HasModelLoaded(Taxi.DRIVER) then return false end
    local p = GetEntityCoords(PlayerPedId())
    if not TaxiAreas.creationArea(p) then
        local country = TaxiAreas.deadEndZone(GetNameOfZone(p.x, p.y, p.z))
        local a = L.spawnAttempts or 0
        local flags
        if country then flags = a < 2 and 0 or (a < 5 and 9 or 1) else flags = a < 5 and 8 or 9 end
        if (L.nodeSearch or -1) == -1 then L.nodeSearch = 0 end
        local ok, at, heading = generateSpawn(p, flags, 40.0)
        if ok then
            L.creation = { pos = at, heading = heading }
            L.spawnAttempts, L.nodeSearch = 0, -1
            return true
        end
        if L.nodeSearch >= 5 then
            L.spawnAttempts = a + 1
            L.nodeSearch = 0
        end
        return false
    end
    for _, c in ipairs(TaxiAreas.creationPoints(p) or {}) do
        if pointOk(c.coord, 6.0, 1.0, 1.0, 5.0) then
            L.creation = { pos = c.coord, heading = c.heading }
            L.spawnAttempts, L.nodeSearch = 0, -1
            return true
        end
    end
    return false
end

--- CREATE_MP_TAXI (1802): every setting of theirs, on the caller's machine.
local function createTaxi(i, pos, heading)
    if IsPointObscuredByAMissionEntity(pos.x, pos.y, pos.z, 3.0, 3.0, 3.0, 0) then return false end
    ClearAreaOfVehicles(pos.x, pos.y, pos.z, 1.5, false, false, false, false, false)
    local veh = CreateVehicle(Taxi.MODEL, pos.x, pos.y, pos.z, heading + 0.0, true, false)
    if veh == 0 then return false end
    local vnet = VehToNet(veh)
    SetNetworkIdExistsOnAllMachines(vnet, true)
    SetVehicleIsStolen(veh, false)
    SetVehicleOnGroundProperly(veh)
    SetVehicleHasBeenOwnedByPlayer(veh, true)
    SetVehicleAutomaticallyAttaches(veh, false, 0)
    SetDisablePretendOccupants(veh, true)
    SetNetworkIdCanMigrate(vnet, true)
    local drv = CreatePedInsideVehicle(veh, 25, Taxi.DRIVER, -1, true, false)
    if drv == 0 then
        DeleteEntity(veh)
        return false
    end
    local dnet = PedToNet(drv)
    SetNetworkIdExistsOnAllMachines(dnet, true)
    SetVehicleForwardSpeed(veh, 5.0)
    SetBlockingOfNonTemporaryEvents(drv, true)
    SetModelAsNoLongerNeeded(Taxi.MODEL)
    SetModelAsNoLongerNeeded(Taxi.DRIVER)
    SetPedGetOutUpsideDownVehicle(drv, true)
    SetPedConfigFlag(drv, 29, true)        -- PCF_GetOutUndriveableVehicle
    SetPedConfigFlag(drv, 251, true)       -- PCF_AICanDrivePlayerAsRearPassenger
    SetPedCanBeDraggedOut(drv, false)
    SetPedCombatAttributes(drv, 5, false)  -- CA_ALWAYS_FIGHT
    SetPedCombatAttributes(drv, 17, true)  -- CA_ALWAYS_FLEE
    SetPedFleeAttributes(drv, 512, false)  -- FA_NEVER_FLEE
    SetEntityHealth(drv, 200)
    SetNetworkIdCanMigrate(dnet, true)
    TriggerServerEvent('pd_taxi:server:created', i, vnet, dnet)
    return veh, drv
end

--- CONTROL_TAXI_CREATION_CLIENT (7733)
function TX.creation(all)
    local reserved = false
    for i = 1, Taxi.MAX do
        local t = all[i]
        if t and t.r == TX.me and not t.t then reserved = true end
        if t and not t.t and t.r == TX.me and not L.created then
            if not L.creation then
                L.creationTimer = L.creationTimer or GetGameTimer()
                if GetGameTimer() - L.creationTimer < Taxi.TAXI_CREATION_TIME_LIMIT then
                    if spawnNearPlayer() then L.creationTimer = nil end
                elseif not L.doEndPhonecall then
                    L.doEndPhonecall = true
                end
            else
                local veh, drv = createTaxi(i, L.creation.pos, L.creation.heading)
                if veh then L.created, L.createdAt, L.createdEnts = i, GetGameTimer(), { veh, drv } end
            end
        end
    end
    if not reserved then L.creationTimer = nil end
    if L.created then
        local t = all[L.created]
        if not t or t.r ~= TX.me or t.t then
            L.created, L.creation, L.createdEnts = nil, nil, nil
        elseif GetGameTimer() - L.createdAt > 6000 then
            -- ours: the server never took the cab (an event lost): delete it and make another
            for _, e in ipairs(L.createdEnts or {}) do
                if DoesEntityExist(e) then
                    SetEntityAsMissionEntity(e, true, true)
                    DeleteEntity(e)
                end
            end
            L.created, L.creation, L.createdEnts = nil, nil, nil
        end
    end
end

-- ---- who owns the cab (UPDATE_TAXI_NETWORK_CONTROL_MIGRATE_FLAGS 7530, PROCESS_IN_CHARGE_OF_TAXI 7256) ------

local function canMigrate(e, on)
    if e ~= 0 and NetworkHasControlOfEntity(e) then SetNetworkIdCanMigrate(NetworkGetNetworkIdFromEntity(e), on) end
end

local function takeControl(e)
    if e == 0 then return end
    if NetworkHasControlOfEntity(e) then
        SetNetworkIdCanMigrate(NetworkGetNetworkIdFromEntity(e), false)
    else
        NetworkRequestControlOfEntity(e)
    end
end

function TX.migrate(all)
    for i = 1, Taxi.MAX do
        local t = all[i]
        if t and t.t then
            local v, d = TX.veh(t), TX.driver(t)
            if t.c and t.c ~= TX.me then
                canMigrate(v, true) canMigrate(d, true)
            elseif t.c == TX.me then
                -- the player in charge owns cab and driver for the ride (in theirs the driver follows the cab;
                -- in FiveM the driver has to be asked for too)
                takeControl(v) takeControl(d)
            elseif t.r == TX.me then
                takeControl(v) takeControl(d)
            else
                canMigrate(v, true) canMigrate(d, true)
            end
        end
    end
end

-- ---- SHOULD_TAXI_DRIVER_FLEE (4617) -------------------------------------------------------------------------

local function wantedRating()   -- GIVE_PARTICIPANT_WANTED_RATING(me, 1, CRIME_HASSLE)
    if TX.playerOk() then ReportCrime(PlayerId(), 37, GetWantedLevelThreshold(1)) end
end

local function shouldFlee(veh, drv)
    if TX.warpInProgress and TX.warpInProgress() then return false end
    if IsPedFleeing(drv) or IsPedInCombat(drv, 0) then return true end
    if IsVehicleStuckTimerUp(veh, 2, 30000) or IsVehicleStuckTimerUp(veh, 3, 30000)
        or IsVehicleStuckTimerUp(veh, 0, 7000) or IsVehicleStuckTimerUp(veh, 1, 7000) then return true end
    local p = GetEntityCoords(veh)
    if IsBulletInArea(p.x, p.y, p.z, 7.0, false) then
        if IsBulletInArea(p.x, p.y, p.z, 7.0, true) then wantedRating() end
        return true
    end
    if IsProjectileInArea(p.x - 15.0, p.y - 15.0, p.z - 15.0, p.x + 15.0, p.y + 15.0, p.z + 15.0, false) then
        if IsProjectileInArea(p.x - 15.0, p.y - 15.0, p.z - 15.0, p.x + 15.0, p.y + 15.0, p.z + 15.0, true) then wantedRating() end
        return true
    end
    local me = PlayerPedId()
    if HasEntityBeenDamagedByEntity(veh, me, true) or HasEntityBeenDamagedByEntity(drv, me, true) then
        wantedRating()
        return true
    end
    return false
end

-- ---- CONTROL_TAXI_BODY (4756) --------------------------------------------------------------------------------

local function missionStop(drv, veh)
    local p = GetEntityCoords(veh)
    TaskVehicleMissionCoorsTarget(drv, veh, p.x, p.y, p.z, MISSION_STOP, 5.0, Taxi.MODE_STOP, -1.0, 1.0, false)
end

local function leanIdle(drv, veh)
    RequestAnimDict(DICT)
    if not HasAnimDictLoaded(DICT) then return end
    if IsEntityPlayingAnim(drv, DICT, 'leanover_enter', 3) and GetEntityAnimCurrentTime(drv, DICT, 'leanover_enter') >= 1.0 then
        TaskClearLookAt(drv)
        TaskPlayAnim(drv, DICT, 'leanover_idle', 4.0, -8.0, -1, 1, 0.0, false, false, false)
    elseif not IsEntityPlayingAnim(drv, DICT, 'leanover_idle', 3) then
        if not IsVehicleStopped(veh) then
            if not performing(drv, TASK.VEHICLE_MISSION) or GetActiveVehicleMissionType(veh) ~= MISSION_STOP then
                missionStop(drv, veh)
            end
        elseif IsVehicleSeatFree(veh, 0) and not IsEntityPlayingAnim(drv, DICT, 'leanover_enter', 3) then
            TaskClearLookAt(drv)
            TaskPlayAnim(drv, DICT, 'leanover_enter', 8.0, -8.0, -1, 2, 0.0, false, false, false)
        end
    end
end

--- The lean back to the wheel: leanover_exit at 1.2 speed. Returns true while it plays.
local function leanExit(drv)
    if IsEntityPlayingAnim(drv, DICT, 'leanover_enter', 3) or IsEntityPlayingAnim(drv, DICT, 'leanover_idle', 3) then
        TaskPlayAnim(drv, DICT, 'leanover_exit', 4.0, -4.0, -1, 0, 0.0, false, false, false)
        return true
    elseif IsEntityPlayingAnim(drv, DICT, 'leanover_exit', 3) then
        SetEntityAnimSpeed(drv, DICT, 'leanover_exit', 1.2)
        return true
    end
    return false
end

--- SET_VEHICLE_WILL_FORCE_OTHER_VEHICLES_TO_STOP: not in FiveM's native list (nor its hash); left out.
local function forceStop() end

local applied = {}   -- the driver's settings, made again by whichever machine owns him (they stick only there)
local lastFacts = {}

local function reportFacts(i, o, veh, drv)
    local now = GetGameTimer()
    if lastFacts[i] and now - lastFacts[i] < 200 then return end
    lastFacts[i] = now
    TriggerServerEvent('pd_taxi:server:facts', i, {
        driverOk = not IsPedInjured(drv), driveable = IsVehicleDriveable(veh, false) and not IsEntityDead(veh),
        stopped = IsVehicleStopped(veh) and true or false,   -- natives answer 1: the server wants booleans
        atLights = IsVehicleStoppedAtTrafficLights(veh) and true or false,
        parking = (runningOrStarting(drv, TASK.VEHICLE_PARK) or runningOrStarting(drv, TASK.DRIVE_TO_COORD)) and true or false,
        seqFinished = status(drv, TASK.PERFORM_SEQUENCE) == FINISHED, pullOverDone = o.pullOverDone == true,
        speed = GetEntitySpeed(veh),
    })
end

local function release(i, veh, drv)
    forceStop(veh, false)
    if drv ~= 0 then
        SetPedConfigFlag(drv, 251, false)
        SetBlockingOfNonTemporaryEvents(drv, false)
        SetPedKeepTask(drv, true)
        SetNetworkIdCanMigrate(PedToNet(drv), true)
        SetEntityAsNoLongerNeeded(drv)
    end
    SetNetworkIdCanMigrate(VehToNet(veh), true)
    SetEntityAsNoLongerNeeded(veh)
    O[i] = nil
    TriggerServerEvent('pd_taxi:server:released', i)
end

function TX.body(i, t)
    local veh, drv = TX.veh(t), TX.driver(t)
    if veh == 0 then
        O[i] = nil
        return
    end
    if not NetworkHasControlOfEntity(veh) or drv == 0 or not NetworkHasControlOfEntity(drv) then return end
    local o = own(i)
    if t.s == S.CLEANUP then
        release(i, veh, drv)
        return
    end
    if IsPedInjured(drv) or not IsVehicleDriveable(veh, false) then
        reportFacts(i, o, veh, drv)
        return
    end
    if applied[drv] ~= true then
        applied[drv] = true
        SetBlockingOfNonTemporaryEvents(drv, not Taxi.stateIn(t.s, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT))
        SetPedConfigFlag(drv, 29, true)
        SetPedCanBeDraggedOut(drv, false)
        SetPedCombatAttributes(drv, 5, false)
        SetPedCombatAttributes(drv, 17, true)
        SetPedFleeAttributes(drv, 512, false)
        SetPedGetOutUpsideDownVehicle(drv, true)
    end
    local s = t.s
    if o.state ~= s then
        -- a new state: the owner's task bits for it start over (their bits live in the machine that set them)
        if s == S.STOP_IN_PLACE then o.horn, o.stopInPlace = false, false end
        o.state = s
    end
    local fleeing = Taxi.stateIn(s, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT)
    if not fleeing then
        SetPedConfigFlag(drv, 251, true)
        if shouldFlee(veh, drv) then
            TX.clearPlayer(true, true, true)
            TX.set('flee', i)
        end
        if s ~= S.WANDER then forceStop(veh, true) end
        -- CONTROL_TAXI_DIALOGUE (4535): a line another passenger asked for
        if t.dl and not o.dialoguePlayed then
            TX.say(i, t.dl)
            o.dialoguePlayed = true
            TX.set('dialoguePlayed', true)
        elseif not t.dl then
            o.dialoguePlayed = false
        end
    end

    if s == S.DRIVE_TO_PLAYER then
        local rp = t.r and GetPlayerPed(GetPlayerFromServerId(t.r)) or 0
        if not o.pickup and rp ~= 0 then
            local ok, at, heading = pickupSpot(o, GetEntityCoords(rp), veh)
            if ok then
                o.pickup, o.pickupHeading, o.pickupSearch = at, heading, -1
                TriggerServerEvent('pd_taxi:server:spot', i, 'pickup', { x = at.x, y = at.y, z = at.z })
                -- (their eTempDrivingMode is never set here: 0)
                TaskVehicleDriveToCoord(drv, veh, at.x, at.y, at.z, 12.0, 0, Taxi.MODEL, 0, 25.0, 20.0)
            end
        elseif o.pickup and not performing(drv, TASK.DRIVE_TO_COORD) then
            local at = o.pickup
            TaskVehicleDriveToCoord(drv, veh, at.x, at.y, at.z, 12.0, 0, Taxi.MODEL, Taxi.MODE_STANDARD, 25.0, 20.0)
        end
        o.pullOverDone = false
    elseif s == S.PULL_OVER then
        if not o.pullOverDone and o.pickup then
            local ok, at, heading = pullOverInfo(GetEntityCoords(veh), o.pickup, o.pickupHeading or 0.0)
            if ok then
                SetDriverAbility(drv, 0.5)
                TaskVehiclePark(drv, veh, at.x, at.y, at.z, heading + 0.0, o.useParallel and PARK_PARALLEL or PARK_PULL_OVER, 60.0, false)
                if TX.M then TX.M.refresh = true end
                o.pullOverDone = true
            end
        end
        o.stopInPlace, o.horn = false, false
    elseif s == S.STOP_IN_PLACE then
        if not o.horn then
            StartVehicleHorn(veh, 2500, joaat('NORMAL'), false)
            o.horn = true
        end
        if not o.stopInPlace then
            missionStop(drv, veh)
            o.stopInPlace = true
        elseif not IsVehicleStopped(veh) and (not performing(drv, TASK.VEHICLE_MISSION)
            or GetActiveVehicleMissionType(veh) ~= MISSION_STOP) then
            missionStop(drv, veh)
        end
    elseif s == S.CHOOSE_LOCATION then
        if t.c and o.dropOff then
            o.dropOff = nil
            TriggerServerEvent('pd_taxi:server:spot', i, 'dropOff', nil)
        end
        o.nodeSearch = -1
        if performing(drv, TASK.VEHICLE_MISSION) then TX.clearDriverTasks(drv) end
        leanIdle(drv, veh)
    elseif s == S.DRIVING_TO_DESTINATION then
        local dest = t.dest and vector3(t.dest.x, t.dest.y, t.dest.z)
        if dest and (o.destKey ~= t.dk) then
            -- a new destination (or a change mid-ride): a new drop-off search
            o.destKey, o.dropOff, o.nodeSearch = t.dk, nil, -1
            o.hitLocate = false
        end
        if dest and not o.dropOff then
            if o.nodeSearch == -1 then
                local c, h = TaxiAreas.specialTitleUpdate(dest, i - 1)
                if not c then c, h = TaxiAreas.special(dest, i - 1) end
                if c then
                    o.dropOff, o.dropHeading, o.useParallel = c, h, true
                    TX.clearDriverTasks(drv)
                    if TX.M then TX.M.refresh = true end
                else
                    o.nodeSearch = 0
                end
            else
                local ok, at, heading = pullInSpot(o, dest, veh)
                if ok then
                    o.dropOff, o.dropHeading, o.useParallel = at, heading, false
                    TX.clearDriverTasks(drv)
                    if TX.M then TX.M.refresh = true end
                end
            end
            if o.dropOff then
                o.nodeSearch = 0
                TriggerServerEvent('pd_taxi:server:spot', i, 'dropOff', { x = o.dropOff.x, y = o.dropOff.y, z = o.dropOff.z })
            end
        end
        if not leanExit(drv) and o.dropOff then
            -- IS_TAXI_AT_DESTINATION (3087)
            local p, d = GetEntityCoords(veh), o.dropOff
            if not o.hitLocate and math.abs(p.x - d.x) <= 45.0 and math.abs(p.y - d.y) <= 45.0 and math.abs(p.z - d.z) <= 20.0 then
                o.hitLocate = true
                TriggerServerEvent('pd_taxi:server:spot', i, 'hitLocate', true)
            end
            local arrived = o.hitLocate and status(drv, TASK.PERFORM_SEQUENCE) == FINISHED
            if not arrived and not performing(drv, TASK.PERFORM_SEQUENCE) then
                local speed, mode = Taxi.TAXI_SPEED_NORMAL, Taxi.MODE_STANDARD
                if t.u then speed, mode = Taxi.TAXI_SPEED_FAST, Taxi.MODE_HURRY end
                TX.clearDriverTasks(drv, true, true)
                SetDriverAbility(drv, 0.5)
                local seq = OpenSequenceTask()
                TaskVehicleDriveToCoordLongrange(0, veh, d.x, d.y, d.z, speed, mode, 45.0)
                TaskVehiclePark(0, veh, d.x, d.y, d.z, (o.dropHeading or 0.0) + 0.0, o.useParallel and PARK_PARALLEL or PARK_PULL_OVER, 60.0, true)
                CloseSequenceTask(seq)
                TaskPerformSequence(drv, seq)
                ClearSequenceTask(seq)
            end
        end
        o.arrived, o.stopByRequest = false, false
    elseif s == S.ARRIVED then
        if not o.arrived and not performing(drv, TASK.PERFORM_SEQUENCE) then
            missionStop(drv, veh)
            o.arrived = true
        elseif o.arrived and not IsVehicleStopped(veh) and GetActiveVehicleMissionType(veh) ~= MISSION_STOP then
            missionStop(drv, veh)
        end
    elseif s == S.STOP_BY_REQUEST then
        if TX.M then TX.M.refresh = true end
        local lean = playingLean(drv)
        if lean == 'leanover_enter' or lean == 'leanover_idle' then
            leanIdle(drv, veh)
        elseif not lean and not o.stopByRequest then
            if not performing(drv, TASK.VEHICLE_MISSION) or GetActiveVehicleMissionType(veh) ~= MISSION_STOP then
                TX.clearDriverTasks(drv, true, true)
                local p = GetEntityCoords(drv)
                TaskVehiclePark(drv, veh, p.x, p.y, p.z, GetEntityHeading(drv), PARK_PULL_OVER, 60.0, false)
            end
            o.stopByRequest = true
        end
    elseif s == S.WANDER then
        forceStop(veh, false)
        if not leanExit(drv) and not performing(drv, TASK.VEHICLE_MISSION) then
            local p = GetEntityCoords(veh)
            TaskVehicleMissionCoorsTarget(drv, veh, p.x, p.y, p.z, MISSION_FLEE, 12.0, Taxi.MODE_WANDER, 400.0, -1.0, false)
        end
        o.pickup, o.dropOff, o.destKey = nil, nil, nil
    elseif fleeing then
        for _, a in ipairs(LEAN) do
            if IsEntityPlayingAnim(drv, DICT, a, 3) then StopEntityAnim(drv, a, DICT, -2.0) end
        end
        SetPedConfigFlag(drv, 251, false)
        SetBlockingOfNonTemporaryEvents(drv, false)
        forceStop(veh, false)
        if not IsPedFleeing(drv) and not performing(drv, TASK.SMART_FLEE_PED) and not performing(drv, TASK.SMART_FLEE_POINT)
            and GetActiveVehicleMissionType(veh) ~= MISSION_FLEE then
            local onFoot = s == S.FLEE_ON_FOOT or GetPedInVehicleSeat(veh, -1) ~= drv
            local target = 0
            if t.f then
                local pl = GetPlayerFromServerId(t.f)
                if pl ~= -1 then target = GetPlayerPed(pl) end
            end
            local p = GetEntityCoords(veh)
            if onFoot then
                SetPedFleeAttributes(drv, 2, false)
                SetPedFleeAttributes(drv, 65536, true)
                if target ~= 0 then TaskSmartFleePed(drv, target, 500.0, -1, false, false)
                else TaskSmartFleeCoord(drv, p.x, p.y, p.z, 500.0, -1, false, false) end
            else
                SetPedFleeAttributes(drv, 65536, false)
                SetPedFleeAttributes(drv, 2, true)
                if target ~= 0 then
                    TaskVehicleMissionPedTarget(drv, veh, target, MISSION_FLEE, 25.0, Taxi.MODE_FLEE_CAR, 200.0, 15.0, false)
                else
                    TaskVehicleMissionCoorsTarget(drv, veh, p.x, p.y, p.z, MISSION_FLEE, 25.0, Taxi.MODE_FLEE_CAR, 200.0, 15.0, false)
                end
            end
            SetPedKeepTask(drv, true)
        end
    end
    reportFacts(i, o, veh, drv)
end
