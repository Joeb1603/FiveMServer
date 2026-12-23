-- Blowing a door open (their PROCESS_BLOW_OPEN_DOOR; the container's lock is client/container.lua): with a thermal charge
-- (PROCESS_BLOW_OPEN_DOOR_WITH_THERMAL_CHARGE, the Pacific Standard's gates) or, where the data asks for none, with any
-- explosion at it (the Humane Labs shutter).
-- The charge: the player walks up, takes it out of the bag and sets it (their synchronised scene), then it burns for 12 s
-- while they shield their eyes, near it and facing it; half way the gate turns to its molten self, and at the end it swings
-- free (client/doors.lua). Once it burns the server sees it through, whatever becomes of the player.

local Thermite = {}
M.games = M.games or {}
M.games.BLOW_DOOR = Thermite

local DICT, HEELS_DICT, CLIP = 'anim@heists@ornate_bank@thermal_charge', 'anim@heists@ornate_bank@thermal_charge_heels', 'thermal_charge'
local BAG_CLIP = 'bag_thermal_charge_no_armour'
local PTFX_BURN, PTFX_DRIP = 'pat_heist', 'scr_ornate_heist'
local MODEL = { bag = joaat('hei_p_m_bag_var22_arm_s'), charge = joaat('hei_prop_heist_thermite'), flash = joaat('hei_prop_heist_thermite_flash') }
local NODE = vec3(-0.02, -0.05, -0.08)                     -- the scene, from the mission's object
local NODE_HEIGHT = 1.08                                   -- and above the floor the player stands on
local BURN_MS, SWAP_MS, DIE_MS, DRIP_MS = 12000, 6000, 2000, 4000
local BONE_R_HAND = 28422
local SCENE_FLAGS = 4 | 1024 | 1 | 8 | 256 | 2048          -- don't interrupt, hide weapon, physics, abort stops, capsule, abort on death
local INPUT_CONTEXT = 51
local LOOP, HOLD, UPPER, SECONDARY = 1, 2, 16, 32
local UNARMED = joaat('WEAPON_UNARMED')
local PERFORMING = 1
local BLAST = vec3(5.0, 5.0, 5.0)

local T                                                    -- the charge this player is setting or shielding from
local asked
local last = {}

local function help(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local HEELS = { [0] = true, [6] = true, [7] = true, [8] = true, [12] = true, [14] = true }     -- the woman's shoes with a heel
function M.heels(ped)                                        -- (their IS_PED_WEARING_HIGH_HEELS)
    if GetEntityModel(ped) ~= joaat('mp_f_freemode_01') then return false end
    local shoes, colour = GetPedDrawableVariation(ped, 6), GetPedTextureVariation(ped, 6)
    if HEELS[shoes] then return true end
    local item = GetHashNameForComponent(ped, 6, shoes, colour)
    return item ~= 0 and DoesShopPedApparelHaveRestrictionTag(item, joaat('HIGH_HEELS'), 0) and true or false
end

-- ---- props and assets ------------------------------------------------------------------------------------------

local function loadAssets(dict)
    local deadline = GetGameTimer() + 8000
    RequestAnimDict(DICT)
    RequestAnimDict(dict)
    RequestNamedPtfxAsset(PTFX_BURN)
    RequestNamedPtfxAsset(PTFX_DRIP)
    for _, m in pairs(MODEL) do RequestModel(m) end
    while GetGameTimer() < deadline do
        local ready = HasAnimDictLoaded(DICT) and HasAnimDictLoaded(dict) and HasNamedPtfxAssetLoaded(PTFX_BURN) and HasNamedPtfxAssetLoaded(PTFX_DRIP)
        for _, m in pairs(MODEL) do ready = ready and HasModelLoaded(m) end
        if ready then return true end
        Wait(0)
    end
    return false
end

local function freeAssets(dict)
    RemoveAnimDict(DICT)
    RemoveAnimDict(dict)
    RemoveNamedPtfxAsset(PTFX_BURN)
    RemoveNamedPtfxAsset(PTFX_DRIP)
    for _, m in pairs(MODEL) do SetModelAsNoLongerNeeded(m) end
end

local function prop(model, at, ped)
    local o = CreateObject(model, at.x, at.y, at.z, true, true, false)
    SetEntityCollision(o, false, false)
    SetEntityInvincible(o, true)
    SetEntityVisible(o, false, false)
    local interior, room = GetInteriorFromEntity(ped), GetRoomKeyFromEntity(ped)
    if interior ~= 0 and room ~= 0 then ForceRoomForEntity(o, interior, room) end
    return o
end

local function delete(d, name)
    local o = d[name]
    if o and DoesEntityExist(o) then
        if IsEntityAttached(o) then DetachEntity(o, false, false) end
        DeleteEntity(o)
    end
    d[name] = nil
end

local function scenePhase(d)
    local id = d.scene and NetworkGetLocalSceneFromNetworkId(d.scene) or -1
    if id == -1 or not IsSynchronizedSceneRunning(id) then return nil end
    return GetSynchronizedScenePhase(id)
end

-- ---- where ------------------------------------------------------------------------------------------------------

--- Their box in front of the door: 2.8 m deep, 3 wide.
local function inFront(ped, obj)
    local a = GetEntityCoords(obj) + vec3(0.0, 0.0, 2.0)
    local b = GetOffsetFromEntityInWorldCoords(obj, 0.0, -2.8, 0.0) - vec3(0.0, 0.0, 1.5)
    return IsEntityInAngledArea(ped, a.x, a.y, a.z, b.x, b.y, b.z, 3.0, false, true, 0)
end

--- Is somebody of the crew between the player and the door (their IS_ANOTHER_PLAYER_BLOCKING_THERMITE_LOCATION)?
local function blocked(ped, obj)
    local at = GetEntityCoords(obj)
    local mine = #(GetEntityCoords(ped) - at)
    local a = GetOffsetFromEntityInWorldCoords(obj, -0.3, 0.0, 0.0) + vec3(0.0, 0.0, 2.0)
    local b = GetOffsetFromEntityInWorldCoords(obj, -0.3, -1.25, 0.0) - vec3(0.0, 0.0, 1.5)
    for _, player in ipairs(GetActivePlayers()) do
        local other = GetPlayerPed(player)
        if other ~= ped and not IsEntityDead(other) then
            local dist = #(GetEntityCoords(other) - at)
            if dist < 1.25 and dist < mine and IsEntityInAngledArea(other, a.x, a.y, a.z, b.x, b.y, b.z, 0.75, false, true, 0) then return true end
        end
    end
    return false
end

local function safeToStart(ped)
    return not IsPedPerformingMeleeAction(ped) and not IsPedRagdoll(ped) and not IsPedClimbing(ped) and not IsPedFalling(ped)
        and not IsEntityInAir(ped) and not IsPedInAnyVehicle(ped, true)
end

local function apart(a, b)
    local d = math.abs(a - b) % 360.0
    return d > 180.0 and 360.0 - d or d
end

--- Near enough to where the scene starts to go straight into it.
local function atStart(ped, d)
    local here, from = GetEntityCoords(ped), d.goTo + vec3(0.0, 0.0, 1.0)
    local toStart, toNode = #(here - from), #(here - d.node)
    return (toStart < 0.3 or toNode < #(d.node - from) and toStart < 0.7) and apart(GetEntityHeading(ped), d.startRot) < 120.0
end

-- ---- the eyes ---------------------------------------------------------------------------------------------------

local function cover(ped, clip, flags)
    TaskPlayAnim(ped, DICT, clip, 8.0, -8.0, -1, UPPER | SECONDARY | flags, 0.0, false, false, false)
end

--- Their SHOULD_PLAYER_BREAK_OUT_OF_SECONDARY_ANIM.
local function breakOut(ped, d)
    local hp = GetEntityHealth(ped) + GetPedArmour(ped)
    if (d.hp or hp) > hp then return true end
    return IsPedRunning(ped) or IsPedSprinting(ped) or IsPedJumping(ped) or IsPedVaulting(ped) or IsPedClimbing(ped)
        or IsControlPressed(0, 37) or GetPedStealthMovement(ped) or IsPedSwimming(ped) or IsPedInMeleeCombat(ped)
        or IsPedPerformingMeleeAction(ped) or IsPedGoingIntoCover(ped) or IsPedInCover(ped, false) or IsPedInAnyVehicle(ped, true) or IsEntityOnFire(ped)
end

local HOLSTERED = { 25, 24, 257, 142, 45 }                 -- aim, attack, attack 2, the alternate melee, reload

local function giveWeapon(ped, d)
    if d.weapon and d.weapon ~= UNARMED and HasPedGotWeapon(ped, d.weapon, false) and GetSelectedPedWeapon(ped) == UNARMED then
        SetCurrentPedWeapon(ped, d.weapon, false)
    end
    d.weapon = UNARMED
end

local function shield(ped, d)
    local now = GetGameTimer()
    local here, at = GetEntityCoords(ped), GetEntityCoords(d.object)
    local dist = #(here - at)
    local off = apart(GetHeadingFromVector_2d(at.x - here.x, at.y - here.y), GetEntityHeading(ped))
    local over = now - d.burnAt >= BURN_MS - 500
    if d.covering then
        for _, c in ipairs(HOLSTERED) do DisableControlAction(0, c, true) end
        if dist > 2.5 or off > 135.0 and dist > 0.8 or off > 165.0 and dist > 0.4 or over or IsCutscenePlaying() or breakOut(ped, d) then
            cover(ped, 'cover_eyes_exit', 0)
            d.covering, d.intro, d.stopped = nil, nil, now
        elseif d.intro and (not IsEntityPlayingAnim(ped, DICT, 'cover_eyes_intro', 3) or GetEntityAnimCurrentTime(ped, DICT, 'cover_eyes_intro') > 0.98) and now - d.intro > 100 then
            cover(ped, 'cover_eyes_loop', LOOP)
            d.intro = nil
        end
    elseif d.stopped then
        for _, c in ipairs(HOLSTERED) do DisableControlAction(0, c, true) end
        if now - d.stopped >= 700 then
            giveWeapon(ped, d)
            d.stopped, d.armedAt = nil, now
        end
    elseif not over and now - (d.armedAt or 0) > 800 and dist <= 2.0 and off < 90.0 and not IsCutscenePlaying() and not breakOut(ped, d)
       and not IsPlayerFreeAiming(PlayerId()) and not IsPedReloading(ped) then
        cover(ped, 'cover_eyes_intro', HOLD)
        d.covering, d.intro = true, now
    end
    d.hp = GetEntityHealth(ped) + GetPedArmour(ped)
end

-- ---- the burn ---------------------------------------------------------------------------------------------------

local function burn(d)
    if d.spark then return end
    local obj, at = d.object, d.placed or d.node
    local rot = d.placedRot or GetEntityRotation(obj, 2)
    if IsEntityAttached(d.charge) then DetachEntity(d.charge, false, false) end
    FreezeEntityPosition(d.charge, true)
    SetEntityCoordsNoOffset(d.charge, at.x, at.y, at.z, false, false, false)
    SetEntityRotation(d.charge, rot.x, rot.y, rot.z, 2, true)
    SetEntityVisible(d.charge, false, false)
    SetEntityVisible(d.flash, false, false)
    local o = GetEntityCoords(obj)
    ClearAreaOfProjectiles(o.x, o.y, o.z, 1.5, 1)
    local up = at.z - o.z
    UseParticleFxAsset(PTFX_DRIP)
    d.drip = StartNetworkedParticleFxLoopedOnEntity('scr_heist_ornate_metal_drip', obj, NODE.x, NODE.y, up, 0.0, 0.0, 0.0, 1.0, false, false, false)
    UseParticleFxAsset(PTFX_BURN)
    d.spark = StartNetworkedParticleFxLoopedOnEntity('scr_heist_ornate_thermal_burn_patch', obj, NODE.x, NODE.y + 1.0, up, 0.0, 0.0, 0.0, 1.0, false, false, false)
end

local function stopFx(d, name)
    if d[name] and DoesParticleFxLoopedExist(d[name]) then StopParticleFxLooped(d[name], false) end
    d[name] = nil
end

--- The metal still drips for a while after the burn, unless the gate is pushed open.
local function dripOut(d)
    CreateThread(function()
        local t0 = GetGameTimer()
        while d.drip and DoesParticleFxLoopedExist(d.drip) do
            local part = (GetGameTimer() - t0) / DRIP_MS
            local moved = M.linkedRatio and math.abs(M.linkedRatio(GetEntityCoords(d.object))) > 0.02
            if part >= 1.0 or moved or not DoesEntityExist(d.object) then break end
            M.evolve(d.drip, 'DIE_OFF', part)
            Wait(0)
        end
        stopFx(d, 'drip')
        RemoveNamedPtfxAsset(PTFX_DRIP)
    end)
end

-- ---- the end, and the sequence ----------------------------------------------------------------------------------

local function release(ped)
    SetEntityProofs(ped, false, false, false, false, false, false, false, false)
    LocalPlayer.state:set('invBusy', false, true)
end

local function cleanup(d, done)
    local ped = PlayerPedId()
    if scenePhase(d) then NetworkStopSynchronisedScene(d.scene) end
    d.scene = nil
    stopFx(d, 'spark')
    if done then dripOut(d) else stopFx(d, 'drip') end
    for _, name in ipairs({ 'bag', 'charge', 'flash' }) do delete(d, name) end
    freeAssets(d.dict)
    release(ped)
    if not IsEntityDead(ped) then
        if d.bagOff then M.bag.on(ped) end
        SetPedCurrentWeaponVisible(ped, true, false, false, false)
        giveWeapon(ped, d)
    end
    last = { i = d.i, object = d.object, done = done == true, stage = d.stage, ms = GetGameTimer() - d.began, burnt = d.burnAt ~= nil }
    if T == d then T = nil end
end

local function running(d)
    local s = M.state
    return s and s.phase == 'running' and s.attempt == d.attempt and DoesEntityExist(d.object)
end

--- One frame with the player's hands full: only the camera is theirs.
local function frame(d)
    Wait(0)
    if not running(d) or IsEntityDead(PlayerPedId()) then return false end
    DisableAllControlActions(0)
    for _, c in ipairs({ 0, 1, 2, 245, 249 }) do EnableControlAction(0, c, true) end      -- the camera, the chat, the voice
    DisablePlayerFiring(PlayerId(), true)
    if GetResourceState('pd_phone') == 'started' then exports.pd_phone:disableThisFrame() end
    return true
end

local function run(d)
    local ped = PlayerPedId()
    d.began, d.attempt, d.stage = GetGameTimer(), M.state.attempt, 'assets'
    d.dict = M.heels(ped) and HEELS_DICT or DICT
    d.weapon = GetSelectedPedWeapon(ped)
    LocalPlayer.state:set('invBusy', true, true)
    if not loadAssets(d.dict) or not running(d) or IsEntityDead(ped) then return cleanup(d) end
    ClearPedTasks(ped)
    SetCurrentPedWeapon(ped, UNARMED, true)
    local rot = GetEntityHeading(d.object)
    d.node = GetOffsetFromEntityInWorldCoords(d.object, NODE.x, NODE.y, NODE.z)
    d.goTo = GetAnimInitialOffsetPosition(d.dict, CLIP, d.node.x, d.node.y, d.node.z, 0.0, 0.0, rot, 0.0, 2)
    d.startRot = GetAnimInitialOffsetRotation(d.dict, CLIP, d.node.x, d.node.y, d.node.z, 0.0, 0.0, rot, 0.0, 2).z
    local found, floor = GetGroundZFor_3dCoord(d.goTo.x, d.goTo.y, d.goTo.z + 0.5, false)
    if not found then floor = GetEntityCoords(ped).z - 1.0 end
    d.goTo = vec3(d.goTo.x, d.goTo.y, floor)
    d.node = vec3(d.node.x, d.node.y, floor + NODE_HEIGHT)

    d.stage = 'walk'
    if not atStart(ped, d) then
        TaskFollowNavMeshToCoord(ped, d.goTo.x, d.goTo.y, d.goTo.z + 0.1, 1.0, 20000, 0.2, 512 | 4, d.startRot)
        local t0 = GetGameTimer()
        while not atStart(ped, d) and GetGameTimer() - t0 < 6000 do
            if not frame(d) then return cleanup(d) end
            if GetGameTimer() - t0 > 500 and GetScriptTaskStatus(ped, 0x15D3A79D) ~= PERFORMING then break end
        end
    end
    if blocked(ped, d.object) then return cleanup(d) end

    -- Their scene: the player and the bag; the charge is in the hand, all three unseen until their moments.
    d.stage = 'scene'
    d.bag = prop(MODEL.bag, d.node - vec3(0.0, 0.0, 5.0), ped)
    d.charge = prop(MODEL.charge, GetEntityCoords(ped), ped)
    d.flash = prop(MODEL.flash, GetEntityCoords(ped) - vec3(0.0, 0.0, 5.0), ped)
    d.scene = NetworkCreateSynchronisedScene(d.node.x, d.node.y, d.node.z, 0.0, 0.0, rot, 2, true, false, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, d.scene, d.dict, CLIP, 1.25, -1.5, SCENE_FLAGS, 16, 1.25, 0)
    NetworkAddEntityToSynchronisedScene(d.bag, d.scene, d.dict, BAG_CLIP, 1000.0, -1000.0, 0)
    AttachEntityToEntity(d.charge, ped, GetPedBoneIndex(ped, BONE_R_HAND), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
    NetworkStartSynchronisedScene(d.scene)
    ForceEntityAiAndAnimationUpdate(d.bag)
    SetEntityProofs(ped, false, true, true, false, true, false, false, true)
    local t0, bagBack = GetGameTimer(), nil
    while true do
        if not frame(d) then return cleanup(d) end
        local phase, since = scenePhase(d), GetGameTimer() - t0
        if not d.bagOff and (phase and phase >= 0.05 or not phase and since > 500) then
            M.bag.off(ped)
            d.bagOff = true
        elseif d.bagOff == true and HaveAllStreamingRequestsCompleted(ped) then
            SetEntityVisible(d.bag, true, false)
            d.bagOff = 'seen'
        end
        if phase then
            if not d.shown and phase > 0.24 then
                d.shown = true
                SetEntityVisible(d.charge, true, false)
            end
            if not d.placed and phase >= 0.45 then d.placed, d.placedRot = GetEntityCoords(d.charge), GetEntityRotation(d.charge, 2) end
            if not d.armed and (phase > 0.54 or HasAnimEventFired(ped, joaat('armed'))) then
                d.armed = true
                local p, r = GetEntityCoords(d.charge), GetEntityRotation(d.charge, 2)
                SetEntityCoordsNoOffset(d.flash, p.x, p.y, p.z, false, false, false)
                SetEntityRotation(d.flash, r.x, r.y, r.z, 2, true)
                FreezeEntityPosition(d.flash, true)
                SetEntityVisible(d.flash, true, false)
                SetEntityVisible(d.charge, false, false)
            end
            if phase >= 0.71 and not bagBack then
                M.bag.on(ped)
                bagBack = GetGameTimer()
            end
            if phase >= 0.833 and d.armed then burn(d) end
        end
        if bagBack then
            local part = math.min(1.0, (GetGameTimer() - bagBack) / 350.0)
            SetEntityAlpha(d.bag, math.floor(255 * (1.0 - part)), false)
            if part >= 1.0 then SetEntityVisible(d.bag, false, false) end
        end
        if phase and phase >= 0.9 or not phase and since > 1000 then break end
    end
    -- (cut short before the charge was on the door: nothing burns, it is to be done again)
    if not d.placed then return cleanup(d) end
    if not bagBack then M.bag.on(ped) end
    if scenePhase(d) then NetworkStopSynchronisedScene(d.scene) end
    d.scene = nil

    d.stage, d.burnAt = 'burn', GetGameTimer()
    burn(d)
    TriggerServerEvent('pd_mission:server:work', d.i, 'burn', 'objects')
    if not IsCutscenePlaying() then
        cover(ped, 'cover_eyes_loop', LOOP)
        d.covering = true
    end
    SetEntityProofs(ped, false, false, false, false, false, false, false, false)
    local freed, broke = false, false
    while running(d) do
        local since = GetGameTimer() - d.burnAt
        if since > BURN_MS + 500 or since > BURN_MS and not d.covering and not d.stopped then break end
        ped = PlayerPedId()
        if since <= 500 and not freed then
            if not frame(d) and not running(d) then break end
        else
            if not freed then
                freed = true
                LocalPlayer.state:set('invBusy', false, true)
            end
            Wait(0)
            if since < SWAP_MS and GetResourceState('pd_phone') == 'started' then exports.pd_phone:disableThisFrame() end
        end
        if not IsEntityDead(ped) then shield(ped, d) else d.covering, d.stopped = nil, nil end
        if since > BURN_MS - DIE_MS then
            if d.spark then M.evolve(d.spark, 'DieOff', math.min(1.0, (since - BURN_MS + DIE_MS) / DIE_MS)) end
            if not broke then
                broke = true
                local at = GetEntityCoords(d.object)
                PlaySoundFromCoord(-1, 'Gate_Lock_Break', at.x, at.y, at.z, 'DLC_HEISTS_ORNATE_BANK_FINALE_SOUNDS', true, 30, false)
            end
        end
        if since > BURN_MS then stopFx(d, 'spark') end
    end
    d.bagOff = nil
    cleanup(d, true)
end

-- ---- the offer --------------------------------------------------------------------------------------------------

local blownAt = 0

--- No charge asked for: an explosion within 5 m of it does it, whoever's (their check runs on every game; one told is enough).
local function blast(ob, obj)
    if GetGameTimer() - blownAt < 1000 then return end
    local at = GetEntityCoords(obj)
    local a, b = at - BLAST, at + BLAST
    if IsExplosionInArea(-1, a.x, a.y, a.z, b.x, b.y, b.z) then
        blownAt = GetGameTimer()
        TriggerServerEvent('pd_mission:server:work', ob.i, 'blown', 'objects')
    end
end

--- Called every frame by client/tasks.lua while this team's rule has a door to blow.
function Thermite.tick(ped, ob, obj)
    local data = M.mission.objects[ob.i + 1]
    if not data.thermal then return blast(ob, obj) end
    if T then return end
    if asked then
        if GetGameTimer() - asked.at > 3000 then asked = nil end
        return
    end
    if last.burnt and last.object == obj then return end   -- (burnt already: the server is about to say so)
    local busy = M.state.working and M.state.working['objects' .. ob.i]
    if busy and busy ~= M.serverId() then return end
    if #(GetEntityCoords(ped) - GetEntityCoords(obj)) >= 6.0 or IsPedInAnyVehicle(ped, false) or IsEntityDead(ped) then return end
    if not inFront(ped, obj) or IsCutscenePlaying() or not IsScreenFadedIn() or not IsPlayerControlOn(PlayerId()) or LocalPlayer.state.invBusy then return end
    if GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen() then return end
    if blocked(ped, obj) then return help('MC_THERBLCK') end
    if IsControlJustPressed(0, INPUT_CONTEXT) and safeToStart(ped) then
        asked = { i = ob.i, at = GetGameTimer() }
        TriggerServerEvent('pd_mission:server:work', ob.i, 'start', 'objects')
    else
        help('MC_THERCH_1')
    end
end

RegisterNetEvent('pd_mission:client:work', function(kind, i, ok)
    if kind ~= 'objects' or not asked or asked.i ~= i then return end
    asked = nil
    local obj = M.entity('objects', i)
    if not ok then return end
    if T or not obj then return TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
    local d = { i = i, object = obj, stage = 'start', began = GetGameTimer() }
    T = d
    CreateThread(function()
        run(d)
        if not d.burnAt then TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
    end)
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and T then
        stopFx(T, 'drip')
        cleanup(T)
    end
end)

exports('devThermite', function()
    return { on = T ~= nil, stage = T and T.stage, covering = T and T.covering == true, last = last,
             phase = T and scenePhase(T) or nil, burning = T and T.burnAt and GetGameTimer() - T.burnAt or nil }
end)
