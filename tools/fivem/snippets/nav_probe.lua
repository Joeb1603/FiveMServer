-- Client: walks the player to X,Y,Z along the navmesh (TaskFollowNavMeshToCoord) and logs where it went every
-- 0.5 s, to lay out a walk.py route through a building (the route is then walked with the pad from the start).
-- Prefix: X,Y,Z=-802.0,334.3,206.8 ; read with: return json.encode(NAV_PROBE), NAV_PROBE_DONE
local x, y, z = X + 0.0, Y + 0.0, Z + 0.0
X, Y, Z = nil, nil, nil
NAV_PROBE, NAV_PROBE_DONE = {}, false
CreateThread(function()
    local ped = PlayerPedId()
    TaskFollowNavMeshToCoord(ped, x, y, z, 1.0, 30000, 0.3, 0, 0.0)
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 30000 do
        local p = GetEntityCoords(ped)
        NAV_PROBE[#NAV_PROBE + 1] = ('%.2f,%.2f,%.2f'):format(p.x, p.y, p.z)
        if #(p.xy - vector2(x, y)) < 0.5 then break end
        Wait(500)
    end
    NAV_PROBE_DONE = true
end)
return 'walking'
