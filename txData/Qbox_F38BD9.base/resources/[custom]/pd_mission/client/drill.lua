-- The drill on a safe deposit box (their PROCESS_DRILL_MINI_GAME and drill_minigame.sch: the Fleeca vault).
-- The player walks to the box, takes the drill out of a bag (their intro scene and camera), then drills: the
-- trigger is the drill's power, pushing moves the bit forward. The bit only cuts while it sits in the "sweet
-- spot" just ahead of the hole; pushed further it overheats, and a full heat bar jams the drill for a moment.
-- Four pins break on the way, each with a lurch; past their pass point the box comes out (their outro scene).
-- The server lets one player at a time drill (pd_mission:server:work) and takes the pass only after the least
-- time a drill can take. The wall of boxes and the box door are the server's (the state's `extras`); the drill,
-- the bag, the box and the hole are this player's own networked objects, as theirs.

local Drill = {}
M.games = M.games or {}
M.games.DRILLING = Drill

local DICT = 'anim@heists@fleeca_bank@drilling'
local PTFX = 'fm_mission_controler'                       -- their spelling
local SOUNDS = 'DLC_HEIST_FLEECA_SOUNDSET'
local AUDIO_SCENE = 'DLC_HEIST_MINIGAME_FLEECA_DRILLING_SCENE'
local BANKS = { 'DLC_MPHEIST\\HEIST_FLEECA_DRILL', 'DLC_MPHEIST\\HEIST_FLEECA_DRILL_2' }
local MODEL = { drill = joaat('hei_prop_heist_drill'), bag = joaat('hei_p_m_bag_var22_arm_s'), box = joaat('hei_prop_heist_deposit_box'),
                hole = joaat('hei_prop_hei_drill_hole') }

-- Their numbers (drill_minigame.sch).
local MAX_SWEET, MIN_SWEET = 0.25, 0.15
local MAX_SPEED, MIN_SPEED = 0.025, 0.0                    -- progress a second at full and at no power
local COOLDOWN, OVERHEAT = 0.08, 0.35                      -- heat a second
local LEAN_SPEED = 0.2
local POS_SCALE = 0.82
local PASS_POINT, START_POINT = 0.775, 0.08
local PIN_POWER_MAX, PIN_POWER_DECEL = 0.5, 0.4
-- The pins: past `at` the pin breaks, the hole is at least `to` deep, and the driller leans in by `lean` after it.
local PINS = { { at = 0.325, to = 0.33, lean = 0.06 }, { at = 0.475, to = 0.48, lean = 0.12 }, { at = 0.625, to = 0.63, lean = 0.18 } }

-- Their places (FM_Mission_Controller_Minigame.sch), all offsets from the mission's object.
local SCENE_NODE = vec3(-0.175, -0.24, -0.02)
local FX_OFFSET, FX_ROT = vec3(0.074, -0.235, -0.02), vec3(90.0, 0.0, 0.0)
local HOLE_ON_DOOR = vec3(0.249, 0.0117, 0.0025)
local CAM_FROM, CAM_AT, CAM_FOV = vec3(0.9193, -0.5807, 0.0869), vec3(0.1376, 0.4819, 0.4162), 39.9877
local CAM_ROT_SPEED, CAM_HEIGHT_SPEED = 45.0, 1.0
local CAM_ROT_MIN, CAM_ROT_MAX, CAM_HEIGHT_MIN, CAM_HEIGHT_MAX = -30.0, 40.0, -0.1, 0.6
local FRONT_NEAR, FRONT_FAR = 0.0, -1.8                    -- where E starts it: in front of the object, this far out

local BONE_R_HAND = 28422
local BAG_SLOT, BAG_FULL = 5, 45                          -- the hand component: their sports bag once the box is in it
local INPUT_CONTEXT = 51
local LEFT_X, LEFT_Y, RIGHT_X, RIGHT_Y, TRIGGER, FRONTEND_Y = 218, 219, 220, 221, 229, 196
local INSTANT_IN, WALK_OUT, NORMAL_OUT = 1000.0, -1.5, -8.0
local OUTRO_FLAGS = 4 | 1024 | 1 | 8 | 256 | 2048         -- don't interrupt, hide weapon, physics, abort stops, capsule, abort on death
local MIN_MS = 20000                                       -- what the server believes (server/rules.lua GAME_MS)

local D                             -- the drill in progress on this client, or nil
local asked                         -- { i, at }: the server was asked for this object, no answer yet
local bagBefore                     -- the hand component from before the first drill of the run: { drawable, texture }
local bagKept = false                -- it has been filled: it stays on the back, a respawn included
local last = {}                     -- what the last drill did, for the dev export

--- The duffel bag on the back, for the minigames that take things out of it (client/thermite.lua too).
M.bag = {}
function M.bag.off(ped)
    bagBefore = bagBefore or { GetPedDrawableVariation(ped, BAG_SLOT), GetPedTextureVariation(ped, BAG_SLOT) }
    SetPedComponentVariation(ped, BAG_SLOT, 0, 0, 0)
end
function M.bag.on(ped)
    bagKept = true
    SetPedComponentVariation(ped, BAG_SLOT, BAG_FULL, 0, 0)
end

local function cosInterp(a, b, alpha)
    local t = (1.0 - math.cos(alpha * math.pi)) * 0.5
    return a * (1.0 - t) + b * t
end

local function round(x) return math.floor(x + 0.5) end

local function shake(ms, strength) SetPadShake(0, ms, strength) end

-- ---- their game (RUN_DRILL_MINIGAME) -----------------------------------------------------------------------------

local function newGame()
    return { progress = START_POINT, pin = 0, heat = 0.0, posY = 0.0, bitPos = 0.0, bitShake = 0.0, bitShakeTo = 0.0, baseX = 0.0,
             power = 0.0, speed = 0.0, lean = 0.0, forward = 0.0, forwardExtra = 0.0, animPower = 0.0, pinPower = 0.0,
             sweetMin = 0.0, sweetMax = START_POINT, passAt = GetGameTimer(), messedUp = false, complete = false }
end

--- After a jam the drill starts again where the hole is; the heat it still has stays.
local function restart(g)
    g.posY, g.bitPos, g.bitShake, g.baseX, g.power, g.speed, g.forward, g.forwardExtra, g.pinPower = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
    g.messedUp = false
end

local function step(g, dt, safe)
    g.inSweet = false
    local kbm = IsUsingKeyboard(2) and true or false
    if g.messedUp or not safe then
        g.baseX, g.posY, g.power = 0.0, 0.0, 0.0
    elseif g.auto then                                  -- dev: full power, the bit kept in the middle of the sweet spot
        kbm = true
        g.baseX, g.posY, g.power = 0.0, (g.sweetMin + g.sweetMax) / 2.0, 1.0
    else
        g.baseX = GetDisabledControlNormal(2, LEFT_X)
        if kbm then                                     -- the mouse pushes: each frame's move adds up
            g.posY = g.posY - GetDisabledControlNormal(2, LEFT_Y) * 0.25
        else
            g.posY = -GetDisabledControlNormal(2, FRONTEND_Y)
        end
        g.power = GetDisabledControlNormal(2, TRIGGER)
    end
    if g.posY < 0.0 then g.posY = 0.0 end
    if not kbm then g.posY = g.posY / POS_SCALE end
    if g.posY > 1.0 then g.posY = 1.0 end
    if not kbm and g.power < 0.03 then g.power = 0.0 end

    g.pinPower = math.max(0.0, g.pinPower - (PIN_POWER_DECEL + 0.2 * (1.0 - g.power)) * dt)
    g.power = math.min(1.0, g.power * (1.0 + g.pinPower * PIN_POWER_MAX))

    local height = MAX_SWEET - (MAX_SWEET - MIN_SWEET) * g.power + (1.0 - g.progress) * MAX_SWEET
    g.speed = MIN_SPEED + (MAX_SPEED - MIN_SPEED) * g.power
    height = height / (1.0 + g.pinPower * 6.0)
    g.sweetMin = math.max(0.0, g.progress)
    g.sweetMax = math.min(1.0, g.sweetMin + height)

    if not g.messedUp then
        if g.power > 0.0 then
            if g.posY < g.sweetMin then
                shake(200, 15 + round(g.power * 45.0) + round(g.pinPower * 45.0))
            elseif g.posY > g.sweetMax then
                g.heat = g.heat + (OVERHEAT + g.power * 0.2) * dt
                shake(200, 200)
            else
                g.progress = math.min(1.0, g.progress + g.speed * dt)
                g.inSweet = true
                shake(200, 30 + round(g.power * 60.0) + round(g.pinPower * 60.0))
            end
        elseif g.posY > g.sweetMax then
            shake(200, 30)
        end
    else
        g.forward = 0.0
    end

    local cool = g.messedUp and COOLDOWN * 2.0 or g.power > 0.0 and COOLDOWN or COOLDOWN * 1.25
    g.heat = math.max(0.0, math.min(1.0, g.heat - cool * dt))

    g.bitPos = math.min(g.progress, g.bitPos + (g.posY - g.bitPos) * 0.5)
    if g.posY > g.sweetMax then
        if math.abs(g.bitShakeTo - g.bitShake) < 0.002 then g.bitShakeTo = -0.04 * math.random() end
    else
        g.bitShakeTo = 0.0
    end
    g.bitShake = g.bitShakeTo
    g.lean = cosInterp(g.lean, g.baseX, LEAN_SPEED)
    g.forward = cosInterp(g.forward, g.bitPos, LEAN_SPEED * 0.5)
    g.animPower = cosInterp(g.animPower, g.power, 0.4)

    if g.progress >= PASS_POINT and safe then
        if g.progress - PASS_POINT < 0.01 then g.progress = PASS_POINT + 0.01 end
        if GetGameTimer() - g.passAt > 500 then g.complete = true end
    else
        g.passAt = GetGameTimer()
    end
    if g.heat >= 1.0 and not g.complete and not g.messedUp then
        g.messedUp = true
        shake(2000, 220)
    end

    local pin = PINS[g.pin + 1]
    if g.pin > 0 and g.pin <= #PINS then
        local lean = PINS[g.pin].lean
        g.forwardExtra = g.forwardExtra + (lean - g.forwardExtra) * 0.5
    end
    if pin and g.progress > pin.at then
        PlaySoundFrontend(-1, 'Drill_Pin_Break', SOUNDS, true)
        g.progress = math.max(g.progress, pin.to) + 0.01          -- the lurch forward as the pin gives
        g.pinPower = 1.0
        g.pin = g.pin + 1
    elseif g.pin == #PINS and g.progress >= PASS_POINT then
        PlaySoundFrontend(-1, 'Drill_Pin_Break', SOUNDS, true)
        g.progress = g.progress + 0.01
        g.pinPower = 1.0
        g.pin = g.pin + 1
    end
end

-- ---- assets and props ------------------------------------------------------------------------------------------

local function loadAssets()
    RequestAnimDict(DICT)
    for _, model in pairs(MODEL) do RequestModel(model) end
    RequestNamedPtfxAsset(PTFX)
    local movie = RequestScaleformMovie('DRILLING')
    local deadline = GetGameTimer() + 8000
    local function ready()
        if not HasAnimDictLoaded(DICT) or not HasNamedPtfxAssetLoaded(PTFX) or not HasScaleformMovieLoaded(movie) then return false end
        for _, model in pairs(MODEL) do
            if not HasModelLoaded(model) then return false end
        end
        for _, bank in ipairs(BANKS) do
            if not RequestScriptAudioBank(bank, false) then return false end
        end
        return true
    end
    while not ready() and GetGameTimer() < deadline do Wait(0) end
    return ready(), movie
end

local function prop(model, at, visible)
    local o = CreateObject(model, at.x, at.y, at.z, true, true, false)
    FreezeEntityPosition(o, true)
    SetEntityCollision(o, false, false)
    SetEntityInvincible(o, true)
    SetEntityVisible(o, visible, false)
    return o
end

--- An entity made away from the room is drawn with it only once it is put in the player's room.
local function intoRoom(entity, ped)
    local interior, room = GetInteriorFromEntity(ped), GetRoomKeyFromEntity(ped)
    if entity and DoesEntityExist(entity) and interior ~= 0 and room ~= 0 then ForceRoomForEntity(entity, interior, room) end
end

local function extra(i, part)
    local parts = M.state and M.state.extras and M.state.extras[tostring(i)]
    local net = parts and parts[part]
    if not net or not NetworkDoesNetworkIdExist(net) then return nil end
    local e = NetworkGetEntityFromNetworkId(net)
    return e ~= 0 and DoesEntityExist(e) and e or nil
end

local function control(entity)
    if entity and not NetworkHasControlOfEntity(entity) then NetworkRequestControlOfEntity(entity) end
    return entity and NetworkHasControlOfEntity(entity)
end

local function sceneRunning(scene)
    local localScene = scene and NetworkGetLocalSceneFromNetworkId(scene) or -1
    if localScene == -1 or not IsSynchronizedSceneRunning(localScene) then return false, 0.0 end
    return true, GetSynchronizedScenePhase(localScene)
end

local function delete(d, name)
    local o = d[name]
    if o and DoesEntityExist(o) then
        if IsEntityAttached(o) then DetachEntity(o, false, false) end
        DeleteEntity(o)
    end
    d[name] = nil
end

local function stopFx(d)
    for _, name in ipairs({ 'debris', 'overheat' }) do
        if d[name] then StopParticleFxLooped(d[name], false) end
        d[name] = nil
    end
    if d.sound and not HasSoundFinished(d.sound) then StopSound(d.sound) end
end

local function stopCam(d)
    if d.cam then
        RenderScriptCams(false, false, 0, true, false)
        DestroyCam(d.cam, false)
        d.cam = nil
        UnlockMinimapAngle()
    end
end

local function hideHud(subtitles)
    HideHudAndRadarThisFrame()
    ThefeedHideThisFrame()
    if subtitles then HideHudComponentThisFrame(15) end        -- the objective line, under their scenes' cameras
end

--- Ask the drilling move network for a state. True once it is in it. (The request's own answer isn't relied on:
--- the first try here waited on it and stood in the intro for good, the network already in "Cutting".)
local function transition(ped, state)
    if GetTaskMoveNetworkState(ped) == state then return true end
    if not IsTaskMoveNetworkReadyForTransition(ped) then return false end
    RequestTaskMoveNetworkStateTransition(ped, state)
    return GetTaskMoveNetworkState(ped) == state
end

--- Their help label itself (as a string component it is cut at 99 characters: "...to push th"), or our short
--- words while its text block isn't loaded.
local function help(label, fallback)
    if DoesTextLabelExist(label) then
        BeginTextCommandDisplayHelp(label)
    else
        BeginTextCommandDisplayHelp('STRING')
        AddTextComponentSubstringPlayerName(fallback)
    end
    EndTextCommandDisplayHelp(0, false, false, -1)
end

-- ---- the end, however it comes ---------------------------------------------------------------------------------

local function cleanup(d, passed)
    local ped = PlayerPedId()
    if d.scene then
        if sceneRunning(d.scene) then NetworkStopSynchronisedScene(d.scene) end
        d.scene = nil
    end
    stopFx(d)
    stopCam(d)
    delete(d, 'drill')
    delete(d, 'box')
    delete(d, 'bag')
    if not passed then delete(d, 'hole') end                     -- a drilled box keeps its hole
    if d.sound then ReleaseSoundId(d.sound) end
    if d.movie then SetScaleformMovieAsNoLongerNeeded(d.movie) end
    for _, bank in ipairs(BANKS) do ReleaseNamedScriptAudioBank(bank) end
    RemoveNamedPtfxAsset(PTFX)
    RemoveAnimDict(DICT)
    for _, model in pairs(MODEL) do SetModelAsNoLongerNeeded(model) end
    StopAudioScene(AUDIO_SCENE)
    if d.scheme then ResetInputMappingScheme() end
    local door = extra(d.i, 'door')
    if door and NetworkHasControlOfEntity(door) then FreezeEntityPosition(door, true) end
    if DoesEntityExist(ped) then
        FreezeEntityPosition(ped, false)
        if not IsEntityDead(ped) then
            ClearPedTasksImmediately(ped)
            SetPedCurrentWeaponVisible(ped, true, false, false, false)
            if d.weapon and d.weapon ~= joaat('WEAPON_UNARMED') and HasPedGotWeapon(ped, d.weapon, false) then
                SetCurrentPedWeapon(ped, d.weapon, true)
            end
            if passed then                                    -- their APPLY_DUFFEL_BAG_HEIST_GEAR: the bag is on the back now
                M.bag.on(ped)
                SetGameplayCamRelativeHeading(0.0)
                SetGameplayCamRelativePitch(0.0, 1.0)
            elseif bagKept then
                M.bag.on(ped)
            elseif bagBefore then
                SetPedComponentVariation(ped, BAG_SLOT, bagBefore[1], bagBefore[2], 0)
            end
        end
        SetEntityProofs(ped, false, false, false, false, false, false, false, false)
    end
    LocalPlayer.state:set('invBusy', false, true)
    M.hideBars = nil
    last = { i = d.i, passed = passed and true or false, stage = d.stage, progress = d.game and d.game.progress, pins = d.game and d.game.pin,
             jams = d.jams, ms = GetGameTimer() - d.began, gaps = d.gaps }
    if D == d then D = nil end
end

-- ---- the sequence ----------------------------------------------------------------------------------------------

local function alive(d)
    local s = M.state
    return s and s.phase == 'running' and not IsEntityDead(PlayerPedId()) and DoesEntityExist(d.object)
end

--- One frame of a stage: false when the run or the player is gone (the caller then cleans up).
local function frame(d)
    Wait(0)
    if not alive(d) then return false end
    DisableAllControlActions(0)
    DisablePlayerFiring(PlayerId(), true)
    return true
end

local function drawHud(d)
    local g = d.game
    hideHud()
    BeginScaleformMovieMethod(d.movie, 'SET_SPEED')
    ScaleformMovieMethodAddParamFloat(g.power * 0.79 + g.pinPower * 0.08)
    EndScaleformMovieMethod()
    BeginScaleformMovieMethod(d.movie, 'SET_HOLE_DEPTH')
    ScaleformMovieMethodAddParamFloat(g.progress)
    EndScaleformMovieMethod()
    BeginScaleformMovieMethod(d.movie, 'SET_DRILL_POSITION')
    ScaleformMovieMethodAddParamFloat(g.bitPos + g.bitShake)
    EndScaleformMovieMethod()
    BeginScaleformMovieMethod(d.movie, 'SET_TEMPERATURE')
    ScaleformMovieMethodAddParamFloat(g.heat)
    EndScaleformMovieMethod()
    DrawScaleformMovieFullscreen(d.movie, 255, 255, 255, 255, 0)
end

local function updateCam(d, dt)
    if not d.cam then return end
    local g = d.game
    SetUseHiDof()
    d.camShake = d.camShake + ((0.1 + g.power * 0.9) - d.camShake) * 0.15
    SetCamShakeAmplitude(d.cam, d.camShake)
    d.camRotTo = math.max(CAM_ROT_MIN, math.min(CAM_ROT_MAX, d.camRotTo - GetDisabledControlNormal(2, RIGHT_X) * CAM_ROT_SPEED * dt))
    d.camRot = cosInterp(d.camRot, d.camRotTo, 0.5)
    d.camHighTo = math.max(CAM_HEIGHT_MIN, math.min(CAM_HEIGHT_MAX, d.camHighTo + GetDisabledControlNormal(2, RIGHT_Y) * CAM_HEIGHT_SPEED * dt))
    d.camHigh = cosInterp(d.camHigh, d.camHighTo, 0.5)
    local diff = d.camFrom - d.camAt
    local c, s = math.cos(math.rad(d.camRot)), math.sin(math.rad(d.camRot))
    local at = d.camAt + vec3(c * diff.x - s * diff.y, s * diff.x + c * diff.y, diff.z + d.camHigh)
    SetCamCoord(d.cam, at.x, at.y, at.z)
    LockMinimapAngle(round(GetCamRot(d.cam, 2).z % 360.0))
end

local function bitAnim(d, speed)
    if not d.drill or not DoesEntityExist(d.drill) then return end
    if not IsEntityPlayingAnim(d.drill, DICT, 'drill_straight_idle_drill_bit', 3) then
        PlayEntityAnim(d.drill, 'drill_straight_idle_drill_bit', DICT, INSTANT_IN, true, false, false, 0.0, 0)
    else
        SetEntityAnimSpeed(d.drill, DICT, 'drill_straight_idle_drill_bit', speed + 0.0)
    end
end

local function fx(d)
    local g, obj = d.game, d.object
    if g.power == 0.0 then
        if d.sound and not HasSoundFinished(d.sound) then StopSound(d.sound) end
    else
        if HasSoundFinished(d.sound) then PlaySoundFromEntity(d.sound, 'Drill', PlayerPedId(), SOUNDS, true, 0) end
        SetVariableOnSound(d.sound, 'DrillState', g.posY < g.sweetMin and 0.0 or g.posY <= g.sweetMax and 0.5 or 1.0)
    end
    if not d.debris then
        UseParticleFxAsset(PTFX)
        d.debris = StartNetworkedParticleFxLoopedOnEntity('scr_drill_debris', obj, FX_OFFSET.x, FX_OFFSET.y, FX_OFFSET.z,
                                                          FX_ROT.x, FX_ROT.y, FX_ROT.z, 1.0, false, false, false)
        SetParticleFxLoopedEvolution(d.debris, 'power', 0.0, false)
    else
        SetParticleFxLoopedEvolution(d.debris, 'power', g.inSweet and g.power or 0.0, false)
    end
    if not d.overheat then
        UseParticleFxAsset(PTFX)
        d.overheat = StartNetworkedParticleFxLoopedOnEntity('scr_drill_overheat', obj, FX_OFFSET.x, FX_OFFSET.y, FX_OFFSET.z,
                                                            FX_ROT.x, FX_ROT.y, FX_ROT.z, 1.0, false, false, false)
        SetParticleFxLoopedEvolution(d.overheat, 'heat', 0.0, false)
    else
        SetParticleFxLoopedEvolution(d.overheat, 'heat', g.posY > g.sweetMax and g.power > 0.0 and g.heat or 0.0, false)
    end
end

local function burst(entity, offset)
    UseParticleFxAsset(PTFX)
    StartNetworkedParticleFxNonLoopedOnEntity('scr_drill_out', entity, offset.x, offset.y, offset.z, FX_ROT.x, FX_ROT.y, FX_ROT.z, 1.0,
                                              false, false, false)
end

local function run(d)
    local ped = PlayerPedId()
    local obj = d.object
    d.began, d.jams, d.gaps = GetGameTimer(), 0, 0
    M.hideBars = true
    LocalPlayer.state:set('invBusy', true, true)
    StartAudioScene(AUDIO_SCENE)
    d.sound = GetSoundId()

    -- Their WAITING_FOR_ASSETS: load, then walk to where the intro starts.
    d.stage = 'assets'
    local ok, movie = loadAssets()
    d.movie = movie
    if not ok or not alive(d) then return cleanup(d, false) end
    local node = GetOffsetFromEntityInWorldCoords(obj, SCENE_NODE.x, SCENE_NODE.y, SCENE_NODE.z)
    local rot = GetEntityHeading(obj)
    local goTo = GetAnimInitialOffsetPosition(DICT, 'intro', node.x, node.y, node.z, 0.0, 0.0, rot, 0.0, 2)
    local startRot = GetAnimInitialOffsetRotation(DICT, 'intro', node.x, node.y, node.z, 0.0, 0.0, rot, 0.0, 2)
    local found, groundZ = GetGroundZFor_3dCoord(goTo.x, goTo.y, goTo.z + 0.5, false)
    if found then goTo = vec3(goTo.x, goTo.y, groundZ) end
    d.weapon = GetSelectedPedWeapon(ped)
    ClearPedTasks(ped)
    d.stage = 'walk'
    if #(GetEntityCoords(ped) - (goTo + vec3(0.0, 0.0, 1.0))) >= 0.9 then
        SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
        TaskFollowNavMeshToCoord(ped, goTo.x, goTo.y, goTo.z, 1.0, 20000, 0.1, 512, rot)
        local t0 = GetGameTimer()
        while GetGameTimer() - t0 < 6000 do
            if not frame(d) then return cleanup(d, false) end
            local off = math.abs(GetEntityHeading(ped) - startRot.z)
            if off > 180.0 then off = 360.0 - off end
            local arrived = #(GetEntityCoords(ped) - (goTo + vec3(0.0, 0.0, 1.0))) < 0.2 and off < 10.0
            if arrived or (GetGameTimer() - t0 > 500 and GetScriptTaskStatus(ped, 0x15D3A79D) ~= 1) then break end
        end
    else
        SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
    end

    -- Their STARTING_INTRO: the drill in the hand and the bag (both unseen yet), the drilling move network on the
    -- player, the bag's intro and the intro camera as a synchronised scene.
    d.stage = 'intro'
    local here = GetEntityCoords(ped)
    d.drill = prop(MODEL.drill, here, false)
    AttachEntityToEntity(d.drill, ped, GetPedBoneIndex(ped, BONE_R_HAND), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
    d.bag = prop(MODEL.bag, here, false)
    TaskMoveNetworkAdvancedByName(ped, 'minigame_drilling', node.x, node.y, node.z, 0.0, 0.0, rot, 2, 0.5, false, DICT, 4)
    ForcePedAiAndAnimationUpdate(ped, false, true)
    FreezeEntityPosition(ped, true)
    FreezeEntityPosition(d.bag, false)
    d.scene = NetworkCreateSynchronisedScene(node.x, node.y, node.z, 0.0, 0.0, rot, 2, true, false, 1.0, 0.0, 1.0)
    NetworkAddEntityToSynchronisedScene(d.bag, d.scene, DICT, 'bag_intro_no_armour', INSTANT_IN, WALK_OUT, 0)
    NetworkAddSynchronisedSceneCamera(d.scene, DICT, 'intro_cam')
    NetworkForceLocalUseOfSyncedSceneCamera(d.scene)
    NetworkStartSynchronisedScene(d.scene)
    SetEntityProofs(ped, false, true, true, false, true, false, false, true)

    -- Their REMOVE_BAG and WAITING_FOR_INTRO: the bag shows once the scene runs, the drill a third of the way in.
    local t0, bagOff, introDone = GetGameTimer(), false, false
    local inactiveSince
    while true do
        if not frame(d) then return cleanup(d, false) end
        hideHud(true)
        local running, phase = sceneRunning(d.scene)
        if not bagOff and (running or GetGameTimer() - t0 > 500) then
            bagOff = true
            ClearAreaOfProjectiles(here.x, here.y, here.z, 3.0, 0)
            SetPedCurrentWeaponVisible(ped, false, false, false, false)
            intoRoom(extra(d.i, 'wall'), ped)
            intoRoom(extra(d.i, 'door'), ped)
            M.bag.off(ped)
        end
        if bagOff then
            if not d.hole then
                d.hole = prop(MODEL.hole, here - vec3(0.0, 0.0, 5.0), true)
                intoRoom(d.hole, ped)
            end
            if running then
                SetEntityVisible(d.bag, true, false)
                if phase >= 0.36 then SetEntityVisible(d.drill, true, false) end
            end
            local active = IsTaskMoveNetworkActive(ped)
            if (active and GetTaskMoveNetworkEvent(ped, 'IntroFinished')) or GetGameTimer() - t0 > 12000 then introDone = true end
            if introDone and active and transition(ped, 'Cutting') then break end
            -- Knocked out of the move network: their failsafe, the game ends and can be started again.
            if not active then
                inactiveSince = inactiveSince or GetGameTimer()
                if GetGameTimer() - inactiveSince > 500 then return cleanup(d, false) end
            else
                inactiveSince = nil
            end
        end
    end
    SetEntityVisible(d.bag, true, false)
    SetEntityVisible(d.drill, true, false)
    NetworkStopSynchronisedScene(d.scene)
    d.scene = nil
    PlayEntityAnim(d.bag, 'bag_straight_idle_no_armour', DICT, INSTANT_IN, true, false, false, 0.0, 0)
    ForceEntityAiAndAnimationUpdate(d.bag)
    d.cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    d.camFrom = GetOffsetFromEntityInWorldCoords(ped, CAM_FROM.x, CAM_FROM.y, CAM_FROM.z)
    d.camAt = GetOffsetFromEntityInWorldCoords(ped, CAM_AT.x, CAM_AT.y, CAM_AT.z)
    d.camShake, d.camRot, d.camRotTo, d.camHigh, d.camHighTo = 0.1, 0.0, 0.0, 0.0, 0.0
    SetCamCoord(d.cam, d.camFrom.x, d.camFrom.y, d.camFrom.z)
    PointCamAtCoord(d.cam, d.camAt.x, d.camAt.y, d.camAt.z)
    SetCamFov(d.cam, CAM_FOV)
    ShakeCam(d.cam, 'HAND_SHAKE', d.camShake)
    SetUseHiDof()
    SetCamDofPlanes(d.cam, 0.0, 0.0, 1.645, 2.070)
    RenderScriptCams(true, false, 0, true, false)
    SwitchToInputMappingScheme('MP DRILL MINIGAME')        -- the PC keys of their drill (the mouse pushes, its button drills)
    d.scheme = true

    -- Their DRILLING (and MESSED_UP): the game itself.
    d.stage = 'drilling'
    d.game = newGame()
    local g = d.game
    local bitSpeed, lastFrame, jammedAt, failDone = 0.0, GetGameTimer(), nil, false
    while true do
        if not frame(d) then return cleanup(d, false) end
        local now = GetGameTimer()
        local dt = math.min(0.1, (now - lastFrame) / 1000.0)
        if now - lastFrame > 150 then d.gaps = d.gaps + 1 end
        lastFrame = now
        local safe = not IsPauseMenuActive() and IsScreenFadedIn()
        step(g, dt, safe)
        drawHud(d)
        updateCam(d, dt)
        local active = IsTaskMoveNetworkActive(ped)
        if not active then return cleanup(d, false) end
        if not jammedAt then
            bitSpeed = bitSpeed + (g.power - bitSpeed) * 0.8
            bitAnim(d, bitSpeed)
            SetTaskMoveNetworkSignalFloat(ped, 'z_axis', g.forward + g.forwardExtra)
            SetTaskMoveNetworkSignalFloat(ped, 'drill_force', 1.0 - g.animPower)
            local door = extra(d.i, 'door')
            if door and d.hole and not IsEntityAttached(d.hole) and g.progress > START_POINT then
                FreezeEntityPosition(d.hole, false)
                AttachEntityToEntity(d.hole, door, 0, HOLE_ON_DOOR.x, HOLE_ON_DOOR.y, HOLE_ON_DOOR.z, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
            end
            control(door)
            fx(d)
            if g.complete then
                if IsTaskMoveNetworkReadyForTransition(ped) then break end
            elseif g.messedUp then
                -- Their jam: the fail animation, then back to cutting where the hole is.
                if transition(ped, 'LeftFailure') then
                    burst(obj, FX_OFFSET)
                    PlaySoundFromEntity(-1, 'Drill_Jam', ped, SOUNDS, true, 20)
                    stopFx(d)
                    jammedAt, bitSpeed = now, 1.0
                    d.jams = d.jams + 1
                end
            else
                help('MC_DRILL_3', 'Use ~INPUT_SCRIPT_RT~ to drill, ~INPUT_SCRIPT_LEFT_AXIS_Y~ to push. Too hard overheats it.')
            end
        else
            help('MC_DRILL_4', 'The drill has overheated. Let go of ~INPUT_SCRIPT_RT~ to cool it quicker.')
            bitSpeed = bitSpeed * 0.85
            bitAnim(d, bitSpeed)
            if GetTaskMoveNetworkEvent(ped, 'LeftFailFinish') or now - jammedAt > 6000 then failDone = true end
            if failDone and transition(ped, 'Cutting') then
                restart(g)
                jammedAt, failDone = nil, false
            end
        end
    end

    -- Their outro: the box comes out of the wall and goes into the bag, on their camera.
    d.stage = 'outro'
    local door = extra(d.i, 'door')
    d.box = prop(MODEL.box, GetEntityCoords(obj) - vec3(0.0, 0.0, 3.0), true)
    local objRot = GetEntityRotation(obj, 2)
    SetEntityRotation(d.box, objRot.x, objRot.y, objRot.z, 2, true)
    intoRoom(d.box, ped)
    if IsEntityAttached(d.bag) then DetachEntity(d.bag, false, false) end
    d.scene = NetworkCreateSynchronisedScene(node.x, node.y, node.z, 0.0, 0.0, rot, 2, true, false, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, d.scene, DICT, 'outro', INSTANT_IN, NORMAL_OUT, OUTRO_FLAGS, 16, INSTANT_IN, 0)
    NetworkAddEntityToSynchronisedScene(d.bag, d.scene, DICT, 'bag_outro_no_armour', INSTANT_IN, NORMAL_OUT, 0)
    NetworkAddEntityToSynchronisedScene(d.box, d.scene, DICT, 'safety_boxoutro', INSTANT_IN, NORMAL_OUT, 0)
    if door and control(door) then
        FreezeEntityPosition(door, false)
        NetworkAddEntityToSynchronisedScene(door, d.scene, DICT, 'outro_door', INSTANT_IN, NORMAL_OUT, 0)
    end
    NetworkAddSynchronisedSceneCamera(d.scene, DICT, 'outro_cam')
    NetworkForceLocalUseOfSyncedSceneCamera(d.scene)
    NetworkStartSynchronisedScene(d.scene)
    if door then burst(door, vec3(0.25, 0.0, 0.0)) else burst(obj, FX_OFFSET) end
    stopCam(d)
    stopFx(d)
    t0, bitSpeed = GetGameTimer(), 1.0
    while true do
        if not frame(d) then return cleanup(d, false) end
        hideHud(true)
        bitSpeed = bitSpeed * 0.75
        bitAnim(d, bitSpeed)
        local running, phase = sceneRunning(d.scene)
        if running then
            if phase >= 0.38 then delete(d, 'drill') end
            if phase >= 0.68 and d.box then SetEntityVisible(d.box, false, false) end
        end
        if (running and phase >= 0.9) or GetGameTimer() - t0 > 12000 then break end
    end
    TriggerServerEvent('pd_mission:server:work', d.i, 'done', 'objects')
    cleanup(d, true)
    TaskTurnPedToFaceCoord(ped, GetOffsetFromEntityInWorldCoords(ped, 4.0, 0.0, 0.0), 2000)
end

-- ---- the offer -------------------------------------------------------------------------------------------------

--- Called every frame by client/tasks.lua while this team's rule has a drilling object the player could reach.
function Drill.tick(ped, ob, obj)
    if D then return end
    local busy = M.state.working and M.state.working['objects' .. ob.i]
    if busy and busy ~= GetPlayerServerId(PlayerId()) then return end
    if asked then
        if GetGameTimer() - asked.at > 3000 then asked = nil end
        return
    end
    if IsPedInAnyVehicle(ped, false) or IsEntityDead(ped) or not IsGameplayCamRendering() or not IsScreenFadedIn() then return end
    local at = GetOffsetFromEntityGivenWorldCoords(obj, GetEntityCoords(ped))
    if at.y > FRONT_NEAR + 0.3 or at.y < FRONT_FAR or math.abs(at.x) > 2.5 or math.abs(at.z) > 2.0 then return end
    help('MC_DRILL_1', 'Press ~INPUT_CONTEXT~ to begin drilling.')
    if IsControlJustPressed(0, INPUT_CONTEXT) then
        asked = { i = ob.i, at = GetGameTimer() }
        TriggerServerEvent('pd_mission:server:work', ob.i, 'start', 'objects')
    end
end

RegisterNetEvent('pd_mission:client:work', function(kind, i, ok)
    if kind ~= 'objects' or not asked or asked.i ~= i then return end
    asked = nil
    local obj = M.entity('objects', i)
    if not ok or D or not obj then
        if ok then TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
        return
    end
    D = { i = i, object = obj, stage = 'start' }
    local d = D
    CreateThread(function()
        run(d)
        if not last.passed then TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
    end)
end)

-- The run ends: the bag from before the drill goes back on.
-- A retry too (the drill may be ahead again), and a respawn after dying at it.
local bagAttempt
local function putBagBack()
    if bagBefore and DoesEntityExist(PlayerPedId()) then
        SetPedComponentVariation(PlayerPedId(), BAG_SLOT, bagBefore[1], bagBefore[2], 0)
    end
    bagBefore, bagKept = nil, false
end
AddEventHandler('pd_core:client:respawned', function()
    if M.state and bagBefore and not D and not bagKept then putBagBack() end
end)

CreateThread(function()
    while true do
        Wait(500)
        local attempt = M.state and ('%s:%s'):format(M.state.sid, M.state.attempt or 1)
        if attempt and attempt ~= bagAttempt then
            bagAttempt = attempt
            if not D then putBagBack() end
        end
        if not M.state and bagBefore then
            putBagBack()
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if D then cleanup(D, false) end
    if bagBefore and DoesEntityExist(PlayerPedId()) then SetPedComponentVariation(PlayerPedId(), BAG_SLOT, bagBefore[1], bagBefore[2], 0) end
end)

exports('devDrill', function(set)
    if set and D and D.game then                      -- dev: the hole's depth, the heat, or the drill held right by itself
        if set.progress then D.game.progress = set.progress + 0.0 end
        if set.heat then D.game.heat = set.heat + 0.0 end
        if set.auto ~= nil then D.game.auto = set.auto and true or nil end
    end
    local g = D and D.game
    return { on = D ~= nil, stage = D and D.stage, minMs = MIN_MS, last = last,
             game = g and { progress = g.progress, heat = g.heat, power = g.power, posY = g.posY, pin = g.pin, sweetMin = g.sweetMin,
                            sweetMax = g.sweetMax, messedUp = g.messedUp, inSweet = g.inSweet } or nil }
end)
