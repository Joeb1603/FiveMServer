-- What a reported crime does to this player (server/crime.lua): the wanted level, and the police held back.

-- FiveM's Lua only has these two under their hash: SET_LAW_RESPONSE_DELAY_OVERRIDE(seconds) and
-- RESET_LAW_RESPONSE_DELAY_OVERRIDE().
local function setLawDelay(seconds) Citizen.InvokeNative(0xB45EFF719D8427A6, seconds + 0.0) end
local function resetLawDelay() Citizen.InvokeNative(0x0032A6DBA562C518) end

local held = 0      -- which hold is the newest: an older one running out doesn't end it

--- The police have heard of it. `delay`: seconds they are held back before they set off (Rockstar's law
--- response delay, as their hold-up script uses it); 0 when they are on their way already.
RegisterNetEvent('pd_core:client:wanted', function(level, delay)
    local id = PlayerId()
    level = math.min(tonumber(level) or 0, GetMaxWantedLevel())
    delay = tonumber(delay) or 0
    if level <= GetPlayerWantedLevel(id) then return end
    if delay > 0 then setLawDelay(delay) end
    SetPlayerWantedLevel(id, level, delay > 0)
    SetPlayerWantedLevelNow(id, delay > 0)
    if delay > 0 then
        held = held + 1
        local mine = held
        SetTimeout(math.floor((delay + 5) * 1000), function()
            if mine == held then resetLawDelay() end
        end)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and held > 0 then resetLawDelay() end
end)
