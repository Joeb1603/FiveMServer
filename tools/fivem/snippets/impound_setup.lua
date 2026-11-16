-- Impound test, client part: the Mechanic brings saved car CAR (default 5) to a road near the player, and
-- the player sits in it as the driver. Then run on the server:
--   exports.pd_property:devImpound(tonumber(GetPlayers()[1]))
-- and kill the player (SetEntityHealth(PlayerPedId(), 0)) for Kill Yourself's part.
local car = CAR or 5
CAR = nil
local r = exports.pd_property:devCallback('pd_property:mechanicRequest', car)
if not r or not r.ok then return { step = 'request', r = r } end
Wait(r.delay or 5000)
local ped = PlayerPedId()
local p = GetEntityCoords(ped)
local ok, node, heading = GetClosestVehicleNodeWithHeading(p.x + 30.0, p.y, p.z, 1, 3.0, 0)
if not ok then return { step = 'node' } end
local net = exports.pd_property:devCallback('pd_property:mechanicDeliver', { x = node.x, y = node.y, z = node.z }, heading)
if not net then return { step = 'deliver' } end
local veh
for _ = 1, 50 do
    veh = NetworkGetEntityFromNetworkId(net)
    if veh ~= 0 and DoesEntityExist(veh) then break end
    Wait(100)
end
if not veh or veh == 0 then return { step = 'entity' } end
TaskWarpPedIntoVehicle(ped, veh, -1)
Wait(1000)
return { net = net, inCar = GetVehiclePedIsIn(ped, false) == veh, pdPV = Entity(veh).state.pdPV }
