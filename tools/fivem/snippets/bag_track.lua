-- Dev: logs the near robbery post's bag against their scene's phase every frame for SECS seconds (prefix POST=57
-- SECS=60) into BAGTRACK: the phase, the bag's position and whether it is visible. READ=true reads it back.
if READ then return BAGTRACK end
BAGTRACK = {}
local post, secs = POST or 57, SECS or 60
CreateThread(function()
    local t0 = GetGameTimer()
    local last
    while GetGameTimer() - t0 < secs * 1000 do
        local g = GlobalState['pdRob:' .. post]
        local scene = g and g.scene and NetworkGetLocalSceneFromNetworkId(g.scene) or -1
        local phase = scene ~= -1 and IsSynchronizedSceneRunning(scene) and GetSynchronizedScenePhase(scene) or -1
        local me = GetEntityCoords(PlayerPedId())
        local b = GetClosestObjectOfType(me.x, me.y, me.z, 8.0, joaat('p_poly_bag_01_s'), false, false, false)
        if phase >= 0 and b ~= 0 then
            local c = GetEntityCoords(b)
            local line = ('%.3f %.2f %.2f %.2f vis=%s'):format(phase, c.x, c.y, c.z, tostring(IsEntityVisible(b)))
            if line ~= last then BAGTRACK[#BAGTRACK + 1] = line last = line end
        end
        Wait(0)
    end
end)
return 'tracking'
