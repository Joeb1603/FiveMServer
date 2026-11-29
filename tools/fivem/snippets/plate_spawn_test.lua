-- DEV (server): a saved car made the way pd_property's garage makes one (plate from the record, then the
-- vehicleid state), 8 m beside the first player. Prefix VID = 31. Returns its net id; check its plate from the
-- client. DELETE = <net id> removes it.
if DELETE then
    local e = NetworkGetEntityFromNetworkId(DELETE)
    DELETE = nil
    if e ~= 0 then DeleteEntity(e) end
    return 'deleted'
end
local vid = VID or 31
VID = nil
local rec = exports.qbx_vehicles:GetPlayerVehicle(vid)
if not rec then return 'no such vehicle' end
local row = { vehicle = rec.modelName, plate = rec.props and rec.props.plate }
local ped = GetPlayerPed(GetPlayers()[1])
local p = GetEntityCoords(ped)
local veh = CreateVehicleServerSetter(joaat(row.vehicle), 'automobile', p.x + 8.0, p.y, p.z, 0.0)
local t = GetGameTimer() + 3000
while not DoesEntityExist(veh) and GetGameTimer() < t do Wait(0) end
SetVehicleNumberPlateText(veh, row.plate)
Entity(veh).state:set('vehicleid', vid, true)
return NetworkGetNetworkIdFromEntity(veh)
