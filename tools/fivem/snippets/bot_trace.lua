-- Server: every 2 s for SECONDS (default 120), each bot's place and intent, kept in BOT_LOG.
-- Read it back with: return BOT_LOG
BOT_LOG = {}
BOT_LOG_GEN = (BOT_LOG_GEN or 0) + 1
local gen = BOT_LOG_GEN        -- (a newer trace stops this one)
local secs = SECONDS or 120
local function anyBot()
    for _, e in ipairs(GetAllPeds()) do
        if Entity(e).state.pdBotIntent then return true end
    end
end
CreateThread(function()
    -- (WAIT_FRESH: started before a run, the clock begins once its bots are there)
    while WAIT_FRESH and not anyBot() and gen == BOT_LOG_GEN do Wait(500) end
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < secs * 1000 and gen == BOT_LOG_GEN do
        local row = {}
        for _, e in ipairs(GetAllPeds()) do
            local it = Entity(e).state.pdBotIntent
            if it then
                local c = GetEntityCoords(e)
                local veh = GetVehiclePedIsIn(e, false)
                row[#row + 1] = string.format('%s %.0f,%.0f %s%s%s hp%d', Entity(e).state.pdBotName or e, c.x, c.y,
                    it.act, it.to and string.format(' to %.0f,%.0f r%s', it.to.x or it.to[1], it.to.y or it.to[2], tostring(it.radius)) or '',
                    veh ~= 0 and string.format(' veh(eng%.0f body%.0f z%.0f)', GetVehicleEngineHealth(veh), GetVehicleBodyHealth(veh),
                        GetEntityCoords(veh).z) or '', GetEntityHealth(e))
            end
        end
        BOT_LOG[#BOT_LOG + 1] = string.format('%5.0f ', (GetGameTimer() - t0) / 1000) .. table.concat(row, ' | ')
        Wait(2000)
    end
end)
return true
