-- Server: every 3 s for SECONDS (default 900), the bots (place, intent, health + armour, in a car) and every
-- living mission ped of the run (index, place, v = in a vehicle, health), kept in FIGHT_LOG.
-- Read it back with: return FIGHT_LOG     (WAIT_FRESH: the clock begins once a run's bots are there)
FIGHT_LOG = {}
FIGHT_LOG_GEN = (FIGHT_LOG_GEN or 0) + 1
local gen = FIGHT_LOG_GEN
local secs = SECONDS or 900
local function anyBot()
    for _, e in ipairs(GetAllPeds()) do
        if Entity(e).state.pdBotIntent then return true end
    end
end
CreateThread(function()
    while WAIT_FRESH and not anyBot() and gen == FIGHT_LOG_GEN do Wait(500) end
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < secs * 1000 and gen == FIGHT_LOG_GEN do
        local bots, peds = {}, {}
        for _, e in ipairs(GetAllPeds()) do
            local st = Entity(e).state
            local it, m = st.pdBotIntent, st.pdMission
            local c = GetEntityCoords(e)
            local v = GetVehiclePedIsIn(e, false)
            local veh = v ~= 0 and 'v' or ''
            if it then
                -- (a bot's vehicle: its engine health and which player owns it, 0 the server; and the bot's owner)
                if v ~= 0 then veh = string.format('v(%.0f o%d)', GetVehicleEngineHealth(v), NetworkGetEntityOwner(v)) end
                veh = veh .. ' o' .. NetworkGetEntityOwner(e)
                -- (where it is going, and the radius it counts as there)
                if it.to then
                    veh = veh .. string.format(' >%.0f,%.0f r%s', it.to.x or it.to[1], it.to.y or it.to[2],
                        tostring(it.radius or '-'))
                end
                bots[#bots + 1] = string.format('%s %.0f,%.0f %s%s %d+%d%s', st.pdBot and st.pdBot.name or e, c.x, c.y,
                    it.act, it.standOff and '(so)' or '', GetEntityHealth(e), GetPedArmour(e), veh)
            elseif m and m.kind == 'peds' and GetEntityHealth(e) > 0 then
                peds[#peds + 1] = string.format('%d@%.0f,%.0f%s%d', m.i, c.x, c.y, veh, GetEntityHealth(e))
            end
        end
        FIGHT_LOG[#FIGHT_LOG + 1] = string.format('%4.0f ', (GetGameTimer() - t0) / 1000) .. table.concat(bots, ' | ')
            .. ' || ' .. table.concat(peds, ' ')
        Wait(3000)
    end
end)
return true
