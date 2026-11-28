-- Logs every vehicle within RADIUS (default 40 m) of the player every 250 ms for MS (default 90 s): model,
-- position, rotation, upright or not, frozen, visible, networked and who drives. Keeps only changes per vehicle,
-- plus every frame a vehicle is tipped over (roll or pitch past 60 degrees). Read VEHLOG with a second call.
-- For Joe's "the car was in the garage upside down" (LSC La Mesa, 2026-11-28).
VEHLOG = { tipped = {}, rows = {} }
CreateThread(function()
    local t0 = GetGameTimer()
    local last = {}
    while GetGameTimer() - t0 < (MS or 90000) do
        local p = GetEntityCoords(PlayerPedId())
        for _, v in ipairs(GetGamePool('CVehicle')) do
            local c = GetEntityCoords(v)
            if #(c - p) < (RADIUS or 40.0) then
                local r = GetEntityRotation(v, 2)
                local tipped = math.abs(r.x) > 60 or math.abs(r.y) > 60
                local key = ('%s %.0f,%.0f,%.0f r%.0f,%.0f fz=%s vis=%s'):format(
                    GetDisplayNameFromVehicleModel(GetEntityModel(v)), c.x, c.y, c.z, r.x, r.y,
                    tostring(IsEntityPositionFrozen(v)), tostring(IsEntityVisible(v)))
                if last[v] ~= key then
                    last[v] = key
                    VEHLOG.rows[#VEHLOG.rows + 1] = ('%d %d %s net=%s'):format(GetGameTimer() - t0, v, key,
                        tostring(NetworkGetEntityIsNetworked(v)))
                end
                if tipped then
                    VEHLOG.tipped[#VEHLOG.tipped + 1] = ('%d %d %s'):format(GetGameTimer() - t0, v, key)
                end
            end
        end
        Wait(250)
    end
    VEHLOG.done = true
end)
return 'started'
