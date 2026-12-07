-- Client: does the engine's own TASK_OPEN_VEHICLE_DOOR open carjack_setup.lua's driver door with someone in the
-- seat, without jacking them? The player (pistol out, at or near the door) gets the task; logs the door ratio, the
-- player's tasks (160 enter vehicle) and whether the driver is still seated every 100 ms into JACKDOOR for 5 s.
local ped = PlayerPedId()
local veh, driver = CARJACK_ENTS[1], CARJACK_ENTS[2]
SetBlockingOfNonTemporaryEvents(driver, true)
TaskOpenVehicleDoor(ped, veh, 10000, -1, 1.0)
JACKDOOR = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 5000 do
        SetPedCurrentWeaponVisible(ped, true, true, true, true)
        JACKDOOR[#JACKDOOR + 1] = ('%5d door %.2f enter %s open %s driverIn %s status %d weapon %s'):format(GetGameTimer() - t0,
            GetVehicleDoorAngleRatio(veh, 0), tostring(GetIsTaskActive(ped, 160)), tostring(GetIsTaskActive(ped, 168)),
            tostring(IsPedInVehicle(driver, veh, false)), GetScriptTaskStatus(ped, 0x965791A9),
            tostring(GetSelectedPedWeapon(ped) == joaat('WEAPON_PISTOL')))
        Wait(100)
    end
end)
return true
