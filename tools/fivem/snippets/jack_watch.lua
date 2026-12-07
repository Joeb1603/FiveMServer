-- Client: logs a gunpoint jack (pd_core client/carjack.lua) every 100 ms for 10 s into JACKWATCH: whether the
-- player's weapon object is visible, the door ratio, speech from the player and the driver, the driver's tasks
-- (flee 218 / combat 343) and whether they are still in the car. Run it, then press F.
local ped = PlayerPedId()
local veh = CARJACK_ENTS[1]
local driver = GetPedInVehicleSeat(veh, -1)
JACKWATCH = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 10000 do
        local w = GetCurrentPedWeaponEntityIndex(ped)
        JACKWATCH[#JACKWATCH + 1] = ('%5d gun %s door %.2f talk %s/%s flee %s combat %s in %s'):format(GetGameTimer() - t0,
            w ~= 0 and tostring(IsEntityVisible(w)) or 'none', GetVehicleDoorAngleRatio(veh, 0),
            tostring(IsAnySpeechPlaying(ped)), tostring(IsAnySpeechPlaying(driver)),
            tostring(GetIsTaskActive(driver, 218)), tostring(GetIsTaskActive(driver, 343)), tostring(IsPedInVehicle(driver, veh, false)))
        Wait(100)
    end
end)
return true
