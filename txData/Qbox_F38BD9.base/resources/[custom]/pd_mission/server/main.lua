-- Starting and leaving runs; the events clients send; dev hooks.

local function sessionOf(src)
    local id = Sessions.bySource[src]
    return id and Sessions[id]
end

--- Where a team starts: beside its first rule's objective (Online starts a heist setup outside the leader's
--- apartment; the missions were made around Eclipse Towers, where their first objectives stand), but at the team's
--- own start (their vStartPos, the mission's spawn) when that first rule is to go somewhere more than START_TRIP from
--- it: found 2026-11-22, the Plane setup's crews were put down in the middle of McKenzie Field's Vagos (its first
--- rule, "Go to McKenzie Airfield") instead of 830 m out, and the first fight began at point-blank range.
local START_TRIP = 200.0
local START_WIDE = 10.0             -- a place wider than this isn't started at (below)

local function startPointOf(s, team)
    local first = Rules.objectivesFor(s, team)[1]
    local tm0 = s.mission.teams[team + 1]
    -- (only where it is a trip from there: found 2026-11-23, the Fleeca finale's start is 12 m from Lester's door
    -- round a wall the navmesh has no way past, and the bots walked into it for minutes)
    local place = first and s.mission[first.kind][first.i + 1]
    if first and first.kind == 'locations' and first.logic == Mission.LOGIC.GO_TO and tm0 and not Mission.isZero(tm0.start)
        and place and place.pos and #(Mission.vec(place.pos) - Mission.vec(tm0.start)) > START_TRIP then
        local v = Mission.vec(tm0.start)
        return vec4(v.x, v.y, v.z, (tm0.heading or 0.0) + 0.0)
    end
    -- (a mission's second part starts where the scene before it leaves everyone: the team's own place, as theirs)
    if s.firstRoot and not Mission.isZero(s.mission.teams[team + 1].start) then
        local tm = s.mission.teams[team + 1]
        local v = Mission.vec(tm.start)
        return vec4(v.x, v.y, v.z, (tm.heading or 0.0) + 0.0)
    end
    for _, ob in ipairs(Rules.objectivesFor(s, team)) do
        local d = s.mission[ob.kind][ob.i + 1]
        local p = d and d.pos
        -- (not a wide place's centre, which may float over the ground: found 2026-11-23, Wet Work's mansion team
        -- was put at the middle of its 50 m area, 15 m over the hillside, and its bot fell to its death, twice)
        local wide = ob.kind == 'locations' and (d and d.radius or 0) > START_WIDE
        -- (nor an object to destroy: found 2026-11-25, the Prison Break finale's pilot team opens on two hidden
        -- one-second rules to kill props on the Vinewood hills, and the player was started there, 2 km from the Velum)
        local prop = ob.kind == 'objects' and ob.logic == Mission.LOGIC.KILL
        if p and not Mission.isZero(p) and not wide and not prop then
            local v, h = s:placeOf(ob.kind, ob.i)
            return vec4(v.x + 3.0, v.y + 3.0, v.z, h)
        end
    end
    local tm = s.mission.teams[team + 1]
    local v = Mission.vec(tm.start)
    return vec4(v.x, v.y, v.z, (tm.heading or 0.0) + 0.0)
end

local DIFFICULTIES = { easy = true, normal = true, hard = true }

--- Where member number n (0-based) of a team stands at the start: side by side, 1.5 m apart, not on one spot
--- (teams often start at the same objective).
function Session.startPoint(s, team, n)
    local at = startPointOf(s, team)
    local side = math.rad(at.w + 90.0)
    return vec4(at.x + math.sin(-side) * 1.5 * n, at.y + math.cos(-side) * 1.5 * n, at.z, at.w)
end

--- Start mission `root` for these players. opts: difficulty. Returns session id or nil, why.
local function start(root, sources, opts)
    if opts and opts.difficulty and not DIFFICULTIES[opts.difficulty] then return nil, 'no such difficulty' end
    for _, src in ipairs(sources) do
        if not GetPlayerName(src) then return nil, ('no player %s'):format(tostring(src)) end
        if Player(src).state.pdProperty then return nil, 'inside a property' end
    end
    local s, why = Session.start(root, sources, opts)
    if not s then return nil, why end
    local onTeam = {}
    if s.phase == 'closed' then return nil, 'everyone left' end
    s:holdRules()
    for _, src in ipairs(sources) do
        local team = s.members[src] and s.members[src].team      -- (nil: dropped while the mission was being made)
        if team then
            TriggerClientEvent('pd_mission:client:begin', src, s.id, Session.startPoint(s, team, onTeam[team] or 0), s.attempt or 1)
            onTeam[team] = (onTeam[team] or 0) + 1
        end
    end
    -- Bots (server/bots.lua): opts.bots 'fill' (one on every team no player is on), a number, or { [team] = n }.
    -- With bots on, one also takes over the role of a player who leaves part-way.
    -- opts.botSeed: the crew's looks and names come from it (pd_heist: the leader's, so the board shows the same faces).
    s.botSeed = opts and tonumber(opts.botSeed) or nil
    -- opts.botAuto: a team of bots far from every player is simulated (server/bots.lua Bots.simulate).
    s.botAuto = opts and opts.botAuto == true or nil
    if opts and opts.watch then opts.bots = 'fill' end          -- (a watched run is the bots' alone)
    if opts and opts.bots then
        s.botFill = true
        local ok, err = pcall(Bots.fill, s, opts.bots)
        if not ok then s:log('the bots could not all be made: %s', tostring(err)) end
    end
    if s.phase == 'closed' then return nil, 'everyone left' end
    s:broadcast()
    return s.id
end

exports('start', start)

--- What bots can't do yet in each role of a mission (the planning board's warnings): per team (1-based)
--- { heli = true, plane = true, protect = true } or false.
exports('botWeakSpots', function(root)
    local m = Mission.load(root)
    return m and Bots.weakSpots(m) or nil
end)

--- The name and look bot n will have on a run started with `botSeed` (the planning board's portraits).
exports('botPreview', function(seed, n) return Bots.preview(seed, n) end)

--- How many bots a run has (pd_heist's cuts).
exports('botCount', function(sid)
    local s = Sessions[sid]
    local n = 0
    for _ in pairs(s and s.bots or {}) do n = n + 1 end
    return n
end)
--- What each player stands to get for this run (pd_heist): { [source] = amount }, on a retry's title card.
exports('setTakes', function(sid, takes)
    if Sessions[sid] then Sessions[sid].takes = takes end
end)

exports('inMission', function(src) return Sessions.bySource[src] ~= nil end)

--- What the client says killed it, as words for the log (it only describes: nothing is decided on it).
local function killedBy(k)
    if type(k) ~= 'table' then return 'unknown' end
    local who = k.self and 'themself' or k.player and ('player %s'):format(tostring(k.player))
                or k.mission and ('mission ped %s (model %s)'):format(tostring(k.mission), tostring(k.model))
                or k.model and ('a ped or vehicle of model %s'):format(tostring(k.model)) or 'nothing known'
    return ('%s, weapon %s'):format(who, tostring(k.weapon))
end

RegisterNetEvent('pd_mission:server:died', function(k)
    local s = sessionOf(source)
    if not s then return end
    s:log('player %d (%s) was killed by %s', source, GetPlayerName(source) or '?', killedBy(k))
    Lives.died(s, source)
end)

RegisterNetEvent('pd_mission:server:respawned', function()
    local s = sessionOf(source)
    if s then Lives.respawned(s, source) end
end)

RegisterNetEvent('pd_mission:server:arrived', function(attempt)
    local s = sessionOf(source)
    if s then s:arrived(source, tonumber(attempt)) end
end)

--- A member has seen a rule's scripted cutscene to its end.
RegisterNetEvent('pd_mission:server:cutsceneSeen', function(key)
    local s = sessionOf(source)
    if s then Rules.sceneSeen(s, source, key) end
end)

--- The first shot is on a member's screen (their midpoint broadcast: the vault opens on it).
RegisterNetEvent('pd_mission:server:cutsceneRolling', function(key)
    local s = sessionOf(source)
    if s then Rules.sceneRolling(s, source, key) end
end)

--- The hacker has opened the vault with the phone: the others' scene goes on.
RegisterNetEvent('pd_mission:server:cutsceneUnlocked', function(key)
    local s = sessionOf(source)
    if s then Rules.sceneUnlocked(s, source, key) end
end)

RegisterNetEvent('pd_mission:server:mask', function(wearing)
    local s = sessionOf(source)
    if s and s.members[source] then s.members[source].mask = wearing == true end
end)

-- A member's look as they came in, passed on to the crew: their cutscenes stand it in for them while they are too far
-- away for a game to have them (client/mocap.lua).
local LOOK_MAX = 20000              -- (about 2 KB as text)
RegisterNetEvent('pd_mission:server:look', function(look)
    local src = source
    local s = sessionOf(src)
    if not s or not s.members[src] or type(look) ~= 'table' or #json.encode(look) > LOOK_MAX then return end
    for member in pairs(s.members) do
        if member ~= src then TriggerClientEvent('pd_mission:client:look', member, src, look) end
    end
end)

RegisterNetEvent('pd_mission:server:chaseSpot', function(sid, token, at, forwards)
    local s = sessionOf(source)
    if s and s.id == sid and s.phase == 'running' then Chase.spot(s, source, token, at, forwards) end
end)

RegisterNetEvent('pd_mission:server:waveSpot', function(sid, token, at)
    local s = sessionOf(source)
    if s and s.id == sid and s.phase == 'running' then Waves.spot(s, source, token, at) end
end)

RegisterNetEvent('pd_mission:server:broken', function(i)
    local s = sessionOf(source)
    if s and s.phase == 'running' then Rules.broken(s, source, i) end
end)

-- A box was broken open: the first game to see it makes what falls out, once.
RegisterNetEvent('pd_mission:server:crate', function(i)
    local s = sessionOf(source)
    local d = s and s.phase == 'running' and math.type(i) == 'integer' and s.mission.objects[i + 1]
    if not d or not d.crate then return end
    s.crates = s.crates or {}
    if s.crates[i] then return end
    s.crates[i] = source
    s:log('box %d broken open', i)
    TriggerClientEvent('pd_mission:client:crate', source, i, s.id, s.attempt or 1)
end)

RegisterNetEvent('pd_mission:server:lockShot', function(i, bot)
    local s = sessionOf(source)
    if s and s.phase == 'running' then Rules.lockShot(s, source, i, tonumber(bot)) end
end)

RegisterNetEvent('pd_mission:server:botKit', function(id, what, gap)
    local s = sessionOf(source)
    if s and s.phase == 'running' and tonumber(id) then Bots.useKit(s, source, tonumber(id), what, gap) end
end)

-- A player's kit on a run (the wall, PLAN.md M3): what a fully stocked Online player carries, as the bots (server/
-- bots.lua KIT), used from the Interaction Menu's Inventory as in Online (pd_interaction). Kept per run, so a death
-- or a retry gives none back; nothing of it is the real world's.
local KIT_EVERY_MS = 1000
local function kitOf(s, src)
    s.kits = s.kits or {}
    s.kits[src] = s.kits[src] or Bots.newKit()
    return s.kits[src]
end

lib.callback.register('pd_mission:kit', function(src)
    local s = sessionOf(src)
    if not s or not s.members[src] or s.members[src].watch then return nil end
    return kitOf(s, src)
end)

RegisterNetEvent('pd_mission:server:useKit', function(what, i)
    local src = source
    local s = sessionOf(src)
    i = tonumber(i)
    if not s or s.phase ~= 'running' or not s.members[src] or s.members[src].watch or not Bots.KIT[what] or not i then return end
    local kit = kitOf(s, src)
    if not kit[what][i] or kit[what][i] <= 0 then return end
    local now = GetGameTimer()
    s.kitAt = s.kitAt or {}
    if (s.kitAt[src] or 0) > now then return end
    local ped = GetPlayerPed(src)
    if ped == 0 or GetEntityHealth(ped) <= 0 then return end
    s.kitAt[src] = now + KIT_EVERY_MS
    kit[what][i] = kit[what][i] - 1
    TriggerClientEvent('pd_mission:client:kitUsed', src, what, Bots.KIT[what][i][1])
end)

RegisterNetEvent('pd_mission:server:work', function(i, what, kind)
    local s = sessionOf(source)
    if s and s.phase == 'running' then Rules.work(s, source, i, what, kind) end
end)

RegisterNetEvent('pd_mission:server:cashHit', function(inBag)
    local s = sessionOf(source)
    if s and s.phase == 'running' then Cash.hit(s, source, inBag == true) end
end)

--- The hostages (server/crowd.lua): what a player does to them, a blow, a clip of one through, the alarm scene.
RegisterNetEvent('pd_mission:server:crowdThreat', function(threats, damage, hostile)
    local s = sessionOf(source)
    if s and s.phase == 'running' then Crowd.report(s, source, threats, damage, hostile) end
end)
RegisterNetEvent('pd_mission:server:crowdBeat', function(i, joint, react)
    local s = sessionOf(source)
    if s and s.phase == 'running' then Crowd.beat(s, source, i, joint, react) end
end)
RegisterNetEvent('pd_mission:server:crowdStep', function(i, n, what)
    local s = sessionOf(source)
    if s and s.phase == 'running' then Crowd.step(s, source, i, n, what) end
end)
RegisterNetEvent('pd_mission:server:crowdSeen', function(begun)
    local s = sessionOf(source)
    if s then Crowd.seen(s, source, begun == true) end
end)
RegisterNetEvent('pd_mission:server:crowdRing', function()
    local s = sessionOf(source)
    if s and s.phase == 'running' then Crowd.ring(s) end
end)
RegisterNetEvent('pd_mission:server:endLoaded', function()
    local s = sessionOf(source)
    if s then s:endLoaded(source) end
end)

RegisterNetEvent('pd_mission:server:endSeen', function()
    local s = sessionOf(source)
    if s then s:sawEnd(source) end
end)

RegisterNetEvent('pd_mission:server:wallSeen', function()
    local s = sessionOf(source)
    if s then s:sawWall(source) end
end)

--- For pd_heist: this member gets no results screen (their progress couldn't be read).
exports('noWall', function(src)
    local s = sessionOf(src)
    if s then s:sawWall(src) end
end)

RegisterNetEvent('pd_mission:server:mocapLoaded', function(key)
    local s = sessionOf(source)
    if s and type(key) == 'string' then Rules.mocapLoaded(s, source, key) end
end)

RegisterNetEvent('pd_mission:server:mocapSeen', function(key)
    local s = sessionOf(source)
    if s and type(key) == 'string' then Rules.mocapSeen(s, source, key) end
end)

RegisterNetEvent('pd_mission:server:dialogueNear', function(i)
    local s = sessionOf(source)
    if s and s.phase == 'running' then Rules.dialogueNear(s, source, i) end
end)

--- A navigator's arrow (client/trackify.lua): to the players of the other teams; the one who drives them shows it.
RegisterNetEvent('pd_mission:server:arrow', function(dir)
    local s, src = sessionOf(source), source
    local info = s and s.phase == 'running' and s.members[src]
    if not info or type(dir) ~= 'number' or dir < 1 or dir > 4 then return end
    for who, m in pairs(s.members) do
        if m.team ~= info.team and not m.watch then TriggerClientEvent('pd_mission:client:arrow', who, src, dir) end
    end
end)

--- Where one of the crew is, for somebody about to watch them (client/spectate.lua).
RegisterNetEvent('pd_mission:server:spectateAt', function(id)
    local s = sessionOf(source)
    if not s or s.phase ~= 'running' or type(id) ~= 'number' then return end
    local ped = s.bots and s.bots[id] and s.bots[id].ped or s.members[id] and GetPlayerPed(id) or 0
    if ped == 0 or not DoesEntityExist(ped) then return end
    local at = GetEntityCoords(ped)
    TriggerClientEvent('pd_mission:client:spectateAt', source, id, at.x, at.y, at.z)
end)

RegisterNetEvent('pd_mission:server:hack', function(what, arg)
    local s = sessionOf(source)
    if not s or s.phase ~= 'running' then return end
    if what == 'begin' then Rules.hackBegin(s, source, arg) else Rules.hackEnd(s, source, what == 'pass') end
end)

-- A member provoked one of the mission's wary peds (client/peds.lua): the alarm goes up around it (Session
-- raiseAlarm), and those it reaches are enemies for everyone from now on.
RegisterNetEvent('pd_mission:server:aggro', function(idx)
    local s = sessionOf(source)
    if not (s and s.phase == 'running') then return end
    local e = s.ents.peds[tonumber(idx)]
    if not e or not DoesEntityExist(e) then return end
    -- (only near the member: a client can't set off peds across the map)
    local me = GetPlayerPed(source)
    if me == 0 or #(GetEntityCoords(me) - GetEntityCoords(e)) > 150.0 then return end
    s:raiseAlarm(GetEntityCoords(e), GetPlayerName(source) or tostring(source))
end)

-- A mission ped that watches for the crew noticed something (client/spook.lua: the game that owns it, or the player it
-- noticed). A noise or a touch sends it to look first, as theirs.
RegisterNetEvent('pd_mission:server:spook', function(idx, why, by)
    local s = sessionOf(source)
    local i = tonumber(idx)
    if not (s and s.phase == 'running') or not i or type(why) ~= 'string' or #why > 16 then return end
    local e = s.ents.peds[i]
    if not e or not DoesEntityExist(e) or Entity(e).state.pdAggro then return end
    local me = GetPlayerPed(source)
    local owns = NetworkGetEntityOwner(e) == source
    if me == 0 or (not owns and #(GetEntityCoords(me) - GetEntityCoords(e)) > 350.0) then return end
    -- (who gave it away: only the owner may name another)
    by = tonumber(by)
    if not owns then by = source elseif by and not (s.members[by] or s.bots and s.bots[by]) then by = nil end
    local d = s.mission.peds[i + 1]
    if (why == 'heard' or why == 'touch') and not (d.brain and d.brain.stayOnAggro) and GetVehiclePedIsIn(e, false) == 0 then
        if not Entity(e).state.pdHunt then Entity(e).state:set('pdHunt', { id = GetGameTimer(), by = by }, true) end
        return
    end
    Spook.noticed(s, i, why, by)
end)

RegisterNetEvent('pd_mission:server:retry', function(again)
    local s = sessionOf(source)
    if s then s:retry(source, again == true) end
end)

RegisterNetEvent('pd_mission:server:leave', function()
    local s = sessionOf(source)
    if s then s:removeMember(source, 'left') end
end)

AddEventHandler('playerDropped', function()
    local s = sessionOf(source)
    if s then s:removeMember(source, 'dropped') end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for id, s in pairs(Sessions) do
        if type(id) == 'number' then s:close('resource stopped') end
    end
end)

-- ---- dev hooks (console, devexec, pd_core's test menu) ---------------------------------------------------------

exports('devState', function(src)
    local s = src and sessionOf(src)
    if not s then return nil end
    local snap = s:snapshot(src)
    snap.bucket, snap.name, snap.rules = s.bucket, s.mission.name, {}
    for t, r in pairs(s.rule) do snap.rules[tostring(t)] = r end
    return snap
end)

--- The lives each team of a mission starts with at a difficulty (-1: unlimited), and whose deaths count.
exports('devCrowd', function(src, fear)
    local s = sessionOf(src)
    if s and fear then Crowd.devFear(s, fear) end
    return s and Crowd.dev(s) or nil
end)
exports('devChase', function(src)
    local s = sessionOf(src)
    return s and Chase.dev(s) or nil
end)
exports('devLives', function(root, difficulty)
    local m = Mission.load(root)
    if not m then return nil end
    local s = { mission = m, difficulty = difficulty or 'normal', rule = {} }
    local out = {}
    for t = 0, m.teamCount - 1 do
        s.rule[t] = 0
        out[#out + 1] = Lives.forTeam(s, t)
    end
    return { mode = m.livesMode, lives = out }
end)

--- Pass the current rule of the player's team, or of `team` (a team nobody is on can only be moved this way).
exports('devSkip', function(src, team)
    local s = sessionOf(src)
    if not s then return false end
    s.hackedBy = s.hackedBy or src                -- (a skipped phone hack was this player's)
    Rules.skip(s, tonumber(team) or s.members[src].team)
    return true
end)

--- Dev: a run played by bots alone, `src` watching (client/watch.lua). Returns the run's id.
exports('devWatch', function(src, root, difficulty, auto)
    -- (auto: Bots.simulate on: the watcher is no player, so every team counts as far from one: all simulated)
    local id, why = start(root, { tonumber(src) }, { difficulty = difficulty, watch = true, botAuto = auto == true })
    return id, why
end)

--- Dev: a watched run's journal (its log lines with times, and how it ended), kept after it closes.
exports('devJournal', function(sid) return Journal[tonumber(sid)] end)

--- Dev: a run by its id (the watched runs' driver, tools/heist/drive.py botrun).
exports('devRun', function(sid)
    local s = Sessions[tonumber(sid)]
    if not s then return nil end
    local rules = {}
    for t, r in pairs(s.rule or {}) do rules[tostring(t)] = r end
    local drops, held = {}, {}
    for t, r in pairs(s.rule or {}) do drops[tostring(t)] = Rules.drop(s, t, r) end
    for _, group in ipairs({ { 'peds', s.collected }, { 'objects', s.carried } }) do
        for i, who in pairs(group[2]) do
            local e = s:entity(group[1], i)
            local p = e and GetEntityCoords(e)
            held[#held + 1] = { kind = group[1], i = i, by = who, pos = p and { math.floor(p.x * 10) / 10, math.floor(p.y * 10) / 10, math.floor(p.z * 10) / 10 } }
        end
    end
    return { phase = s.phase, reason = s.reason, rules = rules, bots = Bots.dev(s), hack = s.hack and s.hack.state,
             checkpoint = s.checkpoint or 0, aggro = s.aggro == true, drops = drops, held = held }
end)

--- The mission peds' brain states (server/brain.lua): by the player's run, or by a run id ({ sid = n }).
exports('devBrain', function(src)
    local s = type(src) == 'table' and Sessions[tonumber(src.sid)] or sessionOf(src)
    if not s then return nil end
    local out = Brain.dev(s)
    for i, b in pairs(out) do
        local e = s:entity('peds', tonumber(i))
        local p = e and GetEntityCoords(e)
        b.pos = p and { math.floor(p.x), math.floor(p.y), math.floor(p.z) } or nil
        b.vehicle = e and GetVehiclePedIsIn(e, false) ~= 0 or nil
    end
    return out
end)

--- The run's bots as the brain sees them (server/bots.lua Bots.dev).
exports('devBots', function(src)
    local s = sessionOf(src)
    return s and Bots.dev(s) or nil
end)

--- Add a bot to the player's run, on `team`, beside the player.
exports('devAddBot', function(src, team)
    local s = sessionOf(src)
    if not s then return false end
    local ped = GetPlayerPed(src)
    local b = Bots.add(s, tonumber(team) or 0, vec4(GetEntityCoords(ped) + vector3(1.5, 1.5, 0.0), GetEntityHeading(ped)))
    s.botFill = true
    return b and b.id
end)

exports('devEnd', function(src)
    local s = sessionOf(src)
    if not s then return false end
    s:close('ended by dev')
    return true
end)

RegisterCommand('pd_mission', function(source, args)
    if source ~= 0 then return end
    local cmd, src = args[1], tonumber(args[2])
    if cmd == 'watch' and src and args[3] then
        local id, why = start(args[3], { src }, { difficulty = args[4], watch = true })
        print(id and ('[pd_mission] watched run #%d started'):format(id) or ('[pd_mission] could not start: %s'):format(tostring(why)))
        return
    end
    if cmd == 'start' and src and args[3] then
        local bots = args[5] == 'fill' and 'fill' or tonumber(args[5])
        local id, why = start(args[3], { src }, { difficulty = args[4], bots = bots })
        print(id and ('[pd_mission] session %d started'):format(id) or ('[pd_mission] refused: ' .. tostring(why)))
    elseif cmd == 'skip' and src then
        print('[pd_mission] skip: ' .. tostring(exports.pd_mission:devSkip(src, args[3])))
    elseif cmd == 'end' and src then
        print('[pd_mission] end: ' .. tostring(exports.pd_mission:devEnd(src)))
    else
        print('[pd_mission] usage: pd_mission start <player> <root id> [easy|normal|hard] [fill|<bots>] | skip <player> [team] | end <player>')
    end
end, true)
