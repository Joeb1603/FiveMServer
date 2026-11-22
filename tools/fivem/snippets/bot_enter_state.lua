-- Client: every heist bot this game sees, with its intent and, for a vehicle in its intent, where that vehicle is,
-- whether it is locked, who sits at the wheel and beside it, and the bot's enter-vehicle task status. For bots that
-- won't get in (tools/heist/drive.py botrun).
local out = {}
for _, ped in ipairs(GetGamePool('CPed')) do
    local b = Entity(ped).state.pdBot
    if b then
        local it = Entity(ped).state.pdBotIntent or {}
        local tv = it.veh and NetworkDoesNetworkIdExist(it.veh) and NetworkGetEntityFromNetworkId(it.veh) or 0
        local p = GetEntityCoords(ped)
        out[#out + 1] = {
            id = b.id, act = it.act, driver = it.driver, pos = ('%.1f,%.1f,%.1f'):format(p.x, p.y, p.z),
            inVeh = GetVehiclePedIsIn(ped, false), target = tv,
            targetPos = tv ~= 0 and tostring(GetEntityCoords(tv)) or nil,
            locked = tv ~= 0 and GetVehicleDoorLockStatus(tv) or nil,
            atWheel = tv ~= 0 and GetPedInVehicleSeat(tv, -1) or nil, beside = tv ~= 0 and GetPedInVehicleSeat(tv, 0) or nil,
            enterTask = GetScriptTaskStatus(ped, 0x950B6492), owned = NetworkHasControlOfEntity(ped),
        }
    end
end
return { bots = out, enter = exports.pd_mission:devBots().enter }
