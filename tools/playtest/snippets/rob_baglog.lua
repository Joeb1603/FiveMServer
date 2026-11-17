-- Logs the post's bag position, visibility and the scene phase every 100 ms for 45 s into BAGLOG.
BAGLOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 45000 do
        local s = exports.pd_robbery:devState()
        if s and s.bagCoords and (s.scenePhase or 0) > 0.83 then
            BAGLOG[#BAGLOG + 1] = string.format('%5d %s ph=%s vis=%s z=%.2f x=%.2f y=%.2f', GetGameTimer() - t0, s.state,
                s.scenePhase and string.format('%.3f', s.scenePhase) or '-', tostring(s.bagVisible), s.bagCoords.z, s.bagCoords.x, s.bagCoords.y)
        end
        Wait(0)
    end
end)
return true
