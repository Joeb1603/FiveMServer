-- Regions: is a point, a player or an object inside an area, and which objects of some models are in it.
-- Shared by every feature (Joe, 2026-11-29: "knowing if a player is in a region, detecting till models in a
-- region etc"). Two ways to use it:
--   * include the file ('@pd_core/shared/regions.lua' in a resource's shared_scripts, before its own files) and
--     call Regions.* directly: no export call per check, for anything run every frame;
--   * or call pd_core's exports: inRegion(region, pos), entityInRegion(region, entity), objectsInRegion(region,
--     models), tillsInRegion(region) (client), playersInRegion(region) (server).
--
-- A region is a plain table, so it can be sent through events and exports:
--   { boxes = { { a = vec3, b = vec3, width = n }, ... },   -- the game's angled areas (IS_ENTITY_IN_ANGLED_AREA:
--                                                             -- a strip from a to b, `width` wide, between their heights)
--     spheres = { { c = vec3, r = n, h = n? }, ... },       -- a ball, or with `h` an upright cylinder that tall
--                                                             -- either way of c.z
--     anchor = vec3?, sameInterior = true? }                -- client: an entity also has to be in the same
--                                                             -- interior as the anchor (0 for outdoors)
-- A point is inside when it is inside any of its boxes or spheres.

Regions = Regions or {}

--- The till models of the map (every till prop the game has, and the one Rockstar's hold-up scene animates).
Regions.TILLS = {
    'prop_till_01', 'prop_till_01_dam', 'prop_till_02', 'prop_till_03', 'p_till_01_s',
}

function Regions.box(a, b, width) return { a = a, b = b, width = width } end
function Regions.sphere(c, r, h) return { c = c, r = r, h = h } end

--- The game's IS_ENTITY_IN_ANGLED_AREA for a point.
function Regions.inBox(box, pos)
    if not box then return false end
    local zMin, zMax = math.min(box.a.z, box.b.z), math.max(box.a.z, box.b.z)
    if pos.z < zMin or pos.z > zMax then return false end
    local ax, ay = box.a.x, box.a.y
    local dx, dy = box.b.x - ax, box.b.y - ay
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.001 then return false end
    local along = ((pos.x - ax) * dx + (pos.y - ay) * dy) / length
    if along < 0.0 or along > length then return false end
    return math.abs((pos.x - ax) * dy - (pos.y - ay) * dx) / length <= box.width / 2
end

function Regions.inSphere(sphere, pos)
    local dx, dy, dz = pos.x - sphere.c.x, pos.y - sphere.c.y, pos.z - sphere.c.z
    if sphere.h then return dx * dx + dy * dy <= sphere.r * sphere.r and math.abs(dz) <= sphere.h end
    return dx * dx + dy * dy + dz * dz <= sphere.r * sphere.r
end

--- Is a point inside the region?
function Regions.contains(region, pos)
    if not region or not pos then return false end
    for _, box in ipairs(region.boxes or {}) do
        if Regions.inBox(box, pos) then return true end
    end
    for _, sphere in ipairs(region.spheres or {}) do
        if Regions.inSphere(sphere, pos) then return true end
    end
    return false
end

--- A point near the middle of the region and how far out it reaches, for a quick distance test first.
function Regions.bounds(region)
    if region._centre then return region._centre, region._reach end
    local sx, sy, sz, n, points = 0.0, 0.0, 0.0, 0, {}
    for _, box in ipairs(region.boxes or {}) do
        points[#points + 1] = { box.a, box.width / 2 }
        points[#points + 1] = { box.b, box.width / 2 }
    end
    for _, sphere in ipairs(region.spheres or {}) do
        -- a cylinder reaches its rim at the top
        points[#points + 1] = { sphere.c, sphere.h and math.sqrt(sphere.r * sphere.r + sphere.h * sphere.h) or sphere.r }
    end
    for _, p in ipairs(points) do sx, sy, sz, n = sx + p[1].x, sy + p[1].y, sz + p[1].z, n + 1 end
    if n == 0 then return nil, 0 end
    local centre, reach = vec3(sx / n, sy / n, sz / n), 0.0
    for _, p in ipairs(points) do reach = math.max(reach, #(p[1] - centre) + p[2]) end
    region._centre, region._reach = centre, reach
    return centre, reach
end

if not IsDuplicityVersion() then
    -- model list -> { [hash] = name }. Weak: a call through the export brings a new copy of its list every time.
    local hashes = setmetatable({}, { __mode = 'k' })

    local function modelSet(models)
        local set = hashes[models]
        if set then return set end
        set = {}
        for _, model in ipairs(models) do
            if type(model) == 'number' then set[model] = model else set[joaat(model)] = model end
        end
        hashes[models] = set
        return set
    end

    --- Is an entity inside the region (and, if the region asks, in the same interior as its anchor)?
    function Regions.entityIn(region, entity)
        if not entity or entity == 0 or not DoesEntityExist(entity) then return false end
        if not Regions.contains(region, GetEntityCoords(entity)) then return false end
        if region.sameInterior and region.anchor then
            local a = region.anchor
            if GetInteriorFromEntity(entity) ~= GetInteriorAtCoords(a.x, a.y, a.z) then return false end
        end
        return true
    end

    --- Is the local player in the region?
    function Regions.playerIn(region)
        return Regions.entityIn(region, PlayerPedId())
    end

    --- Every object of these models in the region, nearest the region's middle first:
    --- { entity, model (hash), name, pos, heading, networked }. `models` is a list of names or hashes.
    function Regions.objectsIn(region, models)
        local set = modelSet(models)
        local centre, reach = Regions.bounds(region)
        local found = {}
        if not centre then return found end
        for _, object in ipairs(GetGamePool('CObject')) do
            local model = GetEntityModel(object)
            if set[model] then
                local pos = GetEntityCoords(object)
                if #(pos - centre) <= reach and Regions.entityIn(region, object) then
                    found[#found + 1] = {
                        entity = object, model = model, name = set[model], pos = pos,
                        heading = GetEntityHeading(object), networked = NetworkGetEntityIsNetworked(object) and true or false,
                        dist = #(pos - centre),
                    }
                end
            end
        end
        table.sort(found, function(x, y) return x.dist < y.dist end)
        return found
    end

    --- The map's tills in the region (not ones a script made: those are networked).
    function Regions.tillsIn(region)
        local tills = {}
        for _, till in ipairs(Regions.objectsIn(region, Regions.TILLS)) do
            if not till.networked then tills[#tills + 1] = till end
        end
        return tills
    end
else
    --- The server ids of the players in the region.
    function Regions.playersIn(region)
        local found = {}
        for _, id in ipairs(GetPlayers()) do
            local ped = GetPlayerPed(id)
            if ped ~= 0 and Regions.contains(region, GetEntityCoords(ped)) then found[#found + 1] = tonumber(id) end
        end
        return found
    end
end

-- pd_core's exports, for resources that don't include this file (only registered by pd_core itself).
if GetCurrentResourceName() == 'pd_core' then
    exports('inRegion', function(region, pos) return Regions.contains(region, pos) end)
    if IsDuplicityVersion() then
        exports('playersInRegion', function(region) return Regions.playersIn(region) end)
    else
        exports('entityInRegion', function(region, entity) return Regions.entityIn(region, entity) end)
        exports('objectsInRegion', function(region, models) return Regions.objectsIn(region, models) end)
        exports('tillsInRegion', function(region) return Regions.tillsIn(region) end)
    end
end
