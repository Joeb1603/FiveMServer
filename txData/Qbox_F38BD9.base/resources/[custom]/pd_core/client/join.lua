-- Replaces Qbox's multicharacter screen (qbx_core useExternalCharacters = true).
-- One character per player: load it and spawn at the PD, or send a new player
-- into the police-station character creator.

--- Nothing more can be done from here: the server drops the player with a message (server/join.lua), so they try again
--- instead of standing in the world with no character.
local function giveUp(what)
    print(('^1[pd_core] joining: %s^7'):format(what))
    TriggerServerEvent('pd_core:server:joinFailed')
end

--- This player's characters, or nil when the server can't tell (its database is still starting, or an error): an
--- empty answer means a new player, so the two must not be mixed up.
local function getCharacters()
    for _ = 1, 10 do
        local ok, characters = pcall(lib.callback.await, 'qbx_core:server:getCharacters', false)
        if ok and type(characters) == 'table' then return characters end
        Wait(3000)
    end
    return nil
end

--- Logs a character in. qbx_core's callback answers nothing either way: ours tells whether they are.
function PD.login(citizenid)
    pcall(lib.callback.await, 'qbx_core:server:loadCharacter', false, citizenid)
    local ok, loaded = pcall(lib.callback.await, 'pd_core:loaded', false)
    return ok and loaded == citizenid
end

--- Has the character (nil: the one logged in) a saved look? nil when the server can't tell.
function PD.hasLook(citizenid)
    local ok, has = pcall(lib.callback.await, 'pd_core:hasLook', false, citizenid)
    if ok and type(has) == 'boolean' then return has end
    return nil
end

--- PD.hasLook, asked again while the server can't tell (found 2026-12-23: with the looks' table gone the character came in
--- without one, as Michael, and a shop would have saved that over the look they have).
local function waitForLook(citizenid)
    for _ = 1, 10 do
        local has = PD.hasLook(citizenid)
        if has ~= nil then return has end
        Wait(3000)
    end
    return nil
end

local function startJoinFlow()
    PD.fadeOut(0)
    -- The game's own loading screen (the GTA V artwork) goes now, under ours (pd_loadscreen, closed at the spawn):
    -- closed together with ours at the spawn, it showed for a second before the PD (2026-11-30).
    ShutdownLoadingScreen()
    pcall(function() exports.spawnmanager:setAutoSpawn(false) end)

    local characters = getCharacters()
    if not characters then return giveUp('no answer about the characters') end
    local character = characters[1]
    PD.lookFor = nil

    -- A character saved without a look (the game crashed right after it was made) gets the creator again, for the
    -- look alone: client/creator_bridge.lua.
    local look
    if character then
        look = waitForLook(character.citizenid)
        if look == nil then return giveUp('no answer about the look') end
    end
    if look then
        if not PD.login(character.citizenid) then return giveUp('the character did not load') end
        PD.spawnAtPd()
        return
    end
    if character then PD.lookFor = character.citizenid end

    -- New player: go to the mugshot room and open the custom creator.
    -- The creator takes over fades/cameras and fires CharacterCreator:finished.
    PD.inCreator = true
    TriggerServerEvent('pd_core:server:creator', true)
    PD.teleport(PD.config.creatorRoom)
    PD.shutdownLoadingScreen()
    TriggerEvent('OpenCharacterCreator')
    -- Only the look is missing: their name is filled in (it asks for one before it can be saved) and stays as it is.
    local info = character and character.charinfo
    if info and info.firstname then
        SetTimeout(2000, function() TriggerEvent('CharacterCreator:setName', info.firstname, info.lastname) end)
    end
end

CreateThread(function()
    while not NetworkIsSessionStarted() do
        Wait(0)
    end
    pcall(function() exports.spawnmanager:setAutoSpawn(false) end)
    Wait(250)
    -- pd_core restarted while the character is already loaded: logging in again makes qbx_core kick the
    -- player ("Dropped for attempting to login twice" -> "Kicked For Exploitation"). Leave them be.
    if LocalPlayer.state.isLoggedIn then return end
    startJoinFlow()
end)

-- /logout (or an admin sending the player back to "selection"): just run the flow again.
RegisterNetEvent('qbx_core:client:playerLoggedOut', function()
    if GetInvokingResource() then return end
    startJoinFlow()
end)

-- Keep the player safe while they're in the creator (Qbox did the same during char select).
CreateThread(function()
    while true do
        if PD.inCreator then
            SetEntityInvincible(PlayerPedId(), true)
            Wait(250)
        else
            Wait(1000)
        end
    end
end)
