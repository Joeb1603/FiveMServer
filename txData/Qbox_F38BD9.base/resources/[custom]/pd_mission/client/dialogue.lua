-- The mission's dialogue triggers (their sDialogueTriggers: FM_Mission_Controller_Audio.sch), judged on each
-- member's own client as theirs are: Lester's lines over the earpiece, the mission peds' lines, help texts, and
-- the trigger that starts the phone hack. A trigger waits for its team's rule (that rule only, or from it on),
-- then for its other conditions (a place, the rule's midpoint, a delay, in or out of a vehicle, wanted gained
-- or lost...), plays once, and is done. What the members share is the server's: who has been near a trigger's
-- place (`dialogueNear`), the midpoints, the hack.
-- A conversation is the game's own: the root's numbered lines from its text block, each by the speaker its "SL"
-- label names, in the voice the mission gives that speaker number (`speakers`), subtitled.

local B = { INTERRUPTS = 1, LATER = 2, NOT_HEARD_T0 = 3, WANTED_LOSS = 7, WANTED_GAIN = 8, OBJECTIVE_VEHICLE = 11,
            SKIP_QUICK_RESTART = 13, NEAR_APARTMENT = 14, PED_RANGE = 15, PED_IN_VEHICLE = 16, PED_OUT_VEHICLE = 17, HELP_TEXT = 18,
            ON_HACK_PASS = 21, ON_HACK_FAIL = 22, PLAYER_IN_VEHICLE = 23, PLAYER_OUT_VEHICLE = 24, QUICK_MASK = 25,
            INSTANT_INTERRUPT = 26, TRIGGER_MINIGAME = 28, LOCAL_IN_RANGE = 31 }
local B2 = { LIGHTS_OFF = 1, ONLY_IN_MASK = 5, SKIP_QUICK_RESTART2 = 6, REMOVE_MASK_PROMPT = 7, ON_RULE = 15 }
local TEAM_ANY = -2
local TEXT_SLOT = 13                -- a DLC text slot of the game's that nothing of ours uses (the phone's calls use 14)
local MASK_SLOT = 1

local played = {}                   -- trigger index (0-based) -> true
local timers = {}                   -- trigger index -> when its delay started
local nearSent = {}                 -- trigger index -> the server was told this player is near
local killed = {}                   -- trigger index -> its conversation was cut for a more important one
local current                       -- the trigger whose conversation is playing
local gotWanted, lostWanted, wantedNow, ruleOf = {}, {}, {}, {}      -- per team: anybody on it wanted, on its rule now
local runKey                        -- sid .. attempt: a new run or a retry starts everything again
local log = {}                      -- what played, for the dev export

local function bit(v, b) return ((v or 0) >> b) & 1 == 1 end

--- `story`: one of story mode's, which Online borrows (it isn't among the DLC's text).
local function loadBlock(block, story)
    if HasThisAdditionalTextLoaded(block, TEXT_SLOT) then return true end
    if story then RequestAdditionalText(block, TEXT_SLOT) else RequestAdditionalTextForDlc(block, TEXT_SLOT) end
    local deadline = GetGameTimer() + 3000
    while not HasThisAdditionalTextLoaded(block, TEXT_SLOT) and GetGameTimer() < deadline do Wait(0) end
    return HasThisAdditionalTextLoaded(block, TEXT_SLOT)
end

--- What a root's helper labels say about line n (their dialogue_handler.sc): "SL" holds three characters a line
--- (speaker, listener, volume), "LF" seven flags a line (interruptible, ducks the radio, ducks the score,
--- audibility, headset, not interrupted by a special ability, the pad's speaker).
local function char(text, at)
    local c = text:sub(at, at)
    if c == '' then return nil end
    return c:match('%d') and tonumber(c) or (c:byte() - 55)
end

local function labelText(label)
    return DoesTextLabelExist(label) and GetFilenameForAudioConversation(label) or ''
end

--- Start the trigger's conversation: every line of the root in order. A line's audio is named by the label
--- "<root>_<n>A" and its subtitle is "<root>_<n>"; a line with audio and no subtitle is a pause (the players'
--- own turns: they have no voice in Online). False when nothing of it could be said.
local function converse(d)
    local m = M.mission
    if d.block == '' or d.root == '' or not loadBlock(d.block, d.story) then return false end
    if not m or M.mission ~= m then return false end           -- (the player left while its text loaded)
    local speakers = m.speakers or {}
    local sl, lf, master = labelText(d.root .. 'SL'), labelText(d.root .. 'LF'), labelText(d.root .. 'IF')
    local lines, peds, firstSpeaker, voiced = {}, {}, nil, 0
    for n = d.line or 1, math.min(60, d.line or #sl // 3) do
        local label = ('%s_%d'):format(d.root, n)
        -- (a root with an "A" of its own instead of numbered lines: one line, its take picked by the game)
        local random = n == 1 and not DoesTextLabelExist(label .. 'A') and DoesTextLabelExist(d.root .. 'A')
        if random then label = d.root end
        if random or DoesTextLabelExist(label .. 'A') then
            local at, flags = (n - 1) * 3, (n - 1) * 7
            local speaker = char(sl, at + 1) or 0
            if speaker > 0 and not peds[speaker] then
                -- Theirs: the first speaker met is the trigger's ped (if it names one), the next its second ped;
                -- the voice is the mission's for that speaker number, or the one of the trigger's dialogue file.
                local voice = d.who or speakers[speaker + 1]
                if not voice or voice == '' then voice = d.voice end
                local index = firstSpeaker == nil and d.ped or d.ped2
                firstSpeaker = firstSpeaker or speaker
                local ped = index and index >= 0 and M.entity('peds', index) or 0
                peds[speaker] = { ped = ped, voice = voice or '' }
            end
            local audio = GetFilenameForAudioConversation(label .. 'A')
            local shown = random or DoesTextLabelExist(label)
            if peds[speaker] and peds[speaker].voice ~= '' and shown then voiced = voiced + 1 end
            lines[#lines + 1] = { speaker = speaker, audio = audio, subtitle = shown and label or audio, random = random,
                                  listener = char(sl, at + 2) or 9, volume = char(sl, at + 3) or 0,
                                  interruptible = char(lf, flags + 1) == 1, ducksRadio = char(lf, flags + 2) == 1,
                                  ducksScore = char(lf, flags + 3) == 1, audibility = char(lf, flags + 4) or 0,
                                  headset = char(lf, flags + 5) == 1, noSpecial = char(lf, flags + 6) == 1, padSpeaker = char(lf, flags + 7) == 1 }
        end
    end
    if voiced == 0 then return false end
    CreateNewScriptedConversation()
    for speaker, who in pairs(peds) do
        if who.voice ~= '' then AddPedToConversation(speaker, who.ped, who.voice) end
    end
    for _, line in ipairs(lines) do
        AddLineToConversation(line.speaker, line.audio, line.subtitle, line.listener, line.volume, line.random, line.interruptible,
                              line.ducksRadio, line.ducksScore, line.audibility, line.headset, line.noSpecial, line.padSpeaker)
    end
    StartScriptConversation(true, true, false, char(master, 1) == 1)
    return true
end
M.converse = converse

--- The trigger whose lines are being said now.
function M.speaking()
    return current and IsScriptedConversationOngoing() and M.mission and M.mission.dialogue[current + 1] or nil
end

local function showHelp(label)
    if not DoesTextLabelExist(label) then return end
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, true, -1)
end

--- Is the player in (or riding in) a mission vehicle that is one of the team's objectives now?
local function inObjectiveVehicle(s, ped)
    if not IsPedInAnyVehicle(ped, false) then return false end
    local veh = GetVehiclePedIsIn(ped, false)
    for _, ob in ipairs(s.objectives or {}) do
        if ob.kind == 'vehicles' and M.entity('vehicles', ob.i) == veh then return true end
    end
    return false
end

local function has(list, value)
    for _, v in ipairs(list or {}) do
        if v == value then return true end
    end
    return false
end

--- Their IS_DIALOGUE_TRIGGER_VALID_FOR_TEAM, with what the heists' missions use of it.
local function validFor(i, d, s, team, ped)
    local rule = s.rules and s.rules[tostring(team)]
    if not rule or rule < 0 or rule >= Mission.MAX_RULES then return false end
    local later = bit(d.bits, B.LATER)
    if not ((not later and rule == d.rule) or (later and rule >= d.rule)) then return false end
    local limit = d.ruleLimit and d.ruleLimit[s.team + 1] or -1
    if limit ~= -1 and s.rule > limit then return false end
    if M.lastCutscene and not M.lastCutscene.done then return false end
    if d.prereq ~= -1 and not played[d.prereq] then return false end
    if bit(d.bits, B.WANTED_GAIN) and not gotWanted[team] then return false end
    if bit(d.bits, B.WANTED_LOSS) and not bit(d.bits, B.WANTED_GAIN) and not lostWanted[team] then return false end
    local inVehicle = IsPedInAnyVehicle(ped, false)
    if bit(d.bits, B.PLAYER_IN_VEHICLE) and not inVehicle then return false end
    if bit(d.bits, B.PLAYER_OUT_VEHICLE) and not bit(d.bits, B.PLAYER_IN_VEHICLE) and inVehicle then return false end
    local speaker = d.ped >= 0 and M.entity('peds', d.ped) or nil
    if d.ped >= 0 and (bit(d.bits, B.PED_IN_VEHICLE) or bit(d.bits, B.PED_OUT_VEHICLE)) then
        if not speaker then return false end
        local pedIn = IsPedInAnyVehicle(speaker, false)
        if bit(d.bits, B.PED_IN_VEHICLE) and not pedIn then return false end
        if not bit(d.bits, B.PED_IN_VEHICLE) and pedIn then return false end
    end
    local here = GetEntityCoords(ped)
    if bit(d.bits, B.NEAR_APARTMENT) then                -- theirs: near the heist apartment's blip
        local near = false
        for _, ob in ipairs(s.objectives or {}) do
            for _, at in ipairs(ob.places or {}) do
                if #(here - Mission.vec(at)) <= d.radius then near = true end
            end
        end
        if not near then return false end
    end
    if d.vehicle >= 0 and d.vehDamage >= 0 then
        local veh = M.entity('vehicles', d.vehicle)
        if not veh then return false end
        local health = math.max(0.0, (GetVehicleBodyHealth(veh) + GetVehicleEngineHealth(veh)) / 20.0)
        if 100.0 - health < d.vehDamage then return false end
    end
    if bit(d.bits, B.ON_HACK_PASS) and s.hackLast ~= 'done' then return false end
    if bit(d.bits, B.ON_HACK_FAIL) and not bit(d.bits, B.ON_HACK_PASS) and s.hackLast ~= 'failed' then return false end
    if d.crowdKills > 0 and M.crowdDead() ~= d.crowdKills then return false end
    if bit(d.bits2, B2.ONLY_IN_MASK) and GetPedDrawableVariation(ped, MASK_SLOT) <= 0 then return false end
    if d.pedInRange >= 0 then
        local other = M.entity('peds', d.pedInRange)
        if not other or IsPedDeadOrDying(other, true) or #(GetEntityCoords(other) - Mission.vec(d.pos)) > d.radius then return false end
    end
    if bit(d.bits, B.OBJECTIVE_VEHICLE) and not inObjectiveVehicle(s, ped) then return false end

    local mid = has(s.midpoints and s.midpoints[tostring(team)], d.rule)
    -- (`point`: what the team has scored since its last midpoint; "that's the second van")
    local enough = d.point <= 0 or (s.points and s.points[tostring(team)] or 0) >= d.point
    if d.radius ~= 0.0 then
        if (d.team == s.team or d.team == TEAM_ANY or s.watch) and not IsEntityDead(ped) and not nearSent[i] then
            local inRange
            if bit(d.bits, B.PED_RANGE) then
                inRange = speaker and not IsPedDeadOrDying(speaker, true) and #(here - GetEntityCoords(speaker)) <= d.radius
            else
                inRange = #(here - Mission.vec(d.pos)) <= d.radius
            end
            if inRange then
                nearSent[i] = true
                TriggerServerEvent('pd_mission:server:dialogueNear', i)
            end
        end
        if d.midpoint and not mid then return false end
        if not has(s.dialogueNear, i) and not nearSent[i] then return false end
        if bit(d.bits, B.LOCAL_IN_RANGE) and not nearSent[i] then return false end
        return enough and (d.point <= 0 or mid)
    end
    if d.midpoint then return mid and enough end
    if bit(d.bits2, B2.ON_RULE) then return rule == d.rule end
    return enough
end

--- The ped a trigger is judged on: the local player's, or when watching a bots' run (client/watch.lua) a bot of
--- the trigger's team.
local function pedFor(s, team, ped)
    return s.watch and M.watchPed and M.watchPed(team) or ped
end

local function valid(i, d, s, ped)
    if d.rule == -1 then return false end
    if d.team == TEAM_ANY then
        for t = 0, M.mission.teamCount - 1 do
            local p = pedFor(s, t, ped)
            if p and validFor(i, d, s, t, p) then return true end
        end
        return false
    end
    local p = pedFor(s, d.team, ped)
    return p ~= nil and validFor(i, d, s, d.team, p)
end

-- The lines theirs shows a help text with (the crew's blip colours, the parachute, the Hydra's hover mode).
local WITH_HELP = { PBST_TWOT = 'HEIST_HELP_20', PBU_LEAVE = 'HEIST_HELP_20', MPBSF_AJUMP = 'PARACHUTE_HELP',
                    MPBSE_CARE2 = 'FM_VULK_HLP2', MPBSE_JETS = 'FM_VULK_HLP2' }

--- Their TRIGGER_DIALOGUE: true once the trigger has done what it does (played, shown, or had nothing to do).
local function trigger(i, d)
    if IsScreenFadingOut() or IsScreenFadedOut() then return false end
    if bit(d.bits, B.HELP_TEXT) then
        showHelp(d.root)
        return true
    end
    if bit(d.bits, B.QUICK_MASK) or bit(d.bits2, B2.REMOVE_MASK_PROMPT) then
        M.askMask(bit(d.bits, B.QUICK_MASK) and 'mask' or 'remove')          -- (client/mask.lua)
        return true
    end
    if bit(d.bits2, B2.LIGHTS_OFF) and d.vehicle >= 0 then
        local veh = M.entity('vehicles', d.vehicle)
        if veh and NetworkHasControlOfEntity(veh) then
            SetVehicleLights(veh, 1)
            SetVehicleInteriorlight(veh, false)
        end
    end
    if bit(d.bits, B.TRIGGER_MINIGAME) and d.hackAsked ~= runKey then        -- (once a run and attempt: the data is kept)
        d.hackAsked = runKey
        TriggerServerEvent('pd_mission:server:hack', 'begin', i)
    end
    if IsScriptedConversationOngoing() or IsMobilePhoneCallOngoing() then
        if current == nil then return false end                       -- somebody else's conversation: wait
        local cur = M.mission.dialogue[current + 1]
        if not bit(d.bits, B.INTERRUPTS) and not bit(d.bits, B.INSTANT_INTERRUPT) then
            if d.priority > cur.priority and not killed[current] then
                killed[current] = true
                StopScriptedConversation(true)
            end
            return false
        end
        StopScriptedConversation(not bit(d.bits, B.INSTANT_INTERRUPT))
        current = nil
        return false                                                 -- and start on the next look
    end
    if d.block == 'EMPTY' then return true end
    local key = runKey
    if converse(d) then
        current = i
        if WITH_HELP[d.root] then showHelp(WITH_HELP[d.root]) end
        M.musicLine(d.root)
        M.chatLooks(d)
    end
    if key ~= runKey or not M.state then return false end
    log[#log + 1] = { i = i, root = d.root, at = GetGameTimer(), said = current == i }
    return true
end

local function reset()
    played, timers, nearSent, killed, current, log = {}, {}, {}, {}, nil, {}
    gotWanted, lostWanted, wantedNow, ruleOf = {}, {}, {}, {}
end

--- Their lines about the police go by the trigger's team (anybody on it), and by its rule: both start over with every
--- new rule (gained: whether they are wanted as it starts).
local function watchWanted(s)
    local now = {}
    for src, team in pairs(s.crew or {}) do
        if Mission.wantedLevel(Player(tonumber(src)).state) > 0 then now[team] = true end
    end
    if not s.watch and M.realWanted() > 0 then now[s.team] = true end
    for t = 0, M.mission.teamCount - 1 do
        local rule = s.rules and s.rules[tostring(t)]
        if rule ~= ruleOf[t] then
            ruleOf[t] = rule
            gotWanted[t], lostWanted[t] = now[t] == true, false
        end
        if now[t] then gotWanted[t] = true elseif wantedNow[t] then lostWanted[t] = true end
        wantedNow[t] = now[t] == true
    end
end

local function pass()
    local s = M.state
    if s and s.phase == 'running' and M.mission and M.mission.dialogue then
        local key = ('%s:%s'):format(s.sid, s.attempt or 1)
        if key ~= runKey then
            runKey = key
            reset()
            -- Their quick restart: the lines flagged for it aren't said again.
            for n, d in ipairs(M.mission.dialogue) do
                if (s.retried and bit(d.bits, B.SKIP_QUICK_RESTART)) or ((s.checkpoint or 0) >= 2 and bit(d.bits2, B2.SKIP_QUICK_RESTART2)) then
                    played[n - 1] = true
                end
            end
        end
        local ped = PlayerPedId()
        watchWanted(s)
        if current and not IsScriptedConversationOngoing() then current = nil end
        local mission = M.mission
        for n, d in ipairs(mission.dialogue) do
            local i = n - 1
            if M.mission ~= mission then return end              -- (the run went while a line's text loaded)
            if not played[i] and valid(i, d, s, ped) then
                timers[i] = timers[i] or GetGameTimer()
                if GetGameTimer() - timers[i] >= (d.delay or 0) * 1000 then
                    if bit(d.bits, B.NOT_HEARD_T0 + s.team) then
                        played[i] = true
                    elseif trigger(i, d) then
                        played[i] = true
                        if mission.tripSkip then TriggerServerEvent('pd_mission:server:lineSaid', i) end
                    end
                end
            end
        end
        Wait(250)
    else
        if runKey then
            runKey = nil
            if current and IsScriptedConversationOngoing() then StopScriptedConversation(false) end
            if next(played) then ClearAdditionalText(TEXT_SLOT, true) end
            reset()
        end
        Wait(500)
    end
end

-- (an error in one line must not end the thread: no more lines for the session, and no phone hack)
CreateThread(function()
    while true do
        local ok, err = pcall(pass)
        if not ok then
            print(('^1[pd_mission] dialogue: %s^7'):format(tostring(err)))
            Wait(500)
        end
        Wait(0)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and current and IsScriptedConversationOngoing() then StopScriptedConversation(false) end
end)

exports('devDialogue', function()
    local done = {}
    for i in pairs(played) do done[#done + 1] = i end
    table.sort(done)
    return { played = done, current = current, log = log, ongoing = IsScriptedConversationOngoing() and true or false }
end)
