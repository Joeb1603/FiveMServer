-- Client: log, every frame for SECONDS (default 12), what decides whether an interior draws: the fade, the
-- ped's interior and room, the interior the camera renders from (GET_INTERIOR_FROM_PRIMARY_VIEW), whether
-- that interior is ready, and the camera. Read the result with a second call: return INTERIOR_LOG.
-- Lines are only kept when something changed (camera moves over 0.5 m count). Prefix: SECONDS=8
local secs = SECONDS or 12
SECONDS = nil
INTERIOR_LOG = { running = true, lines = {} }
CreateThread(function()
    local t0 = GetGameTimer()
    local last, lastCam
    while GetGameTimer() - t0 < secs * 1000 do
        local ped = PlayerPedId()
        local view = Citizen.InvokeNative(0xE7D267EC6CA966C3)   -- GET_INTERIOR_FROM_PRIMARY_VIEW
        local cam = GetFinalRenderedCamCoord()
        local s = ('fade=%s%s%s ped=%d room=%d view=%d ready=%s script=%s'):format(
            IsScreenFadedOut() and 'out' or (IsScreenFadingIn() and 'in' or (IsScreenFadingOut() and 'going' or 'clear')),
            '', '', GetInteriorFromEntity(ped), GetRoomKeyFromEntity(ped), view or -1,
            tostring(view and view ~= 0 and IsInteriorReady(view) == 1), tostring(IsCamRendering(GetRenderingCam()) == 1))
        if s ~= last or not lastCam or #(cam - lastCam) > 0.5 then
            INTERIOR_LOG.lines[#INTERIOR_LOG.lines + 1] = ('%5d %s cam=%.1f,%.1f,%.1f'):format(GetGameTimer() - t0, s, cam.x, cam.y, cam.z)
            last, lastCam = s, cam
        end
        Wait(0)
    end
    INTERIOR_LOG.running = false
end)
return true
