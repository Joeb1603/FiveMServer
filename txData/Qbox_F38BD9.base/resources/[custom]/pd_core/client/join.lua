-- Replaces Qbox's multicharacter screen (qbx_core useExternalCharacters = true).
-- One character per player: load it and spawn at the PD, or send a new player
-- into the police-station character creator.

local function startJoinFlow()
    PD.fadeOut(0)
    -- The game's own loading screen (the GTA V artwork) goes now, under ours (pd_loadscreen, closed at the spawn):
    -- closed together with ours at the spawn, it showed for a second before the PD (2026-11-30).
    ShutdownLoadingScreen()
    pcall(function() exports.spawnmanager:setAutoSpawn(false) end)

    local characters = lib.callback.await('qbx_core:server:getCharacters', false) or {}
    local character = characters[1]

    if character then
        lib.callback.await('qbx_core:server:loadCharacter', false, character.citizenid)
        PD.spawnAtPd()
        return
    end

    -- New player: go to the mugshot room and open the custom creator.
    -- The creator takes over fades/cameras and fires CharacterCreator:finished.
    PD.inCreator = true
    PD.teleport(PD.config.creatorRoom)
    PD.shutdownLoadingScreen()
    TriggerEvent('OpenCharacterCreator')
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
