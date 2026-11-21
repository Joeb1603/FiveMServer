-- Client (the getaway driver): the Fleeca finale's getaway driven by the AI with the player at the wheel of the
-- Kuruma (vehicle 0), first to the pick-up point, then under the Cargobob (vehicle 1) wherever it is. Players are
-- kept from dying (proofs) but the car is not. Progress in GETAWAY (read with `return GETAWAY`); OFF=true stops it.
-- Prefix: STYLE=<driving style> SPEED=<m/s>.
if OFF then GETAWAY_STOP, OFF = true, nil return 'stopping' end
GETAWAY_STOP = nil
GETAWAY = { log = {} }
local style, speed = STYLE or 787004, (SPEED or 35) + 0.0
local bobRule = BOB or 12                       -- the driver's team's "Drive under the Cargobob" (team 1: 12, team 0: 10)
STYLE, SPEED, BOB = nil, nil, nil
local PICKUP = vector3(-2702.0, 2343.1, 16.0)
CreateThread(function()
    local ped = PlayerPedId()
    SetEntityProofs(ped, true, true, true, true, true, true, true, true)
    local function veh(i)
        local net = exports.pd_mission:devState().state.net.vehicles[tostring(i)]
        return net and NetworkDoesNetworkIdExist(net) and NetworkGetEntityFromNetworkId(net) or 0
    end
    local car
    local t0 = GetGameTimer()
    local target, phase
    while not GETAWAY_STOP do
        local st = exports.pd_mission:devState().state
        if not st or st.phase ~= 'running' then GETAWAY.done = st and st.phase or 'gone' break end
        car = veh(0)
        if car == 0 or GetVehiclePedIsIn(ped, false) ~= car then GETAWAY.note = 'not in the car' Wait(1000) goto continue end
        if GetPedInVehicleSeat(car, -1) ~= ped then GETAWAY.note = 'not driving' Wait(1000) goto continue end
        do
            local heli = veh(1)
            local want, ph
            if st.rule >= bobRule and heli ~= 0 then
                local h = GetEntityCoords(heli)
                want, ph = vector3(h.x, h.y, h.z), 'cargobob'
            else
                want, ph = PICKUP, 'pickup'
            end
            if ph ~= phase or not target or #(want - target) > 15.0 then
                phase, target = ph, want
                if ph == 'cargobob' and #(GetEntityCoords(car).xy - want.xy) < 60.0 then
                    TaskVehicleDriveToCoord(ped, car, want.x, want.y, want.z, 12.0, 0, GetEntityModel(car), style, 2.0, 0.0)
                else
                    TaskVehicleDriveToCoordLongrange(ped, car, want.x, want.y, want.z, speed, style, 10.0)
                end
            end
            local p = GetEntityCoords(car)
            GETAWAY.log[#GETAWAY.log + 1] = ('%5.0fs rule %d %s car %.0f,%.0f hp %d/%d speed %.0f wanted %d dist %.0f'):format(
                (GetGameTimer() - t0) / 1000, st.rule, ph, p.x, p.y, GetEntityHealth(car), math.floor(GetVehicleEngineHealth(car)),
                GetEntitySpeed(car), GetPlayerWantedLevel(PlayerId()), #(p.xy - want.xy))
            if #GETAWAY.log > 200 then table.remove(GETAWAY.log, 1) end
        end
        Wait(2000)
        ::continue::
    end
    ClearPedTasks(ped)
end)
return 'driving'
