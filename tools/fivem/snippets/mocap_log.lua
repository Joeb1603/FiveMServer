-- Client: every frame for SECONDS (default 60), a row whenever it changes: cutscene playing, the fade (1 black,
-- 2 fading out, 3 fading in), the rendered camera, the player's seat, vehicle and visibility. Kept in MOCAP_LOG;
-- read it with: return MOCAP_LOG
MOCAP_LOG = {}
MOCAP_GEN = (MOCAP_GEN or 0) + 1
local gen = MOCAP_GEN
CreateThread(function()
    local t0 = GetGameTimer()
    local lastRow
    while GetGameTimer() - t0 < (SECONDS or 60) * 1000 and gen == MOCAP_GEN do
        local ped = PlayerPedId()
        local c, r = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
        local veh = GetVehiclePedIsIn(ped, false)
        local p = GetEntityCoords(ped)
        local row = string.format('cut%d fade%d cam %.1f,%.1f,%.1f h%.0f fov%.0f seat%s ped %.1f,%.1f,%.1f vis%d',
            IsCutscenePlaying() and 1 or 0, IsScreenFadedOut() and 1 or (IsScreenFadingOut() and 2 or (IsScreenFadingIn() and 3 or 0)),
            c.x, c.y, c.z, r.z, GetFinalRenderedCamFov(),
            veh ~= 0 and (GetPedInVehicleSeat(veh, -1) == ped and 'D' or 'P') or '-', p.x, p.y, p.z,
            IsEntityVisible(ped) and 1 or 0)
        if row ~= lastRow then
            MOCAP_LOG[#MOCAP_LOG + 1] = string.format('%6d %s', GetGameTimer() - t0, row)
            lastRow = row
        end
        Wait(0)
    end
end)
return true
