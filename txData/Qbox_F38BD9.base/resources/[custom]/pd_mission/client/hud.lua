-- What the player sees of the rules: the objective text (GTA's own objective line), blips with GPS routes on what
-- to go for, coronas at locations and drop-offs, and the end message.

local L = Mission.LOGIC
local BLIP_OBJECTIVE, BLIP_FRIEND, BLIP_VEHICLE, BLIP_ENEMY = 5, 3, 3, 1   -- yellow, blue, blue, red
local CORONA_RANGE = 150.0
local blips = {}                    -- key -> { blip, entity }

local function text(t)
    BeginTextCommandPrint('STRING')
    AddTextComponentSubstringPlayerName(t)
    EndTextCommandPrint(60000, true)
end

local function wantBlip(want, key, kind, entity, pos, colour, route)
    want[key] = { kind = kind, entity = entity, pos = pos, colour = colour, route = route }
end

--- What blips the current rule wants, by key.
local function wanted()
    local want, s = {}, M.state
    if not s or s.phase ~= 'running' or not M.mission then return want end
    local me, veh = M.serverId(), GetVehiclePedIsIn(PlayerPedId(), false)
    local drop = s.drop
    local delivering = false
    local team = M.mission.teams[s.team + 1]
    local waits = team and s.rule >= 0 and (team.text[s.rule + 1] or ''):lower():find('^%s*wait') ~= nil
    for _, ob in ipairs(s.objectives or {}) do
        if not ob.done then
            local key = ob.kind .. ob.i
            local d = M.mission[ob.kind][ob.i + 1]
            if ob.kind == 'locations' and ob.places then      -- the heist apartment: the leader's front doors
                for n, at in ipairs(ob.places) do wantBlip(want, key .. '_' .. n, 'coord', nil, Mission.vec(at), BLIP_OBJECTIVE, n == 1) end
            elseif ob.kind == 'locations' and ob.logic == L.LEAVE_LOCATION then      -- the area to get out of: no way to its middle
                wantBlip(want, key, 'around', nil, Mission.vec(d.pos), BLIP_OBJECTIVE, false)
                want[key].radius = (d.radius or 3.0) + 0.0
            elseif ob.kind == 'locations' then
                wantBlip(want, key, 'coord', nil, Mission.vec(d.pos), BLIP_OBJECTIVE, true)
            -- (not "Wait for your team": theirs hangs that rule on a hidden stand-in object, nowhere in particular)
            elseif ob.kind ~= 'playerRules' and not (ob.kind == 'objects' and ob.logic == L.PROTECT and waits) then
                local e = M.entity(ob.kind, ob.i)
                if ob.logic == L.GET_AND_DELIVER and ob.kind == 'peds' and s.collected[tostring(ob.i)] == me then
                    delivering = true
                elseif ob.logic == L.GET_AND_DELIVER and ob.kind == 'objects' and s.carried and s.carried[tostring(ob.i)] then
                    if s.carried[tostring(ob.i)] == me then delivering = true end      -- a teammate has it: no blip
                elseif ob.logic == L.GET_AND_DELIVER and ob.kind == 'vehicles' and e and veh == e then
                    delivering = true
                else
                    local colour = ob.logic == L.KILL and BLIP_ENEMY or ob.kind == 'vehicles' and BLIP_VEHICLE or BLIP_FRIEND
                    wantBlip(want, key, 'entity', e, Mission.vec(d.pos), colour, ob.kind == 'vehicles')
                end
            end
        end
    end
    if delivering and drop then
        if drop.type == Mission.DROP.VEHICLE and drop.vehicle and drop.vehicle >= 0 then
            local d = M.mission.vehicles[drop.vehicle + 1]
            wantBlip(want, 'dropveh', 'entity', M.entity('vehicles', drop.vehicle), Mission.vec(d.pos), BLIP_VEHICLE, true)
        elseif drop.garages then
            for n, g in ipairs(drop.garages) do wantBlip(want, 'garage' .. n, 'coord', nil, Mission.vec(g), BLIP_OBJECTIVE, n == 1) end
        elseif drop.type == Mission.DROP.AREA and drop.pos and drop.pos2 then
            -- their blip for an area drop-off: its middle (vDropOff + vDropOff2) / 2; no corona (areas are big)
            local mid = (Mission.vec(drop.pos) + Mission.vec(drop.pos2)) / 2
            wantBlip(want, 'droparea', 'area', nil, mid, BLIP_OBJECTIVE, true)
        elseif drop.pos then
            wantBlip(want, 'drop', 'coord', nil, Mission.vec(drop.pos), BLIP_OBJECTIVE, true)
        end
    end
    -- One route: to the nearest of several vehicles (kept until another is clearly nearer).
    local here, best, bestD = GetEntityCoords(PlayerPedId()), nil, nil
    for key, w in pairs(want) do
        if w.route and w.kind == 'entity' then
            local dist = #((w.entity and GetEntityCoords(w.entity) or w.pos) - here) * (blips[key] and blips[key].route and 0.7 or 1.0)
            if not bestD or dist < bestD then best, bestD = key, dist end
        end
    end
    for key, w in pairs(want) do
        if w.route and w.kind == 'entity' and key ~= best then w.route = false end
    end
    return want
end

local function setRoute(b, w)
    SetBlipRoute(b, w.route == true)
    if w.route then SetBlipRouteColour(b, w.colour) end
end

local function makeBlip(w)
    local b
    if w.kind == 'around' then
        b = AddBlipForRadius(w.pos.x, w.pos.y, w.pos.z, w.radius)
        SetBlipAlpha(b, 100)
    else
        b = (w.kind == 'entity' and w.entity) and AddBlipForEntity(w.entity) or AddBlipForCoord(w.pos.x, w.pos.y, w.pos.z)
    end
    SetBlipColour(b, w.colour)
    if w.route then setRoute(b, w) end
    return b
end

local function refreshBlips()
    local want = wanted()
    for key, have in pairs(blips) do
        local w = want[key]
        local moved = w and not w.entity and #(w.pos - have.pos) > 0.5         -- (the next drop-off, under the same key)
        if not w or (w.kind == 'entity' and w.entity ~= have.entity) or w.colour ~= have.colour or moved then
            RemoveBlip(have.blip)
            blips[key] = nil
        elseif (w.route == true) ~= have.route then
            setRoute(have.blip, w)
            have.route = w.route == true
        end
    end
    local n = 0
    for key, w in pairs(want) do
        if not blips[key] then blips[key] = { blip = makeBlip(w), entity = w.entity, colour = w.colour, pos = w.pos, route = w.route == true } end
        n = n + 1
    end
    M.blipCount = n
    M.coronas = {}
    for _, w in pairs(want) do
        if w.kind == 'coord' then M.coronas[#M.coronas + 1] = w.pos end
    end
end

local function clearBlips()
    for key, have in pairs(blips) do
        RemoveBlip(have.blip)
        blips[key] = nil
    end
    M.coronas, M.blipCount = {}, 0
end

--- Who holds the rule's get-and-deliver objective: 'me', 'team' or nil.
local function holder(s)
    local me, veh = M.serverId(), GetVehiclePedIsIn(PlayerPedId(), false)
    local who
    for _, ob in ipairs(s.objectives or {}) do
        if ob.logic == L.GET_AND_DELIVER and not ob.done then
            if ob.kind == 'peds' or ob.kind == 'objects' then
                local c = (ob.kind == 'peds' and s.collected or s.carried or {})[tostring(ob.i)]
                if c == me then return 'me' end
                if c then who = 'team' end
            elseif ob.kind == 'vehicles' then
                local e = M.entity('vehicles', ob.i)
                if e and veh == e then return 'me' end
                if e and M.crewPed(GetPedInVehicleSeat(e, -1)) then who = 'team' end      -- (not its own driver, nor a body)
            end
        end
    end
    return who
end

--- The current rule's objective text, sent again when it changes: their tl63Objective, or once the rule's objective
--- is held (a ped collected, the vehicle driven) tl63Objective1 for the holder and tl63Objective2 for the rest
--- of the team (Scope Out: "Collect Lester." / "Take Lester to the Fleeca Bank.").
local function refreshText()
    local s = M.state
    local t = ''
    if s and s.phase == 'running' and M.mission then
        local team = M.mission.teams[s.team + 1]
        if team and s.rule >= 0 and s.rule < team.rules then
            local r = s.rule + 1
            local held = holder(s)
            t = team.text[r] or ''
            if s.loseCops then t = M.label('MC_LOSE_COPS', 'Lose the Cops.')  -- theirs, while the team is wanted
            elseif held == 'me' and (team.text1[r] or '') ~= '' then t = team.text1[r]
            elseif held == 'team' then t = (team.text2[r] or '') ~= '' and team.text2[r] or (team.text1[r] or '') ~= '' and team.text1[r] or t end
        end
    end
    if M.hideText then t = '' end                        -- a minigame's full screen (theirs clears the objective text)
    -- Printed again when it changes, before its minute runs out, and whenever the game isn't showing it (a line
    -- printed under the start's black screen was gone when the picture came back).
    local missing = t ~= '' and t ~= ' ' and not IsMessageBeingDisplayed() and IsScreenFadedIn() and GetGameTimer() - (M.textAt or 0) > 1000
    if t ~= M.hudText or missing or (t ~= '' and GetGameTimer() - (M.textAt or 0) > 50000) then
        M.hudText, M.textAt = t, GetGameTimer()
        if t ~= '' and t ~= ' ' then text(t) else ClearPrints() end
    end
end

local function bigMessage(title, subtitle)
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
        PlaySoundFrontend(-1, title:find('PASSED') and 'Mission_Pass_Notify' or 'ScreenFlash', 'DLC_HEISTS_GENERAL_FRONTEND_SOUNDS', true)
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
    local lastPhase
    while true do
        local s = M.state
        if s then
            refreshText()
            if M.changed or GetGameTimer() - (M.blipsAt or 0) > 500 then
                M.changed, M.blipsAt = false, GetGameTimer()
                refreshBlips()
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
            local held = s.phase == 'passed' and M.mission and M.mission.endMocap and M.endSceneDone ~= s.sid
            if s.phase ~= lastPhase and not held then
                if s.phase == 'passed' then bigMessage('~y~MISSION PASSED', M.mission and M.mission.name or '')
                elseif s.phase == 'failed' then
                    -- a reason that is one of their labels (LDEADVEH...) is shown as the game's text for it
                    local why = s.reason or ''
                    if why ~= '' and DoesTextLabelExist(why) then why = GetLabelText(why) end
                    bigMessage('~r~MISSION FAILED', why)
                end
                lastPhase = s.phase
            end
            -- Lives left, as Online's bar (their label MBOX_LIVES0), while the run is on and lives are counted.
            if s.phase == 'running' and not M.hideBars then               -- (a minigame's own screen hides them)
                local bars = {}
                -- theirs titles it with the team's name (label MBOX_LIVES0 is just "~a~"); Online's heists read TEAM LIVES
                if s.lives and s.lives >= 0 then
                    bars[1] = { label = M.mission and M.mission.livesMode == 'player' and GetLabelText('MBOX_YOUR') or 'TEAM LIVES',
                                value = tostring(s.lives) }
                end
                for _, bar in ipairs(M.extraBars or {}) do bars[#bars + 1] = bar end
                for _, ob in ipairs(s.objectives or {}) do          -- a place being captured: how far along
                    if ob.logic == L.CAPTURE and ob.progress and not ob.done then
                        bars[#bars + 1] = { label = 'CAPTURING', value = ('%d%%'):format(ob.progress * 5) }
                    end
                end
                Bars.draw(bars)
            end
            for _, p in ipairs(M.coronas or {}) do
                if #(GetEntityCoords(PlayerPedId()) - p) < CORONA_RANGE then
                    DrawMarker(1, p.x, p.y, p.z - 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 3.0, 3.0, 1.2, 240, 200, 80, 140,
                               false, false, 2, false, nil, nil, false)
                end
            end
            Wait(0)
        else
            if lastPhase then
                clearBlips()
                ClearPrints()
                M.hudText, lastPhase = nil, nil
            end
            Wait(250)
        end
    end
end)
