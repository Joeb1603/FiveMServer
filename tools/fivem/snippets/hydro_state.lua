-- Dev: the hydraulic raise factor of each wheel of the player's car (Rockstar's
-- GET_HYDRAULIC_SUSPENSION_RAISE_FACTOR, called by hash: Lua has no name for it), plus the car's height.
local v = GetVehiclePedIsIn(PlayerPedId(), false)
if v == 0 then return 'not in a car' end
local r = {}
for w = 0, 3 do
    r[#r + 1] = ('%.2f'):format(Citizen.InvokeNative(0x4D64F9676FC057FB, v, w, Citizen.ResultAsFloat()))
end
return { raise = table.concat(r, ' '), z = GetEntityCoords(v).z, hydro = GetVehicleMod(v, 38) }
