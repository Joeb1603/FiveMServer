-- Local player position, health and vehicle.
local ped = PlayerPedId()
local veh = GetVehiclePedIsIn(ped, false)
return {
    serverId = GetPlayerServerId(PlayerId()),
    coords = GetEntityCoords(ped),
    heading = GetEntityHeading(ped),
    interior = GetInteriorFromEntity(ped),
    health = GetEntityHealth(ped),
    armour = GetPedArmour(ped),
    dead = IsEntityDead(ped),
    model = GetEntityModel(ped),
    vehicle = veh ~= 0 and GetDisplayNameFromVehicleModel(GetEntityModel(veh)) or false,
}
