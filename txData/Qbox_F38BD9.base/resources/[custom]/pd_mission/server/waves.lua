-- The mission's enemies that come back (their iPedRespawnLives / iVehicleRespawnLives: FM_Mission_Controller_Peds.sch,
-- RESPAWN_MISSION_PED, RESPAWN_MISSION_VEHICLE). `respawn` in the mission files: how many times (-1 for ever), how far from
-- its place, and beside what. One comes while the rule it belongs to lasts (Rules.shouldSpawn, its cleanup rule), where
-- nobody sees it: at its own place, or somewhere near that a player's game finds (client/waves.lua). Those in a vehicle
-- wait for it to be there. An objective to kill one isn't done until it has no more lives.

Waves = {}

local ASK_MS, AGAIN_MS = 3000, 1000
local FIRST_MS = 8000                    -- ours: the longest to look for one's first place
local BODY_MS, BODY_RANGE = 30000, 60.0
local NEAR = { [1] = 'peds', [2] = 'vehicles', [3] = 'objects' }         -- (their ciRULE_TYPE; 5: a player)
local SLACK = 80.0

local function state(s)
    s.waves = s.waves or { left = { peds = {}, vehicles = {} }, ask = {}, old = {} }
    return s.waves
end

local function left(s, kind, i)
    local d = s.mission[kind] and s.mission[kind][i + 1]
    if not d or not d.respawn then return 0 end
    local n = state(s).left[kind][i] or d.respawn.lives
    return n < 0 and math.huge or n
end

--- Is its time over (its cleanup rule), or not come?
local function inTime(s, d)
    if Rules.cleanupDue(s, d) then
        -- (with a range, only once every player is out of it)
        local range, near = d.cleanupRange or -1, false
        for src in pairs(range > 0 and s.members or {}) do
            local ped = GetPlayerPed(src)
            near = near or ped ~= 0 and #(GetEntityCoords(ped) - Mission.vec(d.pos)) <= range
        end
        if not near then return false end
    end
    return Rules.shouldSpawn(s, d)
end

--- Will this one, dead, be there again?
function Waves.comesBack(s, kind, i)
    if kind ~= 'peds' and kind ~= 'vehicles' or left(s, kind, i) <= 0 or s.released[kind][i] then return false end
    local d = s.mission[kind][i + 1]
    if not inTime(s, d) then return false end
    if kind == 'peds' and (d.vehicle or -1) >= 0 then
        local v = d.vehicle
        return not Rules.gone(s, 'vehicles', v) and s:entity('vehicles', v) ~= nil or Waves.comesBack(s, 'vehicles', v)
    end
    return true
end

--- Where it is looked for: its own place, or what it comes beside.
local function centre(s, d, r)
    local n = r.near
    if n then
        if n[1] == 5 then
            local a = s:actors()[1]
            if a then return GetEntityCoords(a.ped), true end
        else
            local e = NEAR[n[1]] and s:entity(NEAR[n[1]], n[2])
            if e then return GetEntityCoords(e), true end
        end
    end
    return Mission.vec(r.second and math.random() < 0.5 and r.second or d.pos), false
end

local function nearestPlayer(s, p)
    local best, bestD
    for src, info in pairs(s.members) do
        local ped = GetPlayerPed(src)
        local d = ped ~= 0 and not info.dead and #(GetEntityCoords(ped) - p)
        if d and (not bestD or d < bestD) then best, bestD = src, d end
    end
    return best
end

--- The seat one of a vehicle's crew comes back in: its own if it is free, else the first that is (a body in one still has
--- it). None while one of the crew is in the vehicle, it lies on its side, a passenger's driver is gone, or it is full.
local MAX_ROLL = 35.0
local function seatBack(s, v, d)
    if math.abs(GetEntityRotation(v, 2).y) > MAX_ROLL then return nil end
    for _, a in ipairs(s:actors()) do if GetVehiclePedIsIn(a.ped, false) == v then return nil end end
    local own = d.seat or -1
    local function free(seat) return GetPedInVehicleSeat(v, seat) == 0 end
    if own ~= -1 and free(-1) then return nil end
    if free(own) then return own end
    for seat = -1, (Entity(v).state.pdSeats or 2) - 2 do if free(seat) then return seat end end
end

local function comeBack(s, kind, i, at, seat)
    local st = state(s)
    local d = s.mission[kind][i + 1]
    st.ask[kind .. i] = nil
    local n = st.left[kind][i] or d.respawn.lives
    if n >= 0 then n = n - 1 end
    st.left[kind][i] = n
    local e = s.ents[kind][i]
    if e and DoesEntityExist(e) then
        Entity(e).state:set('pdMissionReleased', true, true)
        Entity(e).state:set('pdMission', nil, true)
        st.old[#st.old + 1] = { e = e, at = GetGameTimer() }
    end
    s.ents[kind][i], s.spawned[kind][i] = nil, nil
    if s.alive and s.alive[kind] then s.alive[kind][i] = nil end
    if kind == 'peds' then
        if s.brain then s.brain[i] = nil end
        if s.collected[i] then s:setCollected(i, nil) end
    end
    s.comeAt = s.comeAt or {}
    s.comeAt[kind .. i] = at
    s.comeSeat = s.comeSeat or {}
    s.comeSeat[i] = kind == 'peds' and seat or s.comeSeat[i]
    s:log('%s %d comes back at %.0f, %.0f, %.0f (%s left)', kind, i, at.x, at.y, at.z, n < 0 and 'endless' or n)
    CreateThread(function() s:spawn(kind, i) end)
end

--- Asks the nearest player's game for room for one. r: `respawn`, or `beside`.
local function ask(s, kind, i, r, first)
    local st, d, now = state(s), s.mission[kind][i + 1], GetGameTimer()
    local from, beside = centre(s, d, r)
    local to = nearestPlayer(s, from)
    if not to then return end
    st.token = (st.token or 0) + 1
    st.ask[kind .. i] = { token = st.token, src = to, at = now, kind = kind, i = i, from = from, first = first,
                          range = math.max(r.range or 0, (r.min or 0) + 50.0) }
    TriggerClientEvent('pd_mission:client:waveSpot', to, s.id, st.token,
        { from = from, heading = d.heading or 0.0, range = (r.range or 0) + 0.0, min = (r.min or 0) + 0.0,
          beside = beside, car = kind == 'vehicles', air = d.type == 'heli' or beside and d.type == 'plane' })
end

--- One that comes near something the first time too (`beside`: GET_VEHICLE_FMMC_SPAWN_LOCATION): is its place still being
--- looked for? None found: its own.
function Waves.finds(s, kind, i)
    local st, now, key = state(s), GetGameTimer(), kind .. i
    s.firstAt, st.since = s.firstAt or {}, st.since or {}
    st.since[key] = st.since[key] or now
    if s.firstAt[key] or now - st.since[key] > FIRST_MS then return false end
    local a = st.ask[key]
    if not a or now - a.at > ASK_MS then ask(s, kind, i, s.mission[kind][i + 1].beside, true) end
    return true
end

--- A player's game found room for one it was asked about.
function Waves.spot(s, src, token, at)
    for key, a in pairs(state(s).ask) do
        if a.token == token and a.src == src then
            if type(at) ~= 'table' then a.at = GetGameTimer() - ASK_MS + AGAIN_MS return end
            local x, y, z, w = tonumber(at[1]), tonumber(at[2]), tonumber(at[3]), tonumber(at[4])
            if not (x and y and z and w) or x ~= x or y ~= y or z ~= z or w ~= w then return end
            local p = vec3(x, y, z)
            local flat = #(p.xy - a.from.xy)
            if a.first then
                state(s).ask[key] = nil
                if flat <= a.range + SLACK then s.firstAt[key] = vec4(x, y, z, w) end
                return
            end
            if flat > a.range + SLACK or not Rules.gone(s, a.kind, a.i) or not Waves.comesBack(s, a.kind, a.i) then
                state(s).ask[key] = nil
                return
            end
            return comeBack(s, a.kind, a.i, vec4(x, y, z, w))
        end
    end
end

--- Every tick of the rules.
function Waves.tick(s)
    local st, now = state(s), GetGameTimer()
    for n = #st.old, 1, -1 do
        local o = st.old[n]
        if not DoesEntityExist(o.e) then
            table.remove(st.old, n)
        elseif now - o.at > BODY_MS then
            local by = nearestPlayer(s, GetEntityCoords(o.e))
            if not by or #(GetEntityCoords(GetPlayerPed(by)) - GetEntityCoords(o.e)) > BODY_RANGE then
                DeleteEntity(o.e)
                table.remove(st.old, n)
            end
        end
    end
    for _, kind in ipairs({ 'vehicles', 'peds' }) do
        for idx, d in ipairs(s.mission[kind]) do
            local i = idx - 1
            if d.respawn and s.spawned[kind][i] and Rules.gone(s, kind, i) and Waves.comesBack(s, kind, i) then
                local car = kind == 'peds' and (d.vehicle or -1) >= 0 and d.vehicle
                if car then
                    local v = s:entity('vehicles', car)
                    local seat = v and not Rules.gone(s, 'vehicles', car) and seatBack(s, v, d)
                    if seat then
                        local p = GetEntityCoords(v)
                        comeBack(s, kind, i, vec4(p.x, p.y, p.z, GetEntityHeading(v)), seat)
                    end
                else
                    local key = kind .. i
                    local a = st.ask[key]
                    if not a or now - a.at > ASK_MS then
                        ask(s, kind, i, d.respawn)
                    end
                end
            end
        end
    end
end

function Waves.clear(s)
    for _, o in ipairs(s.waves and s.waves.old or {}) do if DoesEntityExist(o.e) then DeleteEntity(o.e) end end
    s.waves, s.comeAt, s.comeSeat, s.firstAt = nil, nil, nil, nil
end
