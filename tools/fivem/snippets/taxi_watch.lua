-- Taxi test log: every 250 ms the phone call, this player's taxi data and cab 1-8's state, until it is run again.
TAXI_WATCH_GEN = (TAXI_WATCH_GEN or 0) + 1
local gen = TAXI_WATCH_GEN
TAXI_LOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    local last = ''
    while TAXI_WATCH_GEN == gen do
        local c = exports.pd_phone:devState().call
        local d = exports.pd_taxi:devState()
        local parts = { c and (c.stage .. '/' .. tostring(c.speaking)) or 'nocall' }
        for i, t in pairs(d.taxis) do
            if t.t then
                local v = NetToVeh(t.t)
                local dist = v ~= 0 and #(GetEntityCoords(v) - GetEntityCoords(PlayerPedId())) or -1
                parts[#parts + 1] = ('%d:%s r=%s c=%s d=%.0f bl=%s'):format(i, t.s, tostring(t.r), tostring(t.c), dist,
                    tostring(v ~= 0 and GetBlipFromEntity(v) ~= 0))
            end
        end
        parts[#parts + 1] = ('called=%s ride=%s cam=%s meter=%s price=%s'):format(tostring(d.L.called), tostring(d.L.ridingIn),
            tostring(d.M.cam), tostring(d.M.meter), tostring(d.M.price))
        local line = table.concat(parts, ' | ')
        if line ~= last then
            TAXI_LOG[#TAXI_LOG + 1] = ('%6.2f %s'):format((GetGameTimer() - t0) / 1000, line)
            last = line
        end
        Wait(250)
    end
end)
return 'watching'
