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

--- An objective's current (priority, logic) for a team, given its cursor in the chain (1-based), or nil.
function Mission.current(chain, cursor)
    local entry = chain and chain[cursor or 1]
    if entry then return entry[1], entry[2] end
end
