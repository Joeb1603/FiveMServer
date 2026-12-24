-- How a mission's ped is made to fight and what it notices: Rockstar's SET_UP_FMMC_PED_RC, APPLY_PED_COMBAT_STYLE and
-- SET_UP_FMMC_PED_DEFENSIVE_AREA (`setup` in the mission files, tools/heist/build.py ped_setup), and what their
-- TASK_PED_GENERAL_COMBAT sets as a fight begins. Run by the game that owns the ped, once per owner (client/peds.lua).
-- The numbers are their COMBAT_ATTRIBUTE (CA_), FLEE_ATTRIBUTE (FA_) and PED_CONFIG_FLAGS (PCF_).

local DEFENSIVE, BERSERK = 1, 2
local UNARMED, MINIGUN, RPG, STUNGUN = joaat('WEAPON_UNARMED'), joaat('WEAPON_MINIGUN'), joaat('WEAPON_RPG'), joaat('WEAPON_STUNGUN')
local FULL_AUTO, BURST_HELI = -957453492, -1857128337
-- An aircraft's homing rockets turn less and lose their target sooner than GTA's own (their MP tunables' defaults:
-- CCF_HOMING_ROCKET_BREAK_LOCK_ANGLE, _ANGLE_CLOSE, _CLOSE_DISTANCE and _TURN_RATE_MODIFIER).
local HOMING = { [23] = 0.25, [24] = 0.75, [25] = 50.0, [26] = 0.7 }
local SPACE_ROCKET, PLAYER_BUZZARD, PLAYER_SAVAGE = -123497569, 1186503822, 1638077257      -- (vehicle weapons)
local SAVAGE = joaat('savage')
local FAR = 2                       -- CR_FAR
local AMMO = 25000
local MAX_RULES = Mission.MAX_RULES

--- Their IS_COMBAT_VEHICLE.
M.combatVehicles = {}
for _, name in ipairs({ 'RHINO', 'LAZER', 'BUZZARD', 'ANNIHILATOR', 'SAVAGE', 'TAMPA3', 'HUNTER', 'VALKYRIE', 'THRUSTER' }) do
    M.combatVehicles[joaat(name)] = true
end

local function attr(ped, n, on) SetPedCombatAttributes(ped, n, on) end
local function flag(ped, n, on) SetPedConfigFlag(ped, n, on) end

--- Their APPLY_PED_COMBAT_STYLE.
local function combatStyle(ped, style, weapon)
    if style == DEFENSIVE then
        local armed = weapon ~= UNARMED
        SetPedCombatMovement(ped, 1)                    -- CM_DEFENSIVE
        attr(ped, 17, not armed)                        -- CA_ALWAYS_FLEE
        attr(ped, 5, armed)                             -- CA_ALWAYS_FIGHT
        attr(ped, 46, armed)                            -- CA_CAN_FIGHT_ARMED_PEDS_WHEN_NOT_ARMED
        return
    end
    attr(ped, 5, true)
    attr(ped, 46, true)
    SetPedCombatMovement(ped, 2)                        -- CM_WILLADVANCE
    attr(ped, 28, true)                                 -- CA_CAN_USE_FRUSTRATED_ADVANCE
    attr(ped, 50, true)                                 -- CA_CAN_CHARGE
    if style == BERSERK then attr(ped, 71, true) end    -- CA_PERMIT_CHARGE_BEYOND_DEFENSIVE_AREA
end

--- The gun goes with it: in its hands, or put away until it is needed.
local function arm(ped, weapon, holstered, vehicleGun)
    if weapon == 0 then return end
    if weapon == MINIGUN then SetPedFiringPattern(ped, FULL_AUTO) end
    if weapon == RPG and not vehicleGun then
        GiveDelayedWeaponToPed(ped, joaat('WEAPON_PISTOL'), AMMO, false)
        attr(ped, 72, true)                             -- CA_USE_ROCKETS_AGAINST_VEHICLES_ONLY
    end
    if weapon == STUNGUN then SetPedDropsWeaponsWhenDead(ped, false) end
    GiveDelayedWeaponToPed(ped, weapon, AMMO, not holstered)
    SetCurrentPedWeapon(ped, holstered and UNARMED or weapon, true)
end

local TORCHES = { [joaat('GROUP_PISTOL')] = 'COMPONENT_AT_PI_FLSH', [joaat('GROUP_SMG')] = 'COMPONENT_AT_AR_FLSH',
                  [joaat('GROUP_RIFLE')] = 'COMPONENT_AT_AR_FLSH', [joaat('GROUP_SHOTGUN')] = 'COMPONENT_AT_AR_FLSH' }
local function torch(ped, weapon)
    local part = weapon == joaat('WEAPON_MICROSMG') and 'COMPONENT_AT_PI_FLSH' or TORCHES[GetWeapontypeGroup(weapon)]
    if part and DoesWeaponTakeWeaponComponent(weapon, joaat(part)) then GiveWeaponComponentToPed(ped, weapon, joaat(part)) end
end

local function senses(ped, x)
    local s = x.sight
    if s then
        SetPedSeeingRange(ped, s[1] + 0.0)
        SetPedVisualFieldPeripheralRange(ped, 5.0)
        SetPedVisualFieldCenterAngle(ped, s[2] / 2.0)
        SetPedVisualFieldMinAngle(ped, -s[3] + 0.0)
        SetPedVisualFieldMaxAngle(ped, s[3] + 0.0)
        if s[1] >= 90 then SetPedCombatRange(ped, FAR) end
    end
    if x.farSight then
        SetPedSeeingRange(ped, 150.0)
        SetPedCombatRange(ped, FAR)
    end
    if x.shootRange then SetCombatFloat(ped, 2, x.shootRange + 0.0) end          -- CCF_MAX_SHOOTING_DISTANCE
end

--- One that lies there dead from the start (the EMP's scientist).
local function layDead(ped, dead)
    local dict = dead[1]
    CreateThread(function()
        RequestAnimDict(dict)
        local t = GetGameTimer()
        while not HasAnimDictLoaded(dict) and GetGameTimer() - t < 10000 do Wait(0) end
        if not HasAnimDictLoaded(dict) or not DoesEntityExist(ped) or not NetworkHasControlOfEntity(ped) then return end
        local p, r = GetEntityCoords(ped), GetEntityRotation(ped, 2)
        if not Entity(ped).state.pdLaidDead then
            -- kinematic, ends in the dead pose, overrides physics, starts from its offset, not interruptible
            TaskPlayAnimAdvanced(ped, dict, dead[2], p.x, p.y, p.z - dead[3], r.x, r.y, r.z, 1000.0, -8.0, -1, 8 | 1024 | 4096 | 262144 | 2097152, 0.99, 2, 0)
            Entity(ped).state:set('pdLaidDead', true, true)
        end
        ForcePedAiAndAnimationUpdate(ped, false, false)
        SetEntityInvincible(ped, true)
        SetPedCanRagdoll(ped, false)
        FreezeEntityPosition(ped, true)
        flag(ped, 187, true)
        RemoveAnimDict(dict)
    end)
end

--- A way of walking of its own (Lester's, with his cane).
function M.walkAs(ped, set)
    CreateThread(function()
        RequestClipSet(set)
        local t = GetGameTimer()
        while not HasClipSetLoaded(set) and GetGameTimer() - t < 5000 do Wait(0) end
        if HasClipSetLoaded(set) and DoesEntityExist(ped) then SetPedMovementClipset(ped, set, 0.25) end
    end)
end

function M.setUpPed(ped, d)
    local x = d.setup or {}
    local first = not Entity(ped).state.pdMissionArmed
    local weapon = d.weapon or 0
    local veh = GetVehiclePedIsIn(ped, false)
    local model = veh ~= 0 and GetEntityModel(veh) or 0
    local flies = veh ~= 0 and (IsThisModelAHeli(model) or IsThisModelAPlane(model))
    local flee = d.brain and d.brain.flee

    if x.look then
        for _, c in ipairs(x.look[1]) do SetPedComponentVariation(ped, c[1], c[2], c[3], 0) end
        for _, c in ipairs(x.look[2]) do
            if c[2] < 0 then ClearPedProp(ped, c[1]) else SetPedPropIndex(ped, c[1], c[2], c[3], true) end
        end
    end

    if x.walk then M.walkAs(ped, x.walk) end

    local cop = d.blip and d.blip.cop
    if cop and not flee then
        flag(ped, 330, false)                           -- PCF_DontBlip
        flag(ped, 272, false)                           -- PCF_DontBlipCop
        SetPedAsCop(ped, false)
        SetPedTargetLossResponse(ped, 2)                -- TLR_SEARCH_FOR_TARGET
        flag(ped, 249, true)                            -- PCF_CanAttackNonWantedPlayerAsLaw
        flag(ped, 365, true)                            -- PCF_OnlyUpdateTargetWantedIfSeen
        flag(ped, 396, true)                            -- PCF_AllowContinuousThreatResponseWantedLevelUpdates
    elseif not cop then
        flag(ped, 272, true)
        flag(ped, 249, true)
    end

    -- (its gun once: whoever owns it later finds it with the ped)
    if first then
        arm(ped, weapon, x.holstered, x.vehicleGun)
        if x.torch and weapon ~= 0 then torch(ped, weapon) end
        Entity(ped).state:set('pdMissionArmed', true, true)
    end
    if veh ~= 0 then
        if x.vehicleRockets then SetCurrentPedVehicleWeapon(ped, SPACE_ROCKET) end
        if x.vehicleGun then SetCurrentPedVehicleWeapon(ped, model == SAVAGE and PLAYER_SAVAGE or PLAYER_BUZZARD) end
    end
    if x.noDoors then flag(ped, 312, true) end          -- PCF_IgnoredByAutoOpenDoors
    local hated = false
    for _, rel in ipairs(d.relation or {}) do hated = hated or rel == Mission.RELATION.HATE end
    SetEntityIsTargetPriority(ped, hated, 0.0)
    if x.money then SetPedMoney(ped, x.money) end

    -- Where it fights from: its own place, however far off its enemy is.
    if x.area and veh == 0 and first then SetPedSphereDefensiveArea(ped, d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, x.area + 0.0, false, false) end

    if flee then
        attr(ped, 17, true)
    else
        combatStyle(ped, x.style or 0, weapon)
        SetPedFleeAttributes(ped, 16384, true)          -- FA_DISABLE_FLEE_FROM_INDIRECT_THREATS
        attr(ped, 58, true)                             -- CA_DISABLE_FLEE_FROM_COMBAT
        SetPedFleeAttributes(ped, 1024, false)          -- FA_DISABLE_COWER
        SetPedFleeAttributes(ped, 32768, true)          -- FA_COWER_INSTEAD_OF_FLEE
    end
    if flies or IsPedInAnyBoat(ped) or IsPedInAnySub(ped) or x.keepVehicle then attr(ped, 3, false) end     -- CA_LEAVE_VEHICLES
    SetPedFleeAttributes(ped, 2, not x.onFoot)          -- FA_USE_VEHICLE
    if x.noDragOut then flag(ped, 26, true) end
    SetPedShouldPlayImmediateScenarioExit(ped)
    attr(ped, 1, true)                                  -- CA_USE_VEHICLE
    if not IsPedInAnyBoat(ped) then attr(ped, 53, true) end      -- CA_USE_VEHICLE_ATTACK_IF_VEHICLE_HAS_MOUNTED_GUNS
    attr(ped, 2, not x.noDriveBy)                       -- CA_DO_DRIVEBYS
    if x.airFirst then attr(ped, 85, true) end          -- CA_PREFER_AIR_COMBAT_WHEN_IN_AIRCRAFT
    if x.ignoreAmbient then flag(ped, 395, true) end    -- PCF_DontRespondToRandomPedsDamage
    attr(ped, 78, true)                                 -- CA_DISABLE_ALL_RANDOMS_FLEE
    attr(ped, 57, false)                                -- CA_DISABLE_SEEK_DUE_TO_LINE_OF_SIGHT
    attr(ped, 88, true)                                 -- CA_PREFER_KNOWN_TARGETS_WHEN_COMBAT_CLOSEST_TARGET
    if x.deadSeen then attr(ped, 79, true) end          -- CA_WILL_GENERATE_DEAD_PED_SEEN_SCRIPT_EVENTS
    SetPedCanBeKnockedOffVehicle(ped, 3)                -- KNOCKOFFVEHICLE_HARD
    for n, on in pairs({ [29] = true, [347] = true, [281] = true, [213] = true, [315] = true, [132] = true, [128] = false,
                         [397] = true, [251] = true, [261] = false, [361] = true, [364] = true }) do flag(ped, n, on) end
    if x.ignoreExplosions then flag(ped, 208, true) end
    if x.runFromFire then
        flag(ped, 118, true)
        flag(ped, 116, true)
    end
    if x.noRagdoll then SetRagdollBlockingFlags(ped, 0x1FFFF) end
    if x.lowRate then SetPedShootRate(ped, M.state and M.state.difficulty == 'easy' and 30 or 50) end
    if x.noBlindFire then attr(ped, 12, false) end      -- CA_BLIND_FIRE_IN_COVER
    if x.strictAim then
        attr(ped, 82, true)                             -- CA_USE_DEFAULT_BLOCKED_LOS_POSITION_AND_DIRECTION
        attr(ped, 83, true)                             -- CA_REQUIRES_LOS_TO_AIM
    end
    SetPedDiesWhenInjured(ped, true)
    if x.noDive then SetPedCanEvasiveDive(ped, false) end
    senses(ped, x)
    if flies then
        if not (x.sight or x.farSight) then SetPedSeeingRange(ped, 299.0) end
        if GetPedInVehicleSeat(veh, -1) == ped then SetPedFiringPattern(ped, BURST_HELI) end
        if not cop then SetPedTargetLossResponse(ped, 1) end     -- TLR_NEVER_LOSE_TARGET
        for n, v in pairs(HOMING) do SetCombatFloat(ped, n, v) end
    end
    SetPedToInformRespectedFriends(ped, (x.inform or 0) + 0.0, 50)
    if x.informFar then attr(ped, 80, true) end         -- CA_USE_MAX_SENSE_RANGE_WHEN_RECEIVING_EVENTS
    if x.voice then SetAmbientVoiceName(ped, x.voice) end
    if x.noSilenced then flag(ped, 372, true) end       -- PCF_PreventReactingToSilencedCloneBullets
    if x.noScreams then DisablePedPainAudio(ped, true) end
    if x.noHorn then
        SetPedPlaysHeadOnHornAnimWhenDiesInVehicle(ped, false)
        flag(ped, 46, true)                             -- PCF_DisableHornAudioWhenDead
    end
    if x.gunSafe then StopPedWeaponFiringWhenDropped(ped) end
    if x.dead then layDead(ped, x.dead) end
end

local charged = {}                  -- ped -> its network id, once it was sent charging

--- What a fight begins with (their TASK_PED_GENERAL_COMBAT, before the task itself).
function M.toCombat(ped, d)
    local x = d and d.setup or {}
    if x.free and not Entity(ped).state.pdStorm then RemovePedDefensiveArea(ped, false) end
    if x.farSight or x.farSightInCombat then
        SetPedSeeingRange(ped, 150.0)
        SetPedCombatRange(ped, FAR)
    end
    if not x.strictAim then attr(ped, 83, false) end
    flag(ped, 447, true)                                -- PCF_DontHitVehicleWithProjectiles
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped then
        local guns = M.combatVehicles[GetEntityModel(veh)] == true
        attr(ped, 1, true)
        if guns then
            SetPedAccuracy(ped, 3)
            SetPedShootRate(ped, 50)
        end
        attr(ped, 52, guns)                             -- CA_USE_VEHICLE_ATTACK
        if IsPedInFlyingVehicle(ped) then RemovePedDefensiveArea(ped, false) end
    end
    if x.onFoot then
        SetPedFleeAttributes(ped, 2, false)
        SetPedFleeAttributes(ped, 65536, true)          -- FA_FORCE_EXIT_VEHICLE
        attr(ped, 1, false)
        attr(ped, 3, true)
    end
    local net = NetworkGetNetworkIdFromEntity(ped)
    if x.style == BERSERK and charged[ped] ~= net then
        charged[ped] = net
        flag(ped, 286, true)                            -- PCF_ShouldChargeNow
    end
end

--- A gun handed to a ped as a team reaches a rule (their PROCESS_PED_GUN_ON_RULE).
local function gunOnRule(ped, d, g)
    if Entity(ped).state.pdGunGiven then return end
    local s = M.state
    local r = tonumber(s.rules and s.rules[tostring(g.team)] or -1)
    if r < g.rule or r >= MAX_RULES then return end
    if g.mid then
        local reached = false
        for _, n in ipairs(s.midpoints and s.midpoints[tostring(g.team)] or {}) do reached = reached or n == g.rule end
        if not reached then return end
    end
    if g.ready then
        SetPedUsingActionMode(ped, true, -1, 'DEFAULT_ACTION')
        attr(ped, 8, false)                             -- CA_PLAY_REACTION_ANIMS
        attr(ped, 26, true)                             -- CA_DISABLE_ENTRY_REACTIONS
    end
    if (d.setup.style or 0) == DEFENSIVE and (d.weapon or 0) == UNARMED then combatStyle(ped, DEFENSIVE, g.weapon) end
    arm(ped, g.weapon, g.holstered, d.setup.vehicleGun)
    Entity(ped).state:set('pdGunGiven', true, true)
end

-- Its head follows the nearest player (their TASK_PERFORM_LOOK_AT_CLOSEST_PLAYER), unless the alarm has reached it:
-- one it can see, or anyone near it.
local LOOK_TASK, LOOK_FLAGS, LOOK_HIGH, LOOK_RANGE = joaat('SCRIPT_TASK_LOOK_AT_ENTITY'), 2048 | 32 | 16, 3, 30.0
local function watchPlayers(ped, x)
    if Entity(ped).state.pdAggro or Entity(ped).state.pdAware or GetScriptTaskStatus(ped, LOOK_TASK) ~= 7 then return end
    local here, best, near = GetEntityCoords(ped), nil, LOOK_RANGE
    for _, p in ipairs(GetActivePlayers()) do
        local o = GetPlayerPed(p)
        local d = o ~= 0 and not IsPedDeadOrDying(o, true) and #(GetEntityCoords(o) - here)
        if d and d < near then best, near = o, d end
    end
    if best and (x.watchesAll or M.pedSees(ped, best)) and HasEntityClearLosToEntity(ped, best, 17) then
        TaskLookAtEntity(ped, best, 10000, LOOK_FLAGS, LOOK_HIGH)
    end
end

-- One that keeps its head down from its own side's bullets too (their ReactToFriendlyGunfire, PRF_CanBePinnedByFriendlyBullets).
local ducking = {}
CreateThread(function()
    while true do
        for ped in pairs(ducking) do
            if not DoesEntityExist(ped) or IsPedDeadOrDying(ped, true) then ducking[ped] = nil
            elseif not IsPedInCombat(ped, 0) then SetPedResetFlag(ped, 423, true) end
        end
        Wait(next(ducking) and 0 or 500)
    end
end)

--- Twice a second, for a ped this game owns: the gun it is handed on a rule, and its place moving with it as it goes from
--- point to point (their ciPED_BSSix_DefensiveAreaMovesWithGotos).
local areaAt = {}
function M.tendPed(ped, d)
    local x = d and d.setup
    if not x then return end
    if x.gunOnRule then gunOnRule(ped, d, x.gunOnRule) end
    if x.watches or x.watchesAll then watchPlayers(ped, x) end
    if x.ducks then ducking[ped] = true end
    if x.areaMoves and d.route and not IsPedInGroup(ped) then
        local t = Entity(ped).state.pdMissionTask
        local n = t and (t.n or 0) or 0
        local pt = t and t.st ~= 'goto' and d.route.points[n]
        if pt and areaAt[ped] ~= n then
            areaAt[ped] = n
            local p = Mission.vec(pt.pos)
            SetPedSphereDefensiveArea(ped, p.x, p.y, p.z, math.max(d.range or 0, 0.75) + 0.0, (d.range or 0) <= 0.75, false)
        end
    end
end

--- The run is over.
function M.clearSetup() charged, areaAt = {}, {} end
