-- DEV (server): move the first player's car and the player into routing bucket BUCKET (default 19990) together, for
-- the drive-in's go/no-go test (snippets/bucket_move_log.lua logs what the client keeps).
--   ORDER='car' (default): SetEntityRoutingBucket, then SetPlayerRoutingBucket, the same tick
--   ORDER='player': the player first, then the car, the same tick
--   GAP=ms: wait that long between the two
--   TO={x,y,z,h}: also move the car there (SetEntityCoords) right after
-- Back to bucket 0: BUCKET=0.
local ORDER, BUCKET, GAP, TO = ORDER or 'car', BUCKET or 19990, GAP or 0, TO
_G.ORDER, _G.BUCKET, _G.GAP, _G.TO = nil, nil, nil, nil
local src = tonumber(GetPlayers()[1])
local ped = GetPlayerPed(src)
local veh = GetVehiclePedIsIn(ped, false)
if veh == 0 then return 'player not in a car (server view)' end
local before = { carBucket = GetEntityRoutingBucket(veh), playerBucket = GetPlayerRoutingBucket(src),
    net = NetworkGetNetworkIdFromEntity(veh), owner = NetworkGetEntityOwner(veh) }
local function car() SetEntityRoutingBucket(veh, BUCKET) end
local function player() SetPlayerRoutingBucket(src, BUCKET) end
if ORDER == 'player' then player() if GAP > 0 then Wait(GAP) end car()
else car() if GAP > 0 then Wait(GAP) end player() end
if TO then SetEntityCoords(veh, TO[1] + 0.0, TO[2] + 0.0, TO[3] + 0.0, false, false, false, false) if TO[4] then SetEntityHeading(veh, TO[4] + 0.0) end end
Wait(1000)
return { before = before, after = { exists = DoesEntityExist(veh), carBucket = DoesEntityExist(veh) and GetEntityRoutingBucket(veh),
    playerBucket = GetPlayerRoutingBucket(src), net = DoesEntityExist(veh) and NetworkGetNetworkIdFromEntity(veh),
    owner = DoesEntityExist(veh) and NetworkGetEntityOwner(veh), inCar = GetVehiclePedIsIn(ped, false) == veh } }
