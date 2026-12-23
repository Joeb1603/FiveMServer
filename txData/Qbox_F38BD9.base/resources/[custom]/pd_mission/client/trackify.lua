-- The Vans setup's hunt (FM_Mission_Controller_Minigame.sch MANAGE_TRACKIFY_LOGIC, MAINTAIN_DRIVING_ARROWS;
-- _Vehicles.sch PROCESS_VEHICLE_PHOTO_LOGIC): the vans have no blips; the navigators find them on Trackify, on their
-- phone (pd_phone's client/trackify.lua), and show the driver the way with arrows from the front passenger seat; a van
-- is done with a photo of its number plate, taken with the phone's own camera.

local L = Mission.LOGIC
local TRACKIFY, NUMPLATES, ARROWS, ARROWS_DRIVER = 1 << 17, 1 << 16, 1 << 31, 1 << 18
local UP, LEFT, RIGHT, DOWN = 1, 2, 3, 4                         -- the arrow movie's own numbers
local PADS = { [234] = LEFT, [235] = RIGHT, [233] = DOWN, [232] = UP }
local SOUNDS = { [UP] = 'Nav_Arrow_Ahead', [LEFT] = 'Nav_Arrow_Left', [RIGHT] = 'Nav_Arrow_Right', [DOWN] = 'Nav_Arrow_Behind' }
local ARROW_MS, HELP_MS, DRIVER_HELP_MS = 2000, 4500, 7500
local INPUT_VEH_RADIO_WHEEL = 85
local PLATE_RANGE, PLATE_ANGLE, PLATE_HALF, PLATE_RADIUS = 30.0, 70.0, 0.08, 0.10
local PHONE_AWAY_MS = 400

local function phone() return GetResourceState('pd_phone') == 'started' and exports.pd_phone or nil end

local function bits()
    local s = M.state
    local team = s and s.phase == 'running' and not s.watch and M.mission and M.mission.teams[s.team + 1]
    if not team or not s.rule or s.rule < 0 or s.rule >= team.rules then return nil end
    local n = s.rule + 1
    return team.ruleBits[n], team.ruleBits2[n], team.ruleBits3[n], s
end

-- ---- the arrows -----------------------------------------------------------------------------------------------

local arrow, arrowTill, movie = nil, 0, nil

local function setArrow(dir)
    arrow, arrowTill = dir, GetGameTimer() + ARROW_MS
    PlaySoundFrontend(-1, SOUNDS[dir], 'DLC_HEISTS_GENERAL_FRONTEND_SOUNDS', true)
end

RegisterNetEvent('pd_mission:client:arrow', function(from, dir)
    local ped, player = PlayerPedId(), GetPlayerFromServerId(from)
    if player == -1 or not SOUNDS[dir] then return end
    local veh = GetVehiclePedIsIn(ped, false)                    -- (only from somebody in the car this player drives)
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped or GetVehiclePedIsIn(GetPlayerPed(player), false) ~= veh then return end
    setArrow(dir)
end)

local function drawArrow()
    movie = movie or RequestScaleformMovie('COUNTDOWN')
    if not arrow then return end
    if GetGameTimer() > arrowTill then arrow = nil return end
    if not HasScaleformMovieLoaded(movie) or IsPauseMenuActive() or IsHudComponentActive(16) then return end    -- (the radio wheel)
    BeginScaleformMovieMethod(movie, 'SET_DIRECTION')
    ScaleformMovieMethodAddParamInt(arrow)
    EndScaleformMovieMethod()
    DrawScaleformMovieFullscreen(movie, 255, 255, 255, 255, 0)
end

--- Their SHOULD_I_GIVE_DIRECTIONS: in the front passenger seat with Trackify up and somebody else in the car.
local function navigating(ped, open)
    local veh = GetVehiclePedIsIn(ped, false)
    return open and veh ~= 0 and GetPedInVehicleSeat(veh, 0) == ped and GetPedInVehicleSeat(veh, -1) ~= 0
end

-- ---- the plates -----------------------------------------------------------------------------------------------

local points = {}                   -- vehicle index -> its two tracked points
local shot                          -- the van whose plate was in the picture's frame in the last one drawn

local function dropPoints(i)
    for _, p in ipairs(points[i] or {}) do DestroyTrackedPoint(p) end
    points[i] = nil
end

--- Where its number plate is, for a player standing at `from`: the back's by its light, the front's by the model's size.
local function plateOf(veh, from)
    local kind = GetVehiclePlateType(veh)
    if kind == 3 then return nil end
    local low, high = GetModelDimensions(GetEntityModel(veh))
    local back, front = GetOffsetFromEntityInWorldCoords(veh, 0.0, low.y, 0.0), GetOffsetFromEntityInWorldCoords(veh, 0.0, high.y, 0.0)
    if kind == 1 or kind == 0 and #(from - front) <= #(from - back) then return front - vector3(0.0, 0.0, 0.15) end
    local bone = GetEntityBoneIndexByName(veh, 'platelight')
    if bone ~= -1 then return GetWorldPositionOfEntityBone(veh, bone) - vector3(0.0, 0.0, kind == 2 and 0.075 or 0.0) end
    return back - vector3(0.0, 0.0, 0.15)
end

--- Is that plate in the phone camera's picture, seen from in front of it and with nothing in the way?
local function plateInView(i, veh, me)
    local at = plateOf(veh, me)
    if not at then return false end
    local out, to = at - GetEntityCoords(veh), me - at
    local size = #out.xy * #to.xy
    local angle = size > 0.0 and math.deg(math.acos(math.max(-1.0, math.min(1.0, (out.x * to.x + out.y * to.y) / size)))) or 180.0
    if angle > PLATE_ANGLE then dropPoints(i) return false end
    points[i] = points[i] or { CreateTrackedPoint(), CreateTrackedPoint() }
    local h = math.rad(GetEntityHeading(veh))
    local side = vector3(math.cos(h), math.sin(h), 0.0) * PLATE_HALF
    for n, p in ipairs({ at - side, at + side }) do SetTrackedPointInfo(points[i][n], p.x, p.y, p.z, PLATE_RADIUS) end
    if not IsTrackedPointVisible(points[i][1]) or not IsTrackedPointVisible(points[i][2]) then return false end
    if not IsSphereVisible(at.x, at.y, at.z, 0.4) then return false end
    local on, x, y = GetScreenCoordFromWorldCoord(at.x, at.y, at.z)
    return on and x > 0.15 and x < 0.85 and y > 0.10 and y < 0.90
end

local function watchPlates(s, ped)
    shot = nil
    local p = phone()
    if not p or not p:cameraOn() then
        for i in pairs(points) do dropPoints(i) end
        return
    end
    local me = GetEntityCoords(ped)
    for _, ob in ipairs(s.objectives or {}) do
        if ob.kind == 'vehicles' and ob.logic == L.PHOTO and not ob.done then
            local veh = M.entity('vehicles', ob.i)
            if veh and #(GetEntityCoords(veh) - me) < PLATE_RANGE and plateInView(ob.i, veh, me) then shot = ob.i end
        end
    end
end

-- The phone's camera took a picture (pd_phone's client/camera.lua): with a plate in it, that van is done and the phone
-- goes away.
AddEventHandler('pd_phone:photo', function()
    local i = shot
    if not i then return end
    shot = nil
    TriggerServerEvent('pd_mission:server:work', i, 'photo', 'vehicles')
    SetTimeout(PHONE_AWAY_MS, function()
        local p = phone()
        if p then p:putAway() end
    end)
end)

-- ---- the loop -------------------------------------------------------------------------------------------------

--- Trackify's targets: the mission's vehicles made for it, those that are done or not of this rule taken off.
local function targets(s)
    local open, out = {}, {}
    for _, ob in ipairs(s.objectives or {}) do
        if ob.kind == 'vehicles' and not ob.done then open[ob.i] = true end
    end
    for n, d in ipairs(M.mission.vehicles) do
        if d.trackify then
            local _, at = M.placeOf('vehicles', n - 1, d)
            out[#out + 1] = open[n - 1] and { x = at.x, y = at.y, z = at.z } or false
        end
    end
    return out
end

local given = false                 -- Trackify is on the phone
local helpFrom, driverTold = nil, false

local function takeBack()
    local p = phone()
    if given and p then p:trackify(nil) end
    given, helpFrom = false, nil
    for i in pairs(points) do dropPoints(i) end
    shot = nil
end

local function help(label, ms)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, true, ms)
end

CreateThread(function()
    local sentAt = 0
    while true do
        local b, b2, b3, s = bits()
        local on = b and b & TRACKIFY ~= 0
        if not on and given then takeBack() end
        if not b then driverTold = false end
        local ped = PlayerPedId()
        if on then
            local p = phone()
            if p and GetGameTimer() - sentAt > 100 then
                sentAt = GetGameTimer()
                given = p:trackify(targets(s)) == true
            end
            if b & NUMPLATES ~= 0 then watchPlates(s, ped) end
        end
        if b and b2 & ARROWS ~= 0 then
            local open = phone() ~= nil and phone():trackifyOpen()
            helpFrom = helpFrom or GetGameTimer()
            if IsPedInAnyVehicle(ped, false) and GetGameTimer() - helpFrom < HELP_MS and not IsHelpMessageBeingDisplayed() then
                help(open and 'TRACKIFY_OPE' or 'TRACKIFY_PHO', HELP_MS)
            elseif not IsPedInAnyVehicle(ped, false) and GetGameTimer() - helpFrom < HELP_MS then
                helpFrom = GetGameTimer()                        -- (it waits for the car)
            end
            if navigating(ped, open) and not IsPauseMenuActive() then
                DisableControlAction(0, INPUT_VEH_RADIO_WHEEL, true)
                for control, dir in pairs(PADS) do
                    if IsControlJustPressed(2, control) or IsDisabledControlJustPressed(2, control) then
                        setArrow(dir)
                        TriggerServerEvent('pd_mission:server:arrow', dir)
                        break
                    end
                end
            end
            drawArrow()
        elseif b and b3 & ARROWS_DRIVER ~= 0 then
            if not driverTold then
                driverTold = true
                help('TRACKIFY_DRI', DRIVER_HELP_MS)
            end
            drawArrow()
        else
            helpFrom = nil
            if movie then
                SetScaleformMovieAsNoLongerNeeded(movie)
                movie, arrow = nil, nil
            end
        end
        Wait(b and (on or movie) and 0 or 250)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then takeBack() end
end)
exports('devTrackify', function() return { given = given, shot = shot, arrow = arrow } end)
