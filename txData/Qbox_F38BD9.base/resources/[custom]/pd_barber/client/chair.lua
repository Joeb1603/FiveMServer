-- The chair, as Rockstar's barber runs it in GTA Online (RUN_HAIRDO_INTRO, the cut in the browse loop and the
-- outro in hairdo_shop_core.sch):
--   * the real player sits down and stays in the chair through networked synced scenes, so every other player
--     sees them sit, get their hair cut and get up;
--   * locally, a clone of the player plays the same animations at the same spot and wears every preview; the
--     player's own ped is hidden from this player only (session.lua);
--   * the barber plays her side and her scissors theirs (keeper_enterchair, keeper_base, the cut, keeper_exitchair):
--     networked when she is pd_robbery's shared clerk and this client gets control of her, else locally on
--     this client's own barber;
--   * the camera is theirs: an animated camera from the shop's dictionary for sitting down, each cut and
--     getting up; the browse camera (C#) in between.
-- Everything here runs inside the session's threads and may Wait().

local BARBERS, SALON = 'misshair_shop@barbers', 'misshair_shop@hair_dressers'
-- Their GET_CAMERA_ANIM.
local CAMERAS = {
    [BARBERS] = { enter = 'enterchair_cam', exit = 'exitchair_cam', keeper_idle_a = 'idle_a_cam', keeper_idle_b = 'idle_b_cam' },
    [SALON] = { enter = 'cam_enterchair', exit = 'cam_exitchair', keeper_hair_cut_a = 'cam_hair_cut_a', keeper_hair_cut_b = 'cam_hair_cut_b' },
}
-- Their GET_RANDOM_HAIRCUT_ANIM.
local CUTS = { [BARBERS] = { 'keeper_idle_a', 'keeper_idle_b' }, [SALON] = { 'keeper_hair_cut_a', 'keeper_hair_cut_b' } }
-- Their GET_SCISSOR_ANIM_FOR_KEEPER_ANIM: the keeper's anim -> the scissors'.
local function scissorsAnim(anim) return (anim:gsub('^keeper_', 'scissors_')) end
-- Their cut timing: the sound starts and stops at these phases of the keeper's cut (else 0.3 / 0.5); the item
-- goes on at 0.4.
local SOUND_PHASES = { keeper_idle_a = { 0.29, 0.474 }, keeper_idle_b = { 0.33, 0.59 } }
local APPLY_PHASE = 0.4
local SCISSORS_MODEL = joaat('p_cs_scissors_s')
local AUDIO_BANK = 'SCRIPT\\Hair_Cut'

-- Animation and scene flags (commands_task.sch).
local AF_LOOPING, AF_HOLD_LAST_FRAME, AF_NOT_INTERRUPTABLE = 1, 2, 8
local AF_TURN_OFF_COLLISION, AF_OVERRIDE_PHYSICS, AF_EXTRACT_INITIAL_OFFSET = 512, 1024, 4096
local CLONE_FLAGS = AF_OVERRIDE_PHYSICS | AF_TURN_OFF_COLLISION | AF_EXTRACT_INITIAL_OFFSET | AF_NOT_INTERRUPTABLE
local SCENE_DONT_INTERRUPT, SCENE_LOOP_WITHIN, SCENE_HIDE_WEAPON, SCENE_ABORT_ON_DEATH = 4, 64, 1024, 2048
local PLAYER_SCENE_FLAGS = SCENE_DONT_INTERRUPT | SCENE_LOOP_WITHIN | SCENE_HIDE_WEAPON | SCENE_ABORT_ON_DEATH
local KEEPER_SCENE_FLAGS = SCENE_DONT_INTERRUPT | SCENE_LOOP_WITHIN
local INSTANT, NORMAL = 1000.0, 8.0

function Barber.dictFor(shop) return shop.salon and SALON or BARBERS end

local function loadDict(dict)
    RequestAnimDict(dict)
    local deadline = GetGameTimer() + 5000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < deadline do Wait(0) end
    return HasAnimDictLoaded(dict)
end

-- ---- the parts -------------------------------------------------------------------------------------

--- The player's own ped: a networked synced scene at the chair, so others see it.
local function playerScene(s, anim, loop, hold)
    if s.playerScene then NetworkStopSynchronisedScene(s.playerScene) end
    local p, r = s.shop.anim.pos, s.shop.anim.rot
    local scene = NetworkCreateSynchronisedScene(p.x, p.y, p.z, r.x, r.y, r.z, 2, hold == true, loop == true, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(s.ped, scene, s.dict, anim, INSTANT, -NORMAL, PLAYER_SCENE_FLAGS, 0, 1000.0, 0)
    NetworkStartSynchronisedScene(scene)
    s.playerScene = scene
end

--- The clone: the same animation, locally, as their TASK_PLAY_ANIM_ADVANCED on it.
local function cloneAnim(s, anim, loop, hold)
    if not s.clone or not DoesEntityExist(s.clone) then return end
    local p, r = s.shop.anim.pos, s.shop.anim.rot
    local flags = CLONE_FLAGS | (loop and AF_LOOPING or 0) | (hold and AF_HOLD_LAST_FRAME or 0)
    TaskPlayAnimAdvanced(s.clone, s.dict, anim, p.x, p.y, p.z, r.x, r.y, r.z, INSTANT, -NORMAL, -1, flags, 0.0, 2, 1)
    ForcePedAiAndAnimationUpdate(s.clone, true, false)
end

local function makeScissors(s, networked)
    if s.scissors and DoesEntityExist(s.scissors) then return s.scissors end
    RequestModel(SCISSORS_MODEL)
    local deadline = GetGameTimer() + 3000
    while not HasModelLoaded(SCISSORS_MODEL) and GetGameTimer() < deadline do Wait(0) end
    if not HasModelLoaded(SCISSORS_MODEL) then return nil end
    local p = s.shop.anim.pos
    s.scissors = CreateObject(SCISSORS_MODEL, p.x, p.y, p.z - 2.0, networked, true, false)
    s.scissorsNetworked = networked
    SetModelAsNoLongerNeeded(SCISSORS_MODEL)
    return s.scissors
end

--- The barber's side: networked with her scissors while this client controls the shared clerk, local on our
--- own barber, nothing when another client simulates her.
local function keeperScene(s, anim, loop, hold)
    local ped = Barber.keeperPed()
    if not ped then return false end
    local p, r = s.shop.anim.pos, s.shop.anim.rot
    if Barber.keeperShared() then
        if not Barber.keeperMine() then return false end
        if s.keeperScene then NetworkStopSynchronisedScene(s.keeperScene) end
        local scissors = makeScissors(s, true)
        local scene = NetworkCreateSynchronisedScene(p.x, p.y, p.z, r.x, r.y, r.z, 2, hold == true, loop == true, 1.0, 0.0, 1.0)
        NetworkAddPedToSynchronisedScene(ped, scene, s.dict, anim, INSTANT, -NORMAL, KEEPER_SCENE_FLAGS, 0, 1000.0, 0)
        if scissors then NetworkAddEntityToSynchronisedScene(scissors, scene, s.dict, scissorsAnim(anim), INSTANT, -NORMAL, 1) end
        NetworkStartSynchronisedScene(scene)
        s.keeperScene, s.keeperLocal = scene, nil
    else
        local scissors = makeScissors(s, false)
        local scene = CreateSynchronizedScene(p.x, p.y, p.z, r.x, r.y, r.z, 2)
        SetSynchronizedSceneLooped(scene, loop == true)
        SetSynchronizedSceneHoldLastFrame(scene, hold == true)
        TaskSynchronizedScene(ped, scene, s.dict, anim, INSTANT, -NORMAL, KEEPER_SCENE_FLAGS, 0, 1000.0, 0)
        if scissors then PlaySynchronizedEntityAnim(scissors, scene, scissorsAnim(anim), s.dict, INSTANT, -NORMAL, 0, 1000.0) end
        s.keeperLocal, s.keeperScene = scene, nil
    end
    s.keeperAnim = anim
    return true
end

--- How far the barber's current scene has got (0-1), or nil when she has none here.
local function keeperPhase(s)
    if s.keeperLocal and IsSynchronizedSceneRunning(s.keeperLocal) then return GetSynchronizedScenePhase(s.keeperLocal) end
    if s.keeperScene then
        local localScene = NetworkGetLocalSceneFromNetworkId(s.keeperScene)
        if localScene ~= -1 and IsSynchronizedSceneRunning(localScene) then return GetSynchronizedScenePhase(localScene) end
    end
    return nil
end

--- Their animated camera for this part (sitting down, a cut, getting up).
local function animatedCam(s, name)
    if not name then return end
    if not s.animCam or not DoesCamExist(s.animCam) then s.animCam = CreateCam('DEFAULT_ANIMATED_CAMERA', false) end
    local p, r = s.shop.anim.pos, s.shop.anim.rot
    PlayCamAnim(s.animCam, name, s.dict, p.x, p.y, p.z, r.x, r.y, r.z, false, 2)
    SetCamActive(s.animCam, true)
    RenderScriptCams(true, false, 0, true, false)
end

function Barber.dropAnimatedCam(s)
    if s.animCam and DoesCamExist(s.animCam) then
        SetCamActive(s.animCam, false)
        DestroyCam(s.animCam, false)
    end
    s.animCam = nil
end

--- Waits until a part has played through: the camera's animation done and the barber's scene (or, without
--- one, the anim's own length) over. `onPhase(phase)` is called every frame. False if the session ended.
local function playThrough(s, anim, onPhase)
    local length = GetAnimDuration(s.dict, anim) * 1000
    local started = GetGameTimer()
    local deadline = started + math.max(length, 1000) + 4000
    while Barber.session() == s and GetGameTimer() < deadline do
        local phase = keeperPhase(s)
        if phase == nil then phase = math.min(1.0, (GetGameTimer() - started) / math.max(length, 1)) end
        if onPhase then onPhase(phase) end
        local camDone = not s.animCam or not DoesCamExist(s.animCam) or GetCamAnimCurrentPhase(s.animCam) >= 0.99
        if phase >= 0.99 and camDone then return true end
        Wait(0)
    end
    return Barber.session() == s
end

local function idleInChair(s)
    -- Their in-chair idle for the player and clone: the barbers' player_base; the salon a random idle.
    local anim = 'player_base'
    if s.shop.salon then
        local idles = { 'player_idle_a', 'player_idle_b', 'player_idle_c' }
        anim = idles[math.random(#idles)]
    end
    playerScene(s, anim, true, false)
    cloneAnim(s, anim, true, false)
    keeperScene(s, 'keeper_base', true, false)
end

-- ---- what the session calls -------------------------------------------------------------------------

--- Sitting down: their enterchair for the player, clone and barber, under their enter camera.
function Barber.chairEnter(s)
    s.dict = Barber.dictFor(s.shop)
    if not loadDict(s.dict) or Barber.session() ~= s then return false end
    RequestScriptAudioBank(AUDIO_BANK, false)
    if Barber.keeperShared() then
        local ped = Barber.keeperPed()
        NetworkRequestControlOfEntity(ped)
        local deadline = GetGameTimer() + 1000
        while not Barber.keeperMine() and GetGameTimer() < deadline do Wait(0) end
    end
    if Barber.session() ~= s then return false end       -- over meanwhile (a hold-up): it has been tidied up already
    playerScene(s, 'player_enterchair', false, true)
    cloneAnim(s, 'player_enterchair', false, true)
    keeperScene(s, 'keeper_enterchair', false, true)
    animatedCam(s, CAMERAS[s.dict].enter)
    DoScreenFadeIn(250)
    if not playThrough(s, 'keeper_enterchair') then return false end
    idleInChair(s)
    Barber.dropAnimatedCam(s)
    return true
end

--- A cut (or makeup): their random cut for the barber under its camera, the scissors or makeup sound between
--- their phases, `apply()` at 0.4, then back to sitting. False if the session ended on the way.
function Barber.chairCut(s, menu, apply)
    local cuts = CUTS[s.dict]
    local anim = cuts[math.random(#cuts)]
    local phases = SOUND_PHASES[anim] or { 0.3, 0.5 }
    local sound = 'Makeup'
    if menu == 'HME_NGMP_CONTACTS' then sound = nil                   -- theirs is silent
    elseif menu == 'HME_NGMP_HAIR' or menu == 'HME_NGMP_BEARD' or menu == 'HME_NGMP_CHEST' or menu == 'HME_NGMP_EYEBROWS' then
        sound = 'Scissors'
    end
    local soundId, applied, idled = nil, false, false
    keeperScene(s, anim, false, true)
    animatedCam(s, CAMERAS[s.dict][anim])
    Barber.keeperSay(s.shop, 'SHOP_CUTTING_HAIR')
    local ok = playThrough(s, anim, function(phase)
        if sound and soundId == nil and phase > phases[1] then         -- false: it has played
            soundId = GetSoundId()
            PlaySoundFromEntity(soundId, sound, s.clone or s.ped, 'Barber_Sounds', false, 0)
        end
        if soundId and phase > phases[2] then
            StopSound(soundId)
            ReleaseSoundId(soundId)
            soundId = false
        end
        if not applied and phase > APPLY_PHASE then
            applied = true
            apply()
        end
        if not idled and phase > phases[2] then
            -- Theirs: once the cutting is done the customer shifts in the chair (a random in-chair idle).
            idled = true
            local idles = s.shop.salon and { 'player_idle_a', 'player_idle_b', 'player_idle_c' }
                or { 'player_idle_a', 'player_idle_b', 'player_idle_c', 'player_idle_d' }
            local idle = idles[math.random(#idles)]
            playerScene(s, idle, false, true)
            cloneAnim(s, idle, false, true)
        end
    end)
    if soundId then
        StopSound(soundId)
        ReleaseSoundId(soundId)
    end
    if not applied then apply() end       -- never leave a paid item off
    if not ok then return false end
    idleInChair(s)
    Barber.dropAnimatedCam(s)
    return true
end

--- Getting up: their exitchair for everyone under their exit camera; the barber walks back to her spot.
function Barber.chairExit(s)
    playerScene(s, 'player_exitchair', false, false)
    cloneAnim(s, 'player_exitchair', false, false)
    keeperScene(s, 'keeper_exitchair', false, false)
    animatedCam(s, CAMERAS[s.dict].exit)
    playThrough(s, 'keeper_exitchair')
end

--- Everything the chair made, gone (the session's end, whatever ended it).
function Barber.chairCleanup(s)
    if s.playerScene then NetworkStopSynchronisedScene(s.playerScene) end
    if s.keeperScene then NetworkStopSynchronisedScene(s.keeperScene) end
    if s.keeperLocal then DisposeSynchronizedScene(s.keeperLocal) end
    s.playerScene, s.keeperScene, s.keeperLocal = nil, nil, nil
    Barber.dropAnimatedCam(s)
    if s.scissors and DoesEntityExist(s.scissors) then
        SetEntityAsMissionEntity(s.scissors, true, true)
        DeleteEntity(s.scissors)
    end
    s.scissors = nil
    local keeper = Barber.keeperPed()
    if keeper and Barber.keeperMine() then
        ClearPedTasks(keeper)
        local p = s.shop.keeper.pos
        TaskGoStraightToCoord(keeper, p.x, p.y, p.z, 1.0, 8000, p.w, 0.5)
    end
    ReleaseNamedScriptAudioBank(AUDIO_BANK)
    if s.dict then RemoveAnimDict(s.dict) end
end
