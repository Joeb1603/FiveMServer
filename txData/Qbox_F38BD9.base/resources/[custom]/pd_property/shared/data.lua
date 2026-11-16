-- Rockstar's property data, as tools/property/build.py wrote it (data/property.json): Online's property table
-- (mpProperties: entrances, house, garage per property), every data function their property scripts call,
-- tabulated by argument (Prop.t('GET_PROPERTY_SIZE_TYPE', id)), their six cutscenes, and our rules.
-- JSON arrays of theirs come as objects keyed "0", "1"...; vectors as {x, y, z} (a vector only partly set
-- has only those keys; one never set is the number 0).

Prop = Prop or {}

local raw = LoadResourceFile(GetCurrentResourceName(), 'data/property.json')
local D = raw and json.decode(raw) or { properties = {}, tables = {}, scenes = {}, rules = { sold = {}, aptSlots = {} } }
Prop.data = D
Prop.version = D.version or 'missing'

Prop.SOLD = {}
for _, id in ipairs(D.rules.sold) do Prop.SOLD[id] = true end
Prop.APT_SLOTS = D.rules.aptSlots         -- their apartment owned-slots, in their replace-menu order
Prop.BUCKET_BASE = D.rules.bucketBase or 20000
Prop.BUCKET_COUNT = D.rules.bucketCount or 2000

Prop.ENTRANCE_TYPE_HOUSE = 1
Prop.ENTRANCE_TYPE_GARAGE = 2
Prop.PROP_SIZE_TYPE_SMALL_APT = 4          -- their PROP_SIZE_TYPE_*: <4 is a garage only
Prop.PROP_SIZE_TYPE_LARGE_APT = 6

--- A vector of theirs as a vector3 (missing components are 0).
function Prop.vec(v)
    if type(v) ~= 'table' then return vector3(0.0, 0.0, 0.0) end
    return vector3((v.x or 0) + 0.0, (v.y or 0) + 0.0, (v.z or 0) + 0.0)
end

function Prop.isZero(v)
    return type(v) ~= 'table' or ((v.x or 0) == 0 and (v.y or 0) == 0 and (v.z or 0) == 0)
end

--- One of their arrays (an object keyed "0".."n") as a Lua list, keeping their index in `.index`.
function Prop.list(t, count)
    local out = {}
    if type(t) ~= 'table' then return out end
    local n = count or 64
    for i = 0, n - 1 do
        local v = t[tostring(i)]
        if v == nil and not count then break end
        out[#out + 1] = v
    end
    return out
end

--- mpProperties[id].
function Prop.prop(id)
    return D.properties[tostring(id)]
end

--- What their data function `name` answers for these arguments (booleans as 0/1, joined by ':').
function Prop.t(name, ...)
    local tab = D.tables[name]
    if not tab then return nil end
    local parts = { ... }
    for i = 1, #parts do
        local v = parts[i]
        if type(v) == 'boolean' then v = v and 1 or 0 end
        parts[i] = tostring(v)
    end
    return tab[table.concat(parts, ':')]
end

function Prop.building(id) return Prop.t('GET_PROPERTY_BUILDING', id) end
function Prop.sizeType(id) return Prop.t('GET_PROPERTY_SIZE_TYPE', id) or 0 end
function Prop.garageSize(id) return Prop.t('GET_PROPERTY_GARAGE_SIZE', id) or 0 end
function Prop.value(id) return Prop.t('GET_MP_PROPERTY_VALUE', id) or 0 end
function Prop.isGarageOnly(id) return Prop.t('IS_PROPERTY_ONLY_A_GARAGE', id) == true end
function Prop.isCustom(id) return Prop.t('IS_PROPERTY_CUSTOM_APARTMENT', id) == true end
function Prop.isStilt(id) return Prop.t('IS_PROPERTY_STILT_APARTMENT', id) == true end
function Prop.nameLabel(id) return Prop.t('GET_PROPERTY_NAME', id) or ('MP_PROP_' .. id) end

--- The properties of a building that we sell (GET_BUILDING_PROPERTIES), in their order.
function Prop.buildingProperties(building)
    local b = Prop.t('GET_BUILDING_PROPERTIES', building)
    local out = {}
    if not b then return out end
    for i = 0, (b.inumproperties or 0) - 1 do
        local id = b.ipropertiesinbuilding and b.ipropertiesinbuilding[tostring(i)]
        if id and Prop.SOLD[id] then out[#out + 1] = id end
    end
    return out
end

--- Every building with something we sell, and its world point (their script brain's launch point).
Prop.buildings = {}
for id in pairs(Prop.SOLD) do
    local b = Prop.building(id)
    if b and not Prop.buildings[b] then
        Prop.buildings[b] = { id = b, point = Prop.vec(Prop.t('GET_MP_PROPERTY_BUILDING_WORLD_POINT', b)) }
    end
end

--- mpProperties[id].entrance as a list (index = their entrance number + 1).
function Prop.entrances(id)
    local p = Prop.prop(id)
    if not p then return {} end
    return Prop.list(p.entrance, p.inumentrances or 0)
end

--- Their scene n (1 walk in, 2 on foot into the garage, 3 drive in, 4 walk out, 5 on foot out of the
--- garage, 6 drive out) for a building; scene 1 per entrance. {ok = their function's answer, scene = data}.
function Prop.scene(n, building, entrance)
    local s = D.scenes[tostring(n)]
    if not s then return nil end
    if n == 1 then return s[building .. ':' .. (entrance or 0)] end
    return s[tostring(building)]
end

--- Their IS_POINT_IN_ANGLED_AREA, worked out the game's way: the box whose base line runs from a to b
--- (z from a's to b's height), `width` across.
function Prop.inAngledArea(p, a, b, width)
    local ax, ay, bx, by = a.x, a.y, b.x, b.y
    local dx, dy = bx - ax, by - ay
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.0001 then return false end
    local ux, uy = dx / len, dy / len
    local px, py = p.x - ax, p.y - ay
    local along = px * ux + py * uy
    local across = -px * uy + py * ux
    local zmin, zmax = math.min(a.z, b.z), math.max(a.z, b.z)
    return along >= 0 and along <= len and math.abs(across) <= width / 2 and p.z >= zmin and p.z <= zmax
end

--- Their IS_HEADING_ACCEPTABLE_CORRECTED: is heading within `tolerance` degrees of `target`?
function Prop.headingOk(heading, target, tolerance)
    local d = (heading - target) % 360
    if d > 180 then d = d - 360 end
    return math.abs(d) <= tolerance
end
