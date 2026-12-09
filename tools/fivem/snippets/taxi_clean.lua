-- Deletes every cab (and its NPC driver) within 300 m: after restarting pd_taxi, whose server forgets them.
local n = 0
for _, v in ipairs(GetGamePool('CVehicle')) do
    if GetEntityModel(v) == joaat('taxi') and #(GetEntityCoords(v) - GetEntityCoords(PlayerPedId())) < 300.0 then
        for seat = -1, 2 do
            local d = GetPedInVehicleSeat(v, seat)
            if d ~= 0 and not IsPedAPlayer(d) then SetEntityAsMissionEntity(d, true, true) DeletePed(d) end
        end
        SetEntityAsMissionEntity(v, true, true)
        DeleteVehicle(v)
        n = n + 1
    end
end
return n
