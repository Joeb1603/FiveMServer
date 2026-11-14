-- CLIENT. Teleports the player to a spot (prefix `GOTO = vec4(x, y, z, heading)`), waiting for the ground
-- to load so they don't drop through the floor. Default: in front of the Strawberry 24/7 counter.
local spot = GOTO or vec4(26.9, -1345.4, 29.5, 90.0)
local ped = PlayerPedId()
FreezeEntityPosition(ped, true)
SetEntityCoordsNoOffset(ped, spot.x, spot.y, spot.z + 0.5, false, false, false)
SetEntityHeading(ped, spot.w)
local deadline = GetGameTimer() + 8000
RequestCollisionAtCoord(spot.x, spot.y, spot.z)
while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < deadline do
    RequestCollisionAtCoord(spot.x, spot.y, spot.z)
    Wait(50)
end
Wait(300)
FreezeEntityPosition(ped, false)
SetGameplayCamRelativeHeading(0.0)
Wait(700)
return { coords = GetEntityCoords(ped), interior = GetInteriorFromEntity(ped), room = GetRoomKeyFromEntity(ped) & 0xFFFFFFFF }
