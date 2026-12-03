-- Vehicle scrapes probe: for SECS seconds, every frame the player's car says it collided with something, log the
-- time, speed, the last hit's normal (car-relative), body health and whether it has damage decals. Read COLLOG.
COLLOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    local n = 0
    while GetGameTimer() - t0 < (SECS or 15) * 1000 do
        local v = GetVehiclePedIsIn(PlayerPedId(), false)
        if v ~= 0 and HasEntityCollidedWithAnything(v) then
            n = n + 1
            local nw = GetCollisionNormalOfLastHitForEntity(v)
            local o = GetOffsetFromEntityInWorldCoords(v, 0.0, 0.0, 0.0)
            local nl = GetOffsetFromEntityGivenWorldCoords(v, o.x + nw.x, o.y + nw.y, o.z + nw.z)
            if #COLLOG < 80 then
                COLLOG[#COLLOG + 1] = ('%d spd%.1f n(%.2f %.2f %.2f) body%d dec%s mat%s'):format(GetGameTimer() - t0, GetEntitySpeed(v),
                    nl.x, nl.y, nl.z, math.floor(GetVehicleBodyHealth(v)),
                    tostring(Citizen.InvokeNative(0xD37B43EB5FB2E301, v, Citizen.ReturnResultAnyway())), tostring(GetLastMaterialHitByEntity(v)))
            end
        end
        Wait(0)
    end
    COLLOG[#COLLOG + 1] = 'frames collided: ' .. n
end)
return 'logging'
