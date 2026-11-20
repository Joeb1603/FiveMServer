-- Client: log the drill twice a second for two minutes into DRILLLOG (stage, the game's numbers, the camera).
-- Read it with mission_drill_read.lua.
DRILLLOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 120000 do
        local d = exports.pd_mission:devDrill()
        local cam = GetFinalRenderedCamCoord()
        DRILLLOG[#DRILLLOG + 1] = { t = GetGameTimer() - t0, stage = d.stage, g = d.game, cam = cam,
                                    state = IsTaskMoveNetworkActive(PlayerPedId()) and GetTaskMoveNetworkState(PlayerPedId()) or '-' }
        Wait(500)
    end
end)
return true
