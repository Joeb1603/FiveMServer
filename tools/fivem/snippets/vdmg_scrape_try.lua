-- Vehicle scrapes (ROADMAP item 1, option 3): can a real scrape be made on purpose? On a fresh local car 7 m ahead
-- (frozen unless MOVE), a hidden local "rubber" (RUBBER model, default an object) is swept along its left side at
-- SPEED m/s, pressed IN metres into it, from front to back, at height H. Says whether the car got damage decals and
-- how much its health and dents changed. HIDE=false shows the rubber.
local model = joaat('sultan')
RequestModel(model)
while not HasModelLoaded(model) do Wait(0) end
local ped = PlayerPedId()
if CAR and DoesEntityExist(CAR) then DeleteEntity(CAR) end
local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, 7.0, 0.5)
CAR = CreateVehicle(model, p.x, p.y, p.z, GetEntityHeading(ped) - 90.0, false, false)
SetVehicleOnGroundProperly(CAR)
SetVehicleCustomPrimaryColour(CAR, 10, 10, 12)
SetVehicleCustomSecondaryColour(CAR, 10, 10, 12)
SetVehicleDirtLevel(CAR, 0.0)
Wait(400)
if not MOVE then FreezeEntityPosition(CAR, true) end
local min, max = GetModelDimensions(model)
local function decals() return Citizen.InvokeNative(0xD37B43EB5FB2E301, CAR, Citizen.ReturnResultAnyway()) end
local body0 = GetVehicleBodyHealth(CAR)
local rmodel = joaat(RUBBER or 'prop_bollard_02a')
RequestModel(rmodel)
local t = GetGameTimer() + 3000
while not HasModelLoaded(rmodel) and GetGameTimer() < t do Wait(0) end
local h = H or 0.0
local from = GetOffsetFromEntityInWorldCoords(CAR, min.x - 0.25 + (IN or 0.1), max.y + 0.6, h)
local to = GetOffsetFromEntityInWorldCoords(CAR, min.x - 0.25 + (IN or 0.1), min.y - 0.6, h)
local r
if IsModelAVehicle(rmodel) then
    r = CreateVehicle(rmodel, from.x, from.y, from.z, GetEntityHeading(CAR) + 180.0, false, false)
else
    r = CreateObject(rmodel, from.x, from.y, from.z, false, false, false)
end
if HIDE ~= false then SetEntityVisible(r, false, false) end
SetEntityHasGravity(r, false)
local dir = (to - from) / #(to - from)
local steps = math.floor(#(to - from) / ((SPEED or 8) * 0.016))
local before = decals()
for i = 0, steps do
    local q = from + dir * (#(to - from) * i / steps)
    SetEntityCoordsNoOffset(r, q.x, q.y, q.z, false, false, false)
    SetEntityVelocity(r, dir.x * (SPEED or 8), dir.y * (SPEED or 8), dir.z * (SPEED or 8))
    Wait(0)
end
DeleteEntity(r)
Wait(300)
local dent = 0
for k = 0, 10 do
    local y = max.y - (max.y - min.y) * k / 10
    dent = math.max(dent, #GetVehicleDeformationAtPos(CAR, min.x, y, h))
end
local broken = {}
for i = 0, 7 do if not IsVehicleWindowIntact(CAR, i) then broken[#broken + 1] = i end end
return { windows = table.concat(broken, ','), before = before, after = decals(), body = body0 - GetVehicleBodyHealth(CAR), dentMm = math.floor(dent * 1000) }
