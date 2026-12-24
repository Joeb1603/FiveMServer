-- What the player reads of the rules: the objective text (GTA's own objective line), the lives and capture bars, the
-- retry choice and the end message. The blips and markers are client/blips.lua's.

local L = Mission.LOGIC
local TEXT_DELAY_MS = 1250          -- their OBJECTIVE_TEXT_DELAY: a new text because somebody picked something up or got in
local CONTEXT_MS = 100
local BLIPS_MS = 500

local function text(t)
    BeginTextCommandPrint('STRING')
    AddTextComponentSubstringPlayerName(t)
    EndTextCommandPrint(60000, true)
end

-- Their own words for a rule that has none (PRINT_NORMAL_OBJECTIVE), one thing or several.
local DEFAULTS = {
    ['locations' .. L.GO_TO] = { 'MC_GOTO_LOC', 'MC_GOTO_LOCS' }, ['locations' .. L.LEAVE_LOCATION] = { 'MC_LVELOC', 'MC_LVELOC' },
    ['locations' .. L.CAPTURE] = { 'MC_CON_AREA', 'MC_CON_AREAS' }, ['peds' .. L.GO_TO] = { 'MC_GOTO_PED', 'MC_GOTO_PEDS' },
    ['vehicles' .. L.GO_TO] = { 'MC_GOTO_VEH', 'MC_GOTO_VEHS' }, ['objects' .. L.GO_TO] = { 'MC_GOTO_OBJ', 'MC_GOTO_OBJS' },
    ['peds' .. L.KILL] = { 'MC_K_PED', 'MC_K_PEDS' }, ['vehicles' .. L.KILL] = { 'MC_K_VEH', 'MC_K_VEHS' }, ['objects' .. L.KILL] = { 'MC_K_OBJ', 'MC_K_OBJS' },
    ['peds' .. L.PROTECT] = { 'MC_P_PED', 'MC_P_PEDS' }, ['vehicles' .. L.PROTECT] = { 'MC_P_VEH', 'MC_P_VEHS' }, ['objects' .. L.PROTECT] = { 'MC_P_OBJ', 'MC_P_OBJS' },
    ['peds' .. L.GET_AND_DELIVER] = { 'MC_C_PED', 'MC_C_PEDS' }, ['vehicles' .. L.GET_AND_DELIVER] = { 'MC_C_VEH', 'MC_C_VEHS' },
    ['objects' .. L.GET_AND_DELIVER] = { 'MC_C_OBJ', 'MC_C_OBJS' },
}
-- Theirs for whoever helps the one who has it.
local HELP = { peds = 'MC_HD_PED', vehicles = 'MC_HD_VEH', objects = 'MC_HD_OBJ' }

local function filled(...)
    for _, t in ipairs({ ... }) do
        if t and t ~= '' then return t end
    end
    return ''
end

--- Their wait for the rest of the crew to get in, with the rule's own word for the vehicle.
local function waitText(c)
    local thing = c.team.thing[c.r + 1]
    if thing ~= '' and DoesTextLabelExist('MC_WTCLCUST') then return (GetLabelText('MC_WTCLCUST'):gsub('~a~', function() return thing end)) end
    return M.label('MC_WTCL', 'Wait for your crew to get in.')
end

--- The current rule's text for the local player: their tl63Objective; tl63Objective1 for whoever has the thing (or
--- rides with them), is in the place or at the minigame; tl63Objective2 for the others, once all of it is held.
local function ruleText(c)
    if c.bounds then return M.boundsText(), true end
    if c.lose == 'me' then return M.label('MC_LOSE_COPS', 'Lose the Cops.'), true end
    if c.lose == 'team' then return M.label('MC_HLOSE_COP', 'Help lose the Cops.'), true end
    if c.chased then return M.label(c.team.chase[c.r + 1].label, 'Lose the gang.'), true end
    local n = c.r + 1
    local main, one, two = c.team.text[n] or '', c.team.text1[n] or '', c.team.text2[n] or ''
    local first, left = nil, 0
    for _, ob in ipairs(c.s.objectives or {}) do
        if not ob.done then
            first = first or ob
            left = left + 1
        end
    end
    if first then
        local names = DEFAULTS[first.kind .. first.logic]
        if main == '' and first.logic == L.GET_MASKS then      -- everybody has the mask client/mask.lua puts on: never "buy one"
            local on = GetPedDrawableVariation(c.ped, 1) > 0
            main = M.label(on and 'MC_WAIT_MASK' or 'MC_GET_MASK', '')
        end
        if main == '' and names and DoesTextLabelExist(names[left > 1 and 2 or 1]) then main = GetLabelText(names[left > 1 and 2 or 1]) end
    end
    if c.wants > 0 then
        if c.carry or c.with then
            if c.waits then return c.deliver and waitText(c) or filled(one, M.label('MC_VEH_WT', ''), main) end
            return c.deliver and c.enough and filled(one, main) or main
        end
        if c.deliver and c.held >= c.wants and c.crew > 1 then return filled(two, M.label(HELP[c.deliver], ''), main) end
        return main
    end
    if first and first.kind == 'locations' and not first.places then
        for _, ob in ipairs(c.s.objectives) do
            local d = ob.kind == 'locations' and c.m.locations[ob.i + 1]
            if d and not ob.done then
                local inside = M.inLocation(c, d)
                if ob.logic == L.GO_TO and not M.inNeededVehicle(c, d) then return filled(one, main) end
                if ob.logic == L.GO_TO and M.arrivedAt(c, d) and c.crew > 1 and (d.look.whole and d.look.whole[c.t + 1] or 0) ~= 0 then
                    return filled(one, M.label('MC_WAIT_T', ''), main)
                end
                if ob.logic == L.CAPTURE and inside then return filled(one, main) end
                if ob.logic == L.LEAVE_LOCATION and not inside and c.crew > 1 then return filled(one, M.label('MC_WAIT_TL', ''), main) end
            end
        end
    elseif first and first.logic == L.MINIGAME then
        local others = 0
        for _, ob in ipairs(c.s.objectives) do
            local who = not ob.done and c.s.working and c.s.working[ob.kind .. ob.i]
            if who == c.me then return filled(one, main) end
            if who then others = others + 1 end
        end
        if others >= left and c.crew > 1 then return filled(two, main) end
    end
    return main
end

local shown = {}                    -- the text wanted, for which rule, and since when another has been

--- Send the objective text when it changes, before its minute runs out, and whenever the game isn't showing it (a line
--- printed under the start's black screen was gone when the picture came back).
local function refreshText(c)
    local t, now = '', GetGameTimer()
    if c then
        local at
        t, at = ruleText(c)
        if shown.rule == c.r and shown.text and shown.text ~= t and not at and not shown.lose then
            shown.since = shown.since or now
            if now - shown.since < TEXT_DELAY_MS then t = shown.text end
        else
            shown.since = nil
        end
        if shown.text ~= t then shown.since = nil end
        shown.rule, shown.text, shown.lose = c.r, t, at
    else
        shown = {}
    end
    if M.hideText or M.inRetry then t = '' end                        -- a minigame's full screen (theirs clears the objective text)
    local missing = t ~= '' and t ~= ' ' and not IsMessageBeingDisplayed() and IsScreenFadedIn() and now - (M.textAt or 0) > 1000
    if t ~= M.hudText or missing or (t ~= '' and now - (M.textAt or 0) > 50000) then
        M.hudText, M.textAt = t, now
        if t ~= '' and t ~= ' ' then text(t) else ClearPrints() end
    end
end

local function bigMessage(title, subtitle, quiet)
    local phase, attempt = M.state and M.state.phase, M.state and M.state.attempt
    -- (up until its time, or until the run goes on: a retry taken meanwhile)
    local function on() return not M.state or M.state.phase == phase and M.state.attempt == attempt end
    CreateThread(function()
        local sf = RequestScaleformMovie('MP_BIG_MESSAGE_FREEMODE')
        local asked = GetGameTimer()
        while not HasScaleformMovieLoaded(sf) and GetGameTimer() - asked < 5000 and on() do Wait(0) end
        if not HasScaleformMovieLoaded(sf) or not on() then SetScaleformMovieAsNoLongerNeeded(sf) return end
        BeginScaleformMovieMethod(sf, 'SHOW_SHARD_WASTED_MP_MESSAGE')
        ScaleformMovieMethodAddParamPlayerNameString(title)
        ScaleformMovieMethodAddParamPlayerNameString(subtitle)
        EndScaleformMovieMethod()
        if not quiet then PlaySoundFrontend(-1, title:find('PASSED') and 'Mission_Pass_Notify' or 'ScreenFlash', 'DLC_HEISTS_GENERAL_FRONTEND_SOUNDS', true) end
        local t = GetGameTimer()
        while GetGameTimer() - t < 6000 and on() do
            DrawScaleformMovieFullscreen(sf, 255, 255, 255, 255, 0)
            Wait(0)
        end
        SetScaleformMovieAsNoLongerNeeded(sf)
    end)
end

local CHOICE_AFTER_MS = 2000         -- the fail's choice takes no key before this: Enter and B are fighting keys too
local QUIT_AGAIN_MS = 6000

CreateThread(function()
    local lastPhase, noneSince
    while true do
        local s = M.state
        if s then
            local now = GetGameTimer()
            if M.changed or now - (M.contextAt or 0) > CONTEXT_MS then
                M.contextAt = now
                local c = M.context()
                refreshText(c)
                M.refreshMarkers(c)
                if M.changed or now - (M.blipsAt or 0) > BLIPS_MS then
                    M.changed, M.blipsAt = false, now
                    M.refreshBlips(c)
                end
            end
            -- A fail: the leader chooses a retry (their quick restart) or to end it.
            if s.phase == 'failed' and s.retryMs then
                M.failedAt = M.failedAt or GetGameTimer()
                local asking = M.quitAsked and GetGameTimer() - M.quitAsked < QUIT_AGAIN_MS
                BeginTextCommandDisplayHelp('STRING')
                AddTextComponentSubstringPlayerName(s.leader == M.serverId()
                    and (asking and 'Press ~INPUT_FRONTEND_CANCEL~ again to quit the heist, or ~INPUT_FRONTEND_ACCEPT~ to retry.'
                        or 'Press ~INPUT_FRONTEND_ACCEPT~ to retry or ~INPUT_FRONTEND_CANCEL~ to quit.')
                    or 'Waiting for the heist leader to retry or quit.')
                EndTextCommandDisplayHelp(0, false, false, -1)
                if s.leader == M.serverId() and not M.retrySent and GetGameTimer() - M.failedAt > CHOICE_AFTER_MS then
                    local again = IsControlJustPressed(2, 201) and true or false      -- natives answer 1, the server wants true
                    local quit = IsControlJustPressed(2, 202) and true or false
                    if quit and not asking then
                        M.quitAsked, quit = GetGameTimer(), false
                    end
                    if again or quit then
                        M.retrySent = true
                        TriggerServerEvent('pd_mission:server:retry', again)
                    end
                end
            else
                M.retrySent, M.failedAt, M.quitAsked = nil, nil, nil
            end
            -- (a passed run's end cutscene plays first: client/mocap.lua)
            local held = s.phase == 'passed' and M.mission and M.mission.endMocap and M.endSceneDone ~= M.runKey(s)
            if s.phase ~= lastPhase and not held then
                -- (with a results screen, that says it: client/celebration.lua)
                if s.phase == 'passed' and not s.more and not s.wall then bigMessage('~y~MISSION PASSED', M.mission and M.mission.name or '', M.passHeard == M.runKey(s))
                elseif s.phase == 'failed' then
                    -- a reason that is one of their labels (LDEADVEH...) is shown as the game's text for it
                    local why = s.reason or ''
                    if why == 'GNWTDLPART' and s.failedBy then      -- (who the cops saw: you, or a name)
                        if s.failedBy.id == M.serverId() then why = 'GNWTDLYOU'
                        else why = GetLabelText(why):gsub('~a~', function() return s.failedBy.name end) end
                    end
                    -- (who alerted a guard, and whom: their WAGGRO* labels)
                    if why == 'WAGGROPED' or why == 'WAGGROCUST' or why == 'WBODYCUST' or why == 'LDEADPCUST' or why == 'LDESCUST' then
                        local by = s.failedBy or {}
                        local you = by.id == M.serverId()
                        local names = { by.ped }
                        if why == 'WAGGROPED' and by.id then why, names = you and 'WAGGROYOU' or 'WAGGROPART', { by.name }
                        elseif why == 'WAGGROCUST' and by.id then why, names = you and 'WAGYUCUST' or 'WAGRPRTC', you and { by.ped } or { by.name, by.ped } end
                        local n = 0
                        why = GetLabelText(why):gsub('~a~', function() n = n + 1 return names[n] or '' end)
                    end
                    if why ~= '' and DoesTextLabelExist(why) then why = GetLabelText(why) end
                    M.failWhy = why
                    bigMessage('~r~MISSION FAILED', why)
                end
                lastPhase = s.phase
            end
            -- Lives left, as Online's bar (their label MBOX_LIVES0), while the run is on and lives are counted.
            if s.phase == 'running' and not M.hideBars then               -- (a minigame's own screen hides them)
                local bars = {}
                -- the time left, lowest (their DRAW_GENERIC_TIMER at HUDORDER_BOTTOM, label MC_TIMEOL): the rule's own and
                -- the one over several rules, red for the last half minute; not on a rule that hides them
                local team = M.mission and M.mission.teams[s.team + 1]
                local hidden = team and s.rule < team.rules and team.noHud[s.rule + 1]
                if team then
                    for _, which in ipairs({ 'limit', 'clock' }) do
                        local ms = (not hidden or which == 'clock' and team.clockShown[s.rule + 1]) and M.timeLeft(which)
                        if ms then
                            bars[#bars + 1] = { label = GetLabelText('MC_TIMEOL'), value = ('%02d:%02d'):format(ms // 60000, ms // 1000 % 60),
                                                red = ms < 30000 }
                        end
                    end
                end
                -- (none once the team is past its last rule; the last one gone, red, and flashing for the first half minute)
                if s.lives and s.lives >= 0 and team and s.rule < team.rules then
                    if s.lives > 0 then noneSince = nil else noneSince = noneSince or GetGameTimer() end
                    local since = noneSince and GetGameTimer() - noneSince
                    bars[#bars + 1] = { label = GetLabelText(M.mission.livesMode == 'player' and 'MC_LIVES' or 'MC_TLIVES'),
                                value = tostring(s.lives), red = since and (since > 30000 or since // 500 % 2 == 0) }
                end
                for _, c in ipairs(not hidden and s.counters or {}) do
                    bars[#bars + 1] = c.of > 8 and { label = c.title, value = ('%d/%d'):format(c.n, c.of) } or { label = c.title, dots = { c.n, c.of } }
                end
                bars[#bars + 1] = M.boundsBar()
                for _, bar in ipairs(M.healthBars()) do bars[#bars + 1] = bar end
                bars[#bars + 1] = M.skipBar()
                bars[#bars + 1] = M.takeBar()
                bars[#bars + 1] = M.crowdBar()
                local swipe = M.swipeLeft()
                if swipe then bars[#bars + 1] = { label = GetLabelText('LOCK_TIME'), meter = swipe } end
                for _, bar in ipairs(M.extraBars or {}) do bars[#bars + 1] = bar end
                for _, ob in ipairs(s.objectives or {}) do          -- a place being captured: how far along
                    if ob.logic == L.CAPTURE and ob.progress and not ob.done then
                        bars[#bars + 1] = { label = 'CAPTURING', value = ('%d%%'):format(ob.progress * 5) }
                    end
                end
                if not IsCutsceneActive() and not M.inShots and not M.inRetry then Bars.draw(bars) end       -- (theirs: none during a cutscene)
            end
            M.drawMarkers()
            Wait(0)
        else
            if lastPhase then
                M.scenes.clean()
                M.clearBlips()
                ClearPrints()
                M.hudText, lastPhase = nil, nil
            end
            Wait(250)
        end
    end
end)

-- ---- the crew's messages ----------------------------------------------------------------------------------------

local TICKERS = { collected = { 'TCK_PCPVCUST', 'TCK_PCOLVEH' }, delivered = { 'TCK_PDELCUST', 'TCK_PDELVEH' },
                  arrived = { 'TCK_PARVCUST', 'TCK_PARVVEH' }, photographed = { 'TCK_PPHTCUST', 'TCK_PPHTVEH' } }

--- "Joe collected the Velum" above the map (server/rules.lua Rules.ticker): the mission's own name for the thing, or the
--- game's for its kind. A photo of somebody else's chimes too.
RegisterNetEvent('pd_mission:client:ticker', function(what, name, thing, mine)
    local labels = TICKERS[what]
    if not labels or not M.state then return end
    if what == 'photographed' and not mine then PlaySoundFrontend(-1, 'CHECKPOINT_PERFECT', 'HUD_MINI_GAME_SOUNDSET', false) end
    BeginTextCommandThefeedPost(thing ~= '' and labels[1] or labels[2])
    AddTextComponentSubstringPlayerName(name)
    if thing ~= '' then AddTextComponentSubstringPlayerName(thing) end
    EndTextCommandThefeedPostTicker(false, true)
end)

-- ---- what the player hears ---------------------------------------------------------------------------------------

local HIT = { [0] = 'CHECKPOINT_PERFECT', [1] = 'CHECKPOINT_NORMAL' }                    -- GOTO_HIT_SOUND_*: 2 none
local BOMB_DISARM = 3

--- At a place of the rule: a chime, another for a ring in the air.
RegisterNetEvent('pd_mission:client:arrived', function(sound, ring)
    if not M.state then return end
    if ring then
        PlaySoundFrontend(-1, 'Player_Collect', 'DLC_PILOT_MP_HUD_SOUNDS', false)
        StartAudioScene('DLC_PILOT_MP_COLLECT_FLAG_SCENE')
    elseif HIT[sound] then
        PlaySoundFrontend(-1, HIT[sound], 'HUD_MINI_GAME_SOUNDSET', false)
    elseif sound == BOMB_DISARM then
        PlaySoundFrontend(-1, 'Bomb_Disarmed', 'GTAO_Speed_Convoy_Soundset', false)
    end
end)

RegisterNetEvent('pd_mission:client:pickedUp', function()
    if M.state then PlaySoundFrontend(-1, 'Friend_Pick_Up', 'HUD_FRONTEND_MP_COLLECTABLE_SOUNDS', false) end
end)
