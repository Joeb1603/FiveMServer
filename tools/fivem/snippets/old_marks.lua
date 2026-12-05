-- Dev: what the restore did before 2026-12-05, once, to see the marks it left. KIND = 'hole': the Premier's (vehicleid
-- 34) logged hole at 530,-104,-4 cm shot the old way (from 0.35 m back along its direction, ending 5% past it), which
-- the new check found hits the garage wall. KIND = 'sweep': an RC car (`rcbandito`) dragged 1.2 m at 6 m/s with its
-- bottom 0.3 m under the floor at X, Y (the old sweeps put it up to 0.56 m under). Returns where.
local w = joaat('WEAPON_PISTOL')
if KIND == 'hole' then
    local V
    for _, v in ipairs(GetGamePool('CVehicle')) do if Entity(v).state.vehicleid == 34 then V = v end end
    if not V then return 'no premier' end
    local hole = exports.pd_property:devDamage('read', VehToNet(V)).holes
    local h
    for _, x in ipairs(hole) do if x[1] == 530 then h = x end end
    if not h then return 'no such hole' end
    RequestWeaponAsset(w, 31, 0)
    while not HasWeaponAssetLoaded(w) do Wait(0) end
    local at = GetOffsetFromEntityInWorldCoords(V, h[1] / 100, h[2] / 100, h[3] / 100)
    local dir = vector3(h[4] / 100, h[5] / 100, h[6] / 100)
    local from = GetOffsetFromEntityInWorldCoords(V, h[1] / 100 - dir.x * 0.35, h[2] / 100 - dir.y * 0.35, h[3] / 100 - dir.z * 0.35)
    for _ = 1, 3 do
        ShootSingleBulletBetweenCoords(from.x, from.y, from.z, at.x + (at.x - from.x) * 0.05, at.y + (at.y - from.y) * 0.05,
            at.z + (at.z - from.z) * 0.05, 0, true, w, 0, false, true, 1000.0)
        Wait(100)
    end
    return { from = from, at = at }
end
if KIND == 'sweep' then
    local m = joaat('rcbandito')
    RequestModel(m)
    while not HasModelLoaded(m) do Wait(0) end
    local rmin = GetModelDimensions(m)
    local z = -99.9999 - (DEPTH or 0.3) - rmin.z
    local r = CreateVehicle(m, X, Y - 0.6, z, 0.0, false, false)
    SetEntityVisible(r, false, false)
    SetEntityHasGravity(r, false)
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 200 do
        local k = (GetGameTimer() - t0) / 200
        SetEntityCoordsNoOffset(r, X, Y - 0.6 + k * 1.2, z, false, false, false)
        SetEntityVelocity(r, 0.0, 6.0, 0.0)
        Wait(0)
    end
    DeleteEntity(r)
    return { x = X, y = Y, z = z }
end
