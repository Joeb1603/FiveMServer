-- DEV: which points around OPEN_TARGET (at OPEN_RADIUS) are open floor a ped can stand on.
-- Sets OPEN_STAND = true to teleport to the best one facing the target.
local target = OPEN_TARGET
local radius = OPEN_RADIUS or 1.3
local ped = PlayerPedId()
local results = {}
for i = 0, 15 do
    local a = math.rad(i * 22.5)
    local x, y = target.x + math.sin(a) * radius, target.y + math.cos(a) * radius
    local found, groundZ = GetGroundZFor_3dCoord(x, y, target.z + 0.5, false)
    local entry = { dir = i * 22.5, x = x, y = y, ground = found and groundZ or false }
    if found and math.abs(groundZ - (OPEN_FLOOR or target.z - 1.0)) < 0.4 then
        local h = StartShapeTestCapsule(x, y, groundZ + 0.4, x, y, groundZ + 1.6, 0.3, 1 + 16, ped, 7)
        local _, hit = GetShapeTestResult(h)
        while hit == nil do Wait(0) _, hit = GetShapeTestResult(h) end
        local _, hit2 = GetShapeTestResult(h)
        entry.blocked = hit == 1 or hit == true or hit2 == 1
    else
        entry.blocked = true
    end
    results[#results + 1] = entry
end
return results
