-- Vehicle damage probe: does a hit land when hits come fast, or with the car off screen?
-- For each GAP (ms between hits): a fresh local car at FRONT (metres ahead of the player; negative = behind),
-- N hits of force F at AT, then the dent read after each hit and SETTLE ms after the last.
local model = joaat(MODEL or 'sultan')
RequestModel(model)
while not HasModelLoaded(model) do Wait(0) end
local ped = PlayerPedId()
local out = {}
for _, gap in ipairs(GAPS or { 0, 16, 50, 100 }) do
    local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, (FRONT or 10.0) + 0.0, 0.5)
    local v = CreateVehicle(model, p.x, p.y, p.z, GetEntityHeading(ped) + 90.0, false, false)
    SetVehicleOnGroundProperly(v)
    if FREEZE then FreezeEntityPosition(v, true) end
    Wait(WARM or 300)
    local reads = {}
    for _ = 1, N or 4 do
        if ACTIVATE then ActivatePhysics(v) end
        SetVehicleDamage(v, AT[1] + 0.0, AT[2] + 0.0, AT[3] + 0.0, (F or 5) + 0.0, 1000.0, true)
        if gap > 0 then Wait(gap) else Wait(0) end
        reads[#reads + 1] = math.floor(#GetVehicleDeformationAtPos(v, AT[1] + 0.0, AT[2] + 0.0, AT[3] + 0.0) * 1000)
    end
    Wait(SETTLE or 500)
    reads[#reads + 1] = math.floor(#GetVehicleDeformationAtPos(v, AT[1] + 0.0, AT[2] + 0.0, AT[3] + 0.0) * 1000)
    out[#out + 1] = ('gap %d onscreen %s static %s: %s'):format(gap, tostring(IsEntityOnScreen(v)), tostring(IsEntityStatic(v)), table.concat(reads, ' '))
    DeleteEntity(v)
end
return out
