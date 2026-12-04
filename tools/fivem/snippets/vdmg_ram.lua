-- Vehicle damage probe (the "lost" details): ram a fresh car with a hidden car and see what an impact leaves.
-- NEW=true makes a fresh light-grey local car TARGET 8 m ahead (frozen unless MOVE). Each call rams it once:
-- RAMMER (model, default rcbandito) starts DIST m out from offset AT={x,y,z} (car-relative) along DIR={x,y,z}
-- (car-relative, pointing into the car; default from the box centre through AT) and is driven at SPEED m/s
-- until it touches (or 2 s), then let go. HIDE=false shows the rammer. Returns what changed.
local function yes(x) return x == true or x == 1 end
local function q(h, ...) return yes(Citizen.InvokeNative(h, ..., Citizen.ReturnResultAnyway())) end
local function state(v)
    local w, d = {}, {}
    for i = 0, 7 do if not IsVehicleWindowIntact(v, i) then w[#w + 1] = i end end
    for i = 0, 5 do d[#d + 1] = ('%d:%s%.2f'):format(i, IsVehicleDoorDamaged(v, i) and 'X' or '', GetVehicleDoorAngleRatio(v, i)) end
    return { decals = q(0xD37B43EB5FB2E301, v), lights = (q(0x957511EA92CF8139, v) and 'L' or '-') .. (q(0x2DFAF27126D5D66A, v) and 'R' or '-'),
        bumpers = (q(0xC9D76A6A7441F5A4, v, true) and 'Foff' or q(0xB27089B11E5DBCAD, v, true) and 'Floose' or 'F') .. '/' ..
            (q(0xC9D76A6A7441F5A4, v, false) and 'Roff' or q(0xB27089B11E5DBCAD, v, false) and 'Rloose' or 'R'),
        windows = table.concat(w, ','), doors = table.concat(d, ' '), body = math.floor(GetVehicleBodyHealth(v)),
        engine = math.floor(GetVehicleEngineHealth(v)) }
end
if NEW or not (TARGET and DoesEntityExist(TARGET)) then
    if TARGET and DoesEntityExist(TARGET) then DeleteEntity(TARGET) end
    local m = joaat(MODEL or 'sultan')
    RequestModel(m)
    while not HasModelLoaded(m) do Wait(0) end
    local ped = PlayerPedId()
    local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, 8.0, 0.5)
    TARGET = CreateVehicle(m, p.x, p.y, p.z, GetEntityHeading(ped) + (TURN or 90.0), false, false)
    SetVehicleOnGroundProperly(TARGET)
    SetVehicleCustomPrimaryColour(TARGET, 200, 200, 205)
    SetVehicleCustomSecondaryColour(TARGET, 200, 200, 205)
    SetVehicleDirtLevel(TARGET, 0.0)
    Wait(400)
    NEW = nil
end
local v = TARGET
if not MOVE then FreezeEntityPosition(v, true) end
if not AT then return state(v) end
local min, max = GetModelDimensions(GetEntityModel(v))
local at = vector3(AT[1] + 0.0, AT[2] + 0.0, AT[3] + 0.0)
local dir = DIR and vector3(DIR[1] + 0.0, DIR[2] + 0.0, DIR[3] + 0.0) or (at - (min + max) / 2)
dir = dir / #dir
local before = state(v)
local rm = joaat(RAMMER or 'rcbandito')
RequestModel(rm)
local t = GetGameTimer() + 3000
while not HasModelLoaded(rm) and GetGameTimer() < t do Wait(0) end
local s = GetOffsetFromEntityInWorldCoords(v, at.x - dir.x * (DIST or 3.0), at.y - dir.y * (DIST or 3.0), at.z - dir.z * (DIST or 3.0))
local e = GetOffsetFromEntityInWorldCoords(v, at.x, at.y, at.z)
local w = (e - s) / #(e - s)
local r
if IsModelAVehicle(rm) then
    r = CreateVehicle(rm, s.x, s.y, s.z, GetHeadingFromVector_2d(w.x, w.y), false, false)
else
    r = CreateObjectNoOffset(rm, s.x, s.y, s.z, false, false, true)
    FreezeEntityPosition(r, false)
    -- SET_OBJECT_PHYSICS_PARAMS(obj, mass, gravity, linear damping x3, angular damping x3, ...)
    SetObjectPhysicsParams(r, (MASS or 1500) + 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1.0, -1.0, -1.0)
    ActivatePhysics(r)
end
if HIDE ~= false then SetEntityVisible(r, false, false) end
SetEntityHasGravity(r, false)
local t0 = GetGameTimer()
while GetGameTimer() - t0 < 2000 do
    SetEntityVelocity(r, w.x * (SPEED or 15), w.y * (SPEED or 15), w.z * (SPEED or 15))
    if #(GetEntityCoords(r) - s) > (DIST or 3.0) - 0.1 then break end
    Wait(0)
end
Wait(400)
DeleteEntity(r)
Wait(300)
local after = state(v)
after.dentMm = math.floor(#GetVehicleDeformationAtPos(v, at.x, at.y, at.z) * 1000)
return { before = before, after = after }
