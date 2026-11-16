-- M0 (pd_property): teleport into one apartment / garage shell and report whether it loaded.
-- Prefix X, Y, Z (a point inside the shell, e.g. Rockstar's warp-in spot) and optionally H (heading).
-- The ped is frozen while the collision streams in, so it can't fall through an empty shell.
local x, y, z, h = X, Y, Z, H or 0.0
X, Y, Z, H = nil, nil, nil, nil
local ped = PlayerPedId()
FreezeEntityPosition(ped, true)
SetEntityCoordsNoOffset(ped, x + 0.0, y + 0.0, z + 0.0, false, false, false)
SetEntityHeading(ped, h + 0.0)
local interior = GetInteriorAtCoords(x + 0.0, y + 0.0, z + 0.0)
if interior ~= 0 then
    PinInteriorInMemory(interior)
    local t = 0
    while not IsInteriorReady(interior) and t < 100 do Wait(50); t = t + 1 end
end
RequestCollisionAtCoord(x + 0.0, y + 0.0, z + 0.0)
local waited = 0
while not HasCollisionLoadedAroundEntity(ped) and waited < 100 do
    RequestCollisionAtCoord(x + 0.0, y + 0.0, z + 0.0)
    Wait(50); waited = waited + 1
end
Wait(500)
local found, ground = GetGroundZFor_3dCoord(x + 0.0, y + 0.0, z + 1.0, false)
local onFloor = found and ground or false
if onFloor then SetEntityCoordsNoOffset(ped, x + 0.0, y + 0.0, ground + 0.0, false, false, false) end
FreezeEntityPosition(ped, false)
Wait(300)
return {
    interiorAtCoords = interior,
    interiorReady = interior ~= 0 and IsInteriorReady(interior) or false,
    pedInterior = GetInteriorFromEntity(ped),
    room = GetRoomKeyFromEntity(ped),
    collisionLoaded = HasCollisionLoadedAroundEntity(ped),
    ground = onFloor,
    coords = GetEntityCoords(ped),
    falling = IsPedFalling(ped),
}
