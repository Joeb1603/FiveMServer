-- Their drunk system for the local player (singleplayer/include/public/drunk_public.sch, scripts/Drunk/drunk.sc
-- and drunk_controller.sc's Maintain_Drunk_Camera), as GTA Online runs it:
--   * Player_Takes_Alcohol_Hit / Player_Takes_Weed_Hit: the count goes up (alcohol at most 15, weed 10); not
--     drunk yet: drunk for 20 s x3 online (Make_Ped_Drunk) and the drunk camera on for as long; already drunk:
--     the camera on again if it had run out, else both the camera and the drunk time get 60 s more;
--   * the camera: their DRUNK_SHAKE on the gameplay and cinematic cameras, its amplitude and motion blur scaled
--     by what is left of the camera time and the hit counts (Get_Drunk_Cam_*_Multiplier), the time cycle
--     ("DRUNK" from the second drink, "STONED" from the first smoke) eased in over 15 s, the stoned audio while
--     it is on; past half its time it waits while the player is still drunk, then eases out;
--   * the walk: their very / moderate / slightly drunk clip sets by the drunk time left (30 s and 10 s steps),
--     not for the first two drinks (or the first eight smokes) when that is all there is; their transition
--     clip, the drunk facial idle, no jumping, crouching or sneaking;
--   * driving: their steering bias by the time left; seen by the police at speed, 1 star;
--   * 10 drinks (outside a vehicle and a scene): they pass out (ragdoll, fade); online they then wake up at a
--     spawn point: here at the PD, as every respawn is (pd_core:client:passedOut). Wanted stays.
--   * sober (the drunk time ran out, a respawn, death): everything back, counts to 0.

Drunk = {}

-- Natives this runtime may have no Lua name for: called by the hash in their 2022 headers (commands_*.sch).
local function native(name, hash)
    local f = _G[name]
    if f then return f end
    return function(...) return Citizen.InvokeNative(hash, ...) end
end
local SetMotionBlurScaling = native('SetGameplayCamMotionBlurScalingThisUpdate', 0xe776d70a603c3c81)
local SetMaxMotionBlur = native('SetGameplayCamMaxMotionBlurStrengthThisUpdate', 0x97e56574a6aa6c7d)
local SetPedIsDrunk_ = native('SetPedIsDrunk', 0x0cf765282e225f04)
local SetAudioEffect = native('SetAudioSpecialEffectMode', 0x085dc39d279ee40f)
local IsCopPedInArea = native('IsCopPedInArea_3d', 0x97d65c0968cfe3af)
local IsCopVehicleInArea = native('IsCopVehicleInArea_3d', 0x0c9b32757ae0b2bf)
local SetPedSteerBias_ = native('SetPedSteerBias', 0x75f04b33f318bee9)
local SetVehicleSteerBias_ = native('SetVehicleSteerBias', 0x77451b49db5a200a)
local SetFacialIdle = native('SetFacialIdleAnimOverride', 0x4ee98fb70f8a09de)
local SetAltMovement = native('SetPedAlternateMovementAnim', 0x1506c7782f807090)

local MAX_ALCOHOL, MAX_WEED = 15, 10
local HIT_TIMEOUT = 20000 * 3                 -- iCONST_ALCOHOL_HIT_TIMEOUT_msec x3 (NETWORK_IS_GAME_IN_PROGRESS)
local CAMERA_STRENGTH = 0.3                   -- their paramStrength (the motion blur)
local CINEMATIC_MULT = 1.0                    -- g_drunkenCinematicCamMultiplier
local PASS_OUT_ALCOHOL, PASS_OUT_WEED = 10, 15
local FADE_LONG = 2500                        -- DEFAULT_FADE_TIME_LONG
local STEERING_PED_TIMEOUT, STEERING_TIMEOUT = 1000, 1000
local STOPPED = 0.5                           -- SPEED_CLASSED_AS_STOPPED
local MOVE_CLIPS = { very = 'move_m@drunk@verydrunk', moderate = 'move_m@drunk@moderatedrunk',
                     slightly = 'move_m@drunk@slightlydrunk' }
local TRANSITIONS = 'MOVE_M@DRUNK@TRANSITIONS'
local TRANSITION_CLIP = { moderate = 'VERY_TO_MODERATE', slightly = 'MODERATE_TO_SLIGHTLY' }

local ped = { active = false, alcohol = 0, weed = 0, overall = 0, ragdolling = 0, level = nil, moveClip = nil,
              transition = nil, steer = 0.0, steerTime = 0, passingOut = false }
local cam = { active = false, timeout = 0, duration = 0, desired = 1.0, actual = 1.0, tcmName = '', tcm = 0.0,
              tcmApplied = -99.0, saved = {}, lastAmp = 0 }

function Drunk.alcohol() return ped.alcohol end
function Drunk.weed() return ped.weed end
function Drunk.isDrunk() return ped.active end

--- Get_Drunk_Cam_Hit_Count_Multiplier.
local function hitMult()
    if ped.weed == 0 then
        if ped.alcohol == 0 then return 0.1 end
        return math.min(1.0, ped.alcohol / 10)
    end
    return math.min(1.0, ped.weed / 5)
end

--- Get_Drunk_Cam_Timeout_Multiplier.
local function timeoutMult()
    local left = cam.timeout - GetGameTimer()
    if left <= cam.duration then return math.max(0.0, left / cam.duration) end
    return 1.0
end

local function activateCamera(ms)
    if cam.active then return end
    local amp = hitMult()
    if not IsGameplayCamShaking() then ShakeGameplayCam('DRUNK_SHAKE', amp) end
    if not IsCinematicCamShaking() then ShakeCinematicCam('DRUNK_SHAKE', amp * CINEMATIC_MULT) end
    cam.active, cam.timeout, cam.duration = true, GetGameTimer() + ms, ms
    cam.desired, cam.actual, cam.saved = amp, amp, {}
end

local function quitCamera()
    SetMotionBlurScaling(0.0)
    SetMaxMotionBlur(0.0)
    SetGameplayCamShakeAmplitude(0.0)
    StopGameplayCamShaking(true)
    SetCinematicCamShakeAmplitude(0.0)
    StopCinematicCamShaking(true)
    SetAudioEffect(0)
    if GetTimecycleModifierIndex() ~= -1 or GetTimecycleTransitionModifierIndex() ~= -1 then ClearTimecycleModifier() end
    cam.active, cam.tcm, cam.tcmName, cam.tcmApplied = false, 0.0, '', -99.0
end

local function stopWalk()
    local p = PlayerPedId()
    if not IsPedInjured(p) then
        ResetPedMovementClipset(p, 0.0)
        ResetPedStrafeClipset(p)
        ClearPedAlternateMovementAnim(p, 0, -8.0)
        ClearFacialIdleAnimOverride(p)
        SetPedCanPlayAmbientAnims(p, true)
        SetPedIsDrunk_(p, false)
    end
    ped.moveClip = nil
end

local function cleanup()
    stopWalk()
    local p = PlayerPedId()
    if IsPedInAnyVehicle(p, false) then
        local car = GetVehiclePedIsIn(p, false)
        if GetPedInVehicleSeat(car, -1) == p and NetworkHasControlOfEntity(car) then SetVehicleSteerBias_(car, 0.0) end
    end
    ped.active, ped.alcohol, ped.weed, ped.level, ped.steer, ped.passingOut = false, 0, 0, nil, 0.0, false
end

local function makeDrunk(ms)
    local now = GetGameTimer()
    ped.active = true
    ped.overall, ped.ragdolling = now + ms, now + ms
    ped.level = nil
end

--- The level their drunk ped is at for the drunk time left (and none for a first drink or two).
local function levelFor()
    if ped.alcohol < 3 and ped.alcohol ~= 0 and ped.alcohol > ped.weed then return nil end
    if ped.weed < 9 and ped.weed ~= 0 and ped.weed > ped.alcohol then return nil end
    local left = math.floor(math.max(0, ped.ragdolling - GetGameTimer()) / 1000) + 1
    if left < 10 then return 'slightly' end
    if left < 30 then return 'moderate' end
    return 'very'
end

--- Start_Ragdolling: the walk for a level (their transition clip first, where it is safe).
local function startWalk(level)
    if not level or ped.moveClip == MOVE_CLIPS[level] then return false end
    local p = PlayerPedId()
    if IsPedInjured(p) or IsPedInAnyVehicle(p, true) then return false end
    local clip = MOVE_CLIPS[level]
    RequestClipSet(clip)
    if not HasClipSetLoaded(clip) then return false end
    local transition = TRANSITION_CLIP[level]
    if transition and GetScriptTaskStatus(p, GetHashKey('SCRIPT_TASK_SYNCHRONIZED_SCENE')) == 7
        and not IsPedRagdoll(p) and not IsPedClimbing(p) and #GetEntityVelocity(p) < 1.0 then
        RequestAnimDict(TRANSITIONS)
        if HasAnimDictLoaded(TRANSITIONS) then
            TaskPlayAnim(p, TRANSITIONS, transition, 4.0, -1.5, -1, 48, 0.0, false, false, false) -- AF_SECONDARY|AF_UPPERBODY
            ped.transition = transition
        end
    end
    SetPedMovementClipset(p, clip, 0.75)
    if GetFollowPedCamViewMode() == 4 then SetPedStrafeClipset(p, 'move_ped_strafing_firstperson@drunk') end
    SetAltMovement(p, 0, clip, 'idle', 2.0, true)
    ped.moveClip = clip
    local female = GetEntityModel(p) == GetHashKey('mp_f_freemode_01')
    SetFacialIdle(p, 'mood_drunk_1', female and 'FACIALS@GEN_FEMALE@BASE' or 'FACIALS@GEN_MALE@BASE')
    SetPedCanPlayAmbientAnims(p, false)
    SetPedIsDrunk_(p, true)
    return true
end

local function hit(kind, cap)
    local p = PlayerPedId()
    if not DoesEntityExist(p) then return end
    local count = 1
    if ped[kind] + count > cap then count = cap - ped[kind] end
    if not ped.active then
        makeDrunk(HIT_TIMEOUT)
        ped[kind] = ped[kind] + count
        activateCamera(HIT_TIMEOUT)
    else
        ped[kind] = ped[kind] + count
        if not cam.active or cam.timeout <= GetGameTimer() then
            cam.active = false
            activateCamera(HIT_TIMEOUT)
        else
            cam.timeout = cam.timeout + HIT_TIMEOUT
            ped.overall, ped.ragdolling = ped.overall + HIT_TIMEOUT, ped.ragdolling + HIT_TIMEOUT
        end
    end
    -- Read_Drunk_Notice_Hit_*: the level now.
    ped.level = levelFor()
    if ped.level then startWalk(ped.level) end
    TriggerEvent('pd_property:client:drunkHit', kind, ped.alcohol, ped.weed)
end

--- Player_Takes_Alcohol_Hit.
function Drunk.alcoholHit()
    hit('alcohol', MAX_ALCOHOL)
    if ped.alcohol >= 2 then
        cam.tcm = 0.25
        if cam.tcmName == '' then cam.tcmName = 'DRUNK' end
    end
end

--- Player_Takes_Weed_Hit (SMOKING_EFFECT_STONED).
function Drunk.weedHit()
    hit('weed', MAX_WEED)
    cam.tcm, cam.tcmName = 0.25, 'STONED'
end

function Drunk.sober()
    if cam.active then quitCamera() end
    cleanup()
    TriggerEvent('pd_property:client:drunkHit', 'sober', 0, 0)
end

-- Maintain_Drunk_Camera.
local function cameraFrame()
    local now = GetGameTimer()
    if cam.timeout <= now then
        quitCamera()
        return
    end
    table.insert(cam.saved, 1, timeoutMult())
    if #cam.saved > 10 then cam.saved[#cam.saved] = nil end
    local avg = 0.0
    for _, v in ipairs(cam.saved) do avg = avg + v end
    avg = avg / #cam.saved
    local hm = hitMult()
    if cam.actual ~= cam.desired then
        cam.actual = cam.actual + (cam.desired - cam.actual) * 0.1
        if math.abs(cam.actual - cam.desired) < 0.01 then cam.actual = cam.desired end
    end
    local amp = cam.actual * avg * hm
    if not IsGameplayCamShaking() then ShakeGameplayCam('DRUNK_SHAKE', amp) end
    if now - cam.lastAmp >= 100 then
        cam.lastAmp = now
        SetGameplayCamShakeAmplitude(amp)
        SetMotionBlurScaling(CAMERA_STRENGTH * avg * hm)
    end
    SetMaxMotionBlur(math.min(1.0, CAMERA_STRENGTH * avg * hm))
    if not IsCinematicCamShaking() then ShakeCinematicCam('DRUNK_SHAKE', amp * CINEMATIC_MULT) end
    SetCinematicCamShakeAmplitude(amp * CINEMATIC_MULT)
    InvalidateIdleCam()
    if cam.tcm > 0 then
        if cam.tcmApplied ~= cam.tcm then
            if GetTimecycleTransitionModifierIndex() == -1 then
                SetTransitionTimecycleModifier(cam.tcmName, 15.0)
                cam.tcmApplied = cam.tcm
            end
        else
            if GetTimecycleTransitionModifierIndex() ~= -1 and GetTimecycleModifierIndex() ~= -1 then cam.tcmApplied = -99.0 end
            SetAudioEffect(2)          -- AUDIO_SPECIAL_EFFECT_MODE_STONED
            if cam.timeout - now <= cam.duration / 2 then
                if ped.active or IsAnySpeechPlaying(PlayerPedId()) or GetTimecycleTransitionModifierIndex() ~= -1 then
                    cam.timeout = cam.timeout + 1000
                else
                    if GetTimecycleModifierIndex() ~= -1 then SetTransitionOutOfTimecycleModifier(cam.duration / 2 / 1000.0) end
                    cam.tcmApplied, cam.tcm, cam.tcmName = -99.0, 0.0, ''
                end
            end
        end
    end
end

--- Friend_Drink_Calculate_Steering_Bias.
local function steeringBias(entity, range, offset)
    local v = math.random() * 2 * range - range
    local o = math.random() * offset
    v = v < 0.0 and v - o or v + o
    if IsEntityAPed(entity) then
        v = v * (IsPedSprinting(entity) and 4.5 or 3.0)
    else
        v = v * (IsThisModelABike(GetEntityModel(entity)) and 1.5 or 0.5)
    end
    return math.max(-1.0, math.min(1.0, v))
end

local function setSteer(entity, bias)
    if IsEntityAPed(entity) then SetPedSteerBias_(entity, bias) else SetVehicleSteerBias_(entity, bias) end
end

--- Maintain_Steering_Bias.
local function steering(p)
    local entity = p
    if IsPedInAnyVehicle(p, false) then
        local car = GetVehiclePedIsIn(p, false)
        if GetPedInVehicleSeat(car, -1) ~= p or not NetworkHasControlOfEntity(car) then return end
        entity = car
    elseif GetFollowPedCamViewMode() ~= 4 then
        ped.steer = 0.0
        setSteer(entity, 0.0)
        return
    end
    local now = GetGameTimer()
    if now < ped.steerTime then
        setSteer(entity, ped.steer)
        return
    end
    ped.steerTime = now + (IsEntityAPed(entity) and STEERING_PED_TIMEOUT or STEERING_TIMEOUT)
    if GetEntitySpeed(entity) < STOPPED then
        ped.steer = 0.0
        setSteer(entity, 0.0)
        return
    end
    local left = ped.overall - now
    if left < 5000 then ped.steer = 0.0
    elseif left < 15000 then ped.steer = steeringBias(entity, 0.05, 0.02)
    elseif left < 30000 then ped.steer = steeringBias(entity, 0.07, 0.03)
    elseif left < 45000 then ped.steer = steeringBias(entity, 0.09, 0.04)
    elseif left < 600000 then ped.steer = steeringBias(entity, 0.1, 0.05)
    else ped.steer = steeringBias(entity, 0.13, 0.06) end
    setSteer(entity, ped.steer)
end

--- Maintain_Wanted_Level: driving drunk at speed near the police.
local function wanted(p)
    if not IsPedSittingInAnyVehicle(p) or GetPlayerWantedLevel(PlayerId()) > 0 then return end
    local car = GetVehiclePedIsIn(p, false)
    if GetEntitySpeed(car) < 5.0 then return end
    local c = GetEntityCoords(p)
    if IsCopVehicleInArea(c.x - 30.0, c.y - 30.0, c.z - 3.0, c.x + 30.0, c.y + 30.0, c.z + 3.0)
        or IsCopPedInArea(c.x - 30.0, c.y - 30.0, c.z - 3.0, c.x + 30.0, c.y + 30.0, c.z + 3.0) then
        SetPlayerWantedLevelNoDrop(PlayerId(), 1, false)
        SetPlayerWantedLevelNow(PlayerId(), false)
    end
end

--- Maintain_LongTerm_Status_Hangover_Wakeup: they pass out.
local function passOut(p)
    ped.passingOut = true
    SetPedToRagdoll(p, FADE_LONG + 500, FADE_LONG + 1000, 0, false, false, false)
    if not IsScreenFadedOut() then
        DoScreenFadeOut(FADE_LONG)
        while IsScreenFadingOut() do Wait(0) end
    end
    NetworkFadeOutEntity(p, false, true)
    local t = GetGameTimer() + 3000
    while NetworkIsEntityFading(p) and GetGameTimer() < t do Wait(0) end
    quitCamera()
    cleanup()
    TriggerEvent('pd_property:client:passingOut')       -- out of an apartment's instance first
    Wait(500)
    TriggerEvent('pd_core:client:passedOut')
end

-- Maintain_Being_Drunk for the player (their DSLT_PLAYER_CONTROLLED / DSST_IN_VEHICLE).
CreateThread(function()
    while true do
        local sleep = 250
        if cam.active then
            sleep = 0
            cameraFrame()
        end
        if ped.active and not ped.passingOut then
            sleep = 0
            local p = PlayerPedId()
            local now = GetGameTimer()
            if IsEntityDead(p) then
                Drunk.sober()
            elseif now > ped.overall then
                cleanup()                                   -- Drunk_Cleanup (the camera finishes by itself)
                TriggerEvent('pd_property:client:drunkHit', 'sober', 0, 0)
            elseif IsPedInAnyVehicle(p, false) then
                if ped.alcohol >= PASS_OUT_ALCOHOL then ped.alcohol = PASS_OUT_ALCOHOL - 1 end
                steering(p)
                wanted(p)
            else
                -- Maintain_Ragdolling_For_Required_Duration
                DisableControlAction(0, 36, true)           -- INPUT_DUCK
                if GetPedStealthMovement(p) and (ped.level == 'very' or ped.level == 'moderate') then
                    SetPedStealthMovement(p, false, 'DEFAULT_ACTION')
                end
                SetPedResetFlag(p, 200, true)               -- PRF_DisableActionMode
                SetPedResetFlag(p, 46, true)                -- PRF_DisablePlayerJumping
                local level = levelFor()
                if level ~= ped.level then
                    ped.level = level
                    if level then startWalk(level) else stopWalk() end
                elseif level and not ped.moveClip then
                    startWalk(level)
                end
                if ped.transition and not IsEntityPlayingAnim(p, TRANSITIONS, ped.transition, 3) then ped.transition = nil end
                if ped.alcohol >= PASS_OUT_ALCOHOL or ped.weed >= PASS_OUT_WEED then
                    if GetScriptTaskStatus(p, GetHashKey('SCRIPT_TASK_SYNCHRONIZED_SCENE')) ~= 1 and not IsAnySpeechPlaying(p) then
                        passOut(p)
                    end
                end
                steering(p)
            end
        end
        Wait(sleep)
    end
end)

AddEventHandler('pd_core:client:respawned', function() Drunk.sober() end)
AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and (cam.active or ped.active) then Drunk.sober() end
end)

function Drunk.state()
    return { alcohol = ped.alcohol, weed = ped.weed, left = math.max(0, ped.overall - GetGameTimer()),
             level = ped.level, clip = ped.moveClip, camera = cam.active and (cam.timeout - GetGameTimer()) or 0,
             tcm = cam.tcmName }
end

-- Dev: hits without the activities.
exports('devDrunk', function(kind, n)
    for _ = 1, tonumber(n) or 1 do
        if kind == 'weed' then Drunk.weedHit() elseif kind == 'sober' then Drunk.sober() else Drunk.alcoholHit() end
    end
    return Drunk.state()
end)
