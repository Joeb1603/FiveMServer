-- You can get a wanted level and cops will come, but nothing ever tells you:
-- no stars, no cop blips on the radar, no flashing minimap, no wanted music or police scanner.

-- The minimap's red and blue wanted flash, off: SET_BLOCK_WANTED_FLASH (FiveM's Lua has no name for it). Until
-- 2026-12-22 the HUD's red, blue and radar colours were blanked instead, and everything else drawn in them went too
-- (a mission's red text, enemy blips).
local function blockFlash(on) Citizen.InvokeNative(0xD1942374085C8469, on) end

-- Test menu debug switch (this client only, off again after a resource restart or reconnect).
-- showWanted: stars, police radar blips and the minimap flash come back (audio stays off).
PD.debugHud = { showWanted = false }

function PD.setShowWanted(on)
    PD.debugHud.showWanted = on
end

-- The blue floor circles at the shop counters (pd_clothing, pd_guns) are only a visual helper: a
-- per-player switch in the test menu, kept in this client's KVP (on unless switched off). The shops
-- ask the export `shopCircles()`.
local CIRCLES_KVP = 'pd_shop_circles'
function PD.shopCircles() return GetResourceKvpInt(CIRCLES_KVP) ~= 2 end   -- 0 (never set) or 1: on
function PD.setShopCircles(on) SetResourceKvpInt(CIRCLES_KVP, on and 1 or 2) end
exports('shopCircles', function(set)   -- dev: pass true/false to switch them
    if set ~= nil then PD.setShopCircles(set) end
    return PD.shopCircles()
end)

-- Dev hook (devexec): exports.pd_core:debugHud('wanted', true|false)
exports('debugHud', function(kind, on)
    if kind == 'wanted' then PD.setShowWanted(on) end
    return PD.debugHud
end)

CreateThread(function()
    SetAudioFlag('WantedMusicDisabled', true)
    SetAudioFlag('PoliceScannerDisabled', true)
    DisablePoliceReports()

    while true do
        if PD.debugHud.showWanted then
            SetPoliceRadarBlips(true)
            blockFlash(false)
        else
            -- Every frame, wanted or not, so the first frame of a new wanted level can't leak.
            HideHudComponentThisFrame(1) -- WANTED_STARS
            SetPoliceRadarBlips(false)
            blockFlash(true)
        end

        Wait(0)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        blockFlash(false)
    end
end)
