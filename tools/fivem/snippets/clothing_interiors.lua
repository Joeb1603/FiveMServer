-- For each clothing shop (the 14 illenium store coords): interior id, the interior's position and
-- rotation, and the shop coords as an offset from the interior, so one offset per layout can be reused.
local shops = {
    { 'discount', vec3(1693.2, 4828.11, 42.07) }, { 'ponsonbys', vec3(-705.5, -149.22, 37.42) },
    { 'suburban', vec3(-1192.61, -768.4, 17.32) }, { 'binco', vec3(425.91, -801.03, 29.49) },
    { 'ponsonbys', vec3(-168.73, -301.41, 39.73) }, { 'discount', vec3(75.39, -1398.28, 29.38) },
    { 'binco', vec3(-827.39, -1075.93, 11.33) }, { 'ponsonbys', vec3(-1445.86, -240.78, 49.82) },
    { 'discount', vec3(9.22, 6515.74, 31.88) }, { 'suburban', vec3(615.35, 2762.72, 42.09) },
    { 'discount', vec3(1191.61, 2710.91, 38.22) }, { 'suburban', vec3(-3171.32, 1043.56, 20.86) },
    { 'discount', vec3(-1105.52, 2707.79, 19.11) }, { 'suburban', vec3(124.82, -224.36, 54.56) },
}
local out = {}
for i, s in ipairs(shops) do
    local c = s[2]
    local interior = GetInteriorAtCoords(c.x, c.y, c.z)
    local entry = { i = i, brand = s[1], interior = interior }
    if interior ~= 0 then
        local pos = vec3(GetInteriorPosition(interior))
        local rx, ry, rz, rw = GetInteriorRotation(interior)
        local hash, ipos = GetInteriorLocationAndNamehash(interior)
        entry.pos = pos
        entry.rot = { rx, ry, rz, rw }
        entry.hash = hash
        -- heading of the interior from its quaternion (yaw only)
        local yaw = math.deg(math.atan(2 * (rw * rz + rx * ry), 1 - 2 * (ry * ry + rz * rz)))
        entry.yaw = yaw
        local d = c - pos
        local r = math.rad(-yaw)
        entry.local_offset = vec3(d.x * math.cos(r) - d.y * math.sin(r), d.x * math.sin(r) + d.y * math.cos(r), d.z)
        entry.ipos = ipos
    end
    out[#out + 1] = entry
end
return out
