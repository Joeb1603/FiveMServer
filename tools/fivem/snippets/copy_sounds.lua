-- Dev: are the hidden damage copies heard? A frozen, invisible, collision-less Sultan UP metres above the player
-- (prefix UP=25.0), then: 4 tyres burst, 2 windows smashed, a heavy dent run (SET_VEHICLE_DAMAGE x20), a 5-damage
-- pistol bullet into a headlight. One every 2.5 s, logged in COPYLOG with game times.
COPYLOG = {}
local function note(s) COPYLOG[#COPYLOG + 1] = GetGameTimer() .. ' ' .. s end
local up = (UP or 25.0) + 0.0
CreateThread(function()
    local m = joaat('sultan')
    RequestModel(m)
    while not HasModelLoaded(m) do Wait(0) end
    local w = joaat('WEAPON_PISTOL')
    RequestWeaponAsset(w, 31, 0)
    while not HasWeaponAssetLoaded(w) do Wait(0) end
    local p = GetEntityCoords(PlayerPedId())
    local v = CreateVehicle(m, p.x, p.y, p.z + up, 0.0, false, false)
    SetEntityVisible(v, false, false)
    SetEntityCollision(v, false, false)
    FreezeEntityPosition(v, true)
    SetVehicleAutoRepairDisabled(v, true)
    note('made ' .. up) Wait(2500)
    note('tyres') for i = 0, 3 do SetVehicleTyreBurst(v, i, true, 1000.0) end Wait(2500)
    note('smash') SmashVehicleWindow(v, 0) SmashVehicleWindow(v, 1) Wait(2500)
    note('dents') for _ = 1, 20 do SetVehicleDamage(v, 0.0, 2.0, 0.3, 10.0, 1000.0, true) end Wait(2500)
    local b = GetEntityBoneIndexByName(v, 'headlight_l')
    local at = GetWorldPositionOfEntityBone(v, b)
    local from = GetOffsetFromEntityInWorldCoords(v, -0.6, 3.5, 0.6)
    note('light bullet') ShootSingleBulletBetweenCoords(from.x, from.y, from.z, at.x, at.y, at.z, 5, true, w, 0, false, true, 1000.0)
    Wait(2500)
    note('done') DeleteEntity(v)
end)
return 'started'
