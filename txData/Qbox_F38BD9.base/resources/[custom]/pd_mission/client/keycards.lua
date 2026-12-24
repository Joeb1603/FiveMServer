-- The Humane Labs keycard readers (their PROCESS_HUMANE_SYNC_LOCK_MINI_GAME): two of the crew, one at each reader, hold
-- their cards ready and swipe them within 2.2 s of each other, or both are refused and stand ready again. The server
-- keeps the clock (server/rules.lua, swipe) and tells the team how it went. A bot at the other reader swipes a moment
-- after the player does (server/bots.lua).

local Keycards = {}
M.games = M.games or {}
M.games.HUMANE_LABS_SYNC = Keycards

local DICT, HEELS_DICT = 'anim@heists@humane_labs@finale@keycards', 'anim@heists@humane_labs@finale@keycards_heels'
local CARD = joaat('hei_prop_hei_id_bio')
local BONE_L_HAND, BONE_R_HAND = 60309, 28422
local FLOOR = 28.436001                                    -- the height their scene is played at
local DEEP, WIDE, TALL = 0.8, 0.65, 3.0                    -- the box in front of a reader
local INPUT_CONTEXT, INPUT_ACCEPT, INPUT_CANCEL, INPUT_CURSOR_CANCEL = 51, 201, 202, 238
local PERFORMING = 1
local SOUNDS, BANK = 'DLC_HEISTS_BIOLAB_FINALE_SOUNDS', 'DLC_MPHEIST/HEIST_USE_KEYPAD'
local HELD_SCENE, PASS_SCENE = 'DLC_HEIST_MINIGAME_BIOLAB_KEYCARD_SCENE', 'DLC_HEIST_BIOLAB_HEIST_KEYCARD_HACK_SCENE'

-- Their animation flags: loop, hold the last frame, not interruptible, the offset the animator gave it, kinematic
-- physics, the capsule moved with it, the weapon hidden, cut short by a hit.
local LOOP, HOLD, STAY, OFFSET, KINEMATIC, MOVER, HIDE, ABORT = 1, 2, 8, 4096, 262144, 524288, 1048576, 16777216

local K                                                    -- the reader this player is at
local asked
local sync                                                 -- the swipe under way: { ends, ms }
local last = {}

local function help(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

--- The clip's name for this side of the door (their left reader is ped a's).
local function clip(d, name) return (d.left and 'ped_a_' or 'ped_b_') .. name end

local function play(ped, d, name, flags, looped)
    d.clip = clip(d, name)
    TaskPlayAnim(ped, d.dict, d.clip, 8.0, -8.0, -1, OFFSET | HIDE | STAY | KINEMATIC | ABORT | flags, 0.0, false, false, false)
    PlayEntityAnim(d.card, d.clip .. '_keycard', d.dict, 1000.0, looped == true, looped ~= true, false, 0.0, 0)
    ForcePedAiAndAnimationUpdate(ped, false, false)
end

--- How far the ped's clip is, nil when something has cut it short.
local function progress(ped, d)
    if not IsEntityPlayingAnim(ped, d.dict, d.clip, 3) then return nil end
    return GetEntityAnimCurrentTime(ped, d.dict, d.clip)
end

local function running(d)
    local s = M.state
    return s and s.phase == 'running' and s.attempt == d.attempt and DoesEntityExist(d.object)
end

--- One frame at the reader: only the camera is the player's, and the card shows and goes as its animation says.
local function frame(d)
    Wait(0)
    local ped = PlayerPedId()
    if not running(d) or IsEntityDead(ped) then return false end
    DisableAllControlActions(0)
    for _, c in ipairs({ 0, 1, 2, 245, 249, INPUT_ACCEPT, INPUT_CANCEL, INPUT_CURSOR_CANCEL }) do EnableControlAction(0, c, true) end
    DisablePlayerFiring(PlayerId(), true)
    if GetResourceState('pd_phone') == 'started' then exports.pd_phone:disableThisFrame() end
    if d.card then
        for _, e in ipairs({ ped, d.card }) do
            if HasAnimEventFired(e, joaat('Create')) then SetEntityVisible(d.card, true, false) end
            if HasAnimEventFired(e, joaat('Delete')) then SetEntityVisible(d.card, false, false) end
        end
    end
    return true
end

--- Until the clip is `share` through; false when it was cut short (a hit) or the run is over.
local function through(d, share)
    local began = GetGameTimer()
    while true do
        if not frame(d) then return false end
        local at = progress(PlayerPedId(), d)
        if at and at >= share then return true end
        if not at and GetGameTimer() - began > 400 or GetGameTimer() - began > 10000 then return false end
    end
end

local function cleanup(d, done)
    local ped = PlayerPedId()
    StopAudioScene(HELD_SCENE)
    ReleaseNamedScriptAudioBank(BANK)
    if d.card and DoesEntityExist(d.card) then DeleteEntity(d.card) end
    d.card = nil
    if not IsEntityDead(ped) then
        ClearPedTasks(ped)
        SetPedCurrentWeaponVisible(ped, true, true, false, false)
        SetPedUsingActionMode(ped, true, -1, 'DEFAULT_ACTION')
    end
    SetEntityProofs(ped, false, false, false, false, false, false, false, false)
    RemoveAnimDict(d.dict)
    SetModelAsNoLongerNeeded(CARD)
    LocalPlayer.state:set('invBusy', false, true)
    last = { i = d.i, done = done == true, stage = d.stage, fails = d.fails, ms = GetGameTimer() - d.began }
    if K == d then K = nil end
end

local function run(d)
    local ped = PlayerPedId()
    d.began, d.attempt, d.stage, d.fails = GetGameTimer(), M.state.attempt, 'assets', 0
    d.left = M.mission.objects[d.i + 1].left == true
    d.dict = M.heels(ped) and HEELS_DICT or DICT
    LocalPlayer.state:set('invBusy', true, true)
    RequestAnimDict(d.dict)
    RequestModel(CARD)
    while not (HasAnimDictLoaded(d.dict) and HasModelLoaded(CARD)) do
        if GetGameTimer() - d.began > 8000 or not frame(d) then return cleanup(d) end
    end
    SetPedUsingActionMode(ped, false, -1, 'DEFAULT_ACTION')
    StartAudioScene(HELD_SCENE)
    SetEntityProofs(ped, false, true, true, false, true, false, false, true)

    d.stage = 'walk'
    local at, rot = GetEntityCoords(d.object), GetEntityRotation(d.object, 2)
    local heading = GetEntityHeading(d.object)
    local to = GetAnimInitialOffsetPosition(d.dict, clip(d, 'enter'), at.x, at.y, at.z, 0.0, 0.0, heading, 0.0, 2)
    local function away() local p = GetEntityCoords(PlayerPedId()) return #(vector2(p.x, p.y) - vector2(to.x, to.y)) end
    if away() > 0.1 then
        TaskFollowNavMeshToCoord(ped, to.x, to.y, to.z, 2.0, 4000, 0.1, 512, heading)
        local t0 = GetGameTimer()
        while GetGameTimer() - t0 < 6000 do
            if not frame(d) then return cleanup(d) end
            if GetGameTimer() - t0 > 300 and GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_FOLLOW_NAV_MESH_TO_COORD')) ~= PERFORMING then break end
        end
    end
    TaskLookAtEntity(ped, d.object, 2000, 2, 2)
    SetPedCurrentWeaponVisible(ped, false, true, false, false)
    RequestScriptAudioBank(BANK, false)

    d.stage = 'enter'
    local p = GetEntityCoords(ped)
    d.card = CreateObject(CARD, p.x, p.y, p.z, true, true, false)
    SetEntityCollision(d.card, false, false)
    SetEntityInvincible(d.card, true)
    AttachEntityToEntity(d.card, ped, GetPedBoneIndex(ped, d.left and BONE_L_HAND or BONE_R_HAND), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
        false, false, false, false, 2, true)
    d.clip = clip(d, 'enter')
    TaskPlayAnimAdvanced(ped, d.dict, d.clip, at.x, at.y, FLOOR, rot.x, rot.y, rot.z, 4.0, -8.0, -1, OFFSET | STAY | HOLD | MOVER | HIDE, 0.0, 2, 0)
    PlayEntityAnim(d.card, d.clip .. '_keycard', d.dict, 8.0, false, true, false, 0.0, 0)
    ForcePedAiAndAnimationUpdate(ped, false, false)
    if not through(d, 0.99) then return cleanup(d) end

    while true do
        -- Ready, the card at the slot, until the player swipes or steps away.
        d.stage, d.result = 'ready', nil
        play(ped, d, 'enter_loop', LOOP, true)
        local since = GetGameTimer()
        while true do
            if not frame(d) then return cleanup(d) end
            if not progress(ped, d) and GetGameTimer() - since > 400 then return cleanup(d) end
            if IsControlJustPressed(0, INPUT_CANCEL) or IsControlJustPressed(0, INPUT_CURSOR_CANCEL) then
                d.stage = 'exit'
                play(ped, d, 'exit', HOLD)
                through(d, 0.99)
                return cleanup(d)
            end
            if IsControlJustPressed(0, INPUT_ACCEPT) then break end
            help('H2_HSL')
        end
        d.stage = 'swipe'
        play(ped, d, 'intro_b', HOLD)
        if not through(d, 0.99) then return cleanup(d) end
        play(ped, d, 'loop', HOLD)
        TriggerServerEvent('pd_mission:server:work', d.i, 'swipe', 'objects')
        since = GetGameTimer()
        while not d.result do
            if not frame(d) then return cleanup(d) end
            if not progress(ped, d) and GetGameTimer() - since > 400 then return cleanup(d) end
            if GetGameTimer() - since > 8000 then d.result = 'fail' end
        end
        if d.result == 'pass' then
            d.stage = 'pass'
            if d.first then PlaySoundFromEntity(-1, 'Keycard_Success', d.object, SOUNDS, true, 10) end
            play(ped, d, 'pass', HOLD)
            local t0 = GetGameTimer()
            while GetGameTimer() - t0 < 6000 do
                if not frame(d) then break end
                local share = progress(ped, d)
                if share and share > 0.75 or not share and GetGameTimer() - t0 > 400
                    or HasAnimEventFired(ped, joaat('BREAKOUT')) then break end
            end
            StartAudioScene(PASS_SCENE)
            return cleanup(d, true)
        end
        d.stage = 'fail'
        PlaySoundFromEntity(-1, 'Keycard_Fail', d.object, SOUNDS, true, 10)
        -- (their two refusals in turn)
        local odd = d.fails % 2 == 1
        play(ped, d, 'fail_' .. (d.left and (odd and 'd' or 'c') or (odd and 'b' or 'a')), HOLD)
        d.fails = d.fails + 1
        if not through(d, 0.99) and (not running(d) or IsEntityDead(ped)) then return cleanup(d) end
    end
end

-- ---- the offer --------------------------------------------------------------------------------------------------

local function blocked(ped, obj)
    local at = GetEntityCoords(obj)
    local mine = #(GetEntityCoords(ped) - at)
    local a = GetOffsetFromEntityInWorldCoords(obj, -0.3, 0.0, 0.0) + vec3(0.0, 0.0, 2.0)
    local b = GetOffsetFromEntityInWorldCoords(obj, -0.3, -1.25, 0.0) - vec3(0.0, 0.0, 1.5)
    for _, player in ipairs(GetActivePlayers()) do
        local other = GetPlayerPed(player)
        if other ~= ped and not IsEntityDead(other) then
            local dist = #(GetEntityCoords(other) - at)
            if dist < 1.5 and dist < mine and IsEntityInAngledArea(other, a.x, a.y, a.z, b.x, b.y, b.z, 0.75, false, true, 0) then return true end
        end
    end
    return false
end

--- Called every frame by client/tasks.lua while this team's rule has a reader to use.
function Keycards.tick(ped, ob, obj)
    if K then return end
    if asked then
        if GetGameTimer() - asked.at > 3000 then asked = nil end
        return
    end
    local busy = M.state.working and M.state.working['objects' .. ob.i]
    if busy and busy ~= M.serverId() and busy > 0 then return end      -- (a bot gives way: the server hands it over)
    if #(GetEntityCoords(ped) - GetEntityCoords(obj)) > 3.0 or IsPedInAnyVehicle(ped, false) or IsEntityDead(ped) then return end
    if IsCutscenePlaying() or not IsScreenFadedIn() or not IsPlayerControlOn(PlayerId()) or LocalPlayer.state.invBusy then return end
    if GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen() then return end
    local a = GetEntityCoords(obj) + vec3(0.0, 0.0, TALL / 2)
    local b = GetOffsetFromEntityInWorldCoords(obj, 0.0, -DEEP, 0.0) - vec3(0.0, 0.0, TALL / 2)
    if not IsEntityInAngledArea(ped, a.x, a.y, a.z, b.x, b.y, b.z, WIDE, false, true, 0) or blocked(ped, obj) then return end
    if IsControlJustPressed(0, INPUT_CONTEXT) then
        asked = { i = ob.i, at = GetGameTimer() }
        TriggerServerEvent('pd_mission:server:work', ob.i, 'start', 'objects')
    else
        help('H1_HSL')
    end
end

RegisterNetEvent('pd_mission:client:work', function(kind, i, ok)
    if kind ~= 'objects' or not asked or asked.i ~= i then return end
    asked = nil
    if not ok then return end
    local obj = M.entity('objects', i)
    if K or not obj then return TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
    local d = { i = i, object = obj, stage = 'start', began = GetGameTimer() }
    K = d
    CreateThread(function()
        run(d)
        if not last.done then TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
    end)
end)

--- The server's clock on a swipe: 'start' (the others have ms left), 'pass' or 'fail'; `first`: who swiped first.
RegisterNetEvent('pd_mission:client:swipe', function(what, ms, first)
    if what == 'start' then
        sync = { ends = GetGameTimer() + ms, ms = ms }
        return
    end
    sync = nil
    if K and K.stage == 'swipe' then K.first, K.result = first == M.serverId(), what end
end)

--- The time left to swipe the other card, for whoever is at a reader (client/hud.lua): 0 to 1, or nil.
function M.swipeLeft()
    if not sync or not K then return nil end
    local left = (sync.ends - GetGameTimer()) / sync.ms
    if left <= 0.0 then sync = nil end
    return left > 0.0 and left or nil
end

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and K then cleanup(K) end
end)

exports('devKeycards', function()
    return { on = K ~= nil, i = K and K.i, stage = K and K.stage, clip = K and K.clip, fails = K and K.fails, last = last, left = M.swipeLeft() }
end)
