-- A visit: the driver drives into the entry box, the server lets the car in, their intro plays (the car
-- placed on the lift, the camera moving from their first shot to their second), the C# menu opens
-- (client/bridge.lua), and on leaving their outro puts the car at the exit, facing out. The country
-- shops (Beeker's, Route 68) have no cutscene in their script: the car is worked on where it stopped.
-- A clean end on death, leaving the car, logout and resource stop.

local session -- { shop, veh, net, data, menu, busy }
local entering = false

local FADE_MS = 400

function Carmod.inSession() return session ~= nil end
function Carmod.session() return session end

local lastNotice
function Carmod.notify(text, kind)
    lastNotice = ('%s: %s'):format(kind or 'inform', tostring(text))
    lib.notify({ title = 'Los Santos Customs', description = text, type = kind or 'inform' })
end

local function fadeOut()
    DoScreenFadeOut(FADE_MS)
    local deadline = GetGameTimer() + 2000
    while not IsScreenFadedOut() and GetGameTimer() < deadline do Wait(0) end
end

local function holdCar(veh, held)
    FreezeEntityPosition(veh, held)
    -- The engine keeps running, as in theirs: neons (and lights) only show on a running car.
    SetVehicleEngineOn(veh, true, true, true)
    SetVehicleDoorsLocked(veh, held and 4 or 1)
    LocalPlayer.state:set('invBusy', held, false)
end

local function place(veh, at)
    SetEntityCoords(veh, at.x, at.y, at.z, false, false, false, false)
    SetEntityHeading(veh, at.w)
    SetVehicleOnGroundProperly(veh)
end

local DRIVINGMODE_PLOUGHTHROUGH = 262144

--- Their intro / outro drive: the player's ped drives the car along the game's waypoint recording for
--- this shop (TASK_VEHICLE_FOLLOW_WAYPOINT_RECORDING, their speed and arrival distance).
local function drive(veh, cut)
    if not cut.route then return false end
    RequestWaypointRecording(cut.route)
    local deadline = GetGameTimer() + 3000
    while not GetIsWaypointRecordingLoaded(cut.route) and GetGameTimer() < deadline do Wait(0) end
    if not GetIsWaypointRecordingLoaded(cut.route) then return false end
    TaskVehicleFollowWaypointRecording(cache.ped, veh, cut.route, DRIVINGMODE_PLOUGHTHROUGH, 0, 0, -1, 3.0, false, 2.1)
    local _, points = WaypointRecordingGetNumPoints(cut.route)
    local _, last = WaypointRecordingGetCoord(cut.route, math.max(0, (points or 1) - 1))
    return last
end

local TASK_FOLLOW_WAYPOINT_RECORDING = joaat('SCRIPT_TASK_VEHICLE_FOLLOW_WAYPOINT_RECORDING') -- a HASH_ENUM: the name's hash
local TASK_FINISHED = 7

local function routeFinished()
    return GetScriptTaskStatus(cache.ped, TASK_FOLLOW_WAYPOINT_RECORDING) == TASK_FINISHED
end

--- Their intro or outro: a camera that moves from one shot to another over their time.
--- `done` (optional) ends it early: their intro moves on once the car has finished its route and the
--- camera has stopped moving, or after its time at the latest.
local function cutscene(cut, done)
    local cam1 = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', cut.cam1.x, cut.cam1.y, cut.cam1.z, cut.rot1.x, cut.rot1.y, cut.rot1.z, cut.fov1 + 0.0, true, 2)
    local cam2 = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', cut.cam2.x, cut.cam2.y, cut.cam2.z, cut.rot2.x, cut.rot2.y, cut.rot2.z, cut.fov2 + 0.0, false, 2)
    SetCamActive(cam1, true)
    RenderScriptCams(true, false, 0, true, false)
    SetCamActiveWithInterp(cam2, cam1, cut.ms, 1, 1)
    DoScreenFadeIn(FADE_MS)
    local untilMs = GetGameTimer() + cut.ms
    while GetGameTimer() < untilMs and session do
        if done and done(cam2) then break end
        HideHudAndRadarThisFrame()
        Wait(0)
    end
    return function()
        DestroyCam(cam1, false)
        DestroyCam(cam2, false)
    end
end

--- Ends the visit. how = 'leave' (outro, drive out), 'abort' (death, logout, left the car), 'stop'.
local function finish(how)
    local s = session
    if not s then return end
    if s.menu then Carmod.menuClose(how) end
    TriggerServerEvent('pd_carmod:server:exit')
    if how == 'leave' then
        -- Theirs: goodbye after a purchase; otherwise, three times in four, the time-waster line.
        Carmod.mechanicSays(s.shop.id, (not s.bought and math.random(0, 100) > 25) and 'waste' or 'bye')
    end
    if how == 'leave' and DoesEntityExist(s.veh) and s.shop.outro then
        fadeOut()
        place(s.veh, s.shop.outro.car)
        holdCar(s.veh, false)
        -- The car drives out along their outro route while their outro camera watches.
        drive(s.veh, s.shop.outro)
        local cleanup = cutscene(s.shop.outro, nil)
        ClearPedTasks(cache.ped)
        session = nil
        cleanup()
    else
        session = nil
    end
    RenderScriptCams(false, false, 0, true, false)
    Carmod.doneWithText()
    if DoesEntityExist(s.veh) then holdCar(s.veh, false) end
    LocalPlayer.state:set('invBusy', false, false)
    if how ~= 'stop' then DoScreenFadeIn(FADE_MS) else DoScreenFadeIn(0) end
    s.leftAt = GetGameTimer()
    Carmod.lastVisit = s
end

function Carmod.enter(shop)
    if session or entering then return end
    local ped = cache.ped
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped then return end
    if not NetworkGetEntityIsNetworked(veh) then return Carmod.notify("We can't work on this car.", 'error') end
    local net = NetworkGetNetworkIdFromEntity(veh)
    entering = true
    local ok, data, why = lib.callback.await('pd_carmod:enter', false, shop.id, net)
    entering = false
    if not ok then
        Carmod.notify(data or 'The garage is closed.', 'error')
        return false, why
    end

    session = { shop = shop, veh = veh, net = net, data = data }
    local s = session
    Carmod.wantText()
    fadeOut()
    if session ~= s then return end
    -- The driver's client simulates the car: keep control while it is worked on.
    NetworkRequestControlOfEntity(veh)
    local deadline = GetGameTimer() + 2000
    while not NetworkHasControlOfEntity(veh) and GetGameTimer() < deadline do Wait(0) end
    SetVehicleModKit(veh, 0)
    Carmod.mechanicSays(shop.id, 'ask', veh) -- their CMOD_DLG_ASK, as the intro starts
    if shop.intro then
        -- Their intro: the car starts at their spot at 2 m/s and drives along their route into the
        -- shop; it ends once the route is done and the camera has stopped, or after its time.
        place(veh, shop.intro.car)
        local driving = drive(veh, shop.intro)
        if driving then
            SetVehicleForwardSpeed(veh, 2.0)
            PlaySoundFromEntity(-1, 'MOD_SHOPS_ENTER_ENGINE_BLIP', veh, nil, false, 0)
        else
            holdCar(veh, true)
        end
        local braked = not driving
        local cleanup = cutscene(shop.intro, function(cam)
            if not braked and routeFinished() then
                braked = true
                PlaySoundFromEntity(-1, 'MOD_SHOP_BRAKES_ONESHOT', veh, nil, false, 0)
            end
            return braked and not IsCamInterpolating(cam)
        end)
        ClearPedTasks(cache.ped)
        holdCar(veh, true)
        cleanup()
    else
        SetVehicleForwardSpeed(veh, 0.0)
        holdCar(veh, true)
        DoScreenFadeIn(FADE_MS)
    end
    if session ~= s then return end

    local opened, whyNot = Carmod.menuOpen(s)
    if session ~= s then
        if opened then Carmod.menuClose('abort') end
        return
    end
    if not opened then
        Carmod.notify(whyNot, 'error')
        s.busy = true
        return finish('leave')
    end
    s.menu = true
    return true
end

function Carmod.leave()
    if not session or session.busy then return end
    session.busy = true
    finish('leave')
end

-- While in the shop: the HUD out of the way, the car held, the visit ends if the player dies,
-- leaves the car, or the car goes.
CreateThread(function()
    while true do
        local s = session
        if not s then
            Wait(250)
        else
            local ped = PlayerPedId()
            if IsEntityDead(ped) or not DoesEntityExist(s.veh) or GetVehiclePedIsIn(ped, false) ~= s.veh then
                finish('abort')
            else
                HideHudAndRadarThisFrame()
                DisableControlAction(0, 75, true)  -- leave vehicle
                DisableControlAction(0, 199, true) -- pause menu (P)
                DisableControlAction(0, 200, true) -- pause menu (Esc): Esc/Backspace go back in the menu
                DisableControlAction(0, 71, true)  -- accelerate
                DisableControlAction(0, 72, true)  -- brake
                DisableControlAction(0, 86, true)  -- horn (the menu plays horns itself)
                DisableControlAction(0, 0, true)   -- next camera
                EnableControlAction(0, 249, true)  -- push to talk
                if not NetworkHasControlOfEntity(s.veh) then NetworkRequestControlOfEntity(s.veh) end
            end
            Wait(0)
        end
    end
end)

AddEventHandler('pd_core:client:localPlayerDied', function() finish('abort') end)
RegisterNetEvent('qbx_core:client:playerLoggedOut', function() finish('abort') end)
AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then finish('stop') end
end)

-- Dev/testing: enter without driving into the box (the server still checks the car is at the shop).
AddEventHandler('pd_carmod:client:devEnter', function(shopId)
    local shop = Carmod.shops[shopId]
    if shop then CreateThread(function() Carmod.enter(shop) end) end
end)
AddEventHandler('pd_carmod:client:devLeave', function() CreateThread(Carmod.leave) end)
exports('devShop', function(id) return Carmod.shops[id] end)
exports('devState', function()
    if not session then return { inSession = false, notice = lastNotice } end
    return { inSession = true, shop = session.shop.id, menu = session.menu == true, net = session.net,
        owned = session.data and session.data.owned, notice = lastNotice }
end)
