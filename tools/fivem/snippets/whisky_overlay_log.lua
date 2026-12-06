-- Client: for SECS seconds logs every 100 ms pd_property's whiskey overlay (devActivities().overlay: the amber
-- glass over the old one, full or not, the old glass's alpha) and the drink's running state. Read with:
-- return json.encode(WO_LOG)
local secs = SECS or 40
SECS = nil
WO_LOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    local last
    while GetGameTimer() - t0 < secs * 1000 do
        local s = exports.pd_property:devActivities()
        local o = s.overlay
        local line = ('%s %s'):format(o and ('full=' .. tostring(o.full) .. ' alpha=' .. o.alpha .. ' att=' .. tostring(o.attached) .. ' restarts=' .. tostring(o.restarts) .. ' ph=' .. tostring(o.phase)) or 'none',
            tostring(s.running))
        if line ~= last then
            WO_LOG[#WO_LOG + 1] = ('%.1f %s'):format((GetGameTimer() - t0) / 1000, line)
            last = line
        end
        Wait(100)
    end
end)
return 'logging'
