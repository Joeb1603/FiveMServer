-- Client: log for 8 s what the local player is trying to get into (vehicle, seat) and where they sit, every 100 ms.
-- Read the result with `return ENTER_LOG`.
ENTER_LOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 8000 do
        local ped = PlayerPedId()
        local v = GetVehiclePedIsTryingToEnter(ped)
        local inV = GetVehiclePedIsIn(ped, false)
        ENTER_LOG[#ENTER_LOG + 1] = ('%5d F %s trying %s seat %s in %s'):format(GetGameTimer() - t0, tostring(IsControlPressed(0, 23) or IsDisabledControlPressed(0, 23)), tostring(v ~= 0),
            tostring(v ~= 0 and GetSeatPedIsTryingToEnter(ped) or '-'), tostring(inV ~= 0))
        Wait(100)
    end
end)
return 'logging'
