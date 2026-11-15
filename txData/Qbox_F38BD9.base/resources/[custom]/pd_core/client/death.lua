-- Dying sends you straight back to the PD. No ragdoll on the floor, no last stand, no hospital,
-- no bill, nothing lost. Wanted level is cleared.
-- qbx_medical/client/dead.lua is patched to hand deaths to us (pd_core:client:localPlayerDied)
-- instead of starting its last-stand/downed state.

local respawning = false

local function respawnAtPd()
    if respawning then return end
    respawning = true

    -- Cut to black on the same frame as the death so the fall/ragdoll is never seen.
    DoScreenFadeOut(0)

    CreateThread(function()
        if PD.config.respawnDelay > 0 then Wait(PD.config.respawnDelay) end

        local c = PD.config.pdSpawn
        NetworkResurrectLocalPlayer(c.x, c.y, c.z, c.w, true, false)
        local ped = PlayerPedId()

        -- If qbx_medical got a death state in first (e.g. an admin kill export), clear it properly.
        local medicalDown = false
        pcall(function()
            medicalDown = exports.qbx_medical:IsDead() or exports.qbx_medical:IsLaststand()
        end)
        if medicalDown then
            TriggerEvent('qbx_medical:client:playerRevived')
            Wait(0)
            ped = PlayerPedId()
        end

        ClearPedTasksImmediately(ped)
        PD.teleport(c)
        ClearPlayerWantedLevel(PlayerId())
        SetEntityInvincible(ped, false)
        SetEntityHealth(ped, GetEntityMaxHealth(ped))
        ClearPedBloodDamage(ped)
        ResetPedMovementClipset(ped, 0.0)
        SetPlayerSprint(PlayerId(), true)
        LocalPlayer.state.invBusy = false

        Wait(250)
        PD.fadeIn(500)
        respawning = false
        -- Back on their feet: other resources put back what a death takes (pd_guns: the gun that was dropped).
        TriggerEvent('pd_core:client:respawned')
    end)
end

-- Normal deaths (from the patched qbx_medical handler).
AddEventHandler('pd_core:client:localPlayerDied', respawnAtPd)

-- Deaths that still go through qbx_medical (e.g. exports.qbx_medical:KillPlayer from admin tools).
AddEventHandler('qbx_medical:client:onPlayerLaststand', respawnAtPd)
AddEventHandler('qbx_medical:client:onPlayerDied', respawnAtPd)

-- Fallback in case a death is missed (e.g. qbx_medical restarted mid-session).
CreateThread(function()
    while true do
        Wait(250)
        if not respawning and not PD.inCreator and LocalPlayer.state.isLoggedIn and IsEntityDead(PlayerPedId()) then
            Wait(750)
            if IsEntityDead(PlayerPedId()) then
                respawnAtPd()
            end
        end
    end
end)
