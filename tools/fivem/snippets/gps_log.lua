-- Logs the GPS rule frame by frame: the phone's state and app, gpsOpen, the radar hidden, the big map, the
-- waypoint, in a vehicle. Read with: return GPSLOG.  (OFF=true stops it.)
if OFF then GPSLOG_ON = false return 'off' end
GPSLOG = { t0 = GetGameTimer(), events = {} }
GPSLOG_ON = true
local log = GPSLOG
CreateThread(function()
    local last = ''
    while GPSLOG_ON do
        local st = exports.pd_phone:devState()
        local s = ('phone=%s app=%s gps=%s radarHidden=%s bigmap=%s wp=%s veh=%s'):format(st.state, tostring(st.app),
            tostring(exports.pd_phone:gpsOpen()), tostring(IsRadarHidden()), tostring(exports.pd_core:devMoney().bigmap),
            tostring(IsWaypointActive()), tostring(IsPedInAnyVehicle(PlayerPedId(), false)))
        if s ~= last then
            log.events[#log.events + 1] = ('%6d f%d %s'):format(GetGameTimer() - log.t0, GetFrameCount(), s)
            last = s
        end
        Wait(0)
    end
end)
return 'logging'
