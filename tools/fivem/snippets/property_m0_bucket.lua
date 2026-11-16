-- M0 (pd_property), server side: routing buckets as Online's property instances.
-- STEP='car'    put the first player in bucket BUCKET (population on), make a car next to them in
--               that bucket with CreateVehicleServerSetter, and report who owns it a moment later.
-- STEP='seat'   seat the player in that car (server SetPedIntoVehicle).
-- STEP='move'   move the player (seated) back to bucket 0 and report where the car and player are.
-- STEP='clear'  delete the test car and put the player back in bucket 0.
-- Results stay in the global PD_M0 between calls.
local step, bucket = STEP or 'car', BUCKET or 20001
STEP, BUCKET = nil, nil
PD_M0 = PD_M0 or {}
local src = tonumber(GetPlayers()[1])
local ped = GetPlayerPed(src)

local function report(extra)
    local veh = PD_M0.veh
    local r = {
        player = src,
        playerBucket = GetPlayerRoutingBucket(src),
        pedCoords = GetEntityCoords(ped),
        pedVehicle = GetVehiclePedIsIn(ped, false),
    }
    if veh and DoesEntityExist(veh) then
        r.car = veh
        r.carNet = NetworkGetNetworkIdFromEntity(veh)
        r.carBucket = GetEntityRoutingBucket(veh)
        r.carOwner = NetworkGetEntityOwner(veh)
        r.carCoords = GetEntityCoords(veh)
        r.carPopulationType = GetEntityPopulationType(veh)
    else
        r.car = false
    end
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end

if step == 'car' then
    SetRoutingBucketPopulationEnabled(bucket, true)
    SetRoutingBucketEntityLockdownMode(bucket, 'inactive')
    SetPlayerRoutingBucket(src, bucket)
    Wait(500)
    local c = GetEntityCoords(ped)
    local hd = GetEntityHeading(ped)
    local rad = math.rad(hd)
    local pos = vec3(c.x - math.sin(rad) * 4.0, c.y + math.cos(rad) * 4.0, c.z)
    local veh = CreateVehicleServerSetter(joaat("sultan"), 'automobile', pos.x, pos.y, pos.z, hd)
    local t = 0
    while not DoesEntityExist(veh) and t < 50 do Wait(50); t = t + 1 end
    SetEntityRoutingBucket(veh, bucket)
    PD_M0.veh = veh
    local owners = {}
    for _ = 1, 10 do
        Wait(300)
        owners[#owners + 1] = NetworkGetEntityOwner(veh)
    end
    return report({ ownersOverTime = owners })
elseif step == 'seat' then
    SetPedIntoVehicle(ped, PD_M0.veh, -1)
    Wait(1500)
    return report()
elseif step == 'move' then
    SetPlayerRoutingBucket(src, 0)
    Wait(1500)
    return report()
elseif step == 'clear' then
    if PD_M0.veh and DoesEntityExist(PD_M0.veh) then DeleteEntity(PD_M0.veh) end
    PD_M0.veh = nil
    SetPlayerRoutingBucket(src, 0)
    Wait(300)
    return report()
end
return { error = 'unknown STEP ' .. tostring(step) }
