-- Rockstar's MP cutscene state (NETWORK_SET_IN_MP_CUTSCENE) made safe in FiveM (2026-12-08).
--
-- In a cutscene the game hides and fixes the local player's ped from the network every frame (CNetObjPhysical::
-- HideForCutscene: FBN_HIDDEN_FOR_CUTSCENE, the IS_FIXED_BY_NETWORK flag). Leaving it should unfix them
-- (NetworkInterface::SetInMPCutscene(false) -> CNetworkObjectMgr::ExposeAllObjectsAfterCutscene ->
-- CNetObjPlayer::ExposeAfterCutscene), but in this game that never reached the local player on one game copy:
-- the ped stayed fixed for good (no walking, no entering a car, CAN_PED_RAGDOLL false, through death; only a new
-- ped mended it). The expose walks the object lists of the physical players, which OneSync's local player
-- (index 128) seems not to be in. Found on pd_property's drive-in and pd_mission's mocap, which both left the
-- native out until this.
--
-- The mend is the other way the game unfixes a local player: concealing and unconcealing them in the same tick
-- (CNetObjPhysical::ConcealEntity runs ProcessFixedByNetwork(true) both ways, and with nothing hiding the ped any
-- more the second one unfixes it). Same tick, so no other player ever sees them concealed. Seated in a car it does
-- nothing else (HIDE_UNDER_MAP skips an attached entity). On foot the conceal parks the ped 180 m under the map
-- for two frames before the unconceal puts it back; tried attached to a hidden prop instead, it kept the ped's
-- collision off afterwards (the conceal caches it) and the player fell through the map. So:
--   - every time the player leaves an MP cutscene (watched here, whoever ended it), the mend runs at once;
--   - if they are dead then, it runs once pd_core has respawned them (not before: a teleport during the two frames
--     under the map would be undone).
-- exports.pd_core:unfixPlayer() runs it on demand (returns false if the player is concealed by someone else).

local pendingRespawn = false
local dev = { enabled = true, mends = 0, last = nil }

--- A visible, living player on foot gets their collision back once the overrides have lapsed (a frame or two). Both
--- the cutscene (HideForCutscene) and the conceal cache the ped's collision when they start overriding it and put
--- that back when they stop: cached while the player sat in a car (a seated ped's is off), it came back on a player
--- respawned on foot, who fell through the map (2026-12-08: the driver killed mid drive-in). Our own features that
--- turn the player's collision off on purpose also hide them, so an invisible player is left alone.
local function restoreCollision()
    CreateThread(function()
        for _ = 1, 30 do
            Wait(0)
            local ped = PlayerPedId()
            if IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) or IsEntityAttached(ped) or not IsEntityVisible(ped) then
                return
            end
            if GetEntityCollisionDisabled(ped) then
                SetEntityCollision(ped, true, true)
                dev.collision = (dev.collision or 0) + 1
            end
        end
    end)
end

local function unfixPlayer()
    local pid = PlayerId()
    if NetworkIsPlayerConcealed(pid) then return false end
    NetworkConcealPlayer(pid, true, false)
    NetworkConcealPlayer(pid, false, false)
    dev.mends = dev.mends + 1
    restoreCollision()
    return true
end
exports('unfixPlayer', unfixPlayer)

local function afterCutscene()
    if not dev.enabled then return end
    local ped = PlayerPedId()
    if IsEntityDead(ped) or IsPlayerDead(PlayerId()) then
        pendingRespawn = true
        dev.last = 'after respawn'
        return
    end
    dev.last = IsPedInAnyVehicle(ped, false) and 'seated' or 'on foot'
    unfixPlayer()
end

--- Dev: the mend's count and how the last one ran; `set` false turns the watcher off (to see the freeze), true on.
exports('devMpCutscene', function(set)
    if set ~= nil then dev.enabled = set and true or false end
    return { enabled = dev.enabled, mends = dev.mends, last = dev.last, pending = pendingRespawn, collision = dev.collision }
end)

AddEventHandler('pd_core:client:respawned', function()
    if not pendingRespawn then return end
    pendingRespawn = false
    unfixPlayer()
end)

CreateThread(function()
    local was = NetworkIsInMpCutscene()
    while true do
        local now = NetworkIsInMpCutscene()
        if was and not now then afterCutscene() end
        was = now
        Wait(0)
    end
end)
