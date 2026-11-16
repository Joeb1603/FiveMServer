-- Rotations of the objects within 3 m (prefix RADIUS=...) of the rendered camera (a gun turned in the gun shop, a car on a lift):
-- run it twice, before and while something turns, and compare.
local cam = GetFinalRenderedCamCoord()
local out = {}
for _, obj in ipairs(GetGamePool('CObject')) do
    local p = GetEntityCoords(obj)
    if #(p - cam) < (RADIUS or 3.0) then
        local r = GetEntityRotation(obj, 2)
        out[#out + 1] = ('%d %.1f,%.1f,%.1f'):format(obj, r.x, r.y, r.z)
    end
end
table.sort(out)
return out
