-- You can get a wanted level and cops will come, but nothing ever tells you:
-- no stars, no cop blips on the radar, no flashing minimap, no wanted music or police scanner.

-- HUD colours the wanted flash uses (from the old basic-gamemode script).
-- 6 = RED, 9 = BLUE, 25/26 = radar flash colours.
local FLASH_COLOURS = { 6, 9, 25, 26 }
local originals = {}

for _, idx in ipairs(FLASH_COLOURS) do
    local r, g, b, a = GetHudColour(idx)
    originals[idx] = { r, g, b, a }
end

local hidden = false

local function hideFlash()
    if hidden then return end
    hidden = true
    ReplaceHudColourWithRgba(6, 140, 140, 140, 0)
    ReplaceHudColourWithRgba(9, 140, 140, 140, 0)
    -- Make both flash colours the normal minimap border colour so nothing visibly flashes.
    local o = originals[26]
    ReplaceHudColourWithRgba(25, o[1], o[2], o[3], o[4])
    ReplaceHudColourWithRgba(26, o[1], o[2], o[3], o[4])
end

local function restoreColours()
    if not hidden then return end
    hidden = false
    for idx, c in pairs(originals) do
        ReplaceHudColourWithRgba(idx, c[1], c[2], c[3], c[4])
    end
end

-- Test menu debug switches (this client only, off again after a resource restart or reconnect).
-- showWanted: stars, police radar blips and the minimap flash come back (audio stays off).
-- showMinimap: the minimap stays up on foot too (qbx_hud only shows it in vehicles).
PD.debugHud = { showWanted = false, showMinimap = false }

function PD.setShowWanted(on)
    PD.debugHud.showWanted = on
    if on then
        -- qbx_hudcomponents shrinks component 1 to nothing once at start.
        ResetHudComponentValues(1)
    else
        SetHudComponentSize(1, 0.0, 0.0)
    end
end

function PD.setShowMinimap(on)
    PD.debugHud.showMinimap = on
end

-- Dev hook (devexec): exports.pd_core:debugHud('wanted'|'minimap', true|false)
exports('debugHud', function(kind, on)
    if kind == 'wanted' then PD.setShowWanted(on) elseif kind == 'minimap' then PD.setShowMinimap(on) end
    return PD.debugHud
end)

CreateThread(function()
    SetAudioFlag('WantedMusicDisabled', true)
    SetAudioFlag('PoliceScannerDisabled', true)
    DisablePoliceReports()

    while true do
        if PD.debugHud.showWanted then
            SetPoliceRadarBlips(true)
            restoreColours()
        else
            -- Every frame, wanted or not, so the first frame of a new wanted level can't leak.
            HideHudComponentThisFrame(1) -- WANTED_STARS
            SetPoliceRadarBlips(false)

            if GetPlayerWantedLevel(PlayerId()) > 0 then
                hideFlash()
            else
                restoreColours()
            end
        end

        -- qbx_hud turns the radar off on foot every 50 ms; it ticks before us in the frame.
        if PD.debugHud.showMinimap and IsRadarHidden() then
            DisplayRadar(true)
        end

        Wait(0)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        restoreColours()
        if PD.debugHud.showWanted then SetHudComponentSize(1, 0.0, 0.0) end
    end
end)
