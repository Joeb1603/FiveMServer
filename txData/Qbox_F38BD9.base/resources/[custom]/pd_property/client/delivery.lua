-- The Mechanic's delivery: ours, on top of theirs (Joe, 2026-11-28: "would be cool if you see the mechanic get
-- out the vehicle and call a taxi"). In Online the delivered car just waits, parked out of sight 25-100 m away
-- (client/contacts.lua). Here their mechanic (S_M_Y_XMECH_02 in the look AM_IMP_EXP.sc gives him) is at the wheel.
-- He drives it from there to the roadside by the player and gets out. He calls a cab on his phone
-- (`cellphone@`, `prop_npc_phone_02` in his right hand), and a Downtown Cab Co. taxi (pd_taxi's TAXI and driver,
-- light on) picks him up and drives off.
--
-- Run by the player who asked for the car. The mechanic, the cab and its driver are networked, so everyone
-- sees them. The car stays locked while he drives it (no jacking him out of it).
-- If he is hurt, threatened or stuck, or the car is wrecked, he flees and everything is let go; so do the
-- player's death, a cab that never comes, and leaving the area.

local MECHANIC = joaat('S_M_Y_XMech_02')
local CAB, CABBIE = joaat('TAXI'), joaat('A_M_Y_StLat_01')
local PHONE = joaat('prop_npc_phone_02')
local PHONE_DICT = 'cellphone@'
local DRIVE_STYLE = 786603             -- normal traffic: stops at lights, steers round
local HAND_BONE = 28422                -- PH_R_Hand
local LOCKED, UNLOCKED = 2, 1
-- AM_IMP_EXP's CREATE_IMP_MECHANIC_PED: { component, drawable, texture }
local LOOK = { { 0, 1, 1 }, { 1, 0, 0 }, { 2, 0, 2 }, { 3, 0, 2 }, { 4, 1, 0 }, { 5, 0, 0 }, { 6, 0, 0 },
    { 7, 0, 0 }, { 8, 0, 0 }, { 9, 0, 0 }, { 10, 0, 0 }, { 11, 0, 0 } }

Delivery = {}

local run                              -- the delivery in progress: { veh, ped, cab, cabbie, phone, stage }

local function loadModel(model)
    RequestModel(model)
    local t = GetGameTimer()
    while not HasModelLoaded(model) do
        if GetGameTimer() - t > 5000 then return false end
        Wait(0)
    end
    return true
end

local function loadDict(dict)
    RequestAnimDict(dict)
    local t = GetGameTimer()
    while not HasAnimDictLoaded(dict) do
        if GetGameTimer() - t > 5000 then return false end
        Wait(0)
    end
    return true
end

local function control(ent, ms)
    local t = GetGameTimer()
    while DoesEntityExist(ent) and not NetworkHasControlOfEntity(ent) do
        if GetGameTimer() - t > (ms or 2000) then return false end
        NetworkRequestControlOfEntity(ent)
        Wait(0)
    end
    return DoesEntityExist(ent)
end

local function stage(r, name)
    r.stage, r.stageAt = name, GetGameTimer()
end

-- VNP_OFF_ROAD, TUNNEL_OR_INTERIOR, HIGHWAY, JUNCTION, TRAFFIC_LIGHT, GIVE_WAY, WATER: nowhere to stop and get out
local NOT_KERB = 1 | 16 | 64 | 128 | 256 | 512 | 1024

--- Where he stops: the roadside, on the side nearer `p`, of the nearest node to `p` that is a plain stretch of
--- road (GET_VEHICLE_NODE_PROPERTIES), then GET_POSITION_BY_SIDE_OF_ROAD both ways. The nearest node of all
--- when none is plain within 45 m.
local function kerbNear(p)
    local node
    for n = 1, 40 do
        local ok, at = GetNthClosestVehicleNode(p.x, p.y, p.z, n, 1, 3.0, 0)
        if not ok or #(at - p) > 45.0 then break end
        local got, _, flags = GetVehicleNodeProperties(at.x, at.y, at.z)
        if got and (flags & NOT_KERB) == 0 then node = at break end
    end
    if not node then
        local ok, at = GetClosestVehicleNode(p.x, p.y, p.z, 1, 3.0, 0)
        if not ok then return nil end
        node = at
    end
    local best
    for _, dir in ipairs({ 0, 1 }) do
        local found, side = GetPointOnRoadSide(node.x, node.y, node.z, dir)
        if found and (not best or #(side - p) < #(best - p)) then best = side end
    end
    return best or node
end

--- A road node 80-200 m from `p`, out of the player's sight and clear of cars: where the cab comes from.
local function cabSpot(p)
    for _, unseen in ipairs({ true, false }) do
        for n = 10, 150, 2 do
            local ok, node, heading = GetNthClosestVehicleNodeWithHeading(p.x, p.y, p.z, n, 1, 3.0, 0)
            local d = ok and #(node - p) or 0
            if ok and d >= 80.0 and d <= 200.0 and not IsAnyVehicleNearPoint(node.x, node.y, node.z, 4.0)
                and (not unseen or not IsSphereVisible(node.x, node.y, node.z, 3.0)) then
                return node, heading
            end
        end
    end
end

local function dropPhone(r)
    if r.phone and DoesEntityExist(r.phone) then DeleteEntity(r.phone) end
    r.phone = nil
end

--- Everything let go to the world (the game cleans it up once out of sight).
local function release(r)
    dropPhone(r)
    -- Another player's game may have the car: asked for, or it stayed locked for its owner.
    local veh = r.veh
    CreateThread(function()
        if control(veh, 5000) then SetVehicleDoorsLocked(veh, UNLOCKED) end
    end)
    for _, e in ipairs({ r.ped, r.cabbie }) do
        if e and DoesEntityExist(e) then SetPedKeepTask(e, true) SetPedAsNoLongerNeeded(e) end
    end
    if r.cab and DoesEntityExist(r.cab) then SetVehicleAsNoLongerNeeded(r.cab) end
    RemoveAnimDict(PHONE_DICT)
    for _, m in ipairs({ MECHANIC, CAB, CABBIE, PHONE }) do SetModelAsNoLongerNeeded(m) end
    if run == r then run = nil end
end

--- He was hurt or threatened, or the car is gone: he runs from the player.
local function flee(r)
    dropPhone(r)
    if DoesEntityExist(r.ped) and not IsPedDeadOrDying(r.ped, true) and control(r.ped, 500) then
        ClearPedTasks(r.ped)
        SetBlockingOfNonTemporaryEvents(r.ped, false)
        TaskSmartFleePed(r.ped, PlayerPedId(), 200.0, -1, false, false)
    end
    if r.cabbie and DoesEntityExist(r.cabbie) and control(r.cabbie, 500) then
        TaskVehicleDriveWander(r.cabbie, r.cab, 15.0, DRIVE_STYLE)
        SetTaxiLights(r.cab, false)
    end
    release(r)
end

--- Should he give up and run?
local function trouble(r)
    local me = PlayerPedId()
    if not DoesEntityExist(r.ped) or IsPedDeadOrDying(r.ped, true) then return true end
    if HasEntityBeenDamagedByAnyPed(r.ped) or GetEntityHealth(r.ped) < r.health - 20 then return true end
    local id = PlayerId()
    if IsPlayerFreeAimingAtEntity(id, r.ped) or IsPlayerTargettingEntity(id, r.ped) then return true end
    -- a gun pointed his way, not quite on him (pd_robbery's fallback): within 25 m and 20 degrees
    if IsPlayerFreeAiming(id) and #(GetEntityCoords(r.ped) - GetEntityCoords(me)) < 25.0
        and IsPedFacingPed(me, r.ped, 20.0) then return true end
    if r.stage == 'drive' and (not DoesEntityExist(r.veh) or not IsVehicleDriveable(r.veh, false)) then return true end
    if IsEntityDead(me) or #(GetEntityCoords(me) - GetEntityCoords(r.ped)) > 300.0 then return true end
    return false
end

local function makeMechanic(r)
    if not loadModel(MECHANIC) or not control(r.veh, 3000) then return false end
    local ped = CreatePedInsideVehicle(r.veh, 26, MECHANIC, -1, true, false)
    if ped == 0 then return false end
    r.ped = ped
    SetEntityAsMissionEntity(ped, true, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedKeepTask(ped, true)
    for _, c in ipairs(LOOK) do SetPedComponentVariation(ped, c[1], c[2], c[3], 0) end
    ClearAllPedProps(ped)
    SetVehicleDoorsLocked(r.veh, LOCKED)
    SetVehicleEngineOn(r.veh, true, true, false)
    ClearEntityLastDamageEntity(ped)
    r.health = GetEntityHealth(ped)
    return true
end

local function makeCab(r)
    local at = GetEntityCoords(r.ped)
    local spot, heading = cabSpot(at)
    if not spot or not loadModel(CAB) or not loadModel(CABBIE) then return false end
    local cab = CreateVehicle(CAB, spot.x, spot.y, spot.z, heading + 0.0, true, false)
    if cab == 0 then return false end
    r.cab = cab
    SetEntityAsMissionEntity(cab, true, true)
    SetVehicleOnGroundProperly(cab)
    SetVehicleEngineOn(cab, true, true, false)
    SetTaxiLights(cab, true)
    local drv = CreatePedInsideVehicle(cab, 26, CABBIE, -1, true, false)
    if drv == 0 then return false end
    r.cabbie = drv
    SetEntityAsMissionEntity(drv, true, true)
    SetBlockingOfNonTemporaryEvents(drv, true)
    SetPedKeepTask(drv, true)
    TaskVehicleDriveToCoord(drv, cab, at.x, at.y, at.z, 12.0, 0, CAB, DRIVE_STYLE, 8.0, 20.0)
    return true
end

--- The rear seat on his side of the cab (1 rear left, 2 rear right).
local function nearRearSeat(r)
    local p = GetEntityCoords(r.ped)
    local left = GetWorldPositionOfEntityBone(r.cab, GetEntityBoneIndexByName(r.cab, 'door_dside_r'))
    local right = GetWorldPositionOfEntityBone(r.cab, GetEntityBoneIndexByName(r.cab, 'door_pside_r'))
    return #(p - left) < #(p - right) and 1 or 2
end

local function step(r)
    local now = GetGameTimer()
    local since = now - r.stageAt
    local ped = r.ped
    if r.stage == 'drive' then
        if since < 400 then return end
        local target = r.kerb
        local close = #(GetEntityCoords(r.veh) - target) < 9.0
        if (close and GetEntitySpeed(r.veh) < 0.5) or since > 120000 then
            TaskLeaveVehicle(ped, r.veh, 0)
            stage(r, 'out')
        elseif since > 3000 and GetEntitySpeed(r.veh) < 0.2 and not close
            and not IsVehicleStoppedAtTrafficLights(r.veh) then
            r.still = (r.still or 0) + 1   -- stuck behind something for 30 s: he gets out where he is
            if r.still > 300 then TaskLeaveVehicle(ped, r.veh, 0) stage(r, 'out') end
        else
            r.still = 0
        end
    elseif r.stage == 'out' then
        if not IsPedInAnyVehicle(ped, false) then
            if control(r.veh, 1000) then SetVehicleDoorsLocked(r.veh, UNLOCKED) end
            local p = GetEntityCoords(ped)
            local ok, safe = GetSafeCoordForPed(p.x, p.y, p.z, true, 1 + 4 + 8)   -- pavement, not inside, not water
            r.kerbSide = (ok and #(safe - p) < 12.0) and safe or p
            TaskFollowNavMeshToCoord(ped, r.kerbSide.x, r.kerbSide.y, r.kerbSide.z, 1.0, 8000, 0.75, 0, 0.0)
            stage(r, 'kerb')
        elseif since > 8000 then
            flee(r)
        end
    elseif r.stage == 'kerb' then
        if #(GetEntityCoords(ped) - r.kerbSide) < 1.2 or since > 9000 then
            TaskTurnPedToFaceCoord(ped, r.kerb.x, r.kerb.y, r.kerb.z, 1000)
            stage(r, 'turn')
        end
    elseif r.stage == 'turn' then
        if since > 1000 and loadDict(PHONE_DICT) and loadModel(PHONE) then
            local p = GetEntityCoords(ped)
            r.phone = CreateObject(PHONE, p.x, p.y, p.z, true, false, false)
            AttachEntityToEntity(r.phone, ped, GetPedBoneIndex(ped, HAND_BONE), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
                true, true, false, false, 2, true)
            TaskPlayAnim(ped, PHONE_DICT, 'cellphone_call_in', 4.0, -4.0, -1, 50, 0.0, false, false, false)
            stage(r, 'call')
        end
    elseif r.stage == 'call' then
        if since > 1300 and not IsEntityPlayingAnim(ped, PHONE_DICT, 'cellphone_call_listen_base', 3) then
            TaskPlayAnim(ped, PHONE_DICT, 'cellphone_call_listen_base', 4.0, -4.0, -1, 49, 0.0, false, false, false)
        end
        if since > 7000 then
            TaskPlayAnim(ped, PHONE_DICT, 'cellphone_call_out', 4.0, -4.0, -1, 50, 0.0, false, false, false)
            stage(r, 'hangup')
        end
    elseif r.stage == 'hangup' then
        if since > 1200 then
            dropPhone(r)
            StopAnimTask(ped, PHONE_DICT, 'cellphone_call_out', 2.0)
            if not makeCab(r) then stage(r, 'walk') return end
            TaskStartScenarioInPlace(ped, 'WORLD_HUMAN_STAND_IMPATIENT', 0, true)
            stage(r, 'wait')
        end
    elseif r.stage == 'wait' then
        local cab = r.cab
        if not DoesEntityExist(cab) or not IsVehicleDriveable(cab, false) or since > 90000 then
            stage(r, 'walk')
            return
        end
        if #(GetEntityCoords(cab) - GetEntityCoords(ped)) < 16.0 and GetEntitySpeed(cab) < 0.5 and since > 2000 then
            ClearPedTasks(ped)
            TaskEnterVehicle(ped, cab, 20000, nearRearSeat(r), 1.0, 1, 0)
            stage(r, 'board')
        end
    elseif r.stage == 'board' then
        if IsPedInVehicle(ped, r.cab, false) then
            SetTaxiLights(r.cab, false)
            TaskVehicleDriveWander(r.cabbie, r.cab, 12.0, DRIVE_STYLE)
            stage(r, 'away')
        elseif since > 22000 then
            stage(r, 'walk')
        end
    elseif r.stage == 'away' then
        local d = #(GetEntityCoords(r.cab) - GetEntityCoords(PlayerPedId()))
        if d > 150.0 or since > 60000 then release(r) end
    elseif r.stage == 'walk' then          -- no cab: he walks off
        dropPhone(r)
        ClearPedTasks(ped)
        TaskWanderStandard(ped, 10.0, 10)
        if r.cabbie and DoesEntityExist(r.cabbie) then TaskVehicleDriveWander(r.cabbie, r.cab, 12.0, DRIVE_STYLE) end
        release(r)
    end
end

--- The car (its network id from pd_property:mechanicDeliver), just made at the drop spot.
function Delivery.start(net)
    if run then release(run) end
    CreateThread(function()
        local t = GetGameTimer()
        while not NetworkDoesNetworkIdExist(net) or NetToVeh(net) == 0 do
            if GetGameTimer() - t > 6000 then return end
            Wait(50)
        end
        local veh = NetToVeh(net)
        -- Dressed first (client/contacts.lua hides it until its damage is back on).
        while GetGameTimer() - t < 8000 and (GetGameTimer() - t < 1500 or not IsEntityVisible(veh)) do Wait(50) end
        local me = GetEntityCoords(PlayerPedId())
        local r = { veh = veh, kerb = kerbNear(me) }
        if not r.kerb or not makeMechanic(r) then
            if r.ped then release(r) end
            return
        end
        run = r
        TaskVehicleDriveToCoord(r.ped, veh, r.kerb.x, r.kerb.y, r.kerb.z, 10.0, 0, GetEntityModel(veh), DRIVE_STYLE, 4.0, 20.0)
        stage(r, 'drive')
        while run == r do
            if r.stage ~= 'away' and r.stage ~= 'walk' and trouble(r) then
                flee(r)
                break
            end
            step(r)
            Wait(100)
        end
    end)
end

AddEventHandler('pd_core:client:localPlayerDied', function()
    if run then flee(run) end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() or not run then return end
    local r = run
    dropPhone(r)
    for _, e in ipairs({ r.ped, r.cabbie, r.cab }) do
        if e and DoesEntityExist(e) then DeleteEntity(e) end
    end
    if DoesEntityExist(r.veh) then SetVehicleDoorsLocked(r.veh, UNLOCKED) end
end)

exports('devDelivery', function()
    local r = run
    if not r then return false end
    return { stage = r.stage, since = GetGameTimer() - r.stageAt, kerb = r.kerb, ped = r.ped, cab = r.cab,
        car = r.veh, carSpeed = DoesEntityExist(r.veh) and GetEntitySpeed(r.veh) or -1, still = r.still,
        atLights = DoesEntityExist(r.veh) and IsVehicleStoppedAtTrafficLights(r.veh) or false,
        task = DoesEntityExist(r.ped) and GetScriptTaskStatus(r.ped, 0x93A5526E) or -1,
        pedOwner = DoesEntityExist(r.ped) and NetworkHasControlOfEntity(r.ped) or false,
        carOwner = DoesEntityExist(r.veh) and NetworkHasControlOfEntity(r.veh) or false }
end)
