-- The garage, client side:
--   * garage cars (entity state bag pdGarageCar) are dressed in their saved properties by whichever client
--     controls them, and kept frozen until someone sits in them (their freeze-until-entered); re-applied
--     whenever control moves (CLAUDE.md's ownership rule);
--   * driving a garage car into the garage's exit (garage.autoExitLoc) drives it out (their
--     CAN_PLAYER_DRIVE_OUT_OF_GARAGE): the server makes the car outside with the player in it and the
--     building's scene 6 plays (their cut camera, the car driven 5 m/s to its drive-to point);
--   * driving into a garage entrance you own (IS_PLAYER_DRIVING_INTO_PROPERTY_GARAGE, called from
--     exterior.lua) stores the car: their fake drive-in (GET_MP_FAKE_GARAGE_DRIVE_DATA: a clone of the car
--     moved from their start to end point between their two cameras), then the player sits in it in the
--     garage.

local dressed = {}     -- entity -> key of what was applied

local function garageCars()
    local out = {}
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        local st = Entity(veh).state.pdGarageCar
        if st then out[#out + 1] = { veh = veh, st = st } end
    end
    return out
end

CreateThread(function()
    while true do
        local inside = LocalPlayer.state.pdProperty
        if inside then
            for _, c in ipairs(garageCars()) do
                local veh, st = c.veh, c.st
                if NetworkHasControlOfEntity(veh) then
                    local key = st.key .. ':' .. st.display
                    if dressed[veh] ~= key then
                        if st.props and next(st.props) then lib.setVehicleProperties(veh, st.props) end
                        SetVehicleOnGroundProperly(veh)
                        SetVehicleEngineOn(veh, false, true, false)
                        dressed[veh] = key
                    end
                    -- Frozen until someone sits in it.
                    local occupied = not IsVehicleSeatFree(veh, -1)
                    FreezeEntityPosition(veh, not occupied)
                end
            end
            Wait(250)
        else
            if next(dressed) then dressed = {} end
            Wait(1000)
        end
    end
end)

-- ---- driving out ----------------------------------------------------------------------------------

local function waitForEntity(net, ms)
    local t = GetGameTimer() + (ms or 5000)
    while GetGameTimer() < t do
        if NetworkDoesEntityExistWithNetworkId(net) then
            local e = NetToVeh(net)
            if e ~= 0 and DoesEntityExist(e) then return e end
        end
        Wait(0)
    end
end

--- Stand beside a car the server made (a spot `at` = {x, y, z, h}), wait for it, sit in `seat`.
local function boardCar(net, at, seat)
    if at then Prop.warp(vector3(at.x, at.y, at.z + 1.0), at.h) end
    local veh = net and waitForEntity(net, 8000)
    if not veh then return nil end
    local ped = PlayerPedId()
    local t = GetGameTimer() + 3000
    while not IsPedInVehicle(ped, veh, false) and GetGameTimer() < t do
        TaskWarpPedIntoVehicle(ped, veh, seat or -1)
        Wait(100)
    end
    return veh
end
Prop.boardCar = boardCar

--- After the server made the car outside: get in, dress it, play scene 6, give control back.
local function afterDriveOut(net, property, props, withScene, at, seat)
    local veh = boardCar(net, at, seat)
    if veh then
        -- The car was made by the server: until this client has control, the drive-to task below does nothing
        -- (feedback 2026-11-17: the bike sat in the doorway for the whole scene).
        local t = GetGameTimer() + 2500
        while not NetworkHasControlOfEntity(veh) and GetGameTimer() < t do
            NetworkRequestControlOfEntity(veh)
            Wait(0)
        end
        FreezeEntityPosition(veh, false)
        if NetworkHasControlOfEntity(veh) and props and next(props) then lib.setVehicleProperties(veh, props) end
        SetVehicleEngineOn(veh, true, true, false)
    end
    local s6 = withScene and Prop.scene(6, Prop.building(property))
    if veh and s6 and s6.ok and GetPedInVehicleSeat(veh, -1) == PlayerPedId() then
        local scene = s6.scene
        local cut = scene.mcuts and scene.mcuts['0']
        if cut then Prop.cut(cut) end
        Prop.fadeIn(1000)
        local driveTo = scene.mplacers and scene.mplacers['1']
        local start = GetEntityCoords(veh)
        if driveTo then
            local d = Prop.vec(driveTo.vpos)
            TaskVehicleDriveToCoord(PlayerPedId(), veh, d.x, d.y, d.z, 5.0, 0, GetEntityModel(veh), 16777216, 1.0, 100.0)
        end
        local t0 = GetGameTimer()
        local large = Prop.sizeType(property) == Prop.PROP_SIZE_TYPE_LARGE_APT
        while GetGameTimer() - t0 < 5000 and #(GetEntityCoords(veh) - start) < 5.0 do
            HideHudAndRadarThisFrame()
            Wait(0)
        end
        ClearPedTasks(PlayerPedId())
        RenderScriptCams(false, large, large and 6000 or 0, true, false)
        Prop.destroyCams()
    else
        Prop.fadeIn(500)
    end
    SetGameplayCamRelativeHeading(0.0)
    SetGameplayCamRelativePitch(0.0, 1.0)
    Scenes.cleanup()
end

local function driveOut(veh)
    local property = Prop.me.property
    Prop.me.stage = 'busy'
    Prop.control(false)
    Prop.fadeOut(500)
    local r = lib.callback.await('pd_property:driveOut', false, VehToNet(veh))
    if not r or not r.ok then
        Prop.fadeIn(500)
        Prop.control(true)
        Prop.me.stage = 'inside'
        Prop.me.exitCooldown = GetGameTimer() + 3000
        return
    end
    Prop.me.stage = 'busy'
    Prop.me.property, Prop.me.part = nil, nil
    afterDriveOut(r.net, property, r.props, r.scene, r.at, r.seat)
    Prop.me.stage = 'outside'
    Prop.me.buzzerCooldown = GetGameTimer() + 3000
    Prop.me.buzzerHeld = true
end

-- A passenger of a car someone else drove out.
RegisterNetEvent('pd_property:client:droveOut', function(net, property, props, _withScene, at, seat)
    Menu.close()
    Prop.me.stage = 'busy'
    Prop.me.property, Prop.me.part = nil, nil
    Prop.fadeOut(300)
    afterDriveOut(net, property, props, false, at, seat)
    Prop.me.stage = 'outside'
end)

-- Their interior loop: sitting in a garage car as its driver with the engine running (any bicycle),
-- accelerate or brake drives it out; both are disabled so the car never moves inside the garage.
local INPUT_VEH_ACCELERATE, INPUT_VEH_BRAKE = 71, 72

CreateThread(function()
    while true do
        local ped = PlayerPedId()
        if Prop.me.stage == 'inside' and Prop.me.part == 'garage' and IsPedInAnyVehicle(ped, false) then
            local veh = GetVehiclePedIsIn(ped, false)
            if GetPedInVehicleSeat(veh, -1) == ped and Entity(veh).state.pdGarageCar then
                DisableControlAction(0, INPUT_VEH_ACCELERATE, true)
                DisableControlAction(0, INPUT_VEH_BRAKE, true)
                local running = GetIsVehicleEngineRunning(veh) or GetVehicleClass(veh) == 13
                if running and (Prop.me.exitCooldown or 0) < GetGameTimer()
                    and (IsDisabledControlPressed(0, INPUT_VEH_ACCELERATE) or IsDisabledControlPressed(0, INPUT_VEH_BRAKE)) then
                    driveOut(veh)
                end
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

-- ---- driving in ------------------------------------------------------------------------------------

-- Their IS_VEHICLE_SUITABLE_FOR_PROPERTY, the model side (IS_MODEL_VALID_FOR_PERSONAL_VEHICLE refuses
-- emergency vehicles, aircraft, boats and trains).
local REFUSED_CLASSES = { [14] = true, [15] = true, [16] = true, [18] = true, [21] = true }

--- IS_PLAYER_DRIVING_INTO_PROPERTY_GARAGE: the middle of the car's front (or back, reversing) is in the
--- entrance's locate, the car faces the entry heading within 45 degrees and moves that way.
function Prop.drivingInto(veh, ent)
    local l = ent.locatedetails
    local a, b = Prop.vec(l.vpos1), Prop.vec(l.vpos2)
    local min, max = GetModelDimensions(GetEntityModel(veh))
    local midZ = (min.z + max.z) / 2
    local function inArea(offY)
        local pL = GetOffsetFromEntityInWorldCoords(veh, min.x, offY, midZ)
        local pR = GetOffsetFromEntityInWorldCoords(veh, max.x, offY, midZ)
        return IsPointInAngledArea(pL.x, pL.y, pL.z, a.x, a.y, a.z, b.x, b.y, b.z, (l.fwidth or 1) + 0.0, false, true)
            or IsPointInAngledArea(pR.x, pR.y, pR.z, a.x, a.y, a.z, b.x, b.y, b.z, (l.fwidth or 1) + 0.0, false, true)
    end
    local speed = GetEntitySpeedVector(veh, true)
    local heading = GetEntityHeading(veh)
    if inArea(max.y) then
        return Prop.headingOk(heading, l.fenterheading or 0, 45) and speed.y > 0, false
    elseif inArea(min.y) then
        return Prop.headingOk(heading, (l.fenterheading or 0) - 180, 45) and speed.y < 0, true
    end
    return false
end

local function fakeDriveIn(property, veh)
    local data = Prop.t('GET_MP_FAKE_GARAGE_DRIVE_DATA', Prop.building(property))
    if not data or Prop.isZero(data.vstartpoint) then
        Prop.fadeOut(500)
        return
    end
    local start, finish = Prop.vec(data.vstartpoint), Prop.vec(data.vendpoint)
    local r0, r1 = Prop.vec(data.vstartrotation), Prop.vec(data.vendrotation)
    local model = GetEntityModel(veh)
    -- The clone: a local copy of the car with copies of whoever is in it.
    local clone = CreateVehicle(model, start.x, start.y, start.z - 10.0, r0.z, false, false)
    lib.setVehicleProperties(clone, lib.getVehicleProperties(veh))
    SetEntityCollision(clone, false, false)
    FreezeEntityPosition(clone, true)
    SetVehicleLights(clone, 2)
    local peds = {}
    for seat = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        local ped = GetPedInVehicleSeat(veh, seat)
        if ped ~= 0 then
            local p = ClonePed(ped, false, false, true)
            SetPedIntoVehicle(p, clone, seat)
            peds[#peds + 1] = p
        end
    end
    SetEntityVisible(veh, false, false)
    SetEntityVisible(PlayerPedId(), false, false)
    Prop.control(false)
    local cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    SetCamCoord(cam, data.vcamcoord1.x, data.vcamcoord1.y, data.vcamcoord1.z)
    SetCamRot(cam, data.vcamrot1.x, data.vcamrot1.y, data.vcamrot1.z, 2)
    SetCamFov(cam, (data.fcamfov1 or 50) + 0.0)
    SetCamFarClip(cam, 1000.0)
    ShakeCam(cam, 'HAND_SHAKE', (data.fcamshake or 0) + 0.0)
    SetCamActive(cam, true)
    RenderScriptCams(true, false, 0, true, false)
    local cam2
    if not Prop.isZero(data.vcamcoord2) then
        cam2 = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
        SetCamCoord(cam2, data.vcamcoord2.x, data.vcamcoord2.y, data.vcamcoord2.z)
        SetCamRot(cam2, data.vcamrot2.x, data.vcamrot2.y, data.vcamrot2.z, 2)
        SetCamFov(cam2, (data.fcamfov2 or 50) + 0.0)
        SetCamFarClip(cam2, 1000.0)
        ShakeCam(cam2, 'HAND_SHAKE', (data.fcamshake or 0) + 0.0)
        SetCamActiveWithInterp(cam2, cam, (data.icamduration or 0) + 2000, data.camgraphtype or 1, data.camgraphtype or 1)
    end
    local t0 = GetGameTimer()
    local dur = (data.fduration or 1800) + 0.0
    local camEnd = (data.icamduration or 0) + 2600
    while true do
        local t = GetGameTimer() - t0
        local k = math.min(t / dur, 1.0)
        local p = start + (finish - start) * k
        SetEntityCoordsNoOffset(clone, p.x, p.y, p.z, false, false, false)
        SetEntityRotation(clone, r0.x + (r1.x - r0.x) * k, r0.y + (r1.y - r0.y) * k, r0.z + (r1.z - r0.z) * k, 2, true)
        HideHudAndRadarThisFrame()
        if t > dur and t > camEnd then break end
        Wait(0)
    end
    Prop.fadeOut(500)
    for _, p in ipairs(peds) do DeleteEntity(p) end
    DeleteEntity(clone)
    if DoesCamExist(cam) then DestroyCam(cam, false) end
    if cam2 and DoesCamExist(cam2) then DestroyCam(cam2, false) end
    RenderScriptCams(false, false, 0, true, false)
end

-- Ours (Joe, 2026-11-17): after driving into the garage the player gets out of the car (theirs leaves you
-- sitting in it). Getting back in and accelerating still drives it out.
local function getOut()
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 and Prop.me.part == 'garage' then
        Prop.me.exitCooldown = GetGameTimer() + 3000
        TaskLeaveVehicle(ped, veh, 0)
    end
end

function Prop.driveIn(property, entrance, veh)
    if Prop.me.stage ~= 'outside' then return end
    if REFUSED_CLASSES[GetVehicleClass(veh)] then
        Prop.help('MP_PROP_IVD_VEH')
        Prop.me.buzzerCooldown = GetGameTimer() + 4000
        Prop.me.buzzerHeld = true
        return
    end
    Prop.me.stage = 'busy'
    local props = lib.getVehicleProperties(veh)
    local r = lib.callback.await('pd_property:driveIn', false, property, entrance, VehToNet(veh), props,
        GetVehicleClass(veh), Prop.version)
    if not r or not r.ok then
        local label = r and (r.label or (r.reason == 'WANTED' and 'CUST_GAR_WH') or (r.reason == 'FULL' and 'MP_PROP_GAR_FULL'))
        if label and DoesTextLabelExist(label) then Prop.help(label) end
        Prop.me.stage = 'outside'
        Prop.me.buzzerCooldown = GetGameTimer() + 4000
        Prop.me.buzzerHeld = true
        return
    end
    SetEntityInvincible(veh, true)
    fakeDriveIn(property, veh)
    local a = lib.callback.await('pd_property:arriveByCar', false)
    if not a or not a.ok then
        SetEntityVisible(veh, true, false)
        SetEntityVisible(PlayerPedId(), true, false)
        Scenes.cleanup()
        Prop.fadeIn(500)
        Prop.me.stage = 'outside'
        return
    end
    SetEntityVisible(PlayerPedId(), true, false)
    boardCar(a.net, a.at, a.seat)
    Scenes.cleanup()
    Prop.me.stage = 'inside'
    Prop.me.property, Prop.me.part = property, 'garage'
    Prop.me.exitCooldown = GetGameTimer() + 4000
    SetGameplayCamRelativeHeading(0.0)
    Wait(500)
    Prop.fadeIn(500)
    getOut()
end

-- A passenger of a car someone else drove in.
RegisterNetEvent('pd_property:client:droveIn', function(property, net, at, seat)
    Menu.close()
    Prop.me.stage = 'busy'
    Prop.fadeOut(300)
    SetEntityVisible(PlayerPedId(), true, false)
    boardCar(net, at, seat)
    Scenes.cleanup()
    Prop.me.stage = 'inside'
    Prop.me.property, Prop.me.part = property, 'garage'
    Prop.me.exitCooldown = GetGameTimer() + 4000
    Prop.fadeIn(500)
    getOut()
end)
