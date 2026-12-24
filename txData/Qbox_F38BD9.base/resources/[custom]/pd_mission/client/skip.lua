-- The trip skip on this player's game (server/skip.lua decides): the help that offers it and the vote, then the
-- camera pulling back from the car, the black, the car put down near the end of the way, and the camera coming in from
-- the mission's own shot of it, as theirs.

local VOTE, VOTE_ARMED = 51, 86              -- INPUT_CONTEXT, INPUT_VEH_HORN (a vehicle with guns)
local SEEN_KEY = 'pd_mission:tripSkipSeen'
local EXPLAIN_MS, FIRST_MS = 10000, 20000
local PULL_MS = 2000
local CAM_MS = 7000
local ROLL_SPEED = 5.0

local offered                                -- the run and attempt whose offer has been explained, and since when
local running                                -- the stage's own state: { place, cam }

local function run(s) return ('%s:%s'):format(s.sid, s.attempt) end

local function help(label, number, sub)
    BeginTextCommandDisplayHelp(label)
    if number then AddTextComponentInteger(number) end
    if sub then AddTextComponentSubstringTextLabel(sub) end
    EndTextCommandDisplayHelp(0, false, false, -1)
end

--- The offer, every frame while it stands.
local function offer(s, k)
    if k.new then
        if not offered or offered.run ~= run(s) or not offered.new then
            offered = { run = run(s), new = true }
            BeginTextCommandDisplayHelp('TS_HELP2')
            AddTextComponentSubstringTextLabel(M.mission.finale and 'TS_HELP2F' or 'TS_HELP2S')
            EndTextCommandDisplayHelp(0, false, true, EXPLAIN_MS)
        end
        return
    end
    if not offered or offered.run ~= run(s) or offered.new then
        offered = { run = run(s), at = GetGameTimer(), explain = GetResourceKvpInt(SEEN_KEY) == 0 }
        SetResourceKvpInt(SEEN_KEY, 1)
    end
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then return end
    local armed = DoesVehicleHaveWeapons(veh) and true or false
    if k.voted then                          -- (who has voted stays in the car)
        DisableControlAction(0, 75, true)
        DisableControlAction(0, 23, true)
        return
    end
    local since = GetGameTimer() - offered.at
    if offered.explain and since < EXPLAIN_MS then
        help('TS_HELP3')
    elseif since < FIRST_MS + (offered.explain and EXPLAIN_MS or 0) and not armed then
        help('TS_HELP', k.cost)
    else
        help(armed and 'TS_HELP5' or 'TS_HELP4', k.cost)
    end
    local key = armed and VOTE_ARMED or VOTE
    if not IsPauseMenuActive() and (IsControlJustPressed(0, key) or IsDisabledControlJustPressed(0, key)) then
        PlaySoundFrontend(-1, 'SELECT', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
        TriggerServerEvent('pd_mission:server:skipVote')
    end
end

--- The vote so far, for the HUD's bars (client/hud.lua).
function M.skipBar()
    local k = M.state and M.state.skip
    if not k or not k.votes or k.votes == 0 then return nil end
    return { label = GetLabelText('TS_VOTE'), value = ('%d/%d'):format(k.votes, k.total) }
end

-- ---- the skip itself --------------------------------------------------------------------------------------------

local function carOf(d)
    local veh = d and d.veh and NetworkDoesNetworkIdExist(d.veh) and NetworkGetEntityFromNetworkId(d.veh) or 0
    return veh ~= 0 and DoesEntityExist(veh) and veh or nil
end

local function drives(veh) return veh and GetPedInVehicleSeat(veh, -1) == PlayerPedId() end

--- Everything given back; the picture too, unless something else has the player now.
local function finish()
    local r = running
    if not r then return end
    running = nil
    StopGameplayHint(true)
    AnimpostfxStop('MP_Celeb_Preload')
    if r.cam then
        RenderScriptCams(false, false, 0, true, false)
        DestroyCam(r.cam, false)
    end
    ClearFocus()
    local veh = r.veh
    if veh and DoesEntityExist(veh) and NetworkHasControlOfEntity(veh) then
        SetVehicleDoorsLocked(veh, 1)
        SetEntityInvincible(veh, false)
        FreezeEntityPosition(veh, false)
        if not IsEntityVisible(veh) then SetEntityVisible(veh, true, false) end
    end
    if drives(veh) then ClearPedTasks(PlayerPedId()) end
    SetPlayerControl(PlayerId(), true, 0)
    M.hideText, M.hideBars = nil, nil
    if r.place == M.place and not IsScreenFadedIn() then DoScreenFadeIn(500) end
end

local function mine(r) return running == r and r.place == M.place and M.state ~= nil and M.state.phase == 'running' end

--- Wait, for as long as the skip is still this one.
local function hold(r, ms)
    local t = GetGameTimer()
    while GetGameTimer() - t < ms and mine(r) do Wait(0) end
end

local STAGES = {}

function STAGES.out(d)
    if running then finish() end
    local r = { place = M.place, veh = carOf(d) }
    running = r
    M.hideText, M.hideBars = true, true
    CreateThread(function()                  -- (nobody gets out, shoots or looks away, and the HUD is off)
        while running == r do
            for _, c in ipairs({ 1, 2, 23, 47, 68, 69, 70, 75, 80, 86, 51 }) do DisableControlAction(0, c, true) end
            HideHudAndRadarThisFrame()
            ThefeedHideThisFrame()
            if not mine(r) then finish() end
            Wait(0)
        end
    end)
    if IsScriptedConversationOngoing() then StopScriptedConversation(false) end
    local ped, veh = PlayerPedId(), r.veh
    if veh and NetworkHasControlOfEntity(veh) then
        SetVehicleDoorsLocked(veh, 4)
        SetEntityInvincible(veh, true)
    end
    if veh then
        SetGameplayVehicleHint(veh, 0.0, 100.0, 0.0, true, PULL_MS + 1500, PULL_MS, 0)
        Citizen.InvokeNative(0xC92717EF615B6704, 3.0)           -- SET_GAMEPLAY_HINT_CAMERA_RELATIVE_VERTICAL_OFFSET (not there by name)
        SetGameplayHintBaseOrbitPitchOffset(0.0)
        SetGameplayHintFollowDistanceScalar(2.0)
        if drives(veh) and GetEntitySpeed(veh) > 1.0 then
            TaskVehicleDriveWander(ped, veh, GetEntitySpeed(veh) + 5.0, 786603)
        end
    end
    AnimpostfxPlay('MP_Celeb_Preload', 0, false)
    PlaySoundFrontend(-1, 'Hit_1', 'LONG_PLAYER_SWITCH_SOUNDS', true)
    hold(r, PULL_MS)
    if not mine(r) then return end
    DoScreenFadeOut(1000)
    local t = GetGameTimer()
    while not IsScreenFadedOut() and GetGameTimer() - t < 3000 and mine(r) do Wait(0) end
    if not mine(r) then return end
    SetPlayerControl(PlayerId(), false, 0)
    ClearPlayerWantedLevel(PlayerId())
    StopGameplayHint(true)
    AnimpostfxStop('MP_Celeb_Preload')
    TriggerServerEvent('pd_mission:server:skipSaid', 'out')
end

--- The one whose game has the car puts it down at the place.
function STAGES.warp(d)
    local r, veh = running, carOf(d)
    if not r or not veh then return end
    local at = Mission.vec(d.pos)
    if drives(veh) then ClearPedTasks(PlayerPedId()) end
    NetworkFadeOutEntity(veh, true, false)
    hold(r, 500)
    RequestCollisionAtCoord(at.x, at.y, at.z)
    ClearAreaOfVehicles(at.x, at.y, at.z, 10.0, false, false, false, false, false)
    FreezeEntityPosition(veh, true)
    SetEntityCoordsNoOffset(veh, at.x, at.y, at.z + 0.5, false, false, false)
    SetEntityHeading(veh, d.heading + 0.0)
    local t = GetGameTimer()
    while not HasCollisionLoadedAroundEntity(veh) and GetGameTimer() - t < 10000 and mine(r) do Wait(0) end
    if not DoesEntityExist(veh) then return end
    FreezeEntityPosition(veh, false)
    M.toGround(veh)
    SetVehicleEngineOn(veh, true, true, false)
    NetworkFadeInEntity(veh, false)
    TriggerServerEvent('pd_mission:server:skipSaid', 'warp')
end

STAGES['in'] = function(d)
    local r, veh = running, carOf(d)
    if not r then return end
    r.veh = veh or r.veh
    if d.cam then
        local from, rot = Mission.vec(d.cam), Mission.vec(d.rot)
        local near = Mission.vec(d.pos)
        NewLoadSceneStartSphere(near.x, near.y, near.z, 60.0, 0)
        local t = GetGameTimer()
        while not IsNewLoadSceneLoaded() and GetGameTimer() - t < 6000 and mine(r) do Wait(0) end
        NewLoadSceneStop()
        if not mine(r) then return end
        r.cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', from.x, from.y, from.z, rot.x, rot.y, rot.z, d.fov > 0 and d.fov + 0.0 or 50.0, true, 2)
        RenderScriptCams(true, false, 0, true, false)
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
        hold(r, 250)
        if not mine(r) then return end
        RenderScriptCams(false, true, CAM_MS, true, false)
    end
    AnimpostfxPlay('HeistTripSkipFade', 0, false)
    if drives(veh) then
        TaskVehicleDriveWander(PlayerPedId(), veh, 15.0, 786603)
        local t = GetGameTimer()
        while GetEntitySpeed(veh) < ROLL_SPEED and GetGameTimer() - t < 1500 and mine(r) do Wait(0) end
    end
    if not mine(r) then return end
    DoScreenFadeIn(4000)
    hold(r, 3000)
    if not mine(r) then return end
    if drives(veh) then ClearPedTasks(PlayerPedId()) end
    SetPlayerControl(PlayerId(), true, 0)
    hold(r, CAM_MS - 3000)
    TriggerServerEvent('pd_mission:server:skipSaid', 'in')
    if running == r then finish() end
end

function STAGES.off() finish() end

RegisterNetEvent('pd_mission:client:skip', function(sid, what, d)
    if not M.state or M.state.sid ~= sid or not STAGES[what] then return end
    CreateThread(function()
        local ok, err = pcall(STAGES[what], d)
        if not ok then
            print(('^1[pd_mission] trip skip: %s^7'):format(tostring(err)))
            finish()
        end
    end)
end)

CreateThread(function()
    while true do
        local s = M.state
        local k = s and s.phase == 'running' and M.mission and not s.watch and s.skip
        if k and not k.stage and not running then
            offer(s, k)
            Wait(0)
        else
            Wait(150)
        end
    end
end)

AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then finish() end end)

exports('devSkipState', function() return { offer = M.state and M.state.skip, running = running ~= nil, explained = offered } end)
