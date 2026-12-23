-- The Pacific Standard's cash trolleys (their PROCESS_CASH_GRAB): the player puts the bag down beside one and grabs
-- pile after pile, faster the faster they tap, stopping when they like; the trolley keeps what is left of it. What is
-- grabbed is the crew's take, on everyone's HUD from then on, and whoever has carried money drops some of it when they
-- are hit (their DROP_MONEY_IF_HIT_EVERY). The server counts it all (server/cash.lua).

local Grab = {}
M.games = M.games or {}
M.games.CASH_GRAB = Grab

local DICT, HEELS_DICT = 'anim@heists@ornate_bank@grab_cash', 'anim@heists@ornate_bank@grab_cash_heels'
local TROLLEY_CLIP = 'cart_cash_dissapear'                 -- (their spelling, as is bag_inro_no_armour's)
local CLIPS = { 'intro', 'grab_idle', 'grab', 'exit' }
local MODEL = { bag = joaat('hei_p_m_bag_var22_arm_s'), pile = joaat('hei_prop_heist_cash_pile') }
local AREA_FROM, AREA_TO, AREA_WIDE = vec3(0.0, 0.0, -0.45), vec3(0.0, 1.3, 1.5), 1.75
local PILES = 45
local PED_FLAGS, TROLLEY_FLAGS = 4 | 1 | 8, 1              -- don't interrupt, physics, a cut short scene stops
local BONE_L_HAND = 60309
local ARMOUR_SLOT = 9
local SCENE, BANK = 'DLC_HEIST_MINIGAME_PAC_CASH_GRAB_SCENE', 'DLC_MPHEIST/HEIST_STASH_SWAG'
local SOUNDS = 'DLC_HEISTS_GENERAL_FRONTEND_SOUNDS'
local UNARMED = joaat('WEAPON_UNARMED')
local PERFORMING = 1
local INPUT_CONTEXT, ACCEPT, CANCEL, CURSOR_ACCEPT, CURSOR_CANCEL = 51, 201, 202, 237, 238
local LEFT_X, LEFT_Y = 218, 219
-- The camera: from one side of the trolley to the other in 2 s, always at a point of it; the left stick moves it a little.
local CAM = { from = vec3(0.6902, 0.0902, 0.895), to = vec3(0.3845, -0.4765, 0.725), look = vec3(-0.5548, 0.75, 0.4),
              rotFrom = vec3(-14.7232, 0.0033, -118.3009), rotTo = vec3(2.898, 0.0, 52.4134), fov = 55.6419, ms = 2000 }
local TURN, TURN_MAX, RISE, RISE_MIN, RISE_MAX = 20.0, 9.0, 1.0, -0.1, 0.5
local DECEL = 3
-- How much a tap adds to the speed and how much of it goes in a second, by the trolley's difficulty.
local TAP = { easy = { 0.1, 0.3 }, medium = { 0.09, 0.375 }, hard = { 0.08, 0.405 } }
local SLOWEST, FASTEST = 0.75, 1.5

local G                                                    -- the trolley this player is at
local asked, saidNear
local last = {}

local function help(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local function clamp(x, a, b) return math.max(a, math.min(b, x)) end

local function towards(x, to, step)
    if math.abs(to - x) <= step then return to end
    return x + (to > x and step or -step)
end

-- ---- the scenes ---------------------------------------------------------------------------------------------------

local function phaseOf(scene)
    local id = scene and NetworkGetLocalSceneFromNetworkId(scene) or -1
    if id == -1 or not IsSynchronizedSceneRunning(id) then return nil, nil end
    return GetSynchronizedScenePhase(id), id
end

local function newScene(obj, hold, loop, phase, rate)
    local at, rot = GetEntityCoords(obj), GetEntityRotation(obj, 2)
    return NetworkCreateSynchronisedScene(at.x, at.y, at.z, rot.x, rot.y, rot.z, 2, hold, loop, 1.0, phase + 0.0, rate + 0.0)
end

local function addTrolley(obj, scene, dict)
    NetworkAddEntityToSynchronisedScene(obj, scene, dict, TROLLEY_CLIP, 1000.0, -4.0, TROLLEY_FLAGS)
    ForceEntityAiAndAnimationUpdate(obj)
end

--- The trolley as it is with this many piles gone: held there by a scene that doesn't move.
local function holdTrolley(obj, dict, phase)
    local scene = newScene(obj, true, false, phase, 0.0)
    addTrolley(obj, scene, dict)
    NetworkStartSynchronisedScene(scene)
    return scene
end

local function phaseAt(piles)
    local phases = M.mission.cashGrab.phases
    return piles > 0 and phases[math.min(piles, #phases)] or 0.0
end

local function pilesGone(i)
    local cash = M.state and M.state.cash
    return cash and cash.piles[tostring(i)] or 0
end

--- The bag's clip that goes with the ped's: another over body armour, and a woman in flat shoes has her own.
local function bagClip(ped, name, heels)
    local bare = GetPedDrawableVariation(ped, ARMOUR_SLOT) == 0
    local clip = 'bag_' .. (name == 'intro' and bare and 'inro' or name) .. (bare and '_no_armour' or '')
    if not heels and GetEntityModel(ped) == joaat('mp_f_freemode_01') then clip = clip .. '_female' end
    return clip
end

--- Start one of the player's clips: with the trolley in the same scene while grabbing, else held by one of its own.
local function start(d, name)
    local ped, obj = PlayerPedId(), d.object
    local grabbing = name == 'grab'
    if grabbing then
        d.scene = newScene(obj, true, false, d.phase, 1.0)
        d.trolley = d.scene
    else
        d.trolley = holdTrolley(obj, d.dict, d.phase)
        d.scene = newScene(obj, name ~= 'grab_idle', name == 'grab_idle', 0.0, name == 'exit' and 1.25 or 1.0)
    end
    if d.bag and DoesEntityExist(d.bag) then
        NetworkAddEntityToSynchronisedScene(d.bag, d.scene, d.dict, bagClip(ped, name, d.heels), 1000.0, -1000.0, 0)
        ForceEntityAiAndAnimationUpdate(d.bag)
    end
    local into, out = 4.0, -1.5
    if name == 'intro' then into, out = 1.5, -8.0 elseif name == 'grab_idle' then into, out = 2.0, -8.0 elseif grabbing then out = -4.0 end
    NetworkAddPedToSynchronisedScene(ped, d.scene, d.dict, name, into, out, PED_FLAGS, 16, name == 'intro' and 1.5 or 1000.0, 0)
    ForcePedAiAndAnimationUpdate(ped, false, true)
    if grabbing then addTrolley(obj, d.scene, d.dict) end
    NetworkStartSynchronisedScene(d.scene)
    d.stage, d.clip, d.startedAt = name, name, GetGameTimer()
end

--- How far the player's clip is. One that was cut short (a hit, the scene lost) is started again, as theirs is.
local function playing(d)
    local phase, id = phaseOf(d.scene)
    local ok = phase and IsEntityPlayingAnim(PlayerPedId(), d.dict, d.clip, 3)
    if ok then
        d.lostAt = nil
        return phase, id
    end
    local now = GetGameTimer()
    d.lostAt = d.lostAt or now
    if now - d.lostAt > 400 and now - d.startedAt > 600 then
        d.restarts, d.lostAt = (d.restarts or 0) + 1, nil
        if d.clip == 'grab' then d.phase = phaseAt(d.piles) end
        start(d, d.clip)
    end
    return phase, id
end

-- ---- the props ----------------------------------------------------------------------------------------------------

local function load(dict)
    local deadline = GetGameTimer() + 8000
    RequestAnimDict(dict)
    for _, m in pairs(MODEL) do RequestModel(m) end
    while GetGameTimer() < deadline do
        local ready = HasAnimDictLoaded(dict)
        for _, m in pairs(MODEL) do ready = ready and HasModelLoaded(m) end
        if ready then return true end
        Wait(0)
    end
    return false
end

local function free(dict)
    RemoveAnimDict(dict)
    for _, m in pairs(MODEL) do SetModelAsNoLongerNeeded(m) end
end

local function prop(model, at, ped)
    local o = CreateObject(model, at.x, at.y, at.z, true, true, false)
    SetEntityCollision(o, false, false)
    SetEntityInvincible(o, true)
    SetEntityVisible(o, false, false)
    local interior, room = GetInteriorFromEntity(ped), GetRoomKeyFromEntity(ped)
    if interior ~= 0 and room ~= 0 then ForceRoomForEntity(o, interior, room) end
    return o
end

local function delete(d, name)
    local o = d[name]
    if o and DoesEntityExist(o) then
        if IsEntityAttached(o) then DetachEntity(o, false, false) end
        DeleteEntity(o)
    end
    d[name] = nil
end

-- ---- the camera ---------------------------------------------------------------------------------------------------

local function openCamera(d)
    local obj = d.object
    local from, to = GetOffsetFromEntityInWorldCoords(obj, CAM.from.x, CAM.from.y, CAM.from.z), GetOffsetFromEntityInWorldCoords(obj, CAM.to.x, CAM.to.y, CAM.to.z)
    d.cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', from.x, from.y, from.z, CAM.rotFrom.x, CAM.rotFrom.y, CAM.rotFrom.z, CAM.fov, true, 2)
    SetCamParams(d.cam, to.x, to.y, to.z, CAM.rotTo.x, CAM.rotTo.y, CAM.rotTo.z, CAM.fov, CAM.ms, DECEL, DECEL, 2)
    PointCamAtEntity(d.cam, obj, CAM.look.x, CAM.look.y, CAM.look.z, true)
    ShakeCam(d.cam, 'HAND_SHAKE', 0.1)
    d.camPoint = GetOffsetFromEntityInWorldCoords(obj, CAM.look.x, CAM.look.y, CAM.look.z)
    d.camArm = to - d.camPoint
    d.turn, d.turnTo, d.rise, d.riseTo = 0.0, 0.0, 0.0, 0.0
    M.hideRadar = true
    RenderScriptCams(true, false, 0, true, false)
end

local function moveCamera(d)
    if not d.cam then return end
    local dt = GetFrameTime()
    local ease = 1.0 - 0.5 ^ (dt * 30.0)                   -- (theirs: half the way each frame, at their 30 a second)
    d.turnTo = clamp(d.turnTo + GetDisabledControlNormal(2, LEFT_X) * TURN * dt, -TURN_MAX, TURN_MAX)
    d.riseTo = clamp(d.riseTo - GetDisabledControlNormal(2, LEFT_Y) * RISE * dt, RISE_MIN, RISE_MAX)
    d.turn, d.rise = d.turn + (d.turnTo - d.turn) * ease, d.rise + (d.riseTo - d.rise) * ease
    local a = math.rad(d.turn)
    local x, y = d.camArm.x * math.cos(a) - d.camArm.y * math.sin(a), d.camArm.x * math.sin(a) + d.camArm.y * math.cos(a)
    SetCamCoord(d.cam, d.camPoint.x + x, d.camPoint.y + y, d.camPoint.z + d.camArm.z + d.rise)
end

local function closeCamera(d)
    M.hideRadar = nil
    if not d.cam then return end
    SetGameplayCamRelativePitch(0.0, 1.0)
    SetGameplayCamRelativeHeading(0.0)
    RenderScriptCams(false, false, 0, true, false)
    DestroyCam(d.cam, false)
    d.cam = nil
end

-- ---- the end, and the sequence ------------------------------------------------------------------------------------

local function cleanup(d, done)
    local ped = PlayerPedId()
    closeCamera(d)
    StopAudioScene(SCENE)
    ReleaseNamedScriptAudioBank(BANK)
    -- (left half way: the trolley stays as it is, not running on by itself)
    if d.clip == 'grab' and DoesEntityExist(d.object) and NetworkHasControlOfEntity(d.object) then holdTrolley(d.object, d.dict, phaseAt(d.piles)) end
    delete(d, 'pile')
    delete(d, 'bag')
    free(d.dict)
    if not IsEntityDead(ped) then
        ClearPedTasks(ped)
        TaskClearLookAt(ped)
        if d.bagOff then M.bag.on(ped) end
        if d.weapon and d.weapon ~= UNARMED and HasPedGotWeapon(ped, d.weapon, false) then SetCurrentPedWeapon(ped, d.weapon, true) end
    end
    SetPedCanLegIk(ped, true)
    SetEntityProofs(ped, false, false, false, false, false, false, false, false)
    LocalPlayer.state:set('invBusy', false, true)
    last = { i = d.i, done = done == true, stage = d.stage, piles = d.piles, ms = GetGameTimer() - d.began, restarts = d.restarts or 0, missed = d.missed or 0 }
    if G == d then G = nil end
end

local function running(d)
    local s = M.state
    return s and s.phase == 'running' and s.attempt == d.attempt and DoesEntityExist(d.object)
end

--- One frame at the trolley: nothing but the grabbing and the camera is the player's.
local function frame(d)
    Wait(0)
    if not running(d) or IsEntityDead(PlayerPedId()) then return false end
    DisableAllControlActions(0)
    for _, c in ipairs({ 245, 249 }) do EnableControlAction(0, c, true) end               -- the chat, the voice
    if not d.cam then EnableControlAction(0, 1, true) EnableControlAction(0, 2, true) end
    DisablePlayerFiring(PlayerId(), true)
    if GetResourceState('pd_phone') == 'started' then exports.pd_phone:disableThisFrame() end
    if d.cam then
        if d.stage ~= 'exit' then help(IsUsingKeyboard(2) and 'MC_GRAB_3_MK' or 'MC_GRAB_3') end
        if d.stage ~= 'intro' then moveCamera(d) end
    end
    return true
end

local function pressed(keys, pad)
    if IsPauseMenuActive() then return false end
    return IsDisabledControlJustPressed(2, IsUsingKeyboard(2) and keys or pad)
end

local function whereToStart(d)
    local at, rot = GetEntityCoords(d.object), GetEntityRotation(d.object, 2)
    return GetAnimInitialOffsetPosition(d.dict, 'intro', at.x, at.y, at.z, rot.x, rot.y, rot.z, 0.0, 2),
           GetAnimInitialOffsetRotation(d.dict, 'intro', at.x, at.y, at.z, rot.x, rot.y, rot.z, 0.0, 2).z
end

local function atStart(ped, to, heading)
    local off = math.abs(GetEntityHeading(ped) - heading) % 360.0
    return #(GetEntityCoords(ped) - to) < 0.315 and math.min(off, 360.0 - off) < 120.0
end

--- One pile after another, until the player stops tapping or says stop, or the trolley is empty: 'idle' or 'exit'.
local function grab(d)
    local tap = TAP[M.mission.objects[d.i + 1].grabDifficulty] or TAP.medium
    local speed, most, stopped, shown = 1.0, 1.0, false, false
    start(d, 'grab')
    while true do
        if not frame(d) then return nil end
        local ped = PlayerPedId()
        local phase, id = playing(d)
        local dt = GetFrameTime()
        if pressed(CURSOR_ACCEPT, ACCEPT) then most = clamp(most + tap[1], SLOWEST, FASTEST) end
        most = clamp(most - tap[2] * dt, SLOWEST, FASTEST)
        speed = clamp(towards(speed, most, 0.6 * dt), SLOWEST, FASTEST)
        if pressed(CURSOR_CANCEL, CANCEL) then stopped = true end
        if phase then
            SetSynchronizedSceneRate(id, speed)
            d.phase, d.speed = phase, speed
        end
        if not shown and HasAnimEventFired(ped, joaat('CASH_APPEAR')) then
            shown = true
            SetEntityVisible(d.pile, true, false)
        end
        local bagged = shown and HasAnimEventFired(ped, joaat('RELEASE_CASH_DESTROY'))
        if not bagged and phase and phase > phaseAt(d.piles + 1) + 0.004 or phase and phase >= 1.0 and d.piles < PILES then
            bagged, d.missed = true, (d.missed or 0) + 1   -- (its event was lost between two frames)
        end
        if bagged then
            shown = false
            SetEntityVisible(d.pile, false, false)
            d.piles = d.piles + 1
            TriggerServerEvent('pd_mission:server:work', d.i, 'pile', 'objects')
            if d.piles >= PILES then
                d.phase = 0.99
                return 'exit'
            end
            if speed < 1.0 or stopped then
                d.phase = phase or phaseAt(d.piles)
                return 'idle'
            end
        end
    end
end

local function run(d)
    local ped = PlayerPedId()
    d.began, d.attempt, d.stage = GetGameTimer(), M.state.attempt, 'assets'
    d.heels = M.heels(ped)
    d.dict = d.heels and HEELS_DICT or DICT
    d.piles = pilesGone(d.i)
    d.phase = phaseAt(d.piles)
    d.weapon = GetSelectedPedWeapon(ped)
    LocalPlayer.state:set('invBusy', true, true)
    StartAudioScene(SCENE)
    if not load(d.dict) or not running(d) or IsEntityDead(ped) then return cleanup(d) end
    RequestScriptAudioBank(BANK, false)
    SetPedCanLegIk(ped, false)
    ClearPedTasks(ped)
    SetCurrentPedWeapon(ped, UNARMED, true)

    d.stage = 'walk'
    local to, heading = whereToStart(d)
    NetworkRequestControlOfEntity(d.object)
    if atStart(ped, to, heading) then
        TaskAchieveHeading(ped, heading, 0)
    else
        TaskGoStraightToCoord(ped, to.x, to.y, to.z, 1.0, 20000, heading, 0.05)
        TaskLookAtEntity(ped, d.object, 20000, 16, 2)
        local t0 = GetGameTimer()
        while GetGameTimer() - t0 < 10000 do
            if not frame(d) then return cleanup(d) end
            if GetGameTimer() - t0 > 300 and (atStart(ped, to, heading) or GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_GO_STRAIGHT_TO_COORD')) ~= PERFORMING) then break end
        end
    end
    local t0 = GetGameTimer()
    while not NetworkHasControlOfEntity(d.object) do
        if GetGameTimer() - t0 > 3000 or not frame(d) then return cleanup(d) end
        NetworkRequestControlOfEntity(d.object)
    end
    SetEntityProofs(ped, false, true, true, false, true, false, false, true)
    d.bag = prop(MODEL.bag, GetOffsetFromEntityInWorldCoords(d.object, 0.0, 0.0, -2.0), ped)
    d.pile = prop(MODEL.pile, GetEntityCoords(ped), ped)
    AttachEntityToEntity(d.pile, ped, GetPedBoneIndex(ped, BONE_L_HAND), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
    RemoveDecalsFromObject(d.object)

    TaskClearLookAt(ped)
    start(d, 'intro')
    while true do
        if not frame(d) then return cleanup(d) end
        local phase = playing(d)
        if phase then
            if phase > 0.05 and not d.cam then openCamera(d) end
            if phase > 0.34 and not d.bagOff then
                M.bag.off(ped)
                d.bagOff = true
            elseif d.bagOff == true and HaveAllStreamingRequestsCompleted(ped) then
                SetEntityVisible(d.bag, true, false)
                d.bagOff = 'seen'
            end
            if phase >= 0.99 then break end
        end
        if (d.restarts or 0) > 5 then return cleanup(d) end
    end
    if not d.bagOff then
        M.bag.off(ped)
        d.bagOff = 'seen'
    end
    SetEntityVisible(d.bag, true, false)

    local next = 'idle'
    while next == 'idle' do
        if d.piles >= PILES then break end                 -- (somebody emptied it and died over it)
        start(d, 'grab_idle')
        while true do
            if not frame(d) then return cleanup(d) end
            if playing(d) then
                if pressed(CURSOR_CANCEL, CANCEL) then next = 'exit' break end
                if pressed(CURSOR_ACCEPT, ACCEPT) then next = 'grab' break end
            end
        end
        if next == 'grab' then next = grab(d) end
        if not next then return cleanup(d) end
    end

    start(d, 'exit')
    delete(d, 'pile')
    while true do
        if not frame(d) then return cleanup(d) end
        local phase = playing(d)
        if phase and phase >= 0.7 or (d.restarts or 0) > 10 then break end
    end
    M.bag.on(ped)
    d.bagOff = nil
    t0 = GetGameTimer()
    while not HaveAllStreamingRequestsCompleted(ped) and GetGameTimer() - t0 < 2000 do
        if not frame(d) then return cleanup(d) end
    end
    SetEntityVisible(d.bag, false, false)
    closeCamera(d)
    t0 = GetGameTimer()
    while GetGameTimer() - t0 < 500 do
        if not frame(d) then return cleanup(d) end
    end
    cleanup(d, true)
end

-- ---- the offer ----------------------------------------------------------------------------------------------------

--- Called every frame by client/tasks.lua while this team's rule has a trolley to empty.
function Grab.tick(ped, ob, obj)
    if G then return end
    if asked then
        if GetGameTimer() - asked.at > 3000 then asked = nil end
        return
    end
    local busy = M.state.working and M.state.working['objects' .. ob.i]
    if busy and busy ~= M.serverId() then return end
    local dist = #(GetEntityCoords(ped) - GetEntityCoords(obj))
    if dist > 10.0 or IsEntityDead(ped) then return end
    if not M.state.cash and GetGameTimer() - (saidNear or -5000) > 5000 then
        saidNear = GetGameTimer()
        TriggerServerEvent('pd_mission:server:work', ob.i, 'near', 'objects')
    end
    if dist > 3.0 or IsPedInAnyVehicle(ped, false) or IsCutscenePlaying() or not IsScreenFadedIn() or not IsPlayerControlOn(PlayerId()) or LocalPlayer.state.invBusy then return end
    if GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen() then return end
    local a = GetOffsetFromEntityInWorldCoords(obj, AREA_FROM.x, AREA_FROM.y, AREA_FROM.z)
    local b = GetOffsetFromEntityInWorldCoords(obj, AREA_TO.x, AREA_TO.y, AREA_TO.z)
    if not IsEntityInAngledArea(ped, a.x, a.y, a.z, b.x, b.y, b.z, AREA_WIDE, false, true, 1) then return end
    if IsControlJustPressed(0, INPUT_CONTEXT) then
        asked = { i = ob.i, at = GetGameTimer() }
        TriggerServerEvent('pd_mission:server:work', ob.i, 'start', 'objects')
    else
        help('MC_GRAB_1')
    end
end

RegisterNetEvent('pd_mission:client:work', function(kind, i, ok)
    if kind ~= 'objects' or not asked or asked.i ~= i then return end
    asked = nil
    if not ok then return end
    local obj = M.entity('objects', i)
    if G or not obj then return TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
    local d = { i = i, object = obj, stage = 'start', began = GetGameTimer() }
    G = d
    CreateThread(function()
        run(d)
        TriggerServerEvent('pd_mission:server:work', i, d.piles and d.piles >= PILES and 'done' or 'stop', 'objects')
    end)
end)

-- ---- the money in the bag -----------------------------------------------------------------------------------------

local carrying                                             -- the attempt this player has grabbed money in
local redUntil = 0

RegisterNetEvent('pd_mission:client:cash', function(who, all)
    local mine = who == M.serverId()
    if mine and M.state then carrying = { sid = M.state.sid, attempt = M.state.attempt } end
    PlaySoundFrontend(-1, (mine and 'LOCAL_PLYR_CASH_COUNTER_' or 'REMOTE_PLYR_CASH_COUNTER_') .. (all and 'COMPLETE' or 'INCREASE'), SOUNDS, false)
end)

RegisterNetEvent('pd_mission:client:cashDropped', function() redUntil = GetGameTimer() + 500 end)

--- The crew's take, for the HUD (client/hud.lua), red for a moment when some of it is dropped.
function M.takeBar()
    local cash = M.state and M.state.cash
    if not cash then return nil end
    local text = tostring(cash.take):reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')
    return { label = GetLabelText('MONEY_HELD'), value = '$' .. text, red = GetGameTimer() < redUntil }
end

-- Where the bag hangs on the ped, from the pelvis: a bullet through one of these is one through the bag.
local PELVIS = 11816
local BAG_AT = {
    man = { vec3(-0.18, -0.19, -0.15), vec3(-0.13, -0.19, 0.0), vec3(-0.09, -0.17, 0.16) },
    woman = { vec3(-0.19, -0.13, -0.19), vec3(-0.13, -0.16, -0.01), vec3(-0.1, -0.16, 0.11) },
    heels = { vec3(-0.27, -0.13, -0.19), vec3(-0.22, -0.16, -0.01), vec3(-0.19, -0.16, 0.11) },        -- (and on a bike)
}
local BAG_RADIUS = 0.175
-- Grenade, grenade launcher, sticky bomb, molotov, rocket, tank shell, car, plane, bike, truck, a plane's rocket, a vehicle's bullet.
local BLASTS = { 0, 1, 2, 3, 4, 5, 7, 8, 10, 17, 32, 33 }
local HIT_EVERY = 600
local BURST = 'scr_ornate_heist'

local function atTrolley(ped)
    for _, clip in ipairs(CLIPS) do
        if IsEntityPlayingAnim(ped, DICT, clip, 3) or IsEntityPlayingAnim(ped, HEELS_DICT, clip, 3) then return true end
    end
    return false
end

local function bodyHit(ped)
    return IsEntityOnFire(ped) or HasEntityBeenDamagedByAnyPed(ped) or HasEntityBeenDamagedByAnyObject(ped) or HasEntityBeenDamagedByAnyVehicle(ped)
end

local function bagHit(ped)
    local kind = 'man'
    if IsPedOnAnyBike(ped) then kind = 'heels' elseif GetEntityModel(ped) == joaat('mp_f_freemode_01') then kind = M.heels(ped) and 'heels' or 'woman' end
    for _, o in ipairs(BAG_AT[kind]) do
        local at = GetPedBoneCoords(ped, PELVIS, o.x, o.y, o.z)
        if IsBulletInArea(at.x, at.y, at.z, BAG_RADIUS, false) then return true end
    end
    local here = GetEntityCoords(ped)
    for _, tag in ipairs(BLASTS) do
        if IsExplosionInSphere(tag, here.x, here.y, here.z, 5.0) then return true end
    end
    return GetNumberOfFiresInRange(here.x, here.y, here.z, 0.75) > 0
end

CreateThread(function()
    local at = 0
    while true do
        local s = M.state
        local mine = carrying and s and s.phase == 'running' and s.sid == carrying.sid and s.cash
        if mine and s.cash.take > s.cash.least then
            Wait(0)
            local ped = PlayerPedId()
            RequestNamedPtfxAsset(BURST)
            if not IsEntityDead(ped) and GetGameTimer() - at > HIT_EVERY and not IsCutscenePlaying() then
                local body = bodyHit(ped)
                local bag = not body and bagHit(ped)
                if body or bag then
                    ClearEntityLastDamageEntity(ped)
                    if not atTrolley(ped) and HasNamedPtfxAssetLoaded(BURST) then
                        at = GetGameTimer()
                        UseParticleFxAsset(BURST)
                        local o = IsPedOnAnyBike(ped) and vec3(0.0, -0.1, 0.2) or vec3(-0.1, -0.3, 0.0)
                        StartNetworkedParticleFxNonLoopedOnEntity('scr_heist_ornate_banknotes', ped, o.x, o.y, o.z, 0.0, 0.0, 0.0, 1.0, false, false, false)
                        TriggerServerEvent('pd_mission:server:cashHit', bag == true)
                    end
                end
            end
        else
            if carrying and not (s and s.sid == carrying.sid) then
                carrying = nil
                RemoveNamedPtfxAsset(BURST)
            end
            Wait(250)
        end
    end
end)

-- ---- a bot at a trolley -------------------------------------------------------------------------------------------

--- Where somebody stands to grab from this trolley, or nil while the animation isn't loaded.
function M.trolleySpot(obj)
    RequestAnimDict(DICT)
    if not HasAnimDictLoaded(DICT) then return nil end
    local at, heading = whereToStart({ object = obj, dict = DICT })
    return at, heading
end

--- The bot grabs away, the trolley emptying with it, for as long as `going()`; the server counts its piles
--- (server/bots.lua), and the trolley is left as that count says.
function M.botGrab(ped, obj, i, going)
    CreateThread(function()
        local t0 = GetGameTimer()
        while not NetworkHasControlOfEntity(obj) and GetGameTimer() - t0 < 3000 do
            NetworkRequestControlOfEntity(obj)
            Wait(0)
        end
        if not NetworkHasControlOfEntity(obj) then return end
        local scene = newScene(obj, true, false, phaseAt(pilesGone(i)), 1.0)
        NetworkAddPedToSynchronisedScene(ped, scene, DICT, 'grab', 4.0, -4.0, PED_FLAGS, 16, 1000.0, 0)
        addTrolley(obj, scene, DICT)
        NetworkStartSynchronisedScene(scene)
        while DoesEntityExist(obj) and DoesEntityExist(ped) and not IsEntityDead(ped) and going() do Wait(100) end
        if DoesEntityExist(obj) and NetworkHasControlOfEntity(obj) then holdTrolley(obj, DICT, phaseAt(pilesGone(i))) end
        if DoesEntityExist(ped) and not IsEntityDead(ped) and NetworkHasControlOfEntity(ped) and IsEntityPlayingAnim(ped, DICT, 'grab', 3) then ClearPedTasks(ped) end
    end)
end

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and G then cleanup(G) end
end)

exports('devCashGrab', function()
    return { on = G ~= nil, stage = G and G.stage, piles = G and G.piles, phase = G and G.phase, speed = G and G.speed, restarts = G and G.restarts or 0,
             cam = G and G.cam ~= nil, last = last, cash = M.state and M.state.cash, carrying = carrying ~= nil }
end)
