-- Rockstar's mission rules (their legacy FM_Mission_Controller), on the server:
--   - Every ped, vehicle, object, location and player rule has, per team, a chain of objectives: its own priority
--     and rule type, then its extra objectives (tools/heist/build.py). Each holds a cursor into its chain.
--   - A team's current rule is the lowest priority among its objectives' current entries (their
--     RECALCULATE_OBJECTIVE_LOGIC / SERVER_UPDATE_*_LOGIC); when every objective at that priority is done, every
--     objective at or below it moves past it (their INVALIDATE_UP_TO_AND_INCLUDING_OBJECTIVE) and it is recalculated.
--   - An entity spawns by its iAssociatedSpawn mode against its team's rule (their SHOULD_ENTITY_SPAWN) and is
--     released once its cleanup team reaches its iCleanupObjective (their SHOULD_CLEANUP_VEH and friends).
-- Only the server decides: it reads every member's ped and every entity itself, four times a second.

Rules = {}

local L = Mission.LOGIC
local TICK_MS = 250
local COLLECT_RANGE, COLLECT_CAR, COLLECT_PLANE = 4.0, 12.0, 20.0      -- how near a player has to be to collect a ped

local function collectRange(ped)
    local v = GetVehiclePedIsIn(ped, false)
    if v == 0 then return COLLECT_RANGE end
    return GetVehicleType(v) == 'plane' and COLLECT_PLANE or COLLECT_CAR
end

local GARAGE_RADIUS = 6.0           -- a leader's-garage drop-off: their garage entrance marker, at least this wide
local APARTMENT_RADIUS = 5.0        -- a location that is "the heist apartment": this near the leader's front door
local CUTSCENE_PAD_MS = 1500        -- the fades around a cutscene's shots
local CUTSCENE_LATE_MS = 10000      -- how long past its length a member's game may still be showing it
local DEFAULT_CAPTURE_MS = 10000    -- a capture rule with no time set
local PICKUP_RANGE = 1.8            -- how near a player has to be to pick a mission object up
local VEHICLE_DROP_RANGE = 8.0      -- a vehicle delivered to a vehicle: this close on the map, any height
local LOSE_GRACE_MS = 3000          -- a rule that ends once the cops are lost waits this long for them to be given

-- ---- state ---------------------------------------------------------------------------------------------------

--- Never made on this go: a retry from this checkpoint leaves it out (their WILL_CHECKPOINTS_STOP_THIS_SPAWN: guards and cars
--- the crew had done with), or it would be cleaned up as it came (WILL_ENTITY_CLEANUP_IMMEDIATELY).
local function leftOut(s, d)
    if (s.attempt or 1) < 2 or (s.checkpoint or 0) < 1 or d.respawn then return false end      -- (one that comes back comes)
    for _, cp in ipairs(d.notAfter or {}) do if cp == s.checkpoint then return true end end
    local t, r = d.cleanupTeam or -1, d.cleanupRule or -1
    local from = t >= 0 and r >= 0 and s.startRule and s.startRule[t] or 0
    return from > 0 and from >= r + (d.cleanup and d.cleanup.mid and 1 or 0)
end

--- Start the run's rules. `from` ({ [team] = rule }, a retry from a checkpoint): each team starts on that rule,
--- everything before it counted as done.
function Rules.init(s, from)
    s.obj, s.teamRuleCache = {}, {}
    for _, kind in ipairs(Mission.KINDS) do
        s.obj[kind] = {}
        for i, d in ipairs(s.mission[kind] or {}) do
            local o = { cursor = {}, done = {} }
            for t = 0, s.mission.teamCount - 1 do o.cursor[t] = 1 end
            s.obj[kind][i - 1] = o
            o.data = d
        end
    end
    s.rule = {}
    for t = 0, s.mission.teamCount - 1 do s.rule[t] = -1 end
    s.phase = 'running'
    for t, rule in pairs(from or {}) do
        for _, kind in ipairs(Mission.KINDS) do
            for _, o in pairs(s.obj[kind]) do
                local chain = o.data.chain[t + 1]
                while true do
                    local pri = Mission.current(chain, o.cursor[t])
                    if not pri or pri >= rule then break end
                    o.cursor[t] = o.cursor[t] + 1
                end
            end
        end
    end
    s.startRule = from
    for kind in pairs(s.ents) do
        for i, d in ipairs(s.mission[kind] or {}) do
            if leftOut(s, d) then                -- (never made, and nobody's objective)
                s.spawned[kind][i - 1] = true
                for t = 0, s.mission.teamCount - 1 do s.obj[kind][i - 1].cursor[t] = #(d.chain[t + 1] or {}) + 1 end
            end
        end
    end
    Rules.recalculate(s)
    for kind in pairs(s.ents) do
        for i, d in ipairs(s.mission[kind] or {}) do
            if Rules.shouldSpawn(s, d) then s:spawn(kind, i - 1) end
        end
    end
    s:broadcast()
end

--- The mission a passed one goes on with, or nil: the first it names, or the one a hostage's death has chosen (their
--- iNextMission, tl23NextContentID).
function Rules.nextRoot(s)
    local parts = s.mission.next
    local root = parts and parts[(s.nextPick or 0) + 1]
    return root and Mission.load(root) and root or nil
end

--- The team's current rule (priority), -1 before the first, MAX_RULES when it has none left.
function Rules.teamRule(s, team)
    return s.rule[team] or -1
end

--- Every objective of a team at its current rule: { {kind, i, logic, priority} }.
function Rules.objectivesFor(s, team)
    local out, r = {}, s.rule[team]
    if not r or r < 0 or r >= Mission.MAX_RULES then return out end
    for _, kind in ipairs(Mission.KINDS) do
        for i, o in pairs(s.obj[kind]) do
            local pri, logic = Mission.current(o.data.chain[team + 1], o.cursor[team])
            if pri == r then
                local ob = { kind = kind, i = i, logic = logic, priority = pri, done = o.done[team] == r,
                             progress = o.progress and o.progress[team] }
                local places = kind == 'locations' and Rules.apartmentPlaces(s, o.data)
                if places then
                    ob.places = {}
                    for n, at in ipairs(places) do ob.places[n] = { at.x, at.y, at.z } end
                end
                out[#out + 1] = ob
            end
        end
    end
    return out
end

--- A location with their ciLoc_BS_ReturnToHeistApartment bit is the heist apartment: theirs is the planning room
--- inside it, here the front door of an apartment the leader owns (a run is its own instance: the apartment's
--- inside is another). Nil for any other location, or when the leader owns none (the placed spot is used).
local RETURN_TO_APARTMENT_BIT = 4

--- The leader's front doors ('house') or garages ('garage'), kept for the run once found: they can't be looked up any
--- more when the leader has gone.
local function leaderPlaces(s, what)
    s.places, s.buildings = s.places or {}, s.buildings or {}
    if not s.places[what] and s.leader and GetPlayerName(s.leader) and GetResourceState('pd_property') == 'started' then
        local found = what == 'house' and exports.pd_property:houseEntrances(s.leader) or what == 'garage' and exports.pd_property:garageEntrances(s.leader)
        local places = {}
        for _, g in ipairs(found or {}) do
            places[#places + 1] = vec3(g.pos.x, g.pos.y, g.pos.z)
            if what == 'garage' then s.buildings[#places] = g.building or false end
        end
        if #places > 0 then s.places[what] = places end
    end
    return s.places[what] or {}
end

--- The leader's front door, for the map (a blip of theirs at the heist apartment).
function Rules.home(s)
    local p = leaderPlaces(s, 'house')[1]
    return p and { p.x, p.y, p.z } or nil
end

function Rules.notePlaces(s)
    leaderPlaces(s, 'house')
    leaderPlaces(s, 'garage')
end

function Rules.apartmentPlaces(s, d)
    if ((d.bits or 0) >> RETURN_TO_APARTMENT_BIT) & 1 == 0 then return nil end
    local places = leaderPlaces(s, 'house')
    return #places > 0 and places or nil
end

-- ---- the current rule ----------------------------------------------------------------------------------------

--- Dead or deleted. The server reads a new ped's or vehicle's health as 0 until its owner first syncs it, so
--- health only counts once it has been seen above 0; objects (no health of their own) only by being deleted.
local function entityGone(s, kind, i)
    if kind ~= 'peds' and kind ~= 'vehicles' and kind ~= 'objects' then return false end
    local e = s.ents[kind][i]
    if not e then return false end                -- not made yet (or its model failed: logged)
    if not DoesEntityExist(e) then return true end
    if kind == 'objects' then return s.broken ~= nil and s.broken[i] == true end
    -- (or gone under water, as their IS_VEHICLE_DRIVEABLE has it: client/peds.lua drowned)
    if kind == 'vehicles' and (Entity(e).state.pdDrowned or Entity(e).state.pdWrecked) then return true end
    -- (or dead by its owner's word: found 2026-12-23, the server read a cop's health as 0 all the while he was alive, so
    -- his death never counted and Signal's "Take out the cops" stood for good; client/peds.lua)
    if kind == 'peds' and Entity(e).state.pdDead then return true end
    s.alive = s.alive or { peds = {}, vehicles = {} }
    -- A vehicle is lost when it can't be driven (their IS_ENTITY_DEAD / IS_VEHICLE_DRIVEABLE): its engine's health
    -- at 0 or below (an exploded one reads -4000). Not its entity health: found 2026-11-21, the armoured Kuruma's
    -- went to 0 from scrapes with its engine at 99%, and the run failed with the car still driving.
    local hp = kind == 'vehicles' and GetVehicleEngineHealth(e) or GetEntityHealth(e)
    if hp > 0 then
        s.alive[kind][i] = true
        return false
    end
    return s.alive[kind][i] == true
end

--- A rule's checkpoint, taken as the team gets to it, or (their UPDATE_CHECKPOINT_ON_MIDPOINT: the Humane Labs raid's
--- first rules) only at its midpoint or once it is behind them.
local CHECKPOINT_ON_MIDPOINT = 28
local function reachCheckpoint(s, t, r, past)
    if r < 0 or r >= Mission.MAX_RULES or not s:teamPlayed(t) then return end
    local tm = s.mission.teams[t + 1]
    local cp = tm.checkpoint and tm.checkpoint[r + 1] or 0
    if cp <= (s.checkpoint or 0) then return end
    local late = (tm.ruleBits3[r + 1] or 0) >> CHECKPOINT_ON_MIDPOINT & 1 == 1
    if late and not past and not (s.midpoint[t] and s.midpoint[t][r]) then return end
    s.checkpoint = cp
    Cash.checkpoint(s)
    s:log('checkpoint %d reached', cp)
end

function Rules.recalculate(s)
    local changed = false
    for t = 0, s.mission.teamCount - 1 do
        local best = Mission.MAX_RULES
        for _, kind in ipairs(Mission.KINDS) do
            for _, o in pairs(s.obj[kind]) do
                local pri, logic = Mission.current(o.data.chain[t + 1], o.cursor[t])
                if pri and pri < best and logic and logic ~= 0 then best = pri end
            end
        end
        if best ~= s.rule[t] then
            local old = s.rule[t]
            s.rule[t] = best
            s.ruleAt = s.ruleAt or {}
            s.ruleAt[t] = GetGameTimer()
            if old and old >= 0 and old < best then reachCheckpoint(s, t, old, true) end
            reachCheckpoint(s, t, best, false)
            changed = true
            if s:teamPlayed(t) then
                s:log('team %d: rule %d -> %d (%s)', t, old, best,
                      best < Mission.MAX_RULES and tostring(s.mission.teams[t + 1].text[best + 1]) or 'none left')
            end
        end
    end
    if changed then
        Rules.spawnsAndCleanups(s)
        s:broadcast()
    end
    return changed
end

--- Every objective of the team at or below rule r moves past it (their INVALIDATE_UP_TO_AND_INCLUDING_OBJECTIVE).
local function passRule(s, team, r)
    for _, kind in ipairs(Mission.KINDS) do
        for _, o in pairs(s.obj[kind]) do
            local chain = o.data.chain[team + 1]
            while true do
                local pri = Mission.current(chain, o.cursor[team])
                if not pri or pri > r then break end
                o.cursor[team] = o.cursor[team] + 1
            end
        end
    end
    -- A ped delivered for the last time stops following, once no team's rule delivers it any more (found
    -- 2026-11-26: the Prison Break finale's teams 0 and 2 both deliver Rashkovsky to the jump zone; team 2's rule
    -- passed first and let him go, team 0's then needed one of its own within 4 m of him to collect him again, there
    -- was none in the Velum's cabin, and the rule never passed).
    for i, collector in pairs(s.collected) do
        local o = s.obj.peds[i]
        local wanted = false
        for tt = 0, s.mission.teamCount - 1 do
            local pri, logic = Mission.current(o and o.data.chain[tt + 1], o and o.cursor[tt])
            if pri and logic == L.GET_AND_DELIVER and (tt ~= team or pri > r) then wanted = true end
        end
        if Rules.followsOn(o and o.data, team, r + 1) then wanted = true end
        if not wanted then
            local who = s:actorInfo(collector)
            if who and who.team == team then s:setCollected(i, nil) end
        end
    end
    Rules.recalculate(s)
end

-- ---- spawns and cleanups ---------------------------------------------------------------------------------------

--- Their HAS_TEAM_REACHED_ENTITY_SPAWN_CONDITIONS (FM_Mission_Controller_Utility.sch): has a team reached a rule, by
--- a spawn mode? For spawns (iAssociatedSpawn) and for a ped's tasks starting (server/brain.lua, iAssociatedActionStart).
function Rules.reached(s, mode, team, rule)
    mode = mode or Mission.SPAWN.OFF
    rule = rule or 0
    if mode == Mission.SPAWN.OFF then return true end
    if (team or -1) < 0 then return mode ~= Mission.SPAWN.OnImminentAggroFail end
    local now = s.rule[team] or -1
    if mode == Mission.SPAWN.ON then return rule <= now end
    if mode == Mission.SPAWN.ON_OBJECTIVE_ONLY then return rule == now end
    if mode == Mission.SPAWN.ON_COLLECTION then
        -- after the rule, or on it once its objective is held (its midpoint)
        return rule < now or (rule == now and s.midpoint[team] ~= nil and s.midpoint[team][rule] == true)
    end
    if mode == Mission.SPAWN.OnImminentAggroFail then return s.aggro == true end     -- (theirs on a heist: the alarm)
    return false                     -- scores, kills: not yet (logged by the coverage list)
end

local CREW_WAIT_MS = 15000

function Rules.shouldSpawn(s, d)
    local o = d.orSpawn
    return Rules.reached(s, d.mode, d.team, d.rule) or o ~= nil and Rules.reached(s, o.mode, o.team, o.rule)
end

local function playersBeyond(s, pos, range)
    for src in pairs(s.members) do
        if #(GetEntityCoords(GetPlayerPed(src)) - pos) <= range then return false end
    end
    return true
end

--- Has the rule come at which this one is cleaned up (or that rule's midpoint)?
function Rules.cleanupDue(s, d)
    local t, r = d.cleanupTeam or -1, d.cleanupRule or -1
    if t < 0 or r < 0 then return false end
    local now = s.rule[t] or -1
    if d.cleanup and d.cleanup.mid and now == r then return s.midpoint[t] ~= nil and s.midpoint[t][r] == true end
    return now >= r
end

--- Ours: does a team's chain still use this entity, at its current rule or a later one? (Found 2026-11-24: the
--- Station's police cruiser says cleanup on team 0's rule 0, in their own file too, and rules 3 and 4 of that team
--- are getting in it and destroying it: let go at once, it stood there as a plain car and the rule waited.)
--- (Not a protect objective: their protect rule ends when what it protects is cleaned up. Found 2026-11-26, a bots'
--- run of the Station: the Casco is cleaned up when team 1 reaches rule 7, team 0's rule 8 is to protect it with
--- nothing else to end it, and kept for that rule it held both teams there for good.)
local function stillUsed(s, d)
    for t, chain in pairs(d.chain or {}) do
        local now = s.rule and s.rule[t - 1] or 0
        for _, entry in ipairs(chain) do
            if entry[1] >= now and (entry[2] or 0) ~= 0 and entry[2] ~= L.PROTECT then return true end
        end
    end
    return false
end

--- One of a vehicle's crew is made once its vehicle is there (found 2026-12-23: the Signal's police who rope down are placed
--- where they come out, 25 m up, and fell to their deaths before their helicopter had been made for them to sit in).
local function awaitsVehicle(s, d)
    local v = d.vehicle or -1
    local vd = v >= 0 and s.mission.vehicles[v + 1]
    if not vd or s.ents.vehicles[v] or not Rules.shouldSpawn(s, vd) then return false end
    s.crewWait = s.crewWait or {}
    s.crewWait[v] = s.crewWait[v] or GetGameTimer()
    return GetGameTimer() - s.crewWait[v] < CREW_WAIT_MS       -- (one that can't be made: they come without it)
end

function Rules.spawnsAndCleanups(s)
    for kind in pairs(s.ents) do
        for i, d in ipairs(s.mission[kind] or {}) do
            local idx = i - 1
            if not s.spawned[kind][idx] and Rules.shouldSpawn(s, d) and not (kind == 'peds' and awaitsVehicle(s, d))
                and not (d.beside and Waves.finds(s, kind, idx)) then
                CreateThread(function() s:spawn(kind, idx) end)
            end
            if not s.released[kind][idx] and s.spawned[kind][idx] and Rules.cleanupDue(s, d) and not stillUsed(s, d) then
                local e = s:entity(kind, idx)
                if not e or (d.cleanupRange or -1) <= 0 or playersBeyond(s, GetEntityCoords(e), d.cleanupRange + 0.0) then
                    s:release(kind, idx)
                    -- Cleaned up, it is no team's objective any more: what is left of its chain (by `stillUsed`
                    -- only protect rules) is passed over, and a rule with nothing else on it ends (the Station's
                    -- "protect the Casco", team 0's rule 8, found 2026-11-26 holding both teams for good).
                    local o = s.obj[kind] and s.obj[kind][idx]
                    if o then
                        local moved = false
                        for t = 0, s.mission.teamCount - 1 do
                            local chain = o.data.chain[t + 1]
                            if chain and (o.cursor[t] or 1) <= #chain then
                                o.cursor[t] = #chain + 1
                                moved = true
                            end
                        end
                        if moved then Rules.recalculate(s) end
                    end
                end
            end
        end
    end
end

-- ---- a rule's score -----------------------------------------------------------------------------------------

--- How many play on these teams (a bitset), the dead waiting to come back too (their iNumberOfPlayingPlayers).
local function playing(s, teams)
    local n = 0
    for _, info in pairs(s.members) do
        if not info.watch and teams >> info.team & 1 == 1 then n = n + 1 end
    end
    for _, b in pairs(s.bots or {}) do
        if teams >> b.team & 1 == 1 then n = n + 1 end
    end
    return n
end

--- A score as a number (tools/heist/build.py `score`: -1 as many as play on the team, -2 half of them).
local function scoreOf(s, team, value)
    if value == -1 then return playing(s, 1 << team) end
    if value == -2 then return math.max(playing(s, 1 << team) // 2, 1) end
    return value
end

--- What a team has scored: `n` on its rule, `before` on the rules before it, and `old`, what it had at its last
--- midpoint (their iTeamScore, iScoreOnThisRule and iOldDialoguePoints: a voice line waits for the score since then).
local function countScore(s, team, r, n)
    s.score = s.score or {}
    local x = s.score[team] or { rule = r, n = 0, before = 0, old = 0 }
    if x.rule ~= r then x.rule, x.before, x.n, x.mid = r, x.before + x.n, 0, nil end
    x.n = n
    if not x.mid and s.midpoint and s.midpoint[team] and s.midpoint[team][r] then
        x.mid, x.old = true, x.before + n
    end
    s.score[team] = x
end

--- Has the team the score that ends this rule (their iScoreOnThisRule against iTargetScore)? One of Signal's six
--- meeting places is enough, ten of the Plane's nineteen guards. No target, or as many as the rule has (-3): it ends
--- when all of it is done, as it does with a target it can't reach.
local function scored(s, team, r, done)
    local tm = s.mission.teams[team + 1]
    local n = done * scoreOf(s, team, tm.points and tm.points[r + 1] or 1)
    countScore(s, team, r, n)
    local target = scoreOf(s, team, tm.target and tm.target[r + 1] or 0)
    return target > 0 and n >= target
end

--- The counts a team's HUD shows (their DISPLAY of iScoreOnThisRule: build.py `counter`): { title, n, of }, every
--- team's together. Nil: none.
function Rules.counters(s, team)
    local out
    for t = 0, s.mission.teamCount - 1 do
        local c, r = s.mission.teams[t + 1].counter, s.rule[t]
        if c and r and c.rules[r + 1] then
            local sees = t == team
            for _, o in ipairs(c.seenBy[r + 1]) do sees = sees or o == team end
            if sees then
                local n = 0
                for _, x in pairs(s.score or {}) do if x.rule == r then n = n + x.n end end
                local of = scoreOf(s, t, s.mission.teams[t + 1].target[r + 1])
                out = out or {}
                out[1] = { title = c.title, n = math.min(n, of), of = of }           -- (one place on the screen for them all)
                if t == team then break end
            end
        end
    end
    return out
end

-- (only a game knows how many a vehicle seats: the state bag its first owner sets, client/peds.lua)
local function seatCount(e) return tonumber(Entity(e).state.pdSeats) or 4 end

--- Their IS_VEHICLE_WAITING_FOR_PLAYERS: getting in vehicle d counts for team t once everyone it waits for is in one of
--- the vehicles their rule wants, or those have no seat left; a full vehicle counts by itself unless it says not
--- (waitFull). A team whose rule has no vehicle to get in isn't waited for, unless the vehicle (or the rule) says so.
--- Also the teams it waited for, once they are all in.
local function waitsForCrew(s, t, r, veh, d)
    local teams, any, full = d.wait, d.waitAny, d.waitFull
    if teams == 'rule' then
        local w = s.mission.teams[t + 1].vehWait
        w = w and w[r + 1] or { 0, false, false }
        teams, any, full = w[1], w[2], w[3]
    elseif teams then
        teams = teams[t + 1]
    end
    if not teams or teams == 0 then return false end
    if not full then
        local inIt = 0
        for _, a in ipairs(s:actors()) do
            if GetVehiclePedIsIn(a.ped, false) == veh then inIt = inIt + 1 end
        end
        if inIt >= seatCount(veh) then return false end
    end
    local aboard, total, seats = 0, 0, 0
    for tt = 0, s.mission.teamCount - 1 do
        if teams >> tt & 1 == 1 then
            local wanted, n = {}, 0
            for _, ob in ipairs(Rules.objectivesFor(s, tt)) do
                if ob.kind == 'vehicles' and (ob.logic == L.GO_TO or ob.logic == L.GET_AND_DELIVER) then
                    local e = s:entity('vehicles', ob.i)
                    if e then
                        wanted[e] = true
                        n = n + 1
                        seats = seats + seatCount(e)
                    end
                end
            end
            if any or n > 0 then
                total = total + playing(s, 1 << tt)
                for _, m in ipairs(s:actors(tt)) do
                    if wanted[GetVehiclePedIsIn(m.ped, false)] then aboard = aboard + 1 end
                end
            end
        end
    end
    return aboard < total and aboard < seats, teams
end

--- Who has each thing the team's rule wants held, and whether it waits for the rest of the crew to get in: the HUD's
--- texts and delivery blip go by it (a client doesn't have what is far away, so it can't tell by itself).
--- { [kind .. i] = { who = { actor ids }, waits = true } }, only what somebody has.
function Rules.heldFor(s, team)
    local out, r = {}, s.rule[team]
    if not r or r < 0 or r >= Mission.MAX_RULES then return out end
    for _, ob in ipairs(Rules.objectivesFor(s, team)) do
        if ob.logic == L.GET_AND_DELIVER or ob.logic == L.GO_TO then
            local who, waits = {}, nil
            if ob.kind == 'vehicles' then
                local e = s:entity('vehicles', ob.i)
                if e then
                    for _, a in ipairs(s:actors()) do
                        if GetVehiclePedIsIn(a.ped, false) == e then who[#who + 1] = a.src end
                    end
                    table.sort(who)
                    waits = #who > 0 and waitsForCrew(s, team, r, e, s.mission.vehicles[ob.i + 1]) or nil
                end
            elseif ob.kind == 'peds' or ob.kind == 'objects' then
                local id = (ob.kind == 'peds' and s.collected or s.carried)[ob.i]
                if id and s:actorInfo(id) then who[1] = id end
            end
            if #who > 0 then out[ob.kind .. ob.i] = { who = who, waits = waits } end
        end
    end
    return out
end

--- Tell the members when who holds what has changed (getting in and out of a vehicle has no event of its own).
local function watchHeld(s)
    local parts = {}
    for t = 0, s.mission.teamCount - 1 do
        for key, h in pairs(Rules.heldFor(s, t)) do
            parts[#parts + 1] = ('%d:%s=%s%s'):format(t, key, table.concat(h.who, ','), h.waits and '+' or '')
        end
    end
    table.sort(parts)
    local now = table.concat(parts, ' ')
    if now ~= s.heldSeen then
        s.heldSeen = now
        s:broadcast()
    end
end

local WHERE_MS = 1000               -- how often a member is told where the far things of the rule are
local WHERE_RANGE = 250.0           -- nearer than this their own game has them

--- Where the things a member's map shows are, for those too far off for their game to have (Online's games all have
--- every mission entity; ours only what is near, and a car that had been driven off was blipped where it had stood).
--- What a ped of the mission carries (an object's `heldBy`: the Wet Work deposition): out of sight on it, and lying
--- where it fell once it is dead. Nobody can take it before that.
local function heldByPeds(s)
    for i, d in ipairs(s.mission.objects) do
        i = i - 1
        local o = d.heldBy and s:entity('objects', i)
        if o then
            s.guarded = s.guarded or {}
            local ped = s:entity('peds', d.heldBy)
            local held = s.guarded[i]
            if ped and held ~= false and not entityGone(s, 'peds', d.heldBy) then
                if not held then Entity(o).state:set('pdMissionCarried', 'ped', true) end
                s.guarded[i] = GetEntityCoords(ped)
            elseif held then
                SetEntityCoords(o, held.x, held.y, held.z, false, false, false, false)
                Entity(o).state:set('pdMissionCarried', false, true)
                s.guarded[i] = false
                s:log('object %d dropped by ped %d', i, d.heldBy)
            end
        end
    end
end

--- A carried object is where its carrier is.
local function sendWhere(s)
    if GetGameTimer() - (s.whereAt or 0) < WHERE_MS then return end
    s.whereAt = GetGameTimer()
    local at = {}
    for kind, list in pairs(s.ents) do
        for i, e in pairs(list) do
            local d = s.mission[kind][i + 1]
            local shown = d.blip ~= nil and (d.blip.rules or d.blip.follow) ~= nil
            for t = 0, s.mission.teamCount - 1 do
                local r = s.rule[t] or -1
                local o = s.obj[kind][i]
                if o and r >= 0 and r < Mission.MAX_RULES then
                    if Mission.current(o.data.chain[t + 1], o.cursor[t]) == r then shown = true end
                    if kind == 'vehicles' and s.mission.teams[t + 1].dropOffVehicle[r + 1] == i then shown = true end
                end
            end
            if shown and not s.released[kind][i] and DoesEntityExist(e) and not entityGone(s, kind, i) then
                local carrier = kind == 'objects' and s:actorPed(s.carried[i]) or 0
                at[kind .. i] = kind == 'objects' and s.guarded and s.guarded[i] or GetEntityCoords(carrier ~= 0 and carrier or e)
            end
        end
    end
    for src, info in pairs(s.members) do
        local ped = GetPlayerPed(src)
        if ped ~= 0 and not info.watch then
            local here, far = GetEntityCoords(ped), {}
            for key, p in pairs(at) do
                if #(p - here) > WHERE_RANGE then far[key] = { p.x, p.y, p.z } end
            end
            -- the rest of the crew's players, wherever they are (client/crew.lua)
            for other, oi in pairs(s.members) do
                local op = other ~= src and not oi.watch and GetPlayerPed(other) or 0
                local p = op ~= 0 and GetEntityCoords(op)
                if p and #(p - here) > WHERE_RANGE then far['crew' .. other] = { p.x, p.y, p.z } end
            end
            if next(far) or info.whereSent then TriggerClientEvent('pd_mission:client:where', src, s.id, far) end
            info.whereSent = next(far) ~= nil
        end
    end
end

-- ---- what completes an objective ----------------------------------------------------------------------------

--- Who of the team is on their feet: its players and its bots (server/bots.lua), { {src, ped, bot} }.
local function memberPeds(s, team)
    return s:actors(team)
end

local function flat(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

local inCylinder = Mission.inCylinder

Rules.inAngledArea = Mission.inAngledArea

--- The drop-off of rule r for a team: { type, pos, pos2, radius, vehicle (0-based), garages }.
function Rules.drop(s, team, r)
    local tm = s.mission.teams[team + 1]
    if not tm or r < 0 or r >= tm.rules then return nil end
    local d = { type = tm.dropOffType[r + 1] or Mission.DROP.CYLINDER, radius = (tm.dropOffRadius[r + 1] or 3.0) + 0.0,
                vehicle = tm.dropOffVehicle[r + 1] or -1 }
    if not Mission.isZero(tm.dropOff[r + 1]) then d.pos = Mission.vec(tm.dropOff[r + 1]) end
    if tm.dropOff2 and not Mission.isZero(tm.dropOff2[r + 1]) then d.pos2 = Mission.vec(tm.dropOff2[r + 1]) end
    if d.type == Mission.DROP.LEADER_GARAGE or d.type == Mission.DROP.PROPERTY then
        -- The leader's garage, or (PROPERTY) the front door of the leader's apartment: theirs is the one the
        -- heist was planned in, here any the leader owns.
        d.garages = leaderPlaces(s, d.type == Mission.DROP.PROPERTY and 'house' or 'garage')
        d.radius = math.max(d.radius, GARAGE_RADIUS)
    end
    return d
end

--- What a member's client draws for the current drop-off (positions as plain tables).
function Rules.dropFor(s, team)
    local r = s.rule[team]
    local d = r and Rules.drop(s, team, r)
    if not d then return nil end
    local out = { type = d.type, radius = d.radius, vehicle = d.vehicle }
    if d.pos then out.pos = { d.pos.x, d.pos.y, d.pos.z } end
    if d.pos2 then out.pos2 = { d.pos2.x, d.pos2.y, d.pos2.z } end
    if d.garages then
        out.garages = {}
        for n, g in ipairs(d.garages) do out.garages[n] = { g.x, g.y, g.z, d.type ~= Mission.DROP.PROPERTY and s.buildings and s.buildings[n] or nil } end
    end
    return out
end

local CARGOBOBS = { [joaat('cargobob')] = true, [joaat('cargobob2')] = true, [joaat('cargobob3')] = true, [joaat('cargobob4')] = true }

local function atDrop(s, team, r, entity)
    local d = Rules.drop(s, team, r)
    if not d then return false end
    if d.type == Mission.DROP.VEHICLE and GetEntityType(entity) == 2 then
        -- A vehicle delivered to a vehicle (the Fleeca finale's Kuruma to the Cargobob): under or beside it.
        local to = d.vehicle >= 0 and s:entity('vehicles', d.vehicle)
        local there = to ~= nil and to ~= false and flat(GetEntityCoords(entity), GetEntityCoords(to)) <= math.max(d.radius, VEHICLE_DROP_RANGE)
        -- Delivered to a Cargobob it is lifted: the clients hang it under the helicopter (the state's `lifted`).
        if there and CARGOBOBS[GetEntityModel(to)] then
            local info = Entity(entity).state.pdMission
            s.lifted = s.lifted or {}
            if info and info.kind == 'vehicles' and s.lifted[info.i] ~= d.vehicle then
                s.lifted[info.i] = d.vehicle
                s:log('vehicle %d is lifted by the Cargobob (vehicle %d)', info.i, d.vehicle)
                s:broadcast()
            end
        end
        return there
    end
    if d.type == Mission.DROP.VEHICLE then
        local veh = GetVehiclePedIsIn(entity, false)
        if d.vehicle >= 0 then return veh ~= 0 and veh == s:entity('vehicles', d.vehicle) end
        return veh ~= 0
    end
    local p = GetEntityCoords(entity)
    return Mission.inDrop(d, p)
end

--- Their ARE_ALL_PLAYERS_IN_SEPARATE_VEHICLES_AND_LOCATE (Weed's two Bensons): on a rule of ALL_IN_SEPARATE_VEHICLES
--- nothing is delivered until everybody the rule waits for is at the drop-off at the same time, in one of its vehicles
--- each; once they have been, it stays so for the rule.
local SEPARATE_VEHICLES = 3
local function allApart(s, t, r)
    local tm = s.mission.teams[t + 1]
    if (tm.ruleBits3[r + 1] or 0) >> SEPARATE_VEHICLES & 1 == 0 then return true end
    s.apart = s.apart or {}
    s.apart[t] = s.apart[t] or {}
    if s.apart[t][r] then return true end
    local w = tm.vehWait[r + 1]
    local teams = w and w[1] or 0
    if teams == 0 then teams = 1 << t end
    local wanted, left = {}, 0
    for _, ob in ipairs(Rules.objectivesFor(s, t)) do
        local e = ob.kind == 'vehicles' and not ob.done and s:entity('vehicles', ob.i)
        if e then wanted[e], left = true, left + 1 end
    end
    local there, taken = 0, {}
    for tt = 0, s.mission.teamCount - 1 do
        for _, a in ipairs(teams >> tt & 1 == 1 and s:actors(tt) or {}) do
            local veh = GetVehiclePedIsIn(a.ped, false)
            if wanted[veh] and not taken[veh] and atDrop(s, t, r, veh) then
                taken[veh], there = true, there + 1
            end
        end
    end
    if there < math.min(playing(s, teams), left) then return false end
    s.apart[t][r] = true
    s:log('team %d rule %d: everybody is at the drop-off', t, r)
    return true
end

local unsupported = {}

-- ---- mid-mission mocaps -----------------------------------------------------------------------------------------
-- Their PROCESS_MOCAP_CUTSCENE for a cutscene rule that names a mocap (iPlayerRuleLimit past scriptedMax): the
-- team's players watch it (client/mocap.lua), all starting together, and the rule ends once each has seen it.
-- Each is in it as MP_1, MP_2... by their order (the nearest to the scene first: their TeamN_Closest bits, which
-- every one of these sets), then the team's bots. Their end warp (a seat in a mission vehicle, or a place) is done
-- by each player's game for itself and, for a bot, by the game that owns it. A team with no player on it (a bots'
-- run) has the end warp and a short fade's time. An end cutscene (_EXT) stays the run's end (client/mocap.lua).

local MOCAP_MAX_MS = 120000         -- the longest a mocap holds its rule (a member's game stuck in it)
local MOCAP_LOAD_MS = 10000         -- how long the others wait for a member still loading it
local MOCAP_EMPTY_MS = 3000         -- a team with no player on it: the stand-in fade's time
local KIND_OF = { [0] = 'peds', [1] = 'vehicles', [2] = 'objects' }

--- The mocap a cutscene rule plays, or nil (a scripted cutscene, an end cutscene, none).
function Rules.ruleMocap(s, limit)
    local max = s.mission.scriptedMax
    if not max or not limit or limit < max then return nil end
    for _, m in ipairs(s.mission.mocaps or {}) do
        if m.index == limit - max then
            return not m.name:upper():find('_EXT$') and m or nil
        end
    end
end

-- Who takes part in a mocap (their SELECT_CUTSCENE_PLAYERS_FOR_TEAM and PROCESS_MOCAP_CUTSCENE): the rule's team and
-- those the scene pulls in with it. The bits are their ci_CSBS_*.
local SKIP_IF_TOO_FAR, PULL_TEAM, CLOSEST, CLOSEST_SECOND = 0, 6, 14, 20
local MOCAP_RANGE = 101.0            -- further off than this: not seen in it, and brought there first
local RANGE_OF = { MPH_PRI_FIN_MCS1 = 250.0 }
local DRIVER_OF = { MPH_PAC_HAC_MCS1 = 'Server_Van2' }      -- (cast by the seats of this one)
local MAX_CAST = 4

local function mocapTeams(mocap, t)
    local teams = { [t] = true }
    for o = 0, 3 do if mocap.bits >> (PULL_TEAM + o) & 1 == 1 then teams[o] = true end end
    return teams
end

--- Who is seen in it, in their order; everybody who watches it, those first (their places at its end go by this); and
--- who of them is too far off. Players come before bots.
local function mocapOrder(s, mocap, members)
    local start = mocap.starts and mocap.starts[1]
    local at = start and (start[1] ~= 0.0 or start[2] ~= 0.0) and vec3(start[1], start[2], start[3])
    local range = RANGE_OF[mocap.name:upper()] or mocap.range or MOCAP_RANGE
    local all, far = {}, {}
    for _, m in ipairs(members) do
        local d = at and #(GetEntityCoords(m.ped) - at) or 0.0
        if d <= range or mocap.bits >> SKIP_IF_TOO_FAR & 1 == 0 then
            all[#all + 1] = { src = m.src, ped = m.ped, bot = m.bot and 1 or 0, team = s:actorInfo(m.src).team, d = d }
            if d > range then far[m.src] = true end
        end
    end
    table.sort(all, function(a, b)
        if a.bot ~= b.bot then return a.bot < b.bot end
        if a.d ~= b.d then return a.d < b.d end
        return a.src < b.src
    end)
    local order, taken = {}, {}
    local function first(fits)
        for _, m in ipairs(all) do if not taken[m.src] and fits(m) then return m end end
    end
    local handle, ride = DRIVER_OF[mocap.name:upper()], nil
    for _, ent in ipairs(handle and mocap.entities or {}) do
        if ent.handle:upper() == handle:upper() and KIND_OF[ent.type] then ride = s:entity(KIND_OF[ent.type], ent.index) end
    end
    for n = 0, MAX_CAST - 1 do
        local seated = ride and GetPedInVehicleSeat(ride, n - 1) or 0
        local bits = n == 0 and CLOSEST or n == 1 and CLOSEST_SECOND
        local m = seated ~= 0 and first(function(x) return x.ped == seated end)
            or bits and first(function(x) return x.d <= range and mocap.bits >> (bits + x.team) & 1 == 1 end)
            or first(function(x) return x.d <= range end)
            or n == 0 and first(function() return true end)
        if not m then break end
        taken[m.src], order[#order + 1] = true, m.src
    end
    local places, players = { table.unpack(order) }, {}
    for _, m in ipairs(all) do
        if not taken[m.src] then places[#places + 1] = m.src end
        if m.bot == 0 then players[#players + 1] = m.src end
    end
    return order, players, places, far
end

-- Their special case for MPH_PRI_FIN_MCS2, the jump from the Velum (FM_Mission_Controller_Cutscene*.sch:
-- GET_CUTSCENE_PLAYER_INCLUSION_RANGE, FORCE_CLOSEST_PLAYER_FOR_CUTSCENE_TEAM, CLEANUP_PRI_FIN_MCS2_PLANE and the
-- exit states): every player of the teams but the Buzzard's (team 3) is in it wherever they are, the plane is taken
-- away (no longer critical to anyone), and they come out in the air with parachutes (client/mocap.lua). Ours: the
-- plane is held still while it plays (nobody is flying it), the bots on those teams jump too, and the plane goes
-- once nobody is left in it but the released (Rashkovsky, whom their CLEAR_AREA takes with it).
local JUMP = 'MPH_PRI_FIN_MCS2'
local JUMP_SKIP_TEAM = 3
local JUMP_WAIT_MS = 10000          -- how long the plane waits for a bot still aboard before it goes anyway

local function jumpPlane(s, mocap)
    for _, ent in ipairs(mocap.entities or {}) do
        if KIND_OF[ent.type] == 'vehicles' then return ent.index, s:entity('vehicles', ent.index) end
    end
end

--- The jumpers: the teams but the Buzzard's, and anyone of that team who is aboard the plane all the same.
local function jumpMembers(s, mocap)
    local _, plane = jumpPlane(s, mocap)
    local out = {}
    for tt = 0, s.mission.teamCount - 1 do
        for _, m in ipairs(memberPeds(s, tt)) do
            if tt ~= JUMP_SKIP_TEAM or (plane and GetVehiclePedIsIn(m.ped, false) == plane) then out[#out + 1] = m end
        end
    end
    return out
end

--- Is a ped aboard the plane still wanted by some team's current rule (one not yet looked at this tick)?
local function wantedAboard(s, plane)
    local wanted = {}
    for tt = 0, s.mission.teamCount - 1 do
        for _, ob in ipairs(Rules.objectivesFor(s, tt)) do
            if ob.kind == 'peds' and not ob.done then wanted[ob.i] = true end
        end
    end
    for seat = -1, 8 do
        local p = GetPedInVehicleSeat(plane, seat)
        local info = p ~= 0 and Entity(p).state.pdMission
        if info and info.kind == 'peds' and wanted[info.i] then return true end
    end
    return false
end

--- The plane's going, once its jumpers are out: the released peds still in it go with it.
local function jumpCleanup(s, mocap, since)
    local i, plane = jumpPlane(s, mocap)
    if not plane then return end
    local actors = {}
    for _, m in ipairs(s:actors()) do actors[m.ped] = true end
    -- (and while a team's rule still wants a ped aboard, as the jump's start does: mocapRule)
    local waiting = wantedAboard(s, plane)
    for seat = -1, 8 do
        local p = GetPedInVehicleSeat(plane, seat)
        if p ~= 0 and (IsPedAPlayer(p) or actors[p]) then waiting = true end
    end
    if waiting and GetGameTimer() - since < JUMP_WAIT_MS then
        SetTimeout(500, function() if s.phase == 'running' then jumpCleanup(s, mocap, since) end end)
        return
    end
    for seat = -1, 8 do
        local p = GetPedInVehicleSeat(plane, seat)
        if p ~= 0 and not IsPedAPlayer(p) and not actors[p] then
            -- One a team was still to deliver (the wait is over): he got to the jump, which is where he was going, so
            -- that rule passes. Deleted while a rule needed him, he failed the run.
            local info = Entity(p).state.pdMission
            if info and info.kind == 'peds' then
                s:release('peds', info.i)
                for tt = 0, s.mission.teamCount - 1 do
                    for _, ob in ipairs(Rules.objectivesFor(s, tt)) do
                        if ob.kind == 'peds' and ob.i == info.i and not ob.done then Rules.skip(s, tt) break end
                    end
                end
            end
            DeleteEntity(p)
        end
    end
    s:release('vehicles', i)
    DeleteEntity(plane)
    s:log('the jump: the plane (vehicle %d) taken away%s', i, waiting and ', a jumper still aboard' or '')
end

--- A cutscene doesn't start while one of those to be in it is dead and coming back (up to CAST_WAIT_MS): they saw
--- nothing of it, and got none of its move at the end.
local CAST_WAIT_MS = 12000
local function castWaits(s, key, teamIn)
    s.castWait = s.castWait or {}
    local dead = false
    for _, info in pairs(s.members) do if info.dead and not info.watch and teamIn(info.team) then dead = true end end
    for _, b in pairs(s.bots or {}) do if b.dead and teamIn(b.team) then dead = true end end
    if not dead then return false end
    s.castWait[key] = s.castWait[key] or GetGameTimer()
    return GetGameTimer() - s.castWait[key] < CAST_WAIT_MS
end

-- ---- scripted cutscenes ------------------------------------------------------------------------------------------
-- Their PROCESS_SCRIPTED_CUTSCENE, the server's part: who is in it (the rule's team, and those the mission pulls in with
-- it), each one's place among them, and who of them did the hack that comes before it. Played by client/cutscene.lua.

local INTRO_MS = { unlock = 42000, phoneUp = 8000 }
local BOT_UNLOCK_MS = 6000           -- a bot (or nobody) at the vault's phone app: this long

local function sceneTeams(cut, t)
    local teams = { [t] = true }
    for _, o in ipairs(cut and cut.pull or {}) do teams[o] = true end
    return teams
end

--- The scene of that key, if src is in it.
local function sceneFor(s, src, key)
    local sc = type(key) == 'string' and s.scenes and s.scenes[key]
    if not sc then return nil end
    for _, who in ipairs(sc.cast) do if who == src then return sc end end
end

function Rules.sceneSeen(s, src, key)
    local sc = sceneFor(s, src, key)
    if sc then sc.seen[src] = true end
end

function Rules.sceneRolling(s, src, key)
    local sc = sceneFor(s, src, key)
    if sc and not sc.rolled and s.rule[sc.team] == sc.rule then
        sc.rolled = true
        Rules.midpoint(s, sc.team, sc.rule)
    end
end

local function unlockScene(s, sc)
    if sc.unlocked then return end
    sc.unlocked = true
    for _, src in ipairs(sc.cast) do
        if s.members[src] then TriggerClientEvent('pd_mission:client:cutsceneUnlocked', src) end
    end
end

function Rules.sceneUnlocked(s, src, key)
    local sc = sceneFor(s, src, key)
    if sc and sc.hacker == src then unlockScene(s, sc) end
end

local function sceneRule(s, t, r, cut, index)
    s.scenes = s.scenes or {}
    local key = ('%d:%d:%d'):format(s.attempt or 1, t, r)
    local sc, teams = s.scenes[key], sceneTeams(cut, t)
    if not sc then
        if castWaits(s, 'cut:' .. key, function(team) return teams[team] == true end) then return false end
        local length = 3000
        if cut and #cut.shots > 0 then
            length = CUTSCENE_PAD_MS + 1000
            for _, shot in ipairs(cut.shots) do length = shot.turned and length + cut.shots[1].ms or length + shot.ms if shot.turned then break end end
            if cut.hint then length = length + cut.hint.turn + cut.hint.hold end
        end
        sc = { team = t, rule = r, at = GetGameTimer(), cast = {}, seen = {} }
        local all = {}
        for src, info in pairs(s.members) do if teams[info.team] and not info.watch then all[#all + 1] = src end end
        table.sort(all, function(a, b)
            local ta, tb = s.members[a].team, s.members[b].team
            return ta == tb and a < b or ta ~= tb and (ta == t or tb ~= t and ta < tb)
        end)
        sc.cast = all
        if cut and cut.unlock then
            for _, src in ipairs(all) do if src == s.hackedBy then sc.hacker = src end end
        end
        -- (the intros run at the players' pace: only a scene with somebody in it waits for them)
        sc.length = length + (cut and #all > 0 and ((cut.unlock and INTRO_MS.unlock or 0) + (cut.phoneUp and INTRO_MS.phoneUp or 0)) or 0)
        s.scenes[key] = sc
        for slot, src in ipairs(all) do TriggerClientEvent('pd_mission:client:cutscene', src, key, index, slot, sc.hacker == src) end
        s:log('team %d rule %d: scene %s for %s', t, r, cut and cut.name or '-', json.encode(all))
    end
    local since, waiting = GetGameTimer() - sc.at, false
    if #sc.cast == 0 and not sc.rolled then
        sc.rolled = true
        Rules.midpoint(s, t, r)
    end
    if cut and cut.unlock and not sc.unlocked and (sc.hacker and not s.members[sc.hacker] or not sc.hacker and since > BOT_UNLOCK_MS) then
        unlockScene(s, sc)
    end
    -- Over once everyone in it has seen it to the end (a far first shot takes a while to load); with nobody to say so,
    -- after its length.
    for _, src in ipairs(sc.cast) do if s.members[src] and not sc.seen[src] then waiting = true end end
    if #sc.cast > 0 and not waiting then return true end
    return since > sc.length + (waiting and CUTSCENE_LATE_MS or 0)
end

local function mocapRule(s, t, r, mocap)
    local members
    s.mocapRuns = s.mocapRuns or {}
    local key = ('%d:%d:%d:%d'):format(s.attempt or 1, t, r, mocap.index)
    local run = s.mocapRuns[key]
    local jump = mocap.name:upper() == JUMP
    local teams = mocapTeams(mocap, t)
    if jump then
        members = jumpMembers(s, mocap)
    else
        members = {}
        for tt = 0, s.mission.teamCount - 1 do
            if teams[tt] then for _, m in ipairs(memberPeds(s, tt)) do members[#members + 1] = m end end
        end
    end
    if not run then
        if castWaits(s, key, function(team) return jump and team ~= JUMP_SKIP_TEAM or not jump and teams[team] == true end) then return false end
        if jump then
            local _, plane = jumpPlane(s, mocap)
            -- Not before every team's rule that wants a ped aboard has passed, up to JUMP_WAIT_MS (found 2026-11-26,
            -- a bots' run: team 2's "Collect Rashkovsky" to the jump zone passed and the jump began before team 0's
            -- same rule was looked at; the jump took him out of the plane with no parachute and the run failed on him).
            if plane and wantedAboard(s, plane) then
                s.jumpHeldAt = s.jumpHeldAt or GetGameTimer()
                if GetGameTimer() - s.jumpHeldAt < JUMP_WAIT_MS then return false end
            end
            s.jumpHeldAt = nil
            if plane then FreezeEntityPosition(plane, true) end
        end
        local order, players, places, far = mocapOrder(s, mocap, members)
        if jump then order, far = places, {} end             -- (all of them, wherever they are)
        run = { key = key, at = GetGameTimer(), order = order, places = places, players = players, ready = {}, seen = {}, mocap = mocap.index }
        s.mocapRuns[key] = run
        print(('[pd_mission] #%d %s: team %d rule %d: mocap %s for %s'):format(s.id, s.mission.name, t, r, mocap.name,
                                                                            json.encode(order)))
        for _, src in ipairs(players) do
            TriggerClientEvent('pd_mission:client:mocap', src, s.id, key, mocap.index, order, places, far[src] == true)
        end
    end
    local now = GetGameTimer()
    local done = now - run.at > (#run.players == 0 and MOCAP_EMPTY_MS or MOCAP_MAX_MS)
    if not done and #run.players > 0 then
        done = true
        for _, src in ipairs(run.players) do
            if s.members[src] and not run.seen[src] then done = false end
        end
    end
    -- (their iMidpointTimer: the rule's midpoint, so far into the scene)
    if mocap.midpointMs and not run.mid and (done or run.go and now - run.goAt >= mocap.midpointMs) then
        run.mid = true
        Rules.midpoint(s, t, r)
    end
    if done and not run.warped then
        run.warped = true                -- the bots' end warp, by whichever game owns each
        for src in pairs(s.members) do
            TriggerClientEvent('pd_mission:client:mocapWarp', src, s.id, mocap.index, run.places)
        end
        if jump then
            local since = GetGameTimer()
            SetTimeout(1000, function() if s.phase == 'running' then jumpCleanup(s, mocap, since) end end)
        end
    end
    return done
end

--- A member's game has the mocap loaded: once every player in it has (or MOCAP_LOAD_MS after the first did), all
--- are told to start at once (as the end cutscene, Session:endLoaded).
function Rules.mocapLoaded(s, src, key)
    local run = s.mocapRuns and s.mocapRuns[key]
    if not run or run.go or not s.members[src] then return end
    local first = next(run.ready) == nil
    run.ready[src] = true
    local function go()
        if run.go then return end
        run.go, run.goAt = true, GetGameTimer()
        for _, p in ipairs(run.players) do
            if s.members[p] then TriggerClientEvent('pd_mission:client:mocapGo', p, s.id, key) end
        end
    end
    for _, p in ipairs(run.players) do
        if s.members[p] and not run.ready[p] then
            if first then SetTimeout(MOCAP_LOAD_MS, go) end
            return
        end
    end
    go()
end

function Rules.mocapSeen(s, src, key)
    local run = s.mocapRuns and s.mocapRuns[key]
    if run and s.members[src] then run.seen[src] = true end
end

-- A location's own bits (their ciLoc_BS_*).
local CUSTOM_TEAMS_BIT, ON_FOOT_BIT, GET_OUT_BIT = 12, 30, 11    -- (get out: client/deliver.lua sees to it)
local STOPPED = 0.6                  -- m/s: a vehicle brought to a halt (their 0.1, seen from the server)
local STOPPED_BOAT = 2.5             -- (theirs: the waves never let one lie still)

--- Is this member in the place as the location wants it: in its team's vehicle or on foot, and a driver at a place
--- that stops vehicles (client/limits.lua) once it has?
local function atPlace(d, t, m)
    if not Mission.inShape(d, GetEntityCoords(m.ped)) then return false end
    local veh = GetVehiclePedIsIn(m.ped, false)
    if veh ~= 0 and ((d.bits or 0) >> ON_FOOT_BIT | (d.bits or 0) >> GET_OUT_BIT) & 1 == 1 then return false end
    local model = d.look.vehicle and d.look.vehicle[t + 1] or 0
    if model ~= 0 and (veh == 0 or GetEntityModel(veh) & 0xFFFFFFFF ~= model & 0xFFFFFFFF) then return false end
    return not d.stop or veh == 0 or GetPedInVehicleSeat(veh, -1) ~= m.ped or #GetEntityVelocity(veh) < (GetVehicleType(veh) == 'boat' and STOPPED_BOAT or STOPPED)
end

--- Are as many at a location as it takes (their iWholeTeamAtLocation: 0 anyone of the team, 1 all of it, 2 everybody,
--- 3 all of the teams it names, 4 and up two and up of anybody)? `leave`: out of it instead (0: anyone of the team).
--- Whoever is waiting to come back isn't waited for. at(member): is this one there.
local function enoughAt(s, t, d, leave, at)
    local whole = d.look.whole and d.look.whole[t + 1] or 0
    local teams = whole <= 1 and 1 << t or 0xF
    if whole == 3 then teams = (d.bits or 0) >> (CUSTOM_TEAMS_BIT + t * 4) & 0xF end
    local there, all, near = 0, 0, not d.second
    for _, m in ipairs(s:actors()) do
        if teams >> s:actorInfo(m.src).team & 1 == 1 then
            all = all + 1
            if at(m) then
                there = there + 1
                near = near or #(GetEntityCoords(m.ped) - Mission.vec(d.pos)) < d.second
            end
        end
    end
    if all == 0 then return false end
    local need = whole == 0 and 1 or whole >= 4 and math.min(whole - 2, all) or all
    return (leave and all - there or there) >= need and near
end

--- The driver of a vehicle the team has to deliver has "collected" it, once until they are out of it again.
local function collectedBy(s, t, r, i, veh)
    local driver = GetPedInVehicleSeat(veh, -1)
    s.driven = s.driven or {}
    if s.driven[i] and s:actorPed(s.driven[i]) ~= driver then s.driven[i] = nil end
    if driver == 0 or s.driven[i] then return end
    for _, a in ipairs(s:actors(t)) do
        if a.ped == driver then
            s.driven[i] = a.src
            Rules.ticker(s, t, r, 'collected', a.src)
        end
    end
end

--- A place is done: it chimes for each player who is in it (theirs: whoever sends its completion).
local function arrived(s, t, r, d)
    local places = Rules.apartmentPlaces(s, d)
    for _, m in ipairs(memberPeds(s, t)) do
        local at = GetEntityCoords(m.ped)
        local there = not places and Mission.inShape(d, at)
        for _, p in ipairs(places or {}) do there = there or inCylinder(at, p, APARTMENT_RADIUS) end
        if there and not m.bot then
            TriggerClientEvent('pd_mission:client:arrived', m.src, s.mission.teams[t + 1].hitSound[r + 1], d.look.ring == true)
        end
    end
end

--- Is objective (kind, i) of team t done at rule r? Also collects peds as players reach them.
local function complete(s, t, r, kind, i, logic)
    local members = memberPeds(s, t)
    local o = s.obj[kind][i]
    if kind == 'locations' then
        if logic == L.GO_TO then
            local d = o.data
            local places = Rules.apartmentPlaces(s, d)
            if places then                         -- "return to the heist apartment": the leader's front door
                return enoughAt(s, t, d, false, function(m)
                    for _, at in ipairs(places) do
                        if inCylinder(GetEntityCoords(m.ped), at, APARTMENT_RADIUS) then return true end
                    end
                    return false
                end)
            end
            return enoughAt(s, t, d, false, function(m) return atPlace(d, t, m) end)
        end
        if logic == L.CAPTURE then                 -- held by the team for the rule's capture time (not all at once)
            local d = o.data
            local need = s.mission.teams[t + 1].captureMs
            need = need and need[r + 1] or 0
            if need <= 0 then need = DEFAULT_CAPTURE_MS end
            local inside = false
            for _, m in ipairs(members) do
                if Mission.inShape(d, GetEntityCoords(m.ped)) then inside = true end
            end
            o.held = o.held or {}
            if inside then o.held[t] = (o.held[t] or 0) + TICK_MS end
            local shown = math.floor(math.min(1.0, (o.held[t] or 0) / need) * 20)
            o.progress = o.progress or {}
            if o.progress[t] ~= shown then
                o.progress[t] = shown                -- twentieths, sent to the HUD when they change
                s:broadcast()
            end
            local endless = s.mission.teams[t + 1].endless
            return (o.held[t] or 0) >= need and not (endless and endless[r + 1])
        end
        if logic == L.LEAVE_LOCATION then
            return enoughAt(s, t, o.data, true, function(m) return Mission.inShape(o.data, GetEntityCoords(m.ped)) end)
        end
    elseif kind == 'playerRules' then
        if logic == L.GET_MASKS then                -- theirs: everyone on the team wears a mask (its bots too)
            for _, src in ipairs(s:teamMembers(t)) do
                if not s.members[src].mask then return false end
            end
            for _, b in pairs(s.bots or {}) do
                if b.team == t and not b.dead and not b.mask then return false end
            end
            return s:teamPlayed(t)
        end
        if logic == L.SCRIPTED_CUTSCENE then
            -- Their scripted cutscene: the camera shots of the cutscene the rule names (the mission's `cutscenes`,
            -- sceneRule), or a mid-mission mocap (mocapRule).
            local mocap = Rules.ruleMocap(s, o.data.limit and o.data.limit[t + 1])
            if mocap then return mocapRule(s, t, r, mocap) end
            local index = (o.data.limit and o.data.limit[t + 1] or 0) + 1
            local cut = s.mission.cutscenes and s.mission.cutscenes[index]
            return sceneRule(s, t, r, cut, index)
        end
    else
        local e = s:entity(kind, i)
        if logic == L.KILL then
            return s.spawned[kind][i] and not Waves.comesBack(s, kind, i) and (entityGone(s, kind, i) or kind == 'objects' and s.brokenEarly ~= nil and s.brokenEarly[i] == true)
        end
        -- Their protect rules never finish by themselves: the rule ends on its timer or when another team's
        -- progress moves this one on (Rules.progressedByOthers); the entity destroyed fails the run (failChecks).
        if logic == L.PROTECT then return false end
        -- Crowd control lasts until another team's progress ends the rule, like a protect rule, or the crowd is lost
        -- (server/crowd.lua).
        if logic == L.CROWD_CONTROL then return false end
        -- Their minigames (drilling, hacking): a hold at the object stands in (Rules.work), the real ones come later.
        if logic == L.MINIGAME then return s.worked ~= nil and s.worked[kind .. i] == true end
        -- Their photo of a vehicle: the phone's camera (client/trackify.lua), or a bot's few seconds near it.
        if logic == L.PHOTO then return s.worked ~= nil and s.worked[kind .. i] == true end
        if not e then return false end
        if logic == L.GO_TO then
            if kind == 'vehicles' then
                for _, m in ipairs(members) do
                    if GetVehiclePedIsIn(m.ped, false) == e then
                        -- (all of them in once is enough for each of those teams: theirs all see it at the same moment. Found
                        -- 2026-12-24 on the Pacific Standard's getaway: the first team went on, and the other three on their
                        -- bikes then waited for it to be on one for good)
                        s.crewIn = s.crewIn or {}
                        if s.crewIn[t] ~= r then
                            local waits, teams = waitsForCrew(s, t, r, e, o.data)
                            if waits then return false end
                            for tt = 0, teams and s.mission.teamCount - 1 or -1 do
                                if teams >> tt & 1 == 1 then s.crewIn[tt] = s.rule[tt] end
                            end
                        end
                        Rules.ticker(s, t, r, 'arrived', m.src)
                        return true
                    end
                end
                return false
            end
            -- A ped or object: a player within its own iGotoRange (FM_Mission_Controller_Peds.sch / _Objects.sch),
            -- unless proximity is off for this one of its objectives (their multirule number: its place in the
            -- chain). An object with no range is done once picked up (walked into, as a delivery's is); a ped with
            -- none isn't done by players at all (the Wet Work prosecutors: their escort's arrival moves the rule on).
            local d = o.data
            if kind == 'objects' and s.guarded and s.guarded[i] then return false end
            local range = d.gotoRange or 0
            local proximity = range ~= 0
            for _, n in ipairs(d.noProximity or {}) do
                if n == (o.cursor[t] or 1) - 1 then proximity = false end
            end
            if proximity then
                for _, m in ipairs(members) do
                    if #(GetEntityCoords(m.ped) - GetEntityCoords(e)) <= range then return true end
                end
                return false
            end
            if kind ~= 'objects' then return false end
            local carrier = s.carried[i]
            local info = carrier and s:actorInfo(carrier)
            if info then return info.team == t end
            for _, m in ipairs(members) do
                if #(GetEntityCoords(m.ped) - GetEntityCoords(e)) <= PICKUP_RANGE then
                    s:setCarried(i, m.src)
                    s:log('object %d picked up by %d', i, m.src)
                    return true
                end
            end
            return false
        end
        if logic == L.GET_AND_DELIVER then
            if kind == 'peds' then
                local collector = s.collected[i]
                if not collector or not s:actorInfo(collector) then
                    -- (near, or in the same vehicle: a plane's cabin is longer than COLLECT_RANGE)
                    local ride = GetVehiclePedIsIn(e, false)
                    for _, m in ipairs(members) do
                        if #(GetEntityCoords(m.ped) - GetEntityCoords(e)) <= collectRange(m.ped)
                           or ride ~= 0 and GetVehiclePedIsIn(m.ped, false) == ride then
                            s:setCollected(i, m.src)
                            Rules.midpoint(s, t, r)
                            s:log('ped %d collected by %d', i, m.src)
                            break
                        end
                    end
                    return false
                end
                -- (held since an earlier rule too: this rule's midpoint is that it is held)
                if s:actorInfo(collector).team == t then Rules.midpoint(s, t, r) end
                return atDrop(s, t, r, e) and Deliver.done(s, t, r, GetVehiclePedIsIn(e, false))
            end
            if kind == 'objects' then
                -- Picked up by walking into it, carried (hidden, client/tasks.lua) and delivered where its
                -- carrier stands. A carrier who dies or leaves drops it where they were (Session.setCarried).
                local carrier = s.carried[i]
                if s.guarded and s.guarded[i] then return false end
                if not carrier or not s:actorInfo(carrier) then
                    for _, m in ipairs(members) do
                        if #(GetEntityCoords(m.ped) - GetEntityCoords(e)) <= PICKUP_RANGE then
                            s:setCarried(i, m.src)
                            Rules.midpoint(s, t, r)
                            s:log('object %d picked up by %d', i, m.src)
                            break
                        end
                    end
                    return false
                end
                if s:actorInfo(carrier).team == t then Rules.midpoint(s, t, r) end
                local ped = s:actorPed(carrier)
                return ped ~= 0 and atDrop(s, t, r, ped) and Deliver.done(s, t, r, GetVehiclePedIsIn(ped, false))
            end
            if kind == 'vehicles' then
                -- Held by anyone of the run sitting in it (a crew rides together: the Fleeca finale gives the
                -- Kuruma to both teams), delivered at this team's drop-off.
                collectedBy(s, t, r, i, e)
                for _, a in ipairs(s:actors()) do
                    if GetVehiclePedIsIn(a.ped, false) == e then
                        Rules.midpoint(s, t, r)
                        if not (atDrop(s, t, r, e) and allApart(s, t, r) and Deliver.done(s, t, r, e)) then return false end
                        Rules.ticker(s, t, r, 'delivered', s.driven[i] or a.src)
                        return true
                    end
                end
                return false
            end
        end
    end
    local key = kind .. ':' .. tostring(Mission.logicName[logic] or logic)
    if not unsupported[key] then
        unsupported[key] = true
        s:log('rule type %s on %s is not built yet: use the dev skip', tostring(Mission.logicName[logic] or logic), kind)
    end
    return false
end

-- ---- what clients report ---------------------------------------------------------------------------------------

-- The holds that stand in: per kind and logic, how near and how long (a little looser than the client's).
local WORK = { objects = { logic = 'MINIGAME', range = 4.0, ms = 9000 }, vehicles = { logic = 'PHOTO', range = 35.0, ms = 1500 } }
-- The real minigames (the object's `minigame`): the least time one can take from its start, anything faster is
-- not believed. The drill: from their start point to their pass point at their top speed, less the four lurches.
-- The hacks: their scenes in and out, and the quickest eight presses.
local GAME_MS = { DRILLING = 20000, HACK_COMPUTER = 13000, HACK_COMPUTER2 = 8000 }
-- A thermal charge: from its start to its burning at the least, and what the burn does when.
local CHARGE_MS, MELT_MS, BURN_MS = 6000, 6000, 12000
local BLAST_RANGE = 200.0

--- The charge on door-object i burns (client/thermite.lua): half way its gate is the molten one, and at the end it is
--- done, whatever has become of who set it.
local function burning(s, src, i, team, r)
    local attempt, key = s.attempt or 1, 'objects' .. i
    s.burning = s.burning or {}
    s.burning[key] = true
    s:log('the thermal charge on object %d burns, set by %d', i, src)
    SetTimeout(MELT_MS, function()
        if s:stale(attempt) then return end
        s.burnt = s.burnt or {}
        s.burnt[('%d:%d'):format(team, r)] = true
        s:broadcast()
    end)
    SetTimeout(BURN_MS, function()
        if s:stale(attempt) then return end
        s.worked = s.worked or {}
        s.worked[key], s.burning[key] = true, nil
        if s.workBy then s.workBy[key] = nil end
        s:broadcast()
    end)
end

--- A member's client saw a mission object broken. Only taken for an object some team has to destroy now: a
--- client can't fail the run by calling a protected object broken.
function Rules.broken(s, src, i)
    local o = type(i) == 'number' and s.obj.objects[i]
    if not o or not s.members[src] or not s:entity('objects', i) then return end
    for t = 0, s.mission.teamCount - 1 do
        local pri, logic = Mission.current(o.data.chain[t + 1], o.cursor[t])
        if pri and pri == s.rule[t] and logic == L.KILL then
            s.broken = s.broken or {}
            s.broken[i] = true
            return
        end
    end
    -- Broken before its rule (the Fleeca cameras stand there from the start, and a client tells it once): counted when
    -- a team gets to the rule that wants it broken.
    for t = 0, s.mission.teamCount - 1 do
        local chain = o.data.chain[t + 1] or {}
        for n = o.cursor[t] or 1, #chain do
            if chain[n][2] == L.KILL then
                s.brokenEarly = s.brokenEarly or {}
                s.brokenEarly[i] = true
                return
            end
        end
    end
end

function Rules.gone(s, kind, i) return entityGone(s, kind, i) end

--- Is entity i lost or broken (server/brain.lua: a ped's target)?
function Rules.lost(s, kind, i)
    return not s:entity(kind, i) or s.released[kind][i] == true or entityGone(s, kind, i)
end

--- A hack container's lock shot off (their PROCESS_BLOW_OPEN_DOOR on PROP_CONTAINER_LD: a bullet or explosion at
--- the lock, the shooter within 90 m): taken from a member of a team whose rule is that container's minigame now,
--- within 100 m of it. The minigame is done and the container opens (client/container.lua); the lock falls and
--- is gone 4 s later (their cleanup once it has dropped clear of the doors).
local LOCK_RANGE = 100.0

function Rules.lockShot(s, src, i, bot)
    local o = type(i) == 'number' and s.obj.objects[i]
    if not o or not o.data.container or not s.members[src] then return end
    -- A bot's shot is told by the client that owns the bot's ped (its bullets aren't that player's own).
    local info, shooter = s.members[src], GetPlayerPed(src)
    if bot and bot < 0 then
        info, shooter = s.bots and s.bots[bot], s:actorPed(bot)
        if not info or shooter == 0 or NetworkGetEntityOwner(shooter) ~= src then return end
    elseif info.watch then
        return
    end
    if not info or info.dead then return end
    local e = s:entity('objects', i)
    if not e or #(GetEntityCoords(shooter) - GetEntityCoords(e)) > LOCK_RANGE then return end
    local pri, logic = Mission.current(o.data.chain[info.team + 1], o.cursor[info.team])
    if pri ~= s.rule[info.team] or logic ~= L.MINIGAME then return end
    s.worked = s.worked or {}
    if s.worked['objects' .. i] then return end
    s.worked['objects' .. i] = true
    s.opened = s.opened or {}
    s.opened[i] = true
    s:log('the lock of container %d was shot off by %d', i, src)
    s:broadcast()
    local lock = s.extras[i] and s.extras[i].lock      -- (this one: a retry within the 4 s has a new one)
    SetTimeout(4000, function()
        if lock and DoesEntityExist(lock) then DeleteEntity(lock) end
    end)
end

--- The hold that stands in for a minigame: started, stopped or done by a member standing at the object.
-- The Humane Labs keycards (client/keycards.lua): swiped at every reader within SWIPE_MS of the first, else all are
-- refused. A pass is told PASS_MS after the last, and the readers are done once the card is out again.
local SWIPE_MS, PASS_MS, OUT_MS = 2200, 1000, 1650

local function tellTeam(s, team, ...)
    for src, info in pairs(s.members) do
        if info.team == team then TriggerClientEvent('pd_mission:client:swipe', src, ...) end
    end
end

--- Actor `id` (a player, or a bot) has swiped at reader i.
function Rules.swipe(s, id, i, team)
    local readers = {}
    for _, ob in ipairs(Rules.objectivesFor(s, team)) do
        local data = ob.kind == 'objects' and s.mission.objects[ob.i + 1]
        if data and data.minigame == 'HUMANE_LABS_SYNC' and not ob.done then readers[#readers + 1] = ob.i end
    end
    s.swiped = s.swiped or {}
    local now, attempt, w = GetGameTimer(), s.attempt or 1, s.swiped[team]
    if w and w.passed then return end
    if not w then
        w = { at = now, first = id, by = {} }
        s.swiped[team] = w
        tellTeam(s, team, 'start', SWIPE_MS)
        SetTimeout(SWIPE_MS, function()
            if s:stale(attempt) or w.passed then return end
            if s.swiped[team] == w then s.swiped[team] = nil end
            s:log('the keycards were not swiped together')
            tellTeam(s, team, 'fail')
        end)
    end
    w.by[i] = id
    s:log('%s %d swiped the keycard at reader %d, %d ms after the first', id < 0 and 'bot' or 'player', id, i, now - w.at)
    -- (one person alone on the team can only be at one)
    local need, have = math.min(#readers, math.max(1, #s:actors(team))), 0
    for _, r in ipairs(readers) do if w.by[r] then have = have + 1 end end
    if have < need then return end
    w.passed = true
    SetTimeout(PASS_MS, function()
        if s:stale(attempt) then return end
        tellTeam(s, team, 'pass', 0, w.first)
        SetTimeout(OUT_MS, function()
            if s:stale(attempt) then return end
            s.worked = s.worked or {}
            for _, r in ipairs(readers) do
                s.worked['objects' .. r] = true
                if s.workBy then s.workBy['objects' .. r] = nil end
            end
            s.swiped[team] = nil
            s:log('the keycards were swiped together')
            s:broadcast()
        end)
    end)
end

--- Their crew message ("Joe collected the Velum"), told to everyone on the run. Nearly every rule of these missions
--- hides them (ciBS_RULE_HIDE_TICKERS): only the Plane's Velum, Scope Out's car and the Vans' photos have one.
local HIDE_TICKERS = 1
function Rules.ticker(s, team, r, what, who)
    local tm, info = s.mission.teams[team + 1], s:actorInfo(who)
    if not info or not tm.ruleBits[r + 1] or tm.ruleBits[r + 1] >> HIDE_TICKERS & 1 == 1 then return end
    local name = who > 0 and GetPlayerName(who) or info.name
    for src in pairs(s.members) do
        TriggerClientEvent('pd_mission:client:ticker', src, what, name, tm.thing[r + 1] or '', src == who)
    end
end

function Rules.work(s, src, i, what, kind)
    kind = kind == 'vehicles' and 'vehicles' or 'objects'
    local w = WORK[kind]
    local info, o = s.members[src], type(i) == 'number' and s.obj[kind][i]
    local e = o and s:entity(kind, i)
    if not info or not e then return end
    local pri, logic = Mission.current(o.data.chain[info.team + 1], o.cursor[info.team])
    if pri ~= s.rule[info.team] or logic ~= L[w.logic] then return end
    local near = #(GetEntityCoords(GetPlayerPed(src)) - GetEntityCoords(e)) <= w.range
    if kind == 'objects' and o.data.minigame == 'HUMANE_LABS_SYNC' and (what == 'done' or what == 'swipe') then
        if what == 'swipe' and near and info.work and info.work.i == i and GetGameTimer() - info.work.at >= 1000
            and s.workBy and s.workBy['objects' .. i] == src then Rules.swipe(s, src, i, info.team) end
        return
    end
    if kind == 'objects' and o.data.minigame == 'CASH_GRAB' and (what == 'near' or what == 'pile' or what == 'done') then
        return Cash.work(s, src, i, what, near)
    end
    if kind == 'objects' and o.data.minigame == 'BLOW_DOOR' and (what == 'done' or what == 'burn' or what == 'blown') then
        if info.watch or s.worked and s.worked['objects' .. i] then return end
        if what == 'blown' then                          -- an explosion at it, where no charge is asked for
            if o.data.thermal or o.data.container or #(GetEntityCoords(GetPlayerPed(src)) - GetEntityCoords(e)) > BLAST_RANGE then return end
            s.worked = s.worked or {}
            s.worked['objects' .. i] = true
            s:log('object %d blown open, told by %d', i, src)
        elseif what == 'burn' and o.data.thermal and near and info.work and info.work.i == i and GetGameTimer() - info.work.at >= CHARGE_MS then
            info.work = nil
            burning(s, src, i, info.team, pri)
        end
        return
    end
    if what == 'photo' then                              -- of its number plate, with the phone (client/trackify.lua)
        if kind ~= 'vehicles' or not near or info.dead or info.watch or s.worked and s.worked[kind .. i] then return end
        s.worked = s.worked or {}
        s.worked[kind .. i] = true
        s:log('%s %d photographed by %d', kind, i, src)
        Rules.ticker(s, info.team, pri, 'photographed', src)
        return
    end
    local ms = kind == 'objects' and GAME_MS[o.data.minigame] or w.ms
    local key = kind .. i
    s.workBy = s.workBy or {}
    local holder = s.workBy[key]
    if holder and not s:actorInfo(holder) then holder = nil end
    if what == 'start' and holder and holder < 0 and near and not info.dead then
        -- A player takes the job over from a bot (the bot goes back to covering the crew: server/bots.lua).
        local b = s.bots and s.bots[holder]
        if b then b.work = nil end
        s.workBy[key], holder = nil, nil
    end
    if what == 'start' then
        -- One player at a time (their iObjHackPart): the answer tells the client to go ahead or not.
        local ok = near and (holder == nil or holder == src) and not info.dead and not (s.burning and s.burning[key])
            and not Cash.empty(s, kind == 'objects' and i or -1)
        if ok then
            info.work = { i = i, kind = kind, at = GetGameTimer() }
            s.workBy[key] = src
        end
        TriggerClientEvent('pd_mission:client:work', src, kind, i, ok and true or false)
        if ok then s:broadcast() end
    elseif what == 'done' and near and holder == src and info.work and info.work.i == i and GetGameTimer() - info.work.at >= ms then
        s.worked = s.worked or {}
        s.worked[key] = true
        info.work, s.workBy[key] = nil, nil
        s:broadcast()
    elseif holder == src and not (s.burning and s.burning[key]) then
        info.work, s.workBy[key] = nil, nil
        s:broadcast()
    end
end

--- Whatever minigame this member was at is free for someone else (they died, left, or the run moved on).
function Rules.dropWork(s, src)
    local info = s.members[src]
    if info then info.work = nil end
    for key, who in pairs(s.workBy or {}) do
        if who == src then s.workBy[key] = nil end
    end
    if s.hack and s.hack.player == src then s.hack.player, s.hack.state = nil, 'find' end     -- the hack looks for someone else
end

-- ---- lose the cops ---------------------------------------------------------------------------------------------

--- Their CURRENT_OBJECTIVE_LOSE_COPS, for a rule with the lose-wanted setting: 'wanted' while someone who counts
--- (the team, or every team with the coop bit) has a wanted level, which holds the rule's objectives up and
--- shows "Lose the Cops"; 'lost' when the rule is one that ends once nobody is (ciBS_RULE_WANTED_END_OBJ) and
--- they were wanted on it, or the grace time passed with nobody wanted. Each client shares its level as the
--- player state bag pdWanted (pd_core); stars that bring no police don't count (Mission.wantedLevel).
local BACK_MS = 3000                -- a player who died gets the stars back this long after the respawn at the latest
function Rules.loseCops(s, team, r)
    local w = s.mission.teams[team + 1].wanted
    w = w and w[r + 1]
    if not w or not w.lose then return false end
    if w.atMid and not (s.midpoint[team] and s.midpoint[team][r]) then return false end
    local wanted, down = false, false
    for src, info in pairs(s.members) do
        if not info.watch and (w.coop or info.team == team) then
            if Mission.wantedLevel(Player(src).state) > 0 then wanted = true end
            local ped = GetPlayerPed(src)
            if ped ~= 0 and GetEntityHealth(ped) <= 0 then info.downAt = GetGameTimer() end
            if info.downAt and GetGameTimer() - info.downAt < BACK_MS then down = true end
        end
    end
    s.wantedSeen[team] = s.wantedSeen[team] or {}
    -- (nothing is lost by dying: theirs waits for the dead, whose stars come back with them)
    if down and s.wantedSeen[team][r] and not s.mission.police.clearOnDeath then return 'wanted' end
    if wanted then
        s.wantedSeen[team][r] = true
        return 'wanted'
    end
    if w.endOnLost then
        -- Theirs (FM_Mission_Controller_Players.sch, "Removing wanted levels logic") ends it the moment nobody who
        -- counts is wanted. Ours waits for the stars only when the rule itself hands them out (they land after its
        -- delay): found 2026-11-22, Wet Work's rule 3 gives none and waited 13 s while the prosecutors got inside.
        local gives = (w.set or -1) > 0 or (w.add or 0) > 0 or (w.force or 0) > 0
        local since = GetGameTimer() - (s.ruleAt and s.ruleAt[team] or GetGameTimer())
        if not gives or s.wantedSeen[team][r] or since > w.delay + LOSE_GRACE_MS then return 'lost' end
    end
    return false
end

-- ---- teams moving each other on ---------------------------------------------------------------------------------

--- The team's current rule has reached its midpoint (their iObjectiveMidPointBitset): its objective is held.
function Rules.midpoint(s, team, r)
    s.midpoint[team] = s.midpoint[team] or {}
    if s.midpoint[team][r] then return end
    s.midpoint[team][r] = true
    if s.rule[team] == r then
        reachCheckpoint(s, team, r, false)
        -- (and with it another team's rule, their iObjectiveMidPointProgressOtherTeamLogic: a package, the briefcase)
        local theirs = s.mission.teams[team + 1].midOthers
        for o, rule in ipairs(theirs and theirs[r + 1] or {}) do
            if rule >= 0 and rule < Mission.MAX_RULES and o - 1 < s.mission.teamCount then Rules.midpoint(s, o - 1, rule) end
        end
    end
    s:broadcast()                                               -- (dialogue triggers wait for it on the clients)
end

--- Their SERVER_PROCESS_TEAM_PROGRESSION_DUE_TO_OTHER_TEAMS: does another team's progress end this team's rule?
--- Per other team the rule names the rule that team has to have reached; two bits change that to its midpoint
--- (ciObjProgBS_MoveOnTeamMidpoint_T0 + team) or to that very rule only (..._MoveOnlyWhenTeamOnSpecificRule_T0).
function Rules.progressedByOthers(s, team)
    local tm, r = s.mission.teams[team + 1], s.rule[team]
    local wants, bits = tm.progress and tm.progress[r + 1], tm.progressBits and tm.progressBits[r + 1] or 0
    if not wants then return false end
    for o = 0, s.mission.teamCount - 1 do
        local want, other = wants[o + 1] or -1, s.rule[o] or -1
        if o ~= team and want ~= -1 and other >= want then
            local atMidpoint, onlyThatRule = (bits >> o) & 1 == 1, (bits >> (4 + o)) & 1 == 1
            if atMidpoint then
                if other < Mission.MAX_RULES then
                    if (s.midpoint[o] and s.midpoint[o][other]) or (other > want and not onlyThatRule) then return true end
                elseif not onlyThatRule then
                    return true
                end
            elseif not onlyThatRule or other == want then
                return true
            end
        end
    end
    return false
end

-- ---- teams nobody is on -------------------------------------------------------------------------------------

local GHOST_MS = 8000               -- how long a team nobody is on takes over a rule when it has to move

--- A stand-in until bots play the empty roles: a team with no players keeps pace by itself, so a mission can be
--- finished by fewer players than it has teams. Its rule ends when another team's progress ends it (as for any
--- team), or after GHOST_MS when either the players can't go on without it (every team with players is on a rule
--- only another team or a timer can end) or it has fallen behind them (its share of its rules done is less than
--- the least of theirs: what spawns on its rules, like the Fleeca finale's Cargobob, then still turns up).
--- It does nothing in the world: what its players would have done there (shot cameras, flown the plane) isn't.
function Rules.ghosts(s)
    local waiting, least = true, 1.0
    for t = 0, s.mission.teamCount - 1 do
        if s:teamPlayed(t) then
            local r, tm = s.rule[t], s.mission.teams[t + 1]
            if r < Mission.MAX_RULES then
                least = math.min(least, r / math.max(tm.rules, 1))
                if (tm.timeLimitMs[r + 1] or 0) > 0 then waiting = false end
                for _, ob in ipairs(Rules.objectivesFor(s, t)) do
                    if ob.logic ~= L.PROTECT and ob.logic ~= L.CROWD_CONTROL then waiting = false end
                end
            end
        end
    end
    s.ghostAt = s.ghostAt or {}
    for t = 0, s.mission.teamCount - 1 do
        local r, tm = s.rule[t], s.mission.teams[t + 1]
        if not s:teamPlayed(t) and r >= 0 and r < Mission.MAX_RULES then
            if Rules.progressedByOthers(s, t) then
                s.ghostAt[t] = nil
                passRule(s, t, r)
            elseif waiting or (r + 1) / math.max(tm.rules, 1) < least then
                s.ghostAt[t] = s.ghostAt[t] or GetGameTimer()
                if GetGameTimer() - s.ghostAt[t] >= GHOST_MS then
                    s.ghostAt[t] = nil
                    s:log('team %d (nobody on it): rule %d moved on by itself', t, r)
                    passRule(s, t, r)
                end
            else
                s.ghostAt[t] = nil
            end
        end
    end
end

-- ---- dialogue triggers: who is near one, and the phone hack one of them starts -----------------------------
-- The triggers themselves are judged on each member's client (client/dialogue.lua, as theirs). The server holds
-- what they share: which triggers somebody has been near (their iDialogueRangeBitset), and the hack.

local DLG_BLOCK_PROGRESS, DLG_FORCE_PROGRESS, DLG_TRIGGER_MINIGAME, DLG_FAIL_ON_MINIGAME, DLG_HARD_MINIGAME = 19, 20, 28, 29, 30
local HACK_MIN_MS = 4000            -- a pass sooner than this after the hack came up is not believed

local function dbit(d, b) return (d.bits >> b) & 1 == 1 end

--- A member's client is within a trigger's radius.
function Rules.dialogueNear(s, src, i)
    local d = type(i) == 'number' and s.mission.dialogue and s.mission.dialogue[i + 1]
    if not d or not s.members[src] or (d.radius or 0) == 0 then return end
    s.dialogueNear = s.dialogueNear or {}
    if not s.dialogueNear[i] then
        s.dialogueNear[i] = true
        s:broadcast()
    end
end

--- Their rules held up from the start (FM_Mission_Controller_Init): a trigger that starts the hack and blocks
--- progress holds its team's rule until that hack is passed.
function Rules.heldUp(s, team, r)
    for n, d in ipairs(s.mission.dialogue or {}) do
        if d.team == team and d.rule == r and dbit(d, DLG_TRIGGER_MINIGAME) and dbit(d, DLG_BLOCK_PROGRESS)
           and not Mission.isZero(d.pos) and not (s.hackResult and s.hackResult[n - 1] == 'done') then
            return true
        end
    end
    return false
end

--- A member's client played a trigger that starts the phone hack (their PROCESS_SERVER_CIRCUIT_HACK_MG_INIT):
--- once per trigger. Who plays it is found in the tick.
function Rules.hackBegin(s, src, i)
    local d = type(i) == 'number' and s.mission.dialogue and s.mission.dialogue[i + 1]
    if not d or not s.members[src] or not dbit(d, DLG_TRIGGER_MINIGAME) or s.hack then return end
    s.hackResult = s.hackResult or {}
    if s.hackResult[i] then return end
    s.hackResult[i] = 'begun'
    s.hack = { dialogue = i, team = d.team, passes = dbit(d, DLG_FORCE_PROGRESS), failOnFail = dbit(d, DLG_FAIL_ON_MINIGAME),
               hard = dbit(d, DLG_HARD_MINIGAME), vehicle = d.hackVehicle, state = 'find' }
    s:log('the phone hack is up (trigger %d, vehicle %d)', i, d.hackVehicle)
end

--- Their "find player for hack minigame": someone in the hack's vehicle who isn't driving, once it has a driver.
--- (Ours on top: alone on a run, the one player it has, in any seat: there is nobody to drive for them.)
local function hackFindPlayer(s)
    local h = s.hack
    local veh = h.vehicle >= 0 and s:entity('vehicles', h.vehicle)
    if not veh then return end
    local actors = s:actors()
    -- Players first, then bots (server/bots.lua plays the boards for a bot).
    table.sort(actors, function(a, b) return (a.bot and 1 or 0) < (b.bot and 1 or 0) end)
    for _, a in ipairs(actors) do
        if GetVehiclePedIsIn(a.ped, false) == veh then
            local driver = GetPedInVehicleSeat(veh, -1)
            if (driver ~= 0 and driver ~= a.ped) or #actors == 1 then
                h.player, h.state, h.at = a.src, 'on', GetGameTimer()
                s:log('the phone hack goes to %s', s:actorName(a.src))
                return s:broadcast()
            end
        end
    end
end

--- The hacker's client reports the end (their PROCESS_SERVER_CIRCUIT_HACK_MG_END).
function Rules.hackEnd(s, src, pass)
    local h = s.hack
    if not h or h.state ~= 'on' or h.player ~= src then return end
    if pass and GetGameTimer() - h.at < HACK_MIN_MS then return end
    s.hack = nil
    s.hackResult[h.dialogue] = pass and 'done' or 'failed'
    s.hackLast = pass and 'done' or 'failed'
    if pass then s.hackedBy = src end
    s:log('the phone hack %s', pass and 'passed' or 'failed')
    if pass then
        local r = s.rule[h.team]
        if h.passes and r and r >= 0 and r < Mission.MAX_RULES then Rules.skip(s, h.team) end
    elseif h.failOnFail then
        return s:finish('failed', 'LHACK')
    end
    s:broadcast()
end

-- ---- fail checks -----------------------------------------------------------------------------------------------

-- The fail shard's text when an entity is lost (their GET_TEAM_FAIL_REASON for mFail_PED_DEAD / _VEH_DEAD /
-- _OBJ_DEAD), and the one that says what it was, for what the mission has its own name for ("Avi Schwartzman").
local LOST = { peds = 'LDEADPED', vehicles = 'LDEADVEH', objects = 'LDEADOBJ' }
local LOST_NAMED = { peds = 'LDEADPCUST', vehicles = 'LDESCUST', objects = 'LDESCUST' }

--- The run fails for this team: by the rule's own words for it when it has some (their tl63FailReason), else `why`.
function Rules.fail(s, team, why)
    local r, tm = s.rule[team], s.mission.teams[team + 1]
    local own = r and r >= 0 and r < tm.rules and tm.failReason[r + 1]
    return s:finish('failed', own and own ~= '' and own or why)
end

local function lostText(s, kind, d)
    if not d.name or d.name == '' then return LOST[kind] end
    s.failedBy = { ped = d.name:sub(1, 1):upper() .. d.name:sub(2) }
    return LOST_NAMED[kind]
end

--- What killed or broke an entity, for the log (as a bot's death is logged).
local function lostTo(s, kind, i)
    local e = s:entity(kind, i)
    if not e or not DoesEntityExist(e) then return ' (no longer there)' end
    if kind == 'vehicles' then
        local c, bag = GetEntityCoords(e), Entity(e).state
        return (': engine %.0f, tank %.0f, body %.0f, health %d%s, at %.0f,%.0f,%.0f, %.0f m/s'):format(GetVehicleEngineHealth(e), GetVehiclePetrolTankHealth(e),
            GetVehicleBodyHealth(e), GetEntityHealth(e), bag.pdDrowned and ', under water' or '', c.x, c.y, c.z, #GetEntityVelocity(e))
    end
    if kind ~= 'peds' then return '' end
    local src, how, c = GetPedSourceOfDeath(e), GetPedCauseOfDeath(e), GetEntityCoords(e)
    local info = src ~= 0 and DoesEntityExist(src) and Entity(src).state.pdMission
    return (': killed by %s, weapon %d, at %.0f,%.0f,%.0f'):format(src == 0 and 'nothing known' or IsPedAPlayer(src) and 'a player'
        or info and ('mission %s %s'):format(info.kind, tostring(info.i)) or ('model %d (type %d)'):format(GetEntityModel(src), GetEntityType(src)),
        how, c.x, c.y, c.z)
end

--- Their RUN_TEAM_VEH_FAIL_CHECKS and friends: a ped, vehicle or object lost fails a team it still has something to do
--- for when that rule is marked so (iTeamFailBitset); on another it is an objective less (one of Signal's four boats,
--- one of the Valkyrie base's helicopters: found 2026-12-23, any of them failed the run here). How many hostages may die
--- is crowd control's own (server/crowd.lua). Returns the team and the label.
local function failChecks(s)
    local moved = false
    for _, kind in ipairs({ 'peds', 'vehicles', 'objects' }) do
        for i, o in pairs(s.obj[kind]) do
            if entityGone(s, kind, i) and not s.released[kind][i] and not Waves.comesBack(s, kind, i) then
                for t = 0, s.mission.teamCount - 1 do
                    local pri, logic = Mission.current(o.data.chain[t + 1], o.cursor[t])
                    while pri and pri < Mission.MAX_RULES and logic ~= L.KILL do
                        if s:teamPlayed(t) then
                            local fails = s.mission.teams[t + 1].failLost[pri + 1]
                            s:log('team %d: %s %d (needed for rule %d) was destroyed%s%s', t, kind, i, pri, lostTo(s, kind, i), fails and '' or ': an objective less')
                            if fails then return t, lostText(s, kind, o.data) end
                        end
                        o.cursor[t], moved = (o.cursor[t] or 1) + 1, true
                        pri, logic = Mission.current(o.data.chain[t + 1], o.cursor[t])
                    end
                end
            end
        end
    end
    -- Their mission-critical entities (MC_serverBD.iMissionCriticalVeh / Ped / Obj, RUN_TEAM_VEH_FAIL_CHECKS'
    -- SHOULD_VEH_CAUSE_FAIL): lost, they fail a team that has players even when no rule of it needs them now (the
    -- Fleeca finale's Cargobob: found 2026-11-21, destroyed it left the run stuck at the drop-off), until the
    -- team reaches the entity's removal rule.
    for t = 0, s.mission.teamCount - 1 do
        local list = s.mission.critical and s.mission.critical[t + 1]
        if list and s:teamPlayed(t) then
            for kind, entries in pairs(list) do
                for _, entry in ipairs(entries) do
                    local i, untilRule = entry[1], entry[2]
                    if (untilRule < 0 or (s.rule[t] or 0) < untilRule) and not s.released[kind][i] and entityGone(s, kind, i)
                        and not Waves.comesBack(s, kind, i) then
                        s:log('team %d: critical %s %d was destroyed%s', t, kind, i, lostTo(s, kind, i))
                        return t, lostText(s, kind, s.mission[kind][i + 1])
                    end
                end
            end
        end
    end
    if moved then Rules.recalculate(s) end
end

--- Their ciBS_RULE_FAIL_ON_WANTED: a rule on which nobody of the team may be wanted. The stars have to stay on for a
--- moment: a retry takes away what the try before gave.
local WANTED_FAIL_MS = 1000
local function wantedCheck(s, t, r)
    if not s.mission.teams[t + 1].failWanted[r + 1] then return end
    for src, info in pairs(s.members) do
        if info.team == t and not info.watch then
            if Mission.wantedLevel(Player(src).state) > 0 then
                -- (its clock is the try's own: one left from the try before failed the retry at once)
                if info.wantedTry ~= s.attempt then info.wantedAt, info.wantedTry = nil, s.attempt end
                info.wantedAt = info.wantedAt or GetGameTimer()
                if GetGameTimer() - info.wantedAt >= WANTED_FAIL_MS then
                    s:log('team %d rule %d: %s is wanted', t, r, s:actorName(src))
                    s.failedBy = { id = src, name = s:actorName(src) }
                    info.wantedAt = nil
                    Rules.fail(s, t, 'GNWTDLPART')
                    return true
                end
            else
                info.wantedAt = nil
            end
        end
    end
end

-- ---- the tick ------------------------------------------------------------------------------------------------

function Rules.tick(s)
    if s.phase ~= 'running' or s:holding() then return end
    local failed, why = failChecks(s)
    if failed then return Rules.fail(s, failed, why) end
    local late = World.tick(s)
    if late then
        local text = s.mission.teams[late + 1].clockText
        return Rules.fail(s, late, text and text ~= '' and text or 'LTIMEEXP')
    end
    local anyTeam, allDone = false, true
    for t = 0, s.mission.teamCount - 1 do
        if s:teamPlayed(t) then
            anyTeam = true
            local r = s.rule[t]
            local tm = s.mission.teams[t + 1]
            if r < Mission.MAX_RULES and wantedCheck(s, t, r) then return end
            local limit = r < Mission.MAX_RULES and tm.timeLimitMs and tm.timeLimitMs[r + 1] or 0
            if limit > 0 and GetGameTimer() - (s.ruleAt and s.ruleAt[t] or GetGameTimer()) >= limit then
                -- Their objective timer: out of time fails the run when the rule says so (ciBS_RULE3_OBJECTIVE_TIMER_FAIL1/2),
                -- otherwise the rule is over and the next one starts.
                if tm.timerFails[r + 1] then
                    local text = tm.timerText[r + 1]
                    return Rules.fail(s, t, text ~= '' and text or 'LTIMEEXP')
                end
                s:log('team %d rule %d: its %d ms are up', t, r, limit)
                passRule(s, t, r)
                r = s.rule[t]
            end
            if r < Mission.MAX_RULES and Rules.progressedByOthers(s, t) then
                s:log('team %d rule %d: moved on by another team', t, r)
                passRule(s, t, r)
                r = s.rule[t]
            end
            if r < Mission.MAX_RULES and s.skipRules and s.skipRules[t] and s.skipRules[t][r] then
                s:log('team %d rule %d: skipped (a ped got there first)', t, r)
                passRule(s, t, r)
                r = s.rule[t]
            end
            local losing = r < Mission.MAX_RULES and Rules.loseCops(s, t, r)
            if losing == 'lost' then
                s:log('team %d rule %d: the cops are lost', t, r)
                passRule(s, t, r)
                r = s.rule[t]
                losing = false
            end
            if s.losing[t] ~= (losing == 'wanted') then
                s.losing[t] = losing == 'wanted'
                s:broadcast()
            end
            if r < Mission.MAX_RULES and (losing == 'wanted' or Chase.losing(s, t)) then
                allDone = false                      -- nothing of this rule completes while the team is wanted, or chased
            elseif r < Mission.MAX_RULES then
                allDone = false
                local all, done, jump = true, 0, 0
                for _, ob in ipairs(Rules.objectivesFor(s, t)) do
                    local o = s.obj[ob.kind][ob.i]
                    if o.done[t] ~= r then
                        if complete(s, t, r, ob.kind, ob.i, ob.logic) then
                            o.done[t] = r
                            Medals.objective(s, t, r)
                            if ob.kind == 'vehicles' and ob.logic == L.GET_AND_DELIVER then Deliver.lock(s, ob.i, t, r) end
                            if ob.kind == 'locations' and ob.logic == L.GO_TO then arrived(s, t, r, o.data) end
                            s:log('team %d rule %d: %s %d %s done', t, r, ob.kind, ob.i, Mission.logicName[ob.logic] or ob.logic)
                            s:broadcast()                -- (one of several: its blip goes, the count and the voice lines follow)
                        else
                            all = false
                        end
                    end
                    if o.done[t] == r then
                        done = done + 1
                        jump = math.max(jump, ob.kind == 'locations' and o.data.jump and o.data.jump[t + 1] or 0)
                    end
                end
                local enough = scored(s, t, r, done)
                if (all or enough) and not Rules.heldUp(s, t, r) then
                    -- (a place that takes the team further on: Signal's island, reached without the boats)
                    passRule(s, t, math.max(r, jump - 1))
                end
            end
        end
    end
    if s.hack and s.hack.state == 'find' then hackFindPlayer(s) end
    -- (their SHOULD_FORCE_FAIL_HACK_MINIGAME: Scope Out's Lester has waited long enough)
    if s.hack and s.hack.state == 'on' then
        local tm, r = s.mission.teams[s.hack.team + 1], s.rule[s.hack.team]
        if r and r < tm.rules and tm.hackFails[r + 1] then Rules.hackEnd(s, s.hack.player, false) end
    end
    if Bounds.tick(s) then return end
    if Spook.tick(s) then return end
    Chase.tick(s)
    Deliver.tick(s)
    Vehicles.tick(s)
    Elite.tick(s)
    Skip.tick(s)
    if anyTeam and not allDone then Rules.ghosts(s) end
    Rules.spawnsAndCleanups(s)
    Waves.tick(s)
    Scenery.tick(s)
    heldByPeds(s)
    Rules.followers(s)
    watchHeld(s)
    sendWhere(s)
    Brain.tick(s)
    if anyTeam and allDone then s:finish('passed', 'every rule done') end
end

--- Their SHOULD_PED_FOLLOW_TEAM_ON_RULE: it goes with the team on this rule, whatever the rule is about.
function Rules.followsOn(d, team, r)
    for _, x in ipairs(d and d.follows and d.follows[team + 1] or {}) do
        if x == r then return true end
    end
    return false
end

--- Those who go along on a rule join whoever of the team comes near them, and stay behind once it is over (unless a rule
--- of the team is to deliver them).
function Rules.followers(s)
    for i, d in ipairs(s.mission.peds) do
        i = i - 1
        local e = d.follows and s:entity('peds', i)
        if e and GetEntityHealth(e) > 0 and not s.released.peds[i] then
            local who = s.collected[i]
            local info = who and s:actorInfo(who)
            if info then
                local o = s.obj.peds[i]
                local pri, logic = Mission.current(o and o.data.chain[info.team + 1], o and o.cursor[info.team])
                local delivering = pri and pri <= (s.rule[info.team] or -1) and logic == L.GET_AND_DELIVER
                if s.along and s.along[i] and not delivering and not Rules.followsOn(d, info.team, s.rule[info.team]) then
                    s.along[i] = nil
                    s:setCollected(i, nil)
                    s:log('ped %d stops following %d', i, who)
                end
            else
                for t = 0, s.mission.teamCount - 1 do
                    if Rules.followsOn(d, t, s.rule[t]) then
                        local ride, at = GetVehiclePedIsIn(e, false), GetEntityCoords(e)
                        for _, m in ipairs(memberPeds(s, t)) do
                            if #(GetEntityCoords(m.ped) - at) <= collectRange(m.ped) or ride ~= 0 and GetVehiclePedIsIn(m.ped, false) == ride then
                                s:setCollected(i, m.src)
                                s:log('ped %d follows %d', i, m.src)
                                break
                            end
                        end
                    end
                    if s.collected[i] then break end
                end
            end
            -- (one it was brought to by a rule about it goes on with them just the same)
            if s.collected[i] and s:actorInfo(s.collected[i]) then
                local t = s:actorInfo(s.collected[i]).team
                if Rules.followsOn(d, t, s.rule[t]) then
                    s.along = s.along or {}
                    s.along[i] = true
                end
            end
        end
    end
end

--- Pass every rule of a team up to and including r (their INVALIDATE_UP_TO_AND_INCLUDING_OBJECTIVE): a ped's
--- arrival results (server/brain.lua).
function Rules.passUpTo(s, team, r)
    if (s.rule[team] or -1) <= r then passRule(s, team, r) end
end

--- Their INVALIDATE_SINGLE_OBJECTIVE for a rule the team hasn't reached: it passes as soon as the team gets there.
function Rules.skipLater(s, team, r)
    s.skipRules = s.skipRules or {}
    s.skipRules[team] = s.skipRules[team] or {}
    s.skipRules[team][r] = true
end

--- Dev: pass a team's current rule as if every objective of it were done.
function Rules.skip(s, team)
    local r = s.rule[team]
    if r and r < Mission.MAX_RULES then passRule(s, team, r) end
end

CreateThread(function()
    while true do
        Wait(TICK_MS)
        for id, s in pairs(Sessions) do
            if type(id) == 'number' then
                local ok, err = pcall(Rules.tick, s)
                if not ok then print(('[pd_mission] #%d tick error: %s'):format(id, err)) end
            end
        end
    end
end)
