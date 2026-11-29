-- A car whose plate was taken off at LSC (server/main.lua, state pdNoPlate) keeps a blank plate: every client
-- blanks it on the cars it has control of, and keeps doing so, so it stays blank when a garage dresses the car
-- with its saved props or control moves to another player (the CLAUDE.md ownership rule).
local BLANK = '        '

local function keep(veh)
    if not NetworkHasControlOfEntity(veh) then return end
    if GetVehicleNumberPlateText(veh):gsub('%s', '') ~= '' then SetVehicleNumberPlateText(veh, BLANK) end
end

AddStateBagChangeHandler('pdNoPlate', '', function(bagName, _, value)
    if not value then return end
    local veh = GetEntityFromStateBagName(bagName)
    if veh ~= 0 then keep(veh) end
end)

CreateThread(function()
    while true do
        for _, veh in ipairs(GetGamePool('CVehicle')) do
            if NetworkGetEntityIsNetworked(veh) and Entity(veh).state.pdNoPlate then keep(veh) end
        end
        Wait(500)
    end
end)
