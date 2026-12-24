-- A finale's Elite Challenge (their ADD_HEIST_BONUS_CASH_REWARDS and the damage, kills and times it reads; the mission's
-- `elite` and `track`, tools/heist/build.py): kept while the run plays, judged when it is passed. pd_heist pays it.
-- On easy there is none, a retry or the trip skip loses it.

Elite = {}

local function stateOf(s)
    if s.elite and s.elite.attempt == (s.attempt or 1) then return s.elite end
    s.elite = { attempt = s.attempt or 1, at = GetGameTimer(), vehicles = 0.0, peds = 0.0, kills = 0, last = {}, counted = {} }
    return s.elite
end

--- Did one of the crew (a player, a bot, or the vehicle they drive) do it?
local function byCrew(s, killer)
    if killer == 0 or not DoesEntityExist(killer) then return false end
    if GetEntityType(killer) == 2 then killer = GetPedInVehicleSeat(killer, -1) end
    if killer == 0 then return false end
    for src in pairs(s.members) do if GetPlayerPed(src) == killer then return true end end
    for _, b in pairs(s.bots or {}) do if b.ped == killer then return true end end
    return false
end

--- What an entity has lost since the last look, in percent of its full health.
local function lost(st, e, health, full)
    local before = st.last[e]
    st.last[e] = health
    if not before or health >= before or full <= 0 then return 0.0 end
    return (before - health) / full * 100
end

local function hostile(d)
    for _, rel in ipairs(d.relation or {}) do
        if rel == Mission.RELATION.HATE or rel == Mission.RELATION.DISLIKE then return true end
    end
    return false
end

local function countKill(s, st, e)
    if st.counted[e] then return end
    st.counted[e] = true
    if DoesEntityExist(e) and byCrew(s, GetPedSourceOfDeath(e)) then st.kills = st.kills + 1 end
end

function Elite.tick(s)
    local want, track = s.mission.elite, s.mission.track
    if not want and not track then return end
    local st = stateOf(s)
    if track then
        for _, i in ipairs(track.vehicles) do
            local e = s:entity('vehicles', i)
            if e then
                st.vehicles = st.vehicles + lost(st, e, GetEntityHealth(e), GetEntityMaxHealth(e))
                if st.vehicles > 0 then st.repair = Entity(e).state.pdRepair or st.repair end
            end
        end
        for _, i in ipairs(track.peds) do
            local e = s:entity('peds', i)
            if e then st.peds = st.peds + lost(st, e, GetEntityHealth(e) + GetPedArmour(e), GetEntityMaxHealth(e)) end
        end
    end
    if not want then return end
    if want.kills then
        for i, e in pairs(s.ents.peds) do
            if not st.counted[e] and hostile(s.mission.peds[i + 1]) and Rules.gone(s, 'peds', i) then countKill(s, st, e) end
        end
        for _, u in pairs(s.chase and s.chase.units or {}) do
            for _, e in ipairs(u.peds) do
                if not st.counted[e] and DoesEntityExist(e) then
                    if GetEntityHealth(e) > 0 then st.last[e] = true elseif st.last[e] then countKill(s, st, e) end
                end
            end
        end
    end
    local x = want.extraction
    if x and not st.extraction then
        local r = s.rule[x.team] or 0
        if r > x.to then
            st.extraction = GetGameTimer() - (st.from or GetGameTimer())
        elseif r >= x.from then
            st.from = st.from or GetGameTimer()
        end
    end
end

--- The passed run's challenge: { done, reward, parts = { { what, target, actual, ok } } }, or nil when it has none.
function Elite.judge(s)
    local want = s.mission.elite
    if not want or s.difficulty == 'easy' then return nil end
    local st = stateOf(s)
    local past = s.elitePast or { ms = 0, vehicles = 0.0, peds = 0.0, kills = 0, extraction = 0 }
    local vehicles, peds = math.ceil(math.max(st.vehicles, past.vehicles)), math.ceil(math.max(st.peds, past.peds))
    local parts, done = {}, true
    local function part(what, ok, target, actual)
        parts[#parts + 1] = { what = what, ok = ok, target = target, actual = actual }
        done = done and ok
    end
    if s.everRetried then
        part('restart', false)
        return { done = false, reward = want.reward, parts = parts }
    end
    if want.time then
        local ms = GetGameTimer() - st.at + past.ms
        part('time', ms <= want.time, want.time, ms)
    end
    if want.vehDamage then part('vehDamage', vehicles <= want.vehDamage, want.vehDamage, vehicles) end
    if want.pedDamage then part('pedDamage', peds <= want.pedDamage, want.pedDamage, peds) end
    if want.kills then part('kills', st.kills + past.kills >= want.kills, want.kills, st.kills + past.kills) end
    if want.noose then part('noose', not s.nooseCalled) end
    if want.cash then part('cash', s.cashGrabbed == true) end
    if want.extraction then
        local ms = (st.extraction or st.from and GetGameTimer() - st.from or 0) + past.extraction
        part('extraction', ms <= want.extraction.ms, want.extraction.ms, ms)
    end
    if want.noDeaths then part('noDeaths', s.deaths.all == 0, 0, s.deaths.all) end
    if s.skipCost then part('tripSkip', false) end
    return { done = done, reward = want.reward, parts = parts }
end

--- Into a mission's second part: what the first came to is judged with it (their g_TransitionSessionNonResetVars: the times
--- and the kills together, the worse of the two damages).
function Elite.nextPart(s)
    local st = stateOf(s)
    -- (up to when it was passed: the cutscene between the two is nobody's time)
    local over = s.passedAt or GetGameTimer()
    s.elitePast = { ms = over - st.at, vehicles = st.vehicles, peds = st.peds, kills = st.kills,
                    extraction = st.extraction or st.from and over - st.from or 0, repair = st.repair }
end

--- What the heist's own car costs to put right (their iHeistVehRepairCost), as its driver's game last worked it out.
function Elite.repair(s)
    return s.elite and s.elite.repair or s.elitePast and s.elitePast.repair or 0
end
