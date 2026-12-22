-- A visit: the driver drives into the entry box, the server lets the car in, their intro plays (the car
-- placed on the lift, the camera moving from their first shot to their second), the C# menu opens
-- (client/bridge.lua), and on leaving their outro puts the car at the exit, facing out. The country
-- shops (Beeker's, Route 68) have no cutscene in their script: the car is worked on where it stopped.
-- A clean end on death, leaving the car, logout and resource stop.
--
-- Every shop puts up their lamp rig for the visit (GET_CARMOD_SHOP_LAMP_MODEL / _ORIENTATION). Benny's
-- also has their look and sound: the timecycle INT_smshop_inMOD, their lowrider audio scenes, the radio on
-- their station (HIDDEN_RADIO_09_HIPHOP_OLD) and other cars hidden while browsing; and, the first time a
-- character comes, Benny's talk on the drive in and their three-shot cutscene.

local session -- { shop, veh, net, data, menu, busy }
local entering = false

local FADE_MS = 400

function Carmod.inSession() return session ~= nil end
function Carmod.session() return session end

--- The name players see for a shop.
function Carmod.shopTitle(shop)
    if shop and shop.kind == 'bennys' then return "Benny's Original Motor Works" end
    if shop and shop.banner == 'shopui_title_carmod2' then return "Beeker's Garage" end
    return 'Los Santos Customs'
end

local lastNotice
function Carmod.notify(text, kind, _shop)
    lastNotice = ('%s: %s'):format(kind or 'inform', tostring(text))
    PDNotice(session ~= nil, text)
end

-- ---- the shop's look and sound for a visit -----------------------------------------------------------

local BENNYS_RADIO = 'HIDDEN_RADIO_09_HIPHOP_OLD'

--- on = true when the visit starts, false when it ends. Their lamp rig (Benny's hides the map's own copy
--- of it first: CREATE_MODEL_HIDE), and at Benny's their timecycle, audio and radio.
local function ambience(s, on)
    local lamp = s.shop.lamp
    if on then
        s.ambience = true
        if lamp and HasModelLoaded(lamp.model) then         -- (loaded by enter; slow to come, the shop goes without)
            if lamp.hideMap then CreateModelHide(lamp.pos.x, lamp.pos.y, lamp.pos.z, 0.1, lamp.model, true) end
            s.lamp = CreateObjectNoOffset(lamp.model, lamp.pos.x, lamp.pos.y, lamp.pos.z, false, false, false)
            SetEntityCollision(s.lamp, false, false)
            FreezeEntityPosition(s.lamp, true)
            SetEntityHeading(s.lamp, lamp.heading)
            SetModelAsNoLongerNeeded(lamp.model)
        end
        if s.shop.kind == 'bennys' then
            PushTimecycleModifier()
            SetTimecycleModifier('INT_smshop_inMOD')
            StartAudioScene('Car_Mod_Lowrider_Entry_Transition_Scene')
            StartAudioScene('Car_Mod_Lowrider_Reduce_Radio_Enter_Scene')
            s.radio = GetPlayerRadioStationName()
            SetVehRadioStation(s.veh, BENNYS_RADIO)
        end
    elseif s.ambience then
        s.ambience = nil
        if s.lamp and DoesEntityExist(s.lamp) then DeleteEntity(s.lamp) end
        s.lamp = nil
        if lamp and lamp.hideMap then RemoveModelHide(lamp.pos.x, lamp.pos.y, lamp.pos.z, 0.1, lamp.model, false) end
        if s.shop.kind == 'bennys' then
            PopTimecycleModifier()
            ClearTimecycleModifier()
            StopAudioScene('Car_Mod_Lowrider_Entry_Transition_Scene')
            StopAudioScene('Car_Mod_Lowrider_Reduce_Radio_Enter_Scene')
            StartAudioScene('Car_Mod_Lowrider_Reduce_Radio_Exit_Scene')
            SetTimeout(4000, function() StopAudioScene('Car_Mod_Lowrider_Reduce_Radio_Exit_Scene') end)
            if s.radio and DoesEntityExist(s.veh) then SetVehRadioStation(s.veh, s.radio) end
        end
    end
end

-- Benny's first-visit talk on the drive in: their LOWBE_SCENE, or for the Sultan, Banshee and the Import /
-- Export cars BESCEAU's BSESCE_SCEN2; nothing on a bike (carmod_shop_core 75177-75207).
local SCEN2 = {}
for _, name in ipairs({ 'sultan', 'banshee', 'comet2', 'diablous', 'fcr', 'elegy2', 'nero', 'italigtb', 'specter',
    'sultanrs', 'banshee2', 'comet3', 'diablous2', 'fcr2', 'elegy', 'nero2', 'italigtb2', 'specter2' }) do
    SCEN2[joaat(name)] = true
end

--- Their first-visit cutscene (PROCESS_CUTSCENE_BENNYS_GARAGE): a move from where the intro ended, then two
--- slow spline shots, each between two cameras, with a little hand-held shake.
local function bennysCutscene(s)
    local shots = s.shop.shots
    if not shots then return end
    for n = 1, #shots do
        if session ~= s then break end
        local shot = shots[n]
        local a = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', shot.from.pos.x, shot.from.pos.y, shot.from.pos.z,
            shot.from.rot.x, shot.from.rot.y, shot.from.rot.z, shot.from.fov, true, 2)
        local b2 = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', shot.to.pos.x, shot.to.pos.y, shot.to.pos.z,
            shot.to.rot.x, shot.to.rot.y, shot.to.rot.z, shot.to.fov, false, 2)
        RenderScriptCams(true, false, 0, true, false)
        SetCamActiveWithInterp(b2, a, shot.ms, 1, 1)
        if shot.shake > 0 then ShakeCam(a, 'HAND_SHAKE', shot.shake) ShakeCam(b2, 'HAND_SHAKE', shot.shake) end
        local untilMs = GetGameTimer() + shot.ms
        while GetGameTimer() < untilMs and session == s do
            HideHudAndRadarThisFrame()
            SetWidescreenBorders(true, 0)
            Wait(0)
        end
        DestroyCam(a, false)
        DestroyCam(b2, false)
    end
    SetWidescreenBorders(false, 0)
    TriggerServerEvent('pd_carmod:server:seenBennys')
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
    LocalPlayer.state:set('invBusy', held, true)   -- replicated: the other shops' servers refuse a customer who is busy
end

local function place(veh, at)
    SetEntityCoords(veh, at.x, at.y, at.z, false, false, false, false)
    -- The whole rotation, not only the heading: a car that came in on its roof stayed on its roof.
    SetEntityRotation(veh, 0.0, 0.0, at.w + 0.0, 2, true)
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
local function cutscene(s, cut, done)
    local cam1 = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', cut.cam1.x, cut.cam1.y, cut.cam1.z, cut.rot1.x, cut.rot1.y, cut.rot1.z, cut.fov1 + 0.0, true, 2)
    local cam2 = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', cut.cam2.x, cut.cam2.y, cut.cam2.z, cut.rot2.x, cut.rot2.y, cut.rot2.z, cut.fov2 + 0.0, false, 2)
    SetCamActive(cam1, true)
    RenderScriptCams(true, false, 0, true, false)
    SetCamActiveWithInterp(cam2, cam1, cut.ms, 1, 1)
    DoScreenFadeIn(FADE_MS)
    local untilMs = GetGameTimer() + cut.ms
    while GetGameTimer() < untilMs and session == s do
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
    local withOutro = how == 'leave' and DoesEntityExist(s.veh) and s.shop.outro
    -- The server opens the door on exit: with an outro, only once the car is in place under the fade, so the
    -- door rolls up on camera (feedback 2026-11-17: it was already open when the outro began).
    if not withOutro then TriggerServerEvent('pd_carmod:server:exit') end
    ambience(s, false)
    if how == 'leave' then
        -- Theirs: goodbye after a purchase; otherwise, three times in four, the time-waster line.
        Carmod.mechanicSays(s.shop.id, (not s.bought and math.random(0, 100) > 25) and 'waste' or 'bye')
    end
    if withOutro then
        fadeOut()
        place(s.veh, s.shop.outro.car)
        holdCar(s.veh, false)
        -- The door opens once the outro's fade-in is done, so it rolls up on camera (recorded 2026-11-18: opened
        -- with the car placed, it was up before the picture came back). The car reaches it about 4 s in.
        local shopId = s.shop.id
        CreateThread(function()
            Wait(FADE_MS + 300)
            TriggerServerEvent('pd_carmod:server:exit')
            Carmod.doorNow(shopId, 'open')         -- this client at once, not 250 ms + a round trip later
        end)
        -- The car drives out along their outro route while their outro camera watches.
        drive(s.veh, s.shop.outro)
        local cleanup = cutscene(s, s.shop.outro, nil)
        ClearPedTasks(cache.ped)
        session = nil
        cleanup()
        -- Theirs, back to the gameplay camera: straight behind the car (SET_GAMEPLAY_CAM_RELATIVE_HEADING /
        -- PITCH 0). Ours kept the angle from before the visit: at La Mesa it ended side-on, behind the
        -- building's corner (recorded 2026-11-29).
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
    else
        session = nil
    end
    if s.sold or (s.selling and not DoesEntityExist(s.veh)) then
        -- Sold (Online's Sell page): the car is gone and the player was left standing where it was, inside the
        -- shop (feedback 2026-11-17). Out to the street, 6 m out from the middle of the entry box, facing away.
        local e = s.shop.entry
        local mid = (e.a + e.b) / 2
        local h = math.rad(s.shop.facing.heading or 0.0)
        local out = mid - vector3(-math.sin(h), math.cos(h), 0.0) * 6.0
        local ped = cache.ped
        if IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
        SetEntityCoords(ped, out.x, out.y, out.z + 1.0, false, false, false, false)
        local t = GetGameTimer() + 3000
        RequestCollisionAtCoord(out.x, out.y, out.z)
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < t do Wait(0) end
        local ok, gz = GetGroundZFor_3dCoord(out.x, out.y, out.z + 3.0, false)
        if ok then SetEntityCoords(ped, out.x, out.y, gz, false, false, false, false) end
        SetEntityHeading(ped, (s.shop.facing.heading or 0.0) + 180.0)
        SetGameplayCamRelativeHeading(0.0)
    end
    RenderScriptCams(false, false, 0, true, false)
    Carmod.doneWithText()
    if DoesEntityExist(s.veh) then holdCar(s.veh, false) end
    LocalPlayer.state:set('invBusy', false, true)   -- replicated: the other shops' servers refuse a customer who is busy
    if how ~= 'stop' then DoScreenFadeIn(FADE_MS) else DoScreenFadeIn(0) end
end

-- What their halt switches off: accelerate, brake, handbrake, duck, steer, lean, exit, cinematic camera,
-- attack, aim, headlight, horn, radio.
local HALT_CONTROLS = { 71, 72, 76, 73, 59, 60, 75, 80, 69, 70, 68, 74, 86, 81, 82 }

-- Their help for each refusal (carmod_shop_core 22387-22471): the server's reason -> their text label.
Carmod.REFUSAL_LABELS = {
    VEH_MODEL_FAIL_COP_VEHICLE = 'CMOD_FTRIG_COP',         -- Cop vehicles cannot be modified.
    cops = 'SHOP_COPS',                                    -- Lose the cops.
    VEH_MODEL_FAIL_PERSONAL = 'CMOD_FTRIG2',               -- ...belongs to another player.
    VEH_MODEL_FAIL_SUPERMOD_ONLY = 'CMOD_FTRIG_S',         -- Benny's will only modify specific vehicles.
    VEH_MODEL_FAIL_MOC_ONLY = 'CMOD_FTRIG_G2',             -- You need a Mobile Operations Center...
    VEH_MODEL_FAIL_IS_MOC = 'CMOD_FTRIG_G3',
    VEH_MODEL_FAIL_DEFUCT_BASE_ONLY = 'CMOD_FTRIG_GD',
    VEH_MODEL_FAIL_BUSINESS_HUB_ONLY = 'BUS_NO_WORKT',
    VEH_MODEL_FAIL_HACKER_TRUCK_ONLY = 'HACK_NO_WORK',
    VEH_MODEL_FAIL_ARENA_TRUCK_ONLY = 'CMOD_FTRIGAREN',
    VEH_MODEL_FAIL_JUGGALO_WAREHOUSE_ONLY = 'CMOD_FTRIGJUGG',
    VEH_MODEL_FAIL_INVALID_VEHICLE = 'CMOD_FTRIG',         -- This vehicle cannot be modified.
    VEH_MODEL_FAIL_DUMMY = 'CMOD_FTRIG',
}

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
        -- Their refusal is a help message for as long as the car stays in the entry (client/shops.lua).
        Carmod.refusal = { shop = shop.id, why = why, text = data or 'The garage is closed.', label = Carmod.REFUSAL_LABELS[why or ''] }
        return false, why
    end

    session = { shop = shop, veh = veh, net = net, data = data }
    local s = session
    Carmod.wantText()
    -- Their stop (BRING_VEHICLE_TO_HALT_AND_DISABLE_VEH_CONTROLS): the car is brought to a halt within 3 m
    -- with the driving controls off, until it is still (Benny's: under 1.2 m/s) or 4.5 s have passed.
    local threshold, stopBy, haltAt = shop.kind == 'bennys' and 1.2 or 0.1, GetGameTimer() + 4500, 0
    while GetEntitySpeed(veh) > threshold and GetGameTimer() < stopBy do
        for _, control in ipairs(HALT_CONTROLS) do DisableControlAction(0, control, true) end
        if GetGameTimer() - haltAt > 500 then
            BringVehicleToHalt(veh, 3.0, 1, false)
            haltAt = GetGameTimer()
        end
        Wait(0)
    end
    -- The visit can end during any of these waits (the driver got out, was killed, lost the car). finish has put the
    -- player back by then: nothing may be held, put up or faded out after it.
    if session ~= s then return end
    fadeOut()
    if session ~= s then DoScreenFadeIn(FADE_MS) return end
    -- The driver's client simulates the car: keep control while it is worked on.
    NetworkRequestControlOfEntity(veh)
    local deadline = GetGameTimer() + 2000
    while not NetworkHasControlOfEntity(veh) and GetGameTimer() < deadline do Wait(0) end
    if shop.lamp then pcall(lib.requestModel, shop.lamp.model, 3000) end
    if session ~= s then DoScreenFadeIn(FADE_MS) return end
    SetVehicleModKit(veh, 0)
    ambience(s, true)
    if shop.kind == 'bennys' and data.firstVisit then
        -- Benny talks the newcomer through the shop on the drive in (their first-visit scene).
        if not (IsThisModelABike(GetEntityModel(veh))) then
            Carmod.mechanicSays(shop.id, SCEN2[GetEntityModel(veh)] and 'scene:BESCEAU:BSESCE_SCEN2' or 'scene:LOWBEAU:LOWBE_SCENE', veh)
        end
    else
        Carmod.mechanicSays(shop.id, 'ask', veh) -- their CMOD_DLG_ASK, as the intro starts
    end
    if shop.intro then
        -- Their intro: the car starts at their spot at 2 m/s and drives along their route into the
        -- shop; it ends once the route is done and the camera has stopped, or after its time.
        place(veh, shop.intro.car)
        local driving = drive(veh, shop.intro)
        if session ~= s then
            ClearPedTasks(cache.ped)
            DoScreenFadeIn(FADE_MS)
            return
        end
        if driving then
            SetVehicleForwardSpeed(veh, 2.0)
            PlaySoundFromEntity(-1, 'MOD_SHOPS_ENTER_ENGINE_BLIP', veh, nil, false, 0)
        else
            holdCar(veh, true)
        end
        local braked = not driving
        local cleanup = cutscene(s, shop.intro, function(cam)
            if not braked and routeFinished() then
                braked = true
                PlaySoundFromEntity(-1, 'MOD_SHOP_BRAKES_ONESHOT', veh, nil, false, 0)
            end
            return braked and not IsCamInterpolating(cam)
        end)
        ClearPedTasks(cache.ped)
        if session ~= s then
            RenderScriptCams(false, false, 0, true, false)
            cleanup()
            return
        end
        holdCar(veh, true)
        if shop.kind == 'bennys' and data.firstVisit then bennysCutscene(s) end
        cleanup()
    else
        SetVehicleForwardSpeed(veh, 0.0)
        holdCar(veh, true)
        DoScreenFadeIn(FADE_MS)
    end
    if session ~= s then return end
    StopAudioScene('Car_Mod_Lowrider_Entry_Transition_Scene')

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
    CreateThread(function() Carmod.sendServices(s) end)   -- LSC's Online pages (client/services.lua)
    Carmod.sendRepair(s)                                  -- their Repair row (client/repair.lua)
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
            if IsEntityDead(ped) or not s.swapping and (not DoesEntityExist(s.veh) or GetVehiclePedIsIn(ped, false) ~= s.veh) then
                finish('abort')
            else
                HideHudAndRadarThisFrame()
                if s.shop.kind == 'bennys' and s.menu then
                    -- Theirs hides the other cars near the one being worked on while browsing.
                    for _, other in ipairs(GetGamePool('CVehicle')) do
                        if other ~= s.veh and #(GetEntityCoords(other) - GetEntityCoords(s.veh)) < 12.0 then
                            SetEntityLocallyInvisible(other)
                        end
                    end
                end
                DisableControlAction(0, 75, true)  -- leave vehicle
                DisableControlAction(0, 199, true) -- pause menu (P)
                DisableControlAction(0, 200, true) -- pause menu (Esc): Esc/Backspace go back in the menu
                DisableControlAction(0, 71, true)  -- accelerate
                DisableControlAction(0, 72, true)  -- brake
                -- Steering too (feedback 2026-11-17: the front wheels turned while browsing)
                DisableControlAction(0, 59, true)  -- INPUT_VEH_MOVE_LR
                DisableControlAction(0, 63, true)  -- INPUT_VEH_MOVE_LEFT_ONLY
                DisableControlAction(0, 64, true)  -- INPUT_VEH_MOVE_RIGHT_ONLY
                DisableControlAction(0, 76, true)  -- INPUT_VEH_HANDBRAKE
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
    return { inSession = true, shop = session.shop.id, kind = session.shop.kind, menu = session.menu == true, net = session.net,
        model = session.data and session.data.model, owned = session.data and session.data.owned, notice = lastNotice }
end)

--- After Benny's upgrade: the visit carries on with the new car (client/bridge.lua).
function Carmod.swapCar(newVeh, newNet, model, root)
    local s = session
    if not s then return end
    if DoesEntityExist(s.veh) then
        FreezeEntityPosition(s.veh, false)
        SetEntityVisible(s.veh, false, false)
    end
    s.veh, s.net = newVeh, newNet
    s.data.model, s.data.root, s.data.owned = model, root, true
    s.swapping = nil
    holdCar(newVeh, true)
    if s.shop.kind == 'bennys' then SetVehRadioStation(newVeh, BENNYS_RADIO) end
end
