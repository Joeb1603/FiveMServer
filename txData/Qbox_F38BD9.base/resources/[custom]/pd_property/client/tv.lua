-- The apartment TV and its seats (net_MP_TV.sch's client side), from data/activities.json's `tv` (their data
-- functions, recorded) and the server's shared state (server/tv.lua):
--   * the picture: their SETUP_RENDERTARGET (a local copy of the screen overlay model over the map's TV, its
--     named render target linked) and CLIENT_MAINTAIN_AMBIENT_TV (every member sees and hears the channel:
--     CNT = their PL_CINEMA_ACTION playlist on channel 1, Weazel = PL_CINEMA_CARTOON on channel 2, drawn with
--     DRAW_TV_CHANNEL into the render target, the sound from the screen at the shared volume);
--   * the seats (CLIENT_MAINTAIN_GETTING_A_SEAT): in a seat's box, by one of the interior's own seat scenarios,
--     their help MPTV_WALK; E asks the server for the seat and the player sits through the scenario
--     (TASK_USE_NEAREST_SCENARIO_TO_COORD, warped after their 10 s); Backspace stands up again;
--   * watching (CLIENT_MAINTAIN_ACTIVATING_TV / _WATCHING_TV / _MP_TV_INPUT): seated, their MPTV_SEAT_KM; E turns
--     to the TV: their in-room camera (two, switched with their camera key), the HUD hidden, the subtitles on,
--     their buttons; E on / off, left / right the channel, up / down the volume (CNT and Weazel), Backspace back.

local C = {
    CONTEXT = 51, CANCEL_KM = 177, CANCEL = 202, SELECT = 236, AXIS_X = 218, AXIS_Y = 219,
    LEFT = 189, RIGHT = 190, UP = 188, DOWN = 187,
    CONSOLE = 47,                               -- ours: G (INPUT_DETONATE), the heists' games console (pd_heist)
}

local PLAYLISTS = { MP_TV_CHANNEL_CNT = { 0, 'PL_CINEMA_ACTION' }, MP_TV_CHANNEL_WEAZEL = { 1, 'PL_CINEMA_CARTOON' } }
local CHANNEL_NONE = -1
local GFX_ORDER_AFTER_HUD = 4
local ABANDON_SEAT_TIME = 10000             -- MP_TV_ABANDON_SEAT_TIME
local INPUT_REPEAT = 300                    -- their TIMERA() > 300 between channel changes
local PCF_GO_TO_POINT_FOR_SCENARIO = 414    -- PCF_UseGoToPointForScenarioNavigation
local SetIgnoreScenarioExitChecks = SetPedShouldIgnoreScenarioExitCollisionChecks
    or function(ped, on) Citizen.InvokeNative(0x9da17163846e32fc, ped, on) end

--- Their RESTORE_STANDARD_CHANNELS (tv_control_public.sch): the standard CNT and Weazel playlists (the
--- story-mode mission check in it is never complete online).
local function restoreStandardChannels()
    SetTvChannelPlaylist(0, 'PL_STD_CNT', false)
    SetTvChannelPlaylist(1, 'PL_STD_WZL', false)
end
-- IS_PED_PLAYING_BASE_CLIP_IN_SCENARIO (their "seated" test), by name or by their header's hash.
local IsPlayingBaseClip = IsPedPlayingBaseClipInScenario or function(ped) return Citizen.InvokeNative(0x2dc1bc483b6a3316, ped) end

local T = { stage = 'walking' }             -- walking | approaching | sitting | watching
-- The heists' games console (tools/heist/PLAN.md M3): G while sitting at the TV or watching it opens pd_heist's
-- console (pd_heist:client:console); while it is up (its pd_property:client:consoleOpen / consoleClosed) the TV
-- leaves its keys alone and the player stays seated.
local function consoleHere() return GetResourceState('pd_heist') == 'started' end
AddEventHandler('pd_property:client:consoleOpen', function() T.console = true end)
AddEventHandler('pd_property:client:consoleClosed', function() T.console = false end)
CreateThread(function()
    AddTextEntry('PD_TV_CONSOLE', 'Games Console')
    AddTextEntry('PD_TV_SEAT', GetLabelText('MPTV_SEAT_KM') .. '~n~Press ~INPUT_DETONATE~ to play on the games console.')
end)
local cur                                   -- { key, tv = data, state = server state, overlay, renderId, rt }

local function v3(v) return vector3((v and v.x) or 0.0, (v and v.y) or 0.0, (v and v.z) or 0.0) end
local function modelHash(m)
    if type(m) == 'number' then return m end
    if type(m) == 'string' and m ~= '' and m ~= 'DUMMY_MODEL_FOR_SCRIPT' then return GetHashKey(m) end
    return nil
end

local function entryFor(state)
    local raw = LoadResourceFile(GetCurrentResourceName(), 'data/activities.json')
    T.data = T.data or (raw and json.decode(raw)) or { properties = {} }
    local props = T.data.properties
    return props[('%d:%d'):format(state.property, state.variation or 0)] or props[tostring(state.property)]
end

-- ---- the picture -------------------------------------------------------------------------------------

--- SETUP_RENDERTARGET: the overlay over the map's TV (or at their coordinates in the business apartments).
--- True when it is done, or the player has left (nothing more to do).
local function setupScreen(mine)
    local tv = mine.tv
    local overlayHash = modelHash(tv.overlay)
    if not overlayHash then return false end
    local pos, rot
    local tvHash = modelHash(tv.model)
    if tvHash then
        local c = v3(tv.coord)
        local obj = GetClosestObjectOfType(c.x, c.y, c.z, 5.0, tvHash, false, false, false)
        if obj == 0 then return false end
        pos, rot = GetEntityCoords(obj), GetEntityRotation(obj, 2)
    else
        pos, rot = v3(tv.coord), v3(tv.rot)
    end
    RequestModel(overlayHash)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(overlayHash) and GetGameTimer() < t do Wait(0) end
    if cur ~= mine then return true end
    local obj = CreateObject(overlayHash, pos.x, pos.y, pos.z, false, false, false)
    SetEntityRotation(obj, rot.x, rot.y, rot.z, 2, true)
    SetEntityCoords(obj, pos.x, pos.y, pos.z, false, false, false, false)
    SetEntityLodDist(obj, 200)
    SetEntityVisible(obj, false, false)
    SetModelAsNoLongerNeeded(overlayHash)
    cur.overlay = obj
    local name = tv.rendertarget
    if IsNamedRendertargetRegistered(name) then ReleaseNamedRendertarget(name) end
    RegisterNamedRendertarget(name, false)
    if not IsNamedRendertargetLinked(overlayHash) then LinkNamedRendertarget(overlayHash) end
    -- Ours: the stilt and custom apartments' TV units (apa_mp_h_str_AvUnitS_*) carry the "tvscreen" target in
    -- their own screen; the overlay put at the unit's origin (on the floor) never showed (checked 2026-11-17).
    if tvHash and not IsNamedRendertargetLinked(tvHash) then LinkNamedRendertarget(tvHash) end
    cur.renderId, cur.rt = GetNamedRendertargetRenderId(name), name
    AttachTvAudioToEntity(obj)
    restoreStandardChannels()
    SetTvChannel(CHANNEL_NONE)
    cur.channelType = nil
    return true
end

local function releaseScreen()
    if cur and cur.rt and IsNamedRendertargetRegistered(cur.rt) then ReleaseNamedRendertarget(cur.rt) end
    if cur and cur.overlay and DoesEntityExist(cur.overlay) then DeleteEntity(cur.overlay) end
    SetTvChannel(CHANNEL_NONE)
end

--- CLIENT_MAINTAIN_AMBIENT_TV: the shared channel on the screen, every frame.
local function drawScreen()
    local s = cur.state
    if not s or not cur.renderId then return end
    if s.on then
        local pl = PLAYLISTS[s.channel]
        if pl and cur.channelType ~= pl[1] then
            -- From the start: without it Weazel's PL_CINEMA_CARTOON stayed black on this build (checked 2026-11-17).
            SetTvChannelPlaylist(pl[1], pl[2], true)
            SetTvChannel(pl[1])
            cur.channelType = pl[1]
        end
    elseif cur.channelType ~= CHANNEL_NONE then
        SetTvChannel(CHANNEL_NONE)
        cur.channelType = CHANNEL_NONE
    end
    SetTextRenderId(cur.renderId)
    SetScriptGfxDrawOrder(GFX_ORDER_AFTER_HUD)
    SetScriptGfxDrawBehindPausemenu(true)
    DrawTvChannel(0.5, 0.5, 1.0, 1.0, 0.0, 255, 255, 255, 255)
    SetTextRenderId(GetDefaultScriptRendertargetRenderId())
    if cur.overlay then
        SetEntityVisible(cur.overlay, true, false)
        if s.on then AttachTvAudioToEntity(cur.overlay) end
    end
    SetTvVolume(s.volume or 0.0)
end

RegisterNetEvent('pd_property:client:tv', function(key, state)
    if cur and cur.key == key then
        cur.state = state
        T.refreshButtons = true                     -- their MPTV_LOCAL_BS_UPDATE_BUTTONS
    end
end)

-- ---- seats -------------------------------------------------------------------------------------------

local function seatFree(i)
    local who = cur.state and cur.state.seats and cur.state.seats[tostring(i)]
    return who == nil or who == GetPlayerServerId(PlayerId())
end

--- UPDATE_NEAREST_SEAT / TEST_MP_TV_SEAT: the seat whose box the player is in, by a scenario of the interior.
local function nearestSeat(ped)
    local p = GetEntityCoords(ped)
    local best, bestDist
    for i, seat in ipairs(cur.tv.seats or {}) do
        local a, b, s = v3(seat.a), v3(seat.b), v3(seat.scenario)
        -- Ours: some boxes (the stilt houses') are 1 m tall from the floor, which a standing ped's position
        -- (about 1 m up) sits right on the top of: give the box at least 2 m.
        if b.z >= a.z and b.z - a.z < 2.0 then b = vector3(b.x, b.y, a.z + 2.0)
        elseif a.z > b.z and a.z - b.z < 2.0 then a = vector3(a.x, a.y, b.z + 2.0) end
        if IsEntityInAngledArea(ped, a.x, a.y, a.z, b.x, b.y, b.z, (seat.width or 1.0) + 0.0, false, true, 0)
            and DoesScenarioExistInArea(s.x, s.y, s.z, 1.0, true) then
            local d = #(p - s)
            if not bestDist or d < bestDist then best, bestDist = i - 1, d end
        end
    end
    return best
end

local function sitDown(seat)
    local ped = PlayerPedId()
    local s = v3(cur.tv.seats[seat + 1].scenario)
    local k = cur.kind
    if k and (k.custom or k.stilt or k.highApt or k.business) then SetPedConfigFlag(ped, PCF_GO_TO_POINT_FOR_SCENARIO, true) end
    TaskUseNearestScenarioToCoord(ped, s.x, s.y, s.z, 2.0, 0)
    T.stage, T.seat, T.since = 'approaching', seat, GetGameTimer()
end

local function standUp()
    local ped = PlayerPedId()
    SetIgnoreScenarioExitChecks(ped, true)
    ClearPedTasks(ped)
    SetPedConfigFlag(ped, PCF_GO_TO_POINT_FOR_SCENARIO, false)
    TriggerServerEvent('pd_property:server:tvStand')
    T.stage, T.seat = 'walking', nil
    CreateThread(function()                         -- STAND_PLAYER_PED_UP: the checks back once up
        local t = GetGameTimer() + 5000
        while PedHasUseScenarioTask(ped) and GetGameTimer() < t do Wait(100) end
        SetIgnoreScenarioExitChecks(ped, false)
    end)
end

local function helpFrame(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

-- ---- watching ----------------------------------------------------------------------------------------

local buttons
local function drawButtons()
    if not buttons then
        buttons = RequestScaleformMovie('instructional_buttons')
        while not HasScaleformMovieLoaded(buttons) do Wait(0) end
        T.refreshButtons = true
    end
    if T.refreshButtons then
        T.refreshButtons = false
        local rows = { { C.CANCEL_KM, 'HUD_INPUT3' } }
        local s = cur.state or {}
        rows[#rows + 1] = { C.CONTEXT, s.on and 'HUD_INPUT82' or 'HUD_INPUT81' }
        if s.on then
            rows[#rows + 1] = { C.AXIS_X, 'HUD_INPUT75' }
            rows[#rows + 1] = { C.AXIS_Y, 'HUD_INPUT77' }
        end
        rows[#rows + 1] = { C.SELECT, 'HUD_INPUT87' }
        if consoleHere() then rows[#rows + 1] = { C.CONSOLE, 'PD_TV_CONSOLE' } end
        BeginScaleformMovieMethod(buttons, 'CLEAR_ALL') EndScaleformMovieMethod()
        for i, r in ipairs(rows) do
            BeginScaleformMovieMethod(buttons, 'SET_DATA_SLOT')
            ScaleformMovieMethodAddParamInt(i - 1)
            ScaleformMovieMethodAddParamPlayerNameString(GetControlInstructionalButton(2, r[1], true))
            BeginTextCommandScaleformString(r[2]) EndTextCommandScaleformString()
            EndScaleformMovieMethod()
        end
        BeginScaleformMovieMethod(buttons, 'DRAW_INSTRUCTIONAL_BUTTONS') EndScaleformMovieMethod()
    end
    DrawScaleformMovieFullscreen(buttons, 255, 255, 255, 255, 0)
end

local function setCamera(id)
    local cam = cur.tv.cameras and cur.tv.cameras[id + 1]
    if not cam then return end
    if T.cam then DestroyCam(T.cam, false) end
    local p, r = v3(cam.pos), v3(cam.rot)
    T.cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    SetCamCoord(T.cam, p.x, p.y, p.z)
    SetCamRot(T.cam, r.x, r.y, r.z, 2)
    SetCamFov(T.cam, (cam.fov or 45.0) + 0.0)
    SetCamActive(T.cam, true)
    ShakeCam(T.cam, 'HAND_SHAKE', 0.1)
    RenderScriptCams(true, false, 0, true, false)
    T.camId = id
end

local function startWatching()
    T.stage = 'watching'
    EnableMovieSubtitles(true)
    setCamera(0)
    local c = v3(cur.tv.coord)
    TaskLookAtCoord(PlayerPedId(), c.x, c.y, c.z, -1, 0, 2)
    StartAudioScene('WATCHING_SAFEHOUSE_TV')
    T.refreshButtons = true
end

local function stopWatching()
    EnableMovieSubtitles(false)
    if T.cam then
        SetCamActive(T.cam, false)
        DestroyCam(T.cam, false)
        T.cam = nil
    end
    RenderScriptCams(false, false, 0, true, false)
    StopAudioScene('WATCHING_SAFEHOUSE_TV')
    TaskClearLookAt(PlayerPedId())
    SetGameplayCamRelativeHeading(0.0)
    SetGameplayCamRelativePitch(0.0, 1.0)
    T.stage = 'sitting'
end

local function watchingFrame()
    HideHudAndRadarThisFrame()
    DisableControlAction(0, 19, true)
    for _, c in ipairs({ 24, 25, 140, 141, 142, 143, 263, 264 }) do DisableControlAction(0, c, true) end
    DisableControlAction(2, 200, true)          -- INPUT_FRONTEND_PAUSE_ALTERNATE
    drawButtons()
    if IsDisabledControlJustReleased(2, C.CANCEL_KM) or IsDisabledControlJustReleased(2, C.CANCEL) then
        stopWatching()
        return
    end
    local now = GetGameTimer()
    if IsDisabledControlJustPressed(2, C.CONTEXT) then
        TriggerServerEvent('pd_property:server:tvInput', 'power')
    elseif now - (T.lastInput or 0) > INPUT_REPEAT then
        local x = GetDisabledControlNormal(2, C.AXIS_X)
        local y = GetDisabledControlNormal(2, C.AXIS_Y)
        local left = IsDisabledControlPressed(2, C.LEFT) or x < -0.5
        local right = IsDisabledControlPressed(2, C.RIGHT) or x > 0.5
        local up = IsDisabledControlPressed(2, C.UP) or y < -0.5
        local down = IsDisabledControlPressed(2, C.DOWN) or y > 0.5
        local s = cur.state or {}
        if right or left then
            TriggerServerEvent('pd_property:server:tvInput', right and 'next' or 'prev')
            T.lastInput = now
        elseif (up or down) and s.on and PLAYLISTS[s.channel] then
            TriggerServerEvent('pd_property:server:tvInput', up and 'up' or 'down')
            T.lastInput = now
        end
    end
    if IsDisabledControlJustPressed(2, C.SELECT) then
        setCamera(((T.camId or 0) + 1) % math.max(1, #(cur.tv.cameras or {})))
    end
    if consoleHere() and IsControlJustPressed(0, C.CONSOLE) then
        stopWatching()
        TriggerEvent('pd_heist:client:console')
    end
end

-- ---- the loop ----------------------------------------------------------------------------------------

local function enter(state, entry)
    local mine = { key = state.key, variation = state.variation or 0, tv = entry.tv, kind = entry.kind }
    cur = mine
    T.stage = 'walking'
    local r = lib.callback.await('pd_property:tvState', false)
    if cur == mine and r and r.key == mine.key then mine.state = r.tv end
    local t = GetGameTimer() + 10000
    while cur == mine and not mine.overlay and GetGameTimer() < t do
        if setupScreen(mine) then break end
        Wait(500)
    end
end

local function leave()
    if T.stage == 'watching' then stopWatching() end
    if T.stage ~= 'walking' then standUp() end
    releaseScreen()
    cur = nil
end

CreateThread(function()
    local entering = false
    while true do
        local state = LocalPlayer.state.pdProperty
        local inside = state and state.part == 'house' and Prop.me.stage == 'inside'
        local entry = inside and entryFor(state) or nil
        if entry and entry.tv and (not cur or cur.key ~= state.key or cur.variation ~= (state.variation or 0)) and not entering then
            if cur then leave() end
            entering = true
            CreateThread(function()
                local ok, err = pcall(enter, state, entry)
                if not ok then print(('^1[pd_property] tv: %s^7'):format(tostring(err))) end
                entering = false
            end)
        elseif not entry and cur then
            leave()
        end
        Prop.tvBusy = cur ~= nil and T.stage ~= 'walking'
        local sleep = 250
        if cur and cur.renderId then
            sleep = 0
            drawScreen()
            local ped = PlayerPedId()
            if T.stage == 'walking' then
                if not Activities_running() and not Prop.radioBusy and not Prop.restBusy and not IsPedInAnyVehicle(ped, false) and not IsPauseMenuActive() then
                    local seat = nearestSeat(ped)
                    if seat and seatFree(seat) then
                        helpFrame('MPTV_WALK')
                        if IsControlJustPressed(0, C.CONTEXT) then
                            if lib.callback.await('pd_property:tvSeat', false, seat) then sitDown(seat) end
                        end
                    end
                end
            elseif T.stage == 'approaching' then
                if IsPlayingBaseClip(ped) == 1 or IsPlayingBaseClip(ped) == true then
                    T.stage = 'sitting'
                elseif GetGameTimer() - T.since > ABANDON_SEAT_TIME then
                    local s = v3(cur.tv.seats[T.seat + 1].scenario)
                    ClearPedTasksImmediately(ped)
                    TaskUseNearestScenarioToCoordWarp(ped, s.x, s.y, s.z, 1.0, 0)
                    T.since = GetGameTimer()
                end
                if IsDisabledControlJustReleased(2, C.CANCEL_KM) then standUp() end
            elseif T.stage == 'sitting' then
                if not IsPedUsingAnyScenario(ped) then
                    standUp()
                elseif T.console then                   -- luacheck: ignore 542
                    -- (the console has the keys)
                elseif not IsPauseMenuActive() then
                    helpFrame(consoleHere() and 'PD_TV_SEAT' or 'MPTV_SEAT_KM')
                    if consoleHere() and IsControlJustPressed(0, C.CONSOLE) then
                        TriggerEvent('pd_heist:client:console')
                    elseif IsControlJustPressed(0, C.CONTEXT) then
                        startWatching()
                    elseif IsDisabledControlJustPressed(2, C.CANCEL_KM) and not IsControlPressed(0, 19) then
                        standUp()                           -- their GET_SPECTATOR_ACCEPT_CANCEL_INPUT(FALSE)
                    end
                end
            elseif T.stage == 'watching' and not T.console then
                watchingFrame()
            end
        end
        Wait(sleep)
    end
end)

--- Is a drink or bong activity running (client/activities.lua)? The seats wait for it.
function Activities_running()
    return Prop.activityRunning == true
end

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and cur then leave() end
end)

exports('devTv', function(what)
    if what == 'seat' and cur then
        local seat = nearestSeat(PlayerPedId())
        if seat and lib.callback.await('pd_property:tvSeat', false, seat) then sitDown(seat) return true end
        return false
    elseif what == 'watch' and T.stage == 'sitting' then
        startWatching()
        return true
    end
    return { stage = T.stage, seat = T.seat, state = cur and cur.state, renderId = cur and cur.renderId,
             overlay = cur and cur.overlay and DoesEntityExist(cur.overlay), tvChannel = GetTvChannel(), cam = T.camId }
end)

