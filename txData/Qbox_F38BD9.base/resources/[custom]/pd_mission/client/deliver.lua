-- A delivery's vehicle brought to a halt, emptied and held (server/deliver.lua decides; the state's `deliver`). The local
-- player's own car is stopped by client/limits.lua the moment it is in the drop-off, before the server knows: this does
-- the bots' cars, puts people out, and holds what is held.

local held = {}                      -- vehicle -> its handbrake is on because of us

local function putOut(ped, veh)
    if GetVehiclePedIsIn(ped, false) == veh and GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_LEAVE_VEHICLE')) ~= 1 then TaskLeaveVehicle(ped, veh, 0) end
end

--- Is the vehicle the player is in held where it is?
function M.heldStill()
    local s = M.state
    local veh = s and s.deliver and GetVehiclePedIsIn(PlayerPedId(), false) or 0
    if veh == 0 or not NetworkGetEntityIsNetworked(veh) then return false end
    local d = s.deliver[tostring(NetworkGetNetworkIdFromEntity(veh))]
    return d ~= nil and d.phase == 'hold'
end

--- A place where whoever drives in has to get out (ciLoc_BS_PedsLeaveVehInLocation; client/limits.lua has stopped the
--- car): the local player, and the bots this game owns.
local GET_OUT, SLOW = 11, 0.6
local function outAtPlaces(s)
    local function out(ped, team)
        local veh = GetVehiclePedIsIn(ped, false)
        local rule = veh ~= 0 and GetEntitySpeed(veh) < SLOW and s.rules and s.rules[tostring(team)]
        if not rule then return end
        for _, d in ipairs(M.mission.locations or {}) do
            if (d.bits or 0) >> GET_OUT & 1 == 1 and Mission.inShape(d, GetEntityCoords(ped)) then
                for _, pair in ipairs(d.chain[team + 1] or {}) do
                    if pair[1] == rule and pair[2] == Mission.LOGIC.GO_TO then putOut(ped, veh) end
                end
            end
        end
    end
    out(PlayerPedId(), s.team)
    for _, b in pairs(s.bots or {}) do
        local ped = NetworkDoesNetworkIdExist(b.net) and NetworkGetEntityFromNetworkId(b.net) or 0
        if ped ~= 0 and NetworkHasControlOfEntity(ped) then out(ped, b.team) end
    end
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission then outAtPlaces(s) end
        local list = s and s.phase == 'running' and s.deliver or nil
        local keep = {}
        for net, d in pairs(list or {}) do
            local id = tonumber(net)
            local veh = NetworkDoesNetworkIdExist(id) and NetworkGetEntityFromNetworkId(id) or 0
            if veh ~= 0 then
                local me = PlayerPedId()
                if d.phase == 'out' then
                    putOut(me, veh)
                    for _, b in pairs(s.bots or {}) do
                        local ped = NetworkDoesNetworkIdExist(b.net) and NetworkGetEntityFromNetworkId(b.net) or 0
                        if ped ~= 0 and NetworkHasControlOfEntity(ped) then putOut(ped, veh) end
                    end
                end
                if NetworkHasControlOfEntity(veh) then
                    local driver = GetPedInVehicleSeat(veh, -1)
                    if d.phase == 'stop' and driver ~= me and driver ~= 0 then
                        BringVehicleToHalt(veh, (d.dist or 10.5) + 0.0, 1, false)
                    elseif d.phase == 'hold' then
                        SetVehicleHandbrake(veh, true)
                        keep[veh], held[veh] = true, true
                    end
                end
            end
        end
        for veh in pairs(held) do
            if not keep[veh] then
                held[veh] = nil
                if DoesEntityExist(veh) and NetworkHasControlOfEntity(veh) then SetVehicleHandbrake(veh, false) end
            end
        end
        Wait(list and 250 or 500)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for veh in pairs(held) do if DoesEntityExist(veh) then SetVehicleHandbrake(veh, false) end end
end)
