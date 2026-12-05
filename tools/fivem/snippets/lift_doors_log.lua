-- The garage lift's doors, frame by frame (pd_property): every lift-door object near the lift, where it stands,
-- whether it is visible and frozen, and the player's distance. Logs SECONDS (default 14) into LIFTLOG, only
-- frames where something moved. Read with a second call: `return LIFTLOG`.
LIFTLOG = { rows = {}, done = false }
local seconds = SECONDS or 14
local LIFT = vector3(239.09, -1004.8, -99.0)
local MODELS = { GetHashKey('v_ilev_garageliftdoor') }
CreateThread(function()
    local t0 = GetGameTimer()
    local last
    while GetGameTimer() - t0 < seconds * 1000 do
        local doors = {}
        for _, obj in ipairs(GetGamePool('CObject')) do
            local m = GetEntityModel(obj)
            for _, want in ipairs(MODELS) do
                if m == want and #(GetEntityCoords(obj) - LIFT) < 4.0 then
                    local c = GetEntityCoords(obj)
                    doors[#doors + 1] = string.format('%.2f,%.2f,%.2f%s%s', c.x, c.y, c.z,
                        IsEntityVisible(obj) and '' or ' hidden', IsEntityPositionFrozen(obj) and ' frozen' or '')
                end
            end
        end
        table.sort(doors)
        local key = table.concat(doors, ' | ')
        if key ~= last then
            LIFTLOG.rows[#LIFTLOG.rows + 1] = { t = GetGameTimer() - t0, doors = key,
                dist = math.floor(#(GetEntityCoords(PlayerPedId()) - LIFT) * 100) / 100 }
            last = key
        end
        Wait(0)
    end
    LIFTLOG.done = true
end)
return 'logging'
