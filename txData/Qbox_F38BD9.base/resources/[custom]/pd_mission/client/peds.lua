-- Mission peds' behaviour, run by whichever client owns each one (natives that change a ped only stick there, and
-- control moves between players), re-applied every half second so a new owner applies it too. A collected ped
-- (their GET_AND_DELIVER) joins its collector's ped group: it follows them and gets into their vehicle with them.

local R = Mission.RELATION
local PLAYER = joaat('PLAYER')
-- Their ped relation to the player's team (ciPED_RELATION_SHIP_*) -> a group with GTA's relationship level to players
-- (their RELATIONSHIP_TYPE: 0 respect, 1 like, 2 ignore, 3 dislike: reacts when provoked, 4 wanted, 5 hate: fights on
-- sight; theirs: FM_Relationships.sch).
local GROUPS = {
    [R.LIKE] = { name = 'PD_MISSION_LIKE', level = 1 },
    [R.DISLIKE] = { name = 'PD_MISSION_DISLIKE', level = 3 },
    [R.HATE] = { name = 'PD_MISSION_HATE', level = 5 },
}
for _, g in pairs(GROUPS) do
    AddRelationshipGroup(g.name)
    g.hash = joaat(g.name)
    SetRelationshipBetweenGroups(g.level, g.hash, PLAYER)
    SetRelationshipBetweenGroups(g.level, PLAYER, g.hash)
end

-- Some peds take the teams differently (the Station's ship guards hate one crew and leave the other alone). A
-- relationship group goes for everybody who meets it, whichever game runs the ped: so in a mission with such peds each
-- team's players, and its bots, are in a group of their own, and each mix of relations is one too. Elsewhere the
-- players stay in GTA's PLAYER and the bots in PD_MISSION_CREW.
local CREW = joaat('PD_MISSION_CREW')
-- A ped at war with one team ignores the ones it only dislikes until they provoke it (pdAggro: then it hates them too):
-- TASK_COMBAT_HATED_TARGETS_AROUND_PED takes a disliked ped for a target as well, so at dislike the ship guards shot
-- the other crew (2026-12-23).
local MIX_LEVEL = { [R.LIKE] = 1, [R.DISLIKE] = 2, [R.HATE] = 5 }
local BOT_LEVEL = { [R.LIKE] = 1, [R.DISLIKE] = 1, [R.HATE] = 5 }      -- (client/bots.lua: why the wary ones respect a bot)
local MAX_TEAMS = 4
local AMBIENT = { 'COP', 'SECURITY_GUARD', 'PRIVATE_SECURITY', 'ARMY', 'FIREMAN', 'MEDIC', 'CIVMALE', 'CIVFEMALE', 'GANG_1',
                  'GANG_2', 'GANG_9', 'GANG_10', 'AMBIENT_GANG_LOST', 'AMBIENT_GANG_MEXICAN', 'AMBIENT_GANG_FAMILY',
                  'AMBIENT_GANG_BALLAS', 'AMBIENT_GANG_MARABUNTE', 'AMBIENT_GANG_CULT', 'AMBIENT_GANG_SALVA',
                  'AMBIENT_GANG_WEICHENG', 'AMBIENT_GANG_HILLBILLY' }
local playersOf, crewOf, mixes = {}, {}, {}

local function both(level, a, b)
    SetRelationshipBetweenGroups(level, a, b)
    SetRelationshipBetweenGroups(level, b, a)
end

for t = 0, MAX_TEAMS - 1 do
    for list, name in pairs({ [playersOf] = 'PD_MISSION_PLAYERS_%d', [crewOf] = 'PD_MISSION_CREW_%d' }) do
        AddRelationshipGroup(name:format(t))
        list[t] = joaat(name:format(t))
    end
end
AddRelationshipGroup('PD_MISSION_CREW')
do
    local all = { PLAYER, CREW }
    for t = 0, MAX_TEAMS - 1 do all[#all + 1], all[#all + 2] = playersOf[t], crewOf[t] end
    for _, a in ipairs(all) do for _, b in ipairs(all) do if a ~= PLAYER or b ~= PLAYER then SetRelationshipBetweenGroups(0, a, b) end end end
    for rel, g in pairs(GROUPS) do
        for t = 0, MAX_TEAMS - 1 do
            both(g.level, g.hash, playersOf[t])
            both(BOT_LEVEL[rel], g.hash, crewOf[t])
        end
    end
end

--- Does the mission have a ped that takes its teams differently?
local mixedOf = {}
local function mixed()
    local m = M.mission
    if not m then return false end
    if mixedOf[m] == nil then
        mixedOf[m] = false
        for _, d in ipairs(m.peds or {}) do
            local rel = d.relation or {}
            for t = 2, m.teamCount do if rel[t] ~= rel[1] then mixedOf[m] = true end end
        end
    end
    return mixedOf[m]
end

--- The relationship group of a team's bots here (client/bots.lua), and every one there is.
function M.crewGroup(team) return mixed() and crewOf[team or 0] or CREW end
function M.crewGroups() return { CREW, crewOf[0], crewOf[1], crewOf[2], crewOf[3] } end

--- The run's players into their team's group (each game for all of them: a group set elsewhere may not come across), and
--- back into GTA's own after.
local inTeams = false
local function groupPlayers(s)
    local on = s ~= nil and mixed() and not s.watch
    if on and not inTeams then
        for _, name in ipairs(AMBIENT) do                    -- everybody else goes on taking them as any player
            local g = joaat(name)
            local to, from = GetRelationshipBetweenGroups(PLAYER, g), GetRelationshipBetweenGroups(g, PLAYER)
            for t = 0, MAX_TEAMS - 1 do
                if to and to < 255 then SetRelationshipBetweenGroups(to, playersOf[t], g) end
                if from and from < 255 then SetRelationshipBetweenGroups(from, g, playersOf[t]) end
            end
        end
    end
    if not on and not inTeams then return end
    inTeams = on
    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        local team = on and s.crew and s.crew[tostring(GetPlayerServerId(player))]
        local want = team and playersOf[team] or PLAYER
        if ped ~= 0 and (GetPedRelationshipGroupHash(ped) & 0xFFFFFFFF) ~= (want & 0xFFFFFFFF) then SetPedRelationshipGroupHash(ped, want) end
    end
end

--- The group for a list of relations (per team).
local function groupOf(rels)
    local same = true
    for t = 2, #rels do if rels[t] ~= rels[1] then same = false end end
    if same then return (GROUPS[rels[1]] or GROUPS[R.DISLIKE]).hash end
    local name = 'PD_MISSION_MIX_' .. table.concat(rels, '_')
    if not mixes[name] then
        AddRelationshipGroup(name)
        mixes[name] = joaat(name)
        for t, rel in ipairs(rels) do
            both(MIX_LEVEL[rel] or 2, mixes[name], playersOf[t - 1])
            both(BOT_LEVEL[rel] or 1, mixes[name], crewOf[t - 1])
        end
    end
    return mixes[name]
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

-- Health once, by the first game to own it; the rest once by every game that comes to own it (what a game sets on a ped or
-- vehicle doesn't all go with it to the next).
local mine = {}                     -- entity -> its network id, while this game has set it up as its owner
local function setUpHere(e)
    local net = NetworkGetNetworkIdFromEntity(e)
    if mine[e] == net then return true end
    mine[e] = net
    return false
end

--- A ped with a place in a vehicle is set up once it sits there, as theirs is made in it (what it flies, whether it has a
--- place on foot to keep). Not for ever: its vehicle may be gone, or the ped out of it again.
local SEAT_WAIT = 5000
local seatSince = {}
local function seatPending(ped, d)
    if (d.vehicle or -1) < 0 or IsPedInAnyVehicle(ped, false) or Entity(ped).state.pdMissionArmed or IsPedDeadOrDying(ped, true) then
        return false
    end
    seatSince[ped] = seatSince[ped] or GetGameTimer()
    return GetGameTimer() - seatSince[ped] < SEAT_WAIT
end

local function setupPed(ped, d)
    guardPed(ped, d)
    -- Their water death: at once in deep water, unless the mission says not or it is in a boat (found 2026-12-23: Avi
    -- Schwartzman, who swims out to the boats in the Signal, drowned behind the crew).
    if d then
        local dies = not d.swims and not IsPedInAnyBoat(ped)
        SetPedDiesInWater(ped, dies)
        SetPedDiesInstantlyInWater(ped, dies)
    end
    if not d or seatPending(ped, d) or setUpHere(ped) then return end
    local diff = DIFFICULTY[M.state and M.state.difficulty or 'normal'] or 1.0
    local health = d.setup and d.setup.oneHit and 101 or math.max(101, math.floor(100 + diff * ((d.health or 200) - 100) + 0.5))
    SetEntityMaxHealth(ped, health)
    if not Entity(ped).state.pdMissionSetup then
        SetEntityHealth(ped, health)
        Entity(ped).state:set('pdMissionSetup', true, true)
    end
    local a = ACCURACY[d.accuracy or 0] or ACCURACY[0]
    local accuracy = a[1]
    if (d.accuracy or 0) ~= 5 then accuracy = math.floor((a[1] + 0.25 * a[1] * diff) * 0.8 + 0.5) end
    SetPedAccuracy(ped, math.max(0, math.min(100, accuracy)))
    SetPedCombatAbility(ped, a[2])
    if M.state and M.state.difficulty == 'easy' and not IsPedInAnyPlane(ped) then SetPedShootRate(ped, 60) end
    M.setUpPed(ped, d)
end

--- Their SET_UP_FMMC_VEH_RC, the parts that make a mission vehicle hold up: its entity health (iHealth percent of
--- 1000), strong axles, an engine that doesn't wear down, tyres that don't burst where the mission says, and no
--- explosion from heavy explosive damage at 4000 health or more.
local BARRACKS, CAB_SEATS = joaat('barracks3'), 2
local function setupVehicle(v, d)
    if not d or setUpHere(v) then return end
    -- (how many it seats: the server's bots go by it, server/bots.lua)
    if not Entity(v).state.pdSeats then
        local seats = GetVehicleMaxNumberOfPassengers(v) + 1
        -- (nobody gets on the back of a Barracks with a load there: found 2026-12-24, in Convoy three bots tried for 20 s
        -- while the driver waited for them and the attack helicopter came)
        if d.look and d.look.cargo and d.look.cargo.solid and GetEntityModel(v) == BARRACKS then seats = CAB_SEATS end
        Entity(v).state:set('pdSeats', seats, true)
    end
    local health = d.health or 1000
    SetEntityMaxHealth(v, health)
    M.dressVehicle(v, d, not Entity(v).state.pdMissionSetup)
    if not Entity(v).state.pdMissionSetup then
        SetEntityHealth(v, health)
        Entity(v).state:set('pdMissionSetup', true, true)
    end
    SetVehicleHasStrongAxles(v, true)
    SetVehicleEngineCanDegrade(v, false)
    if d.proofTyres then SetVehicleTyresCanBurst(v, false) end
    if health >= 4000 then SetVehicleExplodesOnHighExplosionDamage(v, false) end
end

--- Ours: a new mission vehicle is held where it was placed until the ground under it has loaded, then set on its
--- wheels. Their positions are the ground's own height and the server makes the car there: found 2026-11-24, the
--- Kuruma, made on the car park's top deck before this game had loaded it, sank into the floor or through it to the
--- deck below in three runs of four, and the bots stood over it trying to get in. Nil until seen, then the
--- placing, then true once settled (or once anybody is aboard, or the mission holds it itself).
--- A mission vehicle gone under water (not a boat: their submarine is one too) is lost, as their IS_VEHICLE_DRIVEABLE
--- has a sunk one: pdDrowned for server/rules.lua's entityGone, and pdSunk for the bots' brain, which takes it for
--- wrecked (found 2026-11-26: the Plane setup's Velum went into the sea off LSIA and sank, and the run went on with
--- its pilot put back into it on the sea bed over and over, eating its snacks against drowning).
local DROWN_MS = 5000
local under = {}
--- One blown up is lost too, though its engine may still read whole (found 2026-12-23: a police helicopter blown up in the
--- air, and its crew came back into the wreck for ever). Not by its health alone: the armoured Kuruma drives on at 0.
local function wrecked(v)
    if GetEntityHealth(v) <= 0 and not IsVehicleDriveable(v, false) and not Entity(v).state.pdWrecked then
        Entity(v).state:set('pdWrecked', true, true)
    end
end

local function drowned(v)
    if GetVehicleClass(v) == 14 or Entity(v).state.pdDrowned then return end
    if GetEntitySubmergedLevel(v) < 0.95 then under[v] = nil return end
    under[v] = under[v] or GetGameTimer()
    if GetGameTimer() - under[v] < DROWN_MS then return end
    Entity(v).state:set('pdSunk', true, true)
    Entity(v).state:set('pdDrowned', true, true)
end

local settling = {}
local function settle(v, d)
    local st = settling[v]
    local heldBag = Entity(v).state.pdMissionHeld       -- (frozen by the game that owned it before, perhaps)
    if st == true and not heldBag then return end
    if st == true then st = nil end
    if not st then
        local p = GetEntityCoords(v)
        local at = d and d.pos and Mission.vec(d.pos)
        if not at or #(at - p) > 5.0 then at = p - vec3(0.0, 0.0, d and d.lift or 0.0) end              -- (a retry's restart place: where it is)
        st = { at = at, h = GetEntityHeading(v), frozen = heldBag == true or nil }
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
                M.toGround(v)
            end
            FreezeEntityPosition(v, false)
        end
        if heldBag then Entity(v).state:set('pdMissionHeld', nil, true) end
        settling[v] = true
        return
    end
    RequestCollisionAtCoord(st.at.x, st.at.y, st.at.z)
    if #(GetEntityCoords(v) - st.at - vec3(0.0, 0.0, d and d.lift or 0.0)) > 0.5 then
        SetEntityCoords(v, st.at.x, st.at.y, st.at.z, false, false, false, false)
        SetEntityHeading(v, st.h)
    end
    if not st.frozen then
        FreezeEntityPosition(v, true)
        st.frozen = true
        Entity(v).state:set('pdMissionHeld', true, true)
    end
end

--- The gun a ped has from the mission: its own, or the one it was handed on a rule (client/setup.lua gunOnRule).
function M.gunOf(ped, d)
    local handed = d and d.setup and d.setup.gunOnRule
    if handed and Entity(ped).state.pdGunGiven then return handed.weapon end
    return d and d.weapon or 0
end

--- A ped that fights: its gun in its hands (the mission's `gun`; given here if the server's didn't reach it), its
--- accuracy, and after every player in range. A ped the brain has on its way somewhere (client/brain.lua) keeps
--- going, armed, and shoots from where it is (theirs: a spooked ped's goto shoots at threats on the way).
local function fight(ped, d, going)
    local weapon = M.gunOf(ped, d)
    if weapon ~= 0 then
        if not HasPedGotWeapon(ped, weapon, false) then GiveWeaponToPed(ped, weapon, 250, false, true) end
        SetCurrentPedWeapon(ped, weapon, true)
    end
    M.toCombat(ped, d)
    if not going then TaskCombatHatedTargetsAroundPed(ped, COMBAT_RANGE, 0) end
end

--- The ped's relation to each team as it stands: a "dislike" ped (theirs: leaves you alone until provoked) is an enemy
--- once the alarm has reached it (pdAggro, server/session.lua raiseAlarm). And the worst of them, by which it behaves
--- (whom it goes for is its group's to say).
local function relationsOf(info, ped)
    local out, worst = {}, R.LIKE
    local aggro = Entity(ped).state.pdAggro or Entity(ped).state.pdTalked      -- (or it ran out of patience: client/talk.lua)
    for t = 1, M.mission and M.mission.teamCount or 1 do
        local rel = info.relation and info.relation[t] or R.DISLIKE
        if rel == R.DISLIKE and aggro then rel = R.HATE end
        out[t] = rel
        if rel == R.HATE then worst = R.HATE elseif rel == R.DISLIKE and worst ~= R.HATE then worst = R.DISLIKE end
    end
    return out, worst
end

--- Is this mission ped an enemy of this team?
function M.hostileTo(ped, team)
    local info = Entity(ped).state.pdMission
    return info ~= nil and info.kind == 'peds' and relationsOf(info, ped)[(team or 0) + 1] == R.HATE
end

--- Is this mission ped an enemy of a team the run's bots play (client/bots.lua)?
function M.hostileToBots(ped)
    local info = Entity(ped).state.pdMission
    if not info or info.kind ~= 'peds' then return false end
    local rels = relationsOf(info, ped)
    for _, b in pairs(M.state and M.state.bots or {}) do
        if rels[(b.team or 0) + 1] == R.HATE then return true end
    end
    return false
end

local UNARMED = joaat('WEAPON_UNARMED')

--- A ped the alarm turned against the crew with no gun of its own (the Fleeca tellers and customers, whom crowd
--- control holds): theirs don't take on armed robbers with their fists, they cower where they are. (Found the
--- hard way: fighting to the end, three of them punched the driller to death at the deposit box.)
local function cowers(ped, info, d)
    for t = 1, M.mission and M.mission.teamCount or 1 do
        if (info.relation and info.relation[t] or R.DISLIKE) ~= R.DISLIKE then return false end
    end
    local weapon = M.gunOf(ped, d)
    return (weapon == 0 or weapon == UNARMED)
end

local fledDrop = {}

local function behave(ped, info, collector)
    local rels, rel = relationsOf(info, ped)
    local group = groupOf(rels)
    local d = M.mission and M.mission.peds[(info.i or 0) + 1]
    local scared = rel == R.HATE and cowers(ped, info, d)
    local going = M.brainGoing and M.brainGoing(ped) or false
    local aware = rel ~= R.HATE or M.aware(ped)
    -- Near a drop-off it runs, once it would fight or while it goes somewhere (their CHECK_FOR_DROP_OFF_FLEE).
    local drop = not collector and rel ~= R.LIKE and (going or M.aware(ped)) and Entity(ped).state.pdDropFlee or nil
    going = going or M.flyingRoute(ped, d)
    local key = ('%s:%s:%s:%s:%d:%s:%s'):format(tostring(group), tostring(collector), tostring(scared), tostring(going), M.gunOf(ped, d), tostring(aware),
                                               tostring(drop ~= nil))
    if applied[ped] == key or d and d.brain and d.brain.rope and M.roping(ped) then return end
    applied[ped] = key
    SetPedRelationshipGroupHash(ped, group)
    if drop then
        SetBlockingOfNonTemporaryEvents(ped, true)
        SetPedCombatAttributes(ped, 5, false)          -- CA_ALWAYS_FIGHT
        SetPedCombatAttributes(ped, 17, true)          -- CA_ALWAYS_FLEE
        SetPedFleeAttributes(ped, 1024, true)          -- FA_DISABLE_COWER
        SetPedFleeAttributes(ped, 32768, false)        -- FA_COWER_INSTEAD_OF_FLEE
        TaskSmartFleeCoord(ped, drop[1] + 0.0, drop[2] + 0.0, drop[3] + 0.0, 5000.0, -1, false, false)
        fledDrop[ped] = true
        return
    elseif fledDrop[ped] then
        fledDrop[ped] = nil
        SetPedCombatAttributes(ped, 17, false)
        SetPedCombatAttributes(ped, 5, true)
    end
    if scared then
        SetPedFleeAttributes(ped, 0, false)            -- stays in the bank, where crowd control wants them
        SetBlockingOfNonTemporaryEvents(ped, true)
        TaskCower(ped, -1)
        SetPedKeepTask(ped, true)
    elseif rel == R.HATE and not aware then
        -- (it keeps its post until it notices someone, as theirs: GTA's own senses, client/setup.lua)
        if not going then SetBlockingOfNonTemporaryEvents(ped, false) end
    elseif rel == R.HATE then
        fight(ped, d, going)
    elseif rel == R.LIKE then
        SetBlockingOfNonTemporaryEvents(ped, true)     -- a friend on the job doesn't run off when shots go off
        SetPedFleeAttributes(ped, 0, false)
        SetPedKeepTask(ped, true)
    end
end

--- The rest of their PROCESS_PED_GROUPING as one joins: its post is dropped, armed (or told to) it goes about ready to
--- fight, and it doesn't leave a car by itself or fall over at a knock.
local TELEPORT_TO_CAR = 268         -- PCF_TeleportToLeaderVehicle
local followers = {}                -- ped -> its file, while it follows this game's player
local function joined(ped, d, w)
    local armed = GetBestPedWeapon(ped, false) ~= joaat('WEAPON_UNARMED')
    RemovePedDefensiveArea(ped, true)
    if not armed then SetBlockingOfNonTemporaryEvents(ped, true) end
    if armed or w.ready then SetPedUsingActionMode(ped, true, -1, 'DEFAULT_ACTION') end
    if not IsPedInAnyVehicle(ped, false) then ClearPedTasks(ped) end
    SetPedCombatAttributes(ped, 3, false)                      -- CA_LEAVE_VEHICLES
    SetPedConfigFlag(ped, TELEPORT_TO_CAR, true)
    if not (d and d.setup and d.setup.noRagdoll) then SetRagdollBlockingFlags(ped, 1 | 16) end      -- RBF_BULLET_IMPACT, RBF_PLAYER_IMPACT
end

-- Theirs every frame for a ped with the player (PROCESS_PED_BODY_EVERY_FRAME): it takes cover when they stop, is ready to
-- fight when they are, runs for their car while it has a seat, and one that walks beside them only walks.
CreateThread(function()
    local alert = false
    while true do
        if next(followers) then
            local me = PlayerPedId()
            local aware = IsPlayerBattleAware(PlayerId())
            aware = aware == true or aware == 1
            local car = GetVehiclePedIsIn(me, false)
            for ped, d in pairs(followers) do
                if not DoesEntityExist(ped) or not IsPedInGroup(ped) then
                    followers[ped] = nil
                elseif NetworkHasControlOfEntity(ped) then
                    local w, walks = d.walks or {}, d.brain and d.brain.walk
                    SetPedResetFlag(ped, 358, true)            -- PRF_IfLeaderStopsSeekCover
                    if aware ~= alert and not w.ready then SetPedUsingActionMode(ped, aware, -1, 'DEFAULT_ACTION') end
                    if car ~= 0 then
                        if (not walks or IsPedInCombat(me, 0)) and AreAnyVehicleSeatsFree(car) then SetPedMinMoveBlendRatio(ped, 2.0) end
                    elseif w.beside and walks then
                        SetPedMaxMoveBlendRatio(ped, 1.0)
                    end
                end
            end
            alert = aware
            Wait(0)
        else
            alert = false
            Wait(500)
        end
    end
end)

local joinedTo = {}                 -- ped -> the leader it was made ready to follow

--- leader: the ped it follows (the local player, or a bot this client owns: client/bots.lua), or nil.
local function follow(ped, leader, d)
    local group = GetPedGroupIndex(leader or PlayerPedId())
    if leader and leader ~= PlayerPedId() and not DoesGroupExist(group) then
        group = CreateGroup(0)                         -- a bot leads a group of its own
        SetPedAsGroupLeader(leader, group)
    end
    if leader then
        if not IsPedGroupMember(ped, group) then
            SetPedAsGroupMember(ped, group)
            SetPedNeverLeavesGroup(ped, true)
            if leader == PlayerPedId() then followers[ped] = d or {} end
            SetGroupSeparationRange(group, 999.0)
            SetPedCanTeleportToGroupLeader(ped, group, true)
            -- (how near it keeps, their GROUP_FOLLOW: beside its leader, with the seat next to them, or behind)
            local w = d and d.walks or {}
            if w.beside then
                SetGroupFormation(group, 3)                    -- FORMATION_LINE_ABREAST
                SetPedGroupMemberPassengerIndex(ped, 0)
            end
            SetGroupFormationSpacing(group, (w.spacing or (w.beside and 2.5 or 6.0)) + 0.0, -1.0, -1.0)
            if w.seat then SetPedGroupMemberPassengerIndex(ped, w.seat) end
            -- (once for each leader: 2026-12-24: done again each pass while the game wouldn't take it into the group, it
            -- cleared its walk to its leader every half second)
            if joinedTo[ped] ~= leader then
                joinedTo[ped] = leader
                joined(ped, d, w)
            end
        end
    else
        joinedTo[ped] = nil
        if IsPedInGroup(ped) then                      -- (the player's, or the group of a bot that delivered it)
            RemovePedFromGroup(ped)
        end
    end
end

--- A ped following a bot keeps up with it: the game's group follow doesn't bring a group member out of a car after
--- a leader that isn't a player (found 2026-11-22: a bots' run, Lester stayed in the car at the bank while his
--- collector stood on the drop-off for 22 minutes), and can leave it standing out of reach.
--- A ped a bot is bringing, with no player within WARD_FAR of it: only players can hurt it. There the bots looking
--- after it stand frozen (client/bots.lua's off-screen hold) and can't fight for it, while the mission's enemies about
--- it still fight; their fights there are Auto's to simulate. Found 2026-11-26: a NOOSE of the yard's first wave, never
--- killed and never cleaned up, followed the fight to the prison gate and shot the finale's Rashkovsky dead there,
--- the watcher's camera 650 m off at Sandy Shores. Back as their file has it (guardPed) once a player is near.
local WARD_FAR = 250.0
--- So is a friend a run with bots has still to collect, wherever the players are (2026-12-23: Avi Schwartzman, waiting
--- on his island, stood in the line of fire of a cop shooting at the bot beside him, three times). A run without bots
--- is as theirs: he can be hit.
local warded = {}
local SOFT_MS = 6000
local softUntil, softened = {}, {}                      -- ped -> until when no fall hurts it; whether that is set
local function ward(ped, leader, d)
    local p = GetEntityCoords(ped)
    local bots = leader ~= nil and leader ~= PlayerPedId()
    if not leader and next(M.state and M.state.bots or {}) then
        bots = d ~= nil and #(d.relation or {}) > 0
        for _, rel in ipairs(d and d.relation or {}) do bots = bots and rel == R.LIKE end
    end
    local far = bots and (not leader or #(GetFinalRenderedCamCoord() - p) > WARD_FAR)
    if far and leader then
        for _, player in ipairs(GetActivePlayers()) do
            local pp = GetPlayerPed(player)
            if pp ~= 0 and #(GetEntityCoords(pp) - p) < WARD_FAR then far = false break end
        end
    end
    -- (nor by a fall: with no ground loaded about it, it drops through as it gets out; found 2026-12-23, Avi Schwartzman
    -- died of one at the landing by Paleto Bay, out of the camera's sight. A while longer, for the ground to come in.)
    if leader ~= nil and leader ~= PlayerPedId() and (far or not HasCollisionLoadedAroundEntity(ped)) then
        softUntil[ped] = GetGameTimer() + SOFT_MS
    end
    local soft = GetGameTimer() < (softUntil[ped] or 0)
    if soft ~= softened[ped] then
        SetEntityInvincible(ped, soft)
        softened[ped] = soft
    end
    -- (the mission's own such protection is off while the ped is in a vehicle, as theirs)
    local only = far or d ~= nil and d.playerDamageOnly == true and not IsPedInAnyVehicle(ped, false)
    if only == warded[ped] then return end             -- (nil: this game has just come to own it)
    SetEntityOnlyDamagedByPlayer(ped, only)
    warded[ped] = only
end

local catching = {}
local boarding = {}                 -- ped -> { veh, tries }: its tries to get into its leader's vehicle
local stillSince = {}               -- ped -> since when it has stood still away from its leader
local putFrozen = {}                -- ped -> true while held where it was put, its ground not loaded yet
local FAR_CAM = 200.0               -- this far from the camera, out of sight, no path is loaded for a ped to walk
local STILL_PUT_MS = 8000

--- The dry ground nearest a boat, or nil (out at sea).
local function shoreBy(boat)
    local p = GetEntityCoords(boat)
    for d = 5.0, 25.0, 2.5 do
        for k = 0, 11 do
            local a = k * math.pi / 6.0
            local x, y = p.x + math.cos(a) * d, p.y + math.sin(a) * d
            local found, z = GetGroundZFor_3dCoord(x, y, p.z + 5.0, false)
            if found and math.abs(z - p.z) < 4.0 then
                local wet, level = GetWaterHeight(x, y, z + 1.0)
                if not wet or level < z then return vec3(x, y, z) end
            end
        end
    end
end

--- Got out of a boat, it stands in it, and the sides are too high for it to walk out over (found 2026-12-24: Avi
--- Schwartzman walked at the side of the police boat run ashore by Paleto Bay for the rest of the Signal's clock, twice,
--- the crew waiting for him in their car): put on the shore beside it, once its leader has gone from it.
local BOAT_MS = 4000
local inBoat = {}                   -- ped -> since when
local function outOfBoat(ped, leader)
    if IsPedInAnyVehicle(ped, true) or not IsPedOnVehicle(ped) then inBoat[ped] = nil return end
    inBoat[ped] = inBoat[ped] or GetGameTimer()
    if GetGameTimer() - inBoat[ped] < BOAT_MS then return end
    for _, v in ipairs(GetGamePool('CVehicle')) do
        if GetVehicleClass(v) == 14 and IsPedOnSpecificVehicle(ped, v) then
            local at = not IsPedInVehicle(leader, v, true) and not IsPedOnSpecificVehicle(leader, v) and shoreBy(v)
            if at then
                SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
                inBoat[ped], catching[ped] = nil, nil
            end
            return
        end
    end
end

local function keepUp(ped, leader)
    -- (put at its leader's side out of sight: held there until the ground around it has loaded, or it is near)
    if (putFrozen[ped] or Entity(ped).state.pdPutFrozen) and (HasCollisionLoadedAroundEntity(ped) or #(GetFinalRenderedCamCoord() - GetEntityCoords(ped)) < FAR_CAM) then
        FreezeEntityPosition(ped, false)
        putFrozen[ped] = nil
        Entity(ped).state:set('pdPutFrozen', nil, true)
    end
    if GetEntitySpeed(ped) >= 0.5 then stillSince[ped] = nil end
    if not leader or leader == PlayerPedId() then return end
    outOfBoat(ped, leader)
    if (catching[ped] or 0) > GetGameTimer() then return end
    local lv, pv = GetVehiclePedIsIn(leader, false), GetVehiclePedIsIn(ped, false)
    if pv ~= 0 and pv == lv then boarding[ped] = nil end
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
        -- (each try that got it nowhere goes for the next door; the third warps it in as it gets there, the fifth puts
        -- it in: found 2026-11-26, the Prison Break finale's Rashkovsky stood 3 m from the crew car's nearest door,
        -- which was against the prison's wall, for four minutes, and the car waited for him)
        local b = boarding[ped]
        if not b or b.veh ~= lv then
            b = { veh = lv, tries = 0 }
            boarding[ped] = b
        end
        b.tries = b.tries + 1
        local p, free = GetEntityCoords(ped), {}
        for seat = 0, GetVehicleMaxNumberOfPassengers(lv) - 1 do
            if IsVehicleSeatFree(lv, seat) then
                free[#free + 1] = { seat = seat, d = #(GetEntryPositionOfDoor(lv, seat + 1) - p) }
            end
        end
        table.sort(free, function(x, y) return x.d < y.d end)
        if #free > 0 then
            if b.tries >= 5 then
                SetPedIntoVehicle(ped, lv, free[1].seat)
            else
                local pick = free[(b.tries - 1) % #free + 1].seat
                TaskEnterVehicle(ped, lv, 10000, pick, 2.0, b.tries >= 3 and 16 or 1, 0)
            end
        end
        catching[ped] = GetGameTimer() + 8000
    elseif pv == 0 and #(GetEntityCoords(ped) - GetEntityCoords(leader)) > 4.0 and GetEntitySpeed(ped) < 0.5 then
        -- (or its leader sits in a vehicle further off than it is sent to board from, above: found 2026-12-24, the
        -- Signal's crew sat in their car for the rest of the clock, waiting for Avi Schwartzman 135 m behind them)
        -- Out of sight and far from the camera, where no path is loaded for it to walk, it is put at its leader's side
        -- after STILL_PUT_MS still, as the bots themselves travel off-screen (client/bots.lua). Found 2026-11-26: the
        -- finale's Rashkovsky stood at the prison's inner gate, his walk to his collector running with no way to walk
        -- it, 66 m behind the two bots waiting for him at the gate, the watcher's camera at Sandy Shores; and Auto
        -- wouldn't bring him with a NOOSE still alive 52 m off.
        stillSince[ped] = stillSince[ped] or GetGameTimer()
        local cam = GetFinalRenderedCamCoord()
        local far = #(cam - GetEntityCoords(ped)) > FAR_CAM and #(cam - GetEntityCoords(leader)) > FAR_CAM
            and IsEntityOnScreen(ped) ~= 1
        local put = far and GetGameTimer() - stillSince[ped] > STILL_PUT_MS
        if put and lv ~= 0 then
            -- (into its seat: put down beside the car, it fell through ground not loaded yet)
            for seat = 0, GetVehicleMaxNumberOfPassengers(lv) - 1 do
                if IsVehicleSeatFree(lv, seat) then SetPedIntoVehicle(ped, lv, seat) break end
            end
            stillSince[ped] = nil
        elseif put then
            local at = GetOffsetFromEntityInWorldCoords(leader, 1.0, -1.5, 0.0)
            SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
            if not HasCollisionLoadedAroundEntity(ped) then
                FreezeEntityPosition(ped, true)
                putFrozen[ped] = true
                Entity(ped).state:set('pdPutFrozen', true, true)
            end
            stillSince[ped] = nil
        else
            TaskGoToEntity(ped, lv ~= 0 and lv or leader, -1, lv ~= 0 and 4.0 or 1.5, 2.0, 1073741824.0, 0)
        end
        catching[ped] = GetGameTimer() + 3000
    end
end

local seated = {}                   -- ped -> put in its vehicle once (it may get out later by itself)

--- A ped the mission places in a vehicle (their iVehicle / iVehicleSeat) is put there once, by whoever owns it.
local function seat(ped, i)
    local d = M.mission and M.mission.peds[i + 1]
    if seated[ped] or not d or (d.vehicle or -1) < 0 then return end
    -- (once for the ped, whoever owned it then: it may have got out since)
    if Entity(ped).state.pdSeated or IsPedDeadOrDying(ped, true) then seated[ped] = true return end
    local v = M.entity('vehicles', d.vehicle)
    if not v then return end
    -- (put in until it is seen in it)
    local own = Entity(ped).state.pdSeat or d.seat or -1           -- (another than its own as it came back: server/waves.lua)
    if IsPedInVehicle(ped, v, false) or not IsVehicleSeatFree(v, own) then
        seated[ped] = true
        Entity(ped).state:set('pdSeated', true, true)
    else
        SetPedIntoVehicle(ped, v, own)
    end
end

--- A stand-in until mission pilots fly: a helicopter the mission places in the air stays there, rotors turning
--- (the Fleeca finale's Cargobob, which their pilot holds over the road).
local function hover(v, i)
    local d = M.mission and M.mission.vehicles[i + 1]
    if not d or d.type ~= 'heli' or Entity(v).state.pdMissionFlying then return end
    -- The crew at its controls: it is theirs to fly.
    if M.crewPed(GetPedInVehicleSeat(v, -1)) then
        if Entity(v).state.pdMissionHover then FreezeEntityPosition(v, false) end
        Entity(v).state:set('pdMissionFlying', true, true)
        return
    end
    if Entity(v).state.pdMissionHover then return end
    -- (only once the ground there has loaded: found 2026-11-24, the Bus setup's escort, made on its pad while the
    -- player was 1.7 km off, found no ground under it, was held for good and never took off after the bus)
    -- (one that comes back is made in the air: server/waves.lua)
    local up = Entity(v).state.pdAirborne == true
    if not up and not HasCollisionLoadedAroundEntity(v) then return end
    -- (from a metre up: from its own height a pad or a dock right under it isn't found)
    local found, ground = GetGroundZFor_3dCoord(d.pos[1] + 0.0, d.pos[2] + 0.0, d.pos[3] + 1.0, false)
    if not up and IsVehicleOnAllWheels(v) then return end
    if not up and found and d.pos[3] - ground < 5.0 then return end       -- placed on the ground: nothing to hold up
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
--- A vehicle a player drives now is theirs to move: parked by a bot (client/flight.lua), or held off-screen for one
--- (client/bots.lua grounded) by a game that may not have it any more.
function M.freeForPlayer(v)
    M.unpark(v)
    local bag = Entity(v).state
    if bag.pdBotGhost then
        SetEntityCollision(v, true, true)
        bag:set('pdBotGhost', nil, true)
    end
    if bag.pdBotHeld then
        FreezeEntityPosition(v, false)
        bag:set('pdBotHeld', nil, true)
    end
end

-- The crew's stand-in cars are no mission vehicle (the loop below goes through those): the local player's own is looked at.
CreateThread(function()
    while true do
        Wait(500)
        local v = M.state and GetVehiclePedIsIn(PlayerPedId(), false) or 0
        if v ~= 0 and GetPedInVehicleSeat(v, -1) == PlayerPedId() and NetworkHasControlOfEntity(v) then M.freeForPlayer(v) end
    end
end)

--- One that notices for itself (client/spook.lua).
local function watches(i)
    local a = M.mission and M.mission.peds[i + 1].aggro
    return a ~= nil and M.aggroOn(a, M.state.team)
end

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
        groupPlayers(s and s.phase == 'running' and s or nil)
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
                        and not Entity(ped).state.pdAggro and not M.crowdHolds(tonumber(idx)) and not watches(tonumber(idx)) and GetGameTimer() - (provokeSent[idx] or 0) > 1000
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
                    local crowd = M.crowdHolds(i)              -- (a hostage: client/crowd.lua)
                    local leader = collector == me and PlayerPedId() or nil
                    if type(collector) == 'number' and collector < 0 and M.botPed then
                        local bot = M.botPed(collector)
                        if bot and NetworkHasControlOfEntity(bot) then leader = bot end
                    end
                    if leader and not NetworkHasControlOfEntity(ped) then
                        NetworkRequestControlOfEntity(ped)
                    end
                    if NetworkHasControlOfEntity(ped) then
                        -- (told to the server, which may never have read its health: server/rules.lua entityGone)
                        if GetEntityHealth(ped) <= 0 and not Entity(ped).state.pdDead then
                            Entity(ped).state:set('pdDead', true, true)
                        end
                        if s.holding then                      -- (nobody acts before the run does: theirs aren't told anything until then)
                            seat(ped, i)
                            if not crowd then setupPed(ped, M.mission and M.mission.peds[i + 1]) end
                            SetBlockingOfNonTemporaryEvents(ped, true)
                        elseif not crowd then
                            seat(ped, i)
                            setupPed(ped, M.mission and M.mission.peds[i + 1])
                            M.tendPed(ped, M.mission and M.mission.peds[i + 1])
                            if not M.animBreaking[ped] then behave(ped, info, collector) end
                            M.animate(ped, M.mission and M.mission.peds[i + 1])
                            follow(ped, leader, M.mission and M.mission.peds[i + 1])
                            keepUp(ped, leader)
                            ward(ped, leader, M.mission and M.mission.peds[i + 1])
                        end
                    else
                        applied[ped], mine[ped], guarded[ped], warded[ped], softened[ped], joinedTo[ped] = nil, nil, nil, nil, nil, nil
                    end
                end
            end
            for idx in pairs(s.net.vehicles) do
                local v = M.entity('vehicles', tonumber(idx))
                if v and NetworkHasControlOfEntity(v) then
                    local d = M.mission and M.mission.vehicles[tonumber(idx) + 1]
                    settle(v, d)
                    setupVehicle(v, d)
                    if d then M.tendVehicle(v, d, tonumber(idx)) end
                    hover(v, tonumber(idx))
                    drowned(v)
                    wrecked(v)
                    -- (a plane a bot parked, flown by a player now: theirs to move; client/flight.lua M.park)
                    local driver = GetPedInVehicleSeat(v, -1)
                    if driver ~= 0 and IsPedAPlayer(driver) then M.freeForPlayer(v) end
                elseif v then
                    mine[v] = nil
                    -- (lost while held: whoever has it now lets it go, and may drive it off before it comes back here)
                    if settling[v] ~= true then settling[v] = nil end
                end
            end
            Wait(500)
        else
            for ped in pairs(putFrozen) do
                if DoesEntityExist(ped) then FreezeEntityPosition(ped, false) end
            end
            applied, seated, settling, under, stillSince, putFrozen, warded = {}, {}, {}, {}, {}, {}, {}
            mine, guarded, softUntil, softened = {}, {}, {}, {}
            seatSince = {}
            M.clearSetup()
            Wait(1000)
        end
    end
end)

-- ---- let go (server/session.lua release) -------------------------------------------------------------------------

--- Their CLEANUP_PED_EARLY on what is no longer the mission's: it runs off if it was running or is told to, fights on
--- otherwise, and takes notice of the world again.
AddStateBagChangeHandler('pdMissionReleased', '', function(bag, _, how)
    if not how then return end
    local ped = GetEntityFromStateBagName(bag)
    if ped == 0 or not IsEntityAPed(ped) or not NetworkHasControlOfEntity(ped) or IsPedDeadOrDying(ped, true) then return end
    local veh = GetVehiclePedIsIn(ped, false)
    local model = veh ~= 0 and GetEntityModel(veh)
    local flies = model and (IsThisModelAHeli(model) or IsThisModelAPlane(model))
    if how == 'flee' or IsPedFleeing(ped) then
        SetPedCombatAttributes(ped, 5, false)                   -- CA_ALWAYS_FIGHT
        SetPedCombatAttributes(ped, 58, false)                  -- CA_DISABLE_FLEE_FROM_COMBAT
        SetPedCombatAttributes(ped, 17, true)                   -- CA_ALWAYS_FLEE
        SetPedCombatAttributes(ped, 6, true)                    -- CA_FLEE_WHILST_IN_VEHICLE
        SetPedFleeAttributes(ped, 512, false)                   -- FA_NEVER_FLEE
        SetPedFleeAttributes(ped, 32768, false)                 -- FA_COWER_INSTEAD_OF_FLEE
        SetPedFleeAttributes(ped, 1024, true)                   -- FA_DISABLE_COWER
        if flies then
            ClearPedTasks(ped)
            SetBlockingOfNonTemporaryEvents(ped, true)
            local f, p = GetEntityForwardVector(ped), GetEntityCoords(ped)
            TaskSmartFleeCoord(ped, p.x - f.x * 98.0, p.y - f.y * 98.0, p.z - 19.6, 10000.0, 999999, false, false)
        end
    else
        local info = Entity(ped).state.pdMission
        local d = info and M.mission and M.mission.peds[(info.i or 0) + 1]
        if not (d and d.brain and d.brain.flee) then
            SetPedCombatAttributes(ped, 58, true)
            SetPedFleeAttributes(ped, 512, true)
            SetPedFleeAttributes(ped, 1024, true)
        end
    end
    if not flies then SetBlockingOfNonTemporaryEvents(ped, false) end
end)
