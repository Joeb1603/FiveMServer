-- The minimap on foot (ours; Joe, 2026-11-28: "minimap only shows up on foot if that app is currently open. have
-- a toggle in f6 menu"): on foot the minimap shows only while the phone's GPS app is open (pd_phone's `gpsOpen`);
-- in a vehicle it shows as the game does. On unless switched off in the test menu (per player, KVP).
-- It hides the radar every frame it should be hidden (DISPLAY_RADAR(FALSE)), so a shop, the browser, the drive-in
-- or the respawn turning the radar back on as they finish can't bring it back on foot; and it turns the radar back
-- on only when it was the one hiding it (getting into a vehicle, the app opening, the switch going off).
-- The Z key's big minimap goes with it (money.lua: on foot with the map hidden, Z shows cash and bank only; Joe,
-- 2026-12-09).

local KVP = 'pd_gps_minimap'
function PD.gpsMinimapRule() return GetResourceKvpInt(KVP) ~= 2 end   -- 0 (never set) or 1: on
function PD.setGpsMinimapRule(on) SetResourceKvpInt(KVP, on and 1 or 2) end
exports('gpsMinimap', function(set)    -- dev: pass true/false to switch it
    if set ~= nil then PD.setGpsMinimapRule(set) end
    return PD.gpsMinimapRule()
end)

local function gpsOpen()
    if GetResourceState('pd_phone') ~= 'started' then return false end
    local ok, open = pcall(function() return exports.pd_phone:gpsOpen() end)
    return ok and open == true
end

--- Is the rule hiding the minimap this frame?
local hiding = false
function PD.minimapHidden() return hiding end
exports('minimapHidden', function() return hiding end)

CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local hide = PD.gpsMinimapRule() and LocalPlayer.state.isLoggedIn == true
            and not IsPedInAnyVehicle(ped, false) and not gpsOpen()
        if hide then
            DisplayRadar(false)
            hiding = true
        elseif hiding then
            DisplayRadar(true)
            hiding = false
        end
        Wait(0)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and hiding then DisplayRadar(true) end
end)
