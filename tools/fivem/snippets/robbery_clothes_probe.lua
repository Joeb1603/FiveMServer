-- CLIENT. pd_robbery: heights of whatever is in front of a clothes shop assistant's spot (the counter), to
-- place the cash bag. Prefix `KEEPER = vec4(x, y, z, heading)`. Stand near first (robbery_clothes_look).
-- Returns rows of surface heights above the keeper's floor: one row per `right` offset, columns = forward
-- 0.2 .. 1.8 in steps of 0.2.
local k = KEEPER
local function world(right, forward, up)
    local h = math.rad(k.w)
    return vec3(k.x + right * math.cos(h) - forward * math.sin(h), k.y + right * math.sin(h) + forward * math.cos(h), k.z + up)
end
local out = {}
for _, right in ipairs({ -1.6, -1.2, -0.8, -0.4, 0.0, 0.4, 0.8, 1.2, 1.6 }) do
    local row = {}
    for i = 1, 9 do
        local forward = i * 0.2
        local from, to = world(right, forward, 1.9), world(right, forward, -0.3)
        local ray = StartExpensiveSynchronousShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z, 1 | 16, PlayerPedId(), 7)
        local _, hit, coords = GetShapeTestResult(ray)
        row[#row + 1] = hit == 1 and ('%.2f'):format(coords.z - k.z) or '----'
    end
    out[#out + 1] = ('right %+.1f: %s'):format(right, table.concat(row, ' '))
end
return out
