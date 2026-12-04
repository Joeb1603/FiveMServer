-- Vehicle scrapes (ROADMAP item 1, option 3): which decal render settings exist and land on a car?
-- MODE='scan' FROM=1000 TO=11000: on a fresh local car 7 m ahead (CAR), ADD_DECAL(id, ..., isDynamic=true) at the
-- middle of its left side for each id; returns the ids that made a decal (each removed straight away).
-- MODE='show' IDS={...}: puts those ids along the car's left side, 0.5 m apart, and leaves them (for a look).
-- MODE='clear': removes the car.
local function car()
    if CAR and DoesEntityExist(CAR) and not NEW then return CAR end
    if CAR and DoesEntityExist(CAR) then DeleteEntity(CAR) end
    local model = joaat(MODEL or 'sultan')
    RequestModel(model)
    while not HasModelLoaded(model) do Wait(0) end
    local ped = PlayerPedId()
    local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, 7.0, 0.5)
    -- its left side towards the player
    CAR = CreateVehicle(model, p.x, p.y, p.z, GetEntityHeading(ped) - 90.0, false, false)
    SetVehicleOnGroundProperly(CAR)
    SetVehicleColours(CAR, 0, 0)
    Wait(300)
    return CAR
end

local function place(v, id, along, height, w, h)
    local min = GetModelDimensions(GetEntityModel(v))
    local pos = GetOffsetFromEntityInWorldCoords(v, min.x - (OUT or 0.05), along, height)
    local inward = GetOffsetFromEntityInWorldCoords(v, 1.0, along, height) - GetOffsetFromEntityInWorldCoords(v, 0.0, along, height)
    local fwd = GetOffsetFromEntityInWorldCoords(v, 0.0, 1.0, 0.0) - GetOffsetFromEntityInWorldCoords(v, 0.0, 0.0, 0.0)
    return AddDecal(id, pos.x, pos.y, pos.z, inward.x, inward.y, inward.z, fwd.x, fwd.y, fwd.z, w or 0.5, h or 0.35,
        1.0, 1.0, 1.0, 1.0, -1.0, false, true, COMPLEX == true)
end

if MODE == 'clear' then
    if CAR and DoesEntityExist(CAR) then DeleteEntity(CAR) end
    CAR = nil
    return 'cleared'
elseif MODE == 'scan' then
    local v = car()
    local found = {}
    local n = 0
    for id = FROM or 1000, TO or 11000 do
        local d = place(v, id, 0.0, 0.1)
        if d and d ~= 0 then
            found[#found + 1] = id
            RemoveDecal(d)
        end
        n = n + 1
        if n % 200 == 0 then Wait(0) end
    end
    return { count = #found, ids = table.concat(found, ',') }
elseif MODE == 'show' then
    NEW = true
    local v = car()
    NEW = nil
    local min, max = GetModelDimensions(GetEntityModel(v))
    local out = {}
    for i, id in ipairs(IDS) do
        local along = max.y - 0.4 - (i - 1) * ((max.y - min.y - 0.8) / math.max(1, #IDS - 1))
        local d = place(v, id, along, (i % 2 == 0) and 0.25 or -0.05, 0.45, 0.3)
        out[#out + 1] = id .. ':' .. tostring(d)
    end
    Wait(300)
    return { placed = table.concat(out, ' '), decals = Citizen.InvokeNative(0xD37B43EB5FB2E301, v, Citizen.ReturnResultAnyway()) }
end
