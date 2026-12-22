-- Vehicle damage that persists (ROADMAP item 1): the server side of client/damage.lua.
-- The client controlling an owned car (state `vehicleid`) reports its damage as it changes; the latest is
-- written into the car's record (player_vehicles.mods: ox_lib's health and part keys plus `pdDamage`) at most
-- every WRITE_MS, and at once when the car leaves the world (PV.returnToGarage). So the record always holds
-- the car as it was last seen, however it leaves: into a garage, its owner logging off, the server stopping.
-- Health numbers are read here from the synced car; the parts and dents are the client's (whole numbers only,
-- bounded). A car made from its record gets `pdDmgBy = -1` (Damage.made) until its dresser has put it back.

Damage = {}

local WRITE_MS = 2000
local pending = {}       -- vehicle id -> { snap, parts, health, at }
local lastWrite = {}     -- vehicle id -> GetGameTimer()

local function int(v, lo, hi)
    v = math.tointeger(tonumber(v) and math.floor(tonumber(v) + 0.5))
    if not v or v < lo or v > hi then return nil end
    return v
end

local function list(t, max, each)
    local out = {}
    if type(t) ~= 'table' then return out end
    for _, v in ipairs(t) do
        if #out >= max then break end
        local c = each(v)
        if c ~= nil then out[#out + 1] = c end
    end
    return out
end

--- A client's pdDamage, checked: anything malformed is dropped.
function Damage.clean(s)
    if type(s) ~= 'table' then return nil end
    local out = { v = 1 }
    out.dents = list(s.dents, 600, function(d)
        if type(d) ~= 'table' then return nil end
        local x, y, z, depth = int(d[1], -1500, 1500), int(d[2], -1500, 1500), int(d[3], -800, 800), int(d[4], 0, 2000)
        if x and y and z and depth then return { x, y, z, depth } end
    end)
    out.holes = list(s.holes, 60, function(h)
        if type(h) ~= 'table' then return nil end
        local v = {}
        for i = 1, 6 do
            v[i] = int(h[i], i <= 3 and -1500 or -101, i <= 3 and 1500 or 101)
            if not v[i] then return nil end
        end
        return v
    end)
    -- The hits that rebuild the dents on a clean car (client/damage.lua Damage.recipe): x, y, z (cm), force * 100
    -- (at most 20), round; rv its version (client/damage.lua RECIPE_V; none before 2026-12-07).
    out.recipe = list(s.recipe, 800, function(h)
        if type(h) ~= 'table' then return nil end
        local x, y, z, f, r = int(h[1], -1500, 1500), int(h[2], -1500, 1500), int(h[3], -800, 800), int(h[4], 1, 2000), int(h[5], 0, 100)
        if x and y and z and f and r then return { x, y, z, f, r } end
    end)
    -- Scrapes (client/damage.lua): point (cm), the way it slid (* 100), strength 1-3.
    out.scrapes = list(s.scrapes, 40, function(h)
        if type(h) ~= 'table' then return nil end
        local v = {}
        for i = 1, 7 do
            v[i] = int(h[i], i <= 3 and -1500 or i <= 6 and -101 or 1, i <= 3 and 1500 or i <= 6 and 101 or 3)
            if not v[i] then return nil end
        end
        return v
    end)
    out.windows = list(s.windows, 8, function(i) return int(i, 0, 7) end)
    out.cracked = list(s.cracked, 2, function(i) return int(i, 6, 7) end)
    out.enveff = int(s.enveff, 0, 100)
    out.rv = int(s.rv, 0, 100)
    out.lights = {}
    if type(s.lights) == 'table' then
        out.lights.l = s.lights.l == true or nil
        out.lights.r = s.lights.r == true or nil
    end
    out.bumpers = {}
    if type(s.bumpers) == 'table' then
        for _, k in ipairs({ 'f', 'r' }) do
            if s.bumpers[k] == 'off' or s.bumpers[k] == 'loose' then out.bumpers[k] = s.bumpers[k] end
        end
    end
    return out
end

--- ox_lib's part lists from a client report (windows / doors: indices; tyres: index -> 1 | 2 | 3).
function Damage.cleanParts(reported)
    local out = { windows = {}, doors = {}, tyres = {} }
    if type(reported) ~= 'table' then return out end
    out.windows = list(reported.windows, 8, function(i) return int(i, 0, 7) end)
    out.doors = list(reported.doors, 8, function(i) return int(i, 0, 7) end)
    if type(reported.tyres) == 'table' then
        for k, v in pairs(reported.tyres) do
            local wheel, state = int(k, 0, 9), int(v, 1, 3)
            if wheel and state then out.tyres[tostring(wheel)] = state end
        end
    end
    return out
end

--- The health numbers as the server sees the car.
function Damage.health(veh)
    return {
        bodyHealth = math.floor(GetVehicleBodyHealth(veh) + 0.5),
        engineHealth = math.floor(GetVehicleEngineHealth(veh) + 0.5),
        tankHealth = math.floor(GetVehiclePetrolTankHealth(veh) + 0.5),
        dirtLevel = math.floor(GetVehicleDirtLevel(veh) + 0.5),
    }
end

--- leaving: the resource is stopping, and a wait for the database would never come back.
local function write(id, leaving)
    local p = pending[id]
    if not p then return end
    pending[id] = nil
    lastWrite[id] = GetGameTimer()
    local h = p.health
    -- JSON_SET keeps every other key of the record (pd_carmod's parts, the plate...).
    local run = leaving and MySQL.query or MySQL.query.await
    run([[UPDATE player_vehicles SET mods = JSON_SET(COALESCE(NULLIF(mods, ''), '{}'),
        '$.pdDamage', JSON_EXTRACT(?, '$'), '$.windows', JSON_EXTRACT(?, '$'), '$.doors', JSON_EXTRACT(?, '$'),
        '$.tyres', JSON_EXTRACT(?, '$'), '$.bodyHealth', ?, '$.engineHealth', ?, '$.tankHealth', ?, '$.dirtLevel', ?)
        WHERE id = ?]], {
        json.encode(p.snap), json.encode(p.parts.windows), json.encode(p.parts.doors),
        next(p.parts.tyres) and json.encode(p.parts.tyres) or '{}',
        h.bodyHealth, h.engineHealth, h.tankHealth, h.dirtLevel, id })
end

--- Note a car's damage; written within WRITE_MS (now = at once).
function Damage.note(id, snap, parts, health, now)
    pending[id] = { snap = snap, parts = parts, health = health }
    if now or GetGameTimer() - (lastWrite[id] or 0) >= WRITE_MS then write(id) end
end

--- The car is leaving the world (deleted): write what is known now, with its health as the server sees it.
function Damage.flush(veh, leaving)
    if not veh or not DoesEntityExist(veh) then return end
    local id = Entity(veh).state.vehicleid
    if not id then return end
    local h = Damage.health(veh)
    if pending[id] then
        pending[id].health = h
        write(id, leaving)
    elseif Entity(veh).state.pdDmgBy ~= -1 then
        local run = leaving and MySQL.query or MySQL.query.await
        run([[UPDATE player_vehicles SET mods = JSON_SET(COALESCE(NULLIF(mods, ''), '{}'), '$.bodyHealth', ?,
            '$.engineHealth', ?, '$.tankHealth', ?, '$.dirtLevel', ?) WHERE id = ?]],
            { h.bodyHealth, h.engineHealth, h.tankHealth, h.dirtLevel, id })
    end
end

CreateThread(function()
    while true do
        Wait(500)
        local now = GetGameTimer()
        local due = {}      -- a copy: write() waits, and reports come in meanwhile
        for id in pairs(pending) do
            if now - (lastWrite[id] or 0) >= WRITE_MS then due[#due + 1] = id end
        end
        for _, id in ipairs(due) do
            local ok, err = pcall(write, id)
            if not ok then print(('^1[pd_property] damage of vehicle %s not saved: %s^7'):format(id, tostring(err))) end
        end
    end
end)

RegisterNetEvent('pd_property:server:damage', function(net, snap, reported)
    local src = source
    local veh = NetworkGetEntityFromNetworkId(tonumber(net) or 0)
    if veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then return end
    if NetworkGetEntityOwner(veh) ~= src then return end
    local st = Entity(veh).state
    local id = st.vehicleid
    if not id or st.pdDmgBy == -1 then return end
    if st.pdDmgBy and st.pdDmgBy ~= src then return end
    local s = Damage.clean(snap)
    if not s then return end
    Damage.note(id, s, Damage.cleanParts(reported), Damage.health(veh))
end)

--- Another player's game has the car now and takes over reporting its damage: what is saved of it, which that
--- game keeps as the least the car has (its own copy shows the network's few damage levels). nil: not theirs.
lib.callback.register('pd_property:takeDamage', function(src, net)
    local veh = NetworkGetEntityFromNetworkId(tonumber(net) or 0)
    if veh == 0 or not DoesEntityExist(veh) or NetworkGetEntityOwner(veh) ~= src then return nil end
    local st = Entity(veh).state
    local id = st.vehicleid
    if not id or st.pdDmgBy == -1 then return nil end
    if pending[id] then write(id) end
    local row = MySQL.single.await('SELECT mods FROM player_vehicles WHERE id = ?', { id })
    if not row or not DoesEntityExist(veh) or NetworkGetEntityOwner(veh) ~= src or st.pdDmgBy == -1 then return nil end
    local ok, props = pcall(json.decode, row.mods or '{}')
    props = ok and type(props) == 'table' and props or {}
    st:set('pdDmgBy', src, true)
    return { pdDamage = props.pdDamage or {}, windows = props.windows, doors = props.doors, tyres = props.tyres,
             bodyHealth = props.bodyHealth, engineHealth = props.engineHealth, tankHealth = props.tankHealth }
end)

-- A delivered car (state pdDress) is dressed once: the look goes from it when its first dresser is done, or the
-- next player to control it would put it back to how it was delivered.
AddStateBagChangeHandler('pdDmgBy', '', function(bagName, _, value)
    if type(value) ~= 'number' or value == -1 then return end
    local veh = GetEntityFromStateBagName(bagName)
    if veh ~= 0 and DoesEntityExist(veh) and Entity(veh).state.pdDress then Entity(veh).state:set('pdDress', nil, true) end
end)

--- The record was just written whole (driven into a garage): an older report must not land on it after.
function Damage.drop(id) pending[id] = nil end

--- A car was just made from its record: no damage reports until its dresser put the damage back; other
--- players' games draw its bullet holes (state `pdHoles`).
function Damage.made(veh, props)
    local st = Entity(veh).state
    st:set('pdDmgBy', -1, true)
    local holes = type(props) == 'table' and type(props.pdDamage) == 'table' and props.pdDamage.holes
    if type(holes) == 'table' and #holes > 0 then st:set('pdHoles', holes, true) end
end

--- A claim's replacement car (Mors Mutual, as Online's): a new car, nothing broken.
function Damage.clear(id)
    pending[id] = nil
    MySQL.query.await([[UPDATE player_vehicles SET mods = JSON_SET(COALESCE(NULLIF(mods, ''), '{}'),
        '$.pdDamage', JSON_EXTRACT('{}', '$'), '$.windows', JSON_EXTRACT('[]', '$'), '$.doors', JSON_EXTRACT('[]', '$'),
        '$.tyres', JSON_EXTRACT('{}', '$'), '$.bodyHealth', 1000, '$.engineHealth', 1000, '$.tankHealth', 1000,
        '$.dirtLevel', 0) WHERE id = ?]], { id })
end

--- pd_carmod's repair, paid for: the record is a whole car again, and no older report lands on it.
exports('repaired', function(id) if tonumber(id) then Damage.clear(tonumber(id)) end end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for id in pairs(pending) do write(id, true) end
end)
