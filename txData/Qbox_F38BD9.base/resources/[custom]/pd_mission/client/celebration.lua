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

--- The same call to all three movies, as theirs. A plain string is the name of a text the movie looks up.
local function call(method, ...)
    local args = { ... }
    for _, sf in ipairs(movies) do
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
    -- the picture stands still (their FREEZE_SCREEN_FOR_CELEBRATION), and a second later the wall comes in over it
    ClearHelp(true)
    TogglePausedRenderphases(false)
    PlaySoundFrontend(-1, 'Pre_Screen_Stinger', ('DLC_HEISTS_%s_SCREEN_SOUNDS'):format(r.failed and 'FAILED' or r.finale and 'FINALE' or 'PREP'), false)
    effect(r.failed and 'HeistCelebFail' or 'HeistCelebPass')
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
        TogglePausedRenderphases(true)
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
    if res ~= GetCurrentResourceName() or not on then return end
    TogglePausedRenderphases(true)
    effect(nil)
    mix(nil)
    DoScreenFadeIn(0)
end)
