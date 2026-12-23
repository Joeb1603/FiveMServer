-- Gang chases, as Rockstar's FM_Mission_Controller_GangChase.sch: on a rule with one (the rule's `chase` in the mission
-- data, tools/heist/build.py), cars of enemies turn up on the roads around the crew and come after them, one after the
-- other up to the rule's number, until they are dead, left behind, or the crew nears the drop-off, where they turn and
-- flee. On some rules nothing goes on until all of them are gone (its `lose`). The game of the player who is chased finds
-- where a car appears and whoever owns its peds runs them (client/chase.lua). Only players are chased, not bots alone.

Chase = {}

local L = Mission.LOGIC
local UNITS = 5                     -- at once, over every team (MAX_BACKUP_VEHICLES)
local WAIT_MS = 3000                -- before each looks for somebody to chase
local BETWEEN_MS = 1500             -- between two cars after one team
local ASK_MS = 10000                -- how long the chased player's game has to find a place
local TOO_FAR, FAR, FAR_MS = 300.0, 250.0, 10000
local TARGET_CLEAR = 200.0          -- nobody this near the drop-off is a target
local FLEE = 200.0                  -- (when the rule doesn't say)
local CLEANUP_FLEE = 200.0          -- one given up on this near it flees
local DROP_CLEAR = 300.0            -- none appears this near it
local GONE_RANGE = 150.0            -- one given up on goes once no player is this near
local SPOT_MIN, SPOT_MAX = 30.0, 330.0     -- (what a client's answer is held to)

local function waitFor(e)
    local t = GetGameTimer()
    while not DoesEntityExist(e) and GetGameTimer() - t < 3000 do Wait(0) end
    return DoesEntityExist(e)
end

local function stateOf(s)
    if not s.chase then s.chase = { units = {}, slots = {}, spawned = {}, last = {}, area = {}, delay = {}, old = {} } end
    return s.chase
end

--- The rule's chase, with the rule, or nil.
local function chaseOf(s, t)
    local r = s.rule[t]
    if not r or r < 0 or r >= Mission.MAX_RULES then return nil end
    local list = s.mission.teams[t + 1].chase
    return list and list[r + 1] or nil, r
end

local function ready(s, t, r, c)
    return not c.mid or s.midpoint[t] ~= nil and s.midpoint[t][r] == true
end

--- The team's drop-off (of several, the one nearest to `p`), or nil when it has none.
local function dropPoint(s, t, r, p)
    local d = r and Rules.drop(s, t, r)
    if not d then return nil end
    if d.garages then
        local best
        for _, g in ipairs(d.garages) do
            local at = vec3(g.x, g.y, g.z)
            if not best or #(p - at) < #(p - best) then best = at end
        end
        return best
    end
    if d.type == Mission.DROP.VEHICLE then
        local e = d.vehicle >= 0 and s:entity('vehicles', d.vehicle)
        return e and GetEntityCoords(e) or nil
    end
    if d.type == Mission.DROP.AREA and d.pos and d.pos2 then return (d.pos + d.pos2) / 2 end
    return d.pos
end

--- How far a point is from it (nil: there is none).
local function dropDistance(s, t, r, p)
    local at = dropPoint(s, t, r, p)
    return at and #(p - at) or nil
end

--- Is the team's rule held up until its chasers are gone (their CURRENT_OBJECTIVE_LOSE_GANG_BACKUP)? Not before the first
--- of the run has turned up.
function Chase.losing(s, t)
    local c, r = chaseOf(s, t)
    if not c or not c.lose or not s.chase or not s.chase.seen or not ready(s, t, r, c) or not s:teamPlayed(t) then return false end
    local st = s.chase
    if ((st.spawned[t] or {})[r] or 0) < (c.max or 0) and Chase.hasTarget(s, t) then return true end
    return next(st.units) ~= nil
end

local function livePlayer(s, src)
    local info = s.members[src]
    local ped = info and not info.watch and not info.dead and GetPlayerPed(src) or 0
    return ped ~= 0 and GetEntityHealth(ped) > 0 and ped or nil
end

function Chase.hasTarget(s, t)
    for src, info in pairs(s.members) do
        if info.team == t and livePlayer(s, src) then return true end
    end
    return false
end

--- Who of the team can be chased (their PBBOOL_CHASE_TARGET): everybody, but while something is to be delivered and
--- somebody has it, only who has it or rides with them; and nobody close to the drop-off.
local function targets(s, t, r, losing)
    local held, holders, carrying = Rules.heldFor(s, t), {}, false
    local any = false
    for _, ob in ipairs(Rules.objectivesFor(s, t)) do
        if ob.logic ~= L.GET_AND_DELIVER then any = true end
        local h = ob.logic == L.GET_AND_DELIVER and held[ob.kind .. ob.i]
        if h then
            carrying = true
            if not h.waits then
                for _, id in ipairs(h.who) do holders[#holders + 1] = id end
            end
        end
    end
    local out = {}
    for src, info in pairs(s.members) do
        local ped = info.team == t and livePlayer(s, src)
        if ped then
            local ok = any or not carrying
            local veh = GetVehiclePedIsIn(ped, false)
            for _, id in ipairs(holders) do
                if id == src or veh ~= 0 and veh == GetVehiclePedIsIn(s:actorPed(id) or 0, false) then ok = true end
            end
            local far = dropDistance(s, t, r, GetEntityCoords(ped))
            if ok and (losing or not far or far > TARGET_CLEAR) then out[#out + 1] = { src = src, ped = ped, far = far } end
        end
    end
    table.sort(out, function(a, b) return a.src < b.src end)
    return out
end

--- Has one of them met the rule's area (once is enough for the rule)?
local function areaMet(s, st, t, r, c, list)
    st.area[t] = st.area[t] or {}
    if st.area[t][r] then return true end
    if #list == 0 or not ready(s, t, r, c) and c.area then return false end
    for _, x in ipairs(list) do
        if not c.area or Mission.inShape({ area = c.area }, GetEntityCoords(x.ped)) == (c.side == 'inside') then
            st.area[t][r] = true
            return true
        end
    end
    return false
end

local function chasing(st, t)
    local mine, all = 0, 0
    for _, u in pairs(st.units) do
        all = all + 1
        if u.team == t then mine = mine + 1 end
    end
    return mine, all
end

--- May one more come after this team now (their SHOULD_CHASE_BACKUP_SPAWN_FOR_TEAM, SHOULD_ALLOW_BACKUP_SPAWN)?
local function wanted(s, st, t)
    local c, r = chaseOf(s, t)
    if not c or not s:teamPlayed(t) then return nil end
    local list = targets(s, t, r, Chase.losing(s, t))
    if not areaMet(s, st, t, r, c, list) or not ready(s, t, r, c) then return nil end
    local key = ('%d:%d'):format(t, r)
    if (c.delay or 0) > 0 then
        st.delay[key] = st.delay[key] or GetGameTimer()
        if GetGameTimer() - st.delay[key] <= c.delay * 1000 then return nil end
    end
    local mine, all = chasing(st, t)
    if mine >= c.n or c.shared and all >= c.n then return nil end
    if (c.max or 0) > 0 and ((st.spawned[t] or {})[r] or 0) >= c.max then return nil end
    if st.last[t] and GetGameTimer() - st.last[t] < BETWEEN_MS then return nil end
    return c, r, list
end

--- Whom: the first nobody is after, else who has the fewest after them; nobody near where they would turn back.
local function pick(s, st, t, c, list)
    local best, fewest
    local lose = Chase.losing(s, t)
    for _, x in ipairs(list) do
        if lose or not x.far or x.far > (c.flee or FLEE) + 50.0 then
            local n = 0
            for _, u in pairs(st.units) do if u.target == x.src then n = n + 1 end end
            if not best or n < fewest then best, fewest = x, n end
        end
    end
    return best
end

-- ---- one car ---------------------------------------------------------------------------------------------------

local function remove(u)
    for _, e in ipairs(u.peds or {}) do if DoesEntityExist(e) then DeleteEntity(e) end end
    if u.veh and DoesEntityExist(u.veh) then DeleteEntity(u.veh) end
end

local function pedDead(u, n)
    local e = u.peds[n]
    if not DoesEntityExist(e) or Entity(e).state.pdDead then return true end
    if GetEntityHealth(e) > 0 then u.seen[n] = true return false end
    return u.seen[n] == true                             -- (one not read yet has no health either)
end

local function dead(u)
    for n in ipairs(u.peds) do if not pedDead(u, n) then return false end end
    return true
end

--- Make it where the player's game found room. Runs in a thread of its own.
local function make(s, st, slot, ask, at, forwards)
    local c, t, r = ask.chase, ask.team, ask.rule
    local attempt = s.attempt or 1
    local u = { team = t, rule = r, kind = c.kind, target = ask.target, flee = c.flee or FLEE, despawn = c.despawn, cop = c.cop, peds = {}, seen = {}, at = GetGameTimer() }
    local function off() return s:stale(attempt) or s.phase ~= 'running' or s.chase ~= st end
    u.veh = CreateVehicleServerSetter(joaat(c.vehicle), c.type or 'automobile', at.x, at.y, at.z + (c.lift or 0.0), at.w)
    if not u.veh or u.veh == 0 or not waitFor(u.veh) or off() then remove(u) return false end
    local gun = joaat(c.weapons[math.random(#c.weapons)])
    local people = c.peds
    if c.kind == 'LOST' and math.random(0, 9) <= 6 then people = 1 end
    SetEntityRoutingBucket(u.veh, s.bucket)
    SetEntityOrphanMode(u.veh, 2)
    SetEntityDistanceCullingRadius(u.veh, 600.0)
    for n = 1, people do
        local e = CreatePed(4, joaat(c.ped), at.x, at.y, at.z + 1.0 + n, at.w, true, true)
        if e and e ~= 0 then u.peds[#u.peds + 1] = e end
        if not e or e == 0 or not waitFor(e) or off() then remove(u) return false end
        SetEntityRoutingBucket(e, s.bucket)
        SetEntityOrphanMode(e, 2)
        SetEntityDistanceCullingRadius(e, 600.0)
        Entity(e).state:set('pdChase', { sid = s.id, veh = NetworkGetNetworkIdFromEntity(u.veh), seat = n - 2, gun = gun, team = t, rule = r, forwards = forwards or nil }, true)
    end
    Entity(u.veh).state:set('pdChase', { sid = s.id, team = t, rule = r, forwards = forwards or nil }, true)
    st.units[slot] = u
    st.seen = true
    st.last[t] = GetGameTimer()
    st.spawned[t] = st.spawned[t] or {}
    st.spawned[t][r] = (st.spawned[t][r] or 0) + 1
    s:log('team %d rule %d: %s after %s (%d of %d), %s', t, r, c.kind, s:actorName(ask.target), st.spawned[t][r], c.max or 0,
          forwards and 'ahead' or 'from behind')
    s:broadcast()
    return true
end

--- Its ped turns and flees from the drop-off.
local function fleeFrom(e, at)
    Entity(e).state:set('pdChaseFlee', { at.x, at.y, at.z }, true)
end

--- Given up on or all dead: no longer the mission's (their CLEANUP_BACKUP_UNIT). It goes on as it is until no player is
--- near, but whoever is close to the drop-off flees from it, and with `flee` all of them do.
local function giveUp(s, st, slot, why, flee)
    local u = st.units[slot]
    st.units[slot] = nil
    st.slots[slot] = GetGameTimer()
    st.old[#st.old + 1] = u
    local _, r = chaseOf(s, u.team)
    for _, e in ipairs(u.peds) do
        local p = DoesEntityExist(e) and GetEntityCoords(e)
        local at = p and dropPoint(s, u.team, r, p)
        if at and (flee or #(p - at) < CLEANUP_FLEE) then fleeFrom(e, at) end
    end
    s:log('team %d: %s %s', u.team, u.kind, why)
    s:broadcast()
end

local function brain(s, st, slot, u)
    local ped = livePlayer(s, u.target)
    local c, r = chaseOf(s, u.team)
    if not DoesEntityExist(u.veh) then return giveUp(s, st, slot, 'is gone') end
    if dead(u) then return giveUp(s, st, slot, 'dead') end
    if u.despawn and (not c or c.kind ~= u.kind) then return giveUp(s, st, slot, 'turned back: others come', true) end
    if not ped then return giveUp(s, st, slot, 'lost whom it was after') end
    local p = GetEntityCoords(ped)
    local dist = #(GetEntityCoords(u.veh) - p)
    if dist > TOO_FAR then return giveUp(s, st, slot, 'left behind') end
    if dist > FAR then
        u.farAt = u.farAt or GetGameTimer()
        if GetGameTimer() - u.farAt > FAR_MS then return giveUp(s, st, slot, 'left behind') end
    else
        u.farAt = nil
    end
    if r and not u.fleeing and not Chase.losing(s, u.team) then
        local at = dropPoint(s, u.team, r, p)
        if at and #(p - at) < u.flee then
            u.fleeing = true
            for _, e in ipairs(u.peds) do if DoesEntityExist(e) then fleeFrom(e, at) end end
            s:log('team %d: %s flees from the drop-off', u.team, u.kind)
        end
    end
end

local function sweep(s, st)
    for n = #st.old, 1, -1 do
        local u, near = st.old[n], false
        local e = DoesEntityExist(u.veh) and u.veh or u.peds[1]
        if e and DoesEntityExist(e) then
            for _, x in ipairs(u.peds) do
                for src in pairs(s.members) do
                    local ped = GetPlayerPed(src)
                    if ped ~= 0 and (#(GetEntityCoords(e) - GetEntityCoords(ped)) < GONE_RANGE
                                     or DoesEntityExist(x) and #(GetEntityCoords(x) - GetEntityCoords(ped)) < GONE_RANGE) then near = true end
                end
            end
        end
        if not near then
            remove(u)
            table.remove(st.old, n)
        end
    end
end

--- Every tick of the rules.
function Chase.tick(s)
    if not s.chase then
        local any = false
        for t = 0, s.mission.teamCount - 1 do any = any or chaseOf(s, t) and true end
        if not any then return end
    end
    local st, now = stateOf(s), GetGameTimer()
    for slot, u in pairs(st.units) do brain(s, st, slot, u) end
    sweep(s, st)
    local ask = st.ask
    if ask then
        if not ask.making and (now - ask.at > ASK_MS or s.rule[ask.team] ~= ask.rule or not livePlayer(s, ask.target)) then
            st.slots[ask.slot], st.ask = now, nil
        end
        return
    end
    for slot = 1, UNITS do
        if not st.units[slot] then
            st.slots[slot] = st.slots[slot] or now
            if now - st.slots[slot] > WAIT_MS then
                -- the team with the fewest after it, and of those the one with the most to go after
                local best
                for t = 0, s.mission.teamCount - 1 do
                    local c, r, list = wanted(s, st, t)
                    local mine = chasing(st, t)
                    if c and (not best or mine < best.mine or mine == best.mine and #list > #best.list) then
                        best = { team = t, rule = r, chase = c, list = list, mine = mine }
                    end
                end
                local x = best and pick(s, st, best.team, best.chase, best.list)
                if x then
                    st.token = (st.token or 0) + 1
                    st.ask = { slot = slot, team = best.team, rule = best.rule, chase = best.chase, target = x.src, at = now, token = st.token }
                    TriggerClientEvent('pd_mission:client:chaseSpot', x.src, s.id, st.token, best.chase.forward or 0, ASK_MS - 1000)
                    return
                end
                st.slots[slot] = now
                return
            end
        end
    end
end

--- The chased player's game found a place on a road (x, y, z, heading), ahead of them or not.
function Chase.spot(s, src, token, at, forwards)
    local st = s.chase
    local ask = st and st.ask
    if not ask or ask.making or ask.token ~= token or ask.target ~= src then return end
    local ped = livePlayer(s, src)
    local ok = ped and type(at) == 'table'
    for n = 1, 4 do ok = ok and type(at[n]) == 'number' and at[n] == at[n] and math.abs(at[n]) < 10000.0 end
    if not ok then return end
    local p = vec3(at[1], at[2], at[3])
    local dist = #(p - GetEntityCoords(ped))
    local far = dropDistance(s, ask.team, ask.rule, p)
    if dist < SPOT_MIN or dist > SPOT_MAX or far and far < DROP_CLEAR and not Chase.losing(s, ask.team) or not wanted(s, st, ask.team) then
        st.slots[ask.slot], st.ask = GetGameTimer(), nil
        return
    end
    for _, u in pairs(st.units) do
        if DoesEntityExist(u.veh) and #(GetEntityCoords(u.veh) - p) < 15.0 then
            st.slots[ask.slot], st.ask = GetGameTimer(), nil
            return
        end
    end
    ask.making = true
    CreateThread(function()
        local good, err = pcall(make, s, st, ask.slot, ask, vec4(at[1] + 0.0, at[2] + 0.0, at[3] + 0.0, at[4] + 0.0), forwards == true)
        if not good then print(('[pd_mission] #%d chase: %s'):format(s.id, err)) end
        if st.ask == ask then st.ask = nil end
        st.slots[ask.slot] = GetGameTimer()
    end)
end

--- The run ends or starts over: all of them go.
function Chase.clear(s)
    local st = s.chase
    s.chase = nil
    if not st then return end
    for _, u in pairs(st.units) do remove(u) end
    for _, u in ipairs(st.old) do remove(u) end
end

--- For a member's state: the peds after the crew, and whether their rule waits for them to be gone.
function Chase.snapshot(s, t)
    local st = s.chase
    if not st then return nil end
    local peds, vehs = {}, {}
    for _, u in pairs(st.units) do
        if DoesEntityExist(u.veh) then vehs[#vehs + 1] = NetworkGetNetworkIdFromEntity(u.veh) end
        for _, e in ipairs(u.peds) do
            if DoesEntityExist(e) then peds[#peds + 1] = { net = NetworkGetNetworkIdFromEntity(e), cop = u.cop } end
        end
    end
    return { peds = peds, vehs = vehs, lose = Chase.losing(s, t) or nil }
end

--- Dev: how it stands.
function Chase.dev(s)
    local st = s.chase
    if not st then return nil end
    local out = { ask = st.ask and { team = st.ask.team, target = st.ask.target } or nil, old = #st.old, units = {}, spawned = {} }
    for slot, u in pairs(st.units) do
        local p = livePlayer(s, u.target)
        out.units[tostring(slot)] = { kind = u.kind, team = u.team, target = u.target, fleeing = u.fleeing, dead = dead(u),
                                      dist = p and DoesEntityExist(u.veh) and math.floor(#(GetEntityCoords(p) - GetEntityCoords(u.veh))) or nil }
    end
    for t, rules in pairs(st.spawned) do for r, n in pairs(rules) do out.spawned[('%d:%d'):format(t, r)] = n end end
    return out
end
