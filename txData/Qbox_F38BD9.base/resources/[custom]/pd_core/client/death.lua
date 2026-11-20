-- Dying sends you straight back to the PD. No ragdoll on the floor, no last stand, no hospital,
-- no bill, nothing lost. Wanted level is cleared.
-- The death is noticed here (the game's damage event for the local player's ped, and a fallback that
-- looks for a dead ped) and announced as pd_core:client:localPlayerDied, which the shops, the phone and
-- the properties listen to so they end what the player was doing.

local respawning = false
local announced = false    -- pd_core:client:localPlayerDied already fired for this death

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

        ClearPedTasksImmediately(ped)
        PD.teleport(c)
        ClearPlayerWantedLevel(PlayerId())
        SetEntityInvincible(ped, false)
        SetEntityHealth(ped, GetEntityMaxHealth(ped))
        ClearPedBloodDamage(ped)
        ResetPedMovementClipset(ped, 0.0)
        SetPlayerSprint(PlayerId(), true)
        LocalPlayer.state:set('invBusy', false, true)   -- replicated, as the shops set it

        Wait(250)
        PD.fadeIn(500)
        respawning, announced = false, false
        -- Back on their feet: other resources put back what a death takes (pd_guns: the gun that was dropped).
        TriggerEvent('pd_core:client:respawned')
    end)
end

--- Tells everyone the local player died (once per death); the handler below respawns them.
local function died(attacker, weapon)
    if announced or respawning then return end
    announced = true
    TriggerEvent('pd_core:client:localPlayerDied', attacker, weapon)
end

-- Another resource of ours can take the respawn over (pd_mission: a death on a run respawns the player near where
-- they fell, or fails the run). While it is held, a death is still announced but nobody is sent to the PD: the
-- holder puts the player back on their feet and calls respawnDone. When it lets go (or stops) with the player
-- still dead, the PD respawn runs after all.
local heldBy

exports('takeRespawn', function()
    heldBy = GetInvokingResource()
    return true
end)

local function letGo()
    heldBy = nil
    if announced and not respawning and IsEntityDead(PlayerPedId()) then respawnAtPd() end
end

exports('releaseRespawn', function()
    if heldBy ~= GetInvokingResource() then return false end
    letGo()
    return true
end)

exports('respawnDone', function()
    if heldBy ~= GetInvokingResource() then return false end
    respawning, announced = false, false
    LocalPlayer.state:set('invBusy', false, true)
    TriggerEvent('pd_core:client:respawned')
    return true
end)

AddEventHandler('onClientResourceStop', function(res)
    if res == heldBy then letGo() end
end)

AddEventHandler('pd_core:client:localPlayerDied', function()
    if not heldBy then respawnAtPd() end
end)

-- The game's own report: a ped was damaged, and whether that killed it. On build 3889 the fields are
-- victim, attacker, damage (float bits), -, -, fatal (1), weapon hash, ... (measured: an explosion gave
-- [ped, -1, 1128792064, 0, 0, 1, 539292904, ...]); qbx_medical read the fatal flag from the 4th, which is 0.
AddEventHandler('gameEventTriggered', function(event, data)
    if event ~= 'CEventNetworkEntityDamage' then return end
    if PD.inCreator or not LocalPlayer.state.isLoggedIn then return end
    local victim, attacker, fatal, weapon = data[1], data[2], data[6], data[7]
    if victim ~= PlayerPedId() or fatal ~= 1 and fatal ~= true then return end
    if not IsEntityDead(victim) then return end
    died(attacker, weapon)
end)

-- Fallback for a death the event didn't report (killed by a native, the resource restarted mid-death).
CreateThread(function()
    while true do
        Wait(250)
        if not respawning and not PD.inCreator and LocalPlayer.state.isLoggedIn and IsEntityDead(PlayerPedId()) then
            Wait(750)
            if IsEntityDead(PlayerPedId()) then died() end
        end
    end
end)
