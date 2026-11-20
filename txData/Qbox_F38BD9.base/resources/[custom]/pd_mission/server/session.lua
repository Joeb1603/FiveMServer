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

local function log(s, fmt, ...)
    print(('[pd_mission] #%d %s: ' .. fmt):format(s.id, s.mission.name, ...))
end
Session.log = log

--- A new run of mission `root` for these players. opts: difficulty ('easy' | 'normal' | 'hard', normal when left
--- out), teams ({ [source] = team }; left out, the players fill the teams in turn: the first on team 0, the next
--- on team 1... as far as the mission has teams). Returns the session or nil, why.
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
                             midpoint = {}, losing = {}, wantedSeen = {}, carried = {} }, Session)
    nextId = nextId + 1
    Sessions[s.id] = s
    for n, src in ipairs(members) do
        local team = opts and opts.teams and opts.teams[src] or (n - 1) % m.teamCount
        s:addMember(src, math.max(0, math.min(team, m.teamCount - 1)))
    end
    Rules.init(s)
    log(s, 'started in bucket %d with %d player(s)', bucket, #members)
    return s
end

function Session:addMember(src, team)
    self.members[src] = { team = team }
    Sessions.bySource[src] = self.id
    Player(src).state:set('pdMission', { sid = self.id, root = self.root, team = team }, true)
    exports.qbx_core:SetPlayerBucket(src, self.bucket)
end

--- Take a player out: back to the shared world (bucket 0) where they stand.
function Session:removeMember(src, why)
    if not self.members[src] then return end
    self.members[src] = nil
    Sessions.bySource[src] = nil
    if GetPlayerName(src) then
        Player(src).state:set('pdMission', nil, true)
        exports.qbx_core:SetPlayerBucket(src, 0)
        TriggerClientEvent('pd_mission:client:ended', src, self.id, why)
    end
    for i, collector in pairs(self.collected) do
        if collector == src then self:setCollected(i, nil) end
    end
    for i, carrier in pairs(self.carried) do
        if carrier == src then self:setCarried(i, nil) end
    end
    if next(self.members) == nil and self.phase ~= 'closed' then self:close(why) end
end

function Session:memberList()
    local out = {}
    for src in pairs(self.members) do out[#out + 1] = src end
    return out
end

function Session:teamMembers(team)
    local out = {}
    for src, info in pairs(self.members) do
        if info.team == team then out[#out + 1] = src end
    end
    return out
end

-- ---- entities --------------------------------------------------------------------------------------------------

local function waitFor(entity)
    local t = GetGameTimer()
    while not DoesEntityExist(entity) and GetGameTimer() - t < 3000 do Wait(0) end
    return DoesEntityExist(entity)
end

--- Make one of the mission's peds, vehicles or objects (0-based index) in the run's bucket.
function Session:spawn(kind, i)
    if self.ents[kind][i] or self.spawned[kind][i] then return end
    local d = self.mission[kind][i + 1]
    if not d or d.model == 0 then return end
    self.spawned[kind][i] = true
    local p, h = Mission.vec(d.pos), (d.heading or 0.0) + 0.0
    local e
    if kind == 'peds' then
        e = CreatePed(4, d.model, p.x, p.y, p.z, h, true, true)
    elseif kind == 'vehicles' then
        e = CreateVehicleServerSetter(d.model, d.type or 'automobile', p.x, p.y, p.z, h)
    else
        e = CreateObjectNoOffset(d.model, p.x, p.y, p.z, true, true, false)
    end
    if not e or e == 0 or not waitFor(e) then
        log(self, 'could not make %s %d (model %d)', kind, i, d.model)
        return
    end
    SetEntityRoutingBucket(e, self.bucket)
    SetEntityOrphanMode(e, 2)
    SetEntityDistanceCullingRadius(e, CULL_RADIUS)
    if kind == 'objects' then FreezeEntityPosition(e, true) end
    if kind == 'peds' and d.weapon and d.weapon ~= 0 then GiveWeaponToPed(e, d.weapon, 200, false, false) end
    Entity(e).state:set('pdMission', { sid = self.id, kind = kind, i = i, relation = d.relation }, true)
    self.ents[kind][i] = e
    self:broadcast()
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
    if e then Entity(e).state:set('pdMissionReleased', true, true) end
    self:broadcast()
end

function Session:deleteEntities()
    for _, kind in ipairs({ 'peds', 'vehicles', 'objects' }) do
        for i, e in pairs(self.ents[kind]) do
            if DoesEntityExist(e) then DeleteEntity(e) end
            self.ents[kind][i] = nil
        end
    end
end

-- ---- collected peds (their GET_AND_DELIVER: the ped follows the player who has it) ---------------------------

function Session:setCollected(i, src)
    self.collected[i] = src
    local e = self:entity('peds', i)
    if e then Entity(e).state:set('pdMissionFollow', src, true) end
    self:broadcast()
end

-- ---- carried objects (their GET_AND_DELIVER on an object: whoever walks into it has it) -----------------------

--- Give object i to a member, or (src nil) put it down where its carrier is.
function Session:setCarried(i, src)
    local before = self.carried[i]
    self.carried[i] = src
    local e = self:entity('objects', i)
    if e then
        if not src and before and GetPlayerName(before) then
            local at = GetEntityCoords(GetPlayerPed(before))
            SetEntityCoords(e, at.x, at.y, at.z, false, false, false, false)
        end
        Entity(e).state:set('pdMissionCarried', src or false, true)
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
    return { sid = self.id, root = self.root, team = info and info.team or 0, phase = self.phase, reason = self.reason,
             rule = Rules.teamRule(self, info and info.team or 0), objectives = Rules.objectivesFor(self, info and info.team or 0),
             drop = Rules.dropFor(self, info and info.team or 0, src), net = net, collected = collected, carried = carried,
             lives = Lives.left(self, src), difficulty = self.difficulty,
             loseCops = self.losing[info and info.team or 0] == true, aggro = self.aggro == true }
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

function Session:finish(phase, reason)
    if self.phase == 'passed' or self.phase == 'failed' or self.phase == 'closed' then return end
    self.phase, self.reason = phase, reason
    log(self, '%s (%s)', phase, tostring(reason))
    -- For whoever started the run (pd_heist pays and keeps progress): once, with who was on it.
    local members = {}
    for src, info in pairs(self.members) do members[#members + 1] = { src = src, team = info.team } end
    TriggerEvent('pd_mission:server:finished', { sid = self.id, root = self.root, phase = phase, reason = reason,
                                                 members = members, leader = self.leader, difficulty = self.difficulty,
                                                 elapsedMs = (os.time() - self.started) * 1000 })
    self:broadcast()
    SetTimeout(8000, function()            -- the big message's time, then everyone back to the shared world
        for _, src in ipairs(self:memberList()) do self:removeMember(src, phase) end
        if self.phase ~= 'closed' then self:close(phase) end
    end)
end

function Session:close(why)
    if self.phase == 'closed' then return end
    if self.phase ~= 'passed' and self.phase ~= 'failed' then self.reason = why end
    self.phase = 'closed'
    for _, src in ipairs(self:memberList()) do self:removeMember(src, why) end
    self:deleteEntities()
    freeBuckets[#freeBuckets + 1] = self.bucket
    Sessions[self.id] = nil
    log(self, 'closed (%s)', tostring(why))
end
