-- Client: for SECS seconds samples, every 100 ms, the telescope's sounds (playing or not), its zoom and turn, and the
-- peds and vehicles that exist (all, and within 150 m of the camera). Read with: return json.encode(TELE_SAMPLE)
local secs = SECS or 6
SECS = nil
TELE_SAMPLE = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < secs * 1000 do
        local s = exports.pd_property:devTelescope()
        local cam = GetFinalRenderedCamCoord()
        local peds, near, vehs, vnear, moving = 0, 0, 0, 0, 0
        for _, p in ipairs(GetGamePool('CPed')) do
            peds = peds + 1
            if #(GetEntityCoords(p) - cam) < 150.0 then near = near + 1 end
        end
        for _, v in ipairs(GetGamePool('CVehicle')) do
            vehs = vehs + 1
            if #(GetEntityCoords(v) - cam) < 150.0 then vnear = vnear + 1 end
            if GetEntitySpeed(v) > 1.0 then moving = moving + 1 end
        end
        TELE_SAMPLE[#TELE_SAMPLE + 1] = {
            t = GetGameTimer() - t0, x = s.changeX, y = s.changeY, zoom = s.zoom,
            playing = s.snd and { v = not s.snd.turnVert, h = not s.snd.turnHori, z = not s.snd.zoom } or nil,
            peds = peds, pedsNear = near, vehs = vehs, vehsNear = vnear, moving = moving,
        }
        Wait(100)
    end
end)
return 'sampling'
