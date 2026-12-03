-- Vehicle damage probe: started before walking into the garage; when the car with vehicleid VID appears, logs
-- every 100 ms for 8 s what might say it is "live" (hits read back), with the deformation at its deepest saved
-- point (PT = {x,y,z} offset). Read with `return ARRLOG`.
ARRLOG = { 'waiting' }
CreateThread(function()
    local t0 = GetGameTimer()
    local veh
    while not veh and GetGameTimer() - t0 < 60000 do
        for _, v in ipairs(GetGamePool('CVehicle')) do if Entity(v).state.vehicleid == VID then veh = v end end
        Wait(0)
    end
    if not veh then ARRLOG = { 'never seen' } return end
    ARRLOG = {}
    local t1 = GetGameTimer()
    local ped = PlayerPedId()
    for _ = 1, 80 do
        local int = GetInteriorFromEntity(veh)
        local pint = GetInteriorFromEntity(ped)
        ARRLOG[#ARRLOG + 1] = ('%d def%d static%s coll%s vis%s int%d ready%s pint%d prdy%s scr%s fade%s room%d'):format(
            GetGameTimer() - t1, math.floor(#GetVehicleDeformationAtPos(veh, PT[1], PT[2], PT[3]) * 1000),
            tostring(IsEntityStatic(veh)), tostring(HasCollisionLoadedAroundEntity(veh)), tostring(IsEntityVisible(veh)),
            int, tostring(int ~= 0 and IsInteriorReady(int)), pint, tostring(pint ~= 0 and IsInteriorReady(pint)),
            tostring(IsEntityOnScreen(veh)), tostring(IsScreenFadedOut()), GetRoomKeyFromEntity(veh))
        Wait(100)
    end
end)
return 'armed'
