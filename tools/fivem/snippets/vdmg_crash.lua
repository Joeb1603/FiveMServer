-- Vehicle damage probe: crash car VNET into whatever is ahead of it at SPEED m/s (a heading with a wall
-- 15-40 m away is searched first), then sample its deformation on a GRID. Returns where it hit.
local v = NetToVeh(VNET)
local p = GetEntityCoords(v)
local found
for h = 0, 350, 10 do
    local dir = vector3(-math.sin(math.rad(h)), math.cos(math.rad(h)), 0.0)
    local a = p + vector3(0, 0, 0.6)
    local b = a + dir * 40.0
    local ray = StartShapeTestRay(a.x, a.y, a.z, b.x, b.y, b.z, 1, v, 0)
    local _, hit, at = GetShapeTestResult(ray)
    while _ == 1 do Wait(0) _, hit, at = GetShapeTestResult(ray) end
    if hit == 1 and #(at - a) > 15.0 then found = { h = h, at = at } break end
end
if not found then return 'no wall' end
SetEntityHeading(v, found.h + 0.0)
SetVehicleOnGroundProperly(v)
Wait(100)
SetVehicleForwardSpeed(v, (SPEED or 15) + 0.0)
Wait(3000)
local min, max = GetModelDimensions(GetEntityModel(v))
local grid, out = GRID or { 5, 9, 4 }, {}
for i = 0, grid[1] - 1 do
    for j = 0, grid[2] - 1 do
        for k = 0, grid[3] - 1 do
            local o = vector3(min.x + (max.x - min.x) * i / (grid[1] - 1), min.y + (max.y - min.y) * j / (grid[2] - 1),
                min.z + (max.z - min.z) * k / (grid[3] - 1))
            local d = GetVehicleDeformationAtPos(v, o.x, o.y, o.z)
            if #d > 0.005 then out[#out + 1] = ('%d,%d,%d %.3f (%.2f %.2f %.2f)'):format(i, j, k, #d, d.x, d.y, d.z) end
        end
    end
end
return { wall = found, body = GetVehicleBodyHealth(v), engine = GetVehicleEngineHealth(v), points = out }
