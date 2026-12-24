-- Bots: crew members the server plays (Joe's decision: a bot can fill any role, so a heist works alone or with any
-- number of players). A bot is a freemode ped the server makes in the run's bucket, on a team like a player:
--   - It counts as crew in every rule check: being somewhere, sitting in the car, a mask on, collecting a ped,
--     carrying an object, working at a minigame, the phone hack (Session:actors, server/rules.lua).
--   - The brain is here, on the server, twice a second: it reads the bot's team's current rule (the same rule tables
--     the players follow), picks the objective it takes on (shared with the team's other bots), and turns it into an
--     intent: move, follow, enter, drive, ride, park, shoot, fight, crowd, work, photo, hack, mask, idle. The intent
--     is the ped's state bag pdBotIntent, numbered (seq).
--   - The body is client/bots.lua, on whichever client owns the ped (natives that change a ped only stick there):
--     it turns the intent into GTA tasks, fights what threatens the crew, and re-applies it all when ownership moves.
--     The server names a host for each bot (the nearest player, state bag pdBotHost), whose client asks for control.
--   - What players do with their own input the server does for a bot from what it sees: the mask goes on after the
--     animation, a minigame is finished after a person's time at it, the hack after a person's time at the boards.
--   - A bot's death costs the team a life as a player's does (their lives rules); with one left it comes back near
--     the crew after RESPAWN_MS.
-- Ours, not Rockstar's (Online has no bots): kept in the shape of their rules so a mission plays as they made it.

Bots = {}

local L = Mission.LOGIC
local BRAIN_MS = 500
local RESPAWN_MS = 8000
-- A bot and the vehicle it uses stay relevant to every player wherever they are (the crew splits up across the map
-- in their finales): its owner keeps simulating it, with collision loaded around it (client/bots.lua). Found
-- 2026-11-21: at the 2 km of the other mission entities, a bot 4 km from the only player had no owner and stood.
local CULL_RADIUS = 12000.0
local MODELS = { m = joaat('mp_m_freemode_01'), f = joaat('mp_f_freemode_01') }
local WEAPONS = { joaat('WEAPON_CARBINERIFLE'), joaat('WEAPON_SMG'), joaat('WEAPON_PISTOL') }
-- Rockstar's own heist outfits (mp_outfit_data.sch, OUTFIT_HEIST_STREET_COMBAT_0 / _1 / _2; the female _1 and _2
-- take DLC items, left out): component -> { drawable, texture }.
local OUTFITS = {
    m = {
        { [1] = { 0, 0 }, [3] = { 4, 0 }, [4] = { 9, 14 }, [6] = { 1, 4 }, [7] = { 0, 0 }, [8] = { 0, 2 }, [9] = { 0, 0 }, [10] = { 0, 0 }, [11] = { 3, 10 } },
        { [1] = { 0, 0 }, [3] = { 0, 0 }, [4] = { 9, 0 }, [6] = { 12, 3 }, [7] = { 0, 0 }, [8] = { 15, 0 }, [9] = { 0, 0 }, [10] = { 0, 0 }, [11] = { 0, 1 } },
        { [1] = { 0, 0 }, [3] = { 0, 0 }, [4] = { 9, 1 }, [6] = { 12, 14 }, [7] = { 0, 0 }, [8] = { 0, 1 }, [9] = { 0, 0 }, [10] = { 0, 0 }, [11] = { 7, 13 } },
    },
    f = {
        { [1] = { 0, 0 }, [3] = { 3, 0 }, [4] = { 11, 10 }, [6] = { 3, 8 }, [7] = { 0, 0 }, [8] = { 3, 0 }, [9] = { 0, 0 }, [10] = { 0, 0 }, [11] = { 3, 4 } },
    },
}
local HAIR = { m = { 1, 2, 3, 4, 5, 8, 10, 11, 12, 13 }, f = { 1, 2, 3, 4, 5, 7, 9, 11, 13, 14 } }
local NAMES = { 'Crew 1', 'Crew 2', 'Crew 3', 'Crew 4', 'Crew 5', 'Crew 6', 'Crew 7', 'Crew 8' }

-- How long a bot takes at what a player does with their own input (ms; a seeded value between the two).
local TIME = {
    mask = 2500,
    DRILLING = { 30000, 44000 },          -- their drill run at full power through the four pins took 26.5 s (tested)
    CASH_GRAB = { 950, 1250 },            -- (a pile: 45 to a trolley, 1.07 s each at the pace nobody taps at)
    HACK_COMPUTER = { 24000, 36000 },     -- (8 s to set the laptop up, then the eight letters)
    HACK_COMPUTER2 = { 16000, 26000 },
    work = { 11000, 15000 },              -- the holds that stand in for the other minigames (10 s for a player)
    photo = 3000,
    hack = { easy = { 25000, 40000 }, normal = { 35000, 55000 }, hard = { 45000, 70000 } },
}
local WORK_RANGE = 2.6                    -- at the object (a player's hold: 2 m; the drill's start: in front of it)
local PHOTO_RANGE = 20.0
local SWIPE_AFTER = 700                   -- its keycard, this long after the first (they have 2.2 s: Rules.swipe)
local LIFT_RANGE = 120.0                  -- a destination further than this: get a lift (a player's vehicle, a run's vehicle)
local DRIVE_ARRIVE = 4.0
local DROP_STOP = 0.6                       -- a drop-off smaller than DRIVE_ARRIVE: driven to within this share of its radius
local WALK_RANGE = 80.0                   -- nearer than this from a parked car: on foot
local CARGOBOB = { [joaat('cargobob')] = true, [joaat('cargobob2')] = true, [joaat('cargobob3')] = true, [joaat('cargobob4')] = true }

local function rand(b, lo, hi)
    b.rng = (b.rng * 1103515245 + 12345) % 2147483648
    return lo + (b.rng % 100000) / 100000 * (hi - lo)
end

local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local function plain(v) return { v.x + 0.0, v.y + 0.0, v.z + 0.0 } end
local function netOf(e) return e and e ~= 0 and DoesEntityExist(e) and NetworkGetNetworkIdFromEntity(e) or nil end
local function alive(ped) return ped and ped ~= 0 and DoesEntityExist(ped) and GetEntityHealth(ped) > 0 end
--- Are all the team's keycard readers taken, by bots alone, and each long enough at its own to be ready?
local function botsReady(s, team)
    for _, ob in ipairs(Rules.objectivesFor(s, team)) do
        local data = ob.kind == 'objects' and s.mission.objects[ob.i + 1]
        if data and data.minigame == 'HUMANE_LABS_SYNC' and not ob.done then
            local holder = s.workBy and s.workBy['objects' .. ob.i]
            local o = holder and holder < 0 and s.bots[holder]
            if not o and #s:actors(team) > 1 then return false end
            if o and not (o.work and GetGameTimer() - o.work.at >= 3000) then return false end
        end
    end
    return true
end

local stopWork                            -- (below)

-- ---- who is on the run ----------------------------------------------------------------------------------------

--- The players on the run who are on their feet: { src, ped, team, veh }.
local function humans(s)
    local out = {}
    for src, info in pairs(s.members) do
        local ped = GetPlayerPed(src)
        if not info.dead and not info.watch and alive(ped) then
            out[#out + 1] = { src = src, ped = ped, team = info.team, veh = GetVehiclePedIsIn(ped, false) }
        end
    end
    return out
end

local OTHER_TEAM_NEAR = 300.0          -- a bot with nothing to do goes with another team's player only this near

--- Is this player flying (in a plane or helicopter)? Another team's aircraft is theirs: a bot isn't put in it, as a
--- respawn beside them or a follower caught up (found 2026-11-25: the Prison Break finale's Crew 3, the Buzzard's
--- pilot, died, came back seated in the pilot's Velum and filled its last seat, and Rashkovsky was put off it).
local function aloft(h)
    local vt = h.veh ~= 0 and GetVehicleType(h.veh)
    return vt == 'plane' or vt == 'heli'
end

local function nearestHuman(s, pos, team)
    local best, bestD
    for _, h in ipairs(humans(s)) do
        if not team or h.team == team then
            local d = #(GetEntityCoords(h.ped) - pos)
            if not bestD or d < bestD then best, bestD = h, d end
        end
    end
    return best, bestD
end

local function humanNear(s, e, range)
    local p = GetEntityCoords(e)
    for _, h in ipairs(humans(s)) do
        if h.veh == 0 and #(GetEntityCoords(h.ped) - p) <= range then return true end
    end
    return false
end

local function playersIn(s, veh)
    for _, h in ipairs(humans(s)) do
        if h.veh == veh then return true end
    end
    return false
end

-- ---- seats ----------------------------------------------------------------------------------------------------
-- How many a vehicle seats only a game knows: the one that first owns it says so (state bag pdSeats, client/peds.lua).

local SEATS_UNKNOWN = 4

local function seatsOf(e) return tonumber(Entity(e).state.pdSeats) or SEATS_UNKNOWN end

--- Is there a seat for one more? Someone dead in one isn't in the way (they are pulled out).
local function hasRoom(e)
    for seat = -1, seatsOf(e) - 2 do
        local p = GetPedInVehicleSeat(e, seat)
        if not p or p == 0 or not alive(p) then return true end
    end
    return false
end

--- Is there a seat for this bot, those of the people somebody aboard (or on the way in) brings along kept for them?
local function roomFor(s, e, b)
    local free = 0
    for seat = -1, seatsOf(e) - 2 do
        local p = GetPedInVehicleSeat(e, seat)
        if not p or p == 0 or not alive(p) then free = free + 1 end
    end
    for i, who in pairs(s.collected or {}) do
        local ped, by = s:entity('peds', i), s:actorPed(who)
        local bot = s.bots and s.bots[who]
        local coming = bot and bot.intent and bot.intent.act == 'enter' and bot.intent.veh == NetworkGetNetworkIdFromEntity(e)
        if ped and alive(ped) and by ~= 0 and who ~= b.id and GetVehiclePedIsIn(ped, false) ~= e
           and (coming or GetVehiclePedIsIn(by, false) == e) then
            free = free - 1
        end
    end
    -- One on its way in has its seat (found 2026-12-24: three bots went for the convoy truck's one free seat). Of
    -- those already on their way, the first by number.
    local net = NetworkGetNetworkIdFromEntity(e)
    local function comes(o) return o.intent and o.intent.act == 'enter' and o.intent.veh == net end
    for _, o in pairs(s.bots or {}) do
        if o ~= b and not o.dead and comes(o) and GetVehiclePedIsIn(o.ped, false) ~= e and (not comes(b) or o.n < b.n) then
            free = free - 1
        end
    end
    return free > 0
end

--- Who drives it, or 0: nobody, a body at the wheel, or somebody who isn't of the crew (the prison bus's own driver).
local function driverOf(s, e)
    local p = GetPedInVehicleSeat(e, -1)
    if not p or p == 0 or not alive(p) then return 0 end
    if IsPedAPlayer(p) or Entity(p).state.pdBot then return p end
    -- (one of the mission's that is with us, driving us: left at it)
    local info = Entity(p).state.pdMission
    local d = info and info.kind == 'peds' and s.mission.peds[info.i + 1]
    for t = 1, s.mission.teamCount do
        if d and d.relation and d.relation[t] == Mission.RELATION.LIKE then return p end
    end
    return 0
end

-- ---- making them ----------------------------------------------------------------------------------------------

local function look(b)
    local outfits = OUTFITS[b.sex]
    local hairs = HAIR[b.sex]
    return { sex = b.sex, outfit = outfits[math.floor(rand(b, 1, #outfits + 0.999))],
             shape = { math.floor(rand(b, 0, 45.99)), math.floor(rand(b, 0, 45.99)) },
             skin = { math.floor(rand(b, 0, 45.99)), math.floor(rand(b, 0, 45.99)) },
             mix = math.floor(rand(b, 20, 80)) / 100, hair = hairs[math.floor(rand(b, 1, #hairs + 0.999))],
             hairColour = math.floor(rand(b, 0, 12.99)), mask = b.mask == true }
end

local function waitFor(e)
    local t = GetGameTimer()
    while not DoesEntityExist(e) and GetGameTimer() - t < 3000 do Wait(0) end
    return DoesEntityExist(e)
end

-- ---- what they carry ---------------------------------------------------------------------------------------------

-- A bot carries what a fully stocked Online player carries, and uses it as a player does from the weapon wheel, in a
-- fight too (client/bots.lua kit()): body armour, ten of each of the five kinds, worth 20/40/60/80/100 % of full
-- armour (net_common_functions.sch, the wheel's armour; ten a kind at most, Transition_Common.sch), and snacks for
-- health (MP_globals_ambience_definitions.sch INV_*_MAX and INV_*_HEALTH: P's & Q's 30 of 10, EgoChaser 15 of 20,
-- Meteorite 5 of 50, eCola and Sprunk 10 of 35). It lasts the run: a death or a retry gives none of it back, and a
-- bot comes back from a death with no armour on, as a player does. Each kind: { worth, how many }.
local KIT = {
    armour = { { 20, 10 }, { 40, 10 }, { 60, 10 }, { 80, 10 }, { 100, 10 } },
    food = { { 10, 30 }, { 20, 15 }, { 50, 5 }, { 35, 10 }, { 35, 10 } },
}

local function newKit()
    local k = {}
    for what, items in pairs(KIT) do
        k[what] = {}
        for i, it in ipairs(items) do k[what][i] = it[2] end
    end
    return k
end
Bots.KIT, Bots.newKit = KIT, newKit         -- (a player on a run carries the same: server/main.lua useKit)

--- How many items of each are left (the ped's state bag pdBotKit: its body asks only while there are some).
local function kitLeft(b)
    local out = {}
    for what, counts in pairs(b.kit or {}) do
        local n = 0
        for _, c in ipairs(counts) do n = n + c end
        out[what] = n
    end
    return out
end

--- The item a player takes for a gap of `gap`: the smallest that fills it, else the biggest there is.
local function kitPick(b, what, gap)
    local best
    for i, it in ipairs(KIT[what]) do
        if b.kit[what][i] > 0 then
            local v, bv = it[1], best and KIT[what][best][1]
            if not best or (v >= gap and (bv < gap or v < bv)) or (v < gap and bv < gap and v > bv) then best = i end
        end
    end
    return best
end

local function useKit(b, what, gap)
    local i = b.kit and KIT[what] and kitPick(b, what, gap)
    if not i then return nil end
    b.kit[what][i] = b.kit[what][i] - 1
    if b.ped and DoesEntityExist(b.ped) then Entity(b.ped).state:set('pdBotKit', kitLeft(b), true) end
    return KIT[what][i][1]
end

--- A bot's body asks to use an item (client/bots.lua kit()): only the client that owns its ped, for a bot alive.
function Bots.useKit(s, src, id, what, gap)
    local b = s.bots and s.bots[id]
    gap = tonumber(gap) or 0
    if not b or b.dead or not alive(b.ped) or not KIT[what] or gap <= 0 then return end
    if NetworkGetEntityOwner(b.ped) ~= src then return end
    local worth = useKit(b, what, gap)
    if not worth then return end
    local left = kitLeft(b)
    s:log('bot %d used %s worth %d (%d armour, %d food left)', b.id, what, worth, left.armour or 0, left.food or 0)
    TriggerClientEvent('pd_mission:client:botKit', src, NetworkGetNetworkIdFromEntity(b.ped), what, worth)
end

--- The bot's ped, made at `at` (vec4), in the run's bucket.
function Bots.spawn(s, b, at)
    if b.ped and DoesEntityExist(b.ped) then DeleteEntity(b.ped) end
    b.ped, b.dead, b.seenAlive, b.work, b.maskAt, b.workAt, b.photoAt, b.hackAt = nil, nil, nil, nil, nil, nil, nil, nil
    b.host = nil                          -- (written on the ped when it changes: this is a new ped)
    local attempt = s.attempt or 1
    b.making = (b.making or 0) + 1
    local mine = b.making
    local ped = CreatePed(4, MODELS[b.sex], at.x + 0.0, at.y + 0.0, at.z + 0.0, (at.w or 0.0) + 0.0, true, true)
    if not ped or ped == 0 or not waitFor(ped) then
        s:log('could not make bot %d', b.id)
        if ped and ped ~= 0 then SetTimeout(10000, function() if DoesEntityExist(ped) and b.ped ~= ped then DeleteEntity(ped) end end) end
        -- (its team would have nobody: again, until it is there)
        SetTimeout(3000, function()
            if not s:stale(attempt) and s.bots and s.bots[b.id] == b and b.making == mine and not b.ped then Bots.spawn(s, b, at) end
        end)
        return
    end
    -- (the run closed or started again meanwhile, or this bot is being made anew)
    if s:stale(attempt) or b.making ~= mine then DeleteEntity(ped) return end
    SetEntityRoutingBucket(ped, s.bucket)
    SetEntityOrphanMode(ped, 2)
    SetEntityDistanceCullingRadius(ped, CULL_RADIUS)
    for _, w in ipairs(WEAPONS) do GiveWeaponToPed(ped, w, 9999, false, false) end     -- (holstered: client/bots.lua)
    for _, k in ipairs(s.mission.teams[b.team + 1].kit or {}) do                        -- (its mission's parachute, as the team's)
        if type(k) == 'table' and k.weapon == 'GADGET_PARACHUTE' then GiveWeaponToPed(ped, joaat(k.weapon), 1, false, false) end
    end
    b.ped, b.bornAt = ped, GetGameTimer()
    b.look = b.look or look(b)
    b.look.mask = b.mask == true
    Entity(ped).state:set('pdMission', { sid = s.id, kind = 'bots', i = b.id }, true)
    Entity(ped).state:set('pdBot', { sid = s.id, id = b.id, team = b.team, name = b.name, look = b.look,
                                     difficulty = s.difficulty }, true)
    Entity(ped).state:set('pdBotKit', kitLeft(b), true)
    b.intentKey = nil
    s:broadcast()
end

--- A new bot on `team`, standing at `at` (vec4). Returns it.
--- Bot n's seed, sex, name and look: from the run's seed (the leader's, pd_heist) or its id.
local function made(seed, n)
    local b = { n = n, name = NAMES[n] or ('Crew %d'):format(n), rng = (math.floor(seed) % 1000003 * 7919 + n * 104729) % 2147483648 }
    b.sex = rand(b, 0, 1) < 0.25 and 'f' or 'm'
    b.look = look(b)
    b.kit = newKit()
    return b
end

function Bots.preview(seed, n)
    local b = made(tonumber(seed) or 0, n)
    return { name = b.name, look = b.look }
end

function Bots.add(s, team, at)
    s.bots = s.bots or {}
    s.botCount = (s.botCount or 0) + 1
    local n = s.botCount
    local b = made(s.botSeed or s.id, n)
    b.id, b.team, b.seq = -n, team, 0
    s.bots[b.id] = b                      -- on the team from now on (Session:teamPlayed), before the ped exists
    Bots.spawn(s, b, at)
    s:log('bot %d (%s) joins team %d', b.id, b.name, team)
    return b
end

--- Bots for the run. `want`: 'fill' (each team up to its crew size), a number (that many more, on the teams
--- with the fewest), or { [team] = count }.
function Bots.fill(s, want)
    if not want then return end
    local count = {}
    for t = 0, s.mission.teamCount - 1 do count[t] = #s:teamMembers(t) end
    local plan = {}
    if want == 'fill' or want == true then
        -- Every team up to its crew size in their file (iNumPlayersPerTeam: the Fleeca setups two on one team, the
        -- finale one on each; the later heists four), at least one each.
        local per = s.mission.players and s.mission.players.perTeam or {}
        for t = 0, s.mission.teamCount - 1 do
            for _ = count[t] + 1, math.max(per[t + 1] or 1, 1) do plan[#plan + 1] = t end
        end
    elseif type(want) == 'number' then
        for _ = 1, math.min(want, 8) do
            local best
            for t = 0, s.mission.teamCount - 1 do
                if not best or count[t] < count[best] then best = t end
            end
            count[best] = count[best] + 1
            plan[#plan + 1] = best
        end
    elseif type(want) == 'table' then
        for t, c in pairs(want) do
            t = tonumber(t)
            if t and t >= 0 and t < s.mission.teamCount then
                for _ = 1, math.min(tonumber(c) or 0, 4) do plan[#plan + 1] = t end
            end
        end
    end
    local onTeam = {}
    for t = 0, s.mission.teamCount - 1 do onTeam[t] = #s:teamMembers(t) end
    for _, t in ipairs(plan) do
        Bots.add(s, t, Session.startPoint(s, t, onTeam[t]))
        onTeam[t] = onTeam[t] + 1
    end
end

--- Where a bot comes back after dying: behind the nearest player of the run (the body seats it in their vehicle
--- or stands it on the ground); with no player near, by one of the crew's bots on foot close by, or where it fell, as a
--- player does (found 2026-12-24: put back at the Pacific Standard's door each time, the crew gone on, one bot fought the
--- police behind them alone and used up its lives); else at its team's start. Second answer: the aircraft it is seated in, when that player
--- flies one with a seat free (behind it, in the air, it fell to its death). It is made to the side of that aircraft,
--- clear of the rotor (found 2026-12-23: 2 m over a Maverick the blades killed it).
local ROTOR_CLEAR = 12.0
local CREW_NEAR, FAR_PLAYER = 150.0, 300.0
local WRECK_CLEAR = 8.0              -- (one that died in a car: beside it, not in its wreck)
local function byCrew(s, b, fell, own)
    local best, bestD
    for _, o in pairs(s.bots or {}) do
        -- (one still on its own rule or before it: further on, it would have to come back through what killed it)
        if o ~= b and (s.rule[o.team] or 0) <= (s.rule[b.team] or 0) and not o.dead and alive(o.ped) and GetVehiclePedIsIn(o.ped, false) == 0 and GetEntityVelocity(o.ped).z > -4.0 then
            local d = #(GetEntityCoords(o.ped) - fell)
            if d < CREW_NEAR and (not bestD or d < bestD) then best, bestD = o.ped, d end
        end
    end
    local p = best and GetEntityCoords(best) or fell
    if not best and own then
        local r = math.rad(own)
        p = vector3(p.x + math.cos(r) * WRECK_CLEAR, p.y + math.sin(r) * WRECK_CLEAR, p.z)
    end
    return vec4(p.x, p.y, p.z, best and GetEntityHeading(best) or 0.0)
end

local function respawnPoint(s, b, near, fell, own)
    local h = nearestHuman(s, near or vector3(0.0, 0.0, 0.0))
    if h and h.team ~= b.team and aloft(h) then h = nearestHuman(s, near or vector3(0.0, 0.0, 0.0), b.team) end
    if h and aloft(h) and not hasRoom(h.veh) or h and h.veh == 0 and GetEntityVelocity(h.ped).z < -4.0 then h = nil end      -- (or falling)
    if fell and (not h or h.team ~= b.team and not aloft(h) and #(GetEntityCoords(h.ped) - fell) > FAR_PLAYER) then return byCrew(s, b, fell, own) end
    if h then
        local p, heading = GetEntityCoords(h.ped), GetEntityHeading(h.ped)
        local r = math.rad(heading)
        if aloft(h) then
            return vec4(p.x + math.cos(r) * ROTOR_CLEAR, p.y + math.sin(r) * ROTOR_CLEAR, p.z + 1.0, heading), h.veh
        end
        return vec4(p.x + math.sin(r) * 6.0, p.y - math.cos(r) * 6.0, p.z, heading)
    end
    return Session.startPoint(s, b.team, 0)
end

function Bots.died(s, b, why)
    if b.dead then return end
    b.deadAt = GetGameTimer()
    local at = b.ped and DoesEntityExist(b.ped) and GetEntityCoords(b.ped)
    -- (where it can stand again: not up in the air nor in the sea)
    local own = at and GetVehiclePedIsIn(b.ped, false) or 0
    local fell = at and at.z > 1.0 and GetEntityVelocity(b.ped).z > -4.0
                 and (own == 0 or GetVehicleType(own) == 'automobile' or GetVehicleType(own) == 'bike') and at or nil
    local facing = own ~= 0 and GetEntityHeading(own) or nil
    -- What killed it, for the log (as a player's death says: client/main.lua killer()).
    local by, how = 0, 0
    if b.ped and DoesEntityExist(b.ped) then by, how = GetPedSourceOfDeath(b.ped), GetPedCauseOfDeath(b.ped) end
    local who = why or 'nothing known'
    if not why and by ~= 0 and DoesEntityExist(by) then
        local info = Entity(by).state.pdMission
        who = IsPedAPlayer(by) and 'a player' or info and ('mission %s %s'):format(info.kind, tostring(info.i))
              or ('model %d (type %d)'):format(GetEntityModel(by), GetEntityType(by))
    end
    s:log('bot %d (%s) died at %s: killed by %s, weapon %d', b.id, b.name, at and ('%.0f,%.0f,%.0f'):format(at.x, at.y, at.z) or '?', who, how)
    stopWork(s, b)
    Lives.died(s, b.id)                                -- a life, as a player's death (or the run fails); sets b.dead
    b.dead = true
    if s.phase ~= 'running' then return end
    local attempt = s.attempt or 1
    SetTimeout(RESPAWN_MS, function()
        if s.phase == 'running' and (s.attempt or 1) == attempt and s.bots and s.bots[b.id] == b and b.dead then
            local where, inVeh = respawnPoint(s, b, at, fell, facing)
            b.bornIn = inVeh
            Bots.spawn(s, b, where)
            if inVeh and b.ped then Bots.seat(b.ped, inVeh) end
            Lives.respawned(s, b.id)
        end
    end)
end

--- A retry: every bot back on its feet at its team's restart place (`places[team]`, as the players get).
function Bots.restart(s, places)
    local n = {}
    -- (nothing of the attempt before: its clocks, its simulation, its stand-in cars)
    s.sim, s.holdFireAt, s.noSeat, s.crewCarLost, s.crewCarAt, s.landed = nil, nil, nil, nil, nil, nil
    for t, e in pairs(s.crewCars or {}) do
        if DoesEntityExist(e) then DeleteEntity(e) end
        s.crewCars[t] = nil
    end
    for _, b in pairs(s.bots or {}) do
        b.mask, b.dead, b.deaths, b.braves = nil, nil, nil, nil
        b.standOffSince, b.skipThreat, b.deliverRule, b.deliverFight, b.comingFor, b.landAt, b.intent, b.intentPed, b.mateWait =
            nil, nil, nil, nil, nil, nil, nil, nil, nil
        local base = #s:teamMembers(b.team)
        n[b.team] = (n[b.team] or base) + 1
        Bots.spawn(s, b, places and places(b.team, n[b.team]) or Session.startPoint(s, b.team, n[b.team] - 1))
    end
end

function Bots.removeAll(s)
    for id, b in pairs(s.bots or {}) do
        if b.ped and DoesEntityExist(b.ped) then DeleteEntity(b.ped) end
        s.bots[id] = nil
    end
    for t, e in pairs(s.crewCars or {}) do
        if DoesEntityExist(e) then DeleteEntity(e) end
        s.crewCars[t] = nil
    end
end

-- ---- what the team needs ----------------------------------------------------------------------------------------

--- The nearest point inside an angled area (their IS_ENTITY_IN_ANGLED_AREA: a box from one end's face to the
--- other's, `width` across) to `from`, a few metres in from its edges, at from's height held inside its z range.
--- Found 2026-11-21: the Kuruma setup's drop-off is a box 3.5 km wide reaching below the ground, and its centre
--- (at its lowest z) was a place no road leads to.
local function intoArea(a, b2, width, from)
    local dx, dy = b2.x - a.x, b2.y - a.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.01 then return vector3(a.x, a.y, from.z) end
    local ux, uy = dx / len, dy / len
    local nx, ny = -uy, ux
    local rx, ry = from.x - a.x, from.y - a.y
    -- (in a big one, 40 m in: the car crosses its edge on the way, whichever road it takes; found 2026-11-24, the
    -- point 4 m inside the Kuruma setup's 900 m area was behind a building from the car park beside it, and the car
    -- pushed at the kerb 12 m from it for six minutes)
    local margin = math.min((len > 200.0 and width > 200.0) and 40.0 or 4.0, len / 4, width / 4)
    local t = math.max(margin, math.min(len - margin, rx * ux + ry * uy))
    local half = width / 2 - margin
    local c = math.max(-half, math.min(half, rx * nx + ry * ny))
    local z = math.max(math.min(a.z, b2.z) + 1.0, math.min(math.max(a.z, b2.z) - 1.0, from.z))
    return vector3(a.x + ux * t + nx * c, a.y + uy * t + ny * c, z)
end

--- The place of a location objective (the heist apartment's door when it is that) and its radius, for a bot at `from`.
--- In an angled area, the nearest point inside it.
local function placeOf(s, ob, from)
    local o = s.obj[ob.kind][ob.i]
    local places = Rules.apartmentPlaces(s, o.data)
    if places then return places[1], 4.0 end
    local d = o.data
    if d.area then
        local c = Mission.centre(d)
        return intoArea(Mission.vec(d.area[1]), Mission.vec(d.area[2]), d.area[3] + 0.0, from or c), math.min(3.0, d.area[3] / 2)
    end
    -- (a second, smaller ring somebody has to be in: found 2026-12-24, the bots all waited in the wide one at the bank)
    if d.second then return Mission.vec(d.pos), math.min(d.radius, d.second * 0.6) end
    return Mission.vec(d.pos), (d.radius or 3.0) + 0.0
end

--- The rule's drop-off as a point to get to (from `from`, the bot's place), and how near counts.
local function dropPoint(s, team, from)
    local d = Rules.drop(s, team, s.rule[team])
    if not d then return nil end
    if d.type == Mission.DROP.VEHICLE and d.vehicle >= 0 then
        local to = s:entity('vehicles', d.vehicle)
        return to and GetEntityCoords(to) or nil, math.max(d.radius, 3.0), true
    end
    if d.garages then return d.garages[1], math.max(d.radius - 2.0, 2.0) end
    if d.type == Mission.DROP.AREA and d.pos and d.pos2 then
        local mid = vector3((d.pos.x + d.pos2.x) / 2, (d.pos.y + d.pos2.y) / 2, (d.pos.z + d.pos2.z) / 2)
        local at = intoArea(d.pos, d.pos2, d.radius, from or mid)
        s.areaDrop = s.areaDrop or {}
        s.areaDrop[team] = at                                   -- (driveTo: what it is sent to is this)
        return at, 2.0
    end
    return d.pos, math.max(d.radius * 0.6, 2.0)
end

local function heldVehicle(s, e)
    for _, a in ipairs(s:actors()) do
        if GetVehiclePedIsIn(a.ped, false) == e then return true end
    end
    return false
end

--- A place of the rule with no blip (their ciLoc_BS_HideBlip) while another has one: a bot goes where a player is
--- shown the way (found 2026-12-23: Signal's first rule also ends on the island itself, unmarked, and the bots swam
--- there past the meeting point and the boats).
local HIDE_BLIP_BIT = 0

local function unmarked(s, ob, objectives)
    local function hidden(o)
        return (s.obj.locations[o.i].data.bits or 0) >> HIDE_BLIP_BIT & 1 == 1
    end
    if ob.kind ~= 'locations' or not hidden(ob) then return false end
    for _, o in ipairs(objectives) do
        if o.kind == 'locations' and not o.done and not hidden(o) then return true end
    end
    return false
end

--- Where a team's current rule wants it to be (for a bot at the wheel with players aboard), seen from `from`: a
--- point and a radius.
function Bots.target(s, team, from)
    local objectives = Rules.objectivesFor(s, team)
    for _, ob in ipairs(objectives) do
        if not ob.done and not unmarked(s, ob, objectives) then
            local logic = ob.logic
            if ob.kind == 'locations' and (logic == L.GO_TO or logic == L.CAPTURE) then return placeOf(s, ob, from) end
            if logic == L.GET_AND_DELIVER then
                local e = s:entity(ob.kind, ob.i)
                local held = ob.kind == 'vehicles' and e and heldVehicle(s, e)
                    or ob.kind == 'peds' and s.collected[ob.i] ~= nil or ob.kind == 'objects' and s.carried[ob.i] ~= nil
                if held then return dropPoint(s, team, from) end
                if e then return GetEntityCoords(e), 4.0 end
            elseif ob.kind ~= 'locations' and ob.kind ~= 'playerRules' and logic ~= L.PROTECT then
                local e = s:entity(ob.kind, ob.i)
                if e then return GetEntityCoords(e), logic == L.KILL and 30.0 or 6.0 end
            end
        end
    end
end

-- ---- the brain --------------------------------------------------------------------------------------------------

--- Is e's wheel held for another team (the vehicle's `seats`), and one of them here for it? Found 2026-12-24: one of the
--- Humane Labs Raid's ground team took the Valkyrie's, nobody jumped, and it flew them all into the car park.
local WHEEL_NEAR = 100.0
local function wheelOfOthers(s, e, team)
    local info = Entity(e).state.pdMission
    local d = info and info.kind == 'vehicles' and s.mission.vehicles[info.i + 1]
    local seats = d and d.seats
    if not seats or seats[team + 1] == 'driver' then return false end
    for _, a in ipairs(s:actors()) do
        if seats[s:actorInfo(a.src).team + 1] == 'driver' and alive(a.ped) and #(GetEntityCoords(a.ped) - GetEntityCoords(e)) < WHEEL_NEAR then
            return true
        end
    end
    return false
end

--- Get into vehicle e: at the wheel when nobody is there and no player on foot is about to take it, else any
--- passenger seat (the body asks the game for one: -2).
local function board(s, e, mayDrive, team)
    local driver = driverOf(s, e)
    local drive = driver == 0 and (mayDrive or not humanNear(s, e, 20.0)) and not (team and wheelOfOthers(s, e, team))
    return { act = 'enter', veh = netOf(e), driver = drive and true or false }
end

--- Is anybody of the run still to get into this vehicle? A player whose team's rule has it as an objective (get
--- in it, deliver it), or a bot on its way in. The crew rides together: a bot at the wheel waits for them (found
--- 2026-11-21: the bot drove the Kuruma off to the bank with the player still at the factory).
local function waitingFor(s, veh, team, to)
    if not hasRoom(veh) then return false end        -- (nobody more fits: the EMP setup's one-seat Hydra never left)
    local info = Entity(veh).state.pdMission
    local vp = GetEntityCoords(veh)
    for _, h in ipairs(humans(s)) do
        if h.veh ~= veh then
            -- A player on foot close by comes too (found 2026-11-21: in Scope Out the bot drove Lester off and left
            -- the player standing). One in a vehicle of their own, or further off, is going their own way. (Of the
            -- driver's own team: found 2026-11-23, Wet Work's City Hall team sat parked by the mansion team's player.)
            if h.veh == 0 and (not team or h.team == team) and #(GetEntityCoords(h.ped) - vp) < 40.0 then return true end
            -- (not when where it is going is nearer them: it is taking itself to them. Found 2026-11-25: the Prison
            -- Break finale's Buzzard hovered 1.4 km from the beach, waiting there for the players on the beach whose
            -- rule is to get in it, its own rule being to fly to that beach)
            local hp = GetEntityCoords(h.ped)
            local coming = to and #(hp - to) + 30.0 < #(hp - vp)
            if info and info.kind == 'vehicles' and not coming then
                for _, ob in ipairs(Rules.objectivesFor(s, h.team)) do
                    if ob.kind == 'vehicles' and ob.i == info.i and not ob.done
                       and (ob.logic == L.GO_TO or ob.logic == L.GET_AND_DELIVER) then return true end
                end
            end
        end
    end
    local net = netOf(veh)
    for _, b in pairs(s.bots or {}) do
        if not b.dead and b.intent and b.intent.act == 'enter' and b.intent.veh == net then
            -- (the same for a bot on its way in: found 2026-11-25, the Buzzard waited 1.4 km off for the ground
            -- team, who waited for it on the beach it was to fly to)
            local bp = GetEntityCoords(b.ped)
            if not (to and #(bp - to) + 30.0 < #(bp - vp)) then return true end
        end
    end
    -- A ped collected by somebody aboard comes too (found 2026-11-22: a bots' run, Crew 2 drove off from the bank
    -- with Lester still on foot behind it).
    for i, who in pairs(s.collected) do
        local e = s:entity('peds', i)
        local by = s:actorPed(who)
        if e and by ~= 0 and GetVehiclePedIsIn(by, false) == veh and GetVehiclePedIsIn(e, false) ~= veh
           and GetEntityHealth(e) > 0 and #(GetEntityCoords(e) - vp) < 150.0 then
            return true
        end
    end
    return false
end

--- A run vehicle that some team's rules still use (to take, deliver or keep safe: the Kuruma, Lester's car).
local function needed(s, veh)
    for i, e in pairs(s.ents.vehicles) do
        if e == veh then
            local d0 = s.mission.vehicles[i + 1]
            for t, chain in pairs(d0 and d0.chain or {}) do
                local now = s.rule and s.rule[t - 1] or 0
                for _, entry in ipairs(chain) do
                    if entry[1] >= now and (entry[2] or 0) ~= 0 then return true end
                end
            end
        end
    end
    return false
end

--- Given up on: sunk, wrecked, or wedged where it stood (client/bots.lua abandon), and not one the rules use.
local function wrecked(s, veh)
    return (Entity(veh).state.pdSunk or GetVehicleEngineHealth(veh) <= 0) and not needed(s, veh)
end

--- Take the wheel of the vehicle the bot sits in (or drives) towards `to`, once the crew is aboard. Arrived is on
--- the map and at its height (found 2026-11-21: parked on the bridge straight over Lester's factory yard), but for
--- `flatOnly` (a vehicle drop-off: the Cargobob hovers 15 m over its field). `stop`: the car itself this near
--- (dropStop, below), not DRIVE_ARRIVE.
local function driveTo(s, veh, to, radius, ped, flatOnly, stop)
    local p = GetEntityCoords(ped)
    local bot
    for _, o in pairs(s.bots or {}) do
        if o.ped == ped then bot = o break end
    end
    local team = bot and bot.team
    -- An area to be driven into: whichever road goes there (client/bots.lua areaRoad), and one point of it for the whole
    -- drive (the nearest slides along as it goes: found 2026-12-23, Weed's truck was sent off anew every second).
    local area
    if bot and s.areaDrop and s.areaDrop[team] == to then
        local rule = s.rule[team]
        local dr = Rules.drop(s, team, rule)
        area = { plain(dr.pos), plain(dr.pos2), dr.radius + 0.0 }
        local a = bot.areaTo
        if a and a.rule == rule and a.veh == veh and flat(p, a.to) > 60.0 and Mission.inAngledArea(a.to, dr.pos, dr.pos2, dr.radius) then
            to = a.to
        else
            bot.areaTo = { rule = rule, veh = veh, to = to }
        end
    end
    -- An aircraft is there inside the drop-off's own cylinder (Rules atDrop: as tall as it is wide), so a small
    -- one on a runway means landed and a wide one in the sky (the Prison Break skydive: 320 m) is flown into.
    local air = GetVehicleType(veh) == 'plane' or GetVehicleType(veh) == 'heli'
    local high = air and math.max(radius, 4.0) or 4.0
    local d = stop and flat(GetEntityCoords(veh), to) or flat(p, to)
    if d <= (stop or math.max(radius, DRIVE_ARRIVE)) and (flatOnly or math.abs(p.z - to.z) <= high) then
        return { act = 'park', veh = netOf(veh) }
    end
    if waitingFor(s, veh, team, to) then return { act = 'park', veh = netOf(veh), waiting = true } end
    -- (keep: one the rules still use is never given up as wedged or wrecked, client/bots.lua A.drive)
    return { act = 'drive', veh = netOf(veh), to = plain(to), radius = radius, flat = flatOnly or nil, area = area,
             stop = stop, keep = needed(s, veh) or nil, clock = s.world and s.world.clock[team] and true or nil }
end

--- How near a car taken to its drop-off has to stop, when that is smaller than DRIVE_ARRIVE (nil: as anywhere). Found
--- 2026-12-23: the Station's last one counts within 2 m, and the Casco was parked 2.1 m from it.
local function dropStop(s, team, veh)
    local d = Rules.drop(s, team, s.rule[team])
    if not d or d.radius >= DRIVE_ARRIVE or (d.type ~= Mission.DROP.CYLINDER and d.type ~= Mission.DROP.SPHERE) then return nil end
    local kind = GetVehicleType(veh)
    if kind == 'plane' or kind == 'heli' or kind == 'boat' then return nil end     -- (their own ways of stopping)
    return d.radius * DROP_STOP
end

--- The nearest vehicle of the run within `range` with room for one more (the run's own: never a stranger's).
--- A run's vehicle near `pos` for a lift. One the team's rules use from now on comes first, however near another
--- is (found 2026-11-22: after the bank in Scope Out the bots took the Granger, the rules and Lester's phone hack
--- wanted his car, and the run waited on the hack for 20 minutes).
local WANTED_RANGE = 250.0             -- a vehicle the team's rules still use is fetched from this far (Lester's car)

--- Someone not of the crew in one of the vehicle's seats, alive or dead (a gang's car with its dead still in it).
local function strangerIn(s, e)
    local crew = {}
    for _, a in ipairs(s:actors()) do crew[a.ped] = true end
    for seat = -1, 6 do
        local p = GetPedInVehicleSeat(e, seat)
        if p and p ~= 0 and not crew[p] then return true end
    end
    return false
end

--- The vehicles with no seat for one more: by its seats where they are known, else one a bot found none in, from its
--- client (client/bots.lua noSeat).
local function seatless(s)
    s.noSeat = s.noSeat or {}
    for _, b in pairs(s.bots or {}) do
        local net = alive(b.ped) and Entity(b.ped).state.pdNoSeat
        local v = net and NetworkGetEntityFromNetworkId(net)
        if v and v ~= 0 then s.noSeat[v] = true end
    end
    for v in pairs(s.noSeat) do
        -- (people get out again)
        if not DoesEntityExist(v) or Entity(v).state.pdSeats and hasRoom(v) then s.noSeat[v] = nil end
    end
    return s.noSeat
end

local LIFT_ENGINE_MIN, LIFT_TANK_MIN = 300.0, 700.0     -- a run vehicle worse than this isn't taken for a lift

--- boats: only those, or none at all (false); nil for whichever there is.
local function runVehicleNear(s, pos, range, team, boats)
    local best, bestD
    local now = team and s.rule and s.rule[team] or 0
    seatless(s)
    for i, e in pairs(s.ents.vehicles) do
        -- (and not one about to blow up: found 2026-11-26, the prison bus, shot up through the yard fight, was taken
        -- for the lift out three times and blew up with the bot at its wheel each time)
        -- (a boat off an island also when the mission has let go of it: the Signal does at the rule they leave on)
        if DoesEntityExist(e) and (boats or not s.released.vehicles[i]) and GetVehicleEngineHealth(e) > LIFT_ENGINE_MIN
           and GetVehiclePetrolTankHealth(e) > LIFT_TANK_MIN and not Entity(e).state.pdSunk then
            local d = #(GetEntityCoords(e) - pos)
            local d0 = s.mission.vehicles[i + 1]
            -- (nor one still shut in its container: found 2026-12-23, a bot of the Station's ship team that wanted a lift
            -- before the lock was shot got the Casco, was carried off the ship in it and into the sea)
            local shut = d0 and d0.inObject and not (s.opened and s.opened[d0.inObject])
            shut = shut or d0 and Vehicles.lockedTo(s, i, team or -1)
            if d <= math.max(range, WANTED_RANGE) and d0 and not shut and d0.type ~= 'heli' and d0.type ~= 'plane'
               and (boats == nil or (d0.type == 'boat') == boats) then
                -- (the one the rules want soonest: Lester's car at rule 8 before the Granger at 9; found
                -- 2026-11-22: parked further than 60 m from the bank, the bot holding Lester set off on foot)
                local score = d <= range and d or nil
                for _, entry in ipairs(team and d0.chain and d0.chain[team + 1] or {}) do
                    if entry[1] >= now and (entry[2] or 0) ~= 0 then
                        score = math.min(score or math.huge, -100000.0 + (entry[1] - now) * 1000.0 + d)
                    end
                end
                -- (not a car the rules don't want with someone else in it: found 2026-11-23, the Plane setup's
                -- ground team took a Vagos car with its dead still in the seats to leave the airfield; one got the
                -- wheel, the others found no seat and stood at its doors until the run ended)
                if score and score >= 0 and (strangerIn(s, e) or s.noSeat[e]) then score = nil end
                if score and (not bestD or score < bestD) then best, bestD = e, score end
            end
        end
    end
    return best, bestD ~= nil and bestD < 0                 -- (and whether the rules use it)
end

-- ---- the crew car (ours) ------------------------------------------------------------------------------------------
-- Players come to a heist in cars of their own; a team played only by bots, with a long way to go and no car of the
-- run's to hand, has one put beside it (found 2026-11-22: the Plane setup's ground team walked 850 m cross-country
-- from their start and stuck on the hills by Grapeseed). One per team at a time, a new one when it is wrecked or
-- left far behind, deleted with the run.
local CREW_CAR = joaat('granger')
local CREW_CAR_FAR = 300.0
local CREW_CAR_SEATS = 8            -- (a Granger)

local CREW_CAR_LOST_MS, CREW_CAR_LOST_RANGE = 180000, 60.0

local NO_ROAD_RANGE = 300.0

--- Does no road come near this bot (client/bots.lua pdNoRoad: the place that was seen at)? An island, that is.
local function noRoad(ped)
    local at = Entity(ped).state.pdNoRoad
    return at ~= nil and #(vector2(at[1], at[2]) - GetEntityCoords(ped).xy) < NO_ROAD_RANGE
end

local function crewCar(s, b, me)
    if #s:teamMembers(b.team) > 0 then return nil end
    -- (not for a bot in the air: it is made beside the bot, at its height; found 2026-11-26, two were made 590 m up
    -- beside the finale's jumpers)
    if GetEntityVelocity(b.ped).z < -2.0 then return nil end
    -- (client/bots.lua: not in a corridor; nor on an island: found 2026-12-23, a Granger on the Signal's)
    if Entity(b.ped).state.pdIndoors or noRoad(b.ped) then return nil end
    s.crewCars, s.crewCarAt = s.crewCars or {}, s.crewCarAt or {}
    local e = s.crewCars[b.team]
    -- (a new car's engine health reads 0 here until a client has synced it: found 2026-11-22, a new crew car every
    -- 10 s)
    local madeAt = s.crewCarAt[b.team]
    local fresh = madeAt and GetGameTimer() - madeAt < 30000
    if e and DoesEntityExist(e) and (fresh or GetVehicleEngineHealth(e) > 0) and not Entity(e).state.pdSunk
        and #(GetEntityCoords(e) - me) < CREW_CAR_FAR then
        return e
    end
    if e and DoesEntityExist(e) then
        for seat = -1, 6 do
            if GetPedInVehicleSeat(e, seat) ~= 0 then return nil end
        end
        -- (nor from under a teammate it is near: two bots 3 km apart had it made and taken away in turn)
        local good = not Entity(e).state.pdSunk and (fresh or GetVehicleEngineHealth(e) > 0)
        for _, o in pairs(s.bots or {}) do
            if good and o ~= b and o.team == b.team and not o.dead and alive(o.ped)
                and #(GetEntityCoords(e) - GetEntityCoords(o.ped)) < CREW_CAR_FAR then return nil end
        end
        -- (one given up as wedged: no new one where it was, for a while; the bot walks out of there. Found 2026-11-26:
        -- respawned in the prison yard, Crew 1 had a crew car made there three times over, each wedged against the
        -- yard's walls and given up in turn, while Rashkovsky waited outside)
        if Entity(e).state.pdSunk then
            s.crewCarLost = s.crewCarLost or {}
            s.crewCarLost[b.team] = { at = GetEntityCoords(e), t = GetGameTimer() }
        end
        DeleteEntity(e)
    end
    local lost = s.crewCarLost and s.crewCarLost[b.team]
    if lost and GetGameTimer() - lost.t < CREW_CAR_LOST_MS and #(lost.at - me) < CREW_CAR_LOST_RANGE then return nil end
    if madeAt and GetGameTimer() - madeAt < 10000 then return nil end
    s.crewCarAt[b.team] = GetGameTimer()
    local h = GetEntityHeading(b.ped)
    local side = vector3(math.cos(math.rad(h)), math.sin(math.rad(h)), 0.0) * 4.0
    local at = me + side
    e = CreateVehicleServerSetter(CREW_CAR, 'automobile', at.x, at.y, at.z + 0.5, h)
    if not e or e == 0 then return nil end
    local attempt = s.attempt or 1
    local t = GetGameTimer()
    while not DoesEntityExist(e) and GetGameTimer() - t < 2000 do Wait(0) end
    if not DoesEntityExist(e) then return nil end
    if s:stale(attempt) then DeleteEntity(e) return nil end
    SetEntityRoutingBucket(e, s.bucket)
    SetEntityOrphanMode(e, 2)
    SetEntityDistanceCullingRadius(e, CULL_RADIUS)
    SetVehicleDoorsLocked(e, 1)
    Entity(e).state:set('pdSeats', CREW_CAR_SEATS, true)
    s.crewCars[b.team] = e
    s:log('a crew car for team %d (%s)', b.team, b.name)
    return e
end

local ISLAND_RANGE = 400.0
local BOAT_STILL_MS = 12000

--- Has this boat put in as near as the water goes to `to`?
local function landedFor(veh, to)
    local at = Entity(veh).state.pdLanded
    return at ~= nil and #(vector2(at[1], at[2]) - vector2(to.x, to.y)) < 50.0
end

--- Be at `to` (within radius): drive there when at the wheel, ride with whoever drives, take an empty wheel, get a
--- lift for a long way, else go on foot.
local function travel(s, b, to, radius, onFoot)
    local ped = b.ped
    local me = GetEntityCoords(ped)
    local veh = GetVehiclePedIsIn(ped, false)
    local d = flat(me, to)
    -- On foot (to a fight: found 2026-11-22, the ground team drove the crew car out at the Vagos' last reinforcements
    -- and were shot in it): out of any vehicle, no lift.
    if onFoot then
        if d <= radius then return { act = 'hold', at = plain(radius > 3.0 and me or to), combat = true } end
        return { act = 'move', to = plain(to), radius = radius }
    end
    -- In a car given up on, with no player aboard: out, and on (found 2026-11-23: two bots sat ten minutes in the
    -- crew car wedged in the Vagos camp, shot to pieces).
    if veh ~= 0 and wrecked(s, veh) and not playersIn(s, veh) then
        return { act = 'move', to = plain(to), radius = radius }
    end
    -- A boat put in at the shore, its goal on land: out, and on from there (client/sea.lua M.landed).
    if veh ~= 0 and landedFor(veh, to) and not playersIn(s, veh) then
        s.landed = s.landed or {}
        s.landed[b.team] = to
        return { act = 'move', to = plain(to), radius = radius }
    end
    if veh ~= 0 then
        local driver = driverOf(s, veh)
        -- A short way, with nobody waiting on it to drive: out and on foot (into the bank, not parked at its door:
        -- found 2026-11-21).
        -- (from a boat only once it has lain still a while, as near as it gets: found 2026-12-23, 70 m short of its goal on
        -- open water the bot bringing Avi Schwartzman got out and swam for the shore)
        local afloat = GetVehicleType(veh) == 'boat'
        if not afloat or #GetEntityVelocity(veh) > 1.5 or not b.boatStill or b.boatStill.veh ~= veh then
            b.boatStill = afloat and { veh = veh, at = GetGameTimer() } or nil
        end
        local stays = afloat and (d <= radius or GetGameTimer() - b.boatStill.at < BOAT_STILL_MS)
        -- (against a clock one that has come from further off rolls on in, and walks only from where it stops: found
        -- 2026-12-24, on the getaway getting off 80 m short of each place and back on cost two bots the last minute)
        if d >= WALK_RANGE then b.rodeTo = to end
        local rolls = driver == ped and s.world and s.world.clock[b.team] and b.rodeTo and flat(b.rodeTo, to) < 5.0
            and #GetEntityVelocity(veh) > 1.5
        if d < WALK_RANGE and (driver == ped or driver == 0) and not stays and not rolls and not playersIn(s, veh) then
            return { act = 'move', to = plain(to), radius = radius }
        end
        -- A passenger whose way ends close by gets out once the car has stopped there (a bot holding Lester, driven
        -- to the bank by another bot, walks him in).
        if d < 30.0 and #GetEntityVelocity(veh) < 1.5 and not stays and not playersIn(s, veh) then
            return { act = 'move', to = plain(to), radius = radius }
        end
        if driver == ped or driver == 0 then return driveTo(s, veh, to, radius, ped) end
        return { act = 'ride', veh = netOf(veh), combat = true }      -- a player (or a bot going the same way) drives
    end
    -- Arrived: held where it stands, within the radius (found 2026-11-22: held at the place's middle, the Plane
    -- setup's ground team walked on from 75 m out into the centre of the Vagos camp).
    if d <= radius then return { act = 'hold', at = plain(radius > 3.0 and me or to), combat = true } end
    if d > LIFT_RANGE then
        local best, bestD
        -- (a player of its own team, another team's only close by: found 2026-11-24, the Station's ship team set off
        -- from the docks to board the police team's car 2.5 km away)
        for _, h in ipairs(humans(s)) do
            local hd = #(GetEntityCoords(h.ped) - me)
            if h.veh ~= 0 and (h.team == b.team or hd < OTHER_TEAM_NEAR) and hasRoom(h.veh) then
                if not bestD or hd < bestD then best, bestD = h, hd end
            end
        end
        if best then return board(s, best.veh) end
        -- A teammate bot's vehicle close by first: the crew rides together (a bots' run split twice, one in Lester's
        -- car, the one holding Lester in another or on foot); then the run's vehicle the team's rules use soonest
        -- (else the first to board took the Granger, and Lester's phone hack wanted his car); then any.
        -- (Not one a bot found no seat in: found 2026-11-23, Crew 2 took the Plane setup's one-seat bulldozer to
        -- leave the airfield, and the other two stood at it till the run ended.)
        local full = seatless(s)
        for _, o in pairs(s.bots or {}) do
            if o ~= b and o.team == b.team and not o.dead and alive(o.ped) then
                local ov = GetVehiclePedIsIn(o.ped, false)
                if ov ~= 0 and not full[ov] and not wrecked(s, ov) and #(GetEntityCoords(ov) - me) < 150.0
                   and not landedFor(ov, to) and roomFor(s, ov, b) then
                    return board(s, ov)
                end
            end
        end
        -- On an island (client/bots.lua: no road comes near) a boat, from further off; once ashore for this goal, none.
        local island = noRoad(ped)
        local boats
        if island then boats = true
        elseif s.landed and s.landed[b.team] and flat(s.landed[b.team], to) < 50.0 then boats = false end
        local e = runVehicleNear(s, me, island and ISLAND_RANGE or 60.0, b.team, boats)
        if e and (landedFor(e, to) or not roomFor(s, e, b)) then e = nil end
        if e then return board(s, e, true) end
        local car = crewCar(s, b, me)
        if car then return board(s, car, true) end
    end
    return { act = 'move', to = plain(to), radius = radius }
end

--- Nothing of its own to do: stay with the crew. At the wheel with players aboard it drives them where their rule
--- wants (theirs first, else its own team's); a passenger stays seated; on foot it follows the nearest player.
local MATE_WAIT_MS = 45000

local function withCrew(s, b)
    local ped = b.ped
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 then
        local driver = driverOf(s, veh)
        local aboard = playersIn(s, veh)
        if aboard and (driver == ped or driver == 0) then
            for _, h in ipairs(humans(s)) do
                if h.veh == veh then
                    local to, radius, flatOnly = Bots.target(s, h.team, GetEntityCoords(ped))
                    if to then return driveTo(s, veh, to, radius, ped, flatOnly) end
                end
            end
            local to, radius, flatOnly = Bots.target(s, b.team, GetEntityCoords(ped))
            if to then return driveTo(s, veh, to, radius, ped, flatOnly) end
            return { act = 'park', veh = netOf(veh) }
        end
        -- At the wheel with only bots aboard: where its own team's rule wants to be, else where a bot riding with
        -- it is going (found 2026-11-22: Crew 1 held Lester in the passenger seat waiting for the driver, Crew 2 sat
        -- at the wheel waiting for a player, for 20 minutes).
        if driver == ped or driver == 0 then
            local to, radius, flatOnly = Bots.target(s, b.team, GetEntityCoords(ped))
            if not to then
                for _, o in pairs(s.bots or {}) do
                    if o ~= b and not o.dead and alive(o.ped) and GetVehiclePedIsIn(o.ped, false) == veh then
                        to, radius, flatOnly = Bots.target(s, o.team, GetEntityCoords(ped))
                        if to then break end
                    end
                end
            end
            -- (a boat put in at the shore: out, and on by land; found 2026-12-23, the crews not bringing Avi Schwartzman
            -- sat in theirs off Paleto Bay for good)
            if to and landedFor(veh, to) then return travel(s, b, to, radius) end
            -- ... but not without a teammate on foot close by (found 2026-11-22: Crew 1 drove Lester's car to the
            -- factory, leaving Crew 2 and Lester at the bank).
            if to then
                -- (one that can come: with a seat for it, not at something of its own, and MATE_WAIT_MS at most)
                local waits = false
                for _, o in pairs(s.bots or {}) do
                    local act = o.intent and o.intent.act
                    if o ~= b and o.team == b.team and not o.dead and alive(o.ped) and GetVehiclePedIsIn(o.ped, false) == 0
                       and #(GetEntityCoords(o.ped) - GetEntityCoords(ped)) < 150.0
                       and (act == nil or act == 'idle' or act == 'follow' or act == 'hold' or act == 'enter' and o.intent.veh == netOf(veh)) then
                        waits = true
                    end
                end
                if waits and hasRoom(veh) then
                    b.mateWait = b.mateWait or GetGameTimer()
                    if GetGameTimer() - b.mateWait < MATE_WAIT_MS then return { act = 'park', veh = netOf(veh), waiting = true } end
                else
                    b.mateWait = nil
                end
                return driveTo(s, veh, to, radius, ped, flatOnly)
            end
        end
        if aboard or driver ~= 0 and driver ~= ped then return { act = 'ride', veh = netOf(veh), combat = true } end
    end
    -- A player of its own team; another team's only close by (found 2026-11-23: Wet Work's City Hall team, with
    -- nothing to do for a moment, drove 4 km to the mansion team's player and sat by them, its prosecutors to kill
    -- back at City Hall).
    local h = nearestHuman(s, GetEntityCoords(ped), b.team)
    if not h then
        local o, od = nearestHuman(s, GetEntityCoords(ped))
        if o and od < OTHER_TEAM_NEAR and not aloft(o) then h = o end
    end
    if h then return { act = 'follow', target = netOf(h.ped), slot = b.n, combat = true } end
    -- No player to go with (a run the bots play alone, drive.py botrun): go with a teammate bot that has something
    -- of its own to do, into its vehicle or after it on foot (found 2026-11-22: Crew 1 stood at the start while
    -- Crew 2 drove Lester to the bank).
    local lead, leadD
    for _, o in pairs(s.bots or {}) do
        local act = o.intent and o.intent.act
        if o ~= b and o.team == b.team and not o.dead and alive(o.ped) and act and act ~= 'follow' and act ~= 'idle'
           and act ~= 'ride' then
            local d = #(GetEntityCoords(o.ped) - GetEntityCoords(ped))
            if not leadD or d < leadD then lead, leadD = o, d end
        end
    end
    if lead then
        local lv = GetVehiclePedIsIn(lead.ped, false)
        if lv ~= 0 then
            if veh == lv then return { act = 'ride', veh = netOf(lv), combat = true } end
            -- (no seat in it for this one, or one kept for whoever they bring: its own way there)
            if not roomFor(s, lv, b) then
                local to, radius = Bots.target(s, b.team, GetEntityCoords(ped))
                if to then return travel(s, b, to, radius) end
            end
            return { act = 'enter', veh = netOf(lv) }
        end
        return { act = 'follow', target = netOf(lead.ped), slot = b.n, combat = true }
    end
    -- Nobody to go with: hold where it is and fight.
    return { act = 'idle', combat = true }
end

local DELIVER_FIGHT = 50.0           -- fetching or bringing a ped: armed enemies this near are fought first
local DELIVER_FIGHT_MS = 45000       -- ... each for this long at most
local DELIVER_FIGHT_TOTAL_MS = 120000 -- ... and all of them this long at most on one rule
local SIM_DANGER = 60.0              -- Auto: a ped isn't brought by simulation with armed enemies this near it or its drop-off
local WARD_RANGE = 30.0              -- an armed enemy this near a friend the team must bring or protect is shot first

--- A friendly ped (LIKE) the team's rules still have it bring or protect, alive.
local function wardOf(s, team)
    local r = s.rule and s.rule[team] or 0
    for i, d in ipairs(s.mission.peds) do
        local rel = d.relation and d.relation[team + 1]
        if rel == Mission.RELATION.LIKE and not s.released.peds[i - 1] then
            for _, entry in ipairs(d.chain and d.chain[team + 1] or {}) do
                if entry[1] >= r and (entry[2] == L.GET_AND_DELIVER or entry[2] == L.PROTECT) then
                    local e = s:entity('peds', i - 1)
                    if e and alive(e) then return e end
                    break
                end
            end
        end
    end
end

local LANDED_NEAR = 250.0           -- a plane down this near where it waits to take people aboard stays down
local LAND_SPOT = 100.0             -- a drop-off this wide or less is a place to land a plane (not a whole region)
local EVADE_BY = 1500.0              -- an enemy aircraft evaded: flown this far away from it, kept ahead
local HANDS_ON = { [L.MINIGAME] = 1, [L.KILL] = 2, [L.CROWD_CONTROL] = 3, [L.GET_AND_DELIVER] = 4, [L.PHOTO] = 5 }

-- ---- a fight's ground (ours) ---------------------------------------------------------------------------------------
-- Found 2026-11-22 in the Plane setup: three bots chased the Vagos one by one into the middle of their camp and the
-- pilot ran through the crossfire to the Velum; two were dead within 30 s of the alarm. A bot fights a kill rule from
-- up to STAND_OFF away, and one with hands-on work (getting into a vehicle, a minigame) at a place with two or more
-- armed enemies within HOT_RANGE waits on guard WAIT_OFF away until it is clearer.
local HOT_RANGE, STAND_OFF, WAIT_OFF = 35.0, 60.0, 90.0
local STAND_OFF_CLOCK_MS = 12000     -- likewise against a clock (found 2026-12-24: four bots on guard over a minute by the getaway's canyon)
local STAND_OFF_MS = 60000           -- waited on guard this long with nobody clearing the place: in, fighting
local AIRCRAFT_CLEAR = 70.0
local COMING_MS = 90000
local KILL_WALK = 400.0                -- a kill rule's enemies nearer than this are gone to on foot
local REL = Mission.RELATION
local NO_GUN = joaat('WEAPON_UNARMED')

--- The armed mission peds hostile to `team` (hate, or wary once the alarm is up, or with `wary` before it) within
--- `range` of pos: how many, and the nearest.
local function hostilesNear(s, team, pos, range, wary, released, filter)
    local n, nearest, nd = 0, nil, nil
    for i, e in pairs(s.ents.peds) do
        local d = s.mission.peds[i + 1]
        -- (`released`: the cleaned-up ones too, which GTA has let go armed: found 2026-11-26, NOOSE cleaned up in the
        -- yard fight still shot at the crew. Only the mission's enemies, though: a wary one let go isn't one, found the
        -- same day, a bot sent at a prison guard on a roof who no longer minded the crew stood there for minutes)
        local gone = s.released.peds[i]
        if d and (released or not gone) and DoesEntityExist(e) and GetEntityHealth(e) > 0 and (not filter or filter(e)) then
            local rel = d.relation and d.relation[team + 1]
            if (rel == REL.HATE or (rel == REL.DISLIKE and not gone and (s.aggroed(e) or wary))) and (d.weapon or 0) ~= 0 and d.weapon ~= NO_GUN then
                local dist = #(GetEntityCoords(e) - pos)
                if dist <= range then
                    n = n + 1
                    if not nd or dist < nd then nearest, nd = e, dist end
                end
            end
        end
    end
    return n, nearest
end

local COVER_RANGE = 180.0
--- The pilot of the nearest enemy aircraft in the air within range (whatever gun he has himself), or nil.
local function flyerNear(s, team, pos, range)
    local nearest, nd
    for i, e in pairs(s.ents.peds) do
        local d = s.mission.peds[i + 1]
        if d and not s.released.peds[i] and d.relation and d.relation[team + 1] == REL.HATE and DoesEntityExist(e) and GetEntityHealth(e) > 0 then
            local v = GetVehiclePedIsIn(e, false)
            local vt = v ~= 0 and GetVehicleType(v)
            if (vt == 'heli' or vt == 'plane') and GetPedInVehicleSeat(v, -1) == e and GetEntitySpeed(v) > 1.0 then
                local dist = #(GetEntityCoords(v) - pos)
                if dist <= range and (not nd or dist < nd) then nearest, nd = e, dist end
            end
        end
    end
    return nearest
end

--- The enemy the bot is fighting, while it is alive and within `range`: kept rather than turning to whoever is
--- nearest this tick.
local function stillFighting(b, range)
    local was = b.intent
    if not (was and was.act == 'fight' and was.target) then return nil end
    local e = NetworkGetEntityFromNetworkId(was.target)
    if not e or e == 0 or not DoesEntityExist(e) or GetEntityHealth(e) <= 0 then return nil end
    if #(GetEntityCoords(e) - GetEntityCoords(b.ped)) > range then return nil end
    return e
end

--- Hang back STAND_OFF from pos on the bot's own side, then fight the threat from there. Nil once that and fighting its
--- way in have both had their time on this rule: it goes, whoever is there (found 2026-12-23: up on the hillside over the
--- Fleeca bank, after a cop it couldn't get to, a bot never went to the Kuruma the crew waited in).
local function standOff(s, b, pos, always)
    local rule = s.rule[b.team]
    if always then b.braves = nil end                       -- (an aircraft still on the ground among them: left alone)
    if b.braves == rule and rule then return nil end
    local longest = s.world and s.world.clock[b.team] and STAND_OFF_CLOCK_MS or STAND_OFF_MS
    if not always and b.standOffSince and GetGameTimer() - b.standOffSince > longest * 2 then
        b.braves = rule
        return nil
    end
    -- Waiting on guard, out of it, not joining the fight: it fights back only if attacked (the body's own
    -- self-defence, `combat`). Found 2026-11-22: fighting from 60 m off the Velum, among the camp's outer Vagos,
    -- the pilot was the first to die.
    local me = GetEntityCoords(b.ped)
    -- Waited STAND_OFF_MS with nobody clearing the place (found 2026-11-24: the Station's ship team on guard 90 m
    -- from the container's lock, twenty guards round it, for twelve minutes): in, fighting the nearest of them.
    b.standOffSince = b.standOffSince or GetGameTimer()
    if GetGameTimer() - b.standOffSince > longest then
        local _, e = hostilesNear(s, b.team, pos, HOT_RANGE + 40.0)
        if e then return { act = 'fight', target = netOf(e), at = plain(GetEntityCoords(e)), goingIn = true } end
    end
    local away = vector3(me.x - pos.x, me.y - pos.y, 0.0)
    local len = #away
    local dir = len > 0.1 and away / len or vector3(1.0, 0.0, 0.0)
    -- In the very vehicle it is to keep off (the Velum): out, and away on foot.
    local veh = GetVehiclePedIsIn(b.ped, false)
    if veh ~= 0 and #(GetEntityCoords(veh) - pos) < 10.0 then
        return { act = 'move', to = plain(pos + dir * WAIT_OFF), radius = 10.0, standOff = true }
    end
    if len > WAIT_OFF + 25.0 then
        return travel(s, b, pos + dir * WAIT_OFF, 10.0)            -- on its way: up to the ring, on its own side
    end
    if len >= WAIT_OFF - 15.0 then
        return { act = 'hold', at = plain(me), combat = true, standOff = true }
    end
    -- (part of the wait: found 2026-12-24, on the Pacific Standard's getaway a bot 74 m from a place the police keep coming
    -- back to stepped back to the ring and in again for good, its clock started anew by every step)
    local back = travel(s, b, pos + dir * WAIT_OFF, 6.0)
    back.standOff = true
    return back
end

--- Is a bot of another team doing quiet work among the enemy (the pilot while the ground team holds): on its way, getting in, at work or waiting (not
--- fighting), with two or more of them within 80 m, and not on its way out of there at speed?
local HOLD_FIRE_MS = 60000
local QUIET = { move = true, enter = true, hold = true, work = true, drive = true, park = true }

local function quietWork(s, b)
    for _, o in pairs(s.bots or {}) do
        local it = o.intent
        if o.team ~= b.team and not o.dead and alive(o.ped) and it and QUIET[it.act] and it.standOff == nil then
            local p = GetEntityCoords(o.ped)
            local v = GetVehiclePedIsIn(o.ped, false)
            if (v == 0 or GetEntitySpeed(v) < 15.0) and hostilesNear(s, o.team, p, 80.0, true) >= 2 then return true end
        end
    end
    return false
end

--- The objective of the team's current rule this bot takes on: one per bot where the rule has several to share
--- (the cameras, the witnesses), the nearest not taken by another bot; nil when nothing is left for it.
local function pick(s, b, claims)
    local me = GetEntityCoords(b.ped)
    local best, bestScore
    local objectives = Rules.objectivesFor(s, b.team)
    for _, ob in ipairs(objectives) do
        if not ob.done and not unmarked(s, ob, objectives) then
            local key = ob.kind .. ob.i
            local e = (ob.kind == 'peds' or ob.kind == 'vehicles' or ob.kind == 'objects') and s:entity(ob.kind, ob.i)
            local pos = e and GetEntityCoords(e) or ob.kind == 'locations' and placeOf(s, ob) or me
            local score = #(pos - me) + (HANDS_ON[ob.logic] or 6) * 5.0
            -- Peds to kill too: the crew takes them on together, from the nearest, not one each across the camp.
            local shared = ob.kind == 'locations' or ob.kind == 'playerRules' or ob.kind == 'peds' and ob.logic == L.KILL
                or ob.kind == 'vehicles' and not (ob.logic == L.GO_TO or ob.logic == L.GET_AND_DELIVER)
            local taken = claims[key] ~= nil
            if ob.kind == 'vehicles' and not shared and e then
                -- A vehicle somebody has taken or drives is left for the next one; the one it sits in is its own. (With
                -- one vehicle on the rule they all still go for it.)
                local driver = driverOf(s, e)
                if GetVehiclePedIsIn(b.ped, false) == e then taken, score = false, score - 1000.0
                elseif driver ~= 0 then taken = true end
            end
            if not shared and taken then score = score + 500.0 end
            if not bestScore or score < bestScore then best, bestScore = ob, score end
        end
    end
    if best then claims[best.kind .. best.i] = b.id end
    return best
end

--- The bot's intent for its objective.
-- ---- protecting on the ground (ours: their protect rules are a player's to play) -------------------------------
-- Until 2026-11-23 a bot on a protect rule only stayed with its own crew (PLAN.md M2: the Station's ground team
-- would leave the Casco to team 1 alone on the road to Sandy Shores). Now, for a vehicle or a ped: in the vehicle it
-- protects it rides along and shoots from it; the armed enemy nearest what it protects, within PROTECT_RANGE of it,
-- is fought; a vehicle somebody else drives is boarded if it stands close by with a seat free, else followed
-- (driven after, ESCORT_RADIUS off); anything else is guarded from GUARD_RADIUS. An aircraft is the helicopter
-- escort's (or the crew's), and the mission's stand-in objects ("wait for your team to...") are not guarded.
local PROTECT_RANGE, ESCORT_RADIUS, GUARD_RADIUS = 85.0, 25.0, 12.0
local HELI_GUARD_RANGE = 200.0         -- a helicopter guarding a vehicle takes on armed enemies this near it
local HELI_HOLD_FIRE = 40.0            -- ... but none this near it (its guns would hit it)

local function protect(s, b, e, pos, kind)
    local ped = b.ped
    local me = GetEntityCoords(ped)
    local veh = GetVehiclePedIsIn(ped, false)
    if kind == 'vehicles' then
        local vt = GetVehicleType(e)
        if vt == 'plane' or vt == 'heli' then return nil end
        local driver = GetPedInVehicleSeat(e, -1)
        if veh == e then
            if driver == ped or driver == 0 then return nil end    -- at its wheel: the crew's own way (withCrew)
            return { act = 'ride', veh = netOf(e), combat = true }
        end
    end
    -- (only once near it: found 2026-11-23, the Station's ground team, 2.3 km off at the police station, took on the
    -- ship's guards round the Casco's container from there and never set off)
    local near
    if flat(me, pos) < PROTECT_RANGE + 60.0 then
        near = stillFighting(b, PROTECT_RANGE + 40.0) or select(2, hostilesNear(s, b.team, pos, PROTECT_RANGE))
    end
    if near then return { act = 'fight', target = netOf(near), at = plain(GetEntityCoords(near)) } end
    if kind == 'vehicles' then
        local driver = GetPedInVehicleSeat(e, -1)
        if driver ~= 0 and driver ~= ped then
            local moving = #GetEntityVelocity(e) > 3.0
            local full = seatless(s)
            -- In a car after it: kept in the car, up to ESCORT_RADIUS behind and waiting there at the wheel
            -- (travel gets out for the last 150 m: found 2026-11-23, the ground team got out whenever the Casco
            -- slowed in traffic, it drove on, and three crew cars were made in six minutes), or kept riding.
            if veh ~= 0 and not wrecked(s, veh) then
                local d0 = GetPedInVehicleSeat(veh, -1)
                if d0 ~= ped and d0 ~= 0 then return { act = 'ride', veh = netOf(veh), combat = true } end
                if flat(me, pos) > ESCORT_RADIUS then return driveTo(s, veh, pos, ESCORT_RADIUS, ped) end
                return { act = 'park', veh = netOf(veh) }
            end
            if not moving and flat(me, pos) < 60.0 and not full[e] and not wrecked(s, e) then return board(s, e) end
            if moving or flat(me, pos) > ESCORT_RADIUS then
                -- After it in a car of its own (a teammate's, the run's, the crew car), not a lift in the very car
                -- it is after (found 2026-11-23: travel's lift had the Station's ground team walk 5 minutes after
                -- the Casco, 2 km off and driving away, to get into it).
                if veh == 0 and flat(me, pos) > LIFT_RANGE then
                    for _, o in pairs(s.bots or {}) do
                        if o ~= b and o.team == b.team and not o.dead and alive(o.ped) then
                            local ov = GetVehiclePedIsIn(o.ped, false)
                            if ov ~= 0 and ov ~= e and not full[ov] and not wrecked(s, ov) and #(GetEntityCoords(ov) - me) < 150.0 then
                                return board(s, ov)
                            end
                        end
                    end
                    local car = runVehicleNear(s, me, 60.0, b.team)
                    if car == e then car = nil end
                    car = car or crewCar(s, b, me)
                    if car then return board(s, car, true) end
                end
                return travel(s, b, pos, ESCORT_RADIUS)
            end
            return { act = 'hold', at = plain(me), combat = true }
        end
    end
    if flat(me, pos) > GUARD_RADIUS then return travel(s, b, pos, GUARD_RADIUS * 0.75) end
    return { act = 'hold', at = plain(me), combat = true }
end

--- Is hanging back from place i no use? Enemies near it that come back once killed never leave it clear, and once another
--- team has been through, the crew is waiting further on (found 2026-12-24, the Pacific Standard's getaway: the last bot
--- hung back from the second and third places for two minutes under fire, and died there).
local COMING_NEAR = 60.0
local function noWaiting(s, team, i, at)
    -- (nor against a clock: the ring round the place may be anywhere; found the same day, 90 m from the canyon it was up a
    -- cliff, and three bikes rode to and fro on the river road below it)
    if s.world and s.world.clock[team] then return true end
    for n, d in ipairs(s.mission.peds) do
        local rel = d.respawn and d.relation and d.relation[team + 1]
        if rel == REL.HATE and #(Mission.vec(d.pos) - at) < COMING_NEAR and Waves.comesBack(s, 'peds', n - 1) then return true end
    end
    local chain = s.obj.locations[i].data.chain
    for t = 0, s.mission.teamCount - 1 do
        for _, c in ipairs(t ~= team and chain[t + 1] or {}) do
            if c[1] == s.rule[team] and (s.rule[t] or -1) > c[1] and #s:actors(t) > 0 then return true end
        end
    end
    return false
end

local ALONGSIDE = 25.0

local execute
function execute(s, b, ob)
    local ped, team = b.ped, b.team
    local me = GetEntityCoords(ped)
    local kind, i, logic = ob.kind, ob.i, ob.logic
    if kind == 'playerRules' then
        if logic == L.GET_MASKS then
            if b.mask then return withCrew(s, b) end
            return { act = 'mask', inVehicle = GetVehiclePedIsIn(ped, false) ~= 0 }
        end
        if logic == L.SCRIPTED_CUTSCENE then return { act = 'idle' } end
        return withCrew(s, b)
    end
    if kind == 'locations' then
        local at, radius = placeOf(s, ob, me)
        local data = s.obj.locations[i].data
        -- (one shown nowhere, no blip, marker or area: only there to keep a team busy till another moves it on. Found
        -- 2026-12-24: at the bank's cutscene the bots called their cars to drive to it, out at the docks)
        local shown = data.look
        if logic == L.CAPTURE and shown.off and shown.bare and shown.noArea then return { act = 'idle' } end
        if logic == L.LEAVE_LOCATION then
            if not Mission.inShape(data, me) then return withCrew(s, b) end
            if data.area then                           -- out over its nearest side
                local a, b2, w = Mission.vec(data.area[1]), Mission.vec(data.area[2]), data.area[3]
                local dx, dy = b2.x - a.x, b2.y - a.y
                local len = math.max(0.01, math.sqrt(dx * dx + dy * dy))
                local ux, uy = dx / len, dy / len
                local t, off = (me.x - a.x) * ux + (me.y - a.y) * uy, -(me.x - a.x) * uy + (me.y - a.y) * ux
                local side, best = nil, math.huge
                for _, o in ipairs({ { t, -ux, -uy }, { len - t, ux, uy }, { w / 2 + off, uy, -ux }, { w / 2 - off, -uy, ux } }) do
                    if o[1] < best then side, best = o, o[1] end
                end
                return travel(s, b, vector3(me.x + side[2] * (best + 15.0), me.y + side[3] * (best + 15.0), me.z), 6.0)
            end
            -- (out on the map, at the bot's own height: found 2026-11-23, taken along the line from Wet Work's
            -- mansion area's centre, 50 m up, the way out stood 1 m outside the area and the bot held inside it)
            local away = vector3(me.x - at.x, me.y - at.y, 0.0)
            local len = math.max(#away, 0.1)
            local out = at + away / len * (radius + 15.0)
            return travel(s, b, vector3(out.x, out.y, me.z), 6.0)
        end
        -- With a player of its own team on their feet the bot goes along with them (any of the team there will do),
        -- unless it is the one at the wheel.
        local mate = nearestHuman(s, me, team)
        local veh = GetVehiclePedIsIn(ped, false)
        local driving = veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped
        -- ... but where the rule has another place to go to that the player is nearer, the bot takes this one
        -- (found 2026-11-23: Wet Work's mansion team must stand at the outlook and in the area by the mansion; the
        -- bot followed the player to the outlook and the rule waited).
        local mateAt = mate and GetEntityCoords(mate.ped)
        local elsewhere = false
        if mate and logic == L.GO_TO then
            local mine = flat(mateAt, at)
            for _, other in ipairs(Rules.objectivesFor(s, team)) do
                if other.kind == 'locations' and other.logic == L.GO_TO and other.i ~= i then
                    local oat = placeOf(s, other, mateAt)
                    if oat and flat(mateAt, oat) < mine then elsewhere = true break end
                end
            end
        end
        if mate and not driving and logic == L.GO_TO and flat(mateAt, at) > radius and not elsewhere then
            return withCrew(s, b)
        end
        -- A place to come to in one kind of vehicle (the Station's police cruiser): that first, or along with a player of
        -- the team, who gets it (found 2026-12-24: the place is 6 km across, and the police team stood where it began).
        local model = logic == L.GO_TO and data.look and data.look.vehicle and data.look.vehicle[team + 1] or 0
        if model ~= 0 and (veh == 0 or GetEntityModel(veh) & 0xFFFFFFFF ~= model & 0xFFFFFFFF) then
            local best, bestD
            for n, e in pairs(s.ents.vehicles) do
                if DoesEntityExist(e) and GetEntityModel(e) & 0xFFFFFFFF == model & 0xFFFFFFFF and not wrecked(s, e) then
                    local vd = #(GetEntityCoords(e) - me)
                    if not bestD or vd < bestD then best, bestD = n, vd end
                end
            end
            if mate then return withCrew(s, b) end
            if best then return execute(s, b, { kind = 'vehicles', i = best, logic = L.GO_TO }) end
        elseif model ~= 0 then
            -- (in it, all the way, however short: found the same day, 75 m from the police station both got out to walk,
            -- back in for the cruiser, and out again, for six minutes)
            local driver = driverOf(s, veh)
            if driver ~= ped and driver ~= 0 then return { act = 'ride', veh = netOf(veh), combat = true } end
            return driveTo(s, veh, at, math.max(radius * 0.6, 1.5), ped)
        end
        -- A spot to stand on among the enemy (the Plane setup's pilot, at the Velum in the Vagos camp): the same hang
        -- back and fight as hands-on work.
        if logic == L.GO_TO and radius < HOT_RANGE and flat(me, at) > radius then
            local n = hostilesNear(s, team, at, HOT_RANGE)
            local off = n >= 2 and not noWaiting(s, team, i, at) and standOff(s, b, at)
            if off then return off end
        end
        -- (a place in the air, a ring to fly to: those aboard stay aboard; found 2026-12-24, told to come down over the Humane
        -- Labs the Valkyrie's pilot and gunner took it for a short walk and jumped, 630 m up)
        if shown.ring and veh ~= 0 and (GetVehicleType(veh) == 'heli' or GetVehicleType(veh) == 'plane') then
            local driver = driverOf(s, veh)
            if driver == ped or driver == 0 and not wheelOfOthers(s, veh, team) then return driveTo(s, veh, at, math.max(radius * 0.6, 1.5), ped) end
            return { act = 'ride', veh = netOf(veh), combat = true }
        end
        local go = travel(s, b, at, math.max(radius * 0.6, 1.5))
        -- Arrived at a mission place means level with it too, as the rules' cylinder (found 2026-11-23: off-screen
        -- hops put Wet Work's City Hall team on the building's higher part, 18 m over the 7 m vantage point, and
        -- they held there). Only here: a fight's stand-off points take the enemy's height, and a check there kept
        -- bots walking into the Plane setup's fight.
        if go.act == 'hold' and math.abs(me.z - at.z) > math.max(radius, 3.0) then
            return { act = 'move', to = plain(at), radius = math.max(radius * 0.6, 1.5) }
        end
        return go
    end
    local e = s:entity(kind, i)
    if not e then return withCrew(s, b) end
    local pos = GetEntityCoords(e)
    if kind == 'vehicles' and (logic == L.GO_TO or logic == L.GET_AND_DELIVER) then
        local veh = GetVehiclePedIsIn(ped, false)
        -- An aircraft still on its spot among the enemy (the Velum in the Vagos' hangar) is left alone, and left,
        -- until they are cleared from round it: it can't run, and the bot in it is what they shoot at (found
        -- 2026-11-22: the alarm up as the pilot got in, the Velum was shot to pieces taxiing out through the camp).
        local d0 = s.mission.vehicles[i + 1] or {}
        local grounded = (d0.type == 'plane' or d0.type == 'heli') and d0.pos and #(pos - Mission.vec(d0.pos)) < 60.0
            and GetEntitySpeed(e) < 3.0
        local off = grounded and hostilesNear(s, team, pos, AIRCRAFT_CLEAR) >= 2 and standOff(s, b, pos, true)
        if off then return off end
        if veh ~= e then
            -- (already at its door, in: found 2026-11-22, the alarm up as the pilot reached the Velum, the stand-off
            -- sent it running back out through the gunfire)
            local n = hostilesNear(s, team, pos, HOT_RANGE)
            off = n >= 2 and #(pos - me) > 15.0 and standOff(s, b, pos, grounded)
            if off then return off end
            -- (from one boat to another: alongside first; found 2026-12-23, the Signal's crew left theirs 260 m short
            -- of the Seasharks and swam)
            if veh ~= 0 and flat(me, pos) > ALONGSIDE and GetVehicleType(veh) == 'boat' and GetVehicleType(e) == 'boat'
               and not wrecked(s, veh) then
                local driver = driverOf(s, veh)
                if driver == ped or driver == 0 then return driveTo(s, veh, pos, ALONGSIDE * 0.6, ped, true) end
                return { act = 'ride', veh = netOf(veh), combat = true }
            end
            -- No seat in it for this one (found 2026-12-24: three bots stood at the full convoy truck while the attack
            -- helicopter came for it): it covers those aboard, or goes where they go, its own way.
            local driver = driverOf(s, e)
            if driver ~= 0 and driver ~= ped and not roomFor(s, e, b) then
                local _, near = hostilesNear(s, team, me, COVER_RANGE)
                local flyer = flyerNear(s, team, me, COVER_RANGE)
                near = flyer or near
                if near then return { act = 'fight', target = netOf(near), at = plain(GetEntityCoords(near)), focus = true } end
                local to, radius = nil, nil
                if logic == L.GET_AND_DELIVER then to, radius = dropPoint(s, team, me) end
                if to then return travel(s, b, to, radius) end
                return { act = 'follow', target = netOf(driver), slot = b.n, combat = true }
            end
            return board(s, e, false, team)
        end
        if logic == L.GO_TO then return withCrew(s, b) end
        local to, radius, flatOnly = dropPoint(s, team, me)
        local driver = driverOf(s, e)
        if driver == 0 and wheelOfOthers(s, e, team) then return { act = 'ride', veh = netOf(e), combat = true } end
        -- (a plane's drop-off on the ground: where it lands later to take people aboard, below)
        if to and GetVehicleType(e) == 'plane' and not flatOnly and radius <= LAND_SPOT then b.landAt = { at = to, radius = radius, veh = e } end
        if to and (driver == ped or driver == 0) then return driveTo(s, e, to, radius, ped, flatOnly, dropStop(s, team, e)) end
        return { act = 'ride', veh = netOf(e), combat = true }
    end
    if logic == L.GET_AND_DELIVER then
        -- A ped to fetch or bring along: the armed enemies about the bot, or about where it's going, are dealt with
        -- first, as a player clears a gate before walking someone through it (found 2026-11-26: the Prison Break
        -- finale's "Go and collect Rashkovsky" ends at the prison gate, which the NOOSE hold; taken there among them,
        -- he was shot dead).
        -- (on foot: one driving with them goes on)
        if kind == 'peds' and GetVehiclePedIsIn(ped, false) == 0 then
            -- (on its level, and each for DELIVER_FIGHT_MS at most: found 2026-11-26, one on a roof 10 m up, out of
            -- sight and out of reach, held the bot for minutes)
            local now = GetGameTimer()
            b.skipThreat = b.skipThreat or {}
            local function fair(h)
                return math.abs(GetEntityCoords(h).z - me.z) < 8.0 and (b.skipThreat[h] or 0) < now
            end
            local _, near = hostilesNear(s, team, me, DELIVER_FIGHT, false, true, fair)
            local drop = dropPoint(s, team, me)
            if not near and drop and flat(me, drop) < 150.0 then
                _, near = hostilesNear(s, team, drop, DELIVER_FIGHT, false, true, fair)
            end
            -- (and DELIVER_FIGHT_TOTAL_MS at most on the rule, then on with the ped: found the same day, three NOOSE
            -- behind the gate's posts were taken on in turn, each skip running out before the next, for good)
            local r = s.rule[team]
            if not b.deliverRule or b.deliverRule.r ~= r then b.deliverRule = { r = r, ms = 0, at = now } end
            local spent = b.deliverRule
            if near then spent.ms = spent.ms + math.min(now - spent.at, 2000) end
            spent.at = now
            if near and spent.ms <= DELIVER_FIGHT_TOTAL_MS then
                if not b.deliverFight or b.deliverFight.e ~= near then b.deliverFight = { e = near, at = now } end
                if now - b.deliverFight.at > DELIVER_FIGHT_MS then
                    b.skipThreat[near], b.deliverFight = now + 60000, nil
                else
                    return { act = 'fight', target = netOf(near), at = plain(GetEntityCoords(near)), focus = true }
                end
            end
        end
        local holder = kind == 'peds' and s.collected[i] or kind == 'objects' and s.carried[i] or nil
        if holder == b.id then
            -- Delivered into a vehicle (Scope Out: Lester into his car): get in it, and what follows the bot gets
            -- in with it (client/peds.lua: a collected ped is in its collector's group).
            local d = Rules.drop(s, team, s.rule[team])
            local into = d and d.type == Mission.DROP.VEHICLE and d.vehicle >= 0 and s:entity('vehicles', d.vehicle)
            if into and not CARGOBOB[GetEntityModel(into)] then
                if GetVehiclePedIsIn(ped, false) ~= into then return board(s, into) end
                return withCrew(s, b)
            end
            local to, radius = dropPoint(s, team, me)
            -- A ped is delivered when it is in the drop-off itself (Rules atDrop), and it trails its collector: near
            -- it, the bot walks on past the drop-off's middle along the ped's way in, so the ped ends inside (found
            -- 2026-11-22: the bot stopped at the drop-off's edge with Lester behind it, outside, for 17 minutes).
            if to and kind == 'peds' and #(pos - to) < 20.0 then
                local dir = vector3(to.x - pos.x, to.y - pos.y, 0.0)
                local len = #dir
                if len > 0.6 then return travel(s, b, to + dir / len * 2.0, 0.8) end
            end
            if to then return travel(s, b, to, radius) end
            return withCrew(s, b)
        end
        -- Into the plane this bot flies (the Prison Break finale's "Collect Rashkovsky and the ground team", the Velum):
        -- not flown to the ped, which no plane can land by, but landed where it last took the plane on the ground
        -- (Sandy Shores Airfield) to wait for them there, as a player pilot does (found 2026-11-26: the pilot flew to
        -- Rashkovsky in the prison yard and circled the hills there low, hopped and let go in turn, until it flew
        -- into one and the run failed on the Velum).
        local d = Rules.drop(s, team, s.rule[team])
        local into = d and d.type == Mission.DROP.VEHICLE and d.vehicle >= 0 and s:entity('vehicles', d.vehicle)
        if into and GetVehiclePedIsIn(ped, false) == into and GetPedInVehicleSeat(into, -1) == ped
           and GetVehicleType(into) == 'plane' then
            local land = b.landAt and b.landAt.veh == into and b.landAt
            -- (or, with that rule simulated or flown by someone else, the team's latest drop-off on the ground)
            if not land then
                for r = (s.rule[team] or 0) - 1, 0, -1 do
                    local dr = Rules.drop(s, team, r)
                    if dr and dr.pos and dr.type ~= Mission.DROP.VEHICLE and not dr.garages and dr.radius <= LAND_SPOT then
                        local at = dr.pos2 and intoArea(dr.pos, dr.pos2, dr.radius, me) or dr.pos
                        land = { at = at, radius = dr.pos2 and 2.0 or math.max(dr.radius * 0.6, 2.0) }
                        b.landAt = { at = land.at, radius = land.radius, veh = into }
                        break
                    end
                end
            end
            if land then
                -- (down already near it, it stays down: found 2026-11-26, landed and parked 27 m from the spot, the
                -- Velum rolled past its 30 m, took off again for another approach and flew into the ground short of
                -- the runway)
                local vp = GetEntityCoords(into)
                -- (whatever its speed: found the same day, landed by itself 50 m off and still rolling, it was sent the
                -- last 50 m, which a plane flies, and took off again)
                if flat(vp, land.at) <= LANDED_NEAR and math.abs(vp.z - land.at.z) < 10.0 then
                    return { act = 'park', veh = netOf(into) }
                end
                return driveTo(s, into, land.at, land.radius, ped)
            end
            return withCrew(s, b)
        end
        if holder then
            -- (brought by another team's member, it goes to the drop-off too, as a player does: found 2026-11-26, the
            -- finale's team 2 bot stood at the prison gate while team 0's took Rashkovsky to the Velum, and the plane
            -- would have left without it)
            local info = s:actorInfo(holder)
            local to, radius = dropPoint(s, team, me)
            if info and info.team ~= team and to then return travel(s, b, to, math.max(radius, 8.0)) end
            return withCrew(s, b)
        end
        local mate, mateD = nearestHuman(s, pos, team)
        if mate and mateD < #(pos - me) and mateD < 60.0 then return withCrew(s, b) end
        return travel(s, b, pos, kind == 'objects' and 1.0 or 2.5)
    end
    if logic == L.GO_TO then
        -- A ped or object's own goto range (Rules complete): an object with none is picked up by walking into it,
        -- a ped with none is no player's to reach (the Wet Work prosecutors) and the bot stays with the crew.
        local d = s.mission[kind][i + 1] or {}
        local range = d.gotoRange or 0
        if range == 0 then
            if kind == 'peds' then return withCrew(s, b) end
            return travel(s, b, pos, 1.0)
        end
        return travel(s, b, pos, math.max(range - 1.0, 1.0))
    end
    if logic == L.KILL then
        -- Before the alarm, fire held while a crewmate does quiet work among the enemy, up to HOLD_FIRE_MS (ours, as
        -- a crew agrees by voice; found 2026-11-22: the ground team opened up on the Vagos the moment they were in
        -- range, with the pilot just at the Velum in the middle of their camp, and it died there).
        if kind == 'peds' and not s.aggro and quietWork(s, b) then
            s.holdFireAt = s.holdFireAt or GetGameTimer()
            if GetGameTimer() - s.holdFireAt < HOLD_FIRE_MS then return { act = 'hold', at = plain(me) } end
        end
        if kind == 'peds' then
            -- Whoever is shooting at it first: the nearest armed enemy in range, rule target or not (found
            -- 2026-11-22: a bot sent to stand 60 m off its own target, on the far side of the Vagos camp, walked to
            -- the stand-off point through the middle of the camp and was shot down by the others there).
            -- A friend the team has yet to bring or protect (the Prison Break finale's Rashkovsky, who walks his own
            -- way through the NOOSE fight) is watched over as a player does: an armed enemy near him is shot first
            -- (found 2026-11-26: with the bots fighting whom GTA chose, he was shot dead in the yard in one finale
            -- in three, by a NOOSE 10 m from him).
            local ward = wardOf(s, team)
            if ward then
                local _, threat = hostilesNear(s, team, GetEntityCoords(ward), WARD_RANGE)
                if threat and #(GetEntityCoords(threat) - me) < STAND_OFF + 25.0 then
                    return { act = 'fight', target = netOf(threat), at = plain(GetEntityCoords(threat)), focus = true }
                end
            end
            local nearest = stillFighting(b, STAND_OFF + 25.0)
            if not nearest then nearest = select(2, hostilesNear(s, team, me, STAND_OFF + 15.0)) end
            if nearest then
                return { act = 'fight', target = netOf(nearest), at = plain(GetEntityCoords(nearest)) }
            end
            -- One on its way here (along its route, or driving) is waited for where the crew is, up to COMING_MS
            -- (found 2026-11-22: the ground team walked 300 m out into the open to meet the Vagos' last
            -- reinforcements, who were driving in to the camp, and lost the run's last life there).
            local br = s.brain and s.brain[i]
            local v = GetVehiclePedIsIn(e, false)
            local coming = br and (br.st == 'goto' or br.st == 'goto_target' or br.st == 'attack')
                or (v ~= 0 and GetEntitySpeed(v) > 2.0)
            if coming and #(pos - me) > STAND_OFF then
                -- (once a rule, whichever of them is nearest: found 2026-11-22, a new wait for each, the bots held
                -- through most of the last rule's 7 minutes and killed 3 of its 14)
                local r = s.rule[team]
                b.comingFor = b.comingFor and b.comingFor.rule == r and b.comingFor or { rule = r, at = GetGameTimer() }
                if GetGameTimer() - b.comingFor.at < COMING_MS then return { act = 'hold', at = plain(me), combat = true } end
            end
            if #(pos - me) > STAND_OFF then return travel(s, b, pos, STAND_OFF, #(pos - me) < KILL_WALK) end
        end
        -- An enemy aircraft to be rid of while flying one of ours (the Prison Break finale's "Evade the pursuing jets",
        -- the Lazer after the Velum): evaded as a player does, flown away from, never at (found 2026-11-26: off-screen
        -- the Velum hopped toward the Lazer as its kill target while the Lazer hopped toward it, they met in the air
        -- and both blew up; the run failed on the Velum).
        local mine = GetVehiclePedIsIn(b.ped, false)
        local air = function(v) local vt = GetVehicleType(v) return vt == 'plane' or vt == 'heli' end
        if kind == 'vehicles' and mine ~= 0 and GetPedInVehicleSeat(mine, -1) == b.ped and air(mine) and air(e) then
            local away = vector3(me.x - pos.x, me.y - pos.y, 0.0)
            local len = #away
            away = len > 1.0 and away / len or vector3(1.0, 0.0, 0.0)
            return travel(s, b, me + away * EVADE_BY, 100.0)
        end
        if #(pos - me) > 200.0 then return travel(s, b, pos, 60.0) end
        return { act = kind == 'objects' and 'shoot' or 'fight', target = netOf(e), at = plain(pos) }
    end
    if logic == L.CROWD_CONTROL then
        local list = {}
        for _, other in ipairs(Rules.objectivesFor(s, team)) do
            local pe = other.logic == L.CROWD_CONTROL and other.kind == 'peds' and s:entity('peds', other.i)
            if pe and GetEntityHealth(pe) > 0 then
                list[#list + 1] = other.i
            end
        end
        -- (whom, and whether to let off a shot: server/crowd.lua)
        local x = #list > 0 and Crowd.wants(s, b, list)
        local pe = x and s:entity('peds', x.i)
        if not pe then return withCrew(s, b) end
        return { act = 'crowd', target = netOf(pe), at = plain(GetEntityCoords(pe)), shot = x.shot == true, turn = x.at }
    end
    if logic == L.MINIGAME then
        local n = hostilesNear(s, team, pos, HOT_RANGE)
        local off = n >= 2 and standOff(s, b, pos)
        if off then return off end
        local holder = s.workBy and s.workBy['objects' .. i]
        if holder and holder ~= b.id and (holder > 0 and s.members[holder] or s.bots and s.bots[holder]) then
            return withCrew(s, b)                    -- somebody else is at it: cover them
        end
        local game = kind == 'objects' and s.mission.objects[i + 1] and s.mission.objects[i + 1].minigame or nil
        -- A hack container: its lock is shot off from where the bot can see it (client/container.lua, Rules.lockShot).
        local lock = kind == 'objects' and s.mission.objects[i + 1].container and s.extras[i] and s.extras[i].lock
        if lock and DoesEntityExist(lock) then
            return { act = 'shoot', target = netOf(lock), at = plain(GetEntityCoords(lock)), lockOf = i }
        end
        return { act = 'work', target = netOf(e), at = plain(pos), game = game, kind = kind, i = i }
    end
    if logic == L.PHOTO then return { act = 'photo', target = netOf(e), at = plain(pos) } end
    -- Protecting a vehicle from the controls of a helicopter (the Prison Break Buzzard over the Velum): escort it.
    if logic == L.PROTECT and kind == 'vehicles' then
        local veh = GetVehiclePedIsIn(ped, false)
        if veh ~= 0 and veh ~= e and GetPedInVehicleSeat(veh, -1) == ped and GetVehicleType(veh) == 'heli' then
            -- What comes at it is shot at first, with the helicopter's guns (client/flight.lua M.attack), as a player
            -- in the Buzzard does (found 2026-11-26: the police Maverick and the NOOSE came at the Velum parked at
            -- Sandy Shores, the Buzzard escorting from its pad 1 km off, and the crew in it were killed).
            -- (none within HELI_HOLD_FIRE of the vehicle itself: the guns spray, and those are the crew's on the
            -- ground; found 2026-11-26, a run in which the parked Velum burned while the Buzzard over it took on the
            -- police the crew brought; one of two causes it may have had, the other the plane's creep, client/flight.lua)
            local function clear(h) return #(GetEntityCoords(h) - pos) > HELI_HOLD_FIRE end
            local threat = stillFighting(b, HELI_GUARD_RANGE + 60.0)
            if threat and not clear(threat) then threat = nil end
            threat = threat or select(2, hostilesNear(s, team, pos, HELI_GUARD_RANGE, false, false, clear))
            if threat then
                return { act = 'fight', target = netOf(threat), at = plain(GetEntityCoords(threat)), air = true }
            end
            return { act = 'escort', veh = netOf(veh), target = netOf(e) }
        end
        -- Not at a helicopter's controls (back from a death on foot, or in a car): to the run's free helicopter,
        -- at the wheel. Riding in an aircraft already, it rides on.
        local vt = GetVehicleType(e)
        local riding = veh ~= 0 and (GetVehicleType(veh) == 'plane' or GetVehicleType(veh) == 'heli')
        if (vt == 'plane' or vt == 'heli') and not riding then
            local best, bestD
            for hi, h in pairs(s.ents.vehicles) do
                local d0 = s.mission.vehicles[hi + 1]
                if h ~= e and d0 and d0.type == 'heli' and DoesEntityExist(h) and not s.released.vehicles[hi]
                   and not wrecked(s, h) and GetPedInVehicleSeat(h, -1) == 0 then
                    local d = #(GetEntityCoords(h) - GetEntityCoords(ped))
                    if not bestD or d < bestD then best, bestD = h, d end
                end
            end
            if best then return board(s, best, true) end
        end
    end
    if logic == L.PROTECT and (kind == 'vehicles' or kind == 'peds') then
        local guard = protect(s, b, e, pos, kind)
        if guard then return guard end
    end
    return withCrew(s, b)
end

local function decide(s, b, claims)
    local ped = b.ped
    if s.hack and s.hack.state == 'on' and s.hack.player == b.id then
        return { act = 'hack', veh = netOf(GetVehiclePedIsIn(ped, false)) }
    end
    if s.losing[b.team] then
        -- Lose the cops: at the wheel, away from them as fast as the car goes (GTA's own escape driving); a
        -- passenger rides and shoots back; on foot, with the crew.
        local veh = GetVehiclePedIsIn(ped, false)
        -- (not in a wreck: found 2026-11-24, the Bus setup's crew car shot to an engine health of -4000, two bots
        -- sat in it on "escape" and the player's F did nothing at its door)
        if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped and not wrecked(s, veh) then
            -- (only players are wanted: with none of them aboard there is nobody to get away; it waits for them)
            local wantedAboard, wantedOut = false, false
            for _, h in ipairs(humans(s)) do
                if Mission.wantedLevel(Player(h.src).state) > 0 then
                    if h.veh == veh then wantedAboard = true
                    elseif h.veh == 0 and #(GetEntityCoords(h.ped) - GetEntityCoords(ped)) < 200.0 then wantedOut = true end
                end
            end
            if wantedAboard then return { act = 'escape', veh = netOf(veh) } end
            if wantedOut and hasRoom(veh) then return { act = 'park', veh = netOf(veh), waiting = true } end
        end
        return withCrew(s, b)
    end
    local ob = pick(s, b, claims)
    if not ob then return withCrew(s, b) end
    return execute(s, b, ob)
end

-- ---- doing what players do with their input -------------------------------------------------------------------

function stopWork(s, b)
    if not b.work then return end
    if s.workBy and s.workBy[b.work.key] == b.id then s.workBy[b.work.key] = nil end
    b.work = nil
    s:broadcast()
end

local function putMask(s, b)
    b.mask, b.maskAt = true, nil
    b.look.mask = true
    local bag = alive(b.ped) and Entity(b.ped).state.pdBot
    if bag then
        bag.look = b.look
        Entity(b.ped).state:set('pdBot', bag, true)
    end
    s:log('bot %d put on a mask', b.id)
end

--- The intent the bot holds, carried out where only the server can: the mask, the work at an object, the photo,
--- the hack. Timed from when the bot is in place.
local function progress(s, b, intent)
    local now = GetGameTimer()
    local act = intent.act
    if act == 'mask' then
        b.maskAt = b.maskAt or now
        if now - b.maskAt >= TIME.mask then putMask(s, b) end
    else
        b.maskAt = nil
    end
    if act == 'work' then
        local e = s:entity(intent.kind, intent.i)
        local key = intent.kind .. intent.i
        local near = e and #(GetEntityCoords(b.ped) - GetEntityCoords(e)) <= WORK_RANGE and GetVehiclePedIsIn(b.ped, false) == 0
        s.workBy = s.workBy or {}
        local holder = s.workBy[key]
        if near and (holder == nil or holder == b.id) then
            if not b.work or b.work.key ~= key then
                local span = TIME[intent.game] or TIME.work
                b.work = { key = key, at = now, ms = rand(b, span[1], span[2]) }
                s.workBy[key] = b.id
                s:log('bot %d is at %s %d (%s), %.0f s', b.id, intent.kind, intent.i, tostring(intent.game or 'hold'), b.work.ms / 1000)
                if intent.game == 'CASH_GRAB' then Cash.show(s) end
                s:broadcast()
            elseif intent.game == 'CASH_GRAB' then
                -- One pile after another; what is left of a trolley half emptied by somebody else is all it has to do.
                b.work.piles = b.work.piles or 0
                if now - b.work.at >= (b.work.piles + 1) * b.work.ms and Cash.pile(s, b.id, intent.i) then b.work.piles = b.work.piles + 1 end
                if Cash.empty(s, intent.i) then
                    Cash.finish(s, intent.i)
                    s:log('bot %d finished %s %d', b.id, intent.kind, intent.i)
                    stopWork(s, b)
                end
            elseif intent.game == 'HUMANE_LABS_SYNC' then
                -- Its card in hand: swiped a moment after somebody else's, or first when only bots are at the readers.
                local w = s.swiped and s.swiped[b.team]
                if w and not w.by[intent.i] and not w.passed then
                    if now - w.at >= SWIPE_AFTER then Rules.swipe(s, b.id, intent.i, b.team) end
                elseif not w and now - b.work.at >= b.work.ms and botsReady(s, b.team) then
                    Rules.swipe(s, b.id, intent.i, b.team)
                end
            elseif now - b.work.at >= b.work.ms then
                s.worked = s.worked or {}
                s.worked[key] = true
                s:log('bot %d finished %s %d', b.id, intent.kind, intent.i)
                stopWork(s, b)
            end
        elseif b.work then
            stopWork(s, b)
        end
    elseif b.work then
        stopWork(s, b)
    end
    if act == 'photo' then
        local e = NetworkGetEntityFromNetworkId(intent.target or 0)
        local near = e ~= 0 and #(GetEntityCoords(b.ped) - GetEntityCoords(e)) <= PHOTO_RANGE
        if near then
            b.photoAt = b.photoAt or now
            if now - b.photoAt >= TIME.photo then
                local info = Entity(e).state.pdMission
                if info and info.kind == 'vehicles' then
                    s.worked = s.worked or {}
                    if not s.worked['vehicles' .. info.i] then Rules.ticker(s, b.team, s.rule[b.team], 'photographed', b.id) end
                    s.worked['vehicles' .. info.i] = true
                    s:broadcast()
                end
                b.photoAt = nil
            end
        else
            b.photoAt = nil
        end
    end
    if act == 'hack' then
        if not b.hackAt then
            local span = TIME.hack[s.difficulty] or TIME.hack.normal
            b.hackAt, b.hackMs = now, rand(b, span[1], span[2])
            s:log('bot %d is on the phone hack, %.0f s', b.id, b.hackMs / 1000)
        elseif now - b.hackAt >= b.hackMs then
            b.hackAt = nil
            Rules.hackEnd(s, b.id, true)
        end
    else
        b.hackAt = nil
    end
    -- The wary peds notice a bot's gunfire as they notice a player's (client/peds.lua: shots near them): the
    -- alarm goes up around the bot and around what it shoots at (Session raiseAlarm).
    if act == 'shoot' or act == 'fight' or act == 'crowd' then
        s:raiseAlarm(GetEntityCoords(b.ped), ('bot %d'):format(b.id))
        local t = b.intent and b.intent.target
        local te = type(t) == 'number' and NetworkGetEntityFromNetworkId(t) or 0
        if te ~= 0 and DoesEntityExist(te) then s:raiseAlarm(GetEntityCoords(te), ('bot %d'):format(b.id)) end
    end
end

-- ---- the tick ---------------------------------------------------------------------------------------------------

local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= 'table' then
        if type(a) == 'number' then return math.abs(a - b) < 0.5 end
        return a == b
    end
    for k, v in pairs(a) do
        if not same(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

--- Push an intent to the body when it changes. A target that moves a little (the Cargobob) is not a change unless
--- it moved more than 15 m.
local function push(s, b, intent)
    local cmp = {}
    for k, v in pairs(intent) do cmp[k] = v end
    local its = intent.veh and NetworkGetEntityFromNetworkId(intent.veh)
    -- (one the rules still use: not given up for damage it can still be driven with, client/bots.lua)
    if its and its ~= 0 and DoesEntityExist(its) and needed(s, its) then cmp.keep = true end
    local was = b.intent
    -- (but another place, however near, when the rule has moved on, or once the bot stands at the old one, still
    -- not at this one: found 2026-12-23, the Station's last drop-off is 7 m from the one before, and the Casco waited at that
    -- one for good)
    local rule = s.rule and s.rule[b.team]
    if was and was.act == intent.act and intent.to and was.to and b.toRule == rule then
        local old = Mission.vec(was.to)
        local veh = GetVehiclePedIsIn(b.ped, false)
        -- (stands: not on its way behind a moving one, which would be a new order every tick)
        local there = flat(GetEntityCoords(b.ped), old) <= math.max(was.radius or 0.0, DRIVE_ARRIVE)
                      and #GetEntityVelocity(veh ~= 0 and veh or b.ped) < 1.0
        if not there and flat(Mission.vec(intent.to), old) < 15.0 then cmp.to = was.to end
    end
    b.toRule = rule
    if was and was.act == intent.act and intent.at and was.at then
        if #(Mission.vec(intent.at) - Mission.vec(was.at)) < 3.0 then cmp.at = was.at end
        -- A fight goes on while its target moves about (found 2026-11-22: every 3 m a Vago ran restarted the bot's
        -- combat task, and three bots killed one Vago in four minutes).
        if intent.act == 'fight' and intent.target == was.target then cmp.at = was.at end
    end
    if was and same(cmp, was) and b.intentPed == b.ped then return end
    b.seq = b.seq + 1
    b.intent, b.intentPed = cmp, b.ped                -- (compared without its number)
    local veh = intent.veh and NetworkGetEntityFromNetworkId(intent.veh)
    if veh and veh ~= 0 and DoesEntityExist(veh) then SetEntityDistanceCullingRadius(veh, CULL_RADIUS) end
    local sent = { seq = b.seq }
    for k, v in pairs(cmp) do sent[k] = v end
    Entity(b.ped).state:set('pdBotIntent', sent, true)
end

--- The host: the nearest player of the run (kept while it stays within half as far again as the nearest), whose
--- client takes control of the bot when nobody has it.
local function host(s, b)
    local p = GetEntityCoords(b.ped)
    local best, bestD
    for src in pairs(s.members) do
        local ped = GetPlayerPed(src)
        if ped ~= 0 then
            local d = #(GetEntityCoords(ped) - p)
            if not bestD or d < bestD then best, bestD = src, d end
        end
    end
    if b.host and s.members[b.host] and b.host ~= best then
        local ped = GetPlayerPed(b.host)
        if ped ~= 0 and #(GetEntityCoords(ped) - p) < bestD * 1.5 + 20.0 then best = b.host end
    end
    if best ~= b.host then
        b.host = best
        Entity(b.ped).state:set('pdBotHost', best, true)
    end
end

local NEVER_ALIVE_MS = 15000

function Bots.tick(s)
    if not s.bots or s.phase ~= 'running' then return end
    local claims, crowd = {}, {}
    for _, b in pairs(s.bots) do
        if b.ped and not b.dead then
            if not DoesEntityExist(b.ped) then
                Bots.died(s, b, 'its ped being gone')
            elseif GetEntityHealth(b.ped) > 0 then
                b.seenAlive = true
            elseif b.seenAlive then
                Bots.died(s, b)
            elseif GetGameTimer() - (b.bornAt or 0) > NEVER_ALIVE_MS then
                -- (0 is also what the server reads before a game has first sent its health: no death, made again)
                s:log('bot %d never came to life: made again', b.id)
                local p = GetEntityCoords(b.ped)
                local at = vec4(p.x, p.y, p.z, GetEntityHeading(b.ped))
                b.bornAt = GetGameTimer()
                -- (one that came back in an aircraft: in it again, not in the air where the last one was)
                local inVeh
                if b.bornIn then
                    at, inVeh = respawnPoint(s, b, p)
                    b.bornIn = inVeh
                end
                CreateThread(function()
                    Bots.spawn(s, b, at)
                    if inVeh and b.ped then Bots.seat(b.ped, inVeh) end
                end)
            end
        end
        if s.phase ~= 'running' then return end
        if b.ped and not b.dead and b.seenAlive then
            host(s, b)
            local ok, intent = pcall(decide, s, b, claims)
            if ok and intent then
                -- (the stand-off's clock runs while it waits on guard or fights its way in, standOff below)
                if not intent.standOff and not intent.goingIn then b.standOffSince = nil end
                push(s, b, intent)
                progress(s, b, intent)
                if intent.act == 'crowd' then crowd[#crowd + 1] = b else b.crowd = nil end
            elseif not ok then
                s:log('bot %d brain error: %s', b.id, tostring(intent))
            end
        end
    end
    Crowd.bots(s, crowd)
end

-- ---- what bots can't do yet, per role (the planning board warns of it) ---------------------------------------

--- Per team (1-based): what its bots can't do, or false. Nothing at the moment: flying they do since 2026-11-22
--- (client/flight.lua), protecting and escorting since 2026-11-23 (`protect` above). (The board shows what is listed here.)
function Bots.weakSpots(m)
    local out = {}
    for t = 1, m.teamCount do out[t] = false end
    return out
end

-- ---- Auto: a team of bots far from every player is simulated (the board's "Bots: Auto") -------------------------
-- A team played only by bots, none of them within AUTO_RANGE of a player, doesn't play its rule out: the server
-- passes it after the time it would take (the way there at a car's or a runner's speed, plus the work at it), and
-- puts the bots and what they deliver where they would be. Rules that end by other means (protect, crowd control,
-- a cutscene, waiting on another team) are left to them. A simulated rule can go wrong by difficulty: it takes
-- longer, and on a fighting rule half of those cost the team a life (a bot "dies" and comes back as usual). Near a
-- player the bots play for real again, from where the simulation left them.

local AUTO_RANGE = 300.0
local AUTO_SPEED = { car = 20.0, foot = 4.5 }
local AUTO_WORK = { [L.MINIGAME] = 35000, [L.PHOTO] = 4000, [L.KILL] = 6000, [L.CAPTURE] = 60000 }
local AUTO_DOABLE = { [L.GO_TO] = true, [L.GET_AND_DELIVER] = true, [L.KILL] = true, [L.MINIGAME] = true,
                      [L.PHOTO] = true, [L.GET_MASKS] = true, [L.CAPTURE] = true, [L.LEAVE_LOCATION] = true }
local AUTO_SLIP = { easy = 0.05, normal = 0.10, hard = 0.18 }
local AUTO_MIN_MS = 8000

local function autoRoll(s)
    s.autoRng = ((s.autoRng or (s.id * 2654435761) % 2147483648) * 1103515245 + 12345) % 2147483648
    return (s.autoRng % 100000) / 100000
end

--- The team's bots on their feet, or nil when a player is on the team or none is left.
local function autoBots(s, t)
    if #s:teamMembers(t) > 0 then return nil end
    local out = {}
    for _, b in pairs(s.bots or {}) do
        if b.team == t and not b.dead and b.seenAlive and alive(b.ped) then out[#out + 1] = b end
    end
    return #out > 0 and out or nil
end

local function autoFar(s, bots)
    for _, b in ipairs(bots) do
        local p = GetEntityCoords(b.ped)
        for src, info in pairs(s.members) do             -- (a dead player too: they come back near where they fell)
            local ped = not info.watch and GetPlayerPed(src) or 0
            if ped ~= 0 and #(GetEntityCoords(ped) - p) < AUTO_RANGE then return false end
        end
    end
    return true
end

--- How long the rule would take the team's bots, and where they'd end up.
local function autoEstimate(s, t, bots, objectives)
    local sum = vector3(0.0, 0.0, 0.0)
    local riding = false
    for _, b in ipairs(bots) do
        sum = sum + GetEntityCoords(b.ped)
        if GetVehiclePedIsIn(b.ped, false) ~= 0 then riding = true end
    end
    local from = sum / #bots
    local to = Bots.target(s, t, from) or from
    local ms, fighting, chased = 0, false, false
    for _, ob in ipairs(objectives) do
        local e = s:entity(ob.kind, ob.i)
        if ob.logic == L.GET_AND_DELIVER and e then
            -- (fetch it, then the way to the drop-off)
            local drop = dropPoint(s, t, GetEntityCoords(e))
            local leg = #(GetEntityCoords(e) - from) + (drop and #(drop - GetEntityCoords(e)) or 0.0)
            ms = math.max(ms, leg / AUTO_SPEED[(riding or leg > 300.0 or ob.kind == 'vehicles') and 'car' or 'foot'] * 1000.0)
            to = drop or to
        end
        if ob.logic == L.KILL then fighting = true end
        -- (an aircraft to be rid of comes to them, no way to go: found 2026-11-26, the finale's "Evade the pursuing
        -- jets" estimated as the 2.5 km to the Lazer at Zancudo took 2.5 minutes, and the two met first)
        local vt = ob.logic == L.KILL and ob.kind == 'vehicles' and e and DoesEntityExist(e) and GetVehicleType(e)
        if vt == 'plane' or vt == 'heli' then chased = true end
        ms = ms + (AUTO_WORK[ob.logic] or 0)
    end
    if chased then to = from end
    local d = #(to - from)
    ms = ms + d / AUTO_SPEED[(riding or d > 300.0) and 'car' or 'foot'] * 1000.0
    -- (a rule that is only a fight takes them nowhere: see autoApply)
    local going = false
    for _, ob in ipairs(objectives) do
        if ob.logic ~= L.KILL then going = true end
    end
    return math.max(math.floor(ms * 1.3), AUTO_MIN_MS), to, fighting, going
end

--- The rule done as simulated: what it delivers at the drop-off, the bots where they'd be, then the rule passed.
--- A ped to be brought aboard a vehicle waits till the vehicle has stopped (found 2026-11-25: "Collect Rashkovsky"
--- simulated while the Velum was on its landing approach put him aboard 90 m up, and he fell out to his death).
-- Boarding a moving vehicle isn't simulated: a ped delivered into it (found 2026-11-25: Rashkovsky put aboard the
-- Velum 90 m up on its approach fell to his death) or bots getting in waits until it has stopped.
--- Seat a ped in a vehicle: asked of the client that owns the ped (client/bots.lua 'pd_mission:client:seat').
local function autoSeat(ped, veh, driver)
    local owner = NetworkGetEntityOwner(ped)
    if owner and owner > 0 then
        TriggerClientEvent('pd_mission:client:seat', owner, NetworkGetNetworkIdFromEntity(ped), NetworkGetNetworkIdFromEntity(veh), driver or nil)
    end
end

--- The same for a bot just made: nobody's game may own it yet, so it is asked again until it sits there (or it is over).
function Bots.seat(ped, veh, driver)
    CreateThread(function()
        local til = GetGameTimer() + 8000
        while GetGameTimer() < til and DoesEntityExist(ped) and DoesEntityExist(veh) and GetVehiclePedIsIn(ped, false) ~= veh do
            autoSeat(ped, veh, driver)
            Wait(400)
        end
    end)
end

local function autoBoardable(s, t, r, objectives)
    local d = Rules.drop(s, t, r)
    local into = d and d.type == Mission.DROP.VEHICLE and d.vehicle >= 0 and s:entity('vehicles', d.vehicle)
    for _, ob in ipairs(objectives) do
        local e = ob.kind == 'vehicles' and ob.logic == L.GO_TO and s:entity('vehicles', ob.i)
        if e and DoesEntityExist(e) and #GetEntityVelocity(e) > 2.0 then return false end
        if into and ob.kind == 'peds' and ob.logic == L.GET_AND_DELIVER and #GetEntityVelocity(into) > 2.0 then return false end
    end
    return true
end

local function autoApply(s, t, r, bots, objectives, st)
    s:log('team %d rule %d simulated (Auto: no player near), %.0f s%s', t, r, st.ms / 1000, st.slipped and ', it went wrong' or '')
    if st.loseLife then
        -- A fight that went wrong costs what a player would have used to live through it: a full armour and a
        -- Meteorite's worth of health from one of them (the kit, above), or a life when that bot has none left (found
        -- 2026-11-26: a Wet Work slip took Crew 4's last life, logged as killed by nothing known).
        local b = bots[math.floor(autoRoll(s) * #bots) + 1]
        local armour, food = 0, 0
        while armour < 100 do
            local w = useKit(b, 'armour', 100 - armour)
            if not w then break end
            armour = armour + w
        end
        while food < 50 do
            local w = useKit(b, 'food', 50 - food)
            if not w then break end
            food = food + w
        end
        if armour >= 100 and food >= 50 then
            s:log('bot %d (%s) took a beating in the simulation: used %d armour and %d health of its kit', b.id, b.name, armour, food)
        else
            s:log('bot %d (%s) is lost in the simulation', b.id, b.name)
            Bots.died(s, b, 'the simulation (Auto: the fight went wrong, its kit used up)')
            if s.phase ~= 'running' then return end
        end
    end
    local first                                            -- (whom somebody brought along goes with: one still alive)
    for _, b in ipairs(bots) do if not b.dead and alive(b.ped) then first = b break end end
    if not first then return end                           -- (played for real once they are back)
    local moved = {}
    local d = Rules.drop(s, t, r)
    for _, ob in ipairs(objectives) do
        local e = s:entity(ob.kind, ob.i)
        local into = d and d.type == Mission.DROP.VEHICLE and d.vehicle >= 0 and s:entity('vehicles', d.vehicle)
        if ob.logic == L.GET_AND_DELIVER and e and into then
            -- Delivered to a vehicle (the Kuruma to the Cargobob): not moved into it; a Cargobob takes it on its
            -- hook as a real delivery does (the state's `lifted`, client/routes.lua), and the bots stay aboard.
            if ob.kind == 'vehicles' and CARGOBOB[GetEntityModel(into)] then
                s.lifted = s.lifted or {}
                s.lifted[ob.i] = d.vehicle
                s:broadcast()
            end
            -- A ped to bring aboard is put in a free seat (found 2026-11-25: the Prison Break finale's "Collect
            -- Rashkovsky" into the Velum simulated, he stood on at the prison gate, the crew flew off without him
            -- and the other team's rule for him never finished).
            if ob.kind == 'peds' and GetVehiclePedIsIn(e, false) ~= into then
                autoSeat(e, into)
                if not s.collected[ob.i] then s:setCollected(ob.i, first.id) end
            end
            moved[e], st.to = true, nil
        elseif ob.kind == 'vehicles' and ob.logic == L.GO_TO and e and DoesEntityExist(e) then
            -- Getting in a vehicle is seated in it (found 2026-11-25: the finale's ground team, simulated getting in
            -- the Velum at Sandy Shores, were stood beside it, the plane flew off without them and their next rule,
            -- Rashkovsky to the jump point, was simulated by moving him into the sky).
            -- (the first of them at the wheel when nobody is: a bot team getting in is getting in to drive it)
            local wheel = GetPedInVehicleSeat(e, -1) == 0
            for _, b in ipairs(bots) do
                if not b.dead and GetVehiclePedIsIn(b.ped, false) ~= e then
                    autoSeat(b.ped, e, wheel)
                    wheel = false
                end
            end
            moved[e], st.to = true, nil
        elseif ob.logic == L.GET_MASKS then
            for _, b in ipairs(bots) do if not b.mask then putMask(s, b) end end
        elseif ob.logic == L.KILL and e and DoesEntityExist(e) then
            -- Killed in the simulation is gone for real (found 2026-11-24: the finale's "Evade the pursuing jets"
            -- simulated, the Lazer flew on and shot the Velum down, and the run failed): a vehicle with whoever is in it.
            if ob.kind == 'vehicles' then
                -- (a bot of the run aboard is put out beside it, not deleted with it: found 2026-11-25, the Prison
                -- Break finale's Crew 3 drove the prison bus in for team 3, sat on in it, "Destroy the prison bus"
                -- was simulated and took it and a team life with the bus)
                local crew = {}
                for _, o in pairs(s.bots or {}) do if o.ped then crew[o.ped] = true end end
                local at = GetEntityCoords(e)
                for seat = -1, 6 do
                    local p = GetPedInVehicleSeat(e, seat)
                    if p ~= 0 and DoesEntityExist(p) and not IsPedAPlayer(p) then
                        if crew[p] then
                            SetEntityCoords(p, at.x + 4.0 + seat, at.y + 4.0, at.z + 1.0, false, false, false, false)
                        else
                            DeleteEntity(p)
                        end
                    end
                end
            end
            DeleteEntity(e)
        elseif ob.logic == L.GET_AND_DELIVER and e then
            local drop, radius = dropPoint(s, t, GetEntityCoords(e))
            if drop then
                -- (one there already stays; a ped riding with the crew goes there in its vehicle: found 2026-11-26,
                -- teams 0 and 2's "Go and collect Rashkovsky" simulated one after the other each moved him, the second
                -- time out of the crew car he sat in, and he died there)
                local ride = ob.kind == 'peds' and GetVehiclePedIsIn(e, false) or 0
                if flat(GetEntityCoords(e), drop) > (radius or 2.0) then
                    if ride ~= 0 then
                        SetEntityCoords(ride, drop.x, drop.y, drop.z + 0.5, false, false, false, false)
                        moved[ride] = true
                    else
                        SetEntityCoords(e, drop.x, drop.y, drop.z + 0.5, false, false, false, false)
                    end
                end
                moved[e] = true
                if ob.kind == 'peds' and not s.collected[ob.i] then s:setCollected(ob.i, first.id) end
            end
        end
    end
    -- (a vehicle a car's length from the next and clear of what was delivered there: found 2026-11-26, the finale's
    -- "Go and collect Rashkovsky" simulated put him on the drop-off and the crew car on top of him, and he died)
    local cars = {}
    for n, b in ipairs(bots) do
        local v = GetVehiclePedIsIn(b.ped, false)
        -- (only when the rule goes somewhere: a fight's place is its nearest enemy's, and found 2026-11-26, the finale's
        -- "Clear the area of NOOSE" simulated put Crew 1 and Crew 3 by a NOOSE up on the yard's walkways, 1.5 m apart
        -- in the air beside him, and both died of the fall; they fought from where they were)
        if st.to and not st.stay and not (v ~= 0 and moved[v]) and not b.dead then
            -- (an aircraft isn't set down on the place: a helicopter goes over it, a plane stays where it is; found
            -- 2026-11-26, the Buzzard put on the beach for a simulated "Regroup on the beach" came down on its pilot)
            local vt = v ~= 0 and GetVehicleType(v)
            if vt == 'heli' and not cars[v] then
                cars[v] = true
                SetEntityCoords(v, st.to.x, st.to.y, st.to.z + 25.0, false, false, false, false)
            elseif vt == 'plane' then
                cars[v] = true
            elseif v ~= 0 then
                if not cars[v] then
                    cars[v] = true
                    -- (the first slot with no other vehicle in it: another team's simulation may have used it)
                    local at
                    for k = 0, 8 do
                        at = st.to + vector3(6.0 + 7.0 * k, 0.0, 0.0)
                        local taken = false
                        for _, o in ipairs(GetAllVehicles()) do
                            if o ~= v and GetEntityRoutingBucket(o) == s.bucket and #(GetEntityCoords(o) - at) < 5.0 then taken = true break end
                        end
                        if not taken then break end
                    end
                    SetEntityCoords(v, at.x, at.y, at.z + 0.5, false, false, false, false)
                end
            else
                local at = st.to + vector3(0.0, 1.5 * n, 0.0)
                SetEntityCoords(b.ped, at.x, at.y, at.z, false, false, false, false)
            end
        end
    end
    if s.rule[t] == r then Rules.skip(s, t) end
end

function Bots.simulate(s)
    if not s.botAuto or s.phase ~= 'running' then return end
    s.sim = s.sim or {}
    for t = 0, s.mission.teamCount - 1 do
        local r = s.rule and s.rule[t]
        local bots = r and r >= 0 and r < Mission.MAX_RULES and autoBots(s, t)
        local objectives = {}
        local doable = bots ~= nil and bots ~= false
        if doable then
            -- (a ped to be brought into a vehicle the team's own bot drives is another team's to bring, the team only
            -- waits for it: found 2026-11-26, the finale's pilots' "Collect Rashkovsky and the ground team" simulated
            -- put him aboard the Velum from the prison yard while the ground team still fought the NOOSE there, and
            -- the Velum flew to the jump without them)
            local d = Rules.drop(s, t, r)
            local into = d and d.type == Mission.DROP.VEHICLE and d.vehicle >= 0 and s:entity('vehicles', d.vehicle)
            local drives = false
            if into then
                for _, b in ipairs(bots) do
                    if GetPedInVehicleSeat(into, -1) == b.ped then drives = true end
                end
            end
            for _, ob in ipairs(Rules.objectivesFor(s, t)) do
                if not ob.done then
                    objectives[#objectives + 1] = ob
                    if not AUTO_DOABLE[ob.logic] then doable = false end
                    if drives and ob.kind == 'peds' and ob.logic == L.GET_AND_DELIVER then doable = false end
                    -- (nor a ped brought through a fight: played for real, the bots clearing the way first; found
                    -- 2026-11-26, simulated "Go and collect Rashkovsky" put him at the prison gate among its NOOSE)
                    local pe = ob.kind == 'peds' and ob.logic == L.GET_AND_DELIVER and s:entity('peds', ob.i)
                    if pe and DoesEntityExist(pe) then
                        local at = GetEntityCoords(pe)
                        local dp = dropPoint(s, t, at)
                        if hostilesNear(s, t, at, SIM_DANGER, false, true) > 0
                           or dp and hostilesNear(s, t, dp, SIM_DANGER, false, true) > 0 then
                            doable = false
                        end
                    end
                end
            end
            doable = doable and #objectives > 0
        end
        local st = s.sim[t]
        if not doable then
            s.sim[t] = nil
        elseif not autoFar(s, bots) then
            if st then st.at = nil end                     -- a player came near: played for real, the clock stops
        else
            if not st or st.rule ~= r then
                local ms, to, fighting, going = autoEstimate(s, t, bots, objectives)
                st = { rule = r, ms = ms, to = to, stay = not going }
                if autoRoll(s) < (AUTO_SLIP[s.difficulty] or AUTO_SLIP.normal) then
                    st.slipped, st.ms = true, math.floor(st.ms * 1.8)
                    st.loseLife = fighting and autoRoll(s) < 0.5
                end
                s.sim[t] = st
            end
            st.at = st.at or GetGameTimer()
            if GetGameTimer() - st.at >= st.ms and autoBoardable(s, t, r, objectives) then
                s.sim[t] = nil
                autoApply(s, t, r, bots, objectives, st)
            end
        end
    end
end

--- What clients are told of the bots (the snapshot's `bots`): id -> { net, team, name }.
function Bots.snapshot(s)
    local out = {}
    for id, b in pairs(s.bots or {}) do
        if b.ped and DoesEntityExist(b.ped) then
            out[tostring(id)] = { net = NetworkGetNetworkIdFromEntity(b.ped), team = b.team, name = b.name, dead = b.dead == true,
                                  sex = b.sex, look = b.look }      -- (for a stand-in in a cutscene: client/mocap.lua)
        end
    end
    return out
end

--- Dev: every bot as the brain sees it.
function Bots.dev(s)
    local out = {}
    for id, b in pairs(s.bots or {}) do
        local p = b.ped and DoesEntityExist(b.ped) and GetEntityCoords(b.ped)
        out[tostring(id)] = { team = b.team, name = b.name, dead = b.dead, mask = b.mask, host = b.host,
                              owner = b.ped and DoesEntityExist(b.ped) and NetworkGetEntityOwner(b.ped) or nil,
                              pos = p and { math.floor(p.x), math.floor(p.y), math.floor(p.z) },
                              hp = b.ped and DoesEntityExist(b.ped) and GetEntityHealth(b.ped) or nil,
                              veh = b.ped and DoesEntityExist(b.ped) and GetVehiclePedIsIn(b.ped, false) ~= 0 or false,
                              intent = b.intent, work = b.work }
    end
    return out
end

CreateThread(function()
    while true do
        Wait(BRAIN_MS)
        for id, s in pairs(Sessions) do
            if type(id) == 'number' then
                local ok, err = pcall(Bots.tick, s)
                if not ok then print(('[pd_mission] #%d bots error: %s'):format(id, err)) end
                ok, err = pcall(Bots.simulate, s)
                if not ok then print(('[pd_mission] #%d bots auto error: %s'):format(id, err)) end
            end
        end
    end
end)
