-- Dev (pd_mission): put the player into a mission vehicle. Prefix: VEH=0 (the vehicle's index), SEAT=-1 (driver; 0 =
-- front passenger). With AT=vec3(...) the vehicle is then moved there (only the driver's client should pass AT).
local index, seat, at = VEH or 0, SEAT or -1, AT
VEH, SEAT, AT = nil, nil, nil
local net = exports.pd_mission:devState().state.net.vehicles[tostring(index)]
if not net or not NetworkDoesNetworkIdExist(net) then return 'vehicle not here' end
local v = NetworkGetEntityFromNetworkId(net)
local ped = PlayerPedId()
if GetVehiclePedIsIn(ped, false) ~= v then SetPedIntoVehicle(ped, v, seat) end
if at then
    NetworkRequestControlOfEntity(v)
    local t = GetGameTimer()
    while not NetworkHasControlOfEntity(v) and GetGameTimer() - t < 3000 do Wait(0) end
    RequestCollisionAtCoord(at.x, at.y, at.z)
    SetEntityCoords(v, at.x, at.y, at.z, false, false, false, false)
    t = GetGameTimer()
    while not HasCollisionLoadedAroundEntity(v) and GetGameTimer() - t < 5000 do Wait(0) end
    SetVehicleOnGroundProperly(v)
end
local p = GetEntityCoords(v)
return { x = p.x, y = p.y, z = p.z, seat = seat, control = NetworkHasControlOfEntity(v) }
