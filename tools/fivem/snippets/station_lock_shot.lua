-- Client, the Prison Break Station on team 1 at "Shoot the lock off the container": stand 6 m in front of the
-- container's lock and fire one pistol round at it as the player (as the container test of 2026-11-22). Then logs,
-- every frame for SECONDS (default 90), the cutscene, the camera, the player's seat and the Casco into MOCAP_LOG
-- (read it with: return MOCAP_LOG).
local s = exports.pd_mission:devState().state
local ex = s and s.extras
local lockNet
for _, parts in pairs(ex or {}) do
    if parts.lock then lockNet = parts.lock end
end
if not lockNet then return 'no lock' end
local lock = NetToEnt(lockNet)
local lp = GetEntityCoords(lock)
local fwd = GetEntityForwardVector(lock)
local ped = PlayerPedId()
local stand = lp - fwd * 6.0
local hit, gz = GetGroundZFor_3dCoord(stand.x, stand.y, stand.z + 2.0, false)
SetEntityCoords(ped, stand.x, stand.y, (hit and gz or stand.z - 1.0) + 0.0, false, false, false, false)
GiveWeaponToPed(ped, GetHashKey('WEAPON_PISTOL'), 50, false, true)
MOCAP_LOG = {}
MOCAP_GEN = (MOCAP_GEN or 0) + 1
local gen = MOCAP_GEN
CreateThread(function()
    Wait(1500)
    local from = GetEntityCoords(ped) + vector3(0.0, 0.0, 0.6)
    ShootSingleBulletBetweenCoords(from.x, from.y, from.z, lp.x, lp.y, lp.z, 10, true, GetHashKey('WEAPON_PISTOL'), ped, true, false, 500.0)
    local t0 = GetGameTimer()
    local lastRow
    while GetGameTimer() - t0 < (SECONDS or 90) * 1000 and gen == MOCAP_GEN do
        local c, r = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
        local veh = GetVehiclePedIsIn(PlayerPedId(), false)
        local casco = s.vehicles and nil
        local row = string.format('cut%d fade%d cam %.1f,%.1f,%.1f h%.0f fov%.0f seat%s veh %s spd %.1f vis%d',
            IsCutscenePlaying() and 1 or 0, IsScreenFadedOut() and 1 or (IsScreenFadingOut() and 2 or (IsScreenFadingIn() and 3 or 0)),
            c.x, c.y, c.z, r.z, GetFinalRenderedCamFov(),
            veh ~= 0 and (GetPedInVehicleSeat(veh, -1) == PlayerPedId() and 'D' or 'P') or '-',
            veh ~= 0 and string.format('%.1f,%.1f,%.1f', table.unpack({ GetEntityCoords(veh).x, GetEntityCoords(veh).y, GetEntityCoords(veh).z })) or '-',
            veh ~= 0 and GetEntitySpeed(veh) or 0.0, IsEntityVisible(PlayerPedId()) and 1 or 0)
        local _ = casco
        if row ~= lastRow then
            MOCAP_LOG[#MOCAP_LOG + 1] = string.format('%6d %s', GetGameTimer() - t0, row)
            lastRow = row
        end
        Wait(0)
    end
end)
return { lock = { lp.x, lp.y, lp.z }, stand = { stand.x, stand.y } }
