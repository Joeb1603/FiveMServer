-- Client: a street car just south of property 1's garage entrance, facing in, with performance parts fitted on
-- this client only (nothing bought: what a modified client would do), the player in the driver's seat.
-- Then drive in with tools/fivem/input.py w:1500 and read the saved record.
local model = joaat(MODEL or 'sultan')
RequestModel(model)
while not HasModelLoaded(model) do Wait(0) end
local ped = PlayerPedId()
local x, y, z, h = -796.2, 298.5, 85.4, 0.0
SetEntityCoordsNoOffset(ped, x + 3.0, y, z, false, false, false)
local deadline = GetGameTimer() + 5000
while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < deadline do
    RequestCollisionAtCoord(x, y, z)
    Wait(50)
end
local veh = CreateVehicle(model, x, y, z, h, true, false)
SetModelAsNoLongerNeeded(model)
SetVehicleOnGroundProperly(veh)
SetPedIntoVehicle(ped, veh, -1)
SetVehicleEngineOn(veh, true, true, false)
SetVehicleModKit(veh, 0)
SetVehicleMod(veh, 11, GetNumVehicleMods(veh, 11) - 1, false)   -- engine
SetVehicleMod(veh, 16, GetNumVehicleMods(veh, 16) - 1, false)   -- armour
SetVehicleMod(veh, 0, 0, false)                                  -- a spoiler (body parts are the client's word)
ToggleVehicleMod(veh, 18, true)                                  -- turbo
Wait(500)
MODEL = nil
return { net = NetworkGetNetworkIdFromEntity(veh), plate = GetVehicleNumberPlateText(veh),
         engine = GetVehicleMod(veh, 11), armour = GetVehicleMod(veh, 16), turbo = IsToggleModOn(veh, 18) }
