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

local areaStars                     -- (below)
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

-- The areas that give a wanted level (their PROCESS_WANTED_BOUNDS, the rule's `bounds`): going in gives it, once each
-- time, unless in the vehicle that belongs there (dressed for it); in one that keeps it, it can't be lost.
local entered = {}                   -- "a" / "b" -> this rule's entry of it has been taken
local enteredRule
local keep = false                   -- in an area whose stars can't be lost, now

function areaStars(w)
    local b, s = M.ruleBounds(), M.state
    local rule = s and ('%s:%s:%s'):format(s.sid, s.attempt, s.rule)
    if rule ~= enteredRule then enteredRule, entered = rule, {} end
    keep = false
    local ped = PlayerPedId()
    for _, k in ipairs({ 'a', 'b' }) do
        local area = b and b[k]
        if area and (area.stars or area.keep) and not (w and w.suppress) then       -- (no police on the rule: none here either)
            -- (one that moves with something is round where that is now, and gone with it)
            local with = area.follow and M.entity(area.follow[1], area.follow[2])
            local inside = not IsEntityDead(ped) and (not area.follow or with ~= nil)
                           and Mission.inShape(area, GetEntityCoords(ped), with and GetEntityCoords(with) or nil)
            local veh, stars, wanted = GetVehiclePedIsIn(ped, false), area.stars or 0, GetPlayerWantedLevel(PlayerId())
            -- (dressed for it: nobody is given a mission outfit here yet, so everybody counts as wearing theirs)
            local safe = area.safeOutfit ~= nil and not area.safeIn
                         or area.safeIn ~= nil and veh ~= 0 and GetEntityModel(veh) & 0xFFFFFFFF == area.safeIn & 0xFFFFFFFF
            if not inside then
                entered[k] = nil
            elseif not safe and (not entered[k] or area.keep) then
                entered[k] = true
                if wanted < stars then setWanted(stars) end
            end
            if inside and area.keep then keep = true end
        end
    end
end

CreateThread(function()
    while true do
        if keep and M.state then
            Citizen.InvokeNative(0x4669B3ED80F24B4E, PlayerId())          -- SUPPRESS_LOSING_WANTED_LEVEL_IF_HIDDEN_THIS_FRAME
            Wait(0)
        else
            Wait(200)
        end
    end
end)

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
            -- cantLose: the level comes straight back if it drops
            if w.cantLose and given and given > 0 and not w.suppress and GetPlayerWantedLevel(PlayerId()) < given then
                setWanted(given)
            end
            areaStars(w)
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
            if s and s.phase == 'running' and not watch then areaStars(nil) else keep = false end
            Wait(team and 200 or 500)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then override(nil) end
end)

exports('devPolice', function()
    return { applied = applied, given = given, keep = keep, wanted = GetPlayerWantedLevel(PlayerId()), max = GetMaxWantedLevel() }
end)
