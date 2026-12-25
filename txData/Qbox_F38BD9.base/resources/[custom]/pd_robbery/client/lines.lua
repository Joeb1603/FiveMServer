-- What the staff say, on the player's screen: GTA's own subtitles (Joe, 2026-12-24). This is the only place that knows
-- how a line is shown; what is said is shared/lines.lua's, when is server/robbery.lua's.

local LABEL = 'PD_CLERK_LINE'
local HEAR_RANGE = 15.0         -- from the counter; the shop's whole main room too
local BASE_MS, PER_CHAR_MS = 1800, 55

AddTextEntry(LABEL, '~a~')

local shown         -- { text, post, ped, till } of the line on screen

--- Is it still this line on screen, or has somebody else's text taken its place?
local function onScreen(text)
    BeginTextCommandIsMessageDisplayed(LABEL)
    AddTextComponentSubstringPlayerName(text)
    return EndTextCommandIsMessageDisplayed()
end

--- Can this player hear him? Not on a heist run, in a taxi or in a property: those have texts of their own there.
local function hears(post, ped)
    local state, player = LocalPlayer.state, cache.ped
    if state.pdMission ~= nil or state.pdProperty ~= nil or state.pdTaxiUsing then return false end
    if IsEntityDead(player) or not DoesEntityExist(ped) or IsEntityDead(ped) then return false end
    return #(GetEntityCoords(player) - post.clerk.xyz) <= HEAR_RANGE or Rob.inMainRoom(post, player)
end

local function clear()
    if shown and onScreen(shown.text) then ClearPrints() end
    shown = nil
end

--- Shows a line of his, over any before it. It goes when it has been read, or at once when he or the player dies or
--- the player is out of hearing.
function Rob.subtitle(post, ped, text)
    if not text or not hears(post, ped) then return false end
    local watching = shown ~= nil
    local ms = BASE_MS + #text * PER_CHAR_MS
    shown = { text = text, post = post, ped = ped, till = GetGameTimer() + ms }
    BeginTextCommandPrint(LABEL)
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandPrint(ms, true)
    if watching then return true end
    CreateThread(function()
        while shown and GetGameTimer() < shown.till do
            Wait(100)
            if shown and not hears(shown.post, shown.ped) then clear() end
        end
        shown = nil
    end)
    return true
end

AddEventHandler('pd_core:client:localPlayerDied', clear)     -- the respawn is at once: a dead ped is easily missed
AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then clear() end
end)

local lastOwn = {}      -- moment -> the text this player was last given

--- A line for this player alone (greetings and the like). `silent`: the shop's own script says it out loud.
function Rob.tell(post, ped, moment, silent)
    local level = Rob.state(post).level or 0        -- robbed lately: not much of a welcome
    if moment == 'greet' and level > 0 then moment = level > 1 and 'greet2' or 'greet1' end
    local i = Rob.pickLine(post, moment, lastOwn[moment])
    local text, voice = Rob.line(post, moment, i)
    if not text then return false end
    lastOwn[moment] = i
    if not silent then Rob.say(ped, post, voice) end
    return Rob.subtitle(post, ped, text)
end

--- For a shop whose staff have their own manner (pd_guns, pd_tattoo, pd_barber): the words for a line they say
--- themselves. `ped` is the clerk, as clerkAt gave him.
exports('clerkText', function(ped, moment)
    local post, clerk = Rob.near()
    if not post or clerk ~= ped or Rob.state(post).state ~= 'idle' then return false end
    return Rob.tell(post, ped, moment, true)
end)

--- Dev: the line on screen now, and whether the game still shows it.
exports('devLine', function()
    if not shown then return false end
    return { text = shown.text, post = shown.post.id, on = onScreen(shown.text) and true or false, left = shown.till - GetGameTimer() }
end)
