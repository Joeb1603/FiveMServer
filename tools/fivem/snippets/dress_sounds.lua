-- Dev: which car-dressing operation makes a sound. A local Sultan 4 m in front of the player, then one operation
-- every 2.5 s (log in DRESSLOG with game times): RemoveVehicleWindow x8, SetVehicleTyreBurst x4, SetVehicleDoorBroken
-- (deleted) x2, SmashVehicleWindow x2 (on a fresh car's), SET_VEHICLE_DAMAGE heavy, SetVehicleOnGroundProperly from
-- 0.3 m up, FixVehicleWindow, a frozen car's dents. Run, record, read audiolevels against DRESSLOG.
DRESSLOG = {}
local function note(s) DRESSLOG[#DRESSLOG + 1] = GetGameTimer() .. ' ' .. s end
CreateThread(function()
    local m = joaat('sultan')
    RequestModel(m)
    while not HasModelLoaded(m) do Wait(0) end
    local ped = PlayerPedId()
    local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, 4.5, 0.0)
    local function fresh()
        local v = CreateVehicle(m, p.x, p.y, p.z, GetEntityHeading(ped) + 90.0, false, false)
        SetVehicleOnGroundProperly(v)
        SetVehicleAutoRepairDisabled(v, true)
        return v
    end
    local v = fresh()
    note('made')
    Wait(2500)
    note('remove windows') for i = 0, 7 do RemoveVehicleWindow(v, i) end Wait(2500)
    note('tyres burst') for i = 0, 3 do SetVehicleTyreBurst(v, i, true, 1000.0) end Wait(2500)
    note('doors broken') SetVehicleDoorBroken(v, 4, true) SetVehicleDoorBroken(v, 5, true) Wait(2500)
    DeleteEntity(v) v = fresh() note('fresh') Wait(2500)
    note('smash 2') SmashVehicleWindow(v, 0) SmashVehicleWindow(v, 1) Wait(2500)
    note('fix 2') FixVehicleWindow(v, 0) FixVehicleWindow(v, 1) Wait(2500)
    note('damage heavy') for _ = 1, 10 do SetVehicleDamage(v, 0.0, 2.0, 0.2, 10.0, 1000.0, true) end Wait(2500)
    FreezeEntityPosition(v, true)
    local q = GetEntityCoords(v)
    SetEntityCoordsNoOffset(v, q.x, q.y, q.z + 0.3, false, false, false)
    FreezeEntityPosition(v, false)
    note('on ground from 0.3') SetVehicleOnGroundProperly(v) Wait(2500)
    note('done') DeleteEntity(v)
end)
return 'started'
