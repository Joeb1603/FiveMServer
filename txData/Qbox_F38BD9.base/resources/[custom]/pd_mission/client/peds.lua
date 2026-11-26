-- Mission peds' behaviour, run by whichever client owns each one (natives that change a ped only stick there, and
-- control moves between players), re-applied every half second so a new owner applies it too. A collected ped
-- (their GET_AND_DELIVER) joins its collector's ped group: it follows them and gets into their vehicle with them.

local R = Mission.RELATION
local PLAYER = joaat('PLAYER')
-- Their ped relation to the player's team (ciPED_RELATION_SHIP_*) -> a group with GTA's relationship level to players
-- (1 respect, 4 dislike: reacts when provoked, 5 hate: fights on sight).
local GROUPS = {
    [R.LIKE] = { name = 'PD_MISSION_LIKE', level = 1 },
    [R.DISLIKE] = { name = 'PD_MISSION_DISLIKE', level = 4 },
    [R.HATE] = { name = 'PD_MISSION_HATE', level = 5 },
}
for _, g in pairs(GROUPS) do
    AddRelationshipGroup(g.name)
    g.hash = joaat(g.name)
    SetRelationshipBetweenGroups(g.level, g.hash, PLAYER)
    SetRelationshipBetweenGroups(g.level, PLAYER, g.hash)
end

local applied = {}                  -- ped -> the setting applied last (re-applied when it changes or ownership moves)

-- Theirs (TASK_PED_GENERAL_COMBAT and the respawn's: TASK_COMBAT_HATED_TARGETS_AROUND_PED, 299). Found 2026-11-23: at
-- 120 m the Plane setup's last reinforcements, put down 200-400 m out in their cars, sat there; the ground team went
-- out across the open fields after them and was shot down.
local COMBAT_RANGE = 299.0

-- Their SET_UP_FMMC_PED_RC (FM_Mission_Controller_Entities.sch), on a heist: the accuracy menu value (FMMC_PED_ACCURACY_*:
-- MEDIUM 0, HIGH 1, LOW 2, EXTRA_LOW 3, EXTRA_HIGH 4, 100_PERCENT 5) is a base and a combat ability, raised by a quarter
-- times the difficulty's factor and taken down by their 0.8 (fLesMultiplier); health over 100 is scaled by the same
-- factor; on Easy they fire at 60% of the rate. Found 2026-11-22: ours read the menu value as 0-4 low to high, so the
-- Plane setup's "low" Vagos (15%) shot at 40%.
local ACCURACY = { [0] = { 25, 1 }, [1] = { 40, 2 }, [2] = { 15, 0 }, [3] = { 5, 0 }, [4] = { 60, 2 }, [5] = { 100, 2 } }
local DIFFICULTY = { easy = 0.8, normal = 1.0, hard = 1.5 }

--- Their SET_UP_FMMC_PED_RC's per-ped protections (build.py: noCrits, playerDamageOnly, proofs), by whichever game
--- owns the ped, once per owner (found 2026-11-26: without them the Prison Break finale's Rashkovsky, who has no
--- critical hits and is explosion, collision and melee proof in their file, died in the yard in about one bots' run in
--- three, shot in the first NOOSE wave).
local guarded = {}
local function guardPed(ped, d)
    -- (by its network id too: a handle is reused once its ped is gone)
    local net = NetworkGetNetworkIdFromEntity(ped)
    if not d or guarded[ped] == net then return end
    guarded[ped] = net
    if d.noCrits then
        SetPedSuffersCriticalHits(ped, false)
        SetRagdollBlockingFlags(ped, 1)                 -- RBF_BULLET_IMPACT
    end
    if d.playerDamageOnly then SetEntityOnlyDamagedByPlayer(ped, true) end
    local pr = d.proofs
    if pr then
        SetEntityProofs(ped, pr.bullet == true, pr.flame == true, pr.explosion == true, pr.collision == true,
                        pr.melee == true, pr.steam == true, false, pr.smoke == true)
    end
end

local function setupPed(ped, d)
    guardPed(ped, d)
    if not d or Entity(ped).state.pdMissionSetup then return end
    local diff = DIFFICULTY[M.state and M.state.difficulty or 'normal'] or 1.0
    local health = math.max(101, math.floor(100 + diff * ((d.health or 200) - 100) + 0.5))
    SetEntityMaxHealth(ped, health)
    SetEntityHealth(ped, health)
    local a = ACCURACY[d.accuracy or 0] or ACCURACY[0]
    local accuracy = a[1]
    if (d.accuracy or 0) ~= 5 then accuracy = math.floor((a[1] + 0.25 * a[1] * diff) * 0.8 + 0.5) end
    SetPedAccuracy(ped, math.max(0, math.min(100, accuracy)))
    SetPedCombatAbility(ped, a[2])
    if M.state and M.state.difficulty == 'easy' and not IsPedInAnyPlane(ped) then SetPedShootRate(ped, 60) end
    Entity(ped).state:set('pdMissionSetup', true, true)
end

--- Their SET_UP_FMMC_VEH_RC, the parts that make a mission vehicle hold up: its entity health (iHealth percent of
--- 1000), strong axles, an engine that doesn't wear down, tyres that don't burst where the mission says, and no
--- explosion from heavy explosive damage at 4000 health or more.
local function setupVehicle(v, d)
    if not d or Entity(v).state.pdMissionSetup then return end
    local health = d.health or 1000
    SetEntityMaxHealth(v, health)
    SetEntityHealth(v, health)
    SetVehicleHasStrongAxles(v, true)
    SetVehicleEngineCanDegrade(v, false)
    if d.proofTyres then SetVehicleTyresCanBurst(v, false) end
    if health >= 4000 then SetVehicleExplodesOnHighExplosionDamage(v, false) end
    Entity(v).state:set('pdMissionSetup', true, true)
end

--- Ours: a new mission vehicle is held where it was placed until the ground under it has loaded, then set on its
--- wheels. Their positions are the ground's own height and the server makes the car there: found 2026-11-24, the
--- Kuruma, made on the car park's top deck before this game had loaded it, sank into the floor or through it to the
--- deck below in three runs of four, and the bots stood over it trying to get in. Nil until seen, then the
--- placing, then true once settled (or once anybody is aboard, or the mission holds it itself).
local settling = {}
local function settle(v, d)
    local st = settling[v]
    if st == true then return end
    if not st then
        local p = GetEntityCoords(v)
        local at = d and d.pos and Mission.vec(d.pos)
        if not at or #(at - p) > 5.0 then at = p end              -- (a retry's restart place: where it is)
        st = { at = at, h = GetEntityHeading(v) }
        settling[v] = st
    end
    local aboard = not IsVehicleSeatFree(v, -1) or GetVehicleNumberOfPassengers(v) > 0
    if d and (d.inObject or d.type == 'boat') or aboard or HasCollisionLoadedAroundEntity(v) then
        if st.frozen then
            -- (on its wheels only where it was placed on the ground, not a helicopter placed in the air)
            local ok, gz = GetGroundZFor_3dCoord(st.at.x, st.at.y, st.at.z + 1.0, false)
            if not aboard and ok and math.abs(gz - st.at.z) < 2.0 then
                SetEntityCoords(v, st.at.x, st.at.y, st.at.z + 0.5, false, false, false, false)
                SetEntityHeading(v, st.h)
                SetVehicleOnGroundProperly(v)
            end
            FreezeEntityPosition(v, false)
        end
        settling[v] = true
        return
    end
    RequestCollisionAtCoord(st.at.x, st.at.y, st.at.z)
    if #(GetEntityCoords(v) - st.at) > 0.5 then
        SetEntityCoords(v, st.at.x, st.at.y, st.at.z, false, false, false, false)
        SetEntityHeading(v, st.h)
    end
    if not st.frozen then
        FreezeEntityPosition(v, true)
        st.frozen = true
    end
end

--- A ped that fights: its gun in its hands (the mission's `gun`; given here if the server's didn't reach it), its
--- accuracy, and after every player in range. A ped the brain has on its way somewhere (client/brain.lua) keeps
--- going, armed, and shoots from where it is (theirs: a spooked ped's goto shoots at threats on the way).
local function fight(ped, d, going)
    local weapon = d and d.weapon or 0
    if weapon ~= 0 then
        if not HasPedGotWeapon(ped, weapon, false) then GiveWeaponToPed(ped, weapon, 250, false, true) end
        SetCurrentPedWeapon(ped, weapon, true)
    end
    SetPedCombatAttributes(ped, 46, true)              -- fight to the end
    SetPedCombatAttributes(ped, 5, true)               -- fights armed peds when unarmed too
    SetPedFleeAttributes(ped, 0, false)
    SetPedDropsWeaponsWhenDead(ped, false)
    if not going then TaskCombatHatedTargetsAroundPed(ped, COMBAT_RANGE, 0) end
end

--- The ped's relation to the local player's team as it stands: a "dislike" ped (theirs: leaves you alone until
--- provoked) is an enemy once the alarm has reached it (pdAggro, server/session.lua raiseAlarm).
local function relationOf(info, ped)
    local rel = info.relation and info.relation[(M.state and M.state.team or 0) + 1]
    if rel == R.DISLIKE and Entity(ped).state.pdAggro then return R.HATE end
    return rel
end

local UNARMED = joaat('WEAPON_UNARMED')

--- A ped the alarm turned against the crew with no gun of its own (the Fleeca tellers and customers, whom crowd
--- control holds): theirs don't take on armed robbers with their fists, they cower where they are. (Found the
--- hard way: fighting to the end, three of them punched the driller to death at the deposit box.)
local function cowers(info, d)
    local base = info.relation and info.relation[(M.state and M.state.team or 0) + 1]
    local weapon = d and d.weapon or 0
    return base == R.DISLIKE and (weapon == 0 or weapon == UNARMED)
end

local function behave(ped, info, collector)
    local rel = relationOf(info, ped)
    local d = M.mission and M.mission.peds[(info.i or 0) + 1]
    local scared = rel == R.HATE and cowers(info, d)
    local going = M.brainGoing and M.brainGoing(ped) or false
    local key = ('%s:%s:%s:%s'):format(tostring(rel), tostring(collector), tostring(scared), tostring(going))
    if applied[ped] == key then return end
    applied[ped] = key
    local g = GROUPS[rel] or GROUPS[R.DISLIKE]
    SetPedRelationshipGroupHash(ped, g.hash)
    if scared then
        SetPedFleeAttributes(ped, 0, false)            -- stays in the bank, where crowd control wants them
        SetBlockingOfNonTemporaryEvents(ped, true)
        TaskCower(ped, -1)
        SetPedKeepTask(ped, true)
    elseif rel == R.HATE then
        fight(ped, d, going)
    elseif rel == R.LIKE then
        SetBlockingOfNonTemporaryEvents(ped, true)     -- a friend on the job doesn't run off when shots go off
        SetPedFleeAttributes(ped, 0, false)
        SetPedKeepTask(ped, true)
    end
end

--- leader: the ped it follows (the local player, or a bot this client owns: client/bots.lua), or nil.
local function follow(ped, leader)
    local group = GetPedGroupIndex(leader or PlayerPedId())
    if leader and leader ~= PlayerPedId() and not DoesGroupExist(group) then
        group = CreateGroup(0)                         -- a bot leads a group of its own
        SetPedAsGroupLeader(leader, group)
    end
    if leader then
        if not IsPedGroupMember(ped, group) then
            SetPedAsGroupMember(ped, group)
            SetPedNeverLeavesGroup(ped, true)
            SetGroupSeparationRange(group, 999.0)
            SetPedCanTeleportToGroupLeader(ped, group, true)
        end
    elseif IsPedInGroup(ped) and GetPedGroupIndex(ped) == GetPedGroupIndex(PlayerPedId()) then
        RemovePedFromGroup(ped)
    end
end

--- A ped following a bot keeps up with it: the game's group follow doesn't bring a group member out of a car after
--- a leader that isn't a player (found 2026-11-22: a bots' run, Lester stayed in the car at the bank while his
--- collector stood on the drop-off for 22 minutes), and can leave it standing out of reach.
local catching = {}
local function keepUp(ped, leader)
    if not leader or leader == PlayerPedId() or (catching[ped] or 0) > GetGameTimer() then return end
    local lv, pv = GetVehiclePedIsIn(leader, false), GetVehiclePedIsIn(ped, false)
    -- (not out of a vehicle a player rides in: found 2026-11-25, the Prison Break finale's Rashkovsky, put aboard
    -- the player's Velum at Sandy Shores, got out after his collector, a bot still at the prison, and the plane
    -- ran him over taking off)
    local withPlayer = false
    if pv ~= 0 then
        for seat = -1, GetVehicleMaxNumberOfPassengers(pv) - 1 do
            local o = GetPedInVehicleSeat(pv, seat)
            if o ~= 0 and IsPedAPlayer(o) then withPlayer = true break end
        end
    end
    if lv == 0 and pv ~= 0 and not withPlayer then
        TaskLeaveVehicle(ped, pv, 0)
        catching[ped] = GetGameTimer() + 3000
    elseif lv ~= 0 and pv ~= lv and #(GetEntityCoords(ped) - GetEntityCoords(lv)) < 60.0 then
        -- the bot is in a car and the ped isn't: into the free seat nearest (found 2026-11-22: Lester stayed on
        -- foot and the bot drove off)
        -- (the free seat whose door is nearest: found 2026-11-26, Scope Out's Lester on the pavement went for the
        -- rear seat on the road side of the car parked at the kerb, stood 2.7 m from it and never got in)
        local best, bestD
        local p = GetEntityCoords(ped)
        for seat = 0, GetVehicleMaxNumberOfPassengers(lv) - 1 do
            if IsVehicleSeatFree(lv, seat) then
                local d = #(GetEntryPositionOfDoor(lv, seat + 1) - p)
                if not bestD or d < bestD then best, bestD = seat, d end
            end
        end
        if best then TaskEnterVehicle(ped, lv, 10000, best, 2.0, 1, 0) end
        catching[ped] = GetGameTimer() + 8000
    elseif lv == 0 and pv == 0 and #(GetEntityCoords(ped) - GetEntityCoords(leader)) > 4.0 and GetEntitySpeed(ped) < 0.5 then
        TaskGoToEntity(ped, leader, -1, 1.5, 2.0, 1073741824.0, 0)
        catching[ped] = GetGameTimer() + 3000
    end
end

local seated = {}                   -- ped -> put in its vehicle once (it may get out later by itself)

--- A ped the mission places in a vehicle (their iVehicle / iVehicleSeat) is put there once, by whoever owns it.
local function seat(ped, i)
    local d = M.mission and M.mission.peds[i + 1]
    if seated[ped] or not d or (d.vehicle or -1) < 0 then return end
    local v = M.entity('vehicles', d.vehicle)
    if not v then return end
    seated[ped] = true
    if not IsPedInVehicle(ped, v, false) then SetPedIntoVehicle(ped, v, d.seat or -1) end
end

--- A stand-in until mission pilots fly: a helicopter the mission places in the air stays there, rotors turning
--- (the Fleeca finale's Cargobob, which their pilot holds over the road).
local function hover(v, i)
    local d = M.mission and M.mission.vehicles[i + 1]
    if not d or d.type ~= 'heli' or Entity(v).state.pdMissionHover or Entity(v).state.pdMissionFlying then return end
    -- (only once the ground there has loaded: found 2026-11-24, the Bus setup's escort, made on its pad while the
    -- player was 1.7 km off, found no ground under it, was held for good and never took off after the bus)
    if not HasCollisionLoadedAroundEntity(v) then return end
    local found, ground = GetGroundZFor_3dCoord(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 0.0, false)
    if found and d.pos[3] - ground < 5.0 then return end       -- placed on the ground: nothing to hold up
    FreezeEntityPosition(v, true)
    SetVehicleEngineOn(v, true, true, false)
    SetHeliBladesFullSpeed(v)
    Entity(v).state:set('pdMissionHover', true, true)
end

--- Has the local player provoked this ped (their aggro, cut down): hurt it, aimed a gun at it close by, or fired
--- a shot near it?
local AIM_RANGE, SHOT_RANGE = 25.0, 60.0

local function provoked(ped, myPed, shooting, d)
    if HasEntityBeenDamagedByEntity(ped, myPed, true) then return true end
    local dist = #(GetEntityCoords(ped) - GetEntityCoords(myPed))
    if shooting and dist < SHOT_RANGE then return true end
    if dist < AIM_RANGE and IsPlayerFreeAimingAtEntity(PlayerId(), ped) then return true end
    -- Seen close by with a gun out: inside the ped's own range (their fRange) and in front of it.
    local range = d and (d.range or 0) + 0.0 or 0.0
    return range > 0.0 and dist < range and IsPedArmed(myPed, 6) and HasEntityClearLosToEntityInFront(ped, myPed)
end

-- The local player's shots are noticed every frame (a shot lasts one), the rest twice a second below.
local shotAt = 0
local provokeSent = {}
CreateThread(function()
    while true do
        if M.state and M.state.phase == 'running' then
            if IsPedShooting(PlayerPedId()) then shotAt = GetGameTimer() end
            Wait(0)
        else
            Wait(500)
        end
    end
end)

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' then
            local me = M.serverId()
            -- (a bots' run's watcher, client/watch.lua, is no crew: found 2026-11-23, the watcher's ped, carrying a
            -- gun from a test, was "seen armed" by the Plane setup's Vagos and set the alarm off early)
            if not s.watch then
                local myPed, shooting = PlayerPedId(), GetGameTimer() - shotAt < 700
                for idx in pairs(s.net.peds) do
                    local ped = M.entity('peds', tonumber(idx))
                    local info = ped and Entity(ped).state.pdMission
                    -- (each ped the alarm hasn't reached yet: it goes up around that one, once a second at most)
                    if info and info.relation and info.relation[s.team + 1] == R.DISLIKE and not IsPedDeadOrDying(ped, true)
                        and not Entity(ped).state.pdAggro and GetGameTimer() - (provokeSent[idx] or 0) > 1000
                        and provoked(ped, myPed, shooting, M.mission and M.mission.peds[tonumber(idx) + 1]) then
                        provokeSent[idx] = GetGameTimer()
                        TriggerServerEvent('pd_mission:server:aggro', tonumber(idx))
                        break
                    end
                end
            end
            for idx in pairs(s.net.peds) do
                local i = tonumber(idx)
                local ped = M.entity('peds', i)
                if ped then
                    local info = Entity(ped).state.pdMission or {}
                    local collector = s.collected[idx]
                    -- Its leader: the local player, or a bot (negative id) whose ped this client owns.
                    local leader = collector == me and PlayerPedId() or nil
                    if type(collector) == 'number' and collector < 0 and M.botPed then
                        local bot = M.botPed(collector)
                        if bot and NetworkHasControlOfEntity(bot) then leader = bot end
                    end
                    if leader and not NetworkHasControlOfEntity(ped) then
                        NetworkRequestControlOfEntity(ped)
                    end
                    if NetworkHasControlOfEntity(ped) then
                        setupPed(ped, M.mission and M.mission.peds[i + 1])
                        behave(ped, info, collector)
                        follow(ped, leader)
                        keepUp(ped, leader)
                        seat(ped, i)
                    else
                        applied[ped] = nil
                    end
                end
            end
            for idx in pairs(s.net.vehicles) do
                local v = M.entity('vehicles', tonumber(idx))
                if v and NetworkHasControlOfEntity(v) then
                    local d = M.mission and M.mission.vehicles[tonumber(idx) + 1]
                    settle(v, d)
                    setupVehicle(v, d)
                    hover(v, tonumber(idx))
                end
            end
            Wait(500)
        else
            applied, seated, settling = {}, {}, {}
            Wait(1000)
        end
    end
end)
