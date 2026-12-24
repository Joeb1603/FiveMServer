-- The trip skip, as theirs (MANAGE_TRIP_SKIP, net_mission_controler_public.sch): on the rules that have one, everybody
-- of the team (or of the whole crew, by the mission) sitting in one car can vote to skip the drive, for a cut of their
-- pay. The vote passes with more than half (the leader's counts for more), then the picture goes, the car is put down
-- near the end of the way, and the picture comes back. Once a run, not after a checkpoint, and only for players who
-- have all done the mission before. client/skip.lua shows it. Bots have no vote, but have to be aboard like anybody.
-- The mission's part is `tripSkip` (build.py).

Skip = {}

local USE_SKIP = 26                          -- ciBS_RULE2_USE_TRIP_SKIP
local START_MS = 5000                        -- not in the rule's first moments
local TOO_NEAR = 300.0
local MILE = 1609.344
local LEADER_VOTE = 1.5
local VOTED_MS = 1500
local BLACK_MS, WARP_MS, BACK_MS = 20000, 30000, 25000      -- the longest each part may take

local function state(s)
    s.skip = s.skip or { groups = {} }
    return s.skip
end

--- The groups that skip together: { key, teams (set), data }.
local function groups(s)
    local d = s.mission.tripSkip
    if not d then return {} end
    if d.all then
        local teams = {}
        for t = 0, s.mission.teamCount - 1 do teams[t] = true end
        return { { key = 'all', teams = teams, first = 0, data = d.teams[1] } }
    end
    local out = {}
    for t = 0, s.mission.teamCount - 1 do
        if d.teams[t + 1] then out[#out + 1] = { key = tostring(t), teams = { [t] = true }, first = t, data = d.teams[t + 1] } end
    end
    return out
end

local function groupOf(s, team)
    for _, g in ipairs(groups(s)) do
        if g.teams[team] then return g end
    end
end

local function ruleHas(s, t)
    local r = s.rule[t]
    if not r or r < 0 or r >= Mission.MAX_RULES then return false end
    return (s.mission.teams[t + 1].ruleBits2[r + 1] or 0) >> USE_SKIP & 1 == 1
           and GetGameTimer() - (s.ruleAt and s.ruleAt[t] or GetGameTimer()) > START_MS
end

local function costOf(metres)
    local miles = metres / MILE
    return miles < 4.0 and 4000 or miles >= 10.0 and 10000 or 7000
end

--- Can the group skip now? The car they are all in, the players who vote and the price; or nil, and whether it is only
--- that somebody hasn't done the mission before.
local function ready(s, g)
    if not g.data or (s.checkpoint or 0) > 0 or s:holding() then return nil end
    if not s.talkedAt or GetGameTimer() - s.talkedAt < START_MS then return nil end
    local players, veh, new = {}, nil, false
    for src, info in pairs(s.members) do
        if g.teams[info.team] and not info.watch then
            if not ruleHas(s, info.team) or info.dead then return nil end
            if not (s.before == true or s.before and s.before[src]) then new = true end
            players[#players + 1] = src
        end
    end
    if #players == 0 then return nil end
    if new then return nil, true end
    local n = #players
    for _, b in pairs(s.bots or {}) do
        if g.teams[b.team] then n = n + 1 end
    end
    local aboard = 0
    for t in pairs(g.teams) do
        for _, a in ipairs(s:actors(t)) do
            local v = GetVehiclePedIsIn(a.ped, false)
            if v == 0 or veh and v ~= veh then return nil end
            veh, aboard = v, aboard + 1
        end
    end
    if not veh or aboard < n then return nil end
    local kind = GetVehicleType(veh)
    if kind ~= 'automobile' and kind ~= 'bike' then return nil end
    for _, src in ipairs(players) do
        if Mission.wantedLevel(Player(src).state) > 0 then return nil end
    end
    local far = #(GetEntityCoords(veh) - Mission.vec(g.data.pos))
    if far <= TOO_NEAR then return nil end
    return { veh = veh, players = players, cost = costOf(far) }
end

local function tell(s, st, what, data)
    for _, src in ipairs(st.players) do
        if s.members[src] then TriggerClientEvent('pd_mission:client:skip', src, s.id, what, data) end
    end
end

local function allSaid(s, st)
    for _, src in ipairs(st.players) do
        if s.members[src] and not st.said[src] then return false end
    end
    return true
end

local function to(s, st, stage)
    st.stage, st.at, st.said = stage, GetGameTimer(), {}
    s:broadcast()
end

--- One group's part of the tick.
local function tick(s, g, st)
    local now = GetGameTimer()
    if st.done then return end
    if not st.stage then
        local can, new = ready(s, g)
        local was = ('%s:%s:%s'):format(st.can ~= nil, st.can and st.can.cost, st.new)
        st.can, st.new = can, new
        if not can and next(st.votes) then st.votes, st.passedAt = {}, nil s:broadcast() end
        if ('%s:%s:%s'):format(can ~= nil, can and can.cost, new) ~= was then s:broadcast() end
        if not can then return end
        local sum = 0
        for _, src in ipairs(can.players) do
            if st.votes[src] then sum = sum + (src == s.leader and LEADER_VOTE or 1) end
        end
        if sum <= #can.players / 2 then st.passedAt = nil return end
        st.passedAt = st.passedAt or now
        if now - st.passedAt < VOTED_MS then return end
        st.players, st.veh, st.cost = can.players, can.veh, can.cost
        s:log('trip skip (%s): voted, $%d each', g.key, st.cost)
        -- (whoever rides along from another team gets out)
        for _, a in ipairs(s:actors()) do
            local info = s:actorInfo(a.src)
            if GetVehiclePedIsIn(a.ped, false) == st.veh and not g.teams[info.team] then TaskLeaveVehicle(a.ped, st.veh, 0) end
        end
        to(s, st, 'out')
        tell(s, st, 'out', { veh = NetworkGetNetworkIdFromEntity(st.veh) })
        return
    end
    if not DoesEntityExist(st.veh) then
        s:log('trip skip: the car is gone')
        st.done = true
        tell(s, st, 'off')
        return s:broadcast()
    end
    local over = now - st.at
    if st.stage == 'out' then
        if not allSaid(s, st) and over < BLACK_MS then return end
        to(s, st, 'warp')
        local d = { veh = NetworkGetNetworkIdFromEntity(st.veh), pos = g.data.pos, heading = g.data.heading }
        st.owner = NetworkGetEntityOwner(st.veh)
        if s.members[st.owner] then TriggerClientEvent('pd_mission:client:skip', st.owner, s.id, 'warp', d) end
    elseif st.stage == 'warp' then
        local owner = NetworkGetEntityOwner(st.veh)
        if owner ~= st.owner and s.members[owner] and not st.said[st.owner or 0] then       -- (it changed hands meanwhile)
            st.owner = owner
            TriggerClientEvent('pd_mission:client:skip', owner, s.id, 'warp',
                               { veh = NetworkGetNetworkIdFromEntity(st.veh), pos = g.data.pos, heading = g.data.heading })
        end
        local there = #(GetEntityCoords(st.veh) - Mission.vec(g.data.pos)) < 50.0
        if not (there and st.said[st.owner or 0]) and over < WARP_MS then return end
        if there then
            s.skipCost = s.skipCost or {}
            for _, src in ipairs(st.players) do s.skipCost[src] = st.cost end
        end
        s:log('trip skip: %s', there and 'the car is there' or 'the car could not be moved')
        to(s, st, 'in')
        tell(s, st, 'in', { veh = NetworkGetNetworkIdFromEntity(st.veh), cam = there and g.data.cam or nil, rot = g.data.rot, fov = g.data.fov,
                            pos = g.data.pos })
    elseif allSaid(s, st) or over > BACK_MS then
        st.stage, st.done = nil, true
        s:broadcast()
    end
end

function Skip.tick(s)
    if not s.mission.tripSkip then return end
    local all = state(s).groups
    for _, g in ipairs(groups(s)) do
        all[g.key] = all[g.key] or { votes = {} }
        tick(s, g, all[g.key])
    end
end

--- Is a skip under way for this team (nothing else is decided meanwhile)?
function Skip.busy(s, team)
    local g = s.skip and groupOf(s, team)
    local st = g and s.skip.groups[g.key]
    return st ~= nil and st.stage ~= nil
end

function Skip.snapshot(s, src, team)
    local g = s.skip and groupOf(s, team)
    local st = g and s.skip.groups[g.key]
    if not st or st.done then return nil end
    if st.stage then return { stage = st.stage } end
    if st.can then
        local n = 0
        for _ in pairs(st.votes) do n = n + 1 end
        return { cost = st.can.cost, votes = n, total = #st.can.players, voted = st.votes[src] == true }
    end
    -- (somebody hasn't done it before: said only to those who have)
    if st.new and s.before and s.before ~= true and s.before[src] then return { new = true } end
end

--- A line was said (client/dialogue.lua): the skip is offered 5 s after the first, or after the one the mission names
--- (their bPlayedFirstDialogue, TSS_INIT).
RegisterNetEvent('pd_mission:server:lineSaid', function(i)
    local src = source
    local s = Sessions[Sessions.bySource[src] or 0]
    local d = s and s.phase == 'running' and s.members[src] and s.mission.tripSkip
    if not d or s.talkedAt or (d.after and d.after ~= i) then return end
    s.talkedAt = GetGameTimer()
end)

RegisterNetEvent('pd_mission:server:skipVote', function()
    local src = source
    local s = Sessions[Sessions.bySource[src] or 0]
    if not s or s.phase ~= 'running' or not s.skip or not s.members[src] then return end
    local g = groupOf(s, s.members[src].team)
    local st = g and s.skip.groups[g.key]
    if not st or st.done or st.stage or not st.can or st.votes[src] then return end
    st.votes[src] = true
    s:broadcast()
end)

--- A client has done its part of the stage: gone black, moved the car, shown it.
RegisterNetEvent('pd_mission:server:skipSaid', function(stage)
    local src = source
    local s = Sessions[Sessions.bySource[src] or 0]
    local g = s and s.skip and s.members[src] and groupOf(s, s.members[src].team)
    local st = g and s.skip.groups[g.key]
    if st and st.stage == stage and st.said then st.said[src] = true end
end)
