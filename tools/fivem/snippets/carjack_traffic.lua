-- Client: puts the player (pistol out, proofs on) at the driver door of a real traffic car: stopped or slow, with
-- an ambient driver (population 5), not the law. Then press F (input.py f:300) with carjack_log.lua running
-- (it reads CARJACK_ENTS, set here). Repeat to see different drivers.
local ped = PlayerPedId()
local me = GetEntityCoords(ped)
local best, bestD
for _, veh in ipairs(GetGamePool('CVehicle')) do
    local d = GetPedInVehicleSeat(veh, -1)
    if d ~= 0 and not IsPedAPlayer(d) and GetEntityPopulationType(d) == 5 and GetEntitySpeed(veh) < 1.0
        and GetVehicleClass(veh) < 13 and GetPedType(d) ~= 6 and not IsThisModelABike(GetEntityModel(veh)) then
        local dist = #(GetEntityCoords(veh) - me)
        if not bestD or dist < bestD then best, bestD = veh, dist end
    end
end
if not best then return 'no stopped traffic car' end
GiveWeaponToPed(ped, joaat('WEAPON_PISTOL'), 60, false, true)
SetCurrentPedWeapon(ped, joaat('WEAPON_PISTOL'), true)
SetEntityProofs(ped, true, true, true, true, true, true, true, true)
local door = GetEntryPositionOfDoor(best, 0)
SetEntityCoords(ped, door.x, door.y, door.z - 0.9, false, false, false, false)
SetEntityHeading(ped, GetEntityHeading(best) - 90.0)
CARJACK_ENTS = { best, GetPedInVehicleSeat(best, -1) }
return { dist = bestD, model = GetDisplayNameFromVehicleModel(GetEntityModel(best)), driver = GetEntityModel(CARJACK_ENTS[2]) }
