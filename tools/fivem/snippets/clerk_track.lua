-- Dev: logs the near robbery post's clerk every frame for SECS seconds (prefix POST=57 SECS=60) into CLERKTRACK,
-- for finding where he goes out of sight or jumps: the time since start (ms), his position, whether he's visible,
-- his heading, alpha, room key and interior, and the post's state. Read it back with READ=true (and STEP=n to thin it).
if READ then
    local out, step = {}, STEP or 1
    for i = 1, #(CLERKTRACK or {}), step do out[#out + 1] = CLERKTRACK[i] end
    return out
end
CLERKTRACK = {}
local post, secs = POST or 57, SECS or 60
CreateThread(function()
    local t0 = GetGameTimer()
    local last
    while GetGameTimer() - t0 < secs * 1000 do
        local g = GlobalState['pdRob:' .. post]
        local c = g and g.net and NetworkGetEntityFromNetworkId(g.net) or 0
        local line
        if c ~= 0 and DoesEntityExist(c) then
            local p = GetEntityCoords(c)
            line = ('%5d %.2f %.2f %.2f h=%.0f vis=%s a=%d room=%x int=%d onScreen=%s %s'):format(GetGameTimer() - t0, p.x, p.y, p.z, GetEntityHeading(c),
                tostring(IsEntityVisible(c)), GetEntityAlpha(c), GetRoomKeyFromEntity(c) & 0xFFFFFFFF, GetInteriorFromEntity(c),
                tostring(IsEntityOnScreen(c)), g.state)
        else
            line = ('%5d no clerk %s'):format(GetGameTimer() - t0, g and g.state or '-')
        end
        -- only changes (position to 2 cm) and every 500 ms, so the log stays readable
        local key = line:sub(7)
        if key ~= last or (GetGameTimer() - t0) % 500 < 17 then CLERKTRACK[#CLERKTRACK + 1] = line last = key end
        Wait(0)
    end
end)
return 'tracking'
