-- CLIENT. Every object within RADIUS (default 5 m) of AT (vec3; default the player), nearest first: archetype
-- name (when the game knows it), position, heading, and the top of its bounding box. Prefix
-- `AT = vec3(x, y, z) RADIUS = 5.0`.
local at = AT or GetEntityCoords(PlayerPedId())
local radius = RADIUS or 5.0
AT, RADIUS = nil, nil
local list = {}
for _, obj in ipairs(GetGamePool('CObject')) do
    local c = GetEntityCoords(obj)
    local d = #(c - at)
    if d < radius then
        local model = GetEntityModel(obj)
        local min, max = GetModelDimensions(model)
        local name = GetEntityArchetypeName(obj)
        list[#list + 1] = { d = d, text = ('%5.2f m  %-28s %8.2f %8.2f %6.2f  h%6.1f  top %.2f  size %.1fx%.1fx%.1f'):format(
            d, (name ~= '' and name) or ('0x%08X'):format(model & 0xFFFFFFFF), c.x, c.y, c.z, GetEntityHeading(obj),
            c.z + max.z, max.x - min.x, max.y - min.y, max.z - min.z) }
    end
end
table.sort(list, function(a, b) return a.d < b.d end)
local out = {}
for i, e in ipairs(list) do out[i] = e.text end
return out
