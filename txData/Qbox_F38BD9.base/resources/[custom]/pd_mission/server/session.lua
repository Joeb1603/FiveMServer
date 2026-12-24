-- A mission run: its routing bucket, its members, the entities it made. One per run; each in its own bucket
-- (23000-23999; pd_property owns 20000-21999), population on, so the world outside goes on as normal but no
-- one outside can see or touch the run.

Session = {}
Session.__index = Session
Sessions = {}                      -- id -> session
Sessions.bySource = {}             -- player source -> session id

local BUCKET_FIRST, BUCKET_LAST = 23000, 23999
local freeBuckets, nextBucket, nextId = {}, BUCKET_FIRST, 1
local CULL_RADIUS = 2000.0         -- mission entities stay owned by a player far away (measured, tools/heist/PLAN.md M0)

local function takeBucket()
    local b = table.remove(freeBuckets, 1)
    if b then return b end
    if nextBucket > BUCKET_LAST then return nil end
    nextBucket = nextBucket + 1
    return nextBucket - 1
end

Journal = {}                       -- dev: a watched run's log lines and end, kept after it closes (devJournal)

local function log(s, fmt, ...)
    local line = ('[pd_mission] #%d %s: ' .. fmt):format(s.id, s.mission.name, ...)
    print(line)
    if s.journal then s.journal.lines[#s.journal.lines + 1] = { t = GetGameTimer() - s.journal.at, line = line } end
end
Session.log = log

--- A new run of mission `root` for these players. opts: difficulty ('easy' | 'normal' | 'hard', normal when left
--- out), teams ({ [source] = team }; left out, the players fill the teams in turn: the first on team 0, the next
--- on team 1... as far as the mission has teams), played (how often the leader has finished the heist), before (the
--- players who have done this very mission before, { [source] = true }, or true for all: the trip skip asks), watch (dev: the first player only watches; see addMember).
--- Returns the session or nil, why.
function Session.start(root, members, opts)
    local m = Mission.load(root)
    if not m then return nil, 'no such mission' end
    for _, src in ipairs(members) do
        if Sessions.bySource[src] then return nil, ('player %d is already on a mission'):format(src) end
    end
    local bucket = takeBucket()
    if not bucket then return nil, 'no free routing bucket' end
    SetRoutingBucketPopulationEnabled(bucket, true)
    SetRoutingBucketEntityLockdownMode(bucket, 'inactive')

    local s = setmetatable({ id = nextId, root = root, mission = m, bucket = bucket, members = {}, phase = 'starting',
                             ents = { peds = {}, vehicles = {}, objects = {} }, spawned = { peds = {}, vehicles = {}, objects = {} },
                             released = { peds = {}, vehicles = {}, objects = {} }, collected = {}, started = os.time(),
                             difficulty = opts and opts.difficulty or 'normal', deaths = { all = 0, team = {} },
                             midpoint = {}, losing = {}, wantedSeen = {}, carried = {}, extras = {} }, Session)
    nextId = nextId + 1
    Sessions[s.id] = s
    if opts and opts.watch then
        s.watchRun = true
        s.journal = { at = GetGameTimer(), root = root, name = m.name, difficulty = s.difficulty, lines = {} }
        Journal[s.id] = s.journal
    end
    s.leader = members[1]
    s.before = opts and opts.before or nil
    -- opts.home: the apartment the crew launched from ({ owner = citizenid, slot, property }, pd_heist), where
    -- each member goes back to when they leave the run (Session:removeMember, pd_property's returnFromRun).
    s.home = opts and type(opts.home) == 'table' and opts.home or nil
    s.wall = opts and opts.wall or nil                        -- (its results screen is coming, pd_heist's: 'finale' or 'prep')
    s.replay = opts and (opts.played or 0) > 0 or false       -- (the leader has finished this heist before)
    Rules.notePlaces(s)                -- (while the leader is here: their doors are what some rules end at)
    -- Players fill the teams in turn (the first on team 0, the next on team 1...), passing over a team that already
    -- has its crew size (their iNumPlayersPerTeam: the Prison Break plane's one pilot).
    local per, onTeam, nextTeam = m.players and m.players.perTeam or {}, {}, 0
    for n, src in ipairs(members) do
        if s.watchRun and n == 1 then
            s:addMember(src, 0, true)
            goto next
        end
        local team = opts and opts.teams and opts.teams[src]
        if not team then
            for _ = 1, m.teamCount do
                local t = nextTeam
                nextTeam = (nextTeam + 1) % m.teamCount
                if (onTeam[t] or 0) < math.max(per[t + 1] or 1, 1) then team = t break end
            end
            team = team or 0
        end
        team = math.max(0, math.min(team, m.teamCount - 1))
        onTeam[team] = (onTeam[team] or 0) + 1
        s:addMember(src, team)
        ::next::
    end
    s:holdRules()                      -- (making the first entities takes a while, and the rules are on from Rules.init)
    Rules.init(s)
    log(s, 'started in bucket %d with %d player(s)', bucket, #members)
    return s
end

--- A watcher (dev, `watch`) is on the run without a role: no team's player, never counted for objectives, lives,
--- masks or crew size; their game carries them along with a bot (client/watch.lua) and runs the bots. It lets bots
--- play a run alone, which can't happen otherwise (a bot needs a client to own it, and a run closes with its last
--- player).
function Session:addMember(src, team, watch)
    self.members[src] = { team = team, watch = watch or nil }
    Sessions.bySource[src] = self.id
    Player(src).state:set('pdMission', { sid = self.id, root = self.root, team = team, watch = watch or nil }, true)
    exports.qbx_core:SetPlayerBucket(src, self.bucket)
end

--- Take a player out: back to the apartment the run was launched from (self.home: pd_property puts them in its
--- instance, or at its building's front door when that can't be), else to the shared world (bucket 0). Their game
--- puts them back as they were (client/wall.lua), at the door it is told of if there is one.
function Session:removeMember(src, why)
    local was = self.members[src]
    if not was then return end
    -- The run is decided already: it is announced now, with everyone still on it, or whoever leaves early (or all of
    -- them) would get nothing of it. A failed one only by its last member: the others may still retry.
    if self.phase == 'passed' and not self.nextRoot or self.phase == 'failed' and next(self.members, next(self.members)) == nil then self:announce() end
    local ped = GetPlayerName(src) and GetPlayerPed(src) or 0
    local at = ped ~= 0 and vec4(GetEntityCoords(ped), GetEntityHeading(ped)) or nil
    self.members[src] = nil
    -- A run with bots: a bot takes over the role of a player who leaves part-way (Joe's default, PLAN.md "Bots").
    if self.botFill and self.phase == 'running' and next(self.members) ~= nil and not self:teamPlayed(was.team) then
        log(self, 'a bot takes over team %d from player %d', was.team, src)
        local veh = ped ~= 0 and GetVehiclePedIsIn(ped, false) or 0
        local wheel = veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped
        if veh == 0 and at and GetEntityVelocity(ped).z < -4.0 then at = nil end        -- (falling: at the team's start)
        CreateThread(function()
            local b = Bots.add(self, was.team, at or Session.startPoint(self, was.team, 0))
            if veh ~= 0 and b.ped and DoesEntityExist(veh) then Bots.seat(b.ped, veh, wheel) end
        end)
    end
    Sessions.bySource[src] = nil
    if self.arriving then self.arriving[src] = nil end
    -- (a player who dropped still has a name here: nothing of theirs is put anywhere any more)
    if why ~= 'dropped' and GetPlayerName(src) then
        Player(src).state:set('pdMission', nil, true)
        exports.qbx_core:SetPlayerBucket(src, 0)
        local back
        if self.home and not was.watch and GetResourceState('pd_property') == 'started' then
            back = exports.pd_property:returnFromRun(src, self.home)
        end
        TriggerClientEvent('pd_mission:client:ended', src, self.id, why, back and back.at or nil)
    end
    for i, collector in pairs(self.collected) do
        if collector == src then self:setCollected(i, nil) end
    end
    for i, carrier in pairs(self.carried) do
        if carrier == src then self:setCarried(i, nil) end
    end
    Rules.dropWork(self, src)
    if next(self.members) == nil and self.phase ~= 'closed' then self:close(why) end
    self:endSeenByAll()                       -- (the others may have been waiting for this one)
    if why ~= 'passed' then self:wallSeenByAll() end
end

--- Has the run closed, or started another attempt, since `attempt`? What was being made for it is then deleted.
function Session:stale(attempt)
    return self.phase == 'closed' or (self.attempt or 1) ~= attempt
end

function Session:memberList()
    local out = {}
    for src in pairs(self.members) do out[#out + 1] = src end
    return out
end

--- The players on a team (server ids). Bots are not in it: see Session:actors and Session:teamPlayed.
function Session:teamMembers(team)
    local out = {}
    for src, info in pairs(self.members) do
        if info.team == team and not info.watch then out[#out + 1] = src end
    end
    return out
end

-- ---- actors: the players and the bots (server/bots.lua) --------------------------------------------------------
-- A bot's id is negative (-1, -2...), a player's is their server id; both index the same tables (collected, carried,
-- workBy, the hack's player). The rules ask for actors where a bot does what a player does.

--- A player's or a bot's record ({ team, dead, mask, deaths... }).
function Session:actorInfo(id)
    if not id then return nil end
    if id > 0 then return self.members[id] end
    return self.bots and self.bots[id]
end

--- Their ped (0 when there is none).
function Session:actorPed(id)
    if not id then return 0 end
    if id > 0 then return self.members[id] and GetPlayerPed(id) or 0 end
    local b = self.bots and self.bots[id]
    return b and b.ped and DoesEntityExist(b.ped) and b.ped or 0
end

function Session:actorName(id)
    if id and id < 0 then
        local b = self.bots and self.bots[id]
        return b and b.name or 'A bot'
    end
    return GetPlayerName(id) or tostring(id)
end

--- The actors on their feet, on `team` (or on every team when it's nil): { {src = id, ped, bot} }.
function Session:actors(team)
    local out = {}
    for src, info in pairs(self.members) do
        if (team == nil or info.team == team) and not info.dead and not info.watch then
            local ped = GetPlayerPed(src)
            if ped ~= 0 and GetEntityHealth(ped) > 0 then out[#out + 1] = { src = src, ped = ped } end
        end
    end
    for id, b in pairs(self.bots or {}) do
        if (team == nil or b.team == team) and not b.dead and b.seenAlive and b.ped and DoesEntityExist(b.ped)
           and GetEntityHealth(b.ped) > 0 then
            out[#out + 1] = { src = id, ped = b.ped, bot = true }
        end
    end
    return out
end

--- Is anybody (a player or a bot) playing this team?
function Session:teamPlayed(team)
    for _, info in pairs(self.members) do
        if info.team == team and not info.watch then return true end
    end
    for _, b in pairs(self.bots or {}) do
        if b.team == team then return true end
    end
    return false
end

-- ---- entities --------------------------------------------------------------------------------------------------

local function waitFor(entity)
    local t = GetGameTimer()
    while not DoesEntityExist(entity) and GetGameTimer() - t < 3000 do Wait(0) end
    return DoesEntityExist(entity)
end

--- A mission aircraft with a pilot placed in it, or that pilot: it stays owned by a player however far off (their
--- host owns everything). Found 2026-11-23: the Prison Break finale's Lazer waits on Fort Zancudo's runway, 4-5 km
--- from where the Velum flies, and at the 2 km of the other entities nobody's game had it to fly it.
local AIR_CULL_RADIUS = 12000.0
function Session:piloted(kind, i)
    local m = self.mission
    local function aircraft(v)
        local d = v and v >= 0 and m.vehicles[v + 1]
        return d and (d.type == 'plane' or d.type == 'heli')
    end
    if kind == 'peds' then
        local d = m.peds[i + 1]
        return d ~= nil and (d.seat or -1) == -1 and aircraft(d.vehicle) or false
    end
    if kind == 'vehicles' and aircraft(i) then
        for _, p in ipairs(m.peds or {}) do
            if p.vehicle == i and (p.seat or -1) == -1 then return true end
        end
    end
    return false
end

local SPAWN_TRIES = 5

local starts                                                     -- data/starts.json: property -> { vehicles, peds: x, y, z, heading }

--- Where one of the mission's things stands, and its heading: its own place, or outside the leader's apartment (their
--- DYNAMIC_APARTMENT_SPAWN_OVERRIDE: Scope Out's car, and Lester).
function Session:placeOf(kind, i)
    local d = self.mission[kind][i + 1]
    if d.atHome and self.home and self.home.property then
        starts = starts or json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/starts.json'))
        local at = starts[tostring(self.home.property)]
        if at then
            at = at[kind]
            return vector3(at[1] + 0.0, at[2] + 0.0, at[3] + 0.0), at[4] + 0.0
        end
    end
    return Mission.vec(d.pos), (d.heading or 0.0) + 0.0
end

--- Make one of the mission's peds, vehicles or objects (0-based index) in the run's bucket.
function Session:spawn(kind, i)
    if self.ents[kind][i] or self.spawned[kind][i] then return end
    local d = self.mission[kind][i + 1]
    if not d or d.model == 0 then return end
    local spawned, attempt = self.spawned, self.attempt or 1
    spawned[kind][i] = true
    local p, h = self:placeOf(kind, i)
    -- A retry from a checkpoint: one with a restart place of its own stands there (their vRestartPos).
    local cp = self.checkpoint or 0
    if self.retried and cp > 0 and d.restartPos and not Mission.isZero(d.restartPos[cp]) then
        p, h = Mission.vec(d.restartPos[cp]), (d.restartHeading[cp] or 0.0) + 0.0
    end
    -- One that comes back (server/waves.lua): where a player's game found room.
    local again = self.comeAt and self.comeAt[kind .. i]
    if again then p, h = again.xyz, again.w end
    local first = not again and self.firstAt and self.firstAt[kind .. i]
    if first then p, h = first.xyz, first.w end
    -- One of a vehicle's crew: made at its vehicle and put in it (their CREATE_NET_PED_IN_VEHICLE), wherever it is placed: found
    -- 2026-12-23, the Signal's police who rope down are placed where they come out, 25 m up, and fell to their deaths.
    local car = kind == 'peds' and (d.vehicle or -1) >= 0 and self:entity('vehicles', d.vehicle)
    -- (inside it, not over it: a metre up, the turning rotor killed every crew of a helicopter that had come back)
    if car then p, h = GetEntityCoords(car), GetEntityHeading(car) end
    local e
    if kind == 'peds' then
        e = CreatePed(4, d.model, p.x, p.y, p.z, h, true, true)
    elseif kind == 'vehicles' then
        -- (raised by its own height, as the game's CREATE_VEHICLE does by itself: found 2026-12-23, the EMP setup's Hydra, made
        -- with its middle on the carrier's deck and a player near, was thrown up out of it, or fell through it and was lost)
        e = CreateVehicleServerSetter(d.model, d.type or 'automobile', p.x, p.y, p.z + (d.lift or 0.0), h)
    else
        e = CreateObjectNoOffset(d.model, p.x, p.y, p.z, true, true, false)
    end
    if not e or e == 0 or not waitFor(e) then
        -- Not there within 3 s (a client busy loading): it is tried again on a later tick, a few times.
        self.spawnTries = self.spawnTries or {}
        local key = ('%d:%s:%d'):format(attempt, kind, i)
        self.spawnTries[key] = (self.spawnTries[key] or 0) + 1
        log(self, 'could not make %s %d (model %d), try %d', kind, i, d.model, self.spawnTries[key])
        if self.spawnTries[key] < SPAWN_TRIES then spawned[kind][i] = nil end
        if e and e ~= 0 then
            SetTimeout(10000, function() if DoesEntityExist(e) then DeleteEntity(e) end end)      -- (should it still turn up)
        end
        return
    end
    if self:stale(attempt) then DeleteEntity(e) return end
    SetEntityRoutingBucket(e, self.bucket)
    if car and DoesEntityExist(car) then
        local seat = again and self.comeSeat and self.comeSeat[i] or d.seat or -1
        if seat ~= (d.seat or -1) then Entity(e).state:set('pdSeat', seat, true) end      -- (client/peds.lua seat)
        SetPedIntoVehicle(e, car, seat)
    end
    SetEntityOrphanMode(e, 2)
    SetEntityDistanceCullingRadius(e, self:piloted(kind, i) and AIR_CULL_RADIUS or CULL_RADIUS)
    if kind == 'objects' then
        if d.rot then SetEntityRotation(e, d.rot[1] + 0.0, d.rot[2] + 0.0, d.rot[3] + 0.0, 2, true) else SetEntityHeading(e, h) end
        FreezeEntityPosition(e, true)
        if d.minigame == 'DRILLING' then self:spawnDrillWall(i, p, d.rot and d.rot[3] + 0.0 or h) end
        if d.container then self:spawnCrate(i, p, d.rot and d.rot[3] + 0.0 or h) end
        if self:stale(attempt) then DeleteEntity(e) return end
    end
    -- A car in a container (the Station's Casco) is held there, locked, until the container is opened
    -- (their FMMC_ATTACH_VEHICLE_TO_OBJECT; freed by client/container.lua).
    if kind == 'vehicles' and d.inObject then
        FreezeEntityPosition(e, true)
        SetVehicleDoorsLocked(e, 2)
    end
    if kind == 'vehicles' then Vehicles.made(self, i, e) end
    if kind == 'peds' and d.weapon and d.weapon ~= 0 then GiveWeaponToPed(e, d.weapon, 200, false, false) end
    Entity(e).state:set('pdMission', { sid = self.id, kind = kind, i = i, relation = d.relation }, true)
    self.ents[kind][i] = e
    -- (their TASK_COMBAT_HATED_TARGETS_AROUND_PED for one that comes back: it knows the crew is there)
    if (again or d.alert) and kind == 'peds' then Entity(e).state:set('pdAware', true, true) end
    if again and kind == 'vehicles' and (d.type == 'heli' or d.type == 'plane') and d.respawn and d.respawn.near then Entity(e).state:set('pdAirborne', true, true) end
    -- (made after an alarm went up within earshot of where it stands: aggroed from the start)
    if kind == 'peds' then Spook.made(self, i) end
    if kind == 'peds' and not self:watching(i) then
        -- (one that comes back comes for the crew, though it left them alone before: theirs goes for the disliked too)
        if again then Entity(e).state:set('pdAggro', true, true) end
        local here = GetEntityCoords(e)
        for _, at in ipairs(self.alarms or {}) do
            if #(here - at) <= 100.0 then Entity(e).state:set('pdAggro', true, true) break end
        end
    end
    self:broadcast()
end

--- What their host makes beside a drilling object (CREATE_DRILL_WALL_AND_DOOR_OBJECT): the wall of safe deposit
--- boxes and the one box door that gets drilled, at their offsets from the object. Members find them in the
--- state's `extras` (object index -> { wall = net id, door = net id }).
local DRILL_WALL = { model = joaat('hei_prop_heist_safedeposit'), offset = vec3(0.33, -0.06, -0.01) }
local DRILL_DOOR = { model = joaat('hei_prop_heist_safedepdoor'), offset = vec3(-0.176, -0.245, -0.02) }

function Session:spawnDrillWall(i, pos, heading)
    local attempt = self.attempt or 1
    local rad = math.rad(heading)
    local made = {}
    for name, part in pairs({ wall = DRILL_WALL, door = DRILL_DOOR }) do
        local o = part.offset
        local at = vec3(pos.x + o.x * math.cos(rad) - o.y * math.sin(rad), pos.y + o.x * math.sin(rad) + o.y * math.cos(rad), pos.z + o.z)
        local e = CreateObjectNoOffset(part.model, at.x, at.y, at.z, true, true, false)
        if e and e ~= 0 and waitFor(e) then
            SetEntityRoutingBucket(e, self.bucket)
            SetEntityOrphanMode(e, 2)
            SetEntityDistanceCullingRadius(e, CULL_RADIUS)
            SetEntityRotation(e, 0.0, 0.0, heading, 2, true)
            FreezeEntityPosition(e, true)
            Entity(e).state:set('pdMission', { sid = self.id, kind = 'extras', i = i, part = name }, true)
            made[name] = e
        else
            log(self, 'could not make the drill %s of object %d', name, i)
        end
    end
    self:keepExtras(i, made, attempt)
end

--- Their CREATE_AND_ATTACH_CRATE_DOORS (FMMC_Shared_Controllers.sch): a hack container's two doors and its lock,
--- each where their attachment puts it (the negated offset, in the container's frame). Members find them in the
--- state's `extras` (object index -> { left, right, lock }).
local CRATE = {
    left = { model = joaat('hei_prop_cntrdoor_mph_l'), offset = vec3(1.295, 6.075, -1.4) },
    right = { model = joaat('hei_prop_cntrdoor_mph_r'), offset = vec3(-1.295, 6.075, -1.4) },
    lock = { model = joaat('hei_prop_container_lock'), offset = vec3(-0.001, 6.130, -1.7) },
}

function Session:spawnCrate(i, pos, heading)
    local attempt = self.attempt or 1
    local rad = math.rad(heading)
    local made = {}
    for name, part in pairs(CRATE) do
        local o = -part.offset
        local at = vec3(pos.x + o.x * math.cos(rad) - o.y * math.sin(rad), pos.y + o.x * math.sin(rad) + o.y * math.cos(rad), pos.z + o.z)
        local e = CreateObjectNoOffset(part.model, at.x, at.y, at.z, true, true, false)
        if e and e ~= 0 and waitFor(e) then
            SetEntityRoutingBucket(e, self.bucket)
            SetEntityOrphanMode(e, 2)
            SetEntityDistanceCullingRadius(e, CULL_RADIUS)
            SetEntityRotation(e, 0.0, 0.0, heading, 2, true)
            FreezeEntityPosition(e, true)
            Entity(e).state:set('pdMission', { sid = self.id, kind = 'extras', i = i, part = name }, true)
            made[name] = e
        else
            log(self, 'could not make the container %s of object %d', name, i)
        end
    end
    self:keepExtras(i, made, attempt)
end

--- What vehicle i carries in the back (their niVehicleCrate), in the state's extras under 'v<i>': made below it and held
--- there until its owner's game has fixed it in place (client/vehicles.lua).
function Session:spawnCargo(i, car, model, wreck)
    local attempt, key = self.attempt or 1, 'v' .. i
    local at = GetEntityCoords(car)
    local e = CreateObjectNoOffset(model, at.x, at.y, at.z - 8.0, true, true, false)
    if not e or e == 0 or not waitFor(e) then
        log(self, 'could not make the load of vehicle %d', i)
        return
    end
    SetEntityRoutingBucket(e, self.bucket)
    SetEntityOrphanMode(e, 2)
    SetEntityDistanceCullingRadius(e, CULL_RADIUS)
    FreezeEntityPosition(e, true)
    Entity(e).state:set('pdMission', { sid = self.id, kind = 'extras', i = key, part = 'load' }, true)
    if self:stale(attempt) or not DoesEntityExist(car) then DeleteEntity(e) return end
    self:dropCargo(key)
    self.cargoOf = self.cargoOf or {}
    self.extras[key], self.cargoOf[key] = { load = e }, car
    if wreck then self.extras[key].wreck = true end
    self:broadcast()
end

function Session:dropCargo(key)
    local parts = self.extras[key]
    if parts and parts.load and DoesEntityExist(parts.load) then DeleteEntity(parts.load) end
    self.extras[key] = nil
end

--- The parts made beside object i are the run's, unless it closed or started again meanwhile.
function Session:keepExtras(i, made, attempt)
    if not self:stale(attempt) then self.extras[i] = made return end
    for _, e in pairs(made) do
        if DoesEntityExist(e) then DeleteEntity(e) end
    end
end

function Session:entity(kind, i)
    local e = self.ents[kind] and self.ents[kind][i]
    if e and DoesEntityExist(e) then return e end
end

--- Their cleanup releases an entity: it is no longer the mission's. Here it goes once no player is close by.
function Session:release(kind, i)
    if self.released[kind][i] then return end
    self.released[kind][i] = true
    local e = self:entity(kind, i)
    if e then
        -- Gone at once (their IgnoreVisCheckCleanup), unless one of the crew sits in it; else let go: one that is to flee,
        -- or was fleeing, runs off (client/peds.lua).
        local how = self.mission[kind][i + 1].cleanup or {}
        local used = false
        for _, a in ipairs(how.now and self:actors() or {}) do used = used or GetVehiclePedIsIn(a.ped, false) == e end
        if how.now and not used then
            DeleteEntity(e)
        else
            Entity(e).state:set('pdMissionReleased', how.flee and 'flee' or true, true)
        end
    end
    self:broadcast()
end

function Session:deleteEntities()
    Chase.clear(self)
    Waves.clear(self)
    Scenery.clear(self)
    for _, kind in ipairs({ 'peds', 'vehicles', 'objects' }) do
        for i, e in pairs(self.ents[kind]) do
            if DoesEntityExist(e) then DeleteEntity(e) end
            self.ents[kind][i] = nil
        end
    end
    for i, parts in pairs(self.extras) do
        for _, e in pairs(parts) do
            if e ~= true and DoesEntityExist(e) then DeleteEntity(e) end
        end
        self.extras[i] = nil
    end
    self.cargoOf = nil
end

-- ---- collected peds (their GET_AND_DELIVER: the ped follows the player who has it) ---------------------------

function Session:setCollected(i, src)
    self.collected[i] = src
    local e = self:entity('peds', i)
    if e then Entity(e).state:set('pdMissionFollow', src, true) end
    self:broadcast()
end

-- ---- carried objects (their GET_AND_DELIVER on an object: whoever walks into it has it) -----------------------

local PICKUP_HEARD = 30.0

--- Give object i to a member, or (src nil) put it down where its carrier is.
function Session:setCarried(i, src)
    local before = self.carried[i]
    self.carried[i] = src
    local e = self:entity('objects', i)
    if e then
        local was = not src and before and self:actorPed(before) or 0
        if was ~= 0 then
            local at = GetEntityCoords(was)
            SetEntityCoords(e, at.x, at.y, at.z, false, false, false, false)
        end
        Entity(e).state:set('pdMissionCarried', src or false, true)
    end
    -- heard by whoever took it and those near them (their "Friend_Pick_Up", within 30 m)
    local by = src and src ~= before and self:actorPed(src) or 0
    if by ~= 0 then
        for member, info in pairs(self.members) do
            local ped = GetPlayerPed(member)
            if ped ~= 0 and not info.watch and #(GetEntityCoords(ped) - GetEntityCoords(by)) <= PICKUP_HEARD then
                TriggerClientEvent('pd_mission:client:pickedUp', member)
            end
        end
    end
    self:broadcast()
end

-- ---- what each member's client is told ------------------------------------------------------------------------

function Session:snapshot(src)
    local info = self.members[src]
    local net = { peds = {}, vehicles = {}, objects = {} }
    for kind, list in pairs(self.ents) do
        for i, e in pairs(list) do
            if DoesEntityExist(e) and not self.released[kind][i] then net[kind][tostring(i)] = NetworkGetNetworkIdFromEntity(e) end
        end
    end
    local collected = {}
    for i, who in pairs(self.collected) do collected[tostring(i)] = who end
    local carried = {}
    for i, who in pairs(self.carried) do carried[tostring(i)] = who end
    local extras = {}
    for i, parts in pairs(self.extras) do
        extras[tostring(i)] = {}
        for name, e in pairs(parts) do
            if e ~= true and DoesEntityExist(e) then extras[tostring(i)][name] = NetworkGetNetworkIdFromEntity(e) end
        end
    end
    local working = {}                       -- 'objects<i>' -> who is at its minigame
    for key, who in pairs(self.workBy or {}) do working[key] = who end
    local lifted = {}                        -- vehicle index -> the Cargobob (vehicle index) it hangs under
    for i, by in pairs(self.lifted or {}) do lifted[tostring(i)] = by end
    local near = {}                          -- dialogue triggers somebody has been near
    for i in pairs(self.dialogueNear or {}) do near[#near + 1] = i end
    local midpoints = {}                     -- per team, the rules that reached their midpoint
    for t, set in pairs(self.midpoint or {}) do
        midpoints[tostring(t)] = {}
        for r in pairs(set) do midpoints[tostring(t)][#midpoints[tostring(t)] + 1] = r end
    end
    local hack = self.hack and self.hack.state == 'on' and { player = self.hack.player, hard = self.hack.hard,
                                                               vehicle = self.hack.vehicle, dialogue = self.hack.dialogue } or nil
    local rules = {}                         -- every team's rule (doors change on another team's rule)
    for t, r in pairs(self.rule or {}) do rules[tostring(t)] = r end
    local points = {}                        -- what every team has scored since its last midpoint
    for t, x in pairs(self.score or {}) do points[tostring(t)] = x.before + x.n - x.old end
    local crew = {}                          -- the players on it: server id -> team
    local names = {}                         -- (a player far off isn't known to the others' games)
    for who, m in pairs(self.members) do
        if not m.watch then crew[tostring(who)], names[tostring(who)] = m.team, GetPlayerName(who) end
    end
    local opened = {}                        -- hack containers whose lock has been shot off (client/container.lua)
    for i in pairs(self.opened or {}) do opened[#opened + 1] = i end
    return { sid = self.id, root = self.root, team = info and info.team or 0, phase = self.phase, reason = self.reason,
             rule = Rules.teamRule(self, info and info.team or 0), objectives = Rules.objectivesFor(self, info and info.team or 0),
             drop = Rules.dropFor(self, info and info.team or 0, src), net = net, extras = extras, working = working, collected = collected, held = Rules.heldFor(self, info and info.team or 0), carried = carried, rules = rules,
             home = Rules.home(self), property = self.home and self.home.property or nil,
             dialogueNear = near, midpoints = midpoints, lifted = lifted, opened = opened, burnt = self.burnt, cash = Cash.snapshot(self), crew = crew, names = names, hack = hack, hackLast = self.hackLast, checkpoint = self.checkpoint or 0,
             lives = Lives.shown(self, src), difficulty = self.difficulty,
             points = points, counters = Rules.counters(self, info and info.team or 0),
             loseCops = self.losing[info and info.team or 0] == true, aggro = self.aggro == true,
             holding = self.arriving ~= nil or nil,
             retryMs = self.retryUntil and math.max(0, self.retryUntil - GetGameTimer()) or nil, leader = self.leader,
             attempt = self.attempt or 1, retried = self.retried, more = self.nextRoot ~= nil, branch = self.nextPick, wall = self.wall, replay = self.replay, failedBy = self.failedBy, world = World.snapshot(self, info and info.team or 0),
             noticed = Session.noticedOn(self, info and info.team or 0), chase = Chase.snapshot(self, info and info.team or 0), deliver = Deliver.snapshot(self), skip = Skip.snapshot(self, src, info and info.team or 0), bots = Bots.snapshot(self), watch = info and info.watch or nil }
end

--- The alarm, ped by ped as theirs (PROCESS_FMMC_PED_AGGROED: iPedAggroedBitset, each ped from what it perceives,
--- not one alarm for the run): the mission peds within earshot of `pos` are aggroed, and from each of them those
--- within earshot of it in turn (a camp goes up together, a police station across the city doesn't: found
--- 2026-11-24, a bot's shot at the Station's docks set Mission Row's cops on the crew 3 km away). Each one aggroed
--- carries the replicated state bag pdAggro (client/peds.lua, server/brain.lua and bots.lua read it); self.aggro
--- stays as "an alarm is up somewhere" for what their code keeps per run (aggro-fail spawns). Returns how many
--- were newly aggroed.
local AGGRO_HEAR = 100.0
function Session:raiseAlarm(pos, why)
    local todo, n = { pos }, 0
    local fresh = {}
    while #todo > 0 do
        local at = table.remove(todo)
        for i, e in pairs(self.ents.peds) do
            if DoesEntityExist(e) and GetEntityHealth(e) > 0 and not Entity(e).state.pdAggro and not self:watching(i) then
                local p = GetEntityCoords(e)
                if #(p - at) <= AGGRO_HEAR then
                    Entity(e).state:set('pdAggro', true, true)
                    todo[#todo + 1], n = p, n + 1
                    fresh[#fresh + 1] = p
                end
            end
        end
    end
    if n > 0 then
        self.alarms = self.alarms or {}
        for _, p in ipairs(fresh) do self.alarms[#self.alarms + 1] = p end
        if not self.aggro then self:log('the alarm is up (%s)', why) end
        self.aggro = true
        self:log('%d peds aggroed (%s)', n, why)
        self:broadcast()
    end
    return n
end

--- Does this ped notice for itself (server/spook.lua), so that no alarm reaches it?
function Session:watching(i)
    local a = self.mission.peds[i + 1].aggro
    if not a then return false end
    for t = 0, self.mission.teamCount - 1 do
        local r = self.rule[t]
        if r and r < Mission.MAX_RULES and Mission.aggroOn(a, t, r, self.midpoint[t] ~= nil and self.midpoint[t][r] == true) then return true end
    end
    return false
end

--- A ped that watches noticed a team on its rule (their iObjectivePedAggroedBitset).
function Session:aggroedOn(t)
    self.aggroRules = self.aggroRules or {}
    self.aggroRules[t] = self.aggroRules[t] or {}
    if self.rule[t] and not self.aggroRules[t][self.rule[t]] then
        self.aggroRules[t][self.rule[t]] = true
        self:broadcast()                       -- (some rules give their stars only then: client/police.lua)
    end
end

--- Has an enemy noticed the team on the rule it is on?
function Session.noticedOn(s, t)
    return s.aggroRules ~= nil and s.aggroRules[t] ~= nil and s.aggroRules[t][s.rule[t]] == true
end

--- Has the alarm reached this ped?
function Session.aggroed(ped)
    return ped and ped ~= 0 and DoesEntityExist(ped) and Entity(ped).state.pdAggro == true
end

--- Tell every member the run's state (coalesced to one send a tick).
function Session:broadcast()
    if self.sendQueued then return end
    self.sendQueued = true
    SetTimeout(0, function()
        self.sendQueued = false
        for src in pairs(self.members) do TriggerClientEvent('pd_mission:client:state', src, self:snapshot(src)) end
    end)
end

-- ---- the end ---------------------------------------------------------------------------------------------------

local RETRY_MS = 30000              -- how long the leader has to choose a retry after a fail
local END_MS = 8000                 -- the big message's time before everyone goes back to the shared world
local WALL_MS = 210000              -- the results screen's longest, for everyone (a finale's is about a minute, and the drink on it)
local TALLY_MS = 1500               -- each game's count for the medals comes in (server/medals.lua)
local END_MOCAP_MS = 240000        -- (over once everybody has seen it; Scope Out's lasts 101 s)

--- For whoever started the run (pd_heist pays and keeps progress): once, when it is really over.
function Session:announce()
    if self.announced then return end
    self.announced = true
    local members = {}
    for src, info in pairs(self.members) do members[#members + 1] = { src = src, team = info.team } end
    local bots = {}                          -- (paid nobody: a bot's cut is the crew's, as story mode's)
    for _, b in pairs(self.bots or {}) do bots[#bots + 1] = { team = b.team, name = b.name } end
    TriggerEvent('pd_mission:server:finished', { sid = self.id, root = self.firstRoot or self.root, phase = self.phase, reason = self.reason,
                                                 members = members, bots = bots, leader = self.leader, difficulty = self.difficulty,
                                                 tripSkip = self.skipCost or {}, elapsedMs = (os.time() - self.started) * 1000,
                                                 elite = self.eliteResult, medals = Medals.rank(self), repair = Elite.repair(self), dropped = Cash.dropped(self) })
end

function Session:leave(phase)
    self:announce()
    for _, src in ipairs(self:memberList()) do self:removeMember(src, phase) end
    if self.phase ~= 'closed' then self:close(phase) end
end

--- The run is over. A pass ends it after the big message; a fail first gives the leader the choice of a retry
--- (their quick restart), and ends it if they don't take it.
function Session:finish(phase, reason)
    if self.phase == 'passed' or self.phase == 'failed' or self.phase == 'closed' then return end
    self.phase, self.reason, self.passedOrFailed = phase, reason, phase
    -- (a mission in two parts goes on after its end cutscene: Session:nextPart)
    self.nextRoot = phase == 'passed' and Rules.nextRoot(self) or nil
    self.passedAt = phase == 'passed' and GetGameTimer() or nil
    if phase == 'passed' and not self.nextRoot then
        self.eliteResult = Elite.judge(self)
        for _, p in ipairs(self.eliteResult and self.eliteResult.parts or {}) do
            log(self, 'elite challenge: %s %s (%s, target %s)', p.what, p.ok and 'met' or 'missed', tostring(p.actual), tostring(p.target))
        end
    end
    log(self, '%s (%s)', phase, tostring(reason))
    local attempt = self.attempt or 1
    if phase == 'failed' and self.leader and self.members[self.leader] and not self.watchRun then   -- (a watched run: no retry)
        self.retryUntil = GetGameTimer() + RETRY_MS
        self:broadcast()
        SetTimeout(RETRY_MS, function()
            if self.phase == 'failed' and (self.attempt or 1) == attempt then self:over(phase) end
        end)
        return
    end
    self:broadcast()
    -- A passed mission with an end cutscene stays up until its members have seen it (or for its longest).
    local wait = phase == 'passed' and self.wall and TALLY_MS or END_MS
    if phase == 'passed' and self.mission.endMocap then
        wait, self.endSeen = END_MOCAP_MS, {}
    end
    SetTimeout(wait, function()
        if (self.attempt or 1) == attempt and self.phase ~= 'closed' then self:over(phase) end
    end)
end

--- A member's client has loaded the end cutscene. Their heist cutscenes start together: once every member has it
--- loaded (or END_LOAD_MS after the first did, so one stuck loader can't hold the rest), everyone is told to go at
--- once (found 2026-11-21: started each on its own, two games were 2.5 s apart).
local END_LOAD_MS = 10000
function Session:endLoaded(src)
    if self.phase ~= 'passed' or not self.members[src] or self.endGo then return end
    self.endReady = self.endReady or {}
    local first = next(self.endReady) == nil
    self.endReady[src] = true
    local function go()
        if self.endGo or self.phase ~= 'passed' then return end
        self.endGo = true
        log(self, 'end cutscene: go')
        for member in pairs(self.members) do TriggerClientEvent('pd_mission:client:endGo', member, self.id) end
    end
    for member in pairs(self.members) do
        if not self.endReady[member] then
            if first then SetTimeout(END_LOAD_MS, go) end
            return
        end
    end
    go()
end

--- A member's client has played the end cutscene: once all have, the run closes after the big message's time.
function Session:sawEnd(src)
    if self.phase ~= 'passed' or not self.endSeen or not self.members[src] then return end
    self.endSeen[src] = true
    self:endSeenByAll()
end

function Session:endSeenByAll()
    if self.phase ~= 'passed' or not self.endSeen or next(self.members) == nil then return end
    for member in pairs(self.members) do
        if not self.endSeen[member] then return end
    end
    self.endSeen = nil
    if self.nextRoot or self.wall then return self:over('passed') end
    SetTimeout(END_MS, function() self:leave('passed') end)
end

--- Everything a run has got to goes back to nothing, for a retry or the mission's next part: its things deleted, and what
--- each game keeps by the attempt starts over.
function Session:reset()
    self.attempt = (self.attempt or 1) + 1
    self.retryUntil, self.reason = nil, nil
    self:deleteEntities()
    self.spawned = { peds = {}, vehicles = {}, objects = {} }
    self.released = { peds = {}, vehicles = {}, objects = {} }
    self.collected, self.carried, self.midpoint, self.losing, self.wantedSeen = {}, {}, {}, {}, {}
    self.crewWait = nil
    self.broken, self.worked, self.workBy, self.aggro, self.alive, self.alarms = nil, nil, nil, nil, nil, nil
    self.spook, self.aggroRules, self.failedBy, self.along = nil, nil, nil, nil
    self.hack, self.hackResult, self.hackLast, self.dialogueNear, self.lifted = nil, nil, nil, nil, nil
    self.deliver, self.world, self.apart, self.skip, self.score, self.crewIn = nil, nil, nil, nil, nil, nil
    self.brain, self.skipRules, self.opened = nil, nil, nil
    self.burning, self.burnt, self.swiped, self.guarded, self.crates = nil, nil, nil, nil, nil
    Crowd.restart(self)
    self.brokenEarly, self.scenes, self.castWait, self.driven = nil, nil, nil, nil
    for _, info in pairs(self.members) do info.dead, info.deaths, info.work, info.downAt = nil, nil, nil, nil end
end

--- The crew on the second part's teams, where the mission shares one of the first's out over several (its `split`): its
--- members in turn, the players before the bots.
local function splitTeams(self)
    local split = self.mission.split
    if not split then return end
    local crew, n = {}, {}
    for src, info in pairs(self.members) do if not info.watch then crew[#crew + 1] = { src = src, info = info } end end
    for id, b in pairs(self.bots or {}) do crew[#crew + 1] = { bot = -id, src = id, info = b } end
    table.sort(crew, function(x, y)
        if (x.bot ~= nil) ~= (y.bot ~= nil) then return y.bot ~= nil end
        return (x.bot or x.src) < (y.bot or y.src)
    end)
    for _, one in ipairs(crew) do
        local was = one.info.team
        local to = split[was + 1]
        if to then
            n[was] = (n[was] or 0) + 1
            one.info.team = to[(n[was] - 1) % #to + 1]
            if one.info.team ~= was then log(self, '%s goes from team %d to team %d', self:actorName(one.src), was, one.info.team) end
            if not one.bot then
                Player(one.src).state:set('pdMission', { sid = self.id, root = self.root, team = one.info.team }, true)
            end
        end
    end
end

--- The next part of a mission in two (their strand missions, joined by the first one's end cutscene): the same crew in the
--- same roles, straight on. Its deaths count on against the crew's lives, and its time, its take and the drives skipped
--- are the whole mission's; a retry from here on is of this part.
function Session:nextPart()
    local root = self.nextRoot
    Elite.nextPart(self)
    self.nextRoot, self.nextPick = nil, nil
    self.firstRoot = self.firstRoot or self.root
    self.root, self.mission = root, Mission.load(root)
    self.checkpoint, self.retried, self.passedOrFailed, self.eliteResult = 0, nil, nil, nil
    self.endGo, self.endReady, self.endSeen, self.talkedAt = nil, nil, nil, nil
    self:reset()
    splitTeams(self)
    Cash.nextPart(self)
    Rules.notePlaces(self)
    self:holdRules()
    Rules.init(self)
    log(self, 'part two (%s)', root)
    Bots.restart(self)
    local n = {}
    for src, info in pairs(self.members) do
        n[info.team] = (n[info.team] or 0) + 1
        TriggerClientEvent('pd_mission:client:begin', src, self.id, Session.startPoint(self, info.team, n[info.team] - 1), self.attempt)
    end
    self:broadcast()
end

--- After the end cutscene and the big message: on to the next part, or out.
function Session:over(phase)
    if phase == 'passed' and self.nextRoot then return self:nextPart() end
    if not self.wall then return self:leave(phase) end
    if self.wallSeen then return end
    -- The results screen: whoever started the run pays it now and shows each member theirs (client/celebration.lua), and
    -- the run ends once all have seen it.
    self.wallSeen, self.retryUntil = {}, nil
    self:broadcast()
    self:announce()
    SetTimeout(WALL_MS, function() if self.phase ~= 'closed' then self:leave(phase) end end)
end

--- A member has seen the results screen (or has none).
function Session:sawWall(src)
    if not self.wallSeen or not self.members[src] then return end
    self.wallSeen[src] = true
    self:wallSeenByAll()
end

function Session:wallSeenByAll()
    if not self.wallSeen or self.phase == 'closed' or next(self.members) == nil then return end
    for member in pairs(self.members) do
        if not self.wallSeen[member] then return end
    end
    self:leave(self.phase)
end

--- The scene a retry starts with (client/retry.lua): from a checkpoint, or in a mission's second part (at the start of the
--- first the crew are outside the apartment again). None in the Pacific Standard's first part, nor from the Humane Labs
--- Raid's second checkpoint (their OK_TO_PLAY_RESTART_ANIM_ON_STRAND). Returns what gives each member theirs, or nil.
local SCENE_MS = 25000                             -- (how much longer the rules wait for it)
local NO_SCENE = { ['hKSf9RCT8UiaZlykyGrMwg'] = 0, ['a_hWnpMUz0-7Yd_Rc5pJ4w'] = 2 }
function Session:retryScene()
    local cp = self.checkpoint or 0
    if cp == 0 and not self.firstRoot or NO_SCENE[self.root] and cp >= NO_SCENE[self.root] then return nil end
    local owns, bots = {}, 0
    for t = 0, self.mission.teamCount - 1 do
        local own = self.mission.teams[t + 1].retryClip
        owns[tostring(t)] = own and own[1] or nil
    end
    for _ in pairs(self.bots or {}) do bots = bots + 1 end
    return function(src, n, of, team, k)
        local own = self.mission.teams[team + 1].retryClip
        return { n = n, of = of, bots = bots, own = own and own[k] or nil, owns = owns, take = self.takes and self.takes[src] or nil }
    end
end

--- The leader's answer to a fail: go again from the last checkpoint (or the start), or end it.
function Session:retry(src, again)
    if self.phase ~= 'failed' or src ~= self.leader or not self.retryUntil then return end
    if self.wallSeen then return end                       -- (given up already: its results screen is up)
    if not again then return self:over('failed') end
    self.retried, self.everRetried = true, true
    if not self.firstRoot then self.nextPick, self.nooseCalled = nil, nil end      -- (the hostages are there to be kept calm again)
    self:reset()
    self.deaths = { all = 0, team = {} }
    if (self.checkpoint or 0) == 0 then self.skipCost = nil end      -- (from the start: the drive skipped is ahead again)
    Cash.restart(self)
    local cp = self.checkpoint or 0
    local from, places = {}, {}
    for t = 0, self.mission.teamCount - 1 do          -- (every team: one of bots alone restarts with the others)
        local tm = self.mission.teams[t + 1]
        local restart = cp > 0 and tm.restart and tm.restart[cp]
        if restart and restart.rule and restart.rule > 0 then from[t] = restart.rule end
    end
    for src2, info in pairs(self.members) do
        local tm = self.mission.teams[info.team + 1]
        places[src2] = cp > 0 and tm.restart and tm.restart[cp]
    end
    local scene = self:retryScene()
    self:holdRules(scene and SCENE_MS)
    Rules.init(self, from)
    log(self, 'retry %d from checkpoint %d', self.attempt, cp)
    -- The bots stand at their team's restart points too, after the players.
    Bots.restart(self, function(team, n)
        local tm = self.mission.teams[team + 1]
        local restart = cp > 0 and tm.restart and tm.restart[cp]
        local p = restart and restart.points and (restart.points[n] or restart.points[1])
        if not p or Mission.isZero(p) then return nil end
        local spare = restart.points[n] and 0.0 or 1.5 * (n - 1)
        return vec4(p[1] + spare, p[2] + 0.0, p[3] + 0.0, (restart.headings[n] or restart.headings[1] or 0.0) + 0.0)
    end)
    local n, nth, order = {}, {}, self:memberList()
    table.sort(order)
    for i, src2 in ipairs(order) do nth[src2] = i end
    for src2, info in pairs(self.members) do
        n[info.team] = (n[info.team] or 0) + 1
        local restart, at = places[src2], nil
        local p = restart and restart.points and restart.points[n[info.team]] or restart and restart.points and restart.points[1]
        if p and not Mission.isZero(p) then
            at = vec4(p[1] + 0.0 + (restart.points[n[info.team]] and 0.0 or 1.5 * (n[info.team] - 1)), p[2] + 0.0, p[3] + 0.0,
                      (restart.headings[n[info.team]] or restart.headings[1] or 0.0) + 0.0)
        end
        TriggerClientEvent('pd_mission:client:begin', src2, self.id, at or Session.startPoint(self, info.team, n[info.team] - 1), self.attempt, true,
                           scene and not info.watch and scene(src2, nth[src2], #order, info.team, n[info.team]) or nil)
    end
    self:broadcast()
end

--- The rules wait until every member's game says it stands at its start (client/main.lua), or ARRIVE_MS: a retry passed
--- its first rule from where the crew had failed.
local ARRIVE_MS = 10000
function Session:holdRules(more)
    self.arriving, self.arriveBy = {}, GetGameTimer() + ARRIVE_MS + (more or 0)
    for src in pairs(self.members) do self.arriving[src] = true end
end

function Session:arrived(src, attempt)
    if self.arriving and attempt == (self.attempt or 1) then self.arriving[src] = nil end
end

--- Still waiting for somebody? The rules' clocks start when it is over.
function Session:holding()
    if not self.arriving then return false end
    if next(self.arriving) ~= nil and GetGameTimer() < self.arriveBy then return true end
    self.arriving = nil
    for t in pairs(self.ruleAt or {}) do self.ruleAt[t] = GetGameTimer() end
    self:broadcast()
    return false
end

function Session:close(why)
    if self.phase == 'closed' then return end
    if self.phase ~= 'passed' and self.phase ~= 'failed' then self.reason = why end
    self.phase = 'closed'
    if self.journal then self.journal.done = { phase = self.passedOrFailed or why, reason = self.reason, ms = GetGameTimer() - self.journal.at } end
    for _, src in ipairs(self:memberList()) do self:removeMember(src, why) end
    self:deleteEntities()
    Bots.removeAll(self)
    freeBuckets[#freeBuckets + 1] = self.bucket
    Sessions[self.id] = nil
    log(self, 'closed (%s)', tostring(why))
end
