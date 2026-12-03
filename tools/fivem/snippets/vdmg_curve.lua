-- Vehicle damage probe: the dent depth SetVehicleDamage(offset, F, R) leaves, on fresh local cars.
--   MODEL='sultan' AT={x,y,z} (offset: 'front' = middle of the front, or a table) TRIES={{F,R,focus},...}
--   REPEAT=n (the same hit n times on the one car, reading after each)
local model = joaat(MODEL or 'sultan')
RequestModel(model)
local t = GetGameTimer() + 5000
while not HasModelLoaded(model) and GetGameTimer() < t do Wait(0) end
local ped = PlayerPedId()
local base = GetOffsetFromEntityInWorldCoords(ped, 0.0, 12.0, 0.5)
local min, max = GetModelDimensions(model)
local at = AT
if at == 'front' then at = { 0.0, max.y, (min.z + max.z) / 2 } end
local results = {}
for _, try in ipairs(TRIES) do
    local v = CreateVehicle(model, base.x, base.y, base.z, GetEntityHeading(ped) + 90.0, false, false)
    SetVehicleOnGroundProperly(v)
    Wait(200)
    local reads = {}
    for _ = 1, (REPEAT or 1) do
        SetVehicleDamage(v, at[1] + 0.0, at[2] + 0.0, at[3] + 0.0, try[1] + 0.0, try[2] + 0.0, try[3] == true)
        Wait(WAITMS or 50)
        local d = GetVehicleDeformationAtPos(v, at[1] + 0.0, at[2] + 0.0, at[3] + 0.0)
        reads[#reads + 1] = math.floor(#d * 1000) / 1000
    end
    -- how far the dent reaches: the deformation along the car from the hit
    local spread = {}
    for k = 0, 6 do
        local y = max.y - (max.y - min.y) * k / 6
        local d = GetVehicleDeformationAtPos(v, at[1] + 0.0, y, at[3] + 0.0)
        spread[#spread + 1] = math.floor(#d * 1000) / 1000
    end
    results[#results + 1] = { F = try[1], R = try[2], focus = try[3], reads = reads, spread = spread,
        body = GetVehicleBodyHealth(v), engine = GetVehicleEngineHealth(v), doorsOff = (function()
            local n = 0 for i = 0, 5 do if IsVehicleDoorDamaged(v, i) then n = n + 1 end end return n end)(),
        windowsOut = (function() local n = 0 for i = 0, 7 do if not IsVehicleWindowIntact(v, i) then n = n + 1 end end return n end)() }
    if not KEEP then DeleteEntity(v) end
end
SetModelAsNoLongerNeeded(model)
return results
