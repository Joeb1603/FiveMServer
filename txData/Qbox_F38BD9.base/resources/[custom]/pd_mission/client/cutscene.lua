-- Their scripted cutscenes (PROCESS_SCRIPTED_CUTSCENE): the camera shots a rule plays. The picture cuts straight to the
-- first shot and back. Before it, where the mission says so: the gameplay camera turns to a place (Scope Out's bank), the
-- hacker opens the vault with the phone's VLSI Unlock app (Fleeca), or the phone comes up to the face (Deliver EMP).
-- A shot can hang on a vehicle, shake, be a security camera's (its look, name, place, clock and sounds) and be turned
-- by the player. Of the 33 missions' scenes four are ever played; the settings only the others have aren't built.

local START_MS = 1000                  -- the first shot stands this long before it starts to move
local LOAD_MS, SWITCH_LEAD_MS = 4000, 2000
local HINT_OUT_MS = 1000
local UNLOCK_MS = 40000
local PHONE_UP_MS, PHONE_AWAY_MS = 6000, 2000
local CHANGE_MS, PAN, ZOOM, ZOOM_RANGE = 500, 15.0, 15.0, 20.0     -- (theirs 0.5 a frame, at 30 a second)
local CCTV, CCTV_SOUNDS, CCTV_SCENE = 'CAMERA_secuirity', 'MP_CCTV_SOUNDSET', 'DLC_HEIST_BANK_CCTV_SCENE'
local SHAKES = { 'SMALL_EXPLOSION_SHAKE', 'MEDIUM_EXPLOSION_SHAKE', 'LARGE_EXPLOSION_SHAKE', 'HAND_SHAKE', 'JOLT_SHAKE',
                 'VIBRATE_SHAKE', 'WOBBLY_SHAKE', 'DRUNK_SHAKE' }
-- How far the player can turn each of the cameras (MANAGE_MANUAL_CCTV_CONTROL).
local TURNS = { { 5.0, 96.0 }, { 107.0, 208.0 }, { 304.0, 432.0 } }

local vec = Mission.vec
local unlocked                         -- the vault unlocked by the phone app: here, or by the hacker

local function phone(name, ...)
    if GetResourceState('pd_phone') ~= 'started' then return nil end
    return exports.pd_phone[name](exports.pd_phone, ...)
end

-- ---- before the camera -------------------------------------------------------------------------------------------

--- Their hint camera: the player's own camera turned to a place.
local function hint(h, on)
    local at = vec(h.at)
    M.focusOff()
    SetCinematicButtonActive(false)
    SetGameplayCoordHint(at.x, at.y, at.z, -1, h.turn, HINT_OUT_MS, 0)
    TaskLookAtCoord(PlayerPedId(), at.x, at.y, at.z, -1, 4, 4)
    AnimpostfxPlay('FocusIn', 0, false)
    StartAudioScene('HINT_CAM_SCENE')
    PlaySoundFrontend(-1, 'FocusIn', 'HintCamSounds', true)
    local til = GetGameTimer() + h.turn + h.hold
    while GetGameTimer() < til and on() do Wait(0) end
end

local function hintOver()
    StopGameplayHint(true)
    AnimpostfxStop('FocusIn')
    StopAudioScene('HINT_CAM_SCENE')
    TaskClearLookAt(PlayerPedId())
    SetCinematicButtonActive(true)
end

local function objective(label)
    BeginTextCommandPrint(label)
    EndTextCommandPrint(100, true)
end

--- The hacker opens the vault with the phone; the others wait for it.
local function unlock(key, hacker, on)
    local til = GetGameTimer() + UNLOCK_MS
    if hacker then
        while phone('onScreen') and on() and GetGameTimer() < til do
            phone('putAway')
            Wait(0)
        end
        phone('vlsi', true)
    end
    while not unlocked and GetGameTimer() < til and on() do
        for control = 21, 104 do if control ~= 27 then DisableControlAction(0, control, true) end end
        if hacker then
            BeginTextCommandDisplayHelp('HEIST_HELP_29')
            EndTextCommandDisplayHelp(0, false, false, -1)
            objective('HEIST_OBJ_1')
        else
            phone('disableThisFrame')
            objective('HEIST_OBJ_2')
        end
        Wait(0)
    end
    if hacker then
        phone('vlsi', false)
        phone('putAway')
        if on() then TriggerServerEvent('pd_mission:server:cutsceneUnlocked', key) end
    end
    ClearPrints()
    ClearHelp(true)
end

AddEventHandler('pd_phone:unlocked', function() unlocked = true end)
RegisterNetEvent('pd_mission:client:cutsceneUnlocked', function() unlocked = true end)

--- The phone up to the face, its camera on: the player looks at the bank's cameras through it.
local function phoneUp(on)
    if phone('onScreen') == nil then return end
    phone('putAway')
    Wait(100)
    local ped = PlayerPedId()
    if not phone('openCamera') then return end
    TaskUseMobilePhone(ped, true, 0)
    local from = GetGameTimer()
    while on() do
        local since = GetGameTimer() - from
        if phone('cameraOn') and phone('cameraReady') or since > PHONE_UP_MS or since > PHONE_AWAY_MS and not phone('onScreen') then break end
        Wait(0)
    end
    phone('putAway')
end

-- ---- the security camera's look and sounds -----------------------------------------------------------------------

local cctv = {}

local function movie(sf, name, ...)
    BeginScaleformMovieMethod(sf, name)
    for _, v in ipairs({ ... }) do
        if type(v) == 'number' then
            ScaleformMovieMethodAddParamInt(v)
        else
            BeginTextCommandScaleformString(v)
            EndTextCommandScaleformString()
        end
    end
    EndScaleformMovieMethod()
end

local function look(shot)
    if not HasScaleformMovieLoaded(cctv.movie) then return end
    local h = GetClockHours()
    movie(cctv.movie, 'SET_TIME', h <= 12 and h or h - 12, GetClockMinutes(), 0, h < 12 and 'MPH_TIMEAM' or 'MPH_TIMEPM')
    movie(cctv.movie, 'SET_DETAILS', shot.cam or 'MPH_CAMDETAILS1')
    movie(cctv.movie, 'SET_LOCATION', shot.place or 'MPH_CAMLOCALE11')
    DrawScaleformMovieFullscreen(cctv.movie, 255, 255, 255, 255, 0)
end

--- A looping sound on or off.
local function loop(name, on)
    if on and not cctv[name] then
        cctv[name] = GetSoundId()
        PlaySoundFrontend(cctv[name], name, CCTV_SOUNDS, false)
    elseif not on and cctv[name] then
        StopSound(cctv[name])
        ReleaseSoundId(cctv[name])
        cctv[name] = nil
    end
end

local function changed()
    loop('Change_Cam', false)
    loop('Change_Cam', true)
    cctv.changedAt = GetGameTimer()
end

local function sounds(moving, zooming)
    if not cctv.Background then StartAudioScene(CCTV_SCENE) end
    loop('Background', true)
    loop('Pan', moving)
    loop('Zoom', zooming)
    if cctv.Change_Cam and GetGameTimer() - cctv.changedAt > 100 then loop('Change_Cam', false) end
end

local function cctvOver()
    if cctv.filter then ClearTimecycleModifier() end
    for _, name in ipairs({ 'Background', 'Pan', 'Zoom', 'Change_Cam' }) do loop(name, false) end
    StopAudioScene(CCTV_SCENE)
    if cctv.movie then SetScaleformMovieAsNoLongerNeeded(cctv.movie) end
    if cctv.keys then SetScaleformMovieAsNoLongerNeeded(cctv.keys) end
    cctv = {}
end

local function keys()
    if not cctv.keys then cctv.keys = RequestScaleformMovie('instructional_buttons') end
    local sf = cctv.keys
    if not HasScaleformMovieLoaded(sf) then return end
    local pad = not IsUsingKeyboard(2)
    if cctv.keysPad ~= pad then
        cctv.keysPad = pad
        movie(sf, 'CLEAR_ALL')
        local function slot(n, label, ...)
            BeginScaleformMovieMethod(sf, 'SET_DATA_SLOT')
            ScaleformMovieMethodAddParamInt(n)
            for _, control in ipairs({ ... }) do ScaleformMovieMethodAddParamPlayerNameString(GetControlInstructionalButton(2, control, true)) end
            ScaleformMovieMethodAddParamTextureNameString(GetLabelText(label))
            EndScaleformMovieMethod()
        end
        slot(0, 'CCTV_CH', 190, 189)
        slot(1, 'CCTV_ZOO', 219)
        slot(2, 'CCTV_PAN', 220)
        movie(sf, 'DRAW_INSTRUCTIONAL_BUTTONS')
    end
    DrawScaleformMovieFullscreen(sf, 255, 255, 255, 255, 0)
end

-- ---- the shots ---------------------------------------------------------------------------------------------------

local function sphere(at, radius)
    if IsNewLoadSceneActive() then NewLoadSceneStop() end
    NewLoadSceneStartSphere(at.x, at.y, at.z, radius, 0)
end

--- Where a shot is seen from (one on a vehicle: that, where it is now).
local function placeOf(shot)
    local veh = shot.on and M.entity('vehicles', shot.on.vehicle)
    return veh and GetEntityCoords(veh) or vec(shot.from), veh
end

local function hideCrew(cut)
    if not cut.hidden then return end
    SetEntityLocallyInvisible(PlayerPedId())
    for _, p in ipairs(GetActivePlayers()) do if p ~= PlayerId() then SetPlayerInvisibleLocally(p, false) end end
    for id in pairs(M.state and M.state.crew or {}) do
        local bot = (tonumber(id) or 0) < 0 and M.botPed(tonumber(id))
        if bot and bot ~= 0 then SetEntityLocallyInvisible(bot) end
    end
end

local function frame(cut, shot, moving, zooming)
    hideCrew(cut)
    if shot.filter then
        if not cctv.filter then
            SetTimecycleModifier(CCTV)
            cctv.filter = true
        end
        look(shot)
        sounds(moving, zooming)
    elseif cctv.filter then
        ClearTimecycleModifier()
        cctv.filter = nil
    end
    Wait(0)
end

--- The cameras the player turns: right stick or mouse across, left stick or forward and back to zoom, left and right
--- for the next one, for as long as the first shot's time.
local function turned(cam, cut, on)
    local n, held = 1, {}
    for k, shot in ipairs(cut.shots) do held[k] = { z = shot.rotFrom[3], fov = shot.fov } end
    local til, changedAt = GetGameTimer() + cut.shots[1].ms, 0
    while GetGameTimer() < til and on() do
        local shot, h, dt = cut.shots[n], held[n], GetFrameTime()
        local x, y = GetDisabledControlNormal(2, 220), GetDisabledControlNormal(2, 219)
        local lo, hi = TURNS[n][1], TURNS[n][2]
        if x > 0 and h.z > lo then h.z = math.max(h.z - x * PAN * dt, lo) elseif x < 0 and h.z < hi then h.z = math.min(h.z - x * PAN * dt, hi) end
        h.fov = math.max(shot.fov - ZOOM_RANGE, math.min(shot.fov + ZOOM_RANGE, h.fov + y * ZOOM * dt))
        local step = IsDisabledControlJustPressed(2, 190) and 1 or IsDisabledControlJustPressed(2, 189) and -1
        if step and GetGameTimer() - changedAt > CHANGE_MS then
            changedAt = GetGameTimer()
            n = (n - 1 + step) % #cut.shots + 1
            shot, h = cut.shots[n], held[n]
            SetFocusPosAndVel(shot.from[1], shot.from[2], shot.from[3], 0.0, 0.0, 0.0)
            changed()
        end
        SetCamParams(cam, shot.from[1], shot.from[2], shot.from[3], shot.rotFrom[1], shot.rotFrom[2], h.z, h.fov, 0, 0, 0, 2)
        M.lastCutscene.shot, M.lastCutscene.z, M.lastCutscene.fov = n, h.z, h.fov
        keys()
        frame(cut, shot, x ~= 0, y ~= 0)
    end
end

local function shots(cut, on, rolling)
    local first, firstVeh = placeOf(cut.shots[1])
    for _, shot in ipairs(cut.shots) do
        if shot.filter and not cctv.movie then cctv.movie = RequestScaleformMovie('SECURITY_CAM') end
    end
    if not firstVeh then sphere(first, 100.0) end
    local til = GetGameTimer() + LOAD_MS
    while on() and GetGameTimer() < til and (IsNewLoadSceneActive() and not IsNewLoadSceneLoaded()
        or cctv.movie and not HasScaleformMovieLoaded(cctv.movie)) do Wait(0) end
    if IsNewLoadSceneActive() then NewLoadSceneStop() end
    if not on() then return end

    local cam, shaking
    local function fresh()
        if cam then
            DetachCam(cam)
            DestroyCam(cam, false)
        end
        cam, shaking = CreateCam('DEFAULT_SCRIPTED_CAMERA', true), nil
        M.shotCam = cam
    end
    fresh()
    for n, shot in ipairs(cut.shots) do
        if not on() then break end
        local at, veh = placeOf(shot)
        if n > 1 and cut.shots[n - 1].on then fresh() end
        local f, r = shot.from, shot.rotFrom
        SetCamParams(cam, f[1], f[2], f[3], r[1], r[2], r[3], shot.fov, 0, 0, 0, 2)
        if veh then
            AttachCamToEntity(cam, veh, shot.on.offset[1], shot.on.offset[2], shot.on.offset[3], true)
            PointCamAtEntity(cam, veh, shot.on.look[1], shot.on.look[2], shot.on.look[3], true)
        end
        if shot.shake then
            if shaking ~= shot.shake[1] or shot.new then ShakeCam(cam, SHAKES[shot.shake[1] + 1], shot.shake[2] + 0.0) end
            shaking = shot.shake[1]
        elseif shaking then
            StopCamShaking(cam, true)
            shaking = nil
        end
        if veh then ClearFocus() else SetFocusPosAndVel(at.x, at.y, at.z, 0.0, 0.0, 0.0) end
        SetCamActive(cam, true)
        RenderScriptCams(true, false, 0, true, false)
        if shot.adapt then ResetAdaptation(1) end
        if n == 1 then
            M.inShots = true
            hintOver()
            if IsScreenFadedOut() then DoScreenFadeIn(500) end
            rolling()
        end
        if shot.filter and shot.new then changed() end
        M.lastCutscene.shot = n
        if n == 1 then
            local start = GetGameTimer() + START_MS
            while GetGameTimer() < start and on() do frame(cut, shot, false, false) end
        end
        if shot.turned then
            turned(cam, cut, on)
            break
        end
        local t, e = shot.to, shot.rotTo
        local pans = r[1] ~= e[1] or r[2] ~= e[2] or r[3] ~= e[3]
        if not veh then SetCamParams(cam, t[1], t[2], t[3], e[1], e[2], e[3], shot.fovTo, shot.ms, shot.graph, shot.graph, 2) end
        local over, ahead = GetGameTimer() + shot.ms, false
        while GetGameTimer() < over and on() do
            if not ahead and over - GetGameTimer() < SWITCH_LEAD_MS then
                ahead = true
                local nxt = cut.shots[n + 1]
                if nxt and nxt.new then
                    sphere(nxt.stream and vec(nxt.stream) or vec(nxt.from), (nxt.radius or 0) > 0 and nxt.radius or 50.0)
                elseif not nxt then
                    sphere(GetEntityCoords(PlayerPedId()), 50.0)
                end
            end
            frame(cut, shot, pans, shot.fov ~= shot.fovTo)
        end
        if IsNewLoadSceneActive() then NewLoadSceneStop() end
    end
end

local function shotsOver()
    if cctv.movie and M.inShots then PlaySoundFrontend(-1, 'Change_Cam', CCTV_SOUNDS, true) end
    RenderScriptCams(false, false, 0, true, false)
    if M.shotCam then DestroyCam(M.shotCam, false) end
    M.shotCam, M.inShots = nil, nil
    if IsNewLoadSceneActive() then NewLoadSceneStop() end
    ClearFocus()
    cctvOver()
end

--- Onto the player's own place of the scene's (the first one's where theirs is empty).
local function stand(places, slot)
    local p = places and (places[slot] or places[1])
    if not p then return end
    local ped = PlayerPedId()
    ClearPedTasksImmediately(ped)
    SetEntityCoordsNoOffset(ped, p[1] + 0.0, p[2] + 0.0, p[3] + 1.0, false, false, false)
    SetEntityHeading(ped, p[4] + 0.0)
end

-- Scope Out: Lester on the back seat holds his phone up through the scene, and whoever sits in front turns to it
-- (MANAGE_PLAYER_CUTSCENE_ANIM_TASK), and back when the scene is over.
local LESTER = 'anim@heists@fleeca_bank@scope_out@lester_in_car'
local SECONDARY, FIRM, HOLD, LOOP = 32, 8, 2, 1

local function lookAtPhone()
    local mine = M.lastCutscene
    CreateThread(function()
        local ped = PlayerPedId()
        local veh = GetVehiclePedIsIn(ped, false)
        local who = veh ~= 0 and (GetPedInVehicleSeat(veh, -1) == ped and 'DRIVER' or GetPedInVehicleSeat(veh, 0) == ped and 'PASSENGER')
        local lester = who and GetPedInVehicleSeat(veh, 2) or 0
        if lester == 0 then return end
        RequestAnimDict(LESTER)
        local stage
        local function still() return not mine.done and M.lastCutscene == mine and GetVehiclePedIsIn(ped, false) == veh and not IsEntityDead(ped) end
        while still() do
            if not stage and HasAnimDictLoaded(LESTER) and IsEntityPlayingAnim(lester, LESTER, 'Lester_INTRO', 3) then
                stage = 'INTRO'
                TaskPlayAnim(ped, LESTER, who .. '_INTRO', 8.0, -1000.0, -1, SECONDARY | FIRM | HOLD, 0.0, false, false, false)
            elseif stage == 'INTRO' and IsEntityPlayingAnim(ped, LESTER, who .. '_INTRO', 3)
                and GetEntityAnimCurrentTime(ped, LESTER, who .. '_INTRO') >= 0.99 then
                stage = 'LOOP'
                TaskPlayAnim(ped, LESTER, who .. '_LOOP', 1000.0, -1000.0, -1, SECONDARY | FIRM | LOOP | HOLD, 0.0, false, false, false)
            end
            mine.look = stage
            Wait(0)
        end
        if stage and GetVehiclePedIsIn(ped, false) == veh and not IsEntityDead(ped) then
            TaskPlayAnim(ped, LESTER, who .. '_OUTRO', 1000.0, -8.0, -1, SECONDARY, 0.0, false, false, false)
            mine.look = 'OUTRO'
        end
        RemoveAnimDict(LESTER)
    end)
end

-- ---- a scene -----------------------------------------------------------------------------------------------------

RegisterNetEvent('pd_mission:client:cutscene', function(key, index, slot, hacker)
    CreateThread(function()
        local cut = M.mission and M.mission.cutscenes and M.mission.cutscenes[index]
        M.lastCutscene = { key = key, index = index, name = cut and cut.name, shots = cut and #cut.shots or 0, slot = slot }
        local mine = M.place
        local function on() return M.place == mine and M.state ~= nil and M.state.phase == 'running' and not IsEntityDead(PlayerPedId()) end
        unlocked = false
        M.hideText = true
        SetPlayerInvincible(PlayerId(), true)
        local ok, err = pcall(function()
            if not cut or #cut.shots == 0 then
                M.holdPlayer(true)
                TriggerServerEvent('pd_mission:server:cutsceneRolling', key)
                return
            end
            lookAtPhone()
            if cut.hint then hint(cut.hint, on) end
            if cut.unlock then unlock(key, hacker, on) end
            if cut.phoneUp and not M.nightVision() then phoneUp(on) else phone('putAway') end
            if not on() then return end
            M.hideBars = true
            M.holdPlayer(true)
            SetPedCurrentWeaponVisible(PlayerPedId(), false, true, false, false)
            SetWidescreenBorders(true, -1)
            stand(cut.starts, slot)
            shots(cut, on, function() TriggerServerEvent('pd_mission:server:cutsceneRolling', key) end)
        end)
        if not ok then print(('^1[pd_mission] cutscene: %s^7'):format(tostring(err))) end
        if cut and cut.hint then hintOver() end
        if cut and #cut.shots > 0 then
            if on() then
                stand(cut.ends, slot)
                if not IsPedInAnyVehicle(PlayerPedId(), false) then ClearPedTasks(PlayerPedId()) end
            end
            shotsOver()
            SetGameplayCamRelativeHeading(0.0)
            SetGameplayCamRelativePitch(0.0, 1.0)
        end
        SetWidescreenBorders(false, -1)
        SetPedCurrentWeaponVisible(PlayerPedId(), true, true, false, false)
        M.releasePlayer()
        SetPlayerInvincible(PlayerId(), M.state ~= nil and M.state.watch ~= nil and M.state.watch ~= false)
        M.hideText, M.hideBars = nil, nil
        M.lastCutscene.done = true
        TriggerServerEvent('pd_mission:server:cutsceneSeen', key)
        if M.place == mine and IsScreenFadedOut() then DoScreenFadeIn(500) end      -- (else whoever moves the player now has the screen)
    end)
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() or not M.inShots then return end
    shotsOver()
    SetWidescreenBorders(false, -1)
end)
