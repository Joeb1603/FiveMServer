-- Lives, as Rockstar's controller counts them (GET_FMMC_MISSION_LIVES_FOR_TEAM, IS_MISSION_TEAM_LIVES and friends):
--   - A team's lives are its iPlayerLives menu value, or the current rule's own (iPlayerLivesPerRule) when it has one.
--     Every heist uses "by players", which on a heist goes by difficulty: Easy 2, Normal 1, Hard 0
--     (their GET_VARIABLE_NUMBER_OF_TEAM_LIVES).
--   - Whose deaths count: the team's ('team'), every team's against team 0's lives ('pool'), or each player's own
--     ('player'), by the mission's options.
--   - A death with a life left respawns the player; with none left the run fails.

Lives = {}

local VARIABLE = { easy = 2, normal = 1, hard = 0 }
local UNLIMITED = -1

--- How many lives the team has at its current rule (-1: unlimited).
function Lives.forTeam(s, team)
    local m = s.mission
    local setting = m.teams[(m.livesMode == 'pool' and 0 or team) + 1].lives
    local own, r = m.teams[team + 1], s.rule[team]
    if r and r >= 0 and r < own.rules and (own.livesPerRule[r + 1] or -1) ~= -1 then setting = own.livesPerRule[r + 1] end
    local v = Mission.fmmc.lives[tostring(setting)]
    if v == 'unlimited' then return UNLIMITED end
    if v == 'variable' then return VARIABLE[s.difficulty] or 1 end
    if v == 'variable2' then return 2 * (VARIABLE[s.difficulty] or 1) end
    return tonumber(v) or 0
end

--- The deaths that count against this member's lives.
function Lives.used(s, src)
    local info = s:actorInfo(src)
    if s.mission.livesMode == 'pool' then return s.deaths.all end
    if s.mission.livesMode == 'team' then return s.deaths.team[info.team] or 0 end
    return info.deaths or 0
end

--- Lives left for this member (-1: unlimited).
function Lives.left(s, src)
    local info = s:actorInfo(src)
    if not info then return 0 end
    local lives = Lives.forTeam(s, info.team)
    if lives == UNLIMITED then return UNLIMITED end
    return math.max(lives - Lives.used(s, src), 0)
end

--- The same for the screen: a player with one life of their own never sees a count (their LBOOL_HAD_MORE_THAN_1_LIFE; Scope Out).
function Lives.shown(s, src)
    local info = s:actorInfo(src)
    if info and s.mission.livesMode == 'player' and Lives.forTeam(s, info.team) <= 1 then return UNLIMITED end
    return Lives.left(s, src)
end

--- A member died (their client says so, at most once until they are back on their feet).
function Lives.died(s, src)
    local info = s:actorInfo(src)
    if not info or info.dead or s.phase ~= 'running' then return end
    info.dead = true
    for i, collector in pairs(s.collected) do            -- whoever they were bringing along waits for someone else
        if collector == src then s:setCollected(i, nil) end
    end
    for i, carrier in pairs(s.carried) do                -- and what they carried lies where they fell
        if carrier == src then s:setCarried(i, nil) end
    end
    Rules.dropWork(s, src)                               -- and the minigame they were at is free again
    if Lives.left(s, src) == 0 then
        s:log('%s died with no lives left', s:actorName(src))
        return s:finish('failed', ('%s died'):format(s:actorName(src)))
    end
    info.deaths = (info.deaths or 0) + 1
    s.deaths.all = s.deaths.all + 1
    s.deaths.team[info.team] = (s.deaths.team[info.team] or 0) + 1
    s:log('%s died: respawning (%d lives left)', s:actorName(src), Lives.left(s, src))
    if src > 0 then TriggerClientEvent('pd_mission:client:respawn', src, s.id) end   -- (a bot: server/bots.lua)
    s:broadcast()
end

--- The member is back on their feet.
function Lives.respawned(s, src)
    local info = s:actorInfo(src)
    if info then info.dead = nil end
end
