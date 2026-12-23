-- What a rule changes round the crew, kept once for the whole run so every client shows the same: the clock over several
-- rules (their tdMultiObjectiveLimitTimer), how much traffic and how many people are about (their
-- MC_SET_PED_AND_TRAFFIC_DENSITIES), and the lights going out (their artificial lights timer). client/world.lua and
-- client/hud.lua show them. A retry starts all of it over (session.lua clears `s.world`).

World = {}

local function state(s)
    if not s.world then
        s.world = { rule = {}, clock = {}, cars = s.mission.density.cars, peds = s.mission.density.peds }
    end
    return s.world
end

--- A team has a new rule: what it brings. True when something changed.
local function begin(s, w, t, r)
    local tm, now, changed = s.mission.teams[t + 1], GetGameTimer(), false
    local clock = tm.clock[r + 1]
    if clock < 0 and w.clock[t] then
        w.clock[t], changed = nil, true
    elseif clock > 0 then
        w.clock[t], changed = now + clock, true
        s:log('team %d rule %d: %d s on the clock', t, r, clock // 1000)
    end
    local cars, peds = tm.density[r + 1][1], tm.density[r + 1][2]
    if cars >= 0 and cars ~= w.cars then w.cars, changed = cars, true end
    if peds >= 0 and peds ~= w.peds then w.peds, changed = peds, true end
    if tm.lightsOut[r + 1] > 0 and not w.dark then        -- (once out they stay out)
        w.dark, changed = now + tm.lightsOut[r + 1], true
        s:log('team %d rule %d: the lights go out in %d ms', t, r, tm.lightsOut[r + 1])
    end
    return changed
end

--- Every tick. Returns the team whose clock has run out, if one has.
function World.tick(s)
    local w, changed = state(s), false
    for t = 0, s.mission.teamCount - 1 do
        local r = s.rule[t]
        if s:teamPlayed(t) and r < Mission.MAX_RULES then
            if w.rule[t] ~= r then
                w.rule[t] = r
                changed = begin(s, w, t, r) or changed
            end
            if w.clock[t] and GetGameTimer() > w.clock[t] then return t end
        end
    end
    if changed then s:broadcast() end
end

--- For the clients: ms left of the team's rule and of its clock, the densities, ms until the lights go out (0: they are).
function World.snapshot(s, team)
    local w, now, r = state(s), GetGameTimer(), s.rule and s.rule[team]
    local tm = s.mission.teams[team + 1]
    local limit = r and r < Mission.MAX_RULES and tm.timeLimitMs[r + 1] or 0
    local since = s.ruleAt and s.ruleAt[team]
    return { limit = limit > 0 and since and not s.arriving and math.max(0, limit - (now - since)) or nil,
             clock = w.clock[team] and math.max(0, w.clock[team] - now) or nil,
             cars = w.cars, peds = w.peds, dark = w.dark and math.max(0, w.dark - now) or nil }
end
