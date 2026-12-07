-- Client: after jack_play.lua: ends its scenes, puts carjack_setup.lua's driver back in the seat, shuts the door,
-- and stands the player at the driver door facing the car with a pistol drawn.
local v, d, ped = CARJACK_ENTS[1], CARJACK_ENTS[2], PlayerPedId()
for _, s in ipairs(JACKSCENES or {}) do DisposeSynchronizedScene(s) end
JACKSCENES = nil
ClearPedTasksImmediately(d)
SetPedIntoVehicle(d, v, -1)
SetVehicleDoorShut(v, 0, true)
ClearPedTasksImmediately(ped)
local e = GetEntryPositionOfDoor(v, 0)
SetEntityCoords(ped, e.x, e.y, e.z - 0.9, false, false, false, false)
SetEntityHeading(ped, GetEntityHeading(v) - 90.0)
GiveWeaponToPed(ped, joaat('WEAPON_PISTOL'), 60, false, true)
SetCurrentPedWeapon(ped, joaat('WEAPON_PISTOL'), true)
Wait(1500)
return GetSelectedPedWeapon(ped) == joaat('WEAPON_PISTOL')
