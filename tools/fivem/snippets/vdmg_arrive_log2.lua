-- Vehicle damage probe: started before walking into a garage. For each car in IDS = { [vehicleid] = {x,y,z} }
-- (its deepest saved point), logs every 100 ms for 10 s after it appears: the dent there (mm), whether it is
-- visible and frozen, and whether the screen is faded. Read with `return ARR2`.
ARR2 = {}
CreateThread(function()
    local t0 = GetGameTimer()
    local seen = {}
    while GetGameTimer() - t0 < 30000 do
        for _, v in ipairs(GetGamePool('CVehicle')) do
            local id = Entity(v).state.vehicleid
            if id and IDS[id] and not seen[id] then seen[id] = { v = v, t = GetGameTimer() } end
        end
        local any = false
        for id, s in pairs(seen) do
            if GetGameTimer() - s.t < 10000 and DoesEntityExist(s.v) then
                any = true
                local p = IDS[id]
                ARR2[#ARR2 + 1] = ('%5d car%d dent%d vis%s fade%s'):format(GetGameTimer() - t0, id,
                    math.floor(#GetVehicleDeformationAtPos(s.v, p[1], p[2], p[3]) * 1000), tostring(IsEntityVisible(s.v)),
                    tostring(IsScreenFadedOut()))
            end
        end
        if next(seen) and not any then break end
        Wait(100)
    end
end)
return 'armed'
