-- Getting off the prison bus in The Prison Break (their PROCESS_PLAYER_SECONDARY_ANIMS, iSecondaryAnim 2): whoever drove it
-- in steps down as a guard with a carbine, whoever sat beside them as his prisoner in handcuffs, filmed by the scene's own
-- camera. Then both walk, the guard as guards do, until one of them does anything a guard and a prisoner wouldn't: runs,
-- changes weapon, jumps, takes cover, is hurt. Not with stars: then they just get out.
-- Ours on top: with a bot at the wheel nobody plays it (it gets out by itself); beside a player a bot is taken along.

local DICT, WALK = 'anim@heists@prison_heistig_2_p1_exit_bus', 'MOVE_M@PRISON_GAURD'       -- (their spelling)
local BUS, CARBINE, CUFFS = joaat('pbus'), joaat('WEAPON_SPECIALCARBINE'), joaat('WEAPON_HANDCUFFS')
local ALLOW_REMOTE = 0x144DA052257AE7D8         -- NETWORK_ALLOW_REMOTE_SYNCED_SCENE_LOCAL_PLAYER_REQUESTS
local SHOP_COMPONENT = 0x74C0E2A57EC66760       -- GET_SHOP_PED_COMPONENT
local CHAIN = { [joaat('mp_m_freemode_01')] = -1423343854, [joaat('mp_f_freemode_01')] = 595481782 }    -- DLC_MP_HEIST_M_TEETH_5_0, F_6_0
local FLAGS = 4 | 65536                         -- don't interrupt, out of the vehicle at the start
local INSTANT, REALLY_SLOW, NORMAL = 1000.0, -2.0, -8.0
local LOAD_MS, FOLLOW_MS = 8000, 4000

M.offBus = {}                                   -- a bot's ped -> it is in the scene: not told what to do
local last = { state = 'none' }
local broke                                     -- the rule on which this player gave up the act

local function hold(ped, weapon, ammo)
    if not HasPedGotWeapon(ped, weapon, false) then GiveWeaponToPed(ped, weapon, ammo, false, true) end
    if GetSelectedPedWeapon(ped) ~= weapon then SetCurrentPedWeapon(ped, weapon, true) end
end

--- The prisoner's chain (worn as teeth). True when it has just been put on.
local function chain(ped)
    local item = CHAIN[GetEntityModel(ped)]
    if not item then return false end
    local out = string.blob(200)                            -- luacheck: ignore
    Citizen.InvokeNative(SHOP_COMPONENT, item, out)
    local drawable, texture = string.unpack('<i4', out, 25), string.unpack('<i4', out, 33)
    if GetPedDrawableVariation(ped, 7) == drawable then return false end
    SetPedComponentVariation(ped, 7, drawable, texture, 0)
    return true
end

local function busy()
    DisableAllControlActions(0)
    EnableControlAction(0, 1, true)
    EnableControlAction(0, 2, true)
    EnableControlAction(0, 199, true)
    EnableControlAction(0, 200, true)
    if GetResourceState('pd_phone') == 'started' then exports.pd_phone:disableThisFrame() end
end

--- SHOULD_PLAYER_BREAK_OUT_OF_SECONDARY_ANIM.
local function breaksOut(ped, hp)
    return IsPedRunning(ped) or IsPedSprinting(ped) or IsPedJumping(ped) or IsPedVaulting(ped) or IsPedClimbing(ped)
        or GetEntityHealth(ped) + GetPedArmour(ped) < hp or IsControlPressed(0, 38) and not IsPauseMenuActive() and not IsPedRagdoll(ped)
        or GetPedStealthMovement(ped) or IsPedSwimming(ped) or IsPedInMeleeCombat(ped) or IsPedPerformingMeleeAction(ped)
        or IsPedGoingIntoCover(ped) or IsPedInCover(ped, false) or IsPedInAnyVehicle(ped, true) or IsEntityOnFire(ped)
end

--- Is the rule one the two get off the bus on? A key for it (once a rule), or nil.
local function ruleKey()
    local s = M.state
    local tm = s and s.phase == 'running' and not s.watch and M.mission and M.mission.teams[s.team + 1]
    local on = tm and s.rule and s.rule >= 0 and s.rule < tm.rules and tm.busExit[s.rule + 1]
    return on and ('%s:%s'):format(M.runKey(s), s.rule) or nil
end

local function control(e)
    local t = GetGameTimer()
    while not NetworkHasControlOfEntity(e) and GetGameTimer() - t < 1000 do
        NetworkRequestControlOfEntity(e)
        Wait(0)
    end
    return NetworkHasControlOfEntity(e)
end

--- The driver: the bus halted, then the scene made for both.
local function start(ped, bus, key)
    local t = GetGameTimer()
    while not IsVehicleStopped(bus) do
        if ruleKey() ~= key or GetPedInVehicleSeat(bus, -1) ~= ped or GetGameTimer() - t > LOAD_MS then return nil end
        busy()
        BringVehicleToHalt(bus, 0.5, 6, false)
        Wait(0)
    end
    local mate = GetPedInVehicleSeat(bus, 0)
    local bot = mate ~= 0 and not IsPedAPlayer(mate)
    if bot then
        M.offBus[mate] = true
        if not control(mate) then M.offBus[mate], bot, mate = nil, false, 0 end
    end
    ClearPedTasks(ped)
    if bot then ClearPedTasks(mate) end
    local at, rot = GetEntityCoords(bus), GetEntityRotation(bus, 2)
    local scene = NetworkCreateSynchronisedScene(at.x, at.y, at.z, rot.x, rot.y, rot.z, 2, false, false, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, scene, DICT, 'exit_bus_player_guard', INSTANT, REALLY_SLOW, FLAGS, 0, INSTANT, 0)
    if mate ~= 0 then
        NetworkAddPedToSynchronisedScene(mate, scene, DICT, 'exit_bus_player_prisoner', INSTANT, REALLY_SLOW, FLAGS, 0, INSTANT, 0)
    end
    NetworkAddEntityToSynchronisedScene(bus, scene, DICT, 'exit_bus_bus', INSTANT, NORMAL, 4)
    NetworkAddSynchronisedSceneCamera(scene, DICT, 'exit_bus_cam')
    NetworkForceLocalUseOfSyncedSceneCamera(scene)
    NetworkStartSynchronisedScene(scene)
    ForcePedAiAndAnimationUpdate(ped, false, false)
    return scene, bot and mate or nil
end

local function exit(key)
    local ped = PlayerPedId()
    local bus = GetVehiclePedIsIn(ped, false)
    if bus == 0 or GetEntityModel(bus) ~= BUS or GetPlayerWantedLevel(PlayerId()) > 0 then return end
    local seat = GetPedInVehicleSeat(bus, -1) == ped and -1 or GetPedInVehicleSeat(bus, 0) == ped and 0 or nil
    if not seat then return end
    if seat == 0 and not IsPedAPlayer(GetPedInVehicleSeat(bus, -1)) then return end
    last = { state = 'loading', seat = seat }
    RequestAnimDict(DICT)
    RequestClipSet(WALK)
    local t = GetGameTimer()
    while not (HasAnimDictLoaded(DICT) and HasClipSetLoaded(WALK)) do
        if ruleKey() ~= key or GetGameTimer() - t > LOAD_MS then return end
        busy()
        Wait(0)
    end
    local hp = GetEntityHealth(ped) + GetPedArmour(ped)
    local clip = seat == -1 and 'exit_bus_player_guard' or 'exit_bus_player_prisoner'
    local scene, bot
    if seat == -1 then
        scene, bot = start(ped, bus, key)
        if not scene then return end
        SetPedMovementClipset(ped, WALK, 0.25)
        SetPedWeaponMovementClipset(ped, WALK)
    end
    t = GetGameTimer()
    while not IsEntityPlayingAnim(ped, DICT, clip, 3) do           -- (the prisoner's comes from the driver's game)
        if ruleKey() ~= key or IsEntityDead(ped) or GetGameTimer() - t > (seat == -1 and FOLLOW_MS or LOAD_MS + FOLLOW_MS) then
            last.state = 'never began'
            if bot then M.offBus[bot] = nil end
            ResetPedMovementClipset(ped, 0.25)
            ResetPedWeaponMovementClipset(ped)
            return
        end
        busy()
        Wait(0)
    end
    last.state = 'playing'
    LocalPlayer.state:set('invBusy', true, true)
    DisplayRadar(false)
    M.hideBars = true
    local cam, finalize = CreateCam('DEFAULT_SCRIPTED_CAMERA', false), false
    while IsEntityPlayingAnim(ped, DICT, clip, 3) and not IsEntityDead(ped) and M.state do
        busy()
        if seat == -1 then hold(ped, CARBINE, 25)
        else
            hold(ped, CUFFS, 0)
            finalize = chain(ped) or finalize
        end
        if bot and DoesEntityExist(bot) and NetworkHasControlOfEntity(bot) then hold(bot, CUFFS, 0) end
        local phase = GetEntityAnimCurrentTime(ped, DICT, clip)
        last.phase = phase
        -- its last pictures are handed on to a camera of ours, which the game's catches up with
        local at, rot = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
        SetCamParams(cam, at.x, at.y, at.z, rot.x, rot.y, rot.z, GetFinalRenderedCamFov(), 0, 1, 1, 2)
        if phase >= 0.9 and not IsCamActive(cam) then
            SetCamActive(cam, true)
            RenderScriptCams(true, false, 0, true, false)
        end
        Wait(0)
    end
    DisplayRadar(true)
    M.hideBars = nil
    if GetFollowPedCamViewMode() == 4 then
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
    end
    if IsCamActive(cam) then StopRenderingScriptCamsUsingCatchUp(true, 0.0, 0) end
    DestroyCam(cam, false)
    LocalPlayer.state:set('invBusy', false, true)
    if bot then
        if DoesEntityExist(bot) then RemoveWeaponFromPed(bot, CUFFS) end
        M.offBus[bot] = nil
    end
    last.state = 'walking'
    while ruleKey() == key and not IsEntityDead(ped) and not breaksOut(ped, hp) do
        if finalize and HaveAllStreamingRequestsCompleted(ped) and HasPedHeadBlendFinished(ped) then
            FinalizeHeadBlend(ped)
            finalize = false
        end
        if not IsControlPressed(0, 21) then SetPedMaxMoveBlendRatio(ped, 1.0) end
        DisableControlAction(0, 29, true)
        Wait(0)
    end
    if ruleKey() == key and not IsEntityDead(ped) then broke = key end
    last.state = 'done'
    ResetPedWeaponMovementClipset(ped)
    ResetPedMovementClipset(ped, 0.25)
    RemoveWeaponFromPed(ped, CUFFS)
    RemoveClipSet(WALK)
    RemoveAnimDict(DICT)
end

--- Has this player given up the act on this rule (guards who see them know: client/spook.lua)?
function M.brokeOut() return broke ~= nil and broke == ruleKey() end

CreateThread(function()
    local doneKey, allowed
    while true do
        local key = ruleKey()
        if (key ~= nil) ~= (allowed == true) then
            allowed = key ~= nil
            Citizen.InvokeNative(ALLOW_REMOTE, allowed)
        end
        if key and key ~= doneKey then
            doneKey = key
            exit(key)
        end
        Wait(key and 0 or 250)
    end
end)

exports('devBusExit', function() return last end)
