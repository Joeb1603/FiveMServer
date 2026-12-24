-- What makes a mission ped notice the crew (Rockstar's RUN_PED_BODY_SPOOKED_AND_CANCEL_TASKS_CHECKS,
-- HAS_PED_BEEN_SPOOKED_BY_AGGRO_PLAYER, SHOULD_PED_START_COMBAT, RUN_AGGRO_PED_HUNTING_BODY). Two halves: the game that owns
-- a ped sees what its AI does (fights, flees, is alert, is hurt, finds a body, looks for a noise); every player's own game
-- judges what its player shows it (a gun, a touch, a noise, a crash). A ped with `aggro` data is told of to the server
-- (server/spook.lua); for the others only pdAware is kept: this one has seen its enemy and may be sent after it.

local R = Mission.RELATION
local EVERY = 200
local UNARMED = joaat('WEAPON_UNARMED')
local FLARE = 1198879012
local LOS = 1 | 2 | 4 | 8 | 16 | 256           -- mover, vehicle, ped, ragdoll, object, foliage
local EV = { damaged = 137, blast = { 22, 23, 60, 88 }, runOver = 61, shots = { 124, 125, 126 }, threat = 73, aimed = 29,
             seen = { 73, 31, 116, 114 } }      -- (their EVENT_NAMES)
local FAR, TOLD_AGAIN = 300.0, 1000
local BLOCK_MS, SCRATCH_MAX = 12000, 150

local told, blocked, scratched, hunts, alerted = {}, {}, {}, {}, {}

local function has(ped, event) return HasPedReceivedEvent(ped, event) or IsPedRespondingToEvent(ped, event) end

--- Their IS_TARGET_PED_IN_PERCEPTION_AREA with a clear line to it.
local function sees(ped, target)
    return Citizen.InvokeNative(0x06087579E7AA85A9, ped, target, -1.0, -1.0, -1.0, -1.0, Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger()) ~= 0
        and HasEntityClearLosToEntity(ped, target, LOS)
end
M.pedSees = sees

--- GET_OWNER_OF_EXPLOSION_IN_ANGLED_AREA (FiveM has no name for it).
local function blastOwner(kind, x1, y1, z1, x2, y2, z2, wide)
    return Citizen.InvokeNative(0x14BA4BA137AF6CEC, kind, x1, y1, z1, x2, y2, z2, wide, Citizen.ReturnResultAnyway(), Citizen.ResultAsInteger())
end

local function armed(ped) return GetSelectedPedWeapon(ped) ~= UNARMED end

--- Their SHOULD_PED_START_COMBAT: it fights, runs or is alert, and is of a kind that fights.
local function startsCombat(ped, d)
    local alert = GetPedAlertness(ped)
    if not (IsPedInCombat(ped, 0) or IsPedFleeing(ped) or (alert ~= 0 and alert ~= -1)) then return false end
    if (d.setup and d.setup.style or 0) ~= 1 then return true end
    local weapon = M.gunOf(ped, d)
    return weapon ~= 0 and weapon ~= UNARMED
end

--- Their HAS_PED_BEEN_SPOOKED's events: a shot it hears (or answers, for one that ignores those), a blast, a gun on it.
local function spooked(ped, d)
    if IsPedDeadOrDying(ped, true) then return false end
    if d.setup and d.setup.noShots then
        if has(ped, EV.threat) then return true end
    else
        for _, e in ipairs(EV.shots) do if has(ped, e) then return true end end
    end
    for _, e in ipairs(EV.blast) do if has(ped, e) then return true end end
    -- (on its way somewhere, or in an animation nothing else interrupts: a call for help, a killing or a fight it sees)
    local task = Entity(ped).state.pdMissionTask
    if task and task.st == 'goto' and not Entity(ped).state.pdAggro or M.wakesAlone(d) then
        for _, e in ipairs(EV.seen) do if has(ped, e) then return true end end
    end
    local p = GetEntityCoords(ped)
    if IsExplosionInSphere(-1, p.x, p.y, p.z, 32.0) then return true end
    return has(ped, EV.aimed) and not (d.setup and d.setup.sight and d.setup.sight[1] == 0.0) and sees(ped, PlayerPedId())
end

local function crewIdOf(ped)
    if ped == 0 or not DoesEntityExist(ped) then return nil end
    if IsPedAPlayer(ped) then return GetPlayerServerId(NetworkGetPlayerIndexFromPed(ped)) end
    for _, b in pairs(M.state.bots or {}) do
        if M.botPed and M.botPed(b.id) == ped then return b.id end
    end
end

local function tell(i, why, by)
    if GetGameTimer() - (told[i] or -TOLD_AGAIN) < TOLD_AGAIN then return end
    told[i] = GetGameTimer()
    TriggerServerEvent('pd_mission:server:spook', i, why, by)
end

local function driverOf(v)
    local p = GetPedInVehicleSeat(v, -1)
    if p == 0 then p = GetLastPedInVehicleSeat(v, -1) end
    return p
end

-- ---- what its owner sees ----------------------------------------------------------------------------------------

local function speak(ped, line) PlayPedAmbientSpeechNative(ped, line, 'SPEECH_PARAMS_FORCE_SHOUTED_CRITICAL') end

--- The noise or touch it goes to look at, the body it runs to: a noticing that isn't one yet.
local function hunt(ped, i, h)
    local me = h.by and h.by > 0 and GetPlayerPed(GetPlayerFromServerId(h.by)) or PlayerPedId()
    if IsPedInCombat(ped, 0) or IsPedFleeing(ped) then return tell(i, 'combat', h.by) end
    if h.body then
        if h.started and GetSequenceProgress(ped) >= 1 then return tell(i, 'body', h.by) end
        if h.started then
            if GetGameTimer() - h.started > 30000 then return tell(i, 'body', h.by) end
            return
        end
        local at, from = vector3(h.body[1] + 0.0, h.body[2] + 0.0, h.body[3] + 0.0), GetEntityCoords(ped)
        local way = at - from
        local to = #way > 0.01 and at - way / #way or at
        speak(ped, 'GENERIC_FRIGHTENED_MED')
        local seq = OpenSequenceTask(0)
        TaskFollowNavMeshToCoord(0, to.x, to.y, to.z, 2.0, -1, 3.0, 0, 40000.0)
        TaskStartScenarioInPlace(0, 'CODE_HUMAN_MEDIC_KNEEL', 100, true)
        TaskSwapWeapon(0, true)
        TaskGuardAssignedDefensiveArea(0, at.x, at.y, at.z, 0.0, 15.0, -1)
        CloseSequenceTask(seq)
        TaskPerformSequence(ped, seq)
        ClearSequenceTask(seq)
        h.started = GetGameTimer()
        return
    end
    if DoesEntityExist(me) and not IsPedDeadOrDying(me, true) and sees(ped, me) then return tell(i, 'seen', h.by) end
    if not h.started then
        h.started = GetGameTimer()
        speak(ped, 'GENERIC_FRIGHTENED_MED')
        SetPedHighlyPerceptive(ped, true)
        local p = GetEntityCoords(me)
        local seq = OpenSequenceTask(0)
        TaskStandStill(0, 1000)
        TaskTurnPedToFaceCoord(0, p.x, p.y, p.z, 1000)
        TaskStandStill(0, 1000)
        TaskFollowNavMeshToCoord(0, p.x, p.y, p.z, 1.0, -1, 0.25, 0, 40000.0)
        TaskStandStill(0, 2000)
        CloseSequenceTask(seq)
        TaskPerformSequence(ped, seq)
        ClearSequenceTask(seq)
    elseif GetGameTimer() - h.started > 1000 and GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_PERFORM_SEQUENCE')) == 7 then
        SetBlockingOfNonTemporaryEvents(ped, false)         -- nothing there: as it was
        SetPedHighlyPerceptive(ped, false)
        Entity(ped).state:set('pdHunt', nil, true)
        hunts[ped] = nil
    end
end

local function bodySeen(ped, d)
    local range = d.setup and d.setup.sight and d.setup.sight[1] or 60.0
    for idx in pairs(M.state.net.peds) do
        local o = M.entity('peds', tonumber(idx))
        if o and o ~= ped and IsPedDeadOrDying(o, true) and #(GetEntityCoords(o) - GetEntityCoords(ped)) < range and sees(ped, o) then return o end
    end
end

--- Once alarmed (their TRIGGER_AGGRO_TASKS_ON_PED): a shout, unless it gave one when it went to look, and eyes half as
--- far again, up to a fight's 60 m.
local function alarmed(ped, d)
    if alerted[ped] then return end
    alerted[ped] = true
    if IsPedDeadOrDying(ped, true) then return end
    local s = d.setup and d.setup.sight
    if s and s[1] < 60 then SetPedSeeingRange(ped, math.min(s[1] * 1.5, 60.0) + 0.0) end
    local bag = Entity(ped).state
    if bag.pdShouted then return end
    bag:set('pdShouted', true, true)
    if not bag.pdHunt then PlayPain(ped, math.random(0, 8) < 6 and 6 or 3, 0.0, true) end    -- (SCREAM_SHOCKED, SCREAM_PANIC)
end

local function ownerLooks(ped, i, d, team)
    local combat = startsCombat(ped, d)
    if not Entity(ped).state.pdAware and (combat or spooked(ped, d)) then Entity(ped).state:set('pdAware', true, true) end
    if d.setup and d.setup.siren and (combat or Entity(ped).state.pdAggro) then
        local car = GetVehiclePedIsIn(ped, false)
        if car ~= 0 and GetPedInVehicleSeat(car, -1) == ped and not IsVehicleSirenOn(car) then
            SetVehicleSiren(car, true)
            SetVehicleHasMutedSirens(car, false)
        end
    end
    local a = d.aggro
    if a and Entity(ped).state.pdAggro then return alarmed(ped, d) end
    if not a or not team then return end
    if a.hurt and (IsPedRagdoll(ped) or IsPedGettingUp(ped) or IsPedInWrithe(ped) or IsPedDeadOrDying(ped, true)) then
        return tell(i, 'hurt', crewIdOf(GetPedSourceOfDeath(ped)))
    end
    if IsPedDeadOrDying(ped, true) then return end
    local hunting = Entity(ped).state.pdHunt
    if hunting then
        -- (this hunt's: an earlier one may have ended in another game while that one owned the ped)
        if not hunts[ped] or hunts[ped].id ~= hunting.id then hunts[ped] = { id = hunting.id, by = hunting.by, body = hunting.body } end
        return hunt(ped, i, hunts[ped])
    end
    hunts[ped] = nil
    if (combat or IsPedFleeing(ped)) and (a.npc or (d.relation and d.relation[team + 1]) ~= R.LIKE) then
        return tell(i, 'combat', crewIdOf(GetPedTaskCombatTarget(ped, 0)))
    end
    local v = GetVehiclePedIsIn(ped, false)
    if v ~= 0 and has(ped, EV.damaged) then return tell(i, 'crash') end
    if has(ped, EV.runOver) then
        local p = GetEntityCoords(ped)
        local car = GetClosestVehicle(p.x, p.y, p.z, 20.0, 0, 70)
        local by = car ~= 0 and crewIdOf(driverOf(car))
        if by and not (a.noRunover and a.noRunover[team + 1]) then return tell(i, 'run over', by) end
    end
    if a.body then
        local body = bodySeen(ped, d)
        if body then
            if v ~= 0 then return tell(i, 'body') end
            local at = GetEntityCoords(body)             -- (where it lies: the body itself may be gone before he gets there)
            Entity(ped).state:set('pdHunt', { id = GetNetworkTimeAccurate(), body = { at.x, at.y, at.z } }, true)
        end
    end
end

-- ---- what this player shows it ------------------------------------------------------------------------------------

local function playerShows(ped, d, team, me, ms)
    local a = d.aggro
    local dist = #(GetEntityCoords(ped) - GetEntityCoords(me))
    if dist >= FAR or IsPedDeadOrDying(ped, true) then return end
    local id, blind = PlayerId(), d.setup and d.setup.sight and d.setup.sight[1] == 0.0
    local v, mine = GetVehiclePedIsIn(ped, false), GetVehiclePedIsIn(me, false)
    local aims = not blind and (IsPlayerFreeAimingAtEntity(id, ped) or IsPlayerTargettingEntity(id, ped))
    local touchCounts = not (a.noTouch and a.noTouch[team + 1])
    if ((d.blip and d.blip.cop) or a.wanted) and GetPlayerWantedLevel(id) > 0 and dist < 50.0 then return 'wanted' end
    if v ~= 0 then
        if HasEntityBeenDamagedByEntity(v, me, true) then return 'crash' end
        local on = GetEntityAttachedTo(v)
        if on ~= 0 and IsEntityAVehicle(on) and driverOf(on) == me and touchCounts then return 'attached' end
        if IsVehicleStopped(v) then
            local p, q = GetOffsetFromEntityInWorldCoords(v, 0.0, 0.0, -1.5), GetOffsetFromEntityInWorldCoords(v, 0.0, 10.0, 3.0)
            if IsEntityInAngledArea(me, p.x, p.y, p.z, q.x, q.y, q.z, 6.0, false, true, 0) then
                if IsPedShooting(me) or aims or (a.weapon and armed(me)) then return 'weapon' end
                if not a.noBlock then
                    blocked[ped] = (blocked[ped] or 0) + ms
                    if blocked[ped] >= BLOCK_MS then return 'blocked' end
                end
            end
        elseif GetEntitySpeed(v) > 5.0 then
            blocked[ped] = nil
        end
    end
    local p = GetEntityCoords(ped)
    if (a.blast or 0) > 0 then
        local r = a.blast + 0.0
        if IsExplosionInSphere(-1, p.x, p.y, p.z, r) and blastOwner(-1, p.x + r, p.y, p.z - r, p.x - r, p.y, p.z + r, r * 2) == me then
            return 'explosion'
        end
    end
    if IsProjectileTypeWithinDistance(p.x, p.y, p.z, FLARE, 20.0, true) then return 'shots' end
    if IsPedGroupMember(ped, GetPlayerGroup(id)) then
        if aims then return 'aimed' end
        if IsPedShooting(me) then return 'shots' end
        if HasEntityBeenDamagedByEntity(ped, me, true) then return 'damaged' end
    end
    if touchCounts then
        if v == 0 then
            if IsEntityTouchingEntity(ped, me) then return 'touch' end
        elseif mine ~= 0 then
            if driverOf(mine) == me and IsEntityTouchingEntity(mine, v) then
                local a1, b1 = GetEntityVelocity(mine), GetEntityVelocity(v)
                local diff = a1 - b1
                local along = #b1 > 0.01 and math.abs((diff.x * b1.x + diff.y * b1.y + diff.z * b1.z) / #b1) or 0.0
                if along >= 4.0 or #diff >= 5.0 then return 'crash' end
                scratched[ped] = (scratched[ped] or 0) + (along * 5 + 40) * ms * 0.03
                if scratched[ped] >= SCRATCH_MAX then return 'crash' end
            elseif scratched[ped] then
                scratched[ped] = math.max(0, scratched[ped] - 5 * ms * 0.03)
            end
        elseif IsEntityTouchingEntity(ped, me) or IsEntityTouchingEntity(v, me) and IsPedOnSpecificVehicle(me, v) then
            return 'touch car'
        end
    end
    if a.sound then
        if GetPlayerCurrentStealthNoise(id) >= dist / 1.5 then return 'heard' end
        if dist <= 50.0 and mine ~= 0 and (IsHornActive(mine) or IsVehicleInBurnout(mine)) then return 'heard' end
    end
    if a.weapon and v == 0 and mine == 0 and armed(me) and sees(ped, me) then return 'weapon' end
    if a.act and a.act[team + 1] and M.brokeOut and M.brokeOut() and sees(ped, me) then return 'gave itself away' end
end

--- Has the ped seen its enemy (for client/peds.lua: a guard keeps its post until then)? One in an armed vehicle always.
function M.aware(ped)
    local bag = Entity(ped).state
    if bag.pdAggro or bag.pdAware or bag.pdTalked then return true end
    local v = GetVehiclePedIsIn(ped, false)
    return v ~= 0 and M.combatVehicles[GetEntityModel(v)] == true
end

CreateThread(function()
    local last = GetGameTimer()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission then
            local now = GetGameTimer()
            local ms = math.min(now - last, 1000)
            last = now
            local me = PlayerPedId()
            local plays = not s.watch and not IsPedDeadOrDying(me, true)
            for idx in pairs(s.net.peds) do
                local i = tonumber(idx)
                local ped, d = M.entity('peds', i), M.mission.peds[i + 1]
                if ped and d and not M.crowdHolds(i) then
                    local on
                    for t = 0, d.aggro and M.mission.teamCount - 1 or -1 do
                        if on == nil and M.aggroOn(d.aggro, t) then on = t end
                    end
                    if NetworkHasControlOfEntity(ped) then ownerLooks(ped, i, d, on) end
                    if plays and d.aggro and M.aggroOn(d.aggro, s.team) and not Entity(ped).state.pdAggro and not Entity(ped).state.pdHunt then
                        local why = playerShows(ped, d, s.team, me, ms)
                        if why then tell(i, why, M.serverId()) end
                    end
                end
            end
            Wait(EVERY)
        else
            told, blocked, scratched, hunts, alerted = {}, {}, {}, {}, {}
            last = GetGameTimer()
            Wait(1000)
        end
    end
end)

--- Does a ped with this `aggro` watch for this team now?
function M.aggroOn(a, team)
    local s = M.state
    local r = tonumber(s.rules and s.rules[tostring(team)] or -1)
    if r < 0 or r >= Mission.MAX_RULES then return false end
    local mid = false
    for _, n in ipairs(s.midpoints and s.midpoints[tostring(team)] or {}) do mid = mid or n == r end
    return Mission.aggroOn(a, team, r, mid)
end
