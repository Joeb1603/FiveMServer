-- Logs the hold-up's till scene every frame for SECS (default 40) into SCENELOG: the server's state and rate, the
-- scene's network id, its local handle, whether it runs and its phase, the clerk's scene anim and its time, and the
-- bag's position. A scene id that changes, or a phase that drops, is the scene started again (Joe, 2026-12-11:
-- "the teller not dropping the bag properly and then doing the fill animation a second time").
SCENELOG = {}
SCENELOG_DONE = false
local secs = SECS or 40
CreateThread(function()
    local t0 = GetGameTimer()
    local bagHash = joaat('p_poly_bag_01_s')
    local lastLine, lastAt = nil, 0
    while GetGameTimer() - t0 < secs * 1000 do
        local s = exports.pd_robbery:devState()
        local g = s and GlobalState['pdRob:' .. s.post]
        if g then
            local ped = g.net and NetworkGetEntityFromNetworkId(g.net) or 0
            local loc = g.scene and NetworkGetLocalSceneFromNetworkId(g.scene) or -1
            local running = loc ~= -1 and IsSynchronizedSceneRunning(loc)
            local phase = running and GetSynchronizedScenePhase(loc) or -1
            local anim = ped ~= 0 and IsEntityPlayingAnim(ped, 'mp_am_hold_up', 'holdup_victim_20s', 3)
            local animT = anim and GetEntityAnimCurrentTime(ped, 'mp_am_hold_up', 'holdup_victim_20s') or -1
            local bag = GetClosestObjectOfType(GetEntityCoords(ped ~= 0 and ped or PlayerPedId()), 6.0, bagHash, false, false, false)
            local b = bag ~= 0 and GetEntityCoords(bag) or vector3(0, 0, 0)
            local line = string.format('%s r%s sc%s loc%d run%d ph%.3f anim%d t%.3f bag%d %.2f,%.2f,%.2f vis%d owner%d',
                g.state, tostring(g.rate), tostring(g.scene), loc, running and 1 or 0, phase, anim and 1 or 0, animT,
                bag ~= 0 and 1 or 0, b.x, b.y, b.z, bag ~= 0 and IsEntityVisible(bag) and 1 or 0,
                ped ~= 0 and NetworkHasControlOfEntity(ped) and 1 or 0)
            -- every change at once (each frame), and four times a second otherwise
            local key = line:gsub('ph[%d%.%-]+', ''):gsub('t[%d%.%-]+ ', ''):gsub('[%-%d%.]+,[%-%d%.]+,[%-%d%.]+', '')
            if key ~= lastLine or GetGameTimer() - lastAt >= 250 then
                SCENELOG[#SCENELOG + 1] = string.format('%6d %s', GetGameTimer() - t0, line)
                lastLine, lastAt = key, GetGameTimer()
            end
        end
        Wait(0)
    end
    SCENELOG_DONE = true
end)
return true
