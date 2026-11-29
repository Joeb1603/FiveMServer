-- The car's paint layers, as the game holds them (pd_carmod paint previews).
local veh = GetVehiclePedIsIn(PlayerPedId(), false)
if veh == 0 then return { error = 'not in a car' } end
local c1, c2 = GetVehicleColours(veh)
local pearl, wheel = GetVehicleExtraColours(veh)
local t1, b1, s1 = GetVehicleModColor_1(veh)
local t2, b2 = GetVehicleModColor_2(veh)
return { c1 = c1, c2 = c2, pearl = pearl, wheel = wheel, mod1 = { t1, b1, s1 }, mod2 = { t2, b2 },
    custom1 = GetIsVehiclePrimaryColourCustom(veh), custom2 = GetIsVehicleSecondaryColourCustom(veh) }
