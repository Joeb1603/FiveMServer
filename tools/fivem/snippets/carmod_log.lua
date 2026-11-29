-- Logs, every frame, what an LSC visit changes on the player's car and camera: each change of the bonnet,
-- exhaust and horn mods, paint layers, plate text, the horn sounding, the menu page and row, and the
-- camera's heading (in 5° steps). Run once to start (CMLOG = {} is the log); read with `return CMLOG_READ()`.
-- Times are ms since the start (CMLOG_T0). OFF = true stops it.
if OFF then CMLOG_RUN = false OFF = nil return 'stopped' end
CMLOG, CMLOG_T0, CMLOG_RUN = {}, GetGameTimer(), true
local last = {}
local function note(k, v)
    if last[k] ~= v then
        last[k] = v
        CMLOG[#CMLOG + 1] = ('%d %s=%s'):format(GetGameTimer() - CMLOG_T0, k, tostring(v))
    end
end
CreateThread(function()
    while CMLOG_RUN do
        local veh = GetVehiclePedIsIn(PlayerPedId(), false)
        if veh ~= 0 then
            note('bonnet', GetVehicleMod(veh, 7))
            note('exhaust', GetVehicleMod(veh, 4))
            note('horn', GetVehicleMod(veh, 14))
            local c1, c2 = GetVehicleColours(veh)
            local pearl, wheel = GetVehicleExtraColours(veh)
            note('paint', ('%d/%d pearl %d wheel %d'):format(c1, c2, pearl, wheel))
            note('plate', '"' .. GetVehicleNumberPlateText(veh) .. '"')
            note('hornOn', IsHornActive(veh) and 1 or 0)
        end
        local rot = GetFinalRenderedCamRot(2)
        note('camH', math.floor(rot.z / 5 + 0.5) * 5)
        local ok, s = pcall(function() return json.decode(exports.pd_carmod:csState()) end)
        if ok and s and s.open then note('page', s.title) note('row', s.selection) end
        Wait(0)
    end
end)
CMLOG_READ = function() return table.concat(CMLOG, '\n') end
return 'logging'
