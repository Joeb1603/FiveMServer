-- The medal each of the crew gets on the results screen: their GET_HEIST_COMPLETION_HIGH_SCORE and the ranking it feeds
-- (GET_HEIST_COMPLETION_RANKINGS), first place platinum, then gold, silver and bronze. Only shown, never paid: so each
-- member's own game may count what only it knows (client/medals.lua). The numbers are their tunables' defaults.
-- Ours: an objective counts for the whole team that did it (theirs for whoever's game reported it), and a bot has no
-- count of its shots, so no accuracy score.

Medals = {}

local MEDALS = { 'platinum', 'gold', 'silver', 'bronze' }
local COUNTS = { 'kills', 'cops', 'headshots', 'civilians', 'shots', 'hits', 'lost', 'wantedMs', 'driveMs', 'damage' }
local MOST = 1e7

local function of(s, who)
    s.medals = s.medals or {}
    local x = s.medals[who]
    if not x then
        x = { objectives = 0, hacks = 0, hackMs = 0 }
        for _, k in ipairs(COUNTS) do x[k] = 0 end
        s.medals[who] = x
    end
    return x
end

--- Team t has done an objective of rule r (not one that doesn't count: ciBS_RULE3_DONT_COUNT_TOWARDS_SCORE).
function Medals.objective(s, t, r)
    if (s.mission.teams[t + 1].ruleBits3[r + 1] or 0) & (1 << 4) ~= 0 then return end
    for _, m in ipairs(s:actors(t)) do of(s, m.src).objectives = of(s, m.src).objectives + 1 end
end

--- What a member's game counted, for them (0) and for the bots it ran: once an attempt, when it is passed or failed.
RegisterNetEvent('pd_mission:server:tally', function(list)
    local src = source
    local s = Sessions[Sessions.bySource[src] or 0]
    if not s or type(list) ~= 'table' or (s.phase ~= 'passed' and s.phase ~= 'failed') then return end
    local key = ('%s:%s'):format(src, s.attempt or 1)
    s.tallied = s.tallied or {}
    if s.tallied[key] then return end
    s.tallied[key] = true
    for i = 1, math.min(#list, 8) do
        local e = list[i]
        local who = type(e) == 'table' and math.tointeger(tonumber(e.who))
        if who == 0 then who = src end
        if who and (who == src or who < 0) and s:actorInfo(who) then
            local x = of(s, who)
            for _, k in ipairs(COUNTS) do
                local n = tonumber(e[k])
                if n and n >= 0 and n < MOST then x[k] = x[k] + n end
            end
        end
    end
end)

-- The hacks and other minigames each has done, and how long they took.
local function began(src)
    local s = Sessions[Sessions.bySource[src] or 0]
    if s and s.phase == 'running' then of(s, src).at = GetGameTimer() end
end
local function finished(src)
    local s = Sessions[Sessions.bySource[src] or 0]
    local x = s and s.phase == 'running' and of(s, src)
    if not x or not x.at then return end
    x.hacks, x.hackMs, x.at = x.hacks + 1, x.hackMs + GetGameTimer() - x.at, nil
end
RegisterNetEvent('pd_mission:server:hack', function(what)
    if what == 'begin' then began(source) elseif what == 'pass' then finished(source) end
end)
RegisterNetEvent('pd_mission:server:work', function(_, what)
    if what == 'start' then began(source) elseif what == 'done' then finished(source) end
end)

local function clamp(x, low, high) return math.max(low, math.min(high, x)) end
local function round(x) return math.floor(x + 0.5) end

local function score(s, who, killed)
    local x = of(s, who)
    local info = s:actorInfo(who)
    local total = 3400 - round((os.time() - s.started) * 2.0)
    total = total + clamp(x.kills, 0, 100) * 150 + round(clamp(x.cops, 0, 150) * 150 * 0.25)
    total = total + clamp(x.headshots, 0, 100) * 100
    local most = s.mission.safeDrive or 10000
    local driving = clamp(x.driveMs / 1000 * 100, 0, most)
    if driving > 0 then total = total + round(driving - x.damage / 100 * most) end
    if x.shots > 0 then total = total + round(math.min(x.hits / x.shots, 1.0) * 4000 * (x.kills + x.cops) / clamp(killed, 1, 100)) end
    total = total + 1000 - clamp(x.civilians, 0, 100) * 200
    local ped = s:actorPed(who)
    local down = 0
    if ped ~= 0 and GetEntityHealth(ped) > 0 then down = math.max(0, GetEntityMaxHealth(ped) - GetEntityHealth(ped)) end
    total = total + 3000 - (info.deaths or 0) * 1500 - round(4.0 * down)
    if x.hacks > 0 then total = total + 1000 - x.hackMs // x.hacks // 1000 + math.min(x.hacks, 5) * 100 end
    if x.lost > 0 then total = total + math.min(x.lost, 10) * 1000 - round(10.0 * x.wantedMs / x.lost / 1000) end
    local team = 0
    for src, m in pairs(s.members) do if src and m.team == info.team and not m.watch then team = team + 1 end end
    for _, b in pairs(s.bots or {}) do if b.team == info.team then team = team + 1 end end
    return total + round(x.objectives / clamp(team, 1, 2) * 2000)
end

--- The crew by score, best first: { { name, medal, score } }, four at most.
function Medals.rank(s)
    local list, killed = {}, 0
    for src, m in pairs(s.members) do if not m.watch then list[#list + 1] = { who = src, name = GetPlayerName(src) } end end
    for id, b in pairs(s.bots or {}) do list[#list + 1] = { who = id, name = b.name } end
    for _, e in ipairs(list) do killed = killed + of(s, e.who).kills + of(s, e.who).cops end
    for _, e in ipairs(list) do e.score = score(s, e.who, killed) end
    table.sort(list, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.who > b.who end)
    local out = {}
    for n = 1, math.min(#list, #MEDALS) do out[n] = { name = list[n].name or '?', medal = MEDALS[n], score = list[n].score } end
    return out
end
