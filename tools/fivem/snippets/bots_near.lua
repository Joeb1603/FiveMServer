-- Client: every 5 s for SECONDS (default 180), each bot of the run: its team, intent, whether in a vehicle (and
-- which: P = the watched one, V = another), and its distance to mission vehicle VEH (default 0). Kept in NEAR_LOG;
-- read with: return NEAR_LOG
NEAR_LOG = {}
NEAR_GEN = (NEAR_GEN or 0) + 1
local gen, vi = NEAR_GEN, VEH or 0
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < (SECONDS or 180) * 1000 and gen == NEAR_GEN do
        local s = exports.pd_mission:devState().state
        local vnet = s and s.net.vehicles[tostring(vi)]
        local v = vnet and NetworkDoesNetworkIdExist(vnet) and NetToEnt(vnet) or 0
        local vp = v ~= 0 and GetEntityCoords(v)
        local row = {}
        for id, info in pairs(s and s.bots or {}) do
            local ped = info.net and NetworkDoesNetworkIdExist(info.net) and NetToEnt(info.net) or 0
            if ped ~= 0 then
                local bv = GetVehiclePedIsIn(ped, false)
                local it = Entity(ped).state.pdBotIntent
                -- the vehicle the intent names: how far, sunk (given up on), engine; and the bot's own vehicle's
                local iv = it and it.veh and NetworkDoesNetworkIdExist(it.veh) and NetToEnt(it.veh) or 0
                local ivs = iv ~= 0 and string.format(' [%s %.0fm%s e%.0f]', iv == v and 'P' or ('%d'):format(GetEntityModel(iv) % 1000),
                    #(GetEntityCoords(iv) - GetEntityCoords(ped)), Entity(iv).state.pdSunk and ' sunk' or '', GetVehicleEngineHealth(iv)) or ''
                local bvs = bv ~= 0 and bv ~= v and string.format(' own%s e%.0f', Entity(bv).state.pdSunk and ' sunk' or '', GetVehicleEngineHealth(bv)) or ''
                row[#row + 1] = string.format('%s t%d %s %s %s%s%s%s', id, info.team or -1, it and it.act or '-',
                    bv == 0 and '-' or (bv == v and 'P' or 'V'), vp and ('%.0f'):format(#(GetEntityCoords(ped) - vp)) or '?',
                    ivs, bvs, IsEntityPositionFrozen(ped) and ' held' or '')
            end
        end
        table.sort(row)
        NEAR_LOG[#NEAR_LOG + 1] = string.format('%4.0f r%s vspd %.0f | %s', (GetGameTimer() - t0) / 1000,
            tostring(s and s.rule), v ~= 0 and GetEntitySpeed(v) or -1, table.concat(row, ' | '))
        Wait(5000)
    end
end)
return true
