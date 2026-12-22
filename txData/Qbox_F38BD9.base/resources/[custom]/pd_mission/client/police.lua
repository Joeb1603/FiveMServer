-- The police on a run, per rule, for the local player (their PROCESS_WANTED_CHANGE_FOR_OBJECTIVE, cut down to what
-- the heist files use; the numbers are the rule's `wanted` in the mission data):
--   suppress   no police on this rule: once the rule's delay is up (or at once if the player isn't wanted) the
--              wanted level goes and can't come back
--   set / add  once the delay is up, the wanted level is set (only upwards) or changed by that much; force gives
--              that many stars whatever it was
--   cantLose   the level given comes back if it drops while the rule lasts
-- The stars stay hidden as everywhere on this server; "Lose the Cops" is the objective text when a rule needs it
-- (the server decides, hud.lua shows it). pd_core holds the max wanted level for us (its policeOverride).

local applied                       -- "sid:team:rule" the settings below were applied for
local ruleAt = 0
local given                         -- the level this rule gave (kept up while cantLose)

local held                          -- the max wanted level pd_core holds for us, or nil

local function override(max)
    held = max
    if GetResourceState('pd_core') == 'started' then exports.pd_core:policeOverride(max) end
end

-- pd_core restarted in the middle of a run: it has forgotten.
AddEventHandler('onClientResourceStart', function(res)
    if res == 'pd_core' and held then SetTimeout(500, function() if held then override(held) end end) end
end)

local function setWanted(level)
    local pid = PlayerId()
    if level <= 0 then
        ClearPlayerWantedLevel(pid)
    else
        SetPlayerWantedLevel(pid, level, false)
    end
    SetPlayerWantedLevelNow(pid, false)
end

CreateThread(function()
    local key, done, suppressed, watching
    while true do
        local s = M.state
        -- A watcher (dev: bots alone, client/watch.lua) is no team's player: no stars, and none can come (found
        -- 2026-11-26: the Prison Break finale's team 0 rule 14 gives 5 stars, the watcher counted as team 0's took
        -- them, its "Lose the Cops" held the rule up for good, and the police it drew went for the bot it rode with)
        local watch = s and s.phase == 'running' and s.watch
        if watch and not watching then
            watching = true
            override(0)
            setWanted(0)
        elseif watching and not watch then
            watching = false
            override(nil)
        end
        local team = s and s.phase == 'running' and not watch and M.mission and M.mission.teams[s.team + 1]
        local w = team and team.wanted and s.rule >= 0 and s.rule < team.rules and team.wanted[s.rule + 1]
        if w then
            local now = ('%s:%s:%s'):format(s.sid, s.team, s.rule)
            if now ~= key then
                key, ruleAt, done, given = now, GetGameTimer(), false, nil
                if suppressed and not w.suppress then
                    suppressed = false
                    override(nil)
                end
            end
            local wanted = GetPlayerWantedLevel(PlayerId())
            local due = GetGameTimer() - ruleAt >= w.delay
            if w.suppress then
                if not suppressed and (wanted == 0 or due) then
                    suppressed = true
                    override(0)
                    setWanted(0)
                end
            elseif due and not done then
                done = true
                local level
                if w.force > 0 then level = w.force
                elseif w.set >= 0 then level = wanted < w.set and w.set or nil
                elseif w.add ~= 0 then level = math.max(0, math.min(5, wanted + w.add)) end
                if level then
                    setWanted(level)
                    given = level
                elseif w.set > 0 then
                    given = w.set              -- (wanted that much already: held at the rule's level all the same)
                end
            end
            -- cantLose: the level comes straight back if it drops (their SUPPRESS_LOSING_WANTED_LEVEL_IF_HIDDEN_THIS_FRAME
            -- has no name in this runtime).
            if w.cantLose and given and given > 0 and not w.suppress and GetPlayerWantedLevel(PlayerId()) < given then
                setWanted(given)
            end
            Wait(200)
            applied = key
        else
            if applied then
                applied, key, given = nil, nil, nil
                if suppressed then
                    suppressed = false
                    override(nil)
                end
            end
            Wait(500)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then override(nil) end
end)

exports('devPolice', function()
    return { applied = applied, given = given, wanted = GetPlayerWantedLevel(PlayerId()), max = GetMaxWantedLevel() }
end)
