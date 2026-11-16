-- DEV: take a saved car out of a qbx garage through the garage's own server callback (what its menu does),
-- standing the player at the garage's access point first. ox_lib callbacks are plain events underneath:
-- '__ox_cb_<name>' to the server with (resource, key, ...), the answer on '__ox_cb_<resource>'.
-- Prefix: VEHICLE_ID=3 GARAGE='pillboxgarage' AT=vector3(218.66, -804.08, 30.75) [ACCESS=1]
-- Park the car first (python tools/fivem/db.py "UPDATE player_vehicles SET state = 1, garage = ... WHERE id = 3")
-- and make sure it isn't in the world. Returns what was spawned: model, plate, mods.
local at, vehicleId, garage, access = AT, VEHICLE_ID, GARAGE, ACCESS
AT, VEHICLE_ID, GARAGE, ACCESS = nil, nil, nil, nil -- devexec globals outlive the call
local ped = PlayerPedId()
local old = GetVehiclePedIsIn(ped, false)
SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
if old ~= 0 then SetEntityAsMissionEntity(old, true, true) DeleteVehicle(old) end
local t = 0
while not HasCollisionLoadedAroundEntity(ped) and t < 300 do Wait(10) t = t + 1 end
Wait(500)

local key = 'pdtest' .. GetGameTimer()
local answer
local handler = AddEventHandler('__ox_cb_' .. GetCurrentResourceName(), function(k, ...)
    if k == key then answer = { ... } end
end)
RegisterNetEvent('__ox_cb_' .. GetCurrentResourceName())
TriggerServerEvent('__ox_cb_qbx_garages:server:spawnVehicle', GetCurrentResourceName(), key, vehicleId, garage, access or 1)
local deadline = GetGameTimer() + 10000
while not answer and GetGameTimer() < deadline do Wait(50) end
RemoveEventHandler(handler)
if not answer then return { error = 'no answer from the garage' } end
local net = answer[1]
if type(net) ~= 'number' then return { error = 'refused', answer = answer } end
local veh = 0
deadline = GetGameTimer() + 5000
while veh == 0 and GetGameTimer() < deadline do
    veh = NetworkGetEntityFromNetworkId(net)
    Wait(50)
end
if veh == 0 then return { error = 'no entity', net = net } end
Wait(2000) -- the garage's properties arrive by state bag
local mods = {}
for slot = 0, 49 do
    local m = GetVehicleMod(veh, slot)
    if m >= 0 then mods['m' .. slot] = m end
end
return { model = GetDisplayNameFromVehicleModel(GetEntityModel(veh)), plate = GetVehicleNumberPlateText(veh), mods = mods,
    vehicleid = Entity(veh).state.vehicleid }
