-- A wall to drive into: from the player's car (or the player), the headings with something solid at bumper
-- height MIN-MAX metres away and nothing low before it. Returns up to 6 { h, dist, hit, beyond } (beyond: a
-- point 5 m past the hit, a target to steer at).
local ped = PlayerPedId()
local veh = GetVehiclePedIsIn(ped, false)
local e = veh ~= 0 and veh or ped
local p = GetEntityCoords(e)
local out = {}
for h = 0, 355, 5 do
    local dir = vector3(-math.sin(math.rad(h)), math.cos(math.rad(h)), 0.0)
    local a = p + vector3(0.0, 0.0, 0.5)
    local b = a + dir * (MAX or 60.0)
    local ray = StartShapeTestRay(a.x, a.y, a.z, b.x, b.y, b.z, 1 + 16, e, 0)
    local st, hit, at = GetShapeTestResult(ray)
    while st == 1 do Wait(0) st, hit, at = GetShapeTestResult(ray) end
    if hit == 1 and #(at - a) > (MIN or 25.0) then
        local beyond = at + dir * 5.0
        out[#out + 1] = { h = h, dist = math.floor(#(at - a)), hit = at, beyond = { x = beyond.x, y = beyond.y } }
    end
end
table.sort(out, function(x, y) return x.dist < y.dist end)
local top = {}
for i = 1, math.min(6, #out) do top[i] = out[i] end
return top
