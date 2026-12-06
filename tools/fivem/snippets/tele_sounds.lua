-- Client: for SECS seconds logs, whenever it changes (checked every frame), the telescope's turn, zoom and FOV
-- (rounded), which of its five sounds are playing (V/H = Turn up-down / sideways, L = Turn_Limit, Z = Zoom,
-- ZL = Zoom_Limit) and how many times each was started (devTelescope().plays). Read with: return json.encode(TS_LOG)
local secs = SECS or 30
SECS = nil
TS_LOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    local last
    while GetGameTimer() - t0 < secs * 1000 do
        local s = exports.pd_property:devTelescope()
        local snd, playing = s.snd, {}
        if snd then
            if not snd.turnVert then playing[#playing + 1] = 'V' end
            if not snd.turnHori then playing[#playing + 1] = 'H' end
            if not snd.turnLimit then playing[#playing + 1] = 'L' end
            if not snd.zoom then playing[#playing + 1] = 'Z' end
            if not snd.zoomLimit then playing[#playing + 1] = 'ZL' end
        end
        local p = s.plays or {}
        local line = ('x=%.0f y=%.0f zoom=%.0f [%s] Turn=%d Turn_Limit=%d Zoom=%d Zoom_Limit=%d'):format(
            s.changeX or 0, s.changeY or 0, s.zoom or 0, table.concat(playing, ','),
            p.Turn or 0, p.Turn_Limit or 0, p.Zoom or 0, p.Zoom_Limit or 0)
        if line ~= last then
            TS_LOG[#TS_LOG + 1] = ('%.2f %s'):format((GetGameTimer() - t0) / 1000, line)
            last = line
        end
        Wait(0)
    end
end)
return 'logging'
