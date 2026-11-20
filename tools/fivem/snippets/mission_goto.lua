-- Dev (pd_mission): put the player, and the vehicle they sit in (with whoever is in it), at a spot facing a target.
-- Prefix: AT=vec3(...) (where to stand), FACE=vec3(...) (what to face; optional), DOOR={kind='vehicles', i=1}
-- (stand at that mission vehicle's driver door instead of AT). The ground is loaded first.
local at, face, door = AT, FACE, DOOR
AT, FACE, DOOR = nil, nil, nil
local ped = PlayerPedId()
if door then
    local net = exports.pd_mission:devState().state.net[door.kind][tostring(door.i)]
    local v = NetworkGetEntityFromNetworkId(net)
    at = GetOffsetFromEntityInWorldCoords(v, -2.2, 0.4, 0.0)
    face = GetEntityCoords(v)
end
local veh = GetVehiclePedIsIn(ped, false)
local mover = veh ~= 0 and veh or ped
RequestCollisionAtCoord(at.x, at.y, at.z)
SetEntityCoords(mover, at.x, at.y, at.z, false, false, false, false)
local t = GetGameTimer()
while not HasCollisionLoadedAroundEntity(mover) and GetGameTimer() - t < 5000 do Wait(0) end
if veh ~= 0 then SetVehicleOnGroundProperly(veh) end
if face then
    SetEntityHeading(mover, GetHeadingFromVector_2d(face.x - at.x, face.y - at.y))
    SetGameplayCamRelativeHeading(0.0)
end
local p = GetEntityCoords(mover)
return { x = p.x, y = p.y, z = p.z, inVehicle = veh ~= 0 }
