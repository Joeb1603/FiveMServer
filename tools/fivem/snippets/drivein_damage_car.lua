-- DEV: a damaged street car for the drive-in test (tools/property/VEHICLES.md, the drive-in): the player sits in a
-- Sultan at Eclipse Towers' garage approach with its front dented, the front right window smashed, the front left
-- tyre burst, the boot off and two bullet holes in the driver door, then returns pd_property's reading of it.
--   python tools/fivem/devexec.py --file tools/fivem/snippets/drivein_damage_car.lua --timeout 30
-- Then drive in (walk.py run damage_drive_in) and compare with the garage copy's reading
-- (exports.pd_property:devDamage('read', net)). Elsewhere: prefix X,Y,Z,H=... (the car's spot).
local X, Y, Z, H = X or -796.2, Y or 284.0, Z or 85.8, H or 0.0
_G.X, _G.Y, _G.Z, _G.H = nil, nil, nil, nil     -- devexec globals outlive the call
local m = joaat('sultan')
RequestModel(m) while not HasModelLoaded(m) do Wait(0) end
local ped = PlayerPedId()
local old = GetVehiclePedIsIn(ped, false)
if old ~= 0 then SetEntityAsMissionEntity(old, true, true) DeleteVehicle(old) end
SetEntityCoords(ped, X, Y, Z + 1.0, false, false, false, false)
Wait(1500)
local v = CreateVehicle(m, X, Y, Z, H, true, true)
SetVehicleOnGroundProperly(v)
SetPedIntoVehicle(ped, v, -1)
SetVehicleEngineOn(v, true, true, false)
SetEntityProofs(ped, true, true, true, true, true, true, true, true)
Wait(500)
for _, x in ipairs({ -0.6, 0.0, 0.6 }) do SetVehicleDamage(v, x, 2.2, 0.2, 14.0, 1000.0, true) end
SmashVehicleWindow(v, 1)
SetVehicleTyreBurst(v, 0, true, 1000.0)
SetVehicleDoorBroken(v, 5, true)
-- Two holes in the driver door (zero-damage script bullets, as pd_core's damage tool fires them).
local door = GetOffsetFromEntityInWorldCoords(v, -1.0, 0.3, 0.1)
for i = 0, 1 do
    local from = GetOffsetFromEntityInWorldCoords(v, -3.0, 0.3 + i * 0.4, 0.2)
    local to = GetOffsetFromEntityInWorldCoords(v, -0.9, 0.3 + i * 0.4, 0.1)
    ShootSingleBulletBetweenCoords(from.x, from.y, from.z, to.x, to.y, to.z, 0, true, joaat('WEAPON_PISTOL'), 0, true, false, 1000.0)
    Wait(200)
end
Wait(2500)
SetGameplayCamRelativeHeading(0.0)
local r = exports.pd_property:devDamage('read', VehToNet(v))
return { net = VehToNet(v), door = door, read = r, body = GetVehicleBodyHealth(v) }
