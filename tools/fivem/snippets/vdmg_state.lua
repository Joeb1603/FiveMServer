-- Vehicle damage: a one-line summary of the car with vehicleid VID (or the player's car): dents (count, deepest
-- mm), broken windows, doors off, tyres burst, headlights, bullet holes, health, who restored it, visible.
local veh
if VID then for _, v in ipairs(GetGamePool('CVehicle')) do if Entity(v).state.vehicleid == VID then veh = v end end
else veh = GetVehiclePedIsIn(PlayerPedId(), true) end
if not veh or veh == 0 then return 'no car' end
local d = exports.pd_property:devDamage('read', VehToNet(veh))
local deep = 0
for _, x in ipairs(d.dents) do deep = math.max(deep, x[4]) end
local doors, tyres = {}, {}
for i = 0, 5 do if IsVehicleDoorDamaged(veh, i) then doors[#doors + 1] = i end end
for i = 0, 7 do if IsVehicleTyreBurst(veh, i, false) then tyres[#tyres + 1] = i end end
return ('dents %d deepest %dmm | windows %s | doors %s | tyres %s | lights %s%s | holes %d | body %d engine %d tank %d | by %s vis %s')
    :format(#d.dents, deep, table.concat(d.windows, ','), table.concat(doors, ','), table.concat(tyres, ','),
        d.lights.l and 'L' or '-', d.lights.r and 'R' or '-', #d.holes, GetVehicleBodyHealth(veh), GetVehicleEngineHealth(veh),
        GetVehiclePetrolTankHealth(veh), tostring(Entity(veh).state.pdDmgBy), tostring(IsEntityVisible(veh)))
