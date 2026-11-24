-- Is there water at these points, and how high is the ground? Prefix: PTS={ {x,y,z}, ... }
local out = {}
for _, q in ipairs(PTS or {}) do
    local x, y, z = q[1] + 0.0, q[2] + 0.0, (q[3] or 50) + 0.0
    local okG, gz = GetGroundZFor_3dCoord(x, y, z + 50.0, false)
    local hm = GetHeightmapBottomZForPosition(x, y)
    local wet, wz = GetWaterHeight(x, y, (okG and gz or hm) + 2.0)
    out[#out + 1] = { at = { x, y }, ground = okG and gz or nil, heightmap = hm, water = wet and wz or nil }
end
return out
