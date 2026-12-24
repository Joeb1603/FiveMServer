-- The missions as tools/heist/build.py writes them (data/missions/<root id>.json) and Rockstar's constants the
-- engine names things by (data/fmmc.json). Their indices stay 0-based in every message and state bag; the JSON
-- arrays are Lua arrays, so data lookups add 1.

Mission = Mission or {}
local RES = GetCurrentResourceName()
local cache = {}

Mission.fmmc = json.decode(LoadResourceFile(RES, 'data/fmmc.json'))
Mission.MAX_RULES = Mission.fmmc.maxRules
Mission.IGNORE = Mission.fmmc.priorityIgnore

--- name (without their prefix) -> value, from one of fmmc.json's tables
local function byName(tbl, prefix)
    local out = {}
    for value, name in pairs(tbl) do out[name:gsub('^' .. prefix, '')] = tonumber(value) end
    return out
end

Mission.LOGIC = byName(Mission.fmmc.logic, 'FMMC_OBJECTIVE_LOGIC_')        -- GO_TO = 4, GET_AND_DELIVER = 1...
Mission.SPAWN = byName(Mission.fmmc.spawn, 'ciOBJECTIVE_SPAWN_LIMIT_')     -- OFF = 0, ON = 1...
Mission.DROP = byName(Mission.fmmc.dropOff, 'ciFMMC_DROP_OFF_TYPE_')       -- CYLINDER, VEHICLE, LEADER_GARAGE...
Mission.RELATION = byName(Mission.fmmc.relation, 'ciPED_RELATION_SHIP_')   -- HATE = 0, DISLIKE = 1, LIKE = 2
--- Their SHOULD_AGRO_FAIL_FOR_TEAM: does a ped with this `aggro` watch for a team at this rule (0-based)?
function Mission.aggroOn(a, team, rule, midpoint)
    local on = a.on[team + 1]
    if not on then return false end
    local at, when, mid = on[1], on[2], on[3]
    if rule == at then
        if not mid then return true end
        if when == 1 then return midpoint end
        return not midpoint
    end
    return when == 1 and rule > at or when == 2 and rule < at
end

--- A player's real wanted level, from their state bags: 0 while the stars are a rule's `fake` ones, which bring no
--- police and needn't be lost (client/police.lua shares those as pdFakeWanted).
function Mission.wantedLevel(bag)
    local level = bag.pdWanted or 0
    return level ~= (bag.pdFakeWanted or 0) and level or 0
end

Mission.logicName = {}
for name, value in pairs(Mission.LOGIC) do Mission.logicName[value] = name end

Mission.KINDS = { 'peds', 'vehicles', 'objects', 'locations', 'playerRules' }

--- One mission's data, or nil if there is no such mission.
function Mission.load(root)
    if type(root) ~= 'string' or not root:match('^[%w_%-]+$') then return nil end
    if cache[root] == nil then
        local raw = LoadResourceFile(RES, ('data/missions/%s.json'):format(root))
        cache[root] = raw and json.decode(raw) or false
    end
    return cache[root] or nil
end

function Mission.vec(t)
    return t and vec3(t[1] + 0.0, t[2] + 0.0, t[3] + 0.0) or vec3(0.0, 0.0, 0.0)
end

function Mission.isZero(t)
    return not t or (t[1] == 0 and t[2] == 0 and t[3] == 0)
end

--- An angled area as the game's: a box from one end's face to the other's, `width` across, between the ends' z.
function Mission.inAngledArea(p, a, b, width)
    local dx, dy = b.x - a.x, b.y - a.y
    local len2 = dx * dx + dy * dy
    if len2 == 0 then return false end
    local t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2
    local across = math.abs((p.x - a.x) * dy - (p.y - a.y) * dx) / math.sqrt(len2)
    return t >= 0 and t <= 1 and across <= width / 2 and p.z >= math.min(a.z, b.z) and p.z <= math.max(a.z, b.z)
end

function Mission.inCylinder(p, centre, radius, height)
    return #(vec2(p.x, p.y) - vec2(centre.x, centre.y)) <= radius and math.abs(p.z - centre.z) <= (height or math.max(radius, 3.0))
end

--- Is p in a drop-off { type, pos, pos2, radius, garages } (vectors)? Not one that is a vehicle.
function Mission.inDrop(d, p)
    if d.type == Mission.DROP.AREA then         -- their IS_ENTITY_IN_ANGLED_AREA(vDropOff, vDropOff2, radius as the width)
        return d.pos ~= nil and d.pos2 ~= nil and Mission.inAngledArea(p, d.pos, d.pos2, d.radius)
    end
    if d.type == Mission.DROP.SPHERE then return d.pos ~= nil and #(p - d.pos) < d.radius end
    if d.type == Mission.DROP.LEADER_GARAGE or d.type == Mission.DROP.PROPERTY then
        for _, g in ipairs(d.garages or {}) do
            if Mission.inCylinder(p, g, d.radius) then return true end
        end
        return false
    end
    return d.pos ~= nil and Mission.inCylinder(p, d.pos, d.radius)
end

--- Is p in a place of the mission: its angled area, or the sphere round its position (or round `centre`, when it moves)?
function Mission.inShape(d, p, centre)
    if d.area then return Mission.inAngledArea(p, Mission.vec(d.area[1]), Mission.vec(d.area[2]), d.area[3] + 0.0) end
    return #(p - (centre or Mission.vec(d.pos))) < (d.radius or 3.0) + 0.0
end

--- Its middle.
function Mission.centre(d)
    if d.area then return (Mission.vec(d.area[1]) + Mission.vec(d.area[2])) / 2 end
    return Mission.vec(d.pos)
end

--- An objective's current (priority, logic) for a team, given its cursor in the chain (1-based), or nil.
function Mission.current(chain, cursor)
    local entry = chain and chain[cursor or 1]
    if entry then return entry[1], entry[2] end
end
