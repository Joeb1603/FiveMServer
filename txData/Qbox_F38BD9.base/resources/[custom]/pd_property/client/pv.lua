-- Your personal vehicle's blip (net_ambience.sch MAINTAIN_MP_SAVED_VEHICLE): on the car that carries your
-- citizenid in its pdPV state bag, their sprite for a car (RADAR_TRACE_GANG_VEHICLE), named "Personal
-- Vehicle" (PVEHICLE), high priority; gone while you are in it.

local RADAR_TRACE_GANG_VEHICLE = 225
local BLIPPRIORITY_HIGH = 12
local blip, blipVeh = nil, nil

local function myCitizenid()
    local data = QBX and QBX.PlayerData or (exports.qbx_core.GetPlayerData and exports.qbx_core:GetPlayerData())
    return data and data.citizenid
end

local function removeBlip()
    if blip and DoesBlipExist(blip) then RemoveBlip(blip) end
    blip, blipVeh = nil, nil
end

local function dress(b)
    SetBlipSprite(b, RADAR_TRACE_GANG_VEHICLE)
    SetBlipPriority(b, BLIPPRIORITY_HIGH)
    SetBlipAsShortRange(b, false)
    BeginTextCommandSetBlipName('PVEHICLE')
    EndTextCommandSetBlipName(b)
end

local lastAsk = 0

CreateThread(function()
    while true do
        local cid = myCitizenid()
        local pv
        if cid then
            for _, veh in ipairs(GetGamePool('CVehicle')) do
                if Entity(veh).state.pdPV == cid then pv = veh break end
            end
        end
        local ped = PlayerPedId()
        if LocalPlayer.state.pdProperty or (pv and IsPedInVehicle(ped, pv, false)) then
            removeBlip()
        elseif pv then
            if blipVeh ~= pv then
                removeBlip()
                blip = AddBlipForEntity(pv)
                dress(blip)
                blipVeh = pv
            end
        elseif not LocalPlayer.state.pdPVOut then
            removeBlip()    -- none out (the server's pdPVOut): nothing to ask about
        elseif cid and GetGameTimer() - lastAsk > 2000 then
            -- Not streamed to us (far away, e.g. just claimed at the Mors Mutual lot): a blip where the server
            -- says it is, moved every 2 s, until the car itself streams in.
            lastAsk = GetGameTimer()
            local at = lib.callback.await('pd_property:pvWhere', false)
            if at then
                if blipVeh ~= 'far' then
                    removeBlip()
                    blip = AddBlipForCoord(at.x, at.y, at.z)
                    dress(blip)
                    blipVeh = 'far'
                else
                    SetBlipCoords(blip, at.x, at.y, at.z)
                end
            elseif blipVeh == 'far' then
                removeBlip()
            end
        elseif blipVeh ~= 'far' then
            removeBlip()
        end
        Wait(500)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then removeBlip() end
end)
