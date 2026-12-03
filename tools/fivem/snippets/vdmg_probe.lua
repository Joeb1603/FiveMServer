-- Vehicle damage probe (ROADMAP item 1): how dents read back and go back on.
--   MODE='spawn' MODEL='sultan'        a networked car 8 m in front of the player; returns its net id (VNET)
--   MODE='sample' VNET=n [GRID={5,7,3}] the deformation at a grid over the model box (points over 0.005 m)
--   MODE='hit' VNET=n X,Y,Z=.. F=.. R=.. the dent SetVehicleDamage makes at that offset, then the sample
--   MODE='state' VNET=n                 health numbers and parts
local function veh()
    if VNET then return NetToVeh(VNET) end
    return GetVehiclePedIsIn(PlayerPedId(), true)
end

local function sample(v, grid)
    grid = grid or { 5, 7, 3 }
    local min, max = GetModelDimensions(GetEntityModel(v))
    local out = {}
    for i = 0, grid[1] - 1 do
        for j = 0, grid[2] - 1 do
            for k = 0, grid[3] - 1 do
                local o = vector3(min.x + (max.x - min.x) * i / (grid[1] - 1), min.y + (max.y - min.y) * j / (grid[2] - 1),
                    min.z + (max.z - min.z) * k / (grid[3] - 1))
                local d = GetVehicleDeformationAtPos(v, o.x, o.y, o.z)
                if #d > 0.005 then
                    out[#out + 1] = { o = { math.floor(o.x * 100) / 100, math.floor(o.y * 100) / 100, math.floor(o.z * 100) / 100 },
                        d = { math.floor(d.x * 1000) / 1000, math.floor(d.y * 1000) / 1000, math.floor(d.z * 1000) / 1000 }, len = math.floor(#d * 1000) / 1000 }
                end
            end
        end
    end
    return { min = min, max = max, n = #out, points = out }
end

local function state(v)
    local w, d, t = {}, {}, {}
    for i = 0, 7 do if not IsVehicleWindowIntact(v, i) then w[#w + 1] = i end end
    for i = 0, 5 do if IsVehicleDoorDamaged(v, i) then d[#d + 1] = i end end
    for i = 0, 7 do if IsVehicleTyreBurst(v, i, false) then t[#t + 1] = i end end
    return { body = GetVehicleBodyHealth(v), engine = GetVehicleEngineHealth(v), tank = GetVehiclePetrolTankHealth(v),
        health = GetEntityHealth(v), windows = w, doors = d, tyres = t, owner = NetworkHasControlOfEntity(v) }
end

if MODE == 'spawn' then
    local model = joaat(MODEL or 'sultan')
    RequestModel(model)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < t do Wait(0) end
    local ped = PlayerPedId()
    local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, 8.0, 0.5)
    local v = CreateVehicle(model, p.x, p.y, p.z, GetEntityHeading(ped) + 90.0, true, false)
    SetVehicleOnGroundProperly(v)
    SetModelAsNoLongerNeeded(model)
    SetEntityAsMissionEntity(v, true, true)
    return { net = VehToNet(v) }
elseif MODE == 'sample' then
    return sample(veh(), GRID)
elseif MODE == 'hit' then
    local v = veh()
    SetVehicleDamage(v, X + 0.0, Y + 0.0, Z + 0.0, F + 0.0, R + 0.0, true)
    Wait(WAITMS or 0)
    return { state = state(v), sample = sample(v, GRID) }
elseif MODE == 'state' then
    return state(veh())
end
