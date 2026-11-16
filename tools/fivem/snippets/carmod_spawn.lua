-- Put the player in a fresh networked car at a shop's entry box (car mod shop tests).
-- Prefix: MODEL='sultan' SHOP=3   (python tools/fivem/devexec.py --file ... with a prefix line)
-- AT=vector4(x, y, z, heading) puts it there instead (outside the box, to drive in with real keys).
local placeAt = AT
AT = nil -- devexec globals outlive the call
local model = joaat(MODEL or 'sultan')
local shop = exports.pd_carmod:devShop(SHOP or 3)
if not shop then return { error = 'no shop' } end
local e = shop.entry
local at = (e.a + e.b) / 2
RequestModel(model)
local tries = 0
while not HasModelLoaded(model) and tries < 1000 do Wait(10); tries = tries + 1 end
local ped = PlayerPedId()
local old = GetVehiclePedIsIn(ped, false)
if old ~= 0 then SetEntityAsMissionEntity(old, true, true); DeleteVehicle(old) end
SetEntityCoords(ped, at.x, at.y, at.z + 1.0, false, false, false, false)
local t = 0
while not HasCollisionLoadedAroundEntity(ped) and t < 200 do Wait(10); t = t + 1 end
-- Facing the way their entry check wants (CHECK_CARMOD_SHOP_ENTRY's ideal heading).
local heading = shop.facing and shop.facing.heading + 0.0 or GetHeadingFromVector_2d(e.b.x - e.a.x, e.b.y - e.a.y)
if placeAt then at, heading = placeAt.xyz, placeAt.w + 0.0 end
local veh = CreateVehicle(model, at.x, at.y, at.z + 0.5, heading, true, false)
t = 0
while not DoesEntityExist(veh) and t < 200 do Wait(10); t = t + 1 end
SetVehicleOnGroundProperly(veh)
SetPedIntoVehicle(ped, veh, -1)
SetModelAsNoLongerNeeded(model)
SetVehicleNumberPlateText(veh, PLATE or 'PDTEST01')
Wait(500)
return { veh = veh, net = NetworkGetNetworkIdFromEntity(veh), at = { at.x, at.y, at.z }, inside = GetVehiclePedIsIn(ped, false) == veh }
