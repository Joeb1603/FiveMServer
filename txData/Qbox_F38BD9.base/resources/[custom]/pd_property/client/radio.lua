-- The apartment and garage radio (net_MP_Radio.sch's client side), from data/activities.json's `radio` (their
-- data, recorded per apartment) and the server's shared state (server/radio.lua):
--   * the sound (CLIENT_MAINTAIN_AMBIENT_RADIO / SET_MP_RADIO_LOCAL_STATION): the property's static emitters
--     play the shared station while the radio is on, for every member; the high-end towers' heist room has its
--     own emitter switched on and off on its own. Stilt houses and custom apartments link their emitters to
--     invisible boomboxes at the property's own emitter positions (CREATE_STATIC_EMITTER_PROPS);
--   * using a radio (CLIENT_MAINTAIN_ACTIVATING_RADIO): in a unit's box, on foot, their help MPRD_CTXT; E asks
--     the server for the unit (one player each), the player walks to the animation's start and plays its enter,
--     then its idle loop, as networked synchronised scenes;
--   * at the radio (CLIENT_MAINTAIN_ACTIVATED_RADIO / _MP_RADIO_INPUT): every control off but theirs; left /
--     right the station (with the button press), E (keyboard) or Y (pad) on / off, their back key leaves through
--     the exit animation (stopped at their 35%, 90% in first person); their buttons; their MP_RADIO_SFX sounds
--     for the player at the radio (a station change or turning it on retunes, turning it off clicks off).

local C = {
    CONTEXT = 51, SCRIPT_RUP = 222, SCRIPT_RRIGHT = 225, PAD_LEFT = 234, PAD_RIGHT = 235,
    PAUSE = 199, LOOK_BEHIND = 26, LOOK_UD = 2, LOOK_LR = 1,
}
local INPUTGROUP_SCRIPT_DPAD_LR = 19
local REALLY_SLOW_BLEND_IN, WALK_BLEND_OUT = 2.0, -1.5
local SCENE_FLAGS = 1 | 4 | 8                         -- USE_PHYSICS | DONT_INTERRUPT | ON_ABORT_STOP_SCENE
local RBF_PLAYER_IMPACT = 16
local TASK_GO_STRAIGHT = 0x7d8f4411                   -- SCRIPT_TASK_GO_STRAIGHT_TO_COORD
local SOUNDSET = 'MP_RADIO_SFX'

local R = { stage = 'idle' }          -- idle | walking | entering | using | leaving
local cur                             -- { key, part, data, linked = {objects}, state, heard }

local function v3(v) return vector3((v and v.x) or 0.0, (v and v.y) or 0.0, (v and v.z) or 0.0) end

local function entryFor(state)
    local raw = LoadResourceFile(GetCurrentResourceName(), 'data/activities.json')
    R.data = R.data or (raw and json.decode(raw)) or { properties = {} }
    local props = R.data.properties
    return props[('%d:%d'):format(state.property, state.variation or 0)] or props[tostring(state.property)]
end

local function playerOk()
    local ped = PlayerPedId()
    return not IsEntityDead(ped) and not IsPedInAnyVehicle(ped, true) and not IsPedRagdoll(ped)
end

local function phoneOnScreen()
    local ok, on = pcall(function() return exports.pd_phone:onScreen() end)
    return ok and on
end

-- ---- the sound ---------------------------------------------------------------------------------------

--- The stations their SWITCH_TO_NEXT_MP_RADIO_STATION cycles: the game's unlocked list, without the Audio
--- Player (their USB-mix station, a separate key for owners who collected mixes; we have none). Its index is
--- what the server keeps.
local function stations()
    if R.stations then return R.stations end
    local list = {}
    for i = 0, GetNumUnlockedRadioStations() - 1 do
        local name = GetRadioStationName(i)
        if name and name ~= 'RADIO_36_AUDIOPLAYER' then list[#list + 1] = name end
    end
    R.stations = list
    return list
end

local function stationName(index)
    local list = stations()
    if #list == 0 then return 'OFF' end
    return list[((index or 0) % #list) + 1]
end

local function partState()
    local s = cur.state or {}
    return s[cur.part] or { on = false, station = 0 }, s.heist or { on = false }
end

--- SET_MP_RADIO_LOCAL_STATION: the part's emitters on / off and tuned; the heist emitter on its own switch.
local function applySound()
    local main, heist = partState()
    local station = stationName(main.station)
    for _, e in ipairs(cur.data.emitters or {}) do
        SetStaticEmitterEnabled(e, main.on == true)
        if main.on then SetEmitterRadioStation(e, station) end
    end
    if cur.part == 'house' then
        local houseStation = stationName(((cur.state or {}).house or {}).station)
        for _, e in ipairs(cur.data.heistEmitters or {}) do
            SetStaticEmitterEnabled(e, heist.on == true)
            if heist.on then SetEmitterRadioStation(e, houseStation) end
        end
    end
end

local function silence(data)
    for _, e in ipairs(data.emitters or {}) do SetStaticEmitterEnabled(e, false) end
    for _, e in ipairs(data.heistEmitters or {}) do SetStaticEmitterEnabled(e, false) end
end

--- Their sounds, for the player using the radio only (eStage ACTIVATED).
local function soundsFor(old, new)
    if R.stage ~= 'using' or not old then return end
    local sounds = cur.data.sounds or {}
    local unit = R.unit
    if unit and unit.heist then
        local a, b = old.heist or {}, new.heist or {}
        if a.on ~= b.on then
            PlaySoundFrontend(-1, b.on and sounds.on or sounds.off, SOUNDSET, false)
        elseif b.on and (old.house or {}).station ~= (new.house or {}).station then
            PlaySoundFrontend(-1, sounds.retune, SOUNDSET, false)
        end
        return
    end
    local a, b = old[cur.part] or {}, new[cur.part] or {}
    if a.on and not b.on then
        PlaySoundFrontend(-1, sounds.off, SOUNDSET, false)
    elseif b.on and (not a.on or a.station ~= b.station) then
        PlaySoundFrontend(-1, sounds.retune, SOUNDSET, false)
    end
end

RegisterNetEvent('pd_property:client:radio', function(key, state)
    if not cur or cur.key ~= key then return end
    local old = cur.state
    cur.state = state
    soundsFor(old, state)
    applySound()
    R.refreshButtons = true
end)

--- CREATE_STATIC_EMITTER_PROPS for stilt houses and custom apartments: invisible boomboxes at the property's
--- emitter positions, the emitters linked to them (each client its own).
local function linkEmitters(entry)
    local objects = {}
    for _, l in ipairs(entry.radio.linked or {}) do
        local hash = GetHashKey(l.model or 'PROP_BOOMBOX_01')
        RequestModel(hash)
        local t = GetGameTimer() + 5000
        while not HasModelLoaded(hash) and GetGameTimer() < t do Wait(0) end
        local p = v3(l.pos)
        local obj = CreateObjectNoOffset(hash, p.x, p.y, p.z, false, false, false)
        SetEntityInvincible(obj, true)
        FreezeEntityPosition(obj, true)
        SetEntityCollision(obj, false, false)
        SetEntityVisible(obj, false, false)
        LinkStaticEmitterToEntity(l.emitter, obj)
        objects[#objects + 1] = obj
        SetModelAsNoLongerNeeded(hash)
    end
    return objects
end

-- ---- at the radio ------------------------------------------------------------------------------------

local function scene(clip, hold, looped)
    local u = R.unit
    local p = v3(u.animPos)
    local id = NetworkCreateSynchronisedScene(p.x, p.y, p.z, 0.0, 0.0, (u.animHeading or 0) + 0.0, 2, hold, looped, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(PlayerPedId(), id, u.dict, clip, REALLY_SLOW_BLEND_IN, WALK_BLEND_OUT, SCENE_FLAGS,
        RBF_PLAYER_IMPACT, REALLY_SLOW_BLEND_IN, 0)
    NetworkStartSynchronisedScene(id)
    R.scene = id
end

local function scenePhase()
    local id = R.scene and NetworkGetLocalSceneFromNetworkId(R.scene) or -1
    if id ~= -1 and IsSynchronizedSceneRunning(id) then return GetSynchronizedScenePhase(id) end
    return nil
end

local function onOffKey()
    return IsUsingKeyboard(2) and C.CONTEXT or C.SCRIPT_RUP
end

local buttons
local function drawButtons()
    if not buttons then
        buttons = RequestScaleformMovie('instructional_buttons')
        while not HasScaleformMovieLoaded(buttons) do Wait(0) end
        R.refreshButtons = true
    end
    if R.refreshButtons or R.keyboard ~= IsUsingKeyboard(2) then
        R.refreshButtons, R.keyboard = false, IsUsingKeyboard(2)
        local main, heist = partState()
        local on = (R.unit and R.unit.heist) and heist.on or main.on
        local rows = { { GetControlInstructionalButton(2, C.SCRIPT_RRIGHT, true), 'HUD_INPUT3' } }
        if on then
            rows[#rows + 1] = { GetControlGroupInstructionalButton(2, INPUTGROUP_SCRIPT_DPAD_LR, true), 'HUD_INPUT80' }
            rows[#rows + 1] = { GetControlInstructionalButton(2, onOffKey(), true), 'HUD_INPUT82' }
        else
            rows[#rows + 1] = { GetControlInstructionalButton(2, onOffKey(), true), 'HUD_INPUT81' }
        end
        BeginScaleformMovieMethod(buttons, 'CLEAR_ALL') EndScaleformMovieMethod()
        BeginScaleformMovieMethod(buttons, 'SET_WRAP') ScaleformMovieMethodAddParamFloat(1.0) EndScaleformMovieMethod()
        for i, r in ipairs(rows) do
            BeginScaleformMovieMethod(buttons, 'SET_DATA_SLOT')
            ScaleformMovieMethodAddParamInt(i - 1)
            ScaleformMovieMethodAddParamPlayerNameString(r[1])
            BeginTextCommandScaleformString(r[2]) EndTextCommandScaleformString()
            EndScaleformMovieMethod()
        end
        BeginScaleformMovieMethod(buttons, 'DRAW_INSTRUCTIONAL_BUTTONS') EndScaleformMovieMethod()
    end
    DrawScaleformMovieFullscreen(buttons, 255, 255, 255, 255, 0)
end

local function finish()
    if R.scene then NetworkStopSynchronisedScene(R.scene) end
    R.scene, R.unit, R.stage = nil, nil, 'idle'
    TriggerServerEvent('pd_property:server:radioStop')
end

--- DISABLE_MP_RADIO_CONTROL_ACTIONS_GENERAL, their HUD hiding, their inputs.
local function usingFrame()
    if not IsPauseMenuActive() then
        DisableAllControlActions(0)
        DisableAllControlActions(2)
        for _, c in ipairs({ C.SCRIPT_RRIGHT, C.PAD_LEFT, C.PAD_RIGHT, onOffKey(), C.PAUSE }) do EnableControlAction(2, c, true) end
        for _, c in ipairs({ C.LOOK_BEHIND, C.LOOK_UD, C.LOOK_LR }) do EnableControlAction(0, c, true) end
    end
    HideHudAndRadarThisFrame()
    DisplayAmmoThisFrame(false)
    if R.stage == 'leaving' then
        local phase = scenePhase()
        local stopAt = GetFollowPedCamViewMode() == 4 and 0.9 or 0.35
        if not phase or phase >= stopAt then finish() end
        return
    end
    -- the button press done: back to the idle loop
    if R.pressing then
        local phase = scenePhase()
        if not phase or phase >= 0.9 then
            R.pressing = false
            scene(R.unit.idle, false, true)
        end
    end
    if IsPauseMenuActive() or phoneOnScreen() or IsWarningMessageActive() then return end
    drawButtons()
    if IsControlJustPressed(2, C.SCRIPT_RRIGHT) then
        R.stage = 'leaving'
        scene(R.unit.exit, false, false)
        return
    end
    local next, prev = IsControlJustPressed(2, C.PAD_RIGHT), IsControlJustPressed(2, C.PAD_LEFT)
    local power = IsControlJustPressed(2, onOffKey())
    if next or prev or power then
        local main, heist = partState()
        local on = R.unit.heist and heist.on or main.on
        if not R.pressing and (power or on) then
            scene(R.unit.button, true, false)
            R.pressing = true
        end
        TriggerServerEvent('pd_property:server:radioInput', power and 'power' or (next and 'next' or 'prev'),
            R.unit.heist == true, #stations())
    end
end

local function loadDict(dict)
    RequestAnimDict(dict)
    local t = GetGameTimer() + 5000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(0) end
    return HasAnimDictLoaded(dict)
end

--- CLIENT_MAINTAIN_ACTIVATING_RADIO stages 1-3: the unit, the walk, the enter animation.
local function use(unit)
    if not lib.callback.await('pd_property:radioUse', false, unit.unit) then return end
    if not loadDict(unit.dict) then TriggerServerEvent('pd_property:server:radioStop') return end
    R.unit, R.stage = unit, 'walking'
    local ped = PlayerPedId()
    local p, h = v3(unit.animPos), (unit.animHeading or 0) + 0.0
    local start = GetAnimInitialOffsetPosition(unit.dict, unit.clip, p.x, p.y, p.z, 0.0, 0.0, h, 0.0, 2)
    local rot = GetAnimInitialOffsetRotation(unit.dict, unit.clip, p.x, p.y, p.z, 0.0, 0.0, h, 0.0, 2)
    ClearPedTasks(ped)
    TaskGoStraightToCoord(ped, start.x, start.y, start.z, 1.0, 2500, rot.z, 0.10)
    Wait(100)
    while R.stage == 'walking' and GetScriptTaskStatus(ped, TASK_GO_STRAIGHT) ~= 7 do
        DisableControlAction(0, 30, true)
        DisableControlAction(0, 31, true)
        DisableControlAction(2, C.CONTEXT, true)
        Wait(0)
    end
    if R.stage ~= 'walking' then return end
    R.stage = 'entering'
    scene(unit.enter, true, false)
    while R.stage == 'entering' do
        local phase = scenePhase()
        if phase and phase >= 0.9 then
            scene(unit.idle, false, true)
            R.stage = 'using'
            R.refreshButtons = true
        end
        Wait(0)
    end
end

local function unitHere(ped)
    for _, u in ipairs(cur.data.units or {}) do
        local a, b = v3(u.box.a), v3(u.box.b)
        if IsEntityInAngledArea(ped, a.x, a.y, a.z, b.x, b.y, b.z, (u.box.width or 1.0) + 0.0, false, true, 0) then
            local holder = ((cur.state or {}).users or {})[('%s:%d'):format(cur.part, u.unit)]
            if not holder or holder == GetPlayerServerId(PlayerId()) then return u end
        end
    end
    return nil
end

-- ---- the loop ----------------------------------------------------------------------------------------

local function enter(state, entry)
    local part = state.part == 'garage' and 'garage' or 'house'
    local data = entry.radio and entry.radio[part == 'house' and 'apartment' or 'garage']
    if not data then return end
    local mine = { key = state.key, variation = state.variation or 0, part = part, data = data, entry = entry }
    cur = mine
    local linked = linkEmitters(entry)
    if cur ~= mine then                 -- left while the boomboxes loaded
        for _, obj in ipairs(linked) do if DoesEntityExist(obj) then DeleteObject(obj) end end
        return
    end
    mine.linked = linked
    local r = lib.callback.await('pd_property:radioState', false)
    if cur == mine and r and r.key == mine.key then
        mine.state = r.radio
        applySound()
    end
end

local function leave()
    if R.stage ~= 'idle' then
        if R.scene then NetworkStopSynchronisedScene(R.scene) end
        ClearPedTasks(PlayerPedId())
        R.scene, R.unit, R.stage = nil, nil, 'idle'
        TriggerServerEvent('pd_property:server:radioStop')
    end
    silence(cur.data)
    for _, obj in ipairs(cur.linked or {}) do
        if DoesEntityExist(obj) then DeleteObject(obj) end
    end
    cur = nil
end

CreateThread(function()
    local entering = false
    while true do
        local state = LocalPlayer.state.pdProperty
        local inside = state and Prop.me.stage == 'inside'
        local entry = inside and entryFor(state) or nil
        local part = state and (state.part == 'garage' and 'garage' or 'house')
        if entry and entry.radio and (not cur or cur.key ~= state.key or cur.part ~= part
            or cur.variation ~= (state.variation or 0)) and not entering then
            if cur then leave() end
            entering = true
            CreateThread(function()
                local ok, err = pcall(enter, state, entry)
                if not ok then print(('^1[pd_property] radio: %s^7'):format(tostring(err))) end
                entering = false
            end)
        elseif not entry and cur then
            leave()
        end
        Prop.radioBusy = R.stage ~= 'idle'
        local sleep = 250
        if cur then
            local ped = PlayerPedId()
            if R.stage == 'idle' then
                if playerOk() and not Prop.activityRunning and not Prop.tvBusy and not Prop.restBusy and not IsPauseMenuActive()
                    and not phoneOnScreen() and Drunk.alcohol() <= 9 then
                    local unit = unitHere(ped)
                    if unit then
                        sleep = 0
                        BeginTextCommandDisplayHelp('MPRD_CTXT')
                        EndTextCommandDisplayHelp(0, false, false, -1)
                        if IsControlJustPressed(0, C.CONTEXT) then
                            CreateThread(function() use(unit) end)
                        end
                    else
                        sleep = 100
                    end
                end
            elseif R.stage == 'using' or R.stage == 'leaving' then
                sleep = 0
                if IsEntityDead(ped) then finish() else usingFrame() end
            end
        end
        Wait(sleep)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and cur then leave() end
end)

exports('devRadio', function(what, arg)
    if what == 'use' and cur then
        for _, u in ipairs(cur.data.units or {}) do
            if u.unit == (arg or u.unit) then
                local a = v3(u.animPos)
                SetEntityCoords(PlayerPedId(), a.x, a.y, a.z - 1.0, false, false, false, false)
                CreateThread(function() use(u) end)
                return true
            end
        end
        return false
    end
    return { stage = R.stage, unit = R.unit and R.unit.unit, part = cur and cur.part, state = cur and cur.state,
        emitters = cur and cur.data.emitters, heistEmitters = cur and cur.data.heistEmitters,
        units = cur and #(cur.data.units or {}), linked = cur and #(cur.linked or {}),
        station = cur and cur.state and stationName((cur.state[cur.part] or {}).station) }
end)
