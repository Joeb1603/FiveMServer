-- Client: every 3 s for SECONDS (default 900), each bot as this client's body sees it (exports devBots): its act,
-- where it is going, held still for off-screen travel, on screen, how far from the camera, what was issued.
-- Kept in BODY_LOG; read it back with: return BODY_LOG
BODY_LOG = {}
BODY_LOG_GEN = (BODY_LOG_GEN or 0) + 1
local gen = BODY_LOG_GEN
local secs = SECONDS or 900
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < secs * 1000 and gen == BODY_LOG_GEN do
        local ok, bots = pcall(function() return exports.pd_mission:devBots() end)
        local row = {}
        for id, b in pairs(ok and bots or {}) do
            -- (the ids come as strings, the state's keys; 'enter' is the boarding log)
            if id ~= 'enter' and type(b) == 'table' and b.intent then
                local it = b.intent
                local to = it.to and string.format('%.0f,%.0f', it.to.x or it.to[1], it.to.y or it.to[2]) or '-'
                local p = b.pos and string.format('%.0f,%.0f', b.pos.x, b.pos.y) or '?'
                row[#row + 1] = string.format('%s %s %s>%s r%s own%s held%s scr%s col%s cam%.0f still%s %s', id, p,
                    it.act, to, tostring(it.radius or '-'), b.owned and 1 or 0, b.held and 1 or 0, b.onScreen and 1 or 0,
                    b.collision and 1 or 0, b.camDist or -1, b.hopStill and ('%.0f'):format(b.hopStill / 1000) or '-',
                    tostring(b.issued))
            end
        end
        table.sort(row)
        BODY_LOG[#BODY_LOG + 1] = string.format('%4.0f ', (GetGameTimer() - t0) / 1000) .. table.concat(row, ' | ')
        Wait(3000)
    end
end)
return true
