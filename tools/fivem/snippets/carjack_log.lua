-- Client, after carjack_setup.lua: logs the player and the driver every 100 ms for 12 s into JACKLOG
-- (player in the car, its enter / exit tasks, the pistol in hand; the driver in the car, distance, fleeing).
JACKLOG = {}
CreateThread(function()
    local ped = PlayerPedId()
    local veh, driver = CARJACK_ENTS[1], CARJACK_ENTS[2]
    local t0 = GetGameTimer()
    local last
    while GetGameTimer() - t0 < 12000 do
        local line = ('hp=%d pIn=%s enter=%s exit=%s pistol=%s | dIn=%s d=%.1f flee=%s combat=%s'):format(
            GetEntityHealth(ped), tostring(IsPedInVehicle(ped, veh, false)), tostring(GetIsTaskActive(ped, 160)), tostring(GetIsTaskActive(ped, 2)),
            tostring(GetSelectedPedWeapon(ped) == joaat('WEAPON_PISTOL')), tostring(IsPedInVehicle(driver, veh, false)),
            #(GetEntityCoords(driver) - GetEntityCoords(veh)), tostring(GetIsTaskActive(driver, 218)),
            tostring(IsPedInCombat(driver, ped)))
        local key = line:gsub('d=[%d%.]+ ', '')
        if key ~= last then JACKLOG[#JACKLOG + 1] = (GetGameTimer() - t0) .. ' ' .. line last = key end
        Wait(100)
    end
end)
return true
