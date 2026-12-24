-- The focus camera on a run (their HINT_CAM_AND_QUICK_GPS_PROCESSING and chase_hint_cam.sch): in a vehicle, the
-- cinematic camera's button turns the view to what the rule wants next, the same thing Quick GPS leads to
-- (client/blips.lua). Held: for as long as it is held. Tapped: until the next tap.

local CIN_CAM = 80                       -- INPUT_VEH_CIN_CAM
local TURN_MS, TAP_MS = 1000, 500
local NEAR, FAR, FAR_AIR = 30.0, 400.0, 800.0
local NO_FOV = joaat('NO_FOV_HINT_HELPER')
local WHILE_NOT_IN_FOV, LOOK_HIGH = 2048, 3
local SHUFFLING, EXITING = 165, 2        -- the game's tasks: changing seat, getting out
local CINEMATIC = 3                      -- (and 4, first person)

local mode, since, startedAt             -- nil, 'check', 'held' or 'tapped'; when its key went down (or up); the turn's start
local ours = false                       -- the hint running is this file's
local lastKey, lastStage                 -- what it was on, and the rule (and its half) then

--- The view: none in the cinematic or first-person one, nor looking behind.
local function viewAllows(ped, veh)
    local context = IsPedInAnyBoat(ped) and 3 or IsPedInAnyHeli(ped) and 6 or IsPedInAnyPlane(ped) and 4 or IsPedInAnySub(ped) and 5
        or IsPedOnAnyBike(ped) and 2 or 1
    return veh ~= 0 and GetCamViewModeForContext(context) < CINEMATIC and not IsGameplayCamLookingBehind()
end

local function stop(now)
    TaskClearLookAt(PlayerPedId())
    if ours and IsGameplayHintActive() then
        StopGameplayHint(now == true)
        AnimpostfxStop('FocusIn')
        StopAudioScene('HINT_CAM_SCENE')
        AnimpostfxPlay('FocusOut', 0, false)
        PlaySoundFrontend(-1, 'FocusOut', 'HintCamSounds', true)
    end
    SetCinematicButtonActive(true)
    ours, startedAt = false, nil
end

--- Nothing to turn to any more, or something in the way.
local function kill(now)
    if ours then stop(now) end
    if mode then SetCinematicButtonActive(true) end
    mode, since = nil, nil
end

--- A scene takes the screen: all of it off at once, without the sound and the picture of letting go.
local function drop()
    if ours then
        StopGameplayHint(true)
        AnimpostfxStop('FocusIn')
        StopAudioScene('HINT_CAM_SCENE')
        TaskClearLookAt(PlayerPedId())
    end
    if ours or mode then SetCinematicButtonActive(true) end
    mode, since, ours, startedAt = nil, nil, false, nil
end
M.focusOff = drop                        -- (for the scene that begins with a hint of its own: client/cutscene.lua)

local function start(ped, q)
    SetCinematicButtonActive(false)
    if q.e then
        -- (a man on foot by the chest)
        local up = IsEntityAPed(q.e) and not IsPedInAnyVehicle(q.e, false) and IsPedMale(q.e) and 1.0 or 0.0
        SetGameplayEntityHint(q.e, 0.0, 0.0, up, true, -1, TURN_MS, TURN_MS, 0)
        TaskLookAtEntity(ped, q.e, -1, WHILE_NOT_IN_FOV, LOOK_HIGH)
    else
        SetGameplayCoordHint(q.pos.x, q.pos.y, q.pos.z, -1, TURN_MS, TURN_MS, NO_FOV)
        TaskLookAtCoord(ped, q.pos.x, q.pos.y, q.pos.z, -1, WHILE_NOT_IN_FOV, LOOK_HIGH)
    end
    AnimpostfxPlay('FocusIn', 0, false)
    StartAudioScene('HINT_CAM_SCENE')
    PlaySoundFrontend(-1, 'FocusIn', 'HintCamSounds', true)
    ours, startedAt = true, GetGameTimer()
end

--- Is it wanted now? Follows the button.
local function wanted(ped)
    DisableControlAction(0, CIN_CAM, true)
    local down = IsFollowVehicleCamActive() and IsDisabledControlPressed(0, CIN_CAM)
    local now = GetGameTimer()
    if GetIsTaskActive(ped, EXITING) then
        mode = nil
    elseif not mode then
        if down then mode, since = 'check', now end
    elseif mode == 'check' then
        if now - since > TAP_MS then mode = 'held' elseif not down then mode, since = 'tapped', now end
    elseif mode == 'held' then
        if not down then mode = nil end
    elseif now - since > TAP_MS and IsDisabledControlJustReleased(0, CIN_CAM) then
        mode = nil
    end
    return mode ~= nil
end

local function phoneUp()
    return GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen()
end

--- A seat with a gun of its own, or a player changing seats: the button does nothing.
local function seatBlocks(ped, veh)
    if GetIsTaskActive(ped, SHUFFLING) then return true end
    for seat = -1, GetVehicleModelNumberOfSeats(GetEntityModel(veh)) - 2 do
        if GetPedInVehicleSeat(veh, seat) == ped then return IsTurretSeat(veh, seat) and true or false end
    end
    return false
end

--- What it can turn to now: M.quickGps, near enough, alive and in sight.
local function target(ped, veh)
    local s, q = M.state, M.quickGps
    if not s or s.phase ~= 'running' or not q or veh == 0 then return nil end
    local e = q.e
    if e and not DoesEntityExist(e) then return nil end
    if e == veh then return nil end
    local d = #((e and GetEntityCoords(e) or q.pos) - GetEntityCoords(ped))
    local model = e and IsEntityAVehicle(e) and GetEntityModel(e)
    local air = IsPedInAnyHeli(ped) or IsPedInAnyPlane(ped) or model and (IsThisModelAHeli(model) or IsThisModelAPlane(model))
    if d > (air and FAR_AIR or FAR) or not e and d <= NEAR then return nil end
    if e and (not IsEntityVisible(e) or IsEntityDead(e) or model and not IsVehicleDriveable(e, false)) then return nil end
    return q
end

CreateThread(function()
    while true do
        local s = M.state
        local ped = PlayerPedId()
        local veh = s and GetVehiclePedIsIn(ped, false) or 0
        if veh == 0 then
            kill()
            lastKey, lastStage = nil, nil
            Wait(s and 100 or 500)
        elseif M.inShots or IsCutsceneActive() then
            drop()                                               -- (the scene's own camera is on)
            Wait(100)
        else
            local q = target(ped, veh)
            if not q or lastKey ~= q.key or lastStage ~= q.stage then
                kill()
                lastKey, lastStage = q and q.key, q and q.stage
            elseif ours and not viewAllows(ped, veh) then
                kill(true)
            elseif not viewAllows(ped, veh) or not IsPlayerControlOn(PlayerId()) or IsPauseMenuActive() or IsCinematicCamRendering()
                or IsPlayerSwitchInProgress() or IsNuiFocused() or phoneUp() or seatBlocks(ped, veh) then
                kill()
            else
                local on = wanted(ped)
                if on and not IsGameplayHintActive() then
                    start(ped, q)
                elseif not on and ours and GetGameTimer() - startedAt >= TURN_MS then
                    stop()
                end
            end
            Wait(0)
        end
    end
end)

AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then kill(true) end end)

--- Dev: what the focus camera is doing.
exports('devFocus', function()
    return { mode = mode or 'off', ours = ours, hint = IsGameplayHintActive() and true or false, target = M.quickGps and M.quickGps.key or 'none' }
end)
