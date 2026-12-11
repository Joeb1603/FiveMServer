-- Why pd_core's carjack would or wouldn't take F at the nearest car with an NPC driver: each of its target()
-- conditions (pd_core/client/carjack.lua), read where the player stands. Prefix MODEL='taxi' for one model.
local ped = PlayerPedId()
local pos = GetEntityCoords(ped)
local best, bd = nil, 99.0
for _, veh in ipairs(GetGamePool('CVehicle')) do
    local d = #(GetEntityCoords(veh) - pos)
    if d < bd and (not MODEL or GetEntityModel(veh) == joaat(MODEL)) and GetPedInVehicleSeat(veh, -1) ~= 0 and not IsPedAPlayer(GetPedInVehicleSeat(veh, -1)) then best, bd = veh, d end
end
if not best then return 'no car with an NPC driver near' end
local veh, driver = best, GetPedInVehicleSeat(best, -1)
local entry = GetEntryPositionOfDoor(veh, 0)
return {
    model = GetDisplayNameFromVehicleModel(GetEntityModel(veh)),
    centreDist = bd, entryDist = #(entry - pos),
    side = GetOffsetFromEntityGivenWorldCoords(veh, pos.x, pos.y, pos.z).x,
    isCar = IsThisModelACar(GetEntityModel(veh)) and true or false,
    speed = GetEntitySpeed(veh), lock = GetVehicleDoorLockStatus(veh),
    pdBot = Entity(driver).state.pdBot or false,
    inVehicleOrEntering = IsPedInAnyVehicle(ped, true) and true or false,
    invBusy = LocalPlayer.state.invBusy or false,
    dontDrag = GetPedConfigFlag(driver, 26, true) and true or false,
    playersDontDrag = GetPedConfigFlag(driver, 398, true) and true or false,
    weapon = GetSelectedPedWeapon(ped),
}
