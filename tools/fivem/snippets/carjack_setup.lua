-- Client: a stopped car (CAR, default 'police') with an NPC driver (DRIVER, default 's_m_y_cop_01') on the road by
-- Mission Row, the player on foot at its driver door with a pistol out. Then press F (tools/fivem/input.py f:300)
-- and read CARJACK_LOG a few seconds later (or run carjack_log.lua first): GTA's own jack has the player open the door
-- (CTaskEnterVehicle, 160) and pull the driver out. The driver is a script ped (mission population), which fights
-- back; only a random ped flees an armed jacker (ForceFleeAfterJack, TaskExitVehicle.cpp), so for the real thing
-- SetPedAsNoLongerNeeded(CARJACK_ENTS[2]) and TaskVehicleTempAction(driver, car, 6, 20000) first (population 5,
-- random ambient). AT = vec4(...) puts them elsewhere. OFF=true removes them (a separate call: `OFF=true return true`, then this file).
if OFF then
    OFF = nil
    for _, e in ipairs(CARJACK_ENTS or {}) do
        if DoesEntityExist(e) then SetEntityAsMissionEntity(e, true, true) DeleteEntity(e) end
    end
    CARJACK_ENTS = nil
    return true
end
local car, driverModel = joaat(CAR or 'police'), joaat(DRIVER or 's_m_y_cop_01')
CAR, DRIVER = nil, nil
for _, m in ipairs({ car, driverModel }) do
    RequestModel(m)
    while not HasModelLoaded(m) do Wait(0) end
end
local ped = PlayerPedId()
local x, y, z, h = 404.0, -980.0, 29.3, 0.0
if AT then x, y, z, h = AT.x, AT.y, AT.z, AT.w AT = nil end
SetEntityCoords(ped, x - 3.0, y, z, false, false, false, false)
Wait(1000)
local veh = CreateVehicle(car, x, y, z, h, true, false)
SetVehicleOnGroundProperly(veh)
local driver = CreatePedInsideVehicle(veh, 4, driverModel, -1, true, false)
SetVehicleEngineOn(veh, true, true, false)
CARJACK_ENTS = { veh, driver }
GiveWeaponToPed(ped, joaat('WEAPON_PISTOL'), 60, false, true)
SetCurrentPedWeapon(ped, joaat('WEAPON_PISTOL'), true)
local door = GetEntryPositionOfDoor(veh, 0)
SetEntityCoords(ped, door.x, door.y, door.z - 0.9, false, false, false, false)
SetEntityHeading(ped, GetEntityHeading(veh) - 90.0)
Wait(500)
CARJACK_LOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 12000 do
        local status = GetScriptTaskStatus(ped, 0x9B53BB6E)   -- SCRIPT_TASK_AIM_GUN_AT_ENTITY
        CARJACK_LOG[#CARJACK_LOG + 1] = ('%d aim=%d enter=%s driverIn=%s handsUp=%s'):format(GetGameTimer() - t0, status,
            tostring(GetIsTaskActive(ped, 160)), tostring(IsPedInVehicle(driver, veh, false)), tostring(IsEntityPlayingAnim(driver, 'missminuteman_1ig_2', 'handsup_base', 3) or GetIsTaskActive(driver, 0)))
        Wait(500)
    end
end)
return { pedType = GetPedType(driver), class = GetVehicleClass(veh), dist = #(GetEntityCoords(ped) - door) }
