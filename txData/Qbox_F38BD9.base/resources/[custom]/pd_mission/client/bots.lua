-- Bots' bodies (the brain is server/bots.lua). On every member's client: the crew's relationship group and a blue
-- blip for each bot. On the client that owns a bot's ped (natives that change a ped only stick there; the server
-- names a host, state bag pdBotHost, whose client asks for control when nobody has it): its look, its combat
-- settings, and its intent (state bag pdBotIntent, numbered) turned into GTA tasks, kept up four times a second:
--   - re-issued when the intent changes, when the ped is stuck, or when this client has just taken it over;
--   - a fight with what threatens the crew whenever the intent allows (passengers shoot from the car);
--   - a catch-up for a bot left far behind the player it goes with, done where nobody can see it.

local CREW = joaat('PD_MISSION_CREW')        -- (made in client/peds.lua, with the groups per team)
local LAW = { joaat('COP'), joaat('ARMY'), joaat('SECURITY_GUARD') }
-- The mission's ped groups (client/peds.lua): friends and enemies take the crew as they take the players. The
-- wary ones ("dislike": the Kuruma's gang, the bank staff) respect it: GTA has them fight a disliked NPC that walks
-- in armed (found 2026-11-21: the gang shot the bot three times over at the garage). Once the alarm is up
-- client/peds.lua moves them into the hate group.
for name, level in pairs({ PD_MISSION_LIKE = 1, PD_MISSION_DISLIKE = 1, PD_MISSION_HATE = 5 }) do
    SetRelationshipBetweenGroups(level, joaat(name), CREW)
    SetRelationshipBetweenGroups(level, CREW, joaat(name))
end

local TICK_MS = 250
-- (a player's aim, with aim assist, at the 60-75 m bots fight from: found 2026-11-22, at 55 three bots took minutes
-- over each of the Plane setup's Vagos)
local ACCURACY = { easy = 65, normal = 75, hard = 85 }
local RIFLE, SMG = joaat('WEAPON_CARBINERIFLE'), joaat('WEAPON_SMG')
local LAW_TYPES = { [6] = true, [27] = true, [29] = true }
local THREAT_RANGE = 60.0
local CATCH_UP = 150.0                  -- further than this from the player it goes with, out of sight: brought along
local CHUTE_OPEN_AT = 150.0              -- a bot still falling this near the ground opens its parachute
local CHUTE_TASK_ABOVE = 40.0            -- a bot with a parachute this far up, not under one, is put to it
local PARACHUTE = joaat('GADGET_PARACHUTE')
local SWITCHED_OFF = 2097152             -- DF_UseSwitchedOffNodes (their commands_vehicle.sch; 512, taken for it until
                                         -- 2026-12-24, is DF_DriveIntoOncomingTraffic)
local STYLE_ROAD = 787004 | SWITCHED_OFF -- 787004: tested on the Fleeca getaway, through the jam before the tunnel
local STYLE_TRAFFIC = 787004            -- by the roads with traffic only
local STYLE_DIRECT = 16777276           -- the last stretch: straight at it (DF_ForceStraightLine and the steer-arounds)
local SPEED_ROAD = 32.0
local SPEED_LONG = 42.0                -- the long way round to an area, against a clock (Weed: 11 km in 480 s)
local SPEED_TRAIL = 25.0               -- on a track off the paved roads
local MASK = { drawable = 37, texture = 0 }
local DRILL = { dict = 'anim@heists@fleeca_bank@drilling', clips = { 'drill_straight_idle', 'drill_straight_start', 'drill_straight_fail' },
                model = joaat('hei_prop_heist_drill') }
local FIRING_SINGLE = joaat('FIRING_PATTERN_SINGLE_SHOT')

local st = {}                           -- ped -> what this client has done with it while owning it
local walked = {}                       -- ped -> { to, best, at }: its walk's progress, kept across new intents
local circling = {}                     -- vehicle -> { to, best, at }: its drive's progress, kept likewise
local roadAt = {}                       -- ped -> when the road near it was last looked for
local ROUND_NEAR, ROUND_MS = 150.0, 60000
local INDOORS_NEAR, INDOORS_MS = 20.0, 6000
local NO_ROAD = 200.0                       -- no road this near: no car is made for it there (server/bots.lua crewCar)
local wedged = {}                       -- vehicle -> { from, n }: back-offs that got it nowhere, kept likewise
local grounded                          -- (below)
local kit, fallBack                     -- (below)

--- Where no player sees the bot (a dev watcher of a bots-alone run is no player: client/watch.lua), so it may be
--- put somewhere instead of walked or driven there.
local WET_PUT_IN_MS = 45000         -- in the water this long on its way to a vehicle: put in it
local ENTER_STUCK_MS = 20000        -- close to a vehicle and not in it this long, unseen: put in (A.enter)
local SEEN_NEAR, SEEN_FAR = 25.0, 150.0      -- another player this near sees it; up to the other, with a clear line to it
local function unseen(ped)
    if M.state and M.state.watch then return true end
    if IsEntityOnScreen(ped) then return false end
    local p = GetEntityCoords(ped)
    for src in pairs(M.state and M.state.crew or {}) do
        local pl = GetPlayerFromServerId(tonumber(src))
        if pl ~= -1 and pl ~= PlayerId() then
            local other = GetPlayerPed(pl)
            local d = #(GetEntityCoords(other) - p)
            if d < SEEN_NEAR or d < SEEN_FAR and HasEntityClearLosToEntity(other, ped, 17) then return false end
        end
    end
    return true
end
M.botUnseen = unseen                    -- (client/wayout.lua)
local blips = {}                        -- bot id -> blip
local dressed = {}                      -- ped -> the look applied

local function now() return GetGameTimer() end
local function vec(t) return vector3(t[1] + 0.0, t[2] + 0.0, t[3] + 0.0) end
local function flat(a, b) return #(vector2(a.x, a.y) - vector2(b.x, b.y)) end

local function entityOf(net)
    if not net or not NetworkDoesNetworkIdExist(net) then return nil end
    local e = NetworkGetEntityFromNetworkId(net)
    return e ~= 0 and DoesEntityExist(e) and e or nil
end

--- Does the ground run on from one place to the other: no wall or roof's edge on the way, only slopes?
local function slopes(from, to)
    local d = #(vector2(to.x, to.y) - vector2(from.x, from.y))
    local top, last = math.max(from.z, to.z) + 3.0, nil
    for k = 0, math.floor(d / 2.0) do
        local f = k * 2.0 / d
        local ok, z = GetGroundZFor_3dCoord(from.x + (to.x - from.x) * f, from.y + (to.y - from.y) * f, top, false)
        if not ok or last and math.abs(z - last) > 2.0 then return false end
        last = z
    end
    return last ~= nil and math.abs(last - to.z) < 3.0
end

--- The floor at a place: the one just under it first (indoors, underground), else from well above.
local function ground(p)
    local near, nz = GetGroundZFor_3dCoord(p.x + 0.0, p.y + 0.0, p.z + 1.5, false)
    if near and p.z - nz < 6.0 then return nz end
    local found, z = GetGroundZFor_3dCoord(p.x + 0.0, p.y + 0.0, p.z + 50.0, false)
    return found and z or p.z
end

--- A boat or jet ski: what keeps bots out of the water doesn't go for it.
local function isBoat(veh) return veh ~= 0 and GetVehicleClass(veh) == 14 end

--- How near its target a boat's way over the water has to end: well inside the radius it stops within.
local function boatReach(it) return math.max(it.radius or 4.0, 6.0) * 0.9 end

local function playerAboard(veh)
    for s = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        local o = GetPedInVehicleSeat(veh, s)
        if o ~= 0 and IsPedAPlayer(o) then return true end
    end
    return false
end
M.playerAboard = playerAboard

local function loadDict(dict)
    if HasAnimDictLoaded(dict) then return true end
    RequestAnimDict(dict)
    local t = now()
    while not HasAnimDictLoaded(dict) and now() - t < 2000 do Wait(0) end
    return HasAnimDictLoaded(dict)
end

-- ---- set up and dressed -----------------------------------------------------------------------------------------

local ARMOUR_AFTER_MS = 8000
local BOT_HEALTH = 400

local function setup(ped, bag)
    SetPedRelationshipGroupHash(ped, M.crewGroup(bag.team))
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedKeepTask(ped, true)
    SetPedFleeAttributes(ped, 0, false)
    SetPedCombatAttributes(ped, 0, true)           -- takes cover
    SetPedCombatAttributes(ped, 1, true)           -- uses vehicles
    SetPedCombatAttributes(ped, 2, true)           -- shoots from vehicles
    SetPedCombatAttributes(ped, 3, false)          -- (LEAVES_VEHICLES, below) never gets out of the car to fight (the getaway goes on)
    SetPedCombatAttributes(ped, 5, true)
    SetPedCombatAttributes(ped, 46, true)          -- fights to the end
    SetPedCombatAbility(ped, 2)                    -- professional
    -- From cover at range, not advancing on them (found 2026-11-22: offensive at medium range, three bots walked into
    -- the Plane setup's fifty Vagos and were dead within two minutes)
    SetPedCombatMovement(ped, 1)                   -- defensive
    SetPedCombatRange(ped, 2)                      -- far
    SetPedCombatAttributes(ped, 12, true)          -- CA_BLIND_FIRE_IN_COVER
    SetPedCombatAttributes(ped, 34, true)          -- CA_CAN_USE_PEEKING_VARIATIONS
    SetPedCombatAttributes(ped, 44, true)          -- CA_SWITCH_TO_DEFENSIVE_IF_IN_COVER
    SetPedCombatAttributes(ped, 50, false)         -- CA_CAN_CHARGE (their names: commands_ped.sch COMBAT_ATTRIBUTE)
    -- Ours, 2026-11-26 (Joe: bots that fight smart, from cover; the Prison Break finale's NOOSE yard killed all three
    -- bots-alone runs): no leaving cover to advance, flank or chase, the gun kept up when hit, the best gun out.
    SetPedCombatAttributes(ped, 21, false)         -- CA_CAN_CHASE_TARGET_ON_FOOT
    SetPedCombatAttributes(ped, 26, true)          -- CA_DISABLE_ENTRY_REACTIONS
    SetPedCombatAttributes(ped, 28, false)         -- CA_CAN_USE_FRUSTRATED_ADVANCE
    SetPedCombatAttributes(ped, 29, true)          -- CA_MOVE_TO_LOCATION_BEFORE_COVER_SEARCH (falling back: below)
    SetPedCombatAttributes(ped, 31, true)          -- CA_MAINTAIN_MIN_DISTANCE_TO_TARGET
    SetPedCombatAttributes(ped, 38, true)          -- CA_DISABLE_BULLET_REACTIONS
    SetPedCombatAttributes(ped, 42, false)         -- CA_CAN_FLANK
    SetPedCombatAttributes(ped, 43, false)         -- CA_SWITCH_TO_ADVANCE_IF_CANT_FIND_COVER
    SetPedCombatAttributes(ped, 54, true)          -- CA_ALWAYS_EQUIP_BEST_WEAPON
    -- Not knocked down by bullets, blows or bumps (found 2026-11-26: bots ragdolled under fire for 10 s and more, shot
    -- on the ground); a fall, a blast, fire or a car still does (RAGDOLL_BLOCKING_FLAGS: bullet 1, player impact 16,
    -- melee 128, rubber bullet 256, water jet 1024, the bumps 8192 16384 32768).
    SetRagdollBlockingFlags(ped, 58769)
    SetPedAccuracy(ped, ACCURACY[bag.difficulty] or ACCURACY.normal)
    SetPedSuffersCriticalHits(ped, false)          -- no one-shot head kills: a crew member, not a target
    SetPedDropsWeaponsWhenDead(ped, false)
    SetPedCanBeDraggedOut(ped, false)
    SetPedCanRagdollFromPlayerImpact(ped, false)
    SetPedDiesWhenInjured(ped, false)
    -- GTA drowns its peds for swimming at all, a player only under water (found 2026-12-23: the Signal's crew, off
    -- their Seasharks 70 m from the island, drowned at the surface)
    SetPedDiesInWater(ped, false)
    SetPedConfigFlag(ped, 184, true)               -- PreventAutoShuffleToDriversSeat: the wheel is the brain's call
    SetPedConfigFlag(ped, 32, false)               -- WillFlyThroughWindscreen
    SetPedConfigFlag(ped, 281, true)               -- NoWrithe
    -- KNOCKOFFVEHICLE_NEVER (a player stays on over a kerb that throws GTA's driver: found 2026-12-24, on the getaway's
    -- ride a bot came off its bike four times, and the clock ran out on the climb)
    SetPedCanBeKnockedOffVehicle(ped, 1)
    SetDriverAbility(ped, 1.0)                     -- (the best there is: a crew member drives like a player)
    SetPedPathCanUseClimbovers(ped, true)
    SetPedPathCanUseLadders(ped, true)
    -- (no drops from height on its way: found 2026-11-26, fighting in the prison yard the bots climbed onto a
    -- building 16 m up and their way down was a drop off its edge; fall damage takes no notice of armour, and three
    -- that were hurt died of it, "killed by nothing known")
    SetPedPathCanDropFromHeight(ped, false)
    SetEntityLoadCollisionFlag(ped, true)          -- the map's collision streamed around it, wherever it is
    SetPedHearingRange(ped, 80.0)
    SetPedSeeingRange(ped, 80.0)
    -- Health once, by the first client to own this ped (a later owner leaves it as it is): a little more than a
    -- top-rank Online player's 328 (Joe, 2026-11-26: "slightly hardier"). No armour: it puts its own on from its
    -- kit (kit(), below), as a player does.
    if not Entity(ped).state.pdBotArmed then
        SetEntityMaxHealth(ped, BOT_HEALTH)
        SetEntityHealth(ped, BOT_HEALTH)
        SetPedArmour(ped, 0)
        Entity(ped).state:set('pdBotArmed', true, true)
    end
end

local function dress(ped, look)
    if not look then return end
    local key = json.encode(look)
    if dressed[ped] == key then return end
    dressed[ped] = key
    SetPedHeadBlendData(ped, look.shape[1], look.shape[2], 0, look.skin[1], look.skin[2], 0, look.mix + 0.0, look.mix + 0.0, 0.0, false)
    for comp, dt in pairs(look.outfit or {}) do
        SetPedComponentVariation(ped, tonumber(comp), dt[1], dt[2], 0)
    end
    SetPedComponentVariation(ped, 2, look.hair or 0, 0, 0)
    SetPedHairColor(ped, look.hairColour or 0, look.hairColour or 0)
    if look.mask then SetPedComponentVariation(ped, 1, MASK.drawable, MASK.texture, 0) end
end

M.dressBot = dress

-- A bot's look on any ped (pd_heist's board dresses a local stand-in for its portrait).
exports('dressBot', function(ped, look)
    dressed[ped] = nil
    dress(ped, look)
    dressed[ped] = nil
end)

-- ---- what threatens the crew -----------------------------------------------------------------------------------

local threats = {}                      -- this tick: hostile peds near any bot this client owns

local function anyoneWanted(s)
    for _, player in ipairs(GetActivePlayers()) do
        local src = GetPlayerServerId(player)
        local bag = Player(src).state
        if bag.pdMission and bag.pdMission.sid == s.sid and not bag.pdMission.watch and (bag.pdWanted or 0) > 0 then return true end
    end
    return false
end

local function scanThreats(s, wanted)
    threats = {}
    for idx in pairs(s.net.peds or {}) do
        local e = M.entity('peds', tonumber(idx))
        if e and not IsPedDeadOrDying(e, true) and M.hostileToBots(e) and IsPedArmed(e, 6) then
            threats[#threats + 1] = e
        end
    end
    for _, e in ipairs(M.chasers()) do threats[#threats + 1] = e end
    if wanted then
        for _, e in ipairs(GetGamePool('CPed')) do
            if not IsPedAPlayer(e) and LAW_TYPES[GetPedType(e)] and not IsPedDeadOrDying(e, true) then threats[#threats + 1] = e end
        end
    end
end

--- Is one of them a threat to this bot: the law (when it is there at all), or a mission ped that hates its team? The list
--- is every bot's, and a guard who leaves this one's team alone must not hold it up.
local function isThreat(ped, e)
    if not Entity(e).state.pdMission then return true end
    local bag = Entity(ped).state.pdBot
    return M.hostileTo(e, bag and bag.team)
end

--- inSight: only one it can see (or that can see it).
local function threatNear(ped, inSight)
    local p = GetEntityCoords(ped)
    for _, e in ipairs(threats) do
        if #(GetEntityCoords(e) - p) < THREAT_RANGE and isThreat(ped, e) and (not inSight or HasEntityClearLosToEntity(ped, e, 17)) then return true end
    end
    return false
end

-- ---- stuck ------------------------------------------------------------------------------------------------------

--- Has the ped (or its vehicle) gone nowhere for `ms` while it should be moving?
local function stuck(x, e, ms)
    local p = GetEntityCoords(e)
    if not x.lastP or #(p - x.lastP) > 1.5 then
        x.lastP, x.movedAt = p, now()
        return false
    end
    return now() - (x.movedAt or now()) > ms
end

local function unstick(x)
    x.lastP, x.movedAt = nil, nil
end

-- ---- getting in and out -----------------------------------------------------------------------------------------

local LEAVES_VEHICLES = 3              -- their CA_LEAVE_VEHICLES: off while it rides (setup)

--- Out of a burning car and away from it. With that attribute off GTA drops every way out the moment it starts (found
--- 2026-12-23: a bot sat at the wheel of its burning car until it blew up). Switched on once the car burns it only helps
--- a flee, not TASK_LEAVE_VEHICLE (tried on forty cars), so: on, and fleeing, until the bot is out (body).
local function bail(ped, veh, x)
    SetPedCombatAttributes(ped, LEAVES_VEHICLES, true)
    x.bailing = true
    TaskSmartFleeCoord(ped, GetEntityCoords(veh), 30.0, 4000, false, false)
end

local function leave(ped, x)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then return end
    -- (still in after 5 s: again, and the third time straight out, TaskLeaveVehicle's flag 16; found 2026-11-24, the
    -- Plane setup's ground team driver told to walk on sat at the wheel, its one try to get out gone nowhere, the
    -- other two waiting in the back for it to drive, for 19 minutes)
    if x.leaving ~= veh or GetGameTimer() - (x.leaveAt or 0) > 5000 then
        x.leaveTries = x.leaving == veh and (x.leaveTries or 0) + 1 or 0
        if IsEntityOnFire(veh) or GetVehicleEngineHealth(veh) < 0.0 then bail(ped, veh, x)
        else TaskLeaveVehicle(ped, veh, x.leaveTries >= 2 and 16 or 0) end
        x.leaving, x.leaveAt = veh, GetGameTimer()
    end
end

--- Out of a car given up on (wrecked, or wedged where it is), marked so that no bot is sent back to it: state bag
--- pdSunk, which the server's brain takes for wrecked, as it does a sunk one.
local function abandon(ped, veh, x)
    if NetworkHasControlOfEntity(veh) and not Entity(veh).state.pdSunk then Entity(veh).state:set('pdSunk', true, true) end
    leave(ped, x)
end

--- A passenger seat to get into, or nil. bodies: with none free, one with a dead ped in it (to be pulled out).
local function freeSeat(veh, bodies)
    -- (pdSeats: fewer than its model has where some can't be got into, a loaded Barracks' back)
    local seats = math.min(GetVehicleMaxNumberOfPassengers(veh) + 1, tonumber(Entity(veh).state.pdSeats) or 99)
    for seat = 0, seats - 2 do
        if IsVehicleSeatFree(veh, seat) then return seat end
    end
    for seat = 0, bodies and seats - 2 or -1 do
        local p = GetPedInVehicleSeat(veh, seat)
        if p ~= 0 and not IsPedAPlayer(p) and IsPedDeadOrDying(p, true) then return seat end
    end
end

-- The server's seating (Auto's simulated boarding, server/bots.lua autoSeat): done by the ped's owner in a seat it
-- sees free, tried for 5 s. (Found 2026-11-25: the server's own SET_PED_INTO_VEHICLE with "any seat" stood
-- Rashkovsky beside the Velum instead, the rule took him as aboard, and the plane ran him over taking off.)
-- `driver`: the driver's seat when it is free (found 2026-11-26: Auto seated the finale's bot pilot in the Velum's
-- first passenger seat; hopped off-screen the plane went on, and let go with nobody at the controls it fell).
RegisterNetEvent('pd_mission:client:seat', function(pedNet, vehNet, driver)
    CreateThread(function()
        local til = GetGameTimer() + 5000
        while GetGameTimer() < til do
            local ped, veh = entityOf(pedNet), entityOf(vehNet)
            if ped and veh and GetVehiclePedIsIn(ped, false) == veh then return end
            -- (a ped just made may not be here yet)
            if ped and veh and NetworkHasControlOfEntity(ped) then
                local seat = driver and IsVehicleSeatFree(veh, -1) and -1 or freeSeat(veh)
                if not seat then return end
                ClearPedTasksImmediately(ped)
                SetPedIntoVehicle(ped, veh, seat)
            end
            Wait(100)
        end
    end)
end)

local yielded = {}                     -- ped -> when it last gave the wheel up to a player

--- Is a player getting in at the wheel of veh: trying to, or on foot at the driver's door of a stopped car? (GTA
--- won't start a player's entry while a friendly ped that can't be dragged out sits at the wheel: F does nothing,
--- found 2026-11-21. So the bot moves over as the player reaches the door.)
local function playerTakingWheel(veh)
    local door, rear = GetEntryPositionOfDoor(veh, 0), GetEntryPositionOfDoor(veh, 2)
    local hasRear = GetVehicleMaxNumberOfPassengers(veh) > 1
    local stopped = GetEntitySpeed(veh) < 2.0
    for _, player in ipairs(GetActivePlayers()) do
        local pp = GetPlayerPed(player)
        -- (not the watcher of a bots' run, carried along attached to a bot: found 2026-11-22, standing at the
        -- Velum's door with its pilot, it made the bot swap between the pilot's and a passenger's seat for minutes)
        local info = Player(GetPlayerServerId(player)).state.pdMission
        if (info and info.watch) or IsEntityAttached(pp) then goto next end
        if GetVehiclePedIsTryingToEnter(pp) == veh and GetSeatPedIsTryingToEnter(pp) == -1 then return true end
        local at = GetEntityCoords(pp)
        local d0 = #(at - door)
        -- at the driver's door, not the one behind it (found 2026-11-21: a player at the rear door got the wheel)
        if stopped and not IsPedInAnyVehicle(pp, false) and not IsPedDeadOrDying(pp, true) and d0 < 1.8
           and (not hasRear or d0 < #(at - rear)) then
            return true
        end
        ::next::
    end
    return false
end

--- No seat for the bot in veh: after 4 s the server is told (state bag pdNoSeat), so it isn't taken as a lift
--- again (found 2026-11-23: the ground team's lift out of McKenzie Field was the camp's one-seat bulldozer; one bot
--- at the wheel, two waited by it for 15 minutes). Also from the off-screen boarding (grounded), which is where it
--- happened: no client sees McKenzie Field from the PD.
local function noSeat(ped, veh, x)
    x.noSeatAt = x.noSeatAt or now()
    if now() - x.noSeatAt > 4000 and NetworkHasControlOfEntity(ped) and NetworkGetEntityIsNetworked(veh) then
        local net = VehToNet(veh)
        if Entity(ped).state.pdNoSeat ~= net then Entity(ped).state:set('pdNoSeat', net, true) end
    end
end

--- Is the wheel to be had: nobody at it, a body, or somebody who isn't with the crew (pulled out by whoever gets in; the
--- same as the server's driverOf)? One who is only wary of them too: found 2026-12-23, two bots sat behind the convoy
--- truck's own driver, who hadn't noticed them yet, waiting for him to drive it to the drop-off.
local function wheelFree(veh)
    local p = GetPedInVehicleSeat(veh, -1)
    if p == 0 or IsPedDeadOrDying(p, true) then return true end
    if M.crewPed(p) then return false end
    local info = Entity(p).state.pdMission
    for _, rel in ipairs(info and info.relation or {}) do
        if rel == Mission.RELATION.LIKE then return false end
    end
    return true
end

--- The seat to put a bot in where nobody sees it: the wheel when it is to drive (whoever isn't with the crew put out of
--- it first), else a passenger seat. nil: none, or not this moment.
local function seatUnseen(veh, drive)
    if not drive or not wheelFree(veh) then return freeSeat(veh) end
    local p = GetPedInVehicleSeat(veh, -1)
    if p == 0 then return -1 end
    if IsPedDeadOrDying(p, true) or not NetworkHasControlOfEntity(p) then return freeSeat(veh) end
    ClearPedTasksImmediately(p)
    return GetPedInVehicleSeat(veh, -1) == 0 and -1 or nil
end

--- Into veh: at the wheel (driver) or any passenger seat. keep: the rules still use it: left only when it burns.
local LEAP_DROP, LEAP_FAR = 60.0, 80.0         -- a goal this far down, and this far off on the map
local LEAP_REACH, LEAP_STEP = 48.0, 4.0        -- how far off an edge to jump from is looked for
local LEAP_MS = 15000                          -- a run at one that didn't end in the air: another way down
local GLIDE, GLIDE_TO = 2.5, 200.0             -- metres forward per metre down under a parachute; as far as that must be clear
local LEAP_OUT, LEAP_UP = 14.0, 5.0            -- m/s off the edge, a running jump's (theirs is a player's, off a bike or not)
local LEAP_GAP_MS = 3000                       -- one at a time (four at once, one caught in another's canopy fell)
local lastLeap = 0

--- Is the way down from p to `to` clear of the hills?
local function glideClear(p, to)
    for k = 1, 9 do
        local at = p + (to - p) * (k / 10.0)
        local ok, gz = GetGroundZFor_3dCoord(at.x, at.y, 1000.0, false)
        if not ok then gz = GetHeightmapTopZForPosition(at.x, at.y) end
        if gz > at.z - 3.0 then return false end
    end
    return true
end

--- With a parachute on and the goal far below (the Pacific Standard's getaway, off the cliff to the dinghy): run to the
--- nearest edge a parachute gets away from, jump, and glide that way. Cliffs are steep, not sheer: measured there
--- 2026-12-24, 15 to 25 m down in 5. True while at it.
local function leap(ped, to, x)
    local p = GetEntityCoords(ped)
    if x.leapOff then return now() - x.leapOff < 3000 end
    if p.z - to.z < LEAP_DROP or flat(p, to) < LEAP_FAR or not HasPedGotWeapon(ped, PARACHUTE, false) then return false end
    if x.leapNot and #(x.leapNot - p) < 30.0 then return false end
    if not x.leapTo then
        local base = math.deg(math.atan(to.y - p.y, to.x - p.x))
        local best, score, way
        for turn = -165, 180, 15 do
            local a = math.rad(base + turn)
            local dir, z = vector3(math.cos(a), math.sin(a), 0.0), p.z - 1.0
            local function under(d)
                local at = p + dir * d
                local ok, gz = GetGroundZFor_3dCoord(at.x, at.y, p.z + 10.0, false)
                return ok and gz or nil
            end
            for step = 1, LEAP_REACH // LEAP_STEP do
                local d = step * LEAP_STEP
                local gz, past = under(d), under(d + 20.0)
                if not gz or not past or math.abs(gz - z) > LEAP_STEP * 1.2 then break end    -- (no way on foot past here)
                if gz - past > 25.0 then
                    local clear = true
                    for far = 30.0, GLIDE_TO, 10.0 do
                        local g = under(d + far)
                        if g and g > gz - 10.0 - far / GLIDE then clear = false break end
                    end
                    local s = d + math.abs(turn) * 0.2
                    if clear and (not score or s < score) then best, score, way = p + dir * d, s, dir end
                    break
                end
                z = gz
            end
        end
        if not best then
            x.leapNot = p
            return false
        end
        x.leapTo, x.leapWay, x.leapAt, x.leapTold = best, way, now(), now()
        TaskGoStraightToCoord(ped, best.x, best.y, p.z, 3.0, LEAP_MS, GetHeadingFromVector_2d(way.x, way.y), 0.5)
        x.issued = 'leap'
    elseif flat(p, x.leapTo) < 2.0 then
        if now() - lastLeap < LEAP_GAP_MS then
            x.leapAt = now()
            return true
        end
        lastLeap = now()
        local way = x.leapWay
        x.glide = p + way * 500.0
        x.leapOff, x.leapTo = now(), nil
        x.leapNot = p                                  -- (still up here after it: another way down)
        SetEntityHeading(ped, GetHeadingFromVector_2d(way.x, way.y))
        TaskParachute(ped, true, true)
        SetEntityVelocity(ped, way.x * LEAP_OUT, way.y * LEAP_OUT, LEAP_UP)
    elseif now() - x.leapAt > LEAP_MS then
        x.leapTo, x.leapNot = nil, p
        return false
    elseif now() - x.leapTold > 1500 and GetEntitySpeed(ped) < 0.5 then
        -- (told while it was still getting off its bike, the run is dropped: found 2026-12-24, it stood at the edge till the
        -- clock ran out)
        x.leapTold = now()
        TaskGoStraightToCoord(ped, x.leapTo.x, x.leapTo.y, p.z, 3.0, LEAP_MS, GetHeadingFromVector_2d(x.leapWay.x, x.leapWay.y), 0.5)
    end
    return true
end

local function enter(ped, veh, driver, x, keep)
    local mine = GetVehiclePedIsIn(ped, false)
    if mine == veh then return true end
    if mine == 0 and leap(ped, GetEntityCoords(veh), x) then return false end
    -- Not into one about to blow up (on fire, its tank holed, its engine dead), as a player wouldn't; marked wrecked
    -- for the server's brain (found 2026-11-26: the prison bus, shot up through the yard fight, blew up three times
    -- with the bot just in at its wheel).
    -- (not an aircraft: the Velum must be boarded, whatever it has taken)
    if mine == 0 and GetVehicleClass(veh) ~= 15 and GetVehicleClass(veh) ~= 16
       and (IsEntityOnFire(veh) or not keep and (GetVehiclePetrolTankHealth(veh) < 650.0 or GetVehicleEngineHealth(veh) < 0.0)) then
        if NetworkHasControlOfEntity(veh) and not Entity(veh).state.pdSunk then Entity(veh).state:set('pdSunk', true, true) end
        return false
    end
    if mine ~= 0 then leave(ped, x) return false end
    x.leaving = nil
    -- (an explicit seat: TaskEnterVehicle with -2, "any passenger seat", ended at once, found 2026-11-21)
    -- (not the wheel a player is taking, or has just been given: found 2026-11-21, the bot made way and got
    -- straight back in at the wheel)
    driver = driver and not playerTakingWheel(veh) and not (yielded[ped] and now() - yielded[ped] < 8000)
    local seat = driver and wheelFree(veh) and -1 or freeSeat(veh, true) or -2
    if seat == -2 then
        -- No seat: stay by it (the brain sees it and chooses again).
        noSeat(ped, veh, x)
        if x.issued ~= 'wait' .. veh then
            TaskGoToEntity(ped, veh, -1, 4.0, 2.0, 0, 0)
            x.issued = 'wait' .. veh
        end
        return false
    end
    x.noSeatAt = nil
    local key = ('enter%d:%d'):format(veh, seat)
    -- A try that got nowhere: stood still for 6 s, or not in after 10 s (found 2026-11-22: a bots' run, the bot
    -- shuffled at a passenger door blocked by the car parked alongside for 25 minutes, never still long enough).
    -- Under fire, a try is shorter and one is enough (found 2026-11-22: the alarm up as the pilot reached the Velum,
    -- each hit broke off its way in and it died at the door 25 s later).
    local hot = threatNear(ped)
    local stuckNow = x.issued == key and (stuck(x, ped, 6000) or now() - (x.enterAt or now()) > (hot and 5000 or 10000))
    if x.issued ~= key or stuckNow then
        x.enterAt = now()
        unstick(x)
        -- Held up on the way in (found 2026-11-21: the Kuruma's gang standing round the car kept the bot 4 m from
        -- its door, trying for minutes): after two tries it is put in its seat, out of sight if it can be,
        -- after a third whatever.
        x.enterTries = x.issued == key and (x.enterTries or 0) + 1 or 0
        local inIt = GetPedInVehicleSeat(veh, seat)
        local pull = inIt ~= 0                                  -- (out with whoever is in it first)
        if pull and x.enterTries >= 2 and IsPedDeadOrDying(inIt, true) and NetworkHasControlOfEntity(inIt) then
            ClearPedTasksImmediately(inIt)                      -- (a body that won't be pulled out)
        end
        -- The warp tried as well and it is still out (found 2026-11-24: a bots' run, both crew on "enter" 7 m from
        -- the Kuruma on the car park's top deck, each try ending at once, warps too, for ten minutes): put in.
        -- (or out of sight, however far: found 2026-11-26, after the Prison Break finale's jump Crew 3 landed on the
        -- cliffs 220 m above the Buzzard on the beach, every try to get in ending at once, for minutes)
        if x.enterTries >= 5 and not pull and (#(GetEntityCoords(ped) - GetEntityCoords(veh)) < 30.0 or unseen(ped)) then
            SetPedIntoVehicle(ped, veh, seat)
            x.issued = nil
            return false
        end
        local warp = not pull and (x.enterTries >= 3 or (x.enterTries >= 2 and unseen(ped)) or (x.enterTries >= 1 and hot))
        TaskEnterVehicle(ped, veh, 20000, seat, 2.0, warp and 16 or pull and 9 or 1, 0)      -- (8: jacks whoever is in it)
        x.issued = ('enter%d:%d'):format(veh, seat)
    end
    return false
end

--- A bot at the wheel makes way for a player getting in there: across to the front passenger seat, or out (the
--- brain then puts it in another seat).
local function yieldWheel(ped, veh)
    if not playerTakingWheel(veh) or (yielded[ped] and now() - yielded[ped] < 3000) then return false end
    yielded[ped] = now()
    if IsVehicleSeatFree(veh, 0) then TaskShuffleToNextVehicleSeat(ped, veh) else TaskLeaveVehicle(ped, veh, 0) end
    return true
end

--- From a passenger seat to the wheel: across from the front seat, or out and round.
local function takeWheel(ped, veh, x)
    if x.shuffleAt and now() - x.shuffleAt < 4000 then return end
    if playerTakingWheel(veh) or (yielded[ped] and now() - yielded[ped] < 8000) then return end
    -- (a shuffle that got it nowhere: out and round to the driver's door; found 2026-11-24, in the prison bus the
    -- front passenger seat doesn't shuffle across, and the bot sat there waiting for a driver for minutes)
    local shuffled = x.shuffledFrom == veh and GetPedInVehicleSeat(veh, 0) == ped
    x.shuffleAt = now()
    if GetPedInVehicleSeat(veh, 0) == ped and not shuffled then
        x.shuffledFrom = veh
        TaskShuffleToNextVehicleSeat(ped, veh)
    else
        TaskLeaveVehicle(ped, veh, 0)
        x.issued = nil
    end
end

local UNARMED = joaat('WEAPON_UNARMED')

--- Guns away until there is something to shoot (a crew walking in with rifles out sets the wary off).
local function holster(ped)
    if GetSelectedPedWeapon(ped) ~= UNARMED and not IsPedInCombat(ped, 0) then SetCurrentPedWeapon(ped, UNARMED, true) end
end

local function weaponFor(ped)
    local want = IsPedInAnyVehicle(ped, false) and SMG or RIFLE
    if HasPedGotWeapon(ped, want, false) and GetSelectedPedWeapon(ped) ~= want then SetCurrentPedWeapon(ped, want, true) end
end

-- ---- the acts ---------------------------------------------------------------------------------------------------

local A = {}

function A.idle(ped, _, x)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 then
        -- An aircraft parked with nothing left to do: engine off (found 2026-11-23: the Velum, delivered to LSIA with
        -- a damaged engine, wore it down idling for eight minutes and blew up with the pilot in it, a critical
        -- vehicle lost after its team's rules were all done).
        local cls = GetVehicleClass(veh)
        if (cls == 15 or cls == 16) and GetPedInVehicleSeat(veh, -1) == ped and GetEntitySpeed(veh) < 1.0
            and not IsEntityInAir(veh) and GetIsVehicleEngineRunning(veh) then
            SetVehicleEngineOn(veh, false, true, true)
        end
        return
    end
    if x.issued ~= 'idle' then
        TaskStandGuard(ped, GetEntityCoords(ped), GetEntityHeading(ped), 'WORLD_HUMAN_GUARD_STAND')
        x.issued = 'idle'
    end
end

function A.hold(ped, it, x)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 then
        if GetPedInVehicleSeat(veh, -1) == ped and (x.issued ~= 'brake' or now() - (x.brakeAt or 0) > 4000) then
            TaskVehicleTempAction(ped, veh, 27, 5000)
            x.issued, x.brakeAt = 'brake', now()
        end
        return
    end
    if x.issued ~= 'hold' then
        local at = vec(it.at)
        if #(GetEntityCoords(ped) - at) > 3.0 then
            TaskFollowNavMeshToCoord(ped, at.x, at.y, at.z, 2.0, -1, 1.0, 0, 0.0)
        else
            TaskStandGuard(ped, GetEntityCoords(ped), GetEntityHeading(ped), 'WORLD_HUMAN_GUARD_STAND')
        end
        x.issued = 'hold'
    end
end

local LEG = 150.0

--- The next leg's end: LEG on toward the target, turned aside as little as it takes to keep it on dry land (found
--- 2026-11-22: legs drawn straight across the Alamo Sea, the bots swam out on them and drowned).
local function landLeg(p, dir)
    local base = math.deg(math.atan(dir.y, dir.x))
    for _, turn in ipairs({ 0, 20, -20, 40, -40, 60, -60, 80, -80 }) do
        local a = math.rad(base + turn)
        for _, len in ipairs({ LEG, LEG * 0.5 }) do
            local at = p + vector3(math.cos(a), math.sin(a), 0.0) * len
            local gz = ground(vector3(at.x, at.y, p.z + 30.0))
            local wet, wz = GetWaterHeight(at.x, at.y, gz + 2.0)
            if not (wet and wz > gz) then return vector3(at.x, at.y, gz) end
        end
    end
end

--- Standing in water (a pond's shallows have no navmesh): the nearest dry ground, toward `to` first.
local function inWater(p)
    local wet, wz = GetWaterHeight(p.x, p.y, p.z + 2.0)
    return wet and wz > ground(p) + 0.2
end

local function dryLand(p, to, skip)
    skip = skip or 0
    local base = math.deg(math.atan(to.y - p.y, to.x - p.x))
    -- (the far ones for a swim in from a boat: off the Signal's island the nearest was 70 m on, found 2026-12-23)
    for _, r in ipairs({ 10.0, 20.0, 35.0, 50.0, 75.0, 100.0, 140.0, 190.0 }) do
        for _, turn in ipairs({ 0, 30, -30, 60, -60, 90, -90, 120, -120, 150, -150, 180 }) do
            local a = math.rad(base + turn)
            local at = vector3(p.x + math.cos(a) * r, p.y + math.sin(a) * r, p.z + 30.0)
            -- (GTA's heightmap where no collision is loaded: off-screen, the hops below)
            local ok, gz = GetGroundZFor_3dCoord(at.x, at.y, at.z, false)
            if not ok then gz = GetHeightmapTopZForPosition(at.x, at.y) end
            local wet, wz = GetWaterHeight(at.x, at.y, gz + 2.0)
            if not wet and r > 50.0 then wet, wz = GetWaterHeightNoWaves(at.x, at.y, 50.0) end   -- (needs nothing loaded)
            if not (wet and wz > gz) then
                if skip <= 0 then return vector3(at.x, at.y, gz) end
                skip = skip - 1
            end
        end
    end
end

--- In the water: to dry land, straight, toward `to` first. True while it is on its way there.
local function ashore(ped, to, x)
    local here = GetEntityCoords(ped)
    if not inWater(here) then
        if x.issued == 'ashore' then x.issued = nil end
        return false
    end
    -- (time in the water is time walking, for the 40 s check below: found 2026-11-24, at a pond's edge a bot
    -- flipped between wet and dry every few seconds for twenty minutes, and neither count ever added up)
    if walked[ped] then walked[ped].last = now() end
    if x.issued ~= 'ashore' or stuck(x, ped, 6000) then
        -- (each try that got nowhere: the next dry place round, and after four, with no player to see, put
        -- there; found 2026-11-24, a bot in the Alamo Sea's edge walked at the same bank for fifteen minutes;
        -- back in within 30 s of the last try, the tries go on counting)
        local again = x.issued == 'ashore' or now() - (x.ashoreAt or -60000) < 30000
        x.ashoreTries = again and (x.ashoreTries or 0) + 1 or 0
        x.ashoreAt = now()
        local dry = dryLand(here, to, x.ashoreTries * 3)
        if dry then
            unstick(x)
            if x.ashoreTries >= 4 and unseen(ped) then
                SetEntityCoords(ped, dry.x, dry.y, dry.z, false, false, false, false)
            else
                TaskGoStraightToCoord(ped, dry.x, dry.y, dry.z, 3.0, 15000, 0.0, 0.5)
            end
            x.issued, x.leg = 'ashore', nil
        end
    end
    return true
end

function A.move(ped, it, x)
    if IsPedInAnyVehicle(ped, false) then return leave(ped, x) end
    if leap(ped, vec(it.to), x) then return end
    -- Out of the water first, straight (found 2026-11-23: the ground team, out of the crew car in a pond east of
    -- McKenzie Field, stood in its shallows for twenty minutes: no navmesh there, and each way they tried ended).
    if ashore(ped, vec(it.to), x) then return end
    x.leaving = nil
    local to = vec(it.to)
    local d = flat(GetEntityCoords(ped), to)
    -- (there on the map and level with it, as the server's arrival: found 2026-11-24, in the Prison Break finale a
    -- bot stood 13 m under the walkway it was sent to, "there" on the map, and the rule waited)
    local level = math.abs(GetEntityCoords(ped).z - to.z) < math.max(3.0, it.radius or 2.0)
    if d <= (it.radius or 2.0) and level then
        if x.issued ~= 'there' then
            TaskStandGuard(ped, GetEntityCoords(ped), GetEntityHeading(ped), 'WORLD_HUMAN_GUARD_STAND')
            x.issued = 'there'
        end
        return
    end
    -- A long way on foot in legs of LEG, each on the navmesh (found 2026-11-22: GTA's go-anywhere task, used past
    -- 250 m, put the Plane setup's ground team out of sight straight onto where they were going, 800 m on, in the
    -- middle of the Vagos camp; and it walked one of them 400 m the wrong way first).
    local p = GetEntityCoords(ped)
    local leg = to
    if d > LEG * 1.3 then
        local dir = vector3(to.x - p.x, to.y - p.y, 0.0) / d
        if x.leg and flat(p, x.leg) > 15.0 and flat(x.leg, to) < d then
            leg = x.leg
        else
            leg = landLeg(p, dir) or vector3(to.x, to.y, to.z)
        end
    end
    -- No nearer in 40 s, however often the intent changed (each new one starts the tries below again): put at the
    -- leg's end where no player sees it (found 2026-11-23: leaving McKenzie Field, a bot walked at a fence 15 m short
    -- of its place for 18 minutes, its intent switching between the walk and boarding a car every half minute).
    local w = walked[ped]
    if not w or flat(w.to, to) > 20.0 then
        w = { to = to, best = d, at = now() }
        walked[ped] = w
    end
    -- (a minute of something else, a fight, is no walk: the clock starts again; and each spell of walking gets 8 s
    -- before it counts)
    if w.last and now() - w.last > 60000 then w.at = now() end
    if not w.last or now() - w.last > 1000 then w.spell = now() end
    w.last = now()
    if d < w.best - 3.0 then
        w.best, w.at = d, now()
    elseif now() - w.at > 40000 and now() - w.spell > 8000 and unseen(ped) then
        SetEntityCoords(ped, leg.x, leg.y, ground(leg), false, false, false, false)
        walked[ped], x.issued, x.leg = nil, nil, nil
        unstick(x)
        return
    end
    local newLeg = x.leg == nil and leg ~= to or x.leg ~= nil and #(x.leg - leg) > 1.0
    local stuckNow = x.issued and stuck(x, ped, 5000)
    if not x.issued or x.issued == 'there' or stuckNow or newLeg then
        unstick(x)
        x.leg = leg ~= to and leg or nil
        if stuckNow and x.side then
            -- (back from a step aside: the navmesh again, from there)
            x.side = nil
            TaskFollowNavMeshToCoord(ped, leg.x, leg.y, leg.z, 3.0, -1, 5.0, 0, 0.0)
        elseif stuckNow then
            x.tries = (x.tries or 0) + 1
            -- Straight at it twice for nothing: 12 m aside first, one side then the other, and after six tries out
            -- of sight, put at the leg's end (found 2026-11-23: leaving McKenzie Field, a bot walked into the same
            -- spot for four and a half minutes, 45 m short of the line).
            local dx, dy = leg.x - p.x, leg.y - p.y
            local len = math.sqrt(dx * dx + dy * dy)
            if x.tries >= 6 and unseen(ped) then
                SetEntityCoords(ped, leg.x, leg.y, ground(leg), false, false, false, false)
                x.tries = 0
            elseif x.tries >= 2 and len > 0.1 then
                local a = math.rad(x.tries % 2 == 0 and 70.0 or -70.0)
                local sx, sy = (dx * math.cos(a) - dy * math.sin(a)) / len, (dx * math.sin(a) + dy * math.cos(a)) / len
                TaskGoStraightToCoord(ped, p.x + sx * 12.0, p.y + sy * 12.0, p.z, 3.0, 6000, 0.0, 0.5)
                x.side = true
            else
                TaskGoStraightToCoord(ped, leg.x, leg.y, leg.z, 3.0, 8000, 0.0, 0.5)
            end
        else
            local within = leg == to and math.max((it.radius or 2.0) * 0.5, 0.5) or 5.0
            TaskFollowNavMeshToCoord(ped, leg.x, leg.y, leg.z, 3.0, -1, within, 0, 0.0)
        end
        x.issued = 'go'
    end
end

--- The catch-up: a bot more than CATCH_UP from where it should be, where this client can't see it, is put there:
--- in a free seat of the vehicle, or on the ground a few metres behind.
local function catchUp(ped, leader, veh, x)
    if x.caughtAt and now() - x.caughtAt < 5000 then return end
    local target = veh ~= 0 and veh or leader
    if not target or #(GetEntityCoords(target) - GetEntityCoords(ped)) < CATCH_UP or not unseen(ped) then return end
    x.caughtAt = now()
    if veh ~= 0 then
        local seat = freeSeat(veh)
        if seat then
            SetPedIntoVehicle(ped, veh, seat)
            x.issued = nil
            return
        end
    end
    local behind = GetOffsetFromEntityInWorldCoords(target, 0.0, -8.0, 0.0)
    SetEntityCoords(ped, behind.x, behind.y, ground(behind), false, false, false, false)
    x.issued = nil
end

function A.follow(ped, it, x)
    local leader = entityOf(it.target)
    if not leader then return A.idle(ped, it, x) end
    local lv = GetVehiclePedIsIn(leader, false)
    local mv = GetVehiclePedIsIn(ped, false)
    catchUp(ped, leader, lv, x)
    if lv ~= 0 then
        if mv == lv then x.issued = 'in' return end
        if mv ~= 0 then return leave(ped, x) end
        if freeSeat(lv) then return enter(ped, lv, false, x) end
    elseif mv ~= 0 then
        return leave(ped, x)
    end
    x.leaving = nil
    if x.issued ~= 'follow' or stuck(x, ped, 15000) then
        unstick(x)
        local slot = it.slot or 1
        local side = slot % 2 == 0 and 1.4 or -1.4
        TaskFollowToOffsetOfEntity(ped, leader, side, -1.2 - 0.6 * slot, 0.0, 3.0, -1, 2.5, true)
        x.issued = 'follow'
    end
end

function A.enter(ped, it, x)
    local veh = entityOf(it.veh)
    if not veh then return end
    local driver = wheelFree(veh) and 0 or GetPedInVehicleSeat(veh, -1)
    if GetVehiclePedIsIn(ped, false) == veh then
        if it.driver and driver == 0 then takeWheel(ped, veh, x) end
        return
    end
    -- Out of the water first, as a walk (found 2026-11-23: by the LA River channel, Crew 2 stood in the water 8 m
    -- from the crew car on "enter" for 100 s and drowned).
    local here = GetEntityCoords(ped)
    if not IsPedInAnyVehicle(ped, false) and inWater(here) and not isBoat(veh) then      -- (a boat is boarded from the water)
        -- (out at sea with no dry land in reach: towards the vehicle, and after WET_PUT_IN_MS in the water put in it;
        -- found 2026-11-26, after the Prison Break finale's jump Crew 1 came down in the sea off the beach and trod
        -- water for minutes, drowning, its snacks keeping it alive till they ran out)
        x.wetSince = x.wetSince or now()
        if now() - x.wetSince > WET_PUT_IN_MS then
            local seat = seatUnseen(veh, it.driver)
            if seat then
                SetPedIntoVehicle(ped, veh, seat)
                x.wetSince = nil
                return
            end
        end
        if x.issued ~= 'ashore' or stuck(x, ped, 6000) then
            local dry = dryLand(here, GetEntityCoords(veh)) or GetEntityCoords(veh)
            unstick(x)
            TaskGoStraightToCoord(ped, dry.x, dry.y, dry.z, 3.0, 15000, 0.0, 0.5)
            x.issued, x.leg = 'ashore', nil
        end
        return
    end
    x.wetSince = nil
    if x.issued == 'ashore' then x.issued = nil end
    -- Close by and still not in after ENTER_STUCK_MS, with no player to see: put in (as the walk's watchdog).
    -- (by a clock of its own: `enter` starts x.enterAt again with every try)
    if x.orderFor ~= it.veh then x.orderFor, x.orderAt = it.veh, now() end
    if now() - x.orderAt > ENTER_STUCK_MS and #(here - GetEntityCoords(veh)) < 30.0 and unseen(ped) then
        local seat = seatUnseen(veh, it.driver)
        if seat then
            SetPedIntoVehicle(ped, veh, seat)
            x.orderAt = now()
            return
        end
    end
    -- The seat it was going for has been taken (a player got in first): any other.
    enter(ped, veh, it.driver and driver == 0, x, it.keep)
end

function A.ride(ped, it, x)
    local veh = entityOf(it.veh)
    if not veh then return end
    if GetVehiclePedIsIn(ped, false) ~= veh then enter(ped, veh, false, x, it.keep) end
end

local function brake(ped, veh, x)
    if x.issued ~= 'brake' or now() - (x.brakeAt or 0) > 4000 then
        TaskVehicleTempAction(ped, veh, 27, 5000)
        x.issued, x.brakeAt = 'brake', now()
    end
end

function A.park(ped, it, x)
    local veh = entityOf(it.veh)
    if not veh then return end
    if GetVehiclePedIsIn(ped, false) ~= veh then return enter(ped, veh, true, x, it.keep) end
    local driver = GetPedInVehicleSeat(veh, -1)
    if driver == ped then
        if M.aircraft(veh) then return M.hold(ped, veh, x) end     -- (client/flight.lua)
        if not yieldWheel(ped, veh) then brake(ped, veh, x) end
    elseif driver == 0 then
        -- Waiting with nobody at the wheel: over to it, out of the passenger door's way (found 2026-11-21: the
        -- player couldn't get in beside a bot sitting in the front passenger seat). It makes way again for a
        -- player who comes to the driver's door.
        takeWheel(ped, veh, x)
    end
end

local LINGER_RANGE, LINGER_MS = 60.0, 30000  -- a boat this long within this far of one place gets no further

--- At the wheel to `to`: GTA's long-range road driving while far, then straight at it (a field, a car park), with
--- a reverse-and-retry when the car hasn't moved for 4 s.
-- (a truck shuffles further than a car: found 2026-12-23, Weed's Benson went 19 m to and fro at a rock wall, for good)
local WEDGED_RANGE = 30.0

--- The nearest road to `p` GTA keeps its traffic off but that is no dirt track (node property 2): from a track its
--- driving finds no way out (found 2026-12-23, tried at the sawmill: from the road 60 m off it drove away at once).
local function sideRoad(p)
    for n = 1, 60 do
        local ok, node, hd = GetNthClosestVehicleNodeWithHeading(p.x, p.y, p.z, n, 9, 3.0, 2.5)
        if not ok or #(node - p) >= 150.0 then return false end
        local has, _, flags = GetVehicleNodeProperties(node.x, node.y, node.z)
        if has and flags & 2 == 0 then return true, node, hd end
    end
    return false
end

--- Where to drive into an area whose nearest point no road goes to: the place on a road inside it with the shortest way
--- there. Found 2026-12-23: Weed's Bensons go anywhere south of the sawmill, the nearest point of that was up a mountain,
--- 350 m from any road, and the truck drove at the hillside behind the yard for a quarter of an hour.
local AREA_OFF_ROAD, AREA_LOOK, AREA_STEP, AREA_TRIES = 60.0, 4000.0, 200.0, 40
local areaRoads = {}                -- vehicle -> { key, at }

local function areaRoad(veh, area, to, p)
    local a, b, w = vec(area[1]), vec(area[2]), area[3] + 0.0
    local key = ('%.0f:%.0f:%.0f:%.0f:%.0f'):format(a.x, a.y, b.x, b.y, w)
    local r = areaRoads[veh]
    if r and r.key == key then return r.at or to end
    r = { key = key }
    areaRoads[veh] = r
    -- (a road with traffic: found 2026-12-24, by the nearest point of Weed's area runs a track down a canyon, and the truck
    -- went off it into the same gully in both runs)
    local found, node = GetClosestVehicleNode(to.x, to.y, to.z, 0, 3.0, 0)
    if flat(p, to) < 150.0 or found and flat(node, to) <= AREA_OFF_ROAD then return to end
    local mid, spots = (a.z + b.z) / 2, {}
    for x = -AREA_LOOK, AREA_LOOK, AREA_STEP do
        for y = -AREA_LOOK, AREA_LOOK, AREA_STEP do
            local at = vector3(p.x + x, p.y + y, mid)
            if Mission.inAngledArea(at, a, b, w) then spots[#spots + 1] = at end
        end
    end
    table.sort(spots, function(m, n) return flat(m, p) < flat(n, p) end)
    -- (roads with traffic only: up a mountain track GTA's driving stops)
    local best, seen = nil, {}
    for i = 1, math.min(#spots, AREA_TRIES) do
        local ok, n = GetClosestVehicleNode(spots[i].x, spots[i].y, to.z, 0, 3.0, 0)
        local k = ok and ('%.0f:%.0f'):format(n.x, n.y)
        if ok and not seen[k] and Mission.inAngledArea(n, a, b, w) then
            seen[k] = true
            local far = CalculateTravelDistanceBetweenPoints(p.x, p.y, p.z, n.x, n.y, n.z)
            if far < 99999.0 and (not best or far < best) then best, r.at = far, n end
        end
    end
    return r.at or to
end

--- A slow car about to go over a drop: the ground a few metres past its nose is far below it (found 2026-12-24: the
--- Convoy truck, facing away from where it had to go on a road above a river, was swung round over the bank by GTA's
--- driving, four runs out of four). Further ahead the faster it goes; at speed GTA's driving keeps to the road. After
--- one it creeps for TIGHT_MS: pulling away from its last reverse it went over all the same, at 10 m/s.
local EDGE_SPEED, EDGE_AHEAD, EDGE_DROP = 14.0, 4.5, 4.0
local TIGHT_MS, TIGHT_SPEED, TIGHT_AHEAD, BACK_MS = 9000, 4.0, 1.5, 4500
local REVERSE_LEFT, REVERSE_RIGHT = 13, 14

local function dropAt(veh, y)
    local at = GetOffsetFromEntityInWorldCoords(veh, 0.0, y, 0.5)
    local ok, z = GetGroundZFor_3dCoord(at.x, at.y, at.z + 1.0, false)
    return ok and GetEntityCoords(veh).z - z > EDGE_DROP
end

local function offTheEdge(veh, tight)
    -- (not a motorbike: it turns within the road. Found 2026-12-24: at the hairpins below the getaway's cliff it was stopped
    -- and turned back for a minute, and five bikes left to GTA's driving all took them)
    if GetVehicleClass(veh) == 8 then return false end
    if GetEntitySpeed(veh) > EDGE_SPEED or GetEntitySpeedVector(veh, true).y < 0.3 or IsEntityInAir(veh) then return false end
    local _, front = GetModelDimensions(GetEntityModel(veh))
    return dropAt(veh, front.y + (tight and TIGHT_AHEAD or EDGE_AHEAD) + GetEntitySpeed(veh) * 0.7)
end

--- Backing up in a turn: as far as there is ground behind it and it still moves, BACK_MS at most (found 2026-12-24: at
--- a fixed 1.9 s the convoy truck shuffled to and fro on a shelf 20 m wide for 15 s, coming round a few degrees a time,
--- until the helicopter came).
local function backedEnough(veh, x)
    local since = now() - x.backFrom
    if since < 900 then return false end
    if since > BACK_MS or GetEntitySpeed(veh) < 0.3 then return true end
    -- (round: its nose along the road the other way)
    if x.roadOut and math.abs((GetEntityHeading(veh) - x.roadOut + 180.0) % 360.0 - 180.0) < 20.0 then return true end
    local rear = GetModelDimensions(GetEntityModel(veh))
    return dropAt(veh, rear.y - TIGHT_AHEAD - GetEntitySpeed(veh) * 0.7)
end

local BOAT_SLOWS = 150.0

--- One the rules need, stuck with no player aboard: set on the nearest road. True once done.
local OUT_KEEP_MS = 90000
local SPEED_OUT, SPEED_TRACK = 9.0, 14.0                   -- m/s, by a yard and its track (at 18 they clipped the Ballas' parked cars at every turn)
--- The road with traffic that is soonest driven to from p, and how far that is (found 2026-12-24: the nearest on the map lay up
--- a cliff from the sawmill's track, and was another one every few metres).
local function nearestByRoad(p)
    local best, len
    for n = 1, 40, 2 do
        local ok, q = GetNthClosestVehicleNode(p.x, p.y, p.z, n, 0, 3.0, 0)
        if not ok then break end
        local l = CalculateTravelDistanceBetweenPoints(p.x, p.y, p.z, q.x, q.y, q.z)
        if l < 99999.0 and (not len or l < len) then best, len = q, l end
    end
    return best, len
end

local function ontoRoad(veh, x, p, to)
    if playerAboard(veh) then return false end
    local ok, node, hd = GetClosestVehicleNodeWithHeading(p.x, p.y, p.z, 0, 3.0, 0)
    -- (the track it is on, where the nearest road with traffic is another way altogether: found 2026-12-24, from the trail up
    -- to the getaway's cliff a bike was put on the river road, 60 m below)
    if not ok or #(node - p) > 40.0 then
        local okS, nodeS, hdS = sideRoad(p)
        if okS and (not ok or #(nodeS - p) < #(node - p) * 0.5) then ok, node, hd = okS, nodeS, hdS end
    end
    -- (a track is driven both ways: facing where it is going)
    if ok and to then
        local has, _, flags = GetVehicleNodeProperties(node.x, node.y, node.z)
        local a = math.rad(hd)
        if has and flags & 8 ~= 0 then
            -- (by the way there from a little further on and further back, a track up a mountain doubles back on itself; as the
            -- crow flies where GTA knows no way)
            local ax, ay = -math.sin(a) * 12.0, math.cos(a) * 12.0
            local on = CalculateTravelDistanceBetweenPoints(node.x + ax, node.y + ay, node.z, to.x, to.y, to.z)
            local back = CalculateTravelDistanceBetweenPoints(node.x - ax, node.y - ay, node.z, to.x, to.y, to.z)
            local wrong = ax * (to.x - node.x) + ay * (to.y - node.y) < 0.0
            if on < 99999.0 and back < 99999.0 and math.abs(on - back) > 1.0 then wrong = on > back end
            if wrong then hd = (hd + 180.0) % 360.0 end
        end
    end
    if not ok or #(node - p) >= 150.0 then ok, node, hd = sideRoad(p) end
    if not ok or #(node - p) >= 150.0 then return false end
    SetEntityCoords(veh, node.x, node.y, node.z + 0.5, false, false, false, false)
    SetEntityHeading(veh, hd)
    M.toGround(veh)
    wedged[veh], x.phase, x.wedgedIn, x.tightUntil, x.reverseUntil, x.backFrom = nil, nil, nil, nil, nil, nil
    unstick(x)
    return true
end

local ROOTED_MS, ROOTED_RANGE = 60000, 15.0
local CLOCK_UNSEEN_MS, CLOCK_ROOTED_MS = 12000, 25000
local ROAM_MS, ROAM_RANGE = 120000, 70.0   -- likewise, going to and fro in a wider place
local LOST_MS, OUT_MS = 10000, 40000       -- no further than ROOTED_RANGE for so long: to the nearest road, for so long
local rooted = {}                   -- vehicle -> { at, since, last }: driven, and no further than this from `at`
local roaming = {}                  -- vehicle -> { at, since }, by ROAM_RANGE

--- Is p on a track off the paved roads (GTA's road points say so: 1, off road)?
local function onTrack(p)
    local ok, node = GetClosestVehicleNode(p.x, p.y, p.z, 1, 3.0, 0)
    if not ok or #(node - p) > 30.0 then return false end
    local has, _, flags = GetVehicleNodeProperties(node.x, node.y, node.z)
    return (has == true or has == 1) and flags & 1 ~= 0
end

--- The roads of the whole way kept loaded for a long drive against a clock. GTA has only those near the player, and its
--- distances go by them: found 2026-12-24, from the city to the getaway's canyon it went 9.5 km round by the coast, where
--- there is a way of 6.1 (nextLeg). True once they are in.
local WAY_FAR, WAY_WIDE = 1500.0, 700.0
local ways = {}                     -- vehicle -> { x1, y1, x2, y2, till }
local loading = false

local function loadWay(veh, p, to)
    ways[veh] = { math.min(p.x, to.x) - WAY_WIDE, math.min(p.y, to.y) - WAY_WIDE, math.max(p.x, to.x) + WAY_WIDE,
                  math.max(p.y, to.y) + WAY_WIDE, now() + 3000 }
    if not loading then
        loading = true
        CreateThread(function()
            while true do
                local a
                for v, w in pairs(ways) do                    -- (one area a frame: round all of theirs)
                    if now() > w[5] then ways[v] = nil
                    elseif not a then a = { w[1], w[2], w[3], w[4] }
                    else a = { math.min(a[1], w[1]), math.min(a[2], w[2]), math.max(a[3], w[3]), math.max(a[4], w[4]) } end
                end
                if not a then break end
                Citizen.InvokeNative(0x07FB139B592FA687, a[1], a[2], a[3], a[4])      -- REQUEST_PATH_NODES_IN_AREA_THIS_FRAME
                Wait(0)
            end
            loading = false
        end)
    end
    local w = ways[veh]
    local loaded = AreNodesLoadedForArea(w[1], w[2], w[3], w[4])
    return loaded and loaded ~= 0
end

local function byRoad(a, b)
    return CalculateTravelDistanceBetweenPoints(a.x, a.y, a.z, b.x, b.y, b.z)
end

--- The next kilometre of the shortest way (its roads loaded): GTA's long-range driving still goes by the coast with them
--- in, so it is given the way a leg at a time: the point on a road some way off that is on it. nil: as GTA goes.
local LEG_NEAR, LEG_ON = 1200.0, 120.0

local function nextLeg(p, to)
    if flat(p, to) < LEG_NEAR then return nil end
    local best, sum
    for r = 700.0, 1000.0, 300.0 do
        for turn = 0, 15 do
            local a = math.rad(turn * 22.5)
            local ok, n = GetClosestVehicleNode(p.x + math.cos(a) * r, p.y + math.sin(a) * r, p.z, 0, 3.0, 0)
            if ok then
                local here, on = byRoad(p, n), byRoad(n, to)
                if here > 400.0 and here < 2500.0 and on < 99999.0 and (not sum or here + on < sum - 20.0) then best, sum = n, here + on end
            end
        end
    end
    -- (no nearer by road than from here: GTA doesn't know the way after all)
    if best and byRoad(best, to) < byRoad(p, to) then return best end
end

function A.drive(ped, it, x)
    local veh = entityOf(it.veh)
    if not veh then return end
    if GetVehiclePedIsIn(ped, false) ~= veh then return enter(ped, veh, true, x, it.keep) end
    if GetPedInVehicleSeat(veh, -1) ~= ped then
        if wheelFree(veh) then takeWheel(ped, veh, x) end
        return
    end
    if yieldWheel(ped, veh) then return end
    if M.aircraft(veh) then return M.fly(ped, veh, it, x) end      -- (client/flight.lua)
    if isBoat(veh) then                                              -- (GTA's boat driving: the road's takes it nowhere)
        local at = vec(it.to)
        if flat(GetEntityCoords(veh), at) <= math.max(it.radius or 4.0, 6.0) then return brake(ped, veh, x) end
        -- Leg by leg over open water (client/sea.lua: GTA's boat driving goes straight at its target, over a beach too)
        local leg, last = M.sail(veh, at, boatReach(it))
        if not leg then return end                                    -- (the way is still being worked out)
        local aground = stuck(x, veh, 6000)
        -- (creeping, or going round, on one spot: as good as aground for putting in)
        local p = GetEntityCoords(veh)
        if x.lingerVeh ~= veh or #(p - x.lingerP) > LINGER_RANGE then x.lingerVeh, x.lingerP, x.lingerAt = veh, p, now() end
        local lingers = now() - x.lingerAt > LINGER_MS
        if M.landed(veh, at, boatReach(it), leg, last, aground or lingers) then return brake(ped, veh, x) end
        if aground then
            unstick(x)
            x.aground = (x.aground or 0) + 1
            -- run ashore for good, no player aboard: set afloat where its way starts
            if x.aground >= 3 and not IsEntityInWater(veh) and not playerAboard(veh) and NetworkHasControlOfEntity(veh) then
                SetEntityCoords(veh, leg.x, leg.y, leg.z + 0.3, false, false, false, false)
                x.aground = 0
            end
        end
        -- (all it has on open water, slower toward the end of each leg: at 25 m/s throughout, Signal's bots brought Avi
        -- round the coast in seven minutes of the nine they have, 2026-12-24)
        local open = flat(p, leg) > BOAT_SLOWS
        if aground or x.issued ~= 'boat' or x.leg ~= leg or x.boatOpen ~= open or now() - (x.boatAt or 0) > 15000 then
            -- (111, their BCF_OPENOCEANSETTINGS: no route of the game's own, nor its navmesh's)
            TaskBoatMission(ped, veh, 0, 0, leg.x, leg.y, leg.z, 4,
                            open and math.max(GetVehicleEstimatedMaxSpeed(veh), 25.0) or 25.0, 786469, last and math.max((it.radius or 4.0) * 0.5, 4.0) or 10.0, 111)
            x.issued, x.boatAt, x.leg, x.boatOpen = 'boat', now(), leg, open
        end
        return
    end
    -- Wrecked (found 2026-11-23: shot to an engine health of -4000, the crew car was still "driven" for ten minutes
    -- in the Vagos camp): out. (Not one the rules still use, it.keep: server/bots.lua driveTo.)
    if not it.keep and (GetVehicleEngineHealth(veh) <= 0.0 or IsEntityOnFire(veh)) then return abandon(ped, veh, x) end
    if M.offShip(ped, veh) then x.issued, x.phase = 'drive', nil return end        -- (the Station's Casco: client/mocap.lua)
    local to = vec(it.to)
    local p = GetEntityCoords(veh)
    if it.area then to = areaRoad(veh, it.area, to, p) end
    local d = flat(p, to)
    -- The target's height: its own (the ground under it from above can be a bridge over it), but under a vehicle
    -- drop-off (it.flat: the Cargobob 15 m over its field) the ground there.
    local tz = it.flat and ground(to) or to.z
    -- there on the map and at its height (not on a bridge over it); a vehicle drop-off on the map only
    -- (it.stop: nearer still, for a drop-off that small, server/bots.lua dropStop)
    if d <= (it.stop or math.max(it.radius or 4.0, 3.0)) and (it.flat or math.abs(p.z - tz) < 4.0) then return brake(ped, veh, x) end
    -- Close to it and no nearer in ROUND_MS, going round and round (found 2026-12-22: Pacific Standard - Bikes ends in a
    -- yard 8 m under the street, and GTA's road driving circled the block for good): put there where no player sees it,
    -- and with none aboard, as the walk is.
    local c = circling[veh]
    if not c or flat(c.to, to) > 20.0 or d < c.best - 3.0 then
        c = { to = to, best = d, at = now() }
        circling[veh] = c
    end
    if c.last and now() - c.last > 5000 then c.at = now() end      -- (parked, or anything else meanwhile, is no driving)
    c.last = now()
    -- (a place indoors a car can't get into, a player aboard: stopped as near as it gets, for them to get out; found
    -- 2026-12-23, the Fleeca driver went round and round before the bank with the player in the car)
    -- (not one the rules use, it.keep: it may have to be driven inside)
    if not it.keep and d < INDOORS_NEAR and now() - c.at > INDOORS_MS and GetInteriorAtCoords(to.x, to.y, to.z + 0.5) ~= 0 and playerAboard(veh) then
        return brake(ped, veh, x)
    end
    if d < ROUND_NEAR and now() - c.at > ROUND_MS and unseen(ped) and NetworkHasControlOfEntity(veh) then
        local rider = false
        for s = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
            local o = GetPedInVehicleSeat(veh, s)
            if o ~= 0 and IsPedAPlayer(o) then rider = true end
        end
        if not rider then
            local ok, gz = GetGroundZFor_3dCoord(to.x, to.y, to.z + 2.0, false)
            SetEntityCoords(veh, to.x, to.y, (ok and gz or tz) + 0.5, false, false, false, false)
            SetVehicleForwardSpeed(veh, 0.0)
            M.toGround(veh)
            circling[veh] = nil
            return brake(ped, veh, x)
        end
    end
    -- Driven for ROOTED_MS and still here, whatever it tried (found 2026-12-24: Weed's Benson lay nose down in a gully, and
    -- backing off from the edge before it, over and over, never counted as wedged, below).
    local rt = rooted[veh]
    local paused = not rt or now() - rt.last > 5000             -- (it stood waiting, or was driven by nobody: both start anew)
    if paused or #(p - rt.at) > ROOTED_RANGE then
        rt = { at = p, since = now(), last = now() }
        rooted[veh] = rt
    end
    local rm = roaming[veh]
    if not rm or paused or #(p - rm.at) > ROAM_RANGE then
        rm = { at = p, since = now() }
        roaming[veh] = rm
    end
    rt.last = now()
    -- (against a clock there is no minute to lose: found 2026-12-24, a bike slid off the trail up to the getaway's cliff)
    local stuckMs = it.clock and (M.botUnseen(veh) and CLOCK_UNSEEN_MS or CLOCK_ROOTED_MS) or ROOTED_MS
    if (it.keep or it.clock) and (now() - rt.since > stuckMs or it.keep and now() - rm.since > ROAM_MS) and NetworkHasControlOfEntity(veh) then
        rooted[veh], roaming[veh] = nil, nil
        if ontoRoad(veh, x, p, to) then return end
    end
    if x.reverseUntil then
        if now() < x.reverseUntil and not (x.backFrom and backedEnough(veh, x)) then return end
        if x.backFrom then
            if NetworkHasControlOfEntity(veh) then SetVehicleForwardSpeed(veh, 0.0) end
            x.tightUntil = now() + TIGHT_MS
        end
        x.reverseUntil, x.phase, x.backFrom = nil, nil, nil
        unstick(x)
    end
    if offTheEdge(veh, x.tightUntil ~= nil) then
        -- (backwards on the other lock, a three-point turn; its nose is over nothing, so stopped dead first)
        if NetworkHasControlOfEntity(veh) then SetVehicleForwardSpeed(veh, 0.0) end
        -- (the same way round till it is out of the tight place: else it undoes its own turn)
        if not x.tightUntil then
            x.backLock = GetVehicleSteeringAngle(veh) >= 0.0 and REVERSE_RIGHT or REVERSE_LEFT
            local found, _, h = GetClosestVehicleNodeWithHeading(p.x, p.y, p.z, 1, 3.0, 0)
            local along = found and math.abs((GetEntityHeading(veh) - h + 180.0) % 360.0 - 180.0) < 90.0
            x.roadOut = found and (along and (h + 180.0) % 360.0 or h) or nil
        end
        TaskVehicleTempAction(ped, veh, x.backLock, BACK_MS)
        x.phase, x.backFrom, x.reverseUntil = nil, now(), now() + BACK_MS
        x.tightUntil = x.reverseUntil + TIGHT_MS
        return
    end
    if x.tightUntil then
        if now() < x.tightUntil then
            if x.phase then SetDriveTaskCruiseSpeed(ped, TIGHT_SPEED) end
        else
            x.tightUntil, x.phase = nil, nil                -- (told again, at its own speed)
        end
    end
    if x.phase and x.phase ~= 'brake' and GetEntitySpeed(veh) < 1.0 and stuck(x, veh, 4000) then
        if x.phase == 'road' then x.roadStuck = (x.roadStuck or 0) + 1 end
        if x.phase == 'near' or x.phase == 'far' then
            local k = x.phase
            x.wedgedIn = x.wedgedIn or {}
            local w = x.wedgedIn[k]
            if not w or flat(p, w.at) > 60.0 then w = { n = 0, at = p } x.wedgedIn[k] = w end
            w.n = w.n + 1
            -- (the long-range task over with the car standing: no use trying it again here)
            if k == 'far' and GetScriptTaskStatus(ped, 0x21D33957) == 7 then w.n = math.max(w.n, 3) end
        end
        -- Wedged: six back-offs within WEDGED_RANGE of the first, counted for the car (each new intent starts x afresh:
        -- found 2026-11-23, the crew car stuck in the Vagos camp for 18 minutes, its driver told to drive and to wait
        -- by turns every half minute): given up, and the crew goes on foot or finds another.
        local wg = wedged[veh]
        if not wg or #(p - wg.from) > WEDGED_RANGE then
            wg = { from = p, n = 0 }
            wedged[veh] = wg
        end
        wg.n = wg.n + 1
        -- (twice in one place: something is parked across its road, and GTA's driving backs off and drives into it again;
        -- found 2026-12-24, a Ballas car on the sawmill's track, 80 s: round it, client/wayout.lua)
        if wg.n >= 2 then x.roundUntil = now() + 6000 end
        if wg.n >= 6 and not it.keep then return abandon(ped, veh, x) end
        -- One the rules still need, wedged eight times with no player aboard: set on the nearest road (found
        -- 2026-11-24: the Kuruma came down the car park's ramps to a level GTA's road driving finds no way out of,
        -- the task standing still whichever way the car faced, for nine minutes).
        if wg.n >= 8 and NetworkHasControlOfEntity(veh) then
            if ontoRoad(veh, x, p, to) then return end
        end
        -- Back off and try again: their brake-and-reverse, with a push back (found 2026-11-22: with temp action 28
        -- the Kuruma stayed nosed into a parked car on the car park's roof for 25 minutes), steering one way and the
        -- other on alternate tries.
        x.backOffs = (x.backOffs or 0) + 1
        TaskVehicleTempAction(ped, veh, x.backOffs % 2 == 1 and 3 or 5, 1500)
        if NetworkHasControlOfEntity(veh) then SetVehicleForwardSpeed(veh, -4.0) end
        x.reverseUntil = now() + 1600
        return
    end
    -- A target off the road (no road within 30 m of it: the Cargobob over its field) is driven at in a straight
    -- line from further out: GTA's road driving stops at the road's end (found 2026-11-21: 130 m short, shot at).
    if x.offRoadFor ~= it.seq then
        local found, node = GetClosestVehicleNode(to.x, to.y, to.z, 1, 3.0, 0)
        x.offRoad, x.offRoadFor = not found or flat(node, to) > 30.0, it.seq
    end
    -- Straight at it only where the roads don't go (the Cargobob's field), or for the last 12 m on its level:
    -- toward a target the roads reach, twice the straight line went off a bridge's end into the parapet above
    -- it (found 2026-11-21 at Lester's factory). Elsewhere GTA's own driving finds the way in.
    local rise = math.abs(p.z - tz)
    if GetEntitySpeed(veh) < 1.0 then x.slowSince = x.slowSince or now() else x.slowSince = nil end
    if d > 80.0 then x.flatNear = nil end
    local phase
    -- (a way of driving wedged three times in one place is not used again until 60 m on. The straight line: GTA's own
    -- driving instead; found 2026-11-24, from the car park's top deck the Kuruma drove straight at the off-road
    -- drop-off 133 m off, into the deck's edge, and backed off and tried again for seven minutes, and the road
    -- driving finds the ramp down. The long-range driving: the short-range one; the same day, from the same deck, the
    -- long-range task ended at once every time, for ten minutes)
    local function wedgedIn(k)
        local w = x.wedgedIn and x.wedgedIn[k]
        return w and w.n >= 3 and flat(p, w.at) < 60.0
    end
    if x.offRoad and d <= 300.0 and rise < 6.0 and not (wedgedIn('near') and d > 30.0) then
        phase = d > 30.0 and 'near' or 'close'
    elseif d <= 12.0 and rise < 2.5 then
        phase = 'close'
    elseif (x.roadStuck or 0) >= 2 and d <= 40.0 and rise < 3.0 then
        phase = 'near'                                 -- the road driving gave up short of it (a yard's gate)
    elseif it.flat and d <= 60.0 and (x.flatNear or (x.slowSince and now() - x.slowSince > 3000)) then
        x.flatNear = true                              -- (until it is further off again)
        -- A vehicle drop-off (the Cargobob) hanging over ground the roads don't reach, the road driving stopped at
        -- the road (found 2026-11-22: a bots' run, the Cargobob ended its route over a hillside 16 m from the road
        -- and 20 m above it, the Kuruma sat on the road for 18 minutes): straight at it, up the slope.
        phase = 'near'
    else
        phase = d > 90.0 and not wedgedIn('far') and 'far' or 'road'
    end
    -- By the roads with traffic only, from a yard or a track that is none: out to the nearest of them first (found
    -- 2026-12-24: Weed's truck went round the sawmill for four minutes looking for a way that wasn't closed to it).
    -- And from any place off them where it gets nowhere (found the same day: the Station's quay, whose ways GTA's driving
    -- to a goal 6 km off doesn't find: it steered straight for it, into a crane and at the water, for four minutes under
    -- fire).
    local out
    if d > 90.0 and (phase == 'far' or phase == 'road') then
        local ok, node = GetClosestVehicleNode(p.x, p.y, p.z, 0, 3.0, 0)
        local dn = ok and #(node - p) or 0.0
        if dn > 25.0 and now() - rt.since > LOST_MS then x.outUntil = now() + OUT_MS end
        if x.outUntil and (now() > x.outUntil or dn <= 10.0) then x.outUntil = nil end
        if dn > 0.0 and (x.outUntil or it.area and dn > (x.phase == 'out' and 25.0 or 60.0)) then
            phase = 'out'
            local o = x.outTo
            if not o or now() - o.at > OUT_KEEP_MS or flat(o.p, p) < 12.0 then
                local q, l = nearestByRoad(p)
                o = { p = q or node, len = l or dn, at = now() }
                x.outTo, x.phase = o, nil                       -- (told anew)
            end
            out = o
        end
    end
    -- In a yard with no road in it: by the way felt out of it (client/wayout.lua).
    local round = x.roundUntil and now() < x.roundUntil and (out and out.p or to) or nil
    local way = d > (round and 45.0 or 90.0) and (phase == 'far' or phase == 'road' or phase == 'out') and M.wayOut(veh, round)
    if way == false and GetEntitySpeed(veh) < 1.0 and (phase == 'far' or phase == 'road' or phase == 'out') then return end
    if way then
        phase = 'way'
        if not x.wayTo or flat(way, x.wayTo) > 1.0 then x.wayTo, x.retaskAt = way, 0 end
    end
    -- (on to a track or off it: told anew, how fast)
    if phase == 'far' and x.phase == 'far' and now() - (x.trackAt or 0) > 1000 then
        x.trackAt = now()
        if onTrack(p) ~= x.track then x.retaskAt = 0 end
    end
    if phase == 'far' and it.clock and d > WAY_FAR then
        local loaded = loadWay(veh, p, to)
        if not loaded then x.leg = nil
        elseif not x.leg or x.leg.to ~= it.seq or x.leg.at and flat(p, x.leg.at) < LEG_ON or not x.leg.at and now() - x.leg.since > 10000 then
            x.leg = { to = it.seq, at = nextLeg(p, to), since = now() }
            x.retaskAt = 0
        end
    elseif x.leg then
        x.leg, x.retaskAt = nil, 0
    end
    if phase ~= x.phase or (x.retaskAt and now() > x.retaskAt) then
        x.phase = phase
        if phase ~= 'far' then SetDriverRacingModifier(ped, 0.0) SetDriverAggressiveness(ped, 0.0) end
        if phase == 'far' then
            -- (against a clock as a racer drives: measured 2026-12-24, five Bensons side by side on the coast road for 40 s,
            -- 850 m with both of these at 1 and 490 at best without; Weed's clock ran out 2.5 km short)
            local hurry = it.area or it.clock
            -- (not on a track: measured the same day, six bikes up the trail to the getaway's cliff; both that raced went off
            -- its first bend, for good, and one held to 25 m/s was the first of the others up, in 66 s)
            x.track = onTrack(p)
            local race = hurry and not x.track
            SetDriverRacingModifier(ped, race and 1.0 or 0.0)
            SetDriverAggressiveness(ped, race and 1.0 or 0.0)
            local speed = x.track and SPEED_TRAIL or hurry and SPEED_LONG or SPEED_ROAD
            local style = it.area and STYLE_TRAFFIC or STYLE_ROAD
            local leg = x.leg and x.leg.at
            if leg then                                     -- (the long-range task drove past one, and off to the east)
                TaskVehicleDriveToCoord(ped, veh, leg.x, leg.y, leg.z, speed, 0, GetEntityModel(veh), style, 20.0, 0.0)
            else
                TaskVehicleDriveToCoordLongrange(ped, veh, to.x, to.y, to.z, speed, style, 20.0)
            end
            x.retaskAt = now() + 30000
        elseif phase == 'way' then
            TaskVehicleDriveToCoord(ped, veh, x.wayTo.x, x.wayTo.y, x.wayTo.z, 7.0, 0, GetEntityModel(veh), STYLE_DIRECT, 2.0, 0.0)
            x.retaskAt = now() + 4000
        elseif phase == 'out' then
            if out.len < 100.0 then
                TaskVehicleDriveToCoord(ped, veh, out.p.x, out.p.y, out.p.z, SPEED_OUT, 0, GetEntityModel(veh), STYLE_ROAD, 4.0, 0.0)
                x.retaskAt = now() + 8000
            else
                TaskVehicleDriveToCoordLongrange(ped, veh, out.p.x, out.p.y, out.p.z, SPEED_OUT, STYLE_ROAD, 10.0)
                x.retaskAt = now() + 30000
            end
        elseif phase == 'road' then
            TaskVehicleDriveToCoord(ped, veh, to.x, to.y, tz, 8.0, 0, GetEntityModel(veh), STYLE_ROAD, 2.0, 0.0)
            x.retaskAt = now() + 8000
        else
            local z = tz
            -- (GTA's driving has arrived when the car's nose has, found 2026-12-23: the Casco stopped 2.3 m short of a
            -- drop-off 2 m wide, its nose on it. For one that small it aims past it by the nose's length.)
            local ax, ay = to.x, to.y
            if it.stop and phase == 'close' and d > 0.5 then
                local _, front = GetModelDimensions(GetEntityModel(veh))
                ax, ay = to.x + (to.x - p.x) / d * front.y, to.y + (to.y - p.y) / d * front.y
            end
            TaskVehicleDriveToCoord(ped, veh, ax, ay, z, phase == 'near' and (d > 90.0 and 20.0 or 14.0) or it.stop and 4.0 or 6.0, 0, GetEntityModel(veh), STYLE_DIRECT,
                                    it.stop and it.stop * 0.5 or math.max((it.radius or 4.0) * 0.5, 1.5), 0.0)
            x.retaskAt = now() + 5000
        end
        x.issued = 'drive'
    end
    -- (quicker once it is on a track, where little is parked in the way: found 2026-12-24, Weed's truck crept the 500 m from the
    -- sawmill to the main road and ran out of time)
    if phase == 'out' then SetDriveTaskCruiseSpeed(ped, IsPointOnRoad(p.x, p.y, p.z, veh) and SPEED_TRACK or SPEED_OUT) end
end

--- A helicopter keeping with the vehicle the bot's team protects (client/flight.lua), else with the crew on foot.
function A.escort(ped, it, x)
    local veh, target = entityOf(it.veh), entityOf(it.target)
    if not veh or not target then return end
    if GetVehiclePedIsIn(ped, false) ~= veh then return enter(ped, veh, true, x) end
    if GetPedInVehicleSeat(veh, -1) ~= ped then return end
    M.escort(ped, veh, target, x)
end

--- Lose the cops: away as fast as the car goes, GTA's own wandering escape.
function A.escape(ped, it, x)
    local veh = entityOf(it.veh)
    if not veh or GetPedInVehicleSeat(veh, -1) ~= ped then return end
    if yieldWheel(ped, veh) then return end
    if GetVehicleEngineHealth(veh) <= 0.0 or IsEntityOnFire(veh) then return abandon(ped, veh, x) end   -- (a wreck: out)
    if x.issued ~= 'escape' or stuck(x, veh, 6000) then
        unstick(x)
        TaskVehicleDriveWander(ped, veh, 40.0, STYLE_ROAD)
        x.issued = 'escape'
    end
end

--- Walk to `to` (within). Where GTA's navmesh has no way there (found 2026-11-22: the Fleeca vault, whose door is a
--- plain object the mission turns by hand: the navigation task ended at once, every time, for 20 minutes), a straight
--- walk after 20 s, and after 35 s the bot is put there out of sight, after 50 s whatever (as getting into a car).
local function approach(ped, to, within, x)
    if IsPedInAnyVehicle(ped, false) then leave(ped, x) return false end
    x.leaving = nil
    local d = #(GetEntityCoords(ped) - to)
    if d <= within then
        x.approachTo, x.approachAt = nil, nil
        return true
    end
    if not x.approachTo or #(x.approachTo - to) > 1.0 then x.approachTo, x.approachAt = to, now() end
    local waited = now() - x.approachAt
    if waited > 50000 or (waited > 35000 and unseen(ped)) then
        ClearPedTasksImmediately(ped)
        SetEntityCoords(ped, to.x, to.y, to.z - 1.0, false, false, false, false)
        x.approachTo, x.approachAt, x.issued = nil, nil, nil
        return false
    end
    if x.issued ~= 'approach' or stuck(x, ped, 6000) then
        unstick(x)
        if waited > 20000 then
            TaskGoStraightToCoord(ped, to.x, to.y, to.z, 1.0, 8000, 0.0, within * 0.6)
        else
            TaskFollowNavMeshToCoord(ped, to.x, to.y, to.z, 3.0, -1, within * 0.6, 0, 0.0)
        end
        x.issued = 'approach'
    end
    return false
end

--- A place on the bot's own floor with a clear line to something it has to hit (a camera up on a wall), the nearest to it.
local function shootingSpot(ped, e)
    local tp, here = GetEntityCoords(e), GetEntityCoords(ped)
    local best, bestD
    for _, r in ipairs({ 5.0, 8.0, 12.0, 16.0 }) do
        for a = 0, 330, 30 do
            local x, y = tp.x + math.cos(math.rad(a)) * r, tp.y + math.sin(math.rad(a)) * r
            local ok, gz = GetGroundZFor_3dCoord(x, y, here.z + 0.5, false)
            if ok and math.abs(gz + 1.0 - here.z) < 1.5 then
                local from = vector3(x, y, gz + 1.6)
                local to = tp + (from - tp) / #(from - tp) * 0.4                -- (just short of the thing itself)
                local ray = StartExpensiveSynchronousShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z, 1 | 16, e, 7)
                local _, hit = GetShapeTestResult(ray)
                local d = #(vector3(x, y, gz + 1.0) - here)
                if (hit == 0 or hit == false) and (not bestD or d < bestD) then best, bestD = vector3(x, y, gz + 1.0), d end
            end
        end
    end
    return best
end

--- Shoot an object out (the cameras): from where it has a clear line, its gun on it, a single shot at a time. The
--- shot is GTA's (TaskShootAtCoord, which a ceiling camera can be missed by) with a round sent at the object's
--- centre alongside it, so a shot that should hit does.
function A.shoot(ped, it, x)
    local e = entityOf(it.target)
    if not e then return end
    local tp = GetEntityCoords(e)
    local d = #(GetEntityCoords(ped) - tp)
    local clear = HasEntityClearLosToEntity(ped, e, 17)
    -- (at the spot picked for its clear line it fires, whatever GTA's own check from its body says)
    local there = x.shootFrom and #(GetEntityCoords(ped) - x.shootFrom) < 1.6
    if (d > 22.0 or (not clear and d > 5.0)) and not there then
        if x.issued == 'aim' then x.issued = nil end
        -- (never to the thing's own place, up on its wall: the walk's last resort put the bot there)
        if not x.shootFrom or now() - (x.shootAt or 0) > 20000 then
            x.shootFrom, x.shootAt = shootingSpot(ped, e) or vector3(tp.x, tp.y, GetEntityCoords(ped).z), now()
        end
        approach(ped, x.shootFrom, 1.2, x)
        return
    end
    if HasPedGotWeapon(ped, RIFLE, false) then SetCurrentPedWeapon(ped, RIFLE, true) end
    if x.issued ~= 'aim' then
        TaskAimGunAtCoord(ped, tp.x, tp.y, tp.z, -1, false, false)
        x.issued, x.fireAt = 'aim', now() + 900
    end
    if now() >= (x.fireAt or 0) then
        TaskShootAtCoord(ped, tp.x, tp.y, tp.z, 600, FIRING_SINGLE)
        local w = GetCurrentPedWeaponEntityIndex(ped)
        local from = w ~= 0 and GetEntityCoords(w) or GetPedBoneCoords(ped, 57005, 0.0, 0.0, 0.0)
        local dir = tp - from
        from = from + dir / math.max(#dir, 0.01) * 0.6
        ShootSingleBulletBetweenCoordsIgnoreEntity(from.x, from.y, from.z, tp.x, tp.y, tp.z, 50, true, RIFLE, ped, true, false, 1000.0, ped)
        -- A container's lock: the shot is the bot's, which the players' lock test doesn't see; its owner says so.
        if it.lockOf and (clear or there) then TriggerServerEvent('pd_mission:server:lockShot', it.lockOf, Entity(ped).state.pdBot and Entity(ped).state.pdBot.id) end
        x.fireAt = now() + 1200
        x.issued = nil                                  -- back to aiming after the shot
    end
end

local FIGHT_RANGE = 90.0
local BLIND_MS = 8000                   -- fighting with no sight of its target this long: closer
local STALL_MS = 20000                  -- nothing coming of a fight this long: closer, for a line of fire
-- (the walk's own task: found 2026-11-26, the wait read GO_STRAIGHT_TO_COORD's, never running, and the walk was
-- replaced by the fight the next tick, so a bot told to close in never moved)
local NAVMESH_TASK = joaat('SCRIPT_TASK_FOLLOW_NAV_MESH_TO_COORD')

local DETOUR_MS = 25000                  -- the long way round to a target takes this long at most

--- On its way round to a target it can't get a line to: no climbing or ladders, so it doesn't end up on a roof.
local function goRound(ped, x, on)
    if (x.round ~= nil) == on then return end
    x.round = on and now() or nil
    SetPedPathCanUseClimbovers(ped, not on)
    SetPedPathCanUseLadders(ped, not on)
end

local BLAST_CLEAR = 14.0                    -- a vehicle is shot to pieces from at least this far

--- A place to shoot a standing car's engine from: on the engine's side of it or beside it (its nose may hang over a
--- ledge, as the Station's police cruiser does), clear of the blast, with a clear line to the engine. The nearest of those
--- not tried yet (`tried`), more from the front rather than the side.
local WRECK_FROM, WRECK_TRY_MS, WRECK_AGAIN_MS = { 17.0, 14.5 }, 12000, 3000
local WRECK_ANGLES = { 0, 20, -20, 40, -40, 60, -60, 80, -80, 100, -100 }
local function wreckSpot(ped, e, engine, tried)
    local back = GetOffsetFromEntityGivenWorldCoords(e, engine.x, engine.y, engine.z).y < 0.0 and -1.0 or 1.0
    local here, best, bestAt, bestKey = GetEntityCoords(ped), nil, nil, nil
    for _, r in ipairs(WRECK_FROM) do
        for _, deg in ipairs(WRECK_ANGLES) do
            local key, a = r * 1000 + deg, math.rad(deg)
            local at = GetOffsetFromEntityInWorldCoords(e, math.sin(a) * r, math.cos(a) * r * back, 0.0)
            local ok, gz = GetGroundZFor_3dCoord(at.x, at.y, engine.z + 2.0, false)
            if not tried[key] and ok and math.abs(gz - engine.z) < 3.0 then
                local ray = StartExpensiveSynchronousShapeTestLosProbe(at.x, at.y, gz + 1.5, engine.x, engine.y, engine.z, 1 | 16, e, 7)
                local _, hit = GetShapeTestResult(ray)
                local spot = vector3(at.x, at.y, gz + 1.0)
                local cost = #(spot - here) + math.abs(deg) * 0.1
                if (hit == 0 or hit == false) and (not best or cost < best) then best, bestAt, bestKey = cost, spot, key end
            end
        end
    end
    if bestKey then tried[bestKey] = true end
    return bestAt
end

--- Is anybody alive in the vehicle? (Then it is shot at from where the bot stands, not walked up to.)
local function manned(e)
    for s = -1, GetVehicleMaxNumberOfPassengers(e) - 1 do
        local o = GetPedInVehicleSeat(e, s)
        if o ~= 0 and not IsPedDeadOrDying(o, true) then return true end
    end
    return false
end

--- A standing car to destroy: its engine shot out, from the engine's side. Only a dead engine counts (server/rules.lua
--- entityGone), and rounds at the car's middle, or from its other end, never reach it (found 2026-12-23: two bots emptied
--- their guns into the Station's police cruiser for ten minutes, its bodywork at 0 and its engine at 893). False where
--- there is no such place.
local function wreck(ped, e, x)
    local bone = GetEntityBoneIndexByName(e, 'engine')
    local engine = bone ~= -1 and GetWorldPositionOfEntityBone(e, bone) or GetOffsetFromEntityInWorldCoords(e, 0.0, 1.5, 0.1)
    local hp = GetVehicleEngineHealth(e)
    if not x.wreckHp or hp < x.wreckHp - 1.0 then x.wreckHp, x.wreckAt = hp, now() end
    -- (none found: looked for again now and then, the ground there may not have loaded yet)
    if x.wreckSpot == nil or x.wreckSpot and now() - x.wreckAt > WRECK_TRY_MS and x.issued == 'wreck'
        or x.wreckSpot == false and now() - x.wreckAt > WRECK_AGAIN_MS then
        -- (nothing coming of it from here: from another side)
        x.wreckTried = x.wreckTried or {}
        local spot = wreckSpot(ped, e, engine, x.wreckTried)
        if not spot then x.wreckTried = {} end                           -- (all tried: round again)
        x.wreckSpot, x.wreckAt = spot or x.wreckSpot or false, now()
        if x.wreckSpot then x.issued = nil end
    end
    if not x.wreckSpot then return false end
    if x.issued ~= 'wreck' and not approach(ped, x.wreckSpot, 2.0, x) then
        x.wreckAt = now()
        return true
    end
    if x.issued ~= 'wreck' or now() - x.fireAt > 3000 then
        TaskShootAtCoord(ped, engine.x, engine.y, engine.z, 3500, joaat('FIRING_PATTERN_FULL_AUTO'))
        x.issued, x.fireAt = 'wreck', now()
    end
    return true
end

function A.fight(ped, it, x)
    local e = entityOf(it.target)
    if not e then return end
    -- At a helicopter's controls (the Buzzard guarding the Velum: server/bots.lua): with its guns (client/flight.lua).
    local mine = GetVehiclePedIsIn(ped, false)
    if it.air and mine ~= 0 and GetPedInVehicleSeat(mine, -1) == ped and M.aircraft(mine) == 'heli' then
        return M.attack(ped, mine, e, x)
    end
    weaponFor(ped)
    -- An enemy on foot is fought on foot: out of the car first (found 2026-11-22: told to fight from the car it came
    -- in, the bot at the wheel drove at the Vagos into the middle of their camp).
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 and IsEntityAPed(e) and not IsPedInAnyVehicle(e, false) and not IsEntityInAir(veh)
        and GetVehicleClass(veh) ~= 15 and GetVehicleClass(veh) ~= 16 then
        leave(ped, x)
        x.issued = nil
        return
    end
    -- A vehicle to destroy: out of it, if it came in it, and clear of it before it blows up (found 2026-12-23: told to
    -- destroy the police cruiser they had brought, the Station's crew sat in it for good).
    if IsEntityAVehicle(e) then
        if veh == e then
            leave(ped, x)
            x.issued = nil
            return
        end
        local p, at = GetEntityCoords(ped), GetEntityCoords(e)
        if not M.aircraft(e) and not isBoat(e) and GetEntitySpeed(e) < 1.0 and GetVehicleEngineHealth(e) > 0.0
            and flat(p, at) < FIGHT_RANGE and not manned(e) and wreck(ped, e, x) then
            return
        end
        if veh == 0 and flat(p, at) < BLAST_CLEAR then
            if x.issued ~= 'clear' or now() - x.clearAt > 5000 then
                -- (a new way each try, if the last was walled off)
                x.clearTry = x.issued == 'clear' and x.clearTry + 1 or 0
                local a = math.atan(p.y - at.y, p.x - at.x) + math.rad(x.clearTry * 70.0)
                local r = BLAST_CLEAR + 6.0
                TaskFollowNavMeshToCoord(ped, at.x + math.cos(a) * r, at.y + math.sin(a) * r, at.z, 2.0, -1, 1.0, 0, 0.0)
                x.issued, x.clearAt = 'clear', now()
            end
            return
        end
    end
    -- Swimming, it can't fight: ashore first (found 2026-12-24: two of the Signal's crew trod water off the island for ten
    -- minutes, called back to their targets each time they had swum a few metres).
    if veh == 0 and (IsPedSwimming(ped) or x.issued == 'ashore') and ashore(ped, GetEntityCoords(e), x) then return end
    -- Out of combat with its target still alive, it goes back to it (found 2026-11-22: a bot standing 48 m from a Vago
    -- it could see, its combat task over, not firing until the 20 s stuck check came round).
    local idle = IsEntityAPed(e) and not IsPedDeadOrDying(e, true) and not IsPedInCombat(ped, 0)
        and now() - (x.fightAt or 0) > 2000
    -- (or in combat with no sight of it for BLIND_MS: found 2026-11-26, sent at a NOOSE behind the prison gate's wall
    -- 40 m off, the bot held its 12 m of ground in combat with nobody it could see, for minutes, and the crew car with
    -- Rashkovsky waited for it)
    if IsEntityAPed(e) and not IsPedDeadOrDying(e, true) and HasEntityClearLosToEntity(ped, e, 17) ~= 1 then
        x.blindSince = x.blindSince or now()
        if now() - x.blindSince > BLIND_MS and now() - (x.fightAt or 0) > BLIND_MS then idle = true end
    else
        x.blindSince = nil
    end
    -- (and when nothing comes of the fight in STALL_MS, its target untouched and no shot of its own fired (one shot
    -- first, it.focus: its target untouched): closer, for a line of fire, as a player moves for a better shot; found
    -- 2026-11-26, a bot in cover at a corner of the prison yard's buildings with its NOOSE in sight past the corner never
    -- fired in five minutes, and the crew with Rashkovsky waited for it)
    local stalled = false
    if IsEntityAPed(e) and not IsPedDeadOrDying(e, true) then
        local hurt = GetEntityHealth(e) + GetPedArmour(e)
        if x.targetHp ~= hurt or x.targetOf ~= e then x.targetHp, x.targetOf, x.unhurtSince = hurt, e, now() end
        local ammo = GetAmmoInPedWeapon(ped, GetSelectedPedWeapon(ped))
        if x.ammoSeen ~= ammo then x.ammoSeen, x.firedAt = ammo, now() end
        if now() - x.unhurtSince > STALL_MS and now() - (x.fightAt or 0) > STALL_MS
            and (it.focus or now() - x.firedAt > STALL_MS) then
            idle, stalled, x.unhurtSince = true, true, now()
        end
    end
    -- Closing on a target it can't see: the walk runs its course (8 s, or until in combat) before fighting again.
    -- (the long way round: until it sees its target from close enough)
    if x.round then
        local seen = not IsPedDeadOrDying(e, true) and HasEntityClearLosToEntity(ped, e, 17) == 1
            and #(GetEntityCoords(e) - GetEntityCoords(ped)) < 35.0 and not IsPedSwimming(ped)
        if x.issued == 'closing' and not seen and not IsPedDeadOrDying(e, true) and now() - x.round < DETOUR_MS
            and (now() - x.round < 1000 or GetScriptTaskStatus(ped, NAVMESH_TASK) ~= 7) then
            return
        end
        goRound(ped, x, false)
        x.issued = nil
    end
    if x.issued == 'closing' and not IsPedInCombat(ped, 0) and now() - x.fightAt < 8000
        and GetScriptTaskStatus(ped, NAVMESH_TASK) ~= 7 then
        return
    end
    if x.issued ~= 'fight' or idle or stuck(x, ped, 20000) then
        unstick(x)
        x.fightAt = now()
        if IsEntityAPed(e) then
            -- Holding its ground where it opened fire (and the cover about it), not closing on the target.
            local here = GetEntityCoords(ped)
            -- (its combat over again with the target still far off: walked 20 m nearer it; found 2026-11-24, the
            -- Plane setup's ground team held 60 m from the Vagos with nobody to see, for twenty minutes, and moving
            -- the defensive area alone moved nobody: a combat task with no one in sight ends at once)
            local te = GetEntityCoords(e)
            -- (only toward one on its own level: found 2026-11-26, walked toward NOOSE up on the prison yard's roofs,
            -- bots climbed up after them and died falling off, as hurt as they were)
            -- (or up a slope to it: found 2026-12-23, Signal's last cop stood 4.5 m up the island's hillside, out of sight,
            -- and the four bots under it waited for good)
            -- (never warped there: their Time is the time before a warp, and 8 s of it put bots 20 m on, through
            -- whatever stood between; found 2026-11-26 in Rockstar's notes on the native)
            -- (the last way in took it nowhere: another one in turn, the paths round, then a spot with a clear line; found
            -- 2026-12-24, three of Signal's crew walked at the wall of the island's hut for minutes, 5 m short of a cop behind it)
            x.way = idle and (x.wayFrom and #(here - x.wayFrom) < 2.5 and ((x.way or 0) + 1) % 3 or 0) or nil
            x.wayFrom = idle and here or nil
            if x.way == 2 and #(te - here) < 40.0 then
                local spot = shootingSpot(ped, e)
                if spot and #(spot - here) > 2.0 then
                    goRound(ped, x, true)
                    TaskFollowNavMeshToCoord(ped, spot.x, spot.y, spot.z, 2.0, -1, 1.0, 0, 0.0)
                    x.issued = 'closing'
                    return
                end
            end
            if idle and x.way ~= 1 and #(te - here) > ((x.blindSince or stalled) and 12.0 or 35.0)
                and (math.abs(te.z - here.z) < 4.0 or slopes(here, te)) then
                local to = here + (te - here) / #(te - here) * math.min(20.0, #(te - here) - 8.0)
                TaskFollowNavMeshToCoord(ped, to.x, to.y, to.z, 2.0, -1, 2.0, 0, 0.0)
                x.issued = 'closing'
                return
            end
            -- (neither level with it nor up a slope, or close but walled off: the whole way to it by the paths, round
            -- whatever is between; found 2026-12-23, Signal's last two cops stood on the island 10 m over one bot and out
            -- of sight of two more across the inlet, none of them near enough in height to close in, and all four stood
            -- still until the time ran out)
            if (idle and x.blindSince and now() - x.blindSince > BLIND_MS or stalled) and #(te - here) > 3.0 and not IsPedInAnyVehicle(e, false) then
                goRound(ped, x, true)
                TaskFollowNavMeshToCoord(ped, te.x, te.y, te.z, 2.0, -1, 2.0, 0, 0.0)
                x.issued = 'closing'
                return
            end
            local hold = x.backAt or here       -- (falling back: fallBack())
            SetPedSphereDefensiveArea(ped, hold.x, hold.y, hold.z, x.backAt and 8.0 or 12.0, false, false)
            -- Among enemies, GTA's own choice of whom to shoot (those it can see), the server's target only placing
            -- the bot (found 2026-11-22: all three bots on one Vago in a car 60 m off with no line to him, two
            -- firing a shot every few seconds, the third not in combat at all). A target it doesn't hate (one to
            -- kill that isn't an enemy) is fought on its own.
            -- (one shot first, a threat to a friend the crew looks after: it.focus, server/bots.lua wardOf)
            if GetRelationshipBetweenPeds(ped, e) == 5 and not it.focus then
                TaskCombatHatedTargetsAroundPed(ped, FIGHT_RANGE, 0)
            else
                TaskCombatPed(ped, e, 0, 16)
            end
        else
            TaskShootAtEntity(ped, e, -1, joaat('FIRING_PATTERN_FULL_AUTO'))
        end
        x.issued = 'fight'
    end
end

--- Crowd control: close to the hostage it is told to keep an eye on, its gun on them; now and then a shot in the air.
--- Whom, and what that does to them, is the server's (server/crowd.lua).
function A.crowd(ped, it, x)
    local e = entityOf(it.target)
    if not e then return end
    if not approach(ped, GetEntityCoords(e), 5.5, x) then
        x.aimAt = nil                                   -- (its gun up again when it is back)
        return
    end
    if HasPedGotWeapon(ped, RIFLE, false) then SetCurrentPedWeapon(ped, RIFLE, true) end
    if it.shot and x.airShot ~= it.turn then
        x.airShot, x.aimAt, x.issued = it.turn, nil, 'aiming'
        x.airTill = now() + 1500
        local p = GetOffsetFromEntityInWorldCoords(ped, 0.3, 1.2, 3.5)
        TaskShootAtCoord(ped, p.x, p.y, p.z, 1200, joaat('FIRING_PATTERN_SINGLE_SHOT'))
    elseif x.aimAt ~= e and now() >= (x.airTill or 0) then
        TaskAimGunAtEntity(ped, e, -1, false)
        x.aimAt, x.issued = e, 'aiming'
    end
end

local function dropProp(x)
    if x.prop and DoesEntityExist(x.prop) then DeleteEntity(x.prop) end
    x.prop = nil
end

--- At an object's minigame: in front of it, facing it, at work (the drill in hand for the deposit boxes, their
--- drilling animation; hands at it for the rest). The server times it (server/bots.lua).
function A.work(ped, it, x)
    local e = entityOf(it.target)
    if not e then return end
    local op = GetEntityCoords(e)
    if not x.spot then
        local spot
        if it.game == 'DRILLING' then
            -- In front of the deposit box, as their driller stands (client/drill.lua: the object's -y side, by the
            -- scene node). Found 2026-11-22: from the side it came from, the spot was behind the vault's wall and
            -- the bot walked at it for 20 minutes.
            spot = GetOffsetFromEntityInWorldCoords(e, -0.175, -0.9, 0.0)
        elseif it.game == 'HUMANE_LABS_SYNC' or it.game == 'BLOW_DOOR' then
            spot = GetOffsetFromEntityInWorldCoords(e, 0.0, it.game == 'BLOW_DOOR' and -1.0 or -0.7, 0.0)     -- (in front of it, as theirs)
        elseif it.game == 'CASH_GRAB' then
            spot = M.trolleySpot(e)                        -- (nil until its animation is loaded: asked again)
            if not spot then return end
        elseif it.game == 'HACK_COMPUTER' or it.game == 'HACK_COMPUTER2' then
            spot = M.terminalSpot(e, it.game)
            if not spot then return end
        else
            local from = GetEntityCoords(ped) - op
            from = vector3(from.x, from.y, 0.0)
            local len = math.max(#from, 0.1)
            spot = op + from / len * 0.9
        end
        -- (on the floor the object is on, not the bot's: it may be sent there from another one)
        local ok, gz = GetGroundZFor_3dCoord(spot.x, spot.y, op.z + 0.5, false)
        x.spot = vector3(spot.x, spot.y, ok and op.z - gz < 3.0 and gz + 1.0 or GetEntityCoords(ped).z)
    end
    if x.issued ~= 'working' then
        if x.issued ~= 'facing' then
            if not approach(ped, x.spot, 0.8, x) then return end
            TaskTurnPedToFaceEntity(ped, e, 800)
            x.issued, x.faceUntil = 'facing', now() + 900
            return
        end
        if now() < x.faceUntil then return end
        if it.game == 'CASH_GRAB' then
            local i = it.i
            M.botGrab(ped, e, i, function() return x.issued == 'working' and x.trolley == i end)
            x.trolley = i
        elseif it.game == 'HACK_COMPUTER' or it.game == 'HACK_COMPUTER2' then
            M.botTerminal(ped, e, it.game, function() return x.issued == 'working' end)
        elseif it.game == 'DRILLING' and loadDict(DRILL.dict) then
            local clip
            for _, c in ipairs(DRILL.clips) do
                if GetAnimDuration(DRILL.dict, c) > 0.0 then clip = c break end
            end
            RequestModel(DRILL.model)
            local t = now()
            while not HasModelLoaded(DRILL.model) and now() - t < 2000 do Wait(0) end
            dropProp(x)
            if HasModelLoaded(DRILL.model) then
                x.prop = CreateObject(DRILL.model, GetEntityCoords(ped), true, true, false)
                AttachEntityToEntity(x.prop, ped, GetPedBoneIndex(ped, 57005), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
                SetModelAsNoLongerNeeded(DRILL.model)
            end
            if clip then TaskPlayAnim(ped, DRILL.dict, clip, 4.0, -4.0, -1, 1, 0.0, false, false, false) end
        else
            TaskStartScenarioInPlace(ped, 'PROP_HUMAN_PARKING_METER', 0, true)
        end
        x.issued = 'working'
    end
end

function A.photo(ped, it, x)
    local e = entityOf(it.target)
    if not e then return end
    if x.issued == 'photo' then return end
    if x.issued ~= 'facing' then
        if not approach(ped, GetEntityCoords(e), 14.0, x) then return end
        TaskTurnPedToFaceEntity(ped, e, 800)
        x.issued, x.faceUntil = 'facing', now() + 900
        return
    end
    if now() < x.faceUntil then return end
    TaskStartScenarioInPlace(ped, 'WORLD_HUMAN_MOBILE_FILM_SHOCKING', 0, true)
    x.issued = 'photo'
end

--- The phone hack, played for the bot by the server: the phone in its hands where it sits.
function A.hack(ped, _, x)
    if x.issued ~= 'hack' then
        TaskUseMobilePhoneTimed(ped, 120000)
        x.issued = 'hack'
    end
end

function A.mask(ped, it, x)
    if x.issued == 'mask' then
        if x.maskAt and now() > x.maskAt then
            SetPedComponentVariation(ped, 1, MASK.drawable, MASK.texture, 0)
            x.maskAt = nil
        end
        return
    end
    local dict = it.inVehicle and 'mp_masks@standard_car@ds@' or 'mp_masks@on_foot'
    if loadDict(dict) then TaskPlayAnim(ped, dict, 'put_on_mask', 8.0, -8.0, 1600, 48, 0.0, false, false, false) end
    x.issued, x.maskAt = 'mask', now() + 1000
end

-- ---- the body ---------------------------------------------------------------------------------------------------

--- Off-screen travel: where nothing around it has collision (no player within a few hundred metres), a bot on its
--- way somewhere is moved along the road network toward it at a car's or a runner's speed, a hop a tick, each on
--- the nearest road node ahead (straight on where there is none), held still in between. GTA streams no collision
--- that far from every player, so its own driving can't run there (found 2026-11-21: the Kuruma froze 4 km out).
local HOP_SPEED = { car = 24.0, foot = 5.5, air = 60.0, boat = 18.0 }
local AIR_HOP_HEIGHT = 150.0                -- an aircraft travelling off-screen keeps this far over the ground
local PLANE_LET_GO_SPEED = 50.0             -- a plane let go in the air from the hops flies on at this (m/s)
local FAR_RANGE = 250.0                     -- beyond this from the camera and the player: off-screen travel
local BACK_RANGE = 180.0                   -- ... until this near again
local farOut = {}                           -- what travels so (a ped or its vehicle)
local FAR_LOCK_MS, FAR_LOCK_RANGE = 6000, 25.0
local ESCORT_ABOVE = 35.0                   -- a helicopter guarding a vehicle off-screen is put this far over it
local GHOST_ABOVE = 30.0                    -- an aircraft held this far up has no collision while it is
local IN_VIEW, IN_VIEW_FOOT = 450.0, 300.0  -- on screen and nearer than this, it can be seen (a vehicle, somebody on foot)
local IN_VIEW_MS = 8000                     -- ... and no longer than this: it stands frozen there anyway
local HOP_STUCK_MS = 15000                  -- off-screen hops that got nowhere this long: put where they lead
local AIR_CAM_NEAR = 150.0                  -- what stands on the map has loaded round the camera this far
local HOP_LAND = 8.0                        -- on foot, this near its goal: put on it, at its own height

--- Is what holds a bot up at this place still to load? Far from this game's camera only the bare map's collision does,
--- never the ship, the crane or the scaffold on it: then something stands that high by GTA's heightmap, which needs
--- nothing loaded. (Not in a wide place, `wide`: its centre's height is only rough, Wet Work's mansion area floats 15 m
--- over the hillside, and nothing is there to wait for.)
local WIDE_PLACE = 20.0
local function deckToCome(p, wide)
    return not wide and #(GetFinalRenderedCamCoord() - p) >= AIR_CAM_NEAR and GetHeightmapTopZForPosition(p.x, p.y) > p.z - 5.0
end

--- A boat's hop: straight along its leg of the way over the water (client/sea.lua: open water, by maps that need nothing
--- loaded; found 2026-12-23, asked of the water itself that far off, every hop of a Seashark was refused).
local function hopBoat(e, to, step)
    local p = GetEntityCoords(e)
    local left = #(vector2(p.x, p.y) - vector2(to.x, to.y))
    if left < 0.5 then return end
    local dir = vector3(to.x - p.x, to.y - p.y, 0.0) / left
    local at = p + dir * step
    local wet, wz = GetWaterHeightNoWaves(at.x, at.y, 50.0)
    SetEntityCoords(e, at.x, at.y, (wet and wz or to.z) + 0.2, false, false, false, false)
    SetEntityHeading(e, GetHeadingFromVector_2d(dir.x, dir.y))
end

local function hop(e, to, speed, air, wide)
    local p = GetEntityCoords(e)
    if IsEntityAVehicle(e) and isBoat(e) then
        return hopBoat(e, to, math.min(speed * TICK_MS / 1000, #(vector2(p.x, p.y) - vector2(to.x, to.y))))
    end
    local step = speed * TICK_MS / 1000
    local left = #(vector2(p.x, p.y) - vector2(to.x, to.y))
    -- (on foot, the last few metres land on the goal itself, at its own height: found 2026-11-23, the ground probe
    -- under the last steps found City Hall's higher roof, 18 m over Wet Work's vantage point)
    local onFoot = IsEntityAPed(e)
    -- (never into water: found 2026-11-23, with the goal in the pond east of McKenzie Field the landing put the ground
    -- team in it every hop, and the rule waited 17 minutes)
    local wetGoal = onFoot and inWater(to)
    if left <= step and not wetGoal or onFoot and left <= HOP_LAND and not wetGoal then
        -- (on the ground just under the goal's own height: a wide place's centre may float over a hillside, found
        -- 2026-11-23, put at Wet Work's mansion area's centre a bot fell 15 m, twice, and died)
        local z = to.z
        if onFoot then
            local ok, gz = GetGroundZFor_3dCoord(to.x, to.y, to.z + 1.0, false)
            -- (what it stands on not loaded: kept at its height, held there till it has, see grounded; found
            -- 2026-12-23, the Station's crane posts came out on the dock 45 m below)
            if ok and (to.z - gz < 3.0 or not deckToCome(to, wide)) then z = gz end
        end
        SetEntityCoords(e, to.x, to.y, z, false, false, false, false)
        return
    end
    if air then
        -- An aircraft: straight there over the ground (ours: a plane or helicopter no client sees is put along its
        -- way as a car is along the roads), coming down to the target's height over its last stretch.
        local dir = vector3(to.x - p.x, to.y - p.y, 0.0) / left
        local at = p + dir * step
        -- (GTA's heightmap, which needs nothing streamed in: found 2026-11-22, with no collision there the ground
        -- read as the aircraft's own height, and each hop put the Velum 150 m higher, 2.6 km up)
        local gz = GetHeightmapTopZForPosition(at.x, at.y)
        local z = math.max(gz + AIR_HOP_HEIGHT * math.min(1.0, left / 1500.0), to.z)
        SetEntityCoords(e, at.x, at.y, z, false, false, false, false)
        SetEntityHeading(e, GetHeadingFromVector_2d(dir.x, dir.y))
        return
    end
    -- Standing in water (a pond's shallows): put on the nearest dry ground first, whichever way (found 2026-11-23:
    -- out of every player's sight the ground team stood in a pond east of McKenzie Field for seventeen minutes;
    -- every step from there was wet, so none was taken).
    local okH, gzH = GetGroundZFor_3dCoord(p.x, p.y, p.z + 5.0, false)
    if not okH then gzH = GetHeightmapBottomZForPosition(p.x, p.y) end
    local wetH, wzH = GetWaterHeight(p.x, p.y, gzH + 2.0)
    if wetH and wzH > gzH + 0.2 then
        local dry = dryLand(p, to)
        if dry then SetEntityCoords(e, dry.x, dry.y, dry.z + 0.5, false, false, false, false) end
        return
    end
    local best, heading
    for n = 1, 10 do
        local ok, node, h = GetNthClosestVehicleNodeFavourDirection(p.x, p.y, p.z, to.x, to.y, to.z, n, 1, 0x40400000, 0)
        if ok then
            local d = #(node - p)
            if d >= step * 0.5 and d <= step * 3.0 and #(node - to) < #(p - to) then best, heading = node, h break end
        end
    end
    if not best then
        -- No road near (an airfield, a field): a straight step, on the ground under it. (Found 2026-11-22: the
        -- road node's +0.3 m was added to these steps too, four times a second, and the Plane setup's ground team,
        -- frozen off-screen, rose 100 m over McKenzie Field and fell to their deaths when let go.)
        -- Turned aside as little as it takes to stay out of the water (found 2026-11-22: the straight steps took the
        -- ground team's car across the Alamo Sea, where the road round it led away from the airfield).
        local dir = vector3(to.x - p.x, to.y - p.y, 0.0)
        dir = dir / math.max(#dir, 0.01)
        local base = math.deg(math.atan(dir.y, dir.x))
        for _, turn in ipairs({ 0, 25, -25, 50, -50, 75, -75, 100, -100 }) do
            local a = math.rad(base + turn)
            local d2 = vector3(math.cos(a), math.sin(a), 0.0)
            local at = p + d2 * step
            local ok, gz = GetGroundZFor_3dCoord(at.x, at.y, at.z + 5.0, false)
            -- (no collision there: GTA's heightmap, no higher than it stands; found 2026-11-24, a bot that crossed a
            -- roof off-screen kept its height on the far side and walked on 400-800 m up, over the city)
            if not ok then gz = math.min(at.z, GetHeightmapTopZForPosition(at.x, at.y)) end
            -- (looked at a few steps on, so it turns before the shore, not on it)
            local ahead = p + d2 * math.max(step * 4.0, 20.0)
            local okA, gzA = GetGroundZFor_3dCoord(ahead.x, ahead.y, ahead.z + 30.0, false)
            local wet, wz = GetWaterHeight(at.x, at.y, gz + 2.0)
            local wetA, wzA = GetWaterHeight(ahead.x, ahead.y, (okA and gzA or ahead.z) + 2.0)
            if not (wet and wz > gz) and not (wetA and wzA > (okA and gzA or ahead.z)) then
                best, heading = vector3(at.x, at.y, gz - 0.3), GetHeadingFromVector_2d(d2.x, d2.y)
                break
            end
        end
        if not best then return end                    -- (water all round: it waits)
    else
        -- the node's heading may point either way along the road: the one toward where it is going
        local want = GetHeadingFromVector_2d(to.x - p.x, to.y - p.y)
        if math.abs(((heading - want + 180.0) % 360.0) - 180.0) > 90.0 then heading = (heading + 180.0) % 360.0 end
    end
    SetEntityCoords(e, best.x, best.y, best.z + 0.3, false, false, false, false)
    SetEntityHeading(e, heading + 0.0)
end

--- Where the intent takes the bot (for the off-screen hops), and how: by car or on foot. Nil when it stays put.
local function farGoal(ped, it)
    local veh = GetVehiclePedIsIn(ped, false)
    if (it.act == 'drive' or it.act == 'move') and it.to then
        return vec(it.to), veh ~= 0 and (M.aircraft(veh) and 'air' or isBoat(veh) and 'boat' or 'car') or 'foot'
    end
    if it.act == 'enter' or it.act == 'ride' or it.act == 'park' then
        local v = entityOf(it.veh)
        if v and veh ~= v then return GetEntityCoords(v), 'foot', v end
    end
    -- A helicopter guarding a vehicle, or fighting for it, goes to it off-screen too, over it (found 2026-11-26: with
    -- no way there the Buzzard waited on its pad 1 km from the Velum it was to protect, for six minutes)
    if (it.act == 'escort' or it.act == 'fight' and it.air) and veh ~= 0 and M.aircraft(veh) == 'heli' then
        local t = entityOf(it.target)
        if t then return GetEntityCoords(t) + vector3(0.0, 0.0, ESCORT_ABOVE), 'air' end
    end
end

--- A bot far from the player whose client owns it: collision is streamed around it and its vehicle (their
--- SET_ENTITY_LOAD_COLLISION_FLAG) and it is held still while none has loaded, so it never drops through the map;
--- meanwhile it travels off-screen (above). One that fell anyway is put on the nearest road. False while held.
-- What is held (and what has no collision meanwhile) is marked on the entity: another game that comes to own it lets it go.
local function markHeld(e, on) if Entity(e).state.pdBotHeld ~= (on or nil) then Entity(e).state:set('pdBotHeld', on or nil, true) end end
local function markGhost(e, on) if Entity(e).state.pdBotGhost ~= (on or nil) then Entity(e).state:set('pdBotGhost', on or nil, true) end end

function grounded(ped, x, it)
    local veh = GetVehiclePedIsIn(ped, false)
    -- A player's to drive or fly, whoever rides along: never held, hopped or set down.
    local pilot = veh ~= 0 and GetPedInVehicleSeat(veh, -1) or 0
    if pilot ~= 0 and IsPedAPlayer(pilot) then
        if (x.held == veh or Entity(veh).state.pdBotHeld) and NetworkHasControlOfEntity(veh) then
            if x.ghost == veh or Entity(veh).state.pdBotGhost then SetEntityCollision(veh, true, true) markGhost(veh, false) end
            FreezeEntityPosition(veh, false)
            markHeld(veh, false)
        end
        if x.held == veh then x.held, x.ghost = nil, nil end
        return true
    end
    -- Held by the game that had it until now.
    local mineNow = veh ~= 0 and veh or ped
    if not x.held and Entity(mineNow).state.pdBotHeld then
        if not NetworkHasControlOfEntity(mineNow) then NetworkRequestControlOfEntity(mineNow) return false end
        x.held = mineNow
        if Entity(mineNow).state.pdBotGhost then x.ghost = mineNow end
    end
    -- Told to go on foot while still in a vehicle, out of sight: out at once (off-screen the hops would move the car,
    -- and A.move's getting out never runs while it is held: found 2026-11-23, Wet Work's City Hall team sat 15
    -- minutes in the crew car 9 m from the deposition, which is picked up on foot).
    if veh ~= 0 and it and it.act == 'move' and NetworkHasControlOfEntity(ped) and unseen(ped)
       and #(GetFinalRenderedCamCoord() - GetEntityCoords(ped)) > FAR_RANGE then
        local p = GetEntityCoords(veh)
        ClearPedTasksImmediately(ped)
        local side = GetOffsetFromEntityInWorldCoords(veh, -2.2, 0.0, 0.0)
        local ok, gz = GetGroundZFor_3dCoord(side.x, side.y, p.z + 2.0, false)
        SetEntityCoords(ped, side.x, side.y, ok and gz or p.z, false, false, false, false)
        if x.held == veh then
            FreezeEntityPosition(veh, false)                    -- (a bot still aboard holds it again)
            markHeld(veh, false)
            x.held = nil
        end
        veh = 0
    end
    local e = veh ~= 0 and veh or ped
    if veh ~= 0 and NetworkHasControlOfEntity(veh) and x.collisionVeh ~= veh then
        SetEntityLoadCollisionFlag(veh, true)
        x.collisionVeh = veh
    end
    local p = GetEntityCoords(e)
    if p.z < -40.0 then
        local found, node = GetClosestVehicleNode(p.x, p.y, 0.0, 1, 3.0, 0)
        if found then
            SetEntityCoords(e, node.x, node.y, node.z + 1.0, false, false, false, false)
            x.issued, x.phase = nil, nil
        end
        return false
    end
    -- Far from where this game looks (its camera and its player), GTA has no road data loaded around the bot even
    -- where collision has come in, and its driving goes round in circles (found 2026-11-22: a bots' run, the car
    -- 330 m from the watcher, turned on one spot for 25 minutes): it travels off-screen there too.
    local cam, me = GetFinalRenderedCamCoord(), GetEntityCoords(PlayerPedId())
    -- (only while on its way somewhere: arrived, or with nothing to go to, it acts as usual)
    local to, how, v = farGoal(ped, it or {})
    if it and it.act == 'move' then x.wide = (tonumber(it.radius) or 0) > WIDE_PLACE end    -- (and once it stands there)
    -- On foot to a goal in water: to the dry ground by it instead (found 2026-11-24: with the goal in the pond east
    -- of McKenzie Field each hop stepped into its shallows and was put back ashore, back and forth for 21 minutes).
    if to and how == 'foot' and not v and inWater(to) then
        if not (x.dryFor and #(x.dryFor - to) < 1.0) then
            x.dryFor, x.dryAt = to, dryLand(to, p)
        end
        to = x.dryAt or to
    end
    -- (and only until it is within its way's radius: found 2026-11-22, hopped on to the very middle of the Plane
    -- setup's first place, 125 m across, the ground team was let go among the Vagos)
    local stopAt = math.max(12.0, (it and (it.act == 'drive' or it.act == 'move') and tonumber(it.radius) or 0) + 0.0)
    -- (a car as near as it is told to: nothing loads there to drive the rest on; found 2026-12-23, Weed's Technical was
    -- held 6.6 m from a drop-off 5 m wide for good)
    if how == 'car' and it and it.act == 'drive' and tonumber(it.radius) then stopAt = math.max(it.radius + 0.0, 2.0) end
    -- (on foot too: found 2026-12-24, a bot stood 10 m short of the getaway's canyon, and 12 m under it, for good)
    if how == 'foot' and not v and it and it.act == 'move' and tonumber(it.radius) then stopAt = math.max(it.radius + 0.0, 2.0) end
    -- (or level with it on the map but far off its height: on a higher roof over the place, server/bots.lua travel)
    local off = to and (#(vector2(p.x, p.y) - vector2(to.x, to.y)) > stopAt
                        or how == 'foot' and p.z - to.z > math.max(stopAt, 3.0)        -- (over it: a higher roof)
                        -- (or under it: found 2026-12-24, the hops up a hillside whose ground isn't loaded gain no height, and
                        -- three bots stood 28 m under the getaway's cliff top, 7 m from it on the map, for good)
                        or how == 'foot' and not v and it and it.act == 'move' and to.z - p.z > math.max(stopAt, 3.0)
                        -- (an aircraft over it too: found 2026-11-24, the hops' heightmap over LSIA's hangar is its
                        -- roof, and the Velum was held 46 m over the drop-off inside it, no player near, for good)
                        or how == 'air' and p.z - to.z > math.max(stopAt, 3.0))
    -- (let go again only a good way nearer: found 2026-12-24, 250 m from the player the first hop put Weed's truck back to
    -- 249 m, into the ditch by its track, and it was driven on from there)
    local far = to and math.min(#(cam - p), #(me - p)) > (farOut[e] and BACK_RANGE or FAR_RANGE) and off
    farOut[e] = far or nil
    -- What is held changes with the bot getting in or out (found 2026-11-26: Auto seated the finale's pilot in the
    -- Velum while the bot was held on foot; the hops then moved a plane nobody had frozen, it fell between them and
    -- hit the ground 60 s after take-off): the old one let go, the new one held.
    if x.held and x.held ~= e then
        if DoesEntityExist(x.held) and NetworkHasControlOfEntity(x.held) then
            FreezeEntityPosition(x.held, false)
            markHeld(x.held, false)
        end
        if x.ghost and DoesEntityExist(x.ghost) then
            SetEntityCollision(x.ghost, true, true)
            markGhost(x.ghost, false)
        end
        x.held, x.ghost = nil, nil
    end
    if far or not HasCollisionLoadedAroundEntity(e) then
        -- (frozen again every tick: found 2026-11-26, client/peds.lua's settling lets a new mission vehicle go once
        -- somebody is aboard, and with Auto seating the pilot that came just after the hold had frozen the Velum; the
        -- hops then moved a plane nobody held, it fell between them and hit the ground a minute after take-off)
        if NetworkHasControlOfEntity(e) and (not x.held or IsEntityPositionFrozen(e) ~= 1) then
            FreezeEntityPosition(e, true)
            markHeld(e, true)
            x.held = e
        end
        -- An aircraft held in the air has no collision while it is (found 2026-11-26: frozen, or hopped, off-screen
        -- aircraft were met in the air by others flying, the Velum by the Lazer and, taking off, by the police
        -- Maverick, and blew up): client/brain.lua does the same for the mission's own.
        -- (only while well up: brought down near the ground it has its collision back while still held, ticks before
        -- it touches anything; found the same day, given it back the very tick it was set down on Sandy Shores'
        -- runway, the Velum was inside the ground the next frame and thrown off it into the hangars)
        if x.held == e and IsEntityAVehicle(e) and M.aircraft(e) and NetworkHasControlOfEntity(e) then
            -- (by GTA's heightmap, known everywhere: over ground not yet streamed in the ground probe reads 0)
            local here = GetEntityCoords(e)
            local high = here.z - GetHeightmapTopZForPosition(here.x, here.y) > GHOST_ABOVE
            if high and x.ghost ~= e then
                SetEntityCollision(e, false, false)
                markGhost(e, true)
                x.ghost = e
            elseif not high and x.ghost == e then
                SetEntityCollision(e, true, true)
                markGhost(e, false)
                x.ghost = nil
                return false                            -- (a tick held with it before anything else)
            end
        end
        RequestCollisionAtCoord(p.x, p.y, p.z)
        -- A container's lock from out here, where no shot can be fired: off after as long as it takes a bot beside a player
        -- (found 2026-12-24: with the player on the police team, the Station's ship team aimed at it for three minutes)
        if it and it.act == 'shoot' and it.lockOf and #(p - vec(it.at)) < FAR_LOCK_RANGE then
            x.farLock = x.farLock or now()
            if now() - x.farLock > FAR_LOCK_MS then
                x.farLock = now()
                local bot = Entity(ped).state.pdBot
                TriggerServerEvent('pd_mission:server:lockShot', it.lockOf, bot and bot.id)
            end
        end
        -- (hops only while it is off its goal: inside it, it only waits for the collision)
        -- (the game counts what lies the camera's way as on screen however far off: found 2026-12-24, Weed's Technical
        -- hung still for minutes 3.9 km from the camera that happened to look its way)
        -- (nor for good: found the same day, the Station's Crew 2 stood behind the city's blocks 598 m from a camera looking its
        -- way, Crew 1 waiting for it in the cruiser)
        local inView = IsEntityOnScreen(e) and #(cam - p) < (IsEntityAVehicle(e) and IN_VIEW or IN_VIEW_FOOT)
        x.viewSince = inView and (x.viewSince or now()) or nil
        if inView and now() - x.viewSince > IN_VIEW_MS then inView = false end
        if to and (off or v) and NetworkHasControlOfEntity(e) and not inView then
            if v and #(GetEntityCoords(v) - p) < 6.0 then
                local seat = seatUnseen(v, it.driver or it.act == 'park')
                if seat then
                    SetPedIntoVehicle(ped, v, seat)
                    x.noSeatAt = nil
                else
                    noSeat(ped, v, x)
                end
            else
                -- (a boat: along its way over the water, leg by leg, as it is driven)
                if how == 'boat' then
                    local leg, last = M.sail(e, to, boatReach(it))
                    if not leg or M.landed(e, to, boatReach(it), leg, last) then return false end     -- (not worked out yet, or there)
                    to = leg
                end
                hop(e, to, HOP_SPEED[how], how == 'air', x.wide)
                -- (how long the hops have got no nearer their goal: devBots' hopStill, for the traces. Nearer, not
                -- moved: found 2026-11-24, stepped into a pond and put back ashore, the bot moved every hop and got
                -- nowhere for 21 minutes)
                local left = #(GetEntityCoords(e) - to)
                if not x.hopBest or left < x.hopBest - 1.0 or #(to - x.hopTo) > 10.0 then
                    x.hopBest, x.hopTo, x.hopStill = left, to, nil
                else
                    x.hopStill = x.hopStill or now()
                end
                -- Hops that get nowhere for HOP_STUCK_MS (water every way ahead, on a river channel's bank) put it
                -- there: into the vehicle it is boarding, else on dry ground by its goal (found 2026-11-23: Crew 1
                -- stood three minutes by the LA River channel, 62 m from Crew 2's car across it).
                if x.hopStill and now() - x.hopStill > HOP_STUCK_MS then
                    x.hopStill, x.hopBest = nil, nil
                    local seat = v and seatUnseen(v, it.driver or it.act == 'park')
                    if v and seat then
                        SetPedIntoVehicle(ped, v, seat)
                    elseif how == 'boat' then
                        SetEntityCoords(e, to.x, to.y, to.z + 0.3, false, false, false, false)
                    elseif not v then
                        local at = dryLand(to, to) or to
                        -- (a bridge that isn't loaded: at its height; found 2026-12-24, Weed's Technical came out on the
                        -- riverbed 19 m under its drop-off, for good)
                        if to.z - at.z > 3.0 and deckToCome(to, x.wide) then at = to end
                        SetEntityCoords(e, at.x, at.y, at.z + 0.5, false, false, false, false)
                    end
                end
            end
        end
        return false
    end
    -- On foot, let go only over something solid (found 2026-11-26, the Station's ship team: hopped to its place on a
    -- dock crane 49 m up, the bot was let go before the crane had streamed in under it and fell to its death on the
    -- dock, twice, and the run failed): held while the ground under it is more than 3 m down, for up to 20 s, then
    -- set on whatever ground is under it.
    if x.held and e == ped then
        local ok, gz = GetGroundZFor_3dCoord(p.x, p.y, p.z + 1.0, false)
        -- (over water: let go at its surface, to swim; found 2026-12-23, out of its boat off Chumash a bot was set on
        -- the seabed 27 m down)
        local wet, wz = GetWaterHeightNoWaves(p.x, p.y, math.max(p.z, 0.0) + 5.0)
        if wet and ok and gz < wz - 1.5 and p.z < wz + 3.0 then
            if p.z < wz - 1.0 then SetEntityCoords(e, p.x, p.y, wz - 0.5, false, false, false, false) end
        elseif not ok or p.z - gz > 3.0 then
            -- (not counted while what it stands on can't load; found 2026-12-23, with the watcher 2 km away the
            -- Station's ship team was set from its posts on the crane down on the dock, and from the ship's deck on the
            -- seabed under it)
            x.airAt = not deckToCome(p, x.wide) and x.airAt or now()
            if now() - x.airAt < 20000 then
                RequestCollisionAtCoord(p.x, p.y, p.z)
                return false
            end
            if ok then SetEntityCoords(e, p.x, p.y, gz, false, false, false, false) end
        end
    end
    x.airAt = nil
    if x.held then
        -- (its collision back first, a tick before it is let go or set down)
        if x.ghost then
            if DoesEntityExist(x.ghost) then
                SetEntityCollision(x.ghost, true, true)
                markGhost(x.ghost, false)
            end
            x.ghost = nil
            return false
        end
        if DoesEntityExist(x.held) then
            FreezeEntityPosition(x.held, false)
            markHeld(x.held, false)
            -- A plane let go in the air flies on: its engine on and at a cruising speed (found 2026-11-26, a bots'
            -- run of the Prison Break finale: hopped off-screen towards Sandy Shores, the Velum was let go 60 m over
            -- the city as the watcher's camera came near, with no speed, and fell; the run failed on it).
            if IsEntityAVehicle(x.held) and M.aircraft(x.held) == 'plane' and GetEntityHeightAboveGround(x.held) > 10.0 then
                -- (its pilot at the controls first, if it sat elsewhere with the seat free: Auto's seating)
                if it and it.act == 'drive' and GetPedInVehicleSeat(x.held, -1) == 0 and GetVehiclePedIsIn(ped, false) == x.held then
                    SetPedIntoVehicle(ped, x.held, -1)
                end
                -- Near a goal on the ground (a runway to land on): set down there, still, not flown on (found
                -- 2026-11-26: hopped to Sandy Shores' runway, the Velum was let go 25 m over it at 50 m/s, flew past,
                -- was held and hopped back, over and over, until it hit the ground and killed its pilot).
                local hp = GetEntityCoords(x.held)
                local goal = it and it.to and vec(it.to)
                -- (parked, it has no goal: set down where it is held; found 2026-11-26, hopped to its spot at Sandy
                -- Shores the Velum was held 17 m over the runway as its pilot's act turned to parking there, and letting
                -- it go there meant flying on at 50 m/s with the gear up)
                local parked = it and it.act == 'park'
                local okG, gzG = false, 0.0
                if parked or goal and flat(hp, goal) < 300.0 then
                    local okT = true
                    if not parked then
                        local gzT
                        okT, gzT = GetGroundZFor_3dCoord(goal.x, goal.y, goal.z + 5.0, false)
                        okT = okT and math.abs(goal.z - gzT) < 15.0
                    end
                    if okT then okG, gzG = GetGroundZFor_3dCoord(hp.x, hp.y, hp.z, false) end
                    -- (only on dry ground: never on the sea bed off LSIA's runway)
                    if okG then
                        local wet, wz = GetWaterHeight(hp.x, hp.y, gzG + 2.0)
                        if wet and wz > gzG then okG = false end
                    end
                end
                if okG then
                    -- (its pilot's last flight task gone and the engine off: found the same day, set down like this the
                    -- Velum was pushed on to 27 m/s by the plane task still running, on its belly, and crashed)
                    ClearPedTasks(ped)
                    M.ground(x.held)
                    SetEntityCoords(x.held, hp.x, hp.y, gzG + 1.0, false, false, false, false)
                    ControlLandingGear(x.held, 2)
                    M.toGround(x.held)
                    SetEntityVelocity(x.held, 0.0, 0.0, 0.0)
                else
                    SetVehicleEngineOn(x.held, true, true, false)
                    ControlLandingGear(x.held, 3)
                    SetVehicleForwardSpeed(x.held, PLANE_LET_GO_SPEED)
                end
            elseif IsEntityAVehicle(x.held) and M.aircraft(x.held) == 'plane' then
                -- Let go on the ground: still, its flight from before the hold taken from it (found 2026-11-26, held
                -- 12 s on the ground beside Sandy Shores' runway, the Velum took up its old approach the moment it was
                -- let go, at full throttle into the hangars). What it does next is the act's (client/flight.lua).
                M.ground(x.held)
                SetEntityVelocity(x.held, 0.0, 0.0, 0.0)
            end
        end
        x.held, x.issued, x.phase = nil, nil, nil
    end
    x.hopStill, x.hopBest = nil, nil
    return true
end

local BLIND_FIGHT_MS = 10000
local COMBAT_OK = { idle = true, hold = true, follow = true, ride = true, park = true, move = false }

local function reset(x)
    dropProp(x)
    local keep = { setup = x.setup, held = x.held, ghost = x.ghost, collisionVeh = x.collisionVeh, bailed = x.bailed,
                   sawAt = x.sawAt, passBy = x.passBy,
                   leapOff = x.leapOff, leapNot = x.leapNot, glide = x.glide, glideAt = x.glideAt }     -- (a jump goes on, whatever the new order)
    for k in pairs(x) do x[k] = nil end
    for k, v in pairs(keep) do x[k] = v end
end

-- ---- its kit, and falling back ------------------------------------------------------------------------------------

local KIT_EVERY_MS = 1500           -- one item at a time, as quick as a player at the weapon wheel
local KIT_CALM_MS = 3000            -- calm this long: armour topped up and health snacked back, ready for the next
local ARMOUR_LOW = 25               -- in a fight: a new armour once it's down to this
local HURT = 0.5                    -- in a fight: a snack below this share of its health
local FALL_BACK_AT, FALL_BACK_TIL = 0.35, 0.7   -- (share of health: falls back below the one, back up past the other)
local FALL_BACK_BY = 15.0

--- Its body armour and snacks (server/bots.lua KIT): asked of the server, which keeps the count.
kit = function(ped, x, bag)
    if not NetworkHasControlOfEntity(ped) or now() < (x.kitAt or 0) then return end
    local left = Entity(ped).state.pdBotKit
    if not left or not bag.id then return end
    local hp, maxHp, ar = GetEntityHealth(ped), GetEntityMaxHealth(ped), GetPedArmour(ped)
    if hp <= 0 then return end
    local life = (hp - 100) / math.max(maxHp - 100, 1)
    local calm = x.calmSince and now() - x.calmSince > KIT_CALM_MS
    local what, gap
    if (left.armour or 0) > 0 and ar < (calm and 100 or ARMOUR_LOW) then
        what, gap = 'armour', 100 - ar
    -- (no snacks in the water: drowning outruns them; found 2026-11-26, a bot treading water ate all 70)
    elseif (left.food or 0) > 0 and ((calm and maxHp - hp >= 10) or life < HURT) and GetEntitySubmergedLevel(ped) < 0.5 then
        what, gap = 'food', maxHp - hp
    end
    if what then
        TriggerServerEvent('pd_mission:server:botKit', bag.id, what, gap)
        x.kitAt = now() + KIT_EVERY_MS
    end
end

RegisterNetEvent('pd_mission:client:botKit', function(net, what, worth)
    local ped = entityOf(net)
    if not ped or not NetworkHasControlOfEntity(ped) or IsPedDeadOrDying(ped, true) then return end
    if what == 'armour' then
        SetPedArmour(ped, math.min(100, GetPedArmour(ped) + worth))
    elseif what == 'food' then
        SetEntityHealth(ped, math.min(GetEntityMaxHealth(ped), GetEntityHealth(ped) + worth))
    end
end)

--- The nearest armed enemy to the ped: what threatens the crew, or its fight's target.
local function nearestEnemy(ped)
    local p = GetEntityCoords(ped)
    local best, bestD
    local it = Entity(ped).state.pdBotIntent
    local list = {}
    for _, e in ipairs(threats) do if isThreat(ped, e) then list[#list + 1] = e end end
    local t = it and it.act == 'fight' and entityOf(it.target)
    if t and IsEntityAPed(t) then list[#list + 1] = t end
    for _, e in ipairs(list) do
        local d = #(GetEntityCoords(e) - p)
        if not IsPedDeadOrDying(e, true) and (not bestD or d < bestD) then best, bestD = e, d end
    end
    return best
end

--- Badly hurt in a fight, it falls back from the nearest enemy to cover behind it (its defensive area moved back:
--- the combat task goes there before it looks for cover, CA_MOVE_TO_LOCATION_BEFORE_COVER_SEARCH) and comes forward
--- again once healed, as a player backs off to eat (found 2026-11-26: bots stood their ground at the prison gate down
--- to their last health).
fallBack = function(ped, x)
    if not NetworkHasControlOfEntity(ped) then return end
    local inFight = x.fighting or x.issued == 'fight'
    local hp, maxHp = GetEntityHealth(ped), GetEntityMaxHealth(ped)
    local life = (hp - 100) / math.max(maxHp - 100, 1)
    if x.fellBack and (not inFight or life > FALL_BACK_TIL) then
        local here = GetEntityCoords(ped)
        if inFight then
            SetPedSphereDefensiveArea(ped, here.x, here.y, here.z, 12.0, false, false)
        else
            RemovePedDefensiveArea(ped, false)
        end
        x.fellBack, x.backAt = nil, nil
    elseif inFight and not x.fellBack and life < FALL_BACK_AT and GetVehiclePedIsIn(ped, false) == 0 then
        local e = nearestEnemy(ped)
        if not e then return end
        local here, there = GetEntityCoords(ped), GetEntityCoords(e)
        local away = here - there
        away = vector3(away.x, away.y, 0.0)
        local len = #away
        if len < 0.1 then return end
        -- (at its own height: a probe from over it could find a roof to fall back onto)
        local back = here + away / len * FALL_BACK_BY
        x.backAt = vector3(back.x, back.y, here.z)
        SetPedSphereDefensiveArea(ped, x.backAt.x, x.backAt.y, x.backAt.z, 8.0, false, false)
        x.fellBack = now()
    end
end

local function body(ped, bag)
    local x = st[ped]
    if not x then
        x = {}
        st[ped] = x
    end
    if not x.setup then
        setup(ped, bag)
        x.setup = true
        dressed[ped] = nil
    end
    dress(ped, bag.look)
    if M.state.holding then return end                      -- (everybody still arriving, or the retry's scene: client/retry.lua)
    -- In a fight or calm: its kit used as a player uses theirs, and falling back to heal when badly hurt.
    if IsPedInCombat(ped, 0) or IsPedShooting(ped) or HasEntityBeenDamagedByAnyPed(ped) then
        x.calmSince = nil
        ClearEntityLastDamageEntity(ped)
    else
        x.calmSince = x.calmSince or now()
        -- (health comes back by itself to half, as a player's does in Online; snacks for the rest)
        local hp, maxHp = GetEntityHealth(ped), GetEntityMaxHealth(ped)
        local half = 100 + (maxHp - 100) // 2
        if now() - x.calmSince > ARMOUR_AFTER_MS and hp > 0 and hp < half and NetworkHasControlOfEntity(ped) then
            SetEntityHealth(ped, math.min(half, hp + 5))
        end
    end
    kit(ped, x, bag)
    fallBack(ped, x)
    local it = Entity(ped).state.pdBotIntent
    -- (indoors: no car is made for it there, server/bots.lua crewCar)
    local indoors = GetInteriorFromEntity(ped) ~= 0 or nil
    if Entity(ped).state.pdIndoors ~= indoors then Entity(ped).state:set('pdIndoors', indoors, true) end
    -- (nor where no road comes near, an island: only looked at close by, where this game has the roads loaded)
    if now() - (roadAt[ped] or -5000) >= 5000 then
        roadAt[ped] = now()
        local p = GetEntityCoords(ped)
        if #(GetFinalRenderedCamCoord() - p) < FAR_RANGE then
            local found, node = GetClosestVehicleNode(p.x, p.y, p.z, 1, 3.0, 0)
            local off = found and #(node - p) > NO_ROAD
            -- (with the place it was seen at: out of this game's sight the bot may go far from it)
            local was = Entity(ped).state.pdNoRoad
            if off and (not was or #(vector2(was[1], was[2]) - p.xy) > 50.0) then
                Entity(ped).state:set('pdNoRoad', { p.x, p.y }, true)
            elseif not off and was then
                Entity(ped).state:set('pdNoRoad', nil, true)
            end
        end
    end
    -- Out of a car that is going under, as a player gets out (found 2026-11-22: the crew car went into the Alamo Sea
    -- and the three bots in it drowned in their seats).
    local inVeh = GetVehiclePedIsIn(ped, false)
    if inVeh == 0 and x.bailing then
        x.bailing = nil
        SetPedCombatAttributes(ped, LEAVES_VEHICLES, false)
    end
    if inVeh ~= 0 and GetVehicleClass(inVeh) ~= 14 and GetEntitySubmergedLevel(inVeh) > 0.4 then
        if x.bailed ~= inVeh then
            TaskLeaveVehicle(ped, inVeh, 4160)          -- (out at once, the door left open)
            x.bailed, x.issued = inVeh, nil
            -- (the server's brain takes it for wrecked: no bot is sent back into it)
            if NetworkHasControlOfEntity(inVeh) then Entity(inVeh).state:set('pdSunk', true, true) end
        end
        return
    end
    -- Out of a car about to blow up, as a player bails out of one: on fire, its engine dead or its tank holed, on the
    -- ground (found 2026-11-26: two bots of the finale's ground team died together in one blast at Sandy Shores
    -- Airfield, the sheriffs having shot up the crew car they sat in).
    if inVeh ~= 0 and not IsEntityInAir(inVeh) and GetVehicleClass(inVeh) ~= 14 and GetVehicleClass(inVeh) ~= 15
       and GetVehicleClass(inVeh) ~= 16 and (IsEntityOnFire(inVeh) or not (it and it.keep and entityOf(it.veh) == inVeh)      -- (one the rules use: only burning)
       and (GetVehicleEngineHealth(inVeh) < 0.0 or GetVehiclePetrolTankHealth(inVeh) < 650.0)) then
        if x.bailed ~= inVeh or now() - (x.bailedAt or 0) > 5000 then
            bail(ped, inVeh, x)
            x.bailed, x.bailedAt, x.issued = inVeh, now(), nil
            -- (the server's brain takes it for wrecked, as a sunk one: no bot is sent back into it)
            if NetworkHasControlOfEntity(inVeh) then Entity(inVeh).state:set('pdSunk', true, true) end
        end
        return
    end
    -- Away from a car on fire close by, as a player gets clear of one (found 2026-11-22: two of the Plane setup's ground
    -- team, their reactions blocked, stood by a Vagos car they had shot until it blew up under them).
    if inVeh == 0 and (x.fleeUntil or 0) < now() then
        local p = GetEntityCoords(ped)
        for _, v in ipairs(GetGamePool('CVehicle')) do
            -- (burning: one only shot up may stand there for good, and the bot ran from it over and over; not from the
            -- aircraft it is told to board, which is boarded whatever it has taken: enter)
            if #(GetEntityCoords(v) - p) < 12.0 and not IsEntityDead(v) and IsEntityOnFire(v)
                and not (it and it.veh and entityOf(it.veh) == v and M.aircraft(v)) then
                TaskSmartFleeCoord(ped, GetEntityCoords(v), 30.0, 4000, false, false)
                x.fleeUntil, x.issued = now() + 4000, nil
                return
            end
        end
    elseif (x.fleeUntil or 0) >= now() then
        return
    end
    -- Under a parachute (out of the Velum in the Prison Break finale's jump, client/mocap.lua): steered to where its
    -- intent goes, as a player would (falling, it opens the chute itself); nothing else till it is down.
    local chute = GetPedParachuteState(ped)
    -- (in the air with a parachute and not under one yet: its parachute task again first; found 2026-11-26, the jump's
    -- own TASK_PARACHUTE, client/mocap.lua, was overtaken by the acts the bots were given the same moment, 'move' and
    -- 'enter', before the parachute had taken: all three jumpers fell 590 m straight down without one)
    if chute == -1 and inVeh == 0 and HasPedGotWeapon(ped, PARACHUTE, false) and IsEntityPositionFrozen(ped) ~= 1
       and GetEntityHeightAboveGround(ped) > CHUTE_TASK_ABOVE then
        if (x.chuteAt or 0) < now() - 1000 then
            TaskParachute(ped, true, true)
            x.chuteAt, x.issued = now(), nil
        end
        return
    end
    -- (opened 150 m up at the latest: found 2026-11-25, a bot steered by the parachute task fell the whole 580 m
    -- into the sea without opening it, and another was still falling at 153 m)
    if chute == 0 and GetEntityHeightAboveGround(ped) < CHUTE_OPEN_AT then ForcePedToOpenParachute(ped) end
    if chute >= 0 and chute <= 2 then
        local to = it and (it.to or it.at)
        local goal = it and it.veh and entityOf(it.veh)
        if not to and goal then
            local g = GetEntityCoords(goal)
            to = { g.x, g.y, g.z }
        end
        -- (off a cliff: the way it jumped, until nothing stands between it and its goal)
        if x.glide and to and (x.glideAt or 0) < now() - 1000 then
            x.glideAt = now()
            if glideClear(GetEntityCoords(ped), vec(to)) then x.glide = nil end
        end
        to = x.glide or to
        local key = to and ('%.0f,%.0f'):format(to[1], to[2]) or 'none'
        if x.chuteTo ~= key then
            if to then
                TaskParachuteToTarget(ped, to[1] + 0.0, to[2] + 0.0, to[3] + 0.0)
            else
                TaskParachute(ped, false, false)
            end
            x.chuteTo, x.issued = key, nil
        end
        return
    end
    x.chuteTo = nil
    if x.leapOff and now() - x.leapOff > 5000 then x.leapOff, x.glide = nil, nil end      -- (down again)
    if not x.leapOff and not grounded(ped, x, it) then x.leapTo = nil return end
    if not it then return end
    if x.seq ~= it.seq then
        if x.issued == 'fight' or x.fighting or x.fellBack then RemovePedDefensiveArea(ped, false) end
        reset(x)
        x.seq = it.seq
        if it.act ~= 'work' and it.act ~= 'photo' and it.act ~= 'hack' and it.act ~= 'mask' then
            ClearPedSecondaryTask(ped)
            if IsPedUsingAnyScenario(ped) then ClearPedTasks(ped) end
        end
    end
    -- A fight with what threatens the crew, when the intent allows: a driver keeps driving.
    local veh = GetVehiclePedIsIn(ped, false)
    local driving = veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped
    -- (one it can't see, behind a wall, holds it BLIND_FIGHT_MS; then it goes on, and only one in sight stops it again)
    local fightNow = it.combat and COMBAT_OK[it.act] and not driving and threatNear(ped)
    if fightNow then
        if threatNear(ped, true) then x.sawAt, x.passBy = now(), nil end
        x.sawAt = x.sawAt or now()
        if now() - x.sawAt > BLIND_FIGHT_MS then x.passBy = true end
        if x.passBy then fightNow = false end
    else
        x.sawAt, x.passBy = nil, nil
    end
    if fightNow then
        if not x.fighting then
            weaponFor(ped)
            -- (held about where it was, in the cover there, not drawn out after them; on foot only: a passenger
            -- shoots from its seat)
            if veh == 0 then
                local here = GetEntityCoords(ped)
                SetPedSphereDefensiveArea(ped, here.x, here.y, here.z, 12.0, false, false)
            end
            TaskCombatHatedTargetsAroundPed(ped, THREAT_RANGE, 0)
            x.fighting, x.calmAt = true, nil
        end
        return
    end
    if x.fighting then
        x.calmAt = x.calmAt or now()
        if now() - x.calmAt < 3000 then return end
        x.fighting, x.calmAt, x.issued, x.fellBack, x.backAt = nil, nil, nil, nil, nil
        RemovePedDefensiveArea(ped, false)
        ClearPedTasks(ped)
    end
    if it.act ~= 'fight' then goRound(ped, x, false) end
    if it.act ~= 'shoot' and it.act ~= 'fight' and it.act ~= 'crowd' then holster(ped) end
    local fn = A[it.act]
    if fn then fn(ped, it, x) end
end

-- ---- blips: every member sees the crew ---------------------------------------------------------------------------

local function blipFor(id, ped, info)
    local b = blips[id]
    if b and (not DoesBlipExist(b) or GetBlipInfoIdEntityIndex(b) ~= ped) then
        if DoesBlipExist(b) then RemoveBlip(b) end
        b = nil
    end
    if info.dead or M.unseen(info.team) then
        if b then RemoveBlip(b) end
        blips[id] = nil
        return
    end
    if not b then
        b = AddBlipForEntity(ped)
        SetBlipSprite(b, 1)
        SetBlipColour(b, 3)
        SetBlipScale(b, 0.8)
        ShowHeadingIndicatorOnBlip(b, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(info.name or 'Crew')
        EndTextCommandSetBlipName(b)
        blips[id] = b
    end
end

local function clearAll()
    for _, b in pairs(blips) do
        if DoesBlipExist(b) then RemoveBlip(b) end
    end
    for _, x in pairs(st) do dropProp(x) end
    blips, st, dressed, yielded = {}, {}, {}, {}
    walked, wedged, circling, roadAt, rooted, roaming, farOut = {}, {}, {}, {}, {}, {}, {}      -- (the game reuses entity numbers)
    M.forgetWays()
end

--- Bot ped by bot id (negative), or nil (client/peds.lua: a ped a bot collected follows it).
function M.botPed(id)
    local info = M.state and M.state.bots and M.state.bots[tostring(id)]
    return info and entityOf(info.net)
end

local lastWanted
CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and s.bots and next(s.bots) then
            local wanted = anyoneWanted(s)
            if wanted ~= lastWanted then
                lastWanted = wanted
                for _, g in ipairs(LAW) do
                    for _, crew in ipairs(M.crewGroups()) do
                        SetRelationshipBetweenGroups(wanted and 5 or 3, g, crew)
                        SetRelationshipBetweenGroups(wanted and 5 or 3, crew, g)
                    end
                end
            end
            scanThreats(s, wanted)
            local me = M.serverId()
            local seen = {}
            for id, info in pairs(s.bots) do
                local ped = entityOf(info.net)
                if ped then
                    seen[ped] = true
                    blipFor(id, ped, info)
                    local bag = Entity(ped).state
                    if bag.pdBotHost == me and not NetworkHasControlOfEntity(ped) then NetworkRequestControlOfEntity(ped) end
                    local offBus = M.offBus and M.offBus[ped]          -- (getting off the prison bus: client/busexit.lua)
                    if not offBus and NetworkHasControlOfEntity(ped) and not IsPedDeadOrDying(ped, true) and bag.pdBot then
                        local ok, err = pcall(body, ped, bag.pdBot)
                        if not ok then print('[pd_mission] bot body: ' .. tostring(err)) end
                    elseif st[ped] and not offBus then
                        dropProp(st[ped])
                        st[ped] = nil                       -- another client has it now: it applies it all again
                    end
                elseif blips[id] then
                    RemoveBlip(blips[id])
                    blips[id] = nil
                end
            end
            for ped, x in pairs(st) do
                if not seen[ped] then
                    dropProp(x)
                    st[ped] = nil
                end
            end
            Wait(TICK_MS)
        else
            if next(blips) or next(st) then clearAll() end
            lastWanted = nil
            Wait(1000)
        end
    end
end)

-- Getting in beside a bot: GTA starts no entry for a player at a car an NPC outside their group sits in (F did
-- nothing at the passenger door with a bot at the wheel, found 2026-11-21). So F next to a car a bot of the run
-- is in gets the local player in here: the free seat whose door is nearest (the driver's too: the bot moves over).
local DOOR_SEATS = { [0] = -1, [1] = 0, [2] = 1, [3] = 2 }
local enterLog = { stage = 'loaded' }   -- dev: how far the last F at a bot's car got
local INPUT_ENTER = 23
local fHeld = false

--- The nearest vehicle within 5 m that a bot of the run sits in, or 0.
local function botVehicleNear(p, s)
    local best, bestD = 0, 5.0
    for _, info in pairs(s.bots or {}) do
        local ped = entityOf(info.net)
        local veh = ped and GetVehiclePedIsIn(ped, false) or 0
        if veh ~= 0 then
            local d = #(GetEntityCoords(veh) - p)
            if d < bestD then best, bestD = veh, d end
        end
    end
    return best
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and s.bots and next(s.bots) then
            local me = PlayerPedId()
            -- (the press edge read here: IsControlJustPressed never came through for this thread, found 2026-11-21)
            local held = (IsControlPressed(0, INPUT_ENTER) or IsDisabledControlPressed(0, INPUT_ENTER)) and true or false
            local pressed = held and not fHeld
            fHeld = held
            if pressed and not IsPedInAnyVehicle(me, false) then
                local p = GetEntityCoords(me)
                local veh = botVehicleNear(p, s)
                enterLog = { stage = 'press', veh = veh }
                if veh ~= 0 then
                    local best, bestD
                    for door, seat in pairs(DOOR_SEATS) do
                        if seat < GetVehicleMaxNumberOfPassengers(veh) and (IsVehicleSeatFree(veh, seat)
                            or seat == -1 and not IsPedAPlayer(GetPedInVehicleSeat(veh, -1))) then      -- (the bot makes way; a player doesn't)
                            local d = #(GetEntryPositionOfDoor(veh, door) - p)
                            if d < 3.0 and (not bestD or d < bestD) then best, bestD = seat, d end
                        end
                    end
                    -- once F is let go: while it is held GTA's own refused entry keeps clearing the player's tasks
                    enterLog.best = best
                    if best then
                        local seat, t = best, GetGameTimer()
                        while (IsControlPressed(0, INPUT_ENTER) or IsDisabledControlPressed(0, INPUT_ENTER)) and GetGameTimer() - t < 1500 do
                            Wait(0)
                        end
                        Wait(100)
                        -- the wheel: once the bot has made way (it moves over, or gets out when the seat beside
                        -- it is taken)
                        t = GetGameTimer()
                        while seat == -1 and GetPedInVehicleSeat(veh, -1) ~= 0 and GetGameTimer() - t < 4000 do Wait(50) end
                        -- (still somebody at it: not this door, or the player would go for them)
                        local taken = seat == -1 and DoesEntityExist(veh) and M.crewPed(GetPedInVehicleSeat(veh, -1))
                        if DoesEntityExist(veh) and not taken and not IsPedInAnyVehicle(PlayerPedId(), false) then
                            ClearPedTasks(PlayerPedId())
                            TaskEnterVehicle(PlayerPedId(), veh, 10000, seat, 1.0, 1, 0)
                            enterLog.stage, enterLog.at = 'task', GetGameTimer()
                        end
                    end
                end
            end
            Wait(0)
        else
            Wait(500)
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then clearAll() end
end)

--- Dev: the bots this client owns, as its body sees them.
exports('devBots', function()
    local out = {}
    for id, info in pairs(M.state and M.state.bots or {}) do
        local ped = entityOf(info.net)
        local x = ped and st[ped]
        out[id] = { owned = ped and NetworkHasControlOfEntity(ped) or false, host = ped and Entity(ped).state.pdBotHost,
                    intent = ped and Entity(ped).state.pdBotIntent, issued = x and x.issued, phase = x and x.phase,
                    fighting = x and x.fighting, task = ped and GetScriptTaskStatus(ped, 0x93A5526E),
                    sail = ped and M.sailRoute(GetVehiclePedIsIn(ped, false)), held = x and x.held ~= nil, onScreen = ped and IsEntityOnScreen(ped) == 1,
                    camDist = ped and #(GetFinalRenderedCamCoord() - GetEntityCoords(ped)),
                    hopStill = x and x.hopStill and now() - x.hopStill or nil,
                    pos = ped and GetEntityCoords(ped), collision = ped and HasCollisionLoadedAroundEntity(ped) == 1,
                    hp = ped and GetEntityHealth(ped), armour = ped and GetPedArmour(ped),
                    kit = ped and Entity(ped).state.pdBotKit, fellBack = x and x.fellBack ~= nil }
    end
    out.enter = enterLog
    return out
end)
