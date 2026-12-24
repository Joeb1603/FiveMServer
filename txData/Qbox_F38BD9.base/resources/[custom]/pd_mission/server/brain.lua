-- Their ped brain (FM_Mission_Controller_Peds_Brain.sch), on the server as theirs runs on the host: for every
-- mission ped, when its tasks start (MANAGE_PED_TASK_ACTIVATION), what state it is in (PROCESS_PED_TASK_NOTHING_BRAIN:
-- its route of goto points first, then its action: combat, go to / defend / attack the rule's target, take cover,
-- wander, hold its area), and how far along its route it is (HAS_PED_ARRIVED_AT_GOTO_COORDS_DESTINATION and
-- SHOULD_PED_MOVE_ON_FROM_GOTO_COORDS_STATE). The state goes on the ped (state bag pdMissionTask) and the client that
-- owns the ped carries it out (client/brain.lua, their ped body).
-- Cut down: what their SHOULD_PED_START_COMBAT reads of the game (in combat, fleeing, alerted) is judged here from the
-- run's alarm and the ped's relation; the activation sight check is the range alone; helicopter pilots with a route
-- keep client/routes.lua (their own route code, tested on the Fleeca Cargobob).

Brain = {}

local ACTION = { NOTHING = 0, GOTO = 1, DEFEND = 2, ATTACK = 3, COMBAT = 4, AIM_AT = 5, COVER = 6, THROW = 7 }
local STYLE = { AGGRESSIVE = 0, DEFENSIVE = 1, BERSERK = 2 }
local PT = { EXIT_VEHICLE = 0, IGNORE_NAVMESH = 4, ACHIEVEHEADING = 6, PLANETAXI = 7 }    -- PED_ASSOCIATED_GOTO_TASK_TYPE_*
local R = Mission.RELATION
local TICK_MS = 500
local UNARMED = joaat('WEAPON_UNARMED')

local ROPE_RANGE = 22.0

local function hasBit(v, b) return ((v or 0) >> b) & 1 == 1 end

local function nearestActor(s, pos)
    local best, bestD
    for _, a in ipairs(s:actors()) do
        local d = #(GetEntityCoords(a.ped) - pos)
        if not bestD or d < bestD then best, bestD = a, d end
    end
    return best, bestD
end

local function vehicleOf(ped)
    local v = GetVehiclePedIsIn(ped, false)
    if v == 0 then return 0, nil end
    return v, GetVehicleType(v)
end

--- Their SHOULD_PED_START_COMBAT, judged on the server: the ped would be fighting (the alarm has reached it and it is
--- wary of or hostile to a team, or it hates a team and has seen one of it), and its combat style lets it.
local function startsCombat(s, d, ped)
    local b = d.brain or {}
    local fighting = false
    for t = 0, s.mission.teamCount - 1 do
        local rel = d.relation and d.relation[t + 1]
        if s.aggroed(ped) and (rel == R.HATE or rel == R.DISLIKE) then fighting = true break end
        -- (it has seen its enemy: its owner's word, client/spook.lua)
        if rel == R.HATE and Entity(ped).state.pdAware then fighting = true end
        if fighting then break end
    end
    if not fighting then return false end
    local style = b.style or STYLE.AGGRESSIVE
    if style == STYLE.AGGRESSIVE or style == STYLE.BERSERK then return true end
    if style == STYLE.DEFENSIVE then return (d.weapon or 0) ~= 0 and d.weapon ~= UNARMED end
    return false
end

--- Their MANAGE_PED_TASK_ACTIVATION: a player (or bot) inside its activation area or range, or the ped about to
--- fight, and then a team at the rule of any of its associations (by its action start mode).
local function activates(s, d, ped)
    local b = d.brain or {}
    -- (their ciPED_BSTwo_TriggerTasksOnAggro: only once it has noticed the crew, Brain.aggroed)
    if d.aggro and d.aggro.tasks then return false end
    local here = GetEntityCoords(ped)
    local near
    if b.area then
        local a = nearestActor(s, here)
        near = (a and Rules.inAngledArea(GetEntityCoords(a.ped), Mission.vec(b.area[1]), Mission.vec(b.area[2]), b.area[3] + 0.0))
               or startsCombat(s, d, ped)
    elseif (b.range or 0) ~= 0 then
        local _, dist = nearestActor(s, here)
        near = (dist and dist <= b.range) or startsCombat(s, d, ped)
    else
        near = true
    end
    if not near then return false end
    if not b.activate then return true end
    for _, a in ipairs(b.activate) do
        if Rules.reached(s, a[3], a[1], a[2]) then return true end
    end
    return false
end

--- Their SHOULD_PED_STOP_TASKS: a team at a rule (or at its midpoint) stops the ped's tasks for good.
local function stops(s, d)
    local st = d.brain and d.brain.stop
    if not st then return false end
    local team, rule, mid = st[1], st[2], st[3]
    if (s.rule[team] or -1) < rule then return false end
    if mid then return s.midpoint[team] ~= nil and s.midpoint[team][rule] == true end
    return true
end

--- Their ciPED_BSThree_CancelTasksToCombatPlayers (RUN_PED_BODY_SPOOKED_AND_CANCEL_TASKS_CHECKS): a ped that would
--- fight, with an enemy near, drops its tasks for good and fights. Found 2026-12-23: the Signal's cops held their guns
--- on Avi Schwartzman through the whole gunfight about them, and one shot him dead. On foot only: theirs do it at the
--- wheel too (ROADMAP.md).
local function cancels(s, d, ped)
    local near = d.brain and d.brain.cancel or 0
    if near <= 0 or GetVehiclePedIsIn(ped, false) ~= 0 or not startsCombat(s, d, ped) then return false end
    if s.aggroed(ped) then return true end
    for t = 0, s.mission.teamCount - 1 do
        if (d.relation and d.relation[t + 1]) ~= R.LIKE then
            for _, a in ipairs(s:actors(t)) do
                if #(GetEntityCoords(a.ped) - GetEntityCoords(ped)) < near then return true end
            end
        end
    end
    return false
end

--- The objective entities of a team at a rule (any entry of their chains), for a ped whose action targets that
--- rule (their MC_serverBD.iTargetType[rule][team] and GET_PED_OBJECTIVE_TARGET_*): the nearest one there is.
local function ruleTarget(s, team, rule, from)
    local best, bestD
    for _, kind in ipairs(Mission.KINDS) do
        for i, o in pairs(s.obj[kind]) do
            for _, entry in ipairs(o.data.chain[team + 1] or {}) do
                if entry[1] == rule then
                    local at
                    if kind == 'locations' then
                        at = Mission.vec(o.data.pos)
                    elseif kind ~= 'playerRules' then
                        local e = s:entity(kind, i)
                        if e and GetEntityHealth(e) ~= 0 then at = GetEntityCoords(e) end
                    end
                    if at then
                        local dist = #(at - from)
                        if not bestD or dist < bestD then
                            best = kind == 'locations' and { pos = { at.x, at.y, at.z } } or { kind = kind, i = i }
                            bestD = dist
                        end
                    end
                    break
                end
            end
        end
    end
    return best
end

--- Their SET_PED_HAS_VALID_GOTO: the route point the ped is at may wait for its team's rule, or for a player near a
--- place, before the ped sets off for it.
local function pointOpen(s, d, n)
    local pt = d.route.points[n + 1]
    if not pt then return false end
    local byRule = (pt.rule or -1) ~= -1 and (d.team or -1) ~= -1
    local byArea = pt.area ~= nil
    if not byRule and not byArea then return true end
    if byRule and (s.rule[d.team] or -1) < pt.rule then return false end
    if byArea then
        local centre, radius = Mission.vec(pt.area[1]), pt.area[2]
        for _, a in ipairs(s:actors()) do
            if #(GetEntityCoords(a.ped) - centre) <= radius then return true end
        end
        return false
    end
    return true
end

--- Its second task waits until it is this near what that is about, if it says so.
local function nearTarget(s, sa, ped, on)
    if not sa.within then return true end
    -- (once on it, a quarter further, 5 m at least, before it is out of it)
    local range = sa.within + (on and math.max(sa.within * 0.25, 5.0) or 0.0)
    local e = s:entity(sa.target.kind, sa.target.i)
    return e ~= nil and #(GetEntityCoords(e) - GetEntityCoords(ped)) <= range
end

--- Their PROCESS_PED_TASK_NOTHING_BRAIN: what the ped does now.
local function choose(s, b, d, ped)
    local bd = d.brain or {}
    b.k, b.target, b.waitFrom, b.leave = nil, nil, nil, nil
    if not b.active and not b.sec then b.st = 'nothing' return end
    if b.sec then
        if d.secondary and not b.atSec then b.st, b.k = 'goto', 'sec' return end
        local sa = bd.secondary
        if sa and sa.action and sa.action ~= ACTION.NOTHING then
            if sa.action == ACTION.COMBAT or sa.action == ACTION.THROW then b.st = 'combat' return end
            local tgt = sa.target or ruleTarget(s, sa.team, sa.rule, GetEntityCoords(ped))
            if tgt and tgt.kind and not s:entity(tgt.kind, tgt.i) then tgt = nil end
            if tgt then b.st, b.target = ({ [ACTION.GOTO] = 'goto_target', [ACTION.DEFEND] = 'defend',
                                             [ACTION.ATTACK] = 'attack', [ACTION.AIM_AT] = 'aim' })[sa.action] or 'nothing', tgt
                return end
        end
    end
    if b.active and not b.stopped then
        if d.route and not b.at then
            if pointOpen(s, d, b.n) then b.st, b.k = 'goto', 'route' return end
            b.st = 'waiting'                                   -- (their state stays "choose" until the point opens)
            return
        end
        local action = bd.action or ACTION.NOTHING
        if action == ACTION.COVER and (bd.alwaysCover or not startsCombat(s, d, ped)) then b.st = 'cover' return end
        if action == ACTION.COMBAT or action == ACTION.THROW then b.st = 'combat' return end
        if action ~= ACTION.NOTHING and (d.team or -1) >= 0 and (d.rule or -1) >= 0 then
            local tgt = ruleTarget(s, d.team, d.rule, GetEntityCoords(ped))
            local st = ({ [ACTION.GOTO] = 'goto_target', [ACTION.DEFEND] = 'defend', [ACTION.ATTACK] = 'attack',
                          [ACTION.AIM_AT] = 'aim' })[action]
            if tgt and st then b.st, b.target = st, tgt return end
        end
    end
    if b.active and startsCombat(s, d, ped) then b.st = 'combat' return end
    if b.active and not b.stopped then
        if bd.wander then b.st = 'wander' return end
        if GetVehiclePedIsIn(ped, false) == 0 and not bd.idle and bd.canMove then b.st = 'hold' return end
    end
    b.st = 'nothing'
end

--- Their SHOULD_PED_GETOUT: at the end of a route that doesn't loop (unless told to stay in or to wander / flee
--- after), or at the secondary goto, a ped leaves its vehicle (not a boat).
local function getsOut(b, d, vtype)
    local bd = d.brain or {}
    if not vtype or vtype == 'boat' or bd.neverLeave then return false end
    if b.k == 'sec' then return not bd.stayIn end
    return not bd.stayIn and b.n >= #d.route.points - 1 and not d.route.loop and not (bd.wander or bd.flee)
end

--- Their HAS_PED_ARRIVED_AT_GOTO_COORDS_DESTINATION: how near counts as there, by the point's own radius, the
--- route's, or theirs for a ped on foot, in a vehicle, a helicopter or a plane.
local function arriveSize(b, d, vtype)
    local inVeh = vtype ~= nil
    if b.k == 'sec' then
        local size = inVeh and (vtype == 'heli' and 80.0 or vtype == 'plane' and 150.0 or 20.0) or 5.0
        if (d.route and d.route.arrival or 0) ~= 0 then size = d.route.arrival + 3.0 end
        return size
    end
    local pt = d.route.points[b.n + 1]
    local custom, whole = pt.radius or 0.0, d.route.arrival or 0
    if whole ~= 0 or custom ~= 0 then
        local size = (custom ~= 0 and custom or whole) + 3.0     -- (their high-priority ped's +1.2 under 3 m: not read)
        if vtype == 'plane' then size = size + 17.0 end
        if inVeh then
            size = math.max(size, 5.0)
            if vtype == 'heli' then size = math.max(size, 20.0) end
            if vtype == 'plane' then size = math.max(size, 38.0) end
        end
        return size
    end
    if not inVeh then return 5.0 end
    if vtype == 'heli' then return 80.0 end
    if vtype == 'plane' and not hasBit(pt.bits, PT.PLANETAXI) then return 150.0 end
    return 20.0
end

local function listed(list, i)
    for _, v in ipairs(list or {}) do if v == i then return true end end
    return false
end

--- Their IS_TEAM_ON_RIGHT_RULE_TO_DO_PED_ARRIVAL_RESULTS.
local function rightRule(s, bd, t, failCheck)
    local pr = bd.progresses and bd.progresses[t + 1] or -2
    if pr < 0 then return true end
    local now = s.rule[t] or -1
    if (bd.future and bd.future[t + 1] and not failCheck) or (bd.upTo and bd.upTo[t + 1]) then return now <= pr end
    return now == pr
end

--- A guard that sets off at the alarm and passes "the current rule" means the one its tasks are for. Ours: found
--- 2026-12-23, the Signal's crew reached Avi while the cop who confronts them was still walking, or before he saw them,
--- and his arrival passed "Take out the cops" with every cop alive.
local function lateAlarm(s, d, t)
    local bd = d.brain or {}
    if not (d.aggro and d.aggro.tasks) or (bd.progresses and bd.progresses[t + 1] or -2) >= 0 then return false end
    for _, a in ipairs(bd.activate or {}) do
        if a[1] == t then return s.rule[t] ~= a[2] end
    end
    return false
end

--- Their MANAGE_PED_ARRIVAL_RESULTS, when a ped has finished its route: it fails a team it is critical to (the
--- Wet Work prosecutors reaching their office), or moves a team on (its current rule, a rule ahead, or every rule
--- up to one).
local function arrivalResults(s, i, d)
    local bd = d.brain or {}
    if bd.onTaskDone then return end                  -- (their results at the end of the action instead: not built)
    for t = 0, s.mission.teamCount - 1 do
        local a = s.mission.arrivals and s.mission.arrivals[t + 1]
        if a and s:teamPlayed(t) then
            if listed(a.fail, i) and rightRule(s, bd, t, true) then
                s:log('team %d failed: ped %d got where it was going', t, i)
                return Rules.fail(s, t, 'LPEDARV')
            elseif listed(a.pass, i) and rightRule(s, bd, t, false) and not lateAlarm(s, d, t) then
                local now, pr = s.rule[t] or -1, bd.progresses and bd.progresses[t + 1] or -2
                if now < Mission.MAX_RULES then
                    if pr ~= -1 and pr >= 0 and now ~= pr then
                        if bd.future and bd.future[t + 1] then
                            s:log('team %d: ped %d arrived, rule %d will be skipped', t, i, pr)
                            Rules.skipLater(s, t, pr)
                        else
                            s:log('team %d: ped %d arrived, rules up to %d pass', t, i, pr)
                            Rules.passUpTo(s, t, pr)
                        end
                    else
                        s:log('team %d rule %d: ped %d arrived', t, now, i)
                        Rules.skip(s, t)
                    end
                end
            end
        end
    end
end

--- The goto state: arrived, waited, then on to the next point (or round again, or the route is done).
local function onRoute(s, b, d, ped)
    local bd = d.brain or {}
    local veh, vtype = vehicleOf(ped)
    -- A looping route ends when the ped would fight (unless it keeps to its tasks on aggro).
    if b.k == 'route' and d.route.loop and not bd.stayOnAggro and startsCombat(s, d, ped) then
        b.at = true
        return choose(s, b, d, ped)
    end
    local target = b.k == 'sec' and Mission.vec(d.secondary.pos) or Mission.vec(d.route.points[b.n + 1].pos)
    b.out = getsOut(b, d, vtype)
    b.leave = nil
    -- (one that ropes down goes once its helicopter hangs over the place: theirs from 80 m, held up by the task itself.
    -- Down, it is there: one that was told to, as this server reads a crew just made as out of its vehicle at first)
    local roped = bd.rope and b.k ~= 'sec'
    local down = roped and veh == 0 and b.roped
    if roped and veh ~= 0 and #(GetEntityCoords(ped) - target) >= ROPE_RANGE then return end
    if not down and not (roped and veh ~= 0) and #(GetEntityCoords(ped) - target) >= arriveSize(b, d, vtype) then return end
    if b.k == 'sec' then
        b.atSec = true
        return choose(s, b, d, ped)
    end
    local pt = d.route.points[b.n + 1]
    if bd.rope and veh ~= 0 and vtype == 'heli' then
        b.leave, b.roped = 'rope', true           -- (their TASK_RAPPEL_FROM_HELI, client/brain.lua)
        return
    end
    if (hasBit(pt.bits, PT.EXIT_VEHICLE) or b.out) and veh ~= 0 then
        -- Arrived in a car that is to be left: stopped, then out (their TASK_PED_STOP_VEHICLE / TASK_PED_LEAVE_VEHICLE,
        -- client/brain.lua). Found 2026-11-23: left to GTA's own 4 m arrival, the Plane setup's reinforcements
        -- circled their stop in the Vagos camp for six minutes, shooting from their cars, and none got out.
        if hasBit(pt.bits, PT.EXIT_VEHICLE) or not (vtype == 'heli' or vtype == 'plane') then
            b.leave = true
            return
        end
    end
    if (pt.wait or 0) > 0 then
        b.waitFrom = b.waitFrom or GetGameTimer()
        if GetGameTimer() - b.waitFrom < pt.wait then return end
    end
    b.waitFrom = nil
    if b.n + 1 < #d.route.points then
        b.n = b.n + 1
    elseif d.route.loop then
        b.n = 0
    else
        b.at = true
        arrivalResults(s, b.i, d)
        if s.phase ~= 'running' then return end
    end
    choose(s, b, d, ped)
end

local function publish(s, i, b, ped)
    local msg = { st = b.st, n = b.n, k = b.k, target = b.target, wait = b.waitFrom ~= nil or nil, out = b.out or nil,
                  leave = b.leave or nil, spooked = s.aggroed(ped) or nil }
    local key = json.encode(msg)
    if key == b.sent then return end
    b.sent = key
    b.v = (b.v or 0) + 1
    msg.v = b.v
    Entity(ped).state:set('pdMissionTask', msg, true)
    if s.journal or GetConvar('pd_mission_brainlog', 'false') == 'true' then
        s:log('ped %d: %s%s%s', i, b.st, b.k and (' ' .. b.k .. ' ' .. b.n) or '', b.waitFrom and ' (waiting)' or '')
    end
end

--- Helicopter pilots with a route fly it by client/routes.lua.
local function routesFlies(s, d)
    local v = d.vehicle and d.vehicle >= 0 and s.mission.vehicles[d.vehicle + 1]
    return d.route ~= nil and v and v.type == 'heli' and (d.seat or -1) == -1 or false
end

--- A helicopter's route waits for somebody near (its activation range): any of the run, wherever its pilot's game is.
local function noteNear(s, d, ped)
    local range = d.route.activation or 0
    if range <= 0 or Entity(ped).state.pdMissionNear then return end
    local _, dist = nearestActor(s, GetEntityCoords(ped))
    if dist and dist <= range then Entity(ped).state:set('pdMissionNear', true, true) end
end

local AT_TARGET = { goto_target = true, defend = true, attack = true, aim = true }

--- An aircraft held off-screen (client/brain.lua farFlight) stays with the game that holds it, and that one can't know
--- it has brought it to a player too far from its own for either game to have the other: nor does a request for it get
--- through between two such games. So the server, which has everybody's place, puts the two in range of each other for a
--- moment and tells the near one to take it. Found 2026-12-23: the Convoy's helicopter, sent after one player, hung in
--- the air 180 m from them for good, held by the other's game 1.4 km off.
local HAND_RANGE = 250.0            -- (client/brain.lua AIR_FAR)
local HAND_MS = 5000                -- between tries, and how long the two are in range
local reaching = {}                 -- player -> when their range goes back

local function reach(src, now)
    local on = reaching[src] ~= nil
    reaching[src] = now + HAND_MS
    if on then return end
    local ped = GetPlayerPed(src)
    SetEntityDistanceCullingRadius(ped, 20000.0)
    CreateThread(function()
        while GetGameTimer() < reaching[src] do Wait(250) end
        reaching[src] = nil
        if DoesEntityExist(ped) then SetEntityDistanceCullingRadius(ped, 0.0) end
    end)
end

local function handOver(s, now)
    s.handedAt = s.handedAt or {}
    for i, veh in pairs(s.ents.vehicles) do
        if DoesEntityExist(veh) and Entity(veh).state.pdAirHeld and now - (s.handedAt[i] or -HAND_MS) >= HAND_MS then
            local p, owner = GetEntityCoords(veh), NetworkGetEntityOwner(veh)
            local near, nearD
            for src in pairs(s.members) do
                local ped = GetPlayerPed(src)
                local d = ped ~= 0 and #(GetEntityCoords(ped) - p)
                if d and d < HAND_RANGE and (not nearD or d < nearD) then near, nearD = src, d end
            end
            if near and near ~= owner and s.members[owner] then
                s.handedAt[i] = now
                reach(near, now)
                reach(owner, now)
                TriggerClientEvent('pd_mission:client:take', near, NetworkGetNetworkIdFromEntity(veh), p)
            end
        end
    end
end

local DROP_RANGE, DROP_RANGE_AIR = 150.0, 350.0

--- Their iPedNearDropOff: an enemy near where a team is to deliver runs from there (CHECK_FOR_DROP_OFF_FLEE; client/peds.lua),
--- unless told not to or, in the air, it has somebody to go for.
local function dropFlee(s, d, ped)
    local from
    if d.fleesDrop then
        local _, vtype = vehicleOf(ped)
        local flies = vtype == 'heli' or vtype == 'plane'
        local action = d.brain and d.brain.action or ACTION.NOTHING
        if not (flies and (action == ACTION.DEFEND or action == ACTION.ATTACK)) then
            for t = 0, s.mission.teamCount - 1 do
                local r, rel = s.rule[t], d.relation and d.relation[t + 1]
                local at = r and r < Mission.MAX_RULES and (rel == R.HATE or rel == R.DISLIKE) and s:teamPlayed(t) and s.mission.teams[t + 1].dropOff[r + 1]
                if at and not Mission.isZero(at) and #(GetEntityCoords(ped) - Mission.vec(at)) < (flies and DROP_RANGE_AIR or DROP_RANGE) then
                    from = at
                    break
                end
            end
        end
    end
    local bag = Entity(ped).state
    if (bag.pdDropFlee ~= nil) ~= (from ~= nil) then bag:set('pdDropFlee', from, true) end
end

function Brain.tick(s)
    if s.phase ~= 'running' then return end
    local now = GetGameTimer()
    if (s.brainAt or 0) > now then return end
    s.brainAt = now + TICK_MS
    s.brain = s.brain or {}
    handOver(s, now)
    for i, ped in pairs(s.ents.peds) do
        if s.phase ~= 'running' then return end
        local d = s.mission.peds[i + 1]
        local up = d and not s.released.peds[i] and DoesEntityExist(ped) and GetEntityHealth(ped) > 0
        if up and not s.collected[i] then dropFlee(s, d, ped) end
        -- (their ciPED_BS_Ped_Arrived_On_Death)
        if d and d.diesArrived and not up and not s.released.peds[i] and Rules.gone(s, 'peds', i) and not Waves.comesBack(s, 'peds', i) then
            local b = s.brain[i] or { st = 'nothing', n = 0, i = i }
            s.brain[i] = b
            if not b.at and not b.died then
                b.died = true
                arrivalResults(s, i, d)
                if s.phase ~= 'running' then return end
            end
        end
        if up and routesFlies(s, d) then
            noteNear(s, d, ped)
        elseif up then
            local b = s.brain[i]
            if not b then
                b = { st = 'nothing', n = 0, i = i }
                s.brain[i] = b
            end
            if s.collected[i] and not (d.brain and d.brain.grouped) then
                b.st, b.k, b.target = 'collected', nil, nil          -- (their iPartPedFollows: no tasks while grouped)
            else
                if not b.active and activates(s, d, ped) then
                    b.active = true
                    if d.brain and d.brain.alertOnStart and d.route then Entity(ped).state:set('pdAware', true, true) end
                    if stops(s, d) then b.stopped, b.at = true, true end
                    choose(s, b, d, ped)
                end
                local sa = d.brain and d.brain.secondary
                if not b.sec and not b.cancelled and sa and Rules.reached(s, sa.start, sa.team, sa.rule) and nearTarget(s, sa, ped) then
                    b.sec, b.target = true, nil
                    choose(s, b, d, ped)
                elseif b.sec and sa and sa.lapses and not nearTarget(s, sa, ped, true) then
                    b.sec, b.target = false, nil
                    choose(s, b, d, ped)
                end
                if b.active and not b.stopped and stops(s, d) then
                    b.stopped, b.at = true, true
                    choose(s, b, d, ped)
                elseif b.active and not b.cancelled and b.st ~= 'combat' and b.st ~= 'bail' and cancels(s, d, ped) then
                    b.cancelled, b.stopped, b.at, b.sec = true, true, true, false
                    b.st, b.k, b.target, b.waitFrom, b.leave = 'combat', nil, nil, nil, nil
                end
                local bd = d.brain or {}
                -- (its car can't get to a road: client/brain.lua wayBarred; their ciTASK_ABORT_GOTO_AND_FLEE)
                if bd.bails and b.st == 'goto' and Entity(ped).state.pdStuck then
                    b.st, b.at, b.stopped, b.k, b.target, b.waitFrom, b.leave = 'bail', true, true, nil, nil, nil, nil
                end
                -- in the vehicle it was sent to: it wanders off with it, or fights from it, as its file has it
                if b.st == 'goto_target' and bd.enter and b.target and b.target.kind == 'vehicles'
                    and GetVehiclePedIsIn(ped, false) == s:entity('vehicles', b.target.i) then
                    if bd.wander then b.st, b.target = 'wander', nil
                    elseif not bd.enter.calm and startsCombat(s, d, ped) then b.st, b.target = 'combat', nil end
                end
                if AT_TARGET[b.st] and b.target and b.target.kind and Rules.lost(s, b.target.kind, b.target.i) then
                    choose(s, b, d, ped)                             -- (theirs: back to choosing once the target is dead or gone)
                elseif b.st == 'goto' then
                    onRoute(s, b, d, ped)
                elseif b.st == 'collected' or b.st == 'nothing' or b.st == 'waiting' or b.st == 'hold' then
                    choose(s, b, d, ped)
                end
            end
            -- (one that keeps its tasks while it follows somebody just follows when it has none)
            local idle = s.collected[i] and (b.st == 'nothing' or b.st == 'waiting' or b.st == 'hold')
            local st = b.st
            if idle then b.st = 'collected' end
            publish(s, i, b, ped)
            b.st = st
        end
    end
end

--- A ped that watches for the crew noticed them (server/spook.lua; their PROCESS_SERVER_PED_AGGRO_TASK_CHOOSING): its
--- tasks start, or unless it keeps to them its route and action are dropped and it fights.
function Brain.aggroed(s, i, ped)
    s.brain = s.brain or {}
    local b, d = s.brain[i], s.mission.peds[i + 1]
    if not b then
        b = { st = 'nothing', n = 0, i = i }
        s.brain[i] = b
    end
    if b.st == 'bail' then return end
    if d.aggro.tasks then
        if not b.active then
            b.active = true
            if stops(s, d) then b.stopped, b.at = true, true end
            choose(s, b, d, ped)
        end
    elseif not (d.brain and d.brain.stayOnAggro) then
        b.active, b.cancelled, b.stopped, b.at, b.sec = true, true, true, true, false
        b.st, b.k, b.target, b.waitFrom, b.leave = 'combat', nil, nil, nil, nil
    end
end

--- Dev: every ped's brain state.
function Brain.dev(s)
    local out = {}
    for i, b in pairs(s.brain or {}) do
        out[tostring(i)] = { st = b.st, n = b.n, k = b.k, active = b.active, sec = b.sec, stopped = b.stopped, at = b.at,
                             wait = b.waitFrom and (GetGameTimer() - b.waitFrom) or nil, target = b.target }
    end
    return out
end
