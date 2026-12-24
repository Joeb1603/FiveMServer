-- The heist's results screen: Rockstar's HEIST_CELEBRATION movies, filled as their ADD_END_HEIST_DATA_TO_CELEBRATION_SCREEN
-- (net_celebration_screen.sch) and run as their Celebrations.sc does. pd_heist gives what it shows (client/main.lua).
-- Theirs also has a page of job points and one of RP: there are neither here.
--   r: finale, leader, medals = { { name, medal } }, pay (a setup's, for one of the crew), take = { most, actual, cut,
--   mine }, elite = { done, reward, parts = { { what, ok, target, actual } } }; failed: only that it was, and why

local WALL = 'SUMMARY'
local DISPLAY_MS, WIPE_MS = 2333, 333
local FLAG = 10                                   -- ACTIONSCRIPT_GLOBAL_ID: 1 coming in, 3 falling away, 5 gone
local MEDAL = { platinum = { 'CELEB_PLATINUM', 'HUD_COLOUR_PLATINUM' }, gold = { 'CELEB_GOLD', 'HUD_COLOUR_GOLD' },
                silver = { 'CELEB_SILVER', 'HUD_COLOUR_SILVER' }, bronze = { 'CELEB_BRONZE', 'HUD_COLOUR_BRONZE' } }
local EFFECTS = { 'MP_Celeb_Preload_Fade', 'HeistCelebPass', 'HeistCelebPassBW', 'HeistCelebEnd', 'HeistCelebToast', 'HeistCelebFail', 'HeistCelebFailBW' }

local on = false
local movies = {}

-- ---- filling it -----------------------------------------------------------------------------------------------------

local function raw(text) return { text = text } end                       -- shown as it is
local function label(name, sub) return { label = name, sub = sub } end    -- one of the game's texts, with what goes in it
local function float(n) return { float = n + 0.0 } end

--- The same call to all three of these movies, as theirs. A plain string is the name of a text the movie looks up.
function M.wallCall(list, method, ...)
    local args = { ... }
    for _, sf in ipairs(list) do
        BeginScaleformMovieMethod(sf, method)
        for _, a in ipairs(args) do
            if type(a) == 'string' then ScaleformMovieMethodAddParamPlayerNameString(a)
            elseif type(a) == 'boolean' then ScaleformMovieMethodAddParamBool(a)
            elseif type(a) == 'number' then ScaleformMovieMethodAddParamInt(math.floor(a))
            elseif a.float then ScaleformMovieMethodAddParamFloat(a.float)
            elseif a.label then
                BeginTextCommandScaleformString(a.label)
                if type(a.sub) == 'number' then AddTextComponentInteger(a.sub)
                elseif a.sub then AddTextComponentSubstringPlayerName(a.sub) end
                EndTextCommandScaleformString()
            else
                BeginTextCommandScaleformString('STRING')
                AddTextComponentSubstringPlayerName(a.text)
                EndTextCommandScaleformString()
            end
        end
        EndScaleformMovieMethod()
    end
end

local function call(method, ...) M.wallCall(movies, method, ...) end

local function pause(ms) call('PAUSE', raw(WALL), float(ms / 1000)) end

local function clock(ms) return ('%02d:%02d'):format(ms // 60000, ms // 1000 % 60) end
local function percent(n) return n .. '%' end

-- each part of the Elite Challenge: its text, how its numbers are written, the text when the target is none at all
local ELITE = {
    time = { 'CELEB_EL_COMPT', clock }, vehDamage = { 'CELEB_EL_VEHDM', percent, 'CELEB_EL_NVEHDM' },
    pedDamage = { 'CELEB_EL_RCHDM', percent, 'CELEB_EL_NRCHDM' }, extraction = { 'CELEB_EL_EXTTM', clock },
    kills = { 'CELEB_EL_KLLEN', tostring }, noose = { 'CELEB_EL_NOOSE' }, noDeaths = { 'CELEB_EL_NODIE' },
    cash = { 'CELEB_EL_BAG' }, restart = { 'CELEB_EL_NOQR', void = true }, tripSkip = { 'CELEB_EL_NOTRIP', void = true },
}
local ORDER = { 'tripSkip', 'restart', 'time', 'vehDamage', 'pedDamage', 'extraction', 'kills', 'noose', 'noDeaths', 'cash' }

--- The finale's counter of cash, step by step. Returns how long it takes.
local function cash(r)
    local ms, before = 0, 0
    call('CREATE_INCREMENTAL_CASH_ANIMATION', raw(WALL), raw('CASH'))
    -- result: 1 met, 2 missed, 3 neither; sound: theirs, by number
    local function step(now, top, bottom, actual, result, sound, long)
        call('ADD_INCREMENTAL_CASH_WON_STEP', raw(WALL), raw('CASH'), float(before), float(now), top, bottom or raw(''),
             raw(actual or ''), result, sound)
        before, ms = now, ms + (long or 3000)
    end
    step(r.take.most, label('CELEB_POTENTIAL_TAKE'), nil, nil, 3, 3, 3333)
    step(r.take.actual, label('CELEB_ACTUAL_TAKE'), nil, nil, 3, 4)
    step(r.take.mine, label('PER_CELEB_CUT_TAKE', math.floor(r.take.cut)), nil, nil, 3, 5)
    if r.elite then
        local parts, void, first = {}, false, true
        for _, p in ipairs(r.elite.parts) do
            parts[p.what] = p
            void = void or ELITE[p.what] ~= nil and ELITE[p.what].void == true
        end
        for _, what in ipairs(ORDER) do
            local p, e = parts[what], ELITE[what]
            if p and (not void or e.void) then
                local text = e[3] and (p.target or 0) <= 0 and e[3] or e[1]
                local shown = e[2] and p.target
                step(before, label(void and 'CELEB_ELITE_CH_V' or 'CELEB_ELITE_CH'), label(text, shown and e[2](p.target) or nil),
                     shown and e[2](p.actual or 0) or nil, p.ok and 1 or 2, first and 6 or p.ok and 1 or 2)
                first = false
            end
        end
        if not void then
            step(before + (r.elite.done and r.elite.reward or 0), label(r.elite.done and 'CELEB_EL_CH_P' or 'CELEB_EL_CH_F'),
                 nil, nil, 3, r.elite.done and 6 or 2)
        end
    end
    step(before, label('CELEB_TOTAL_EARNED'), nil, nil, 3, 7, 3333)
    call('ADD_INCREMENTAL_CASH_ANIMATION_TO_WALL', raw(WALL), raw('CASH'))
    pause(ms)
    return ms
end

--- The medals, then the pay or the finale's counter. Returns how long they take.
local function results(r)
    call('CREATE_STAT_TABLE', raw(WALL), raw('st2'))
    for _, m in ipairs(r.medals or {}) do
        local medal = MEDAL[m.medal]
        call('ADD_STAT_TO_TABLE', raw(WALL), raw('st2'), raw(m.name), medal[1], true, false, false, false, raw(medal[2]))
    end
    call('ADD_STAT_TABLE_TO_WALL', raw(WALL), raw('st2'))
    local ms = math.max((WIPE_MS + DISPLAY_MS) * #(r.medals or {}) + WIPE_MS, DISPLAY_MS + WIPE_MS)
    pause(ms)
    if r.take then ms = ms + WIPE_MS + cash(r)
    elseif not r.leader then
        call('ADD_CASH_WON_TO_WALL', raw(WALL), 'CELEB_PAYMENT', r.pay or 0, 0, 'left')
        ms = ms + DISPLAY_MS + WIPE_MS
    end
    return ms
end

--- All of it. Returns how long it should be up, at the most.
local function fill(r)
    call('CLEANUP', raw(WALL))
    ResetGlobalActionscriptFlag(FLAG)
    call('CREATE_STAT_WALL', raw(WALL), raw('HUD_COLOUR_HSHARD'), r.failed and 2 or r.finale and 3 or 1)
    call('ADD_MISSION_RESULT_TO_WALL', raw(WALL), r.finale and 'CELEB_HEIST' or 'FMMC_RSTAR_HP', r.failed and 'CELEB_FAILED' or 'CELEB_PASSED',
         raw(r.failed and M.failWhy or ''), true)
    local ms = DISPLAY_MS + WIPE_MS
    if not r.failed then ms = ms + results(r)
    elseif not r.finale and not r.leader then              -- (a setup's pay for the time put in)
        call('ADD_CASH_WON_TO_WALL', raw(WALL), 'CELEB_PAYMENT', r.pay or 0, 0, 'left')
        ms = ms + DISPLAY_MS + WIPE_MS
    end
    call('CREATE_STAT_TABLE', raw(WALL), raw('st4'))                       -- (their empty last page: the wall falls away on it)
    call('ADD_STAT_TABLE_TO_WALL', raw(WALL), raw('st4'))
    call('ADD_BACKGROUND_TO_WALL', raw(WALL), 75, 2)
    call('SHOW_STAT_WALL', raw(WALL))
    return ms + 16000
end

-- ---- showing it -----------------------------------------------------------------------------------------------------

local function effect(name)
    for _, fx in ipairs(EFFECTS) do
        if fx ~= name then AnimpostfxStop(fx) end
    end
    if name then AnimpostfxPlay(name, 0, true) end
end

local mixed                                       -- the audio scene on (their SET_CELEBRATION_AUDIO_STAGE: one at a time)
local function mix(name)
    if mixed then StopAudioScene(mixed) end
    mixed = name
    if name then StartAudioScene(name) end
end

local function draw()
    DrawScaleformMovieFullscreenMasked(movies[1], movies[2], 255, 255, 255, 255)
    DrawScaleformMovieFullscreen(movies[3], 255, 255, 255, 255, 0)
end

local function hideRest()
    HideHudAndRadarThisFrame()
    HideHelpTextThisFrame()
    ThefeedHideThisFrame()
    for _, part in ipairs({ 1, 2, 3, 4, 13, 11, 12, 15 }) do HideHudComponentThisFrame(part) end
    DisableAllControlActions(0)
    DisableAllControlActions(2)
end

-- ---- the picture behind it ------------------------------------------------------------------------------------------
-- After an ending scene that scene's own picture stands still, 450 ms before its end (their START_CELEBRATION_SCREEN;
-- client/mocap.lua calls M.freezeWall). With none, and when the mission failed: a camera before the player's face
-- (their PLACE_CAMERA_FOR_CELEBRATION_SCREEN), or the cinematic one in a vehicle.

local frozen, faceCam, cinematic

--- The picture stands still, with its sound and its effect. kind: 'finale' or not; failed.
function M.freezeWall(kind, failed)
    if frozen then return end
    frozen = true
    ClearHelp(true)
    local near, far = GetFinalRenderedCamNearDof(), GetFinalRenderedCamFarDof()
    TogglePausedRenderphases(false)
    SetHidofOverride(true, true, 0.0, near + 0.0, far + 0.0, far + 25.0)
    PlaySoundFrontend(-1, 'Pre_Screen_Stinger', ('DLC_HEISTS_%s_SCREEN_SOUNDS'):format(failed and 'FAILED' or kind == 'finale' and 'FINALE' or 'PREP'), false)
    effect(failed and 'HeistCelebFail' or 'HeistCelebPass')
    CreateThread(function()
        while frozen do
            hideRest()
            Wait(0)
        end
    end)
end

--- And moves again (call it with the screen black).
function M.thawWall()
    if frozen then
        frozen = nil
        TogglePausedRenderphases(true)
        SetHidofOverride(false, false, 0.0, 0.0, 0.0, 0.0)
        effect(nil)
    end
    if faceCam then
        RenderScriptCams(false, false, 0, true, false)
        DestroyCam(faceCam, false)
        faceCam = nil
    end
    if cinematic then
        SetCinematicModeActive(false)
        cinematic = nil
    end
end

local function unit(v) return v / #v end

-- { the camera's place from the player, what it looks at, its field of view, where the player looks, with the whole head }
local FACE = {
    { vec3(0.6428, 1.0178, 0.0411), vec3(-0.3699, -1.5251, 1.2691), 34.3832, vec3(1.3494, 0.8708, 0.3814) },
    { vec3(0.6768, 0.9824, 0.1864), vec3(-1.3043, -1.0657, 1.1243), 34.3832, unit(vec3(0.2657, 1.3743, 0.3640)) * 5.0, true },
    { vec3(0.2419, 1.1082, 0.5226), vec3(0.1327, -1.8846, 0.6999), 34.3832, vec3(0.5182, 1.1454, 0.4312) },
    { vec3(0.6216, 0.9493, 0.4129), vec3(-1.4273, -1.1768, 0.9439), 34.3832, unit(vec3(0.4529, 1.0868, 0.3650)) * 5.0, true },
    { vec3(1.7091, 1.1087, 0.3014), vec3(-1.0311, -0.1093, 0.3918), 34.3832, unit(vec3(1.3811, 1.7491, 0.2960)) * 5.0, true },
    { vec3(0.7036, 1.7661, 0.2981), vec3(0.2668, -1.2009, 0.3770), 34.3832, vec3(1.3494, 0.8708, 0.3814) },
}
-- (in cover, by its height; the other way round facing right)
local FACE_HIGH = {
    { vec3(-0.5356, 1.4423, 0.3999), vec3(0.9181, -1.1788, 0.5275), 29.2736 },
    { vec3(0.0181, 1.4527, 0.4043), vec3(-0.1861, -1.5314, 0.6351), 29.2736 },
    { vec3(-0.5997, 1.0214, 0.4170), vec3(1.4133, -1.1792, 0.7419), 29.2736 },
}
local FACE_LOW = {
    { vec3(-0.5893, 1.4073, -0.0900), vec3(0.8156, -1.2407, -0.2103), 31.7183 },
    { vec3(-0.0030, 1.4062, -0.0960), vec3(-0.5691, -1.5399, -0.1137), 31.7183 },
    { vec3(-0.6984, 1.1364, -0.0971), vec3(1.2011, -1.1855, -0.1149), 31.7183 },
}
local FACE_TRIES = 6
local SEEN = 1 + 2 + 4 + 16 + 64 + 256            -- the map, vehicles, people, objects, glass, foliage
local FLAT_SHOES_Z = vec3(0.0, 0.0, -0.09)
local HEELS = { [0] = true, [6] = true, [7] = true, [8] = true, [12] = true, [14] = true }

local function highHeels(ped)
    if GetEntityModel(ped) ~= joaat('mp_f_freemode_01') then return false end
    local shoe = GetPedDrawableVariation(ped, 6)
    if HEELS[shoe] then return true end
    local item = GetHashNameForComponent(ped, 6, shoe, GetPedTextureVariation(ped, 6))
    return item ~= 0 and DoesShopPedApparelHaveRestrictionTag(item, joaat('HIGH_HEELS'), 0)
end

local function clearTo(ped, at)
    local me, going = GetEntityCoords(ped), GetEntityVelocity(ped)
    local speed = #going
    if speed > 0.5 then at = at + going / speed end
    local test = StartShapeTestSweptSphere(at.x, at.y, at.z, me.x, me.y, me.z, 0.25, SEEN, ped, 7)
    for _ = 1, 30 do
        local state, hit = GetShapeTestResult(test)
        if state ~= 1 then return state == 2 and (hit == 0 or hit == false) end
        Wait(0)
    end
    return false
end

local function facePlayer()
    local ped = PlayerPedId()
    if IsEntityDead(ped) or M.state and M.state.watch then return end
    if IsPedInAnyVehicle(ped, false) then
        if IsVehicleDriveable(GetVehiclePedIsIn(ped, false), false) then
            cinematic = true
            SetCinematicModeActive(true)
            Wait(0)
            Wait(0)
        end
        return
    end
    for _ = 1, FACE_TRIES do
        local cover = IsPedInCover(ped, false)
        local list = cover and (IsPedInHighCover(ped) and FACE_HIGH or FACE_LOW) or FACE
        local f = list[math.random(#list)]
        local from, look = f[1], f[2]
        if not cover and not highHeels(ped) then from, look = from + FLAT_SHOES_Z, look + FLAT_SHOES_Z end
        if cover and not IsPedInCoverFacingLeft(ped) then from, look = vec3(-from.x, from.y, from.z), vec3(-look.x, look.y, look.z) end
        local at = GetOffsetFromEntityInWorldCoords(ped, from.x, from.y, from.z)
        if clearTo(ped, at) and not IsPedFalling(ped) and not IsEntityInAir(ped) and not IsEntityInWater(ped) and not IsPedRagdoll(ped)
        and not IsPedClimbing(ped) then
            local me = GetEntityCoords(ped)
            local _, mine = GetGroundZFor_3dCoord(me.x, me.y, me.z, false)
            local _, its = GetGroundZFor_3dCoord(at.x, at.y, at.z, false)
            if math.abs(mine - its) <= 5.0 then
                faceCam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
                AttachCamToEntity(faceCam, ped, from.x, from.y, from.z, true)
                PointCamAtEntity(faceCam, ped, look.x, look.y, look.z, true)
                SetCamFov(faceCam, f[3])
                ShakeCam(faceCam, 'HAND_SHAKE', 0.3)
                SetCamNearClip(faceCam, 0.15)
                if f[4] then
                    local to = GetOffsetFromEntityInWorldCoords(ped, f[4].x, f[4].y, f[4].z)
                    TaskLookAtCoord(ped, to.x, to.y, to.z, 20000, f[5] and 2048 or 2048 + 8192, 2)
                end
                SetCamActive(faceCam, true)
                RenderScriptCams(true, false, 0, true, false)
                Wait(0)
                Wait(0)
                return
            end
        end
    end
end

local function show(r)
    local asked = GetGameTimer()
    movies = {}
    for i, name in ipairs({ 'HEIST_CELEBRATION_BG', 'HEIST_CELEBRATION_FG', 'HEIST_CELEBRATION' }) do movies[i] = RequestScaleformMovie(name) end
    local function loaded()
        for _, sf in ipairs(movies) do if not HasScaleformMovieLoaded(sf) then return false end end
        return RequestScriptAudioBank('HUD_321_GO', false, -1)
    end
    while not loaded() and GetGameTimer() - asked < 8000 do Wait(0) end
    if not loaded() or not M.state then return end          -- (or they have left the run meanwhile)
    -- the picture stands still, and a second later the wall comes in over it
    if not frozen then
        facePlayer()
        M.freezeWall(r.finale and 'finale', r.failed)
    end
    if not r.failed then PlaySoundFrontend(-1, 'Hit_1', 'LONG_PLAYER_SWITCH_SOUNDS', false) end
    if IsScreenFadedOut() or IsScreenFadingOut() then DoScreenFadeIn(500) end
    local t = GetGameTimer()
    while GetGameTimer() - t < 1000 do
        hideRest()
        Wait(0)
    end
    local most = fill(r)
    mix('DLC_HEIST_CELEB_STATS_SCENE')
    local came, fell, gone
    t = GetGameTimer()
    while GetGameTimer() - t < most and not (gone and GetGameTimer() - gone > 2000) do
        hideRest()
        draw()
        local flag = GetGlobalActionscriptFlag(FLAG)
        if not came and flag >= 1 then
            came = GetGameTimer()
            effect(r.failed and 'HeistCelebFailBW' or 'HeistCelebPassBW')
            TriggerMusicEvent('HEIST_STATS_SCREEN_START')
        end
        if not fell and flag >= 3 then
            fell = GetGameTimer()
            effect('HeistCelebEnd')
            TriggerMusicEvent('HEIST_STATS_SCREEN_STOP')
        end
        if flag == 5 then gone = gone or GetGameTimer() end
        Wait(0)
    end
    if came and not fell then TriggerMusicEvent('HEIST_STATS_SCREEN_STOP') end
    M.lastWall = { ms = GetGameTimer() - t, most = most, came = came and came - t, fell = fell and fell - t, gone = gone and gone - t }
end

--- Show it and, once it is over, leave the screen black and tell the server (the run ends with the last of the crew).
local function celebrate(r)
    if on or not M.state then return false end
    on = true
    CreateThread(function()
        local ok, err = pcall(show, r)
        if not ok then print(('^1[pd_mission] results screen: %s^7'):format(tostring(err))) end
        if M.state then
            DoScreenFadeOut(500)
            while not IsScreenFadedOut() do Wait(0) end
        end
        if #movies > 0 then pcall(call, 'CLEANUP', raw(WALL)) end
        M.thawWall()
        effect(nil)
        if r.finale and not r.failed and M.state and #movies > 0 then
            mix('DLC_HEIST_POST_STATS_SCREEN_FADE_WHITE_SCENE')
            ok, err = pcall(M.toast, { call = call, raw = raw, float = float, effect = effect, mix = mix, draw = draw, flag = FLAG })
            if not ok then print(('^1[pd_mission] toast: %s^7'):format(tostring(err))) end
            pcall(call, 'CLEANUP', raw('WINNER'))
        end
        for _, sf in ipairs(movies) do SetScaleformMovieAsNoLongerNeeded(sf) end
        movies = {}
        effect(nil)
        ReleaseNamedScriptAudioBank('HUD_321_GO')
        on = false
        TriggerServerEvent('pd_mission:server:wallSeen')
        -- (the run's end brings the picture back: client/wall.lua. If it doesn't come:)
        local t = GetGameTimer()
        while M.state and not M.restoring and GetGameTimer() - t < 20000 do Wait(100) end
        if not M.restoring and IsScreenFadedOut() then DoScreenFadeIn(500) end
        while M.restoring do Wait(0) end
        mix(nil)
    end)
    return true
end

exports('celebrate', celebrate)
exports('celebrating', function() return on end)
exports('devWallTimes', function() return M.lastWall end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() or not on and not frozen then return end
    M.thawWall()
    effect(nil)
    mix(nil)
    DoScreenFadeIn(0)
end)
