-- DEV: from FREE_POS (ped position), how far is it to the first obstacle in each direction (chest
-- height)? Helps pick a changing-spot heading with room for the camera in front of the ped.
local pos = FREE_POS
local ped = PlayerPedId()
local out = {}
for i = 0, 23 do
    local h = i * 15.0
    local r = math.rad(h)
    local dx, dy = -math.sin(r), math.cos(r)
    local from = vec3(pos.x, pos.y, pos.z + 0.3)
    local to = from + vec3(dx, dy, 0.0) * 6.0
    local handle = StartExpensiveSynchronousShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z, 1 + 16, ped, 7)
    local _, hit, at = GetShapeTestResult(handle)
    out[#out + 1] = ('%5.1f %s'):format(h, hit == 1 and ('%.2f'):format(#(at - from)) or '>6')
end
return out
