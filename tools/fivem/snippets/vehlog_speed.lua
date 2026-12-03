-- Logs the player's car speed and body health every frame for SECS seconds into VLOG (read it with `return VLOG`).
VLOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < (SECS or 20) * 1000 do
        local v = GetVehiclePedIsIn(PlayerPedId(), true)
        if v ~= 0 then
            local s = math.floor(GetEntitySpeed(v) * 10) / 10
            local b = math.floor(GetVehicleBodyHealth(v))
            local last = VLOG[#VLOG]
            if not last or last.b ~= b or math.abs(last.s - s) > 2 then VLOG[#VLOG + 1] = { t = GetGameTimer() - t0, s = s, b = b } end
        end
        Wait(0)
    end
end)
return 'logging'
