-- Vehicle damage check: every owned car this game has, against its saved dents (SAVED_<id> = { {x,y,z,depth}... },
-- set beforehand by the caller), as the game reads it now: mean and worst mm off, and its deepest dent.
local out = {}
for _, v in ipairs(GetGamePool('CVehicle')) do
    local id = Entity(v).state.vehicleid
    local saved = id and _G['SAVED_' .. id]
    if saved and #saved > 0 then
        local e, w, deep = 0, 0, 0
        for _, x in ipairs(saved) do
            local g = #GetVehicleDeformationAtPos(v, x[1] / 100, x[2] / 100, x[3] / 100) * 1000
            e = e + math.abs(g - x[4])
            w = math.max(w, math.abs(g - x[4]))
            deep = math.max(deep, g)
        end
        out['car' .. id] = ('%s: mean %d mm off, worst %d, deepest read %d (saved points %d)'):format(
            GetDisplayNameFromVehicleModel(GetEntityModel(v)), math.floor(e / #saved), math.floor(w), math.floor(deep), #saved)
    end
end
return out
