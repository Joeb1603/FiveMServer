-- Vehicle damage probe: can a headlight be broken and a bumper loosened / knocked off on purpose?
-- A fresh local car 8 m ahead (CAR). TEST='light' shoots a zero-damage bullet at headlight_l from the front;
-- TEST='bumper' hits bumper_f with SetVehicleDamage force F (repeated N times); TEST='bumpershot' shoots the
-- bumper N times. Returns the part states after.
local function yes(x) return x == true or x == 1 end
local function q(h, ...) return yes(Citizen.InvokeNative(h, ..., Citizen.ReturnResultAnyway())) end
local function states(v)
    return { lHead = q(0x957511EA92CF8139, v), rHead = q(0x2DFAF27126D5D66A, v),
        fLoose = q(0xB27089B11E5DBCAD, v, true), fOff = q(0xC9D76A6A7441F5A4, v, true),
        rLoose = q(0xB27089B11E5DBCAD, v, false), rOff = q(0xC9D76A6A7441F5A4, v, false),
        body = GetVehicleBodyHealth(v), engine = GetVehicleEngineHealth(v), decals = q(0xD37B43EB5FB2E301, v) }
end
if not (CAR and DoesEntityExist(CAR)) or NEW then
    if CAR and DoesEntityExist(CAR) then DeleteEntity(CAR) end
    local model = joaat(MODEL or 'sultan')
    RequestModel(model)
    while not HasModelLoaded(model) do Wait(0) end
    local p = GetOffsetFromEntityInWorldCoords(PlayerPedId(), 0.0, 8.0, 0.5)
    CAR = CreateVehicle(model, p.x, p.y, p.z, GetEntityHeading(PlayerPedId()) + 90.0, NET == true, false)
    SetVehicleOnGroundProperly(CAR)
    Wait(300)
end
local v = CAR
local w = joaat('WEAPON_PISTOL')
RequestWeaponAsset(w, 31, 0)
while not HasWeaponAssetLoaded(w) do Wait(0) end
local function shootAt(world, fromOff)
    local from = GetOffsetFromEntityInWorldCoords(v, fromOff.x, fromOff.y, fromOff.z)
    ShootSingleBulletBetweenCoords(from.x, from.y, from.z, world.x, world.y, world.z, DMG or 0, true, w, 0, false, true, 1000.0)
end
local before = states(v)
if TEST == 'light' then
    local b = GetEntityBoneIndexByName(v, BONE or 'headlight_l')
    local at = GetWorldPositionOfEntityBone(v, b)
    local off = GetOffsetFromEntityGivenWorldCoords(v, at.x, at.y, at.z)
    shootAt(at, vector3(off.x, off.y + 3.0, off.z + 0.2))
elseif TEST == 'bumper' then
    local b = GetEntityBoneIndexByName(v, BONE or 'bumper_f')
    local at = GetWorldPositionOfEntityBone(v, b)
    local off = GetOffsetFromEntityGivenWorldCoords(v, at.x, at.y, at.z)
    for _ = 1, N or 1 do SetVehicleDamage(v, off.x, off.y, off.z, (F or 100) + 0.0, 1000.0, true) Wait(100) end
elseif TEST == 'bumpershot' then
    local b = GetEntityBoneIndexByName(v, BONE or 'bumper_f')
    local at = GetWorldPositionOfEntityBone(v, b)
    local off = GetOffsetFromEntityGivenWorldCoords(v, at.x, at.y, at.z)
    for i = 1, N or 5 do
        local side = (i % 3 - 1) * 0.4
        local hit = GetOffsetFromEntityInWorldCoords(v, off.x + side, off.y, off.z)
        shootAt(hit, vector3(off.x + side, off.y + 3.0, off.z + 0.3))
        Wait(60)
    end
end
Wait(400)
return { before = before, after = states(v) }
