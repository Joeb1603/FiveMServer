-- A bot at the controls of a plane or helicopter (ours: Online has no bots; Joe's decision that a bot can fill any
-- role). client/bots.lua's drive and park acts hand an aircraft over to this. The game's own flying tasks do the
-- flying, as Rockstar's scripts use them: TASK_PLANE_MISSION and TASK_HELI_MISSION to a point, TASK_PLANE_LAND
-- between a runway's two ends (their runways, below), TASK_PLANE_TAXI on the ground. A target on the ground is
-- landed at; one in the air is flown to.
--   A plane on the ground far from its target taxis to the nearest runway's end, lines up and takes off along it,
--   climbs, cruises, lands on the runway nearest the target and taxis to it.
--   A helicopter climbs, flies over, and lands on the spot (their HF_LandOnArrival), or hovers at an airborne one.

local MISSION_GOTO, MISSION_ESCORT_REAR, MISSION_LAND = 4, 12, 19       -- their VEHICLE_MISSION
local HF_LandOnArrival, HF_MaintainHeightAboveTerrain = 32, 4096       -- their HELIMODE

-- Runways from their scripts, each touchdown end first: LSIA's two (net_gang_boss.sch), Sandy Shores' (the AI tests'
-- gtest_airplane.sc), McKenzie Field's (Trevor2.sc). A plane lands between the two ends, from whichever is nearer.
local RUNWAYS = {
    { name = 'LSIA',         a = vector3(-804.025, -3345.826, 12.614), b = vector3(-1743.819, -2815.538, 13.9) },
    { name = 'LSIA (short)', a = vector3(-1272.944, -2162.101, 12.445), b = vector3(-1622.164, -2778.220, 13.9) },
    { name = 'Sandy Shores', a = vector3(1061.6, 3071.7, 41.0), b = vector3(1703.5, 3261.8, 40.9) },
    { name = 'McKenzie',     a = vector3(1917.368, 4707.804, 40.192), b = vector3(2001.851, 4746.581, 40.060) },
}

local LAND_HEIGHT = 15.0            -- a target this near the ground is landed at
local LAND_RADIUS = 80.0            -- ... unless it may be reached from further off than this (the skydive point: 320)
local CRUISE_HEIGHT = 180.0         -- a plane's height over the ground on the way
local PLANE_SPEED, HELI_SPEED = 60.0, 40.0
local APPROACH = 2000.0             -- a landing plane lines up this far out on the runway's centreline
local APPROACH_NEAR = 400.0         -- ... and starts the landing within this of that point
local APPROACH_HEIGHT = 150.0
local LAND_STOP = 0.7               -- the landing task's stop: this far down the runway from its touchdown end
local GO_AROUND_OFF = 600.0         -- landing, this far off the runway's line (or past its far end): round again
local HELP_DOWN = 4.0               -- from the second landing on, over the runway: down at least this (m/s)
local ROLL_BRAKE_FROM = 300.0       -- still rolling fast this near the runway's far end: braked by hand
local CRUISE_ALTITUDE = 450.0       -- a plane's height on the way (over the sea's level), until LOW_FROM out
local LOW_FROM = 5000.0
local TERRAIN_CLEAR = 150.0         -- at least this over the highest ground on the way
local TAXI_SPEED = 10.0
local RETASK_MS = 15000

local function now() return GetGameTimer() end
local function vec(t) return vector3(t[1] + 0.0, t[2] + 0.0, t[3] + 0.0) end
local function flat(a, b) return #(vector2(a.x, a.y) - vector2(b.x, b.y)) end

local function groundAt(p)
    local ok, z = GetGroundZFor_3dCoord(p.x, p.y, p.z + 50.0, false)
    return ok and z or p.z
end

function M.aircraft(veh)
    local model = GetEntityModel(veh)
    if IsThisModelAPlane(model) then return 'plane' end
    if IsThisModelAHeli(model) then return 'heli' end
end

local GROUND_H = 5.0                -- a plane this low over the ground stands on it (one just put down reads 2-3.5 m)
local CLEAR_PRIMARY_VEHICLE_TASK = 0xE4A094DE05C0210C     -- (their native; no name in this runtime)

--- A plane stopped on the ground: the flight task it was on taken from it (the vehicle's own task, which outlives
--- the pilot's: a temporary action such as the brake hands the plane back to it when it ends, and "brake until
--- stopped" ends at once on a plane standing still), and its engine off. Found 2026-11-26: put down by the off-screen
--- hops beside Sandy Shores' runway, the Velum took up its last approach again at full throttle and was wrecked on
--- the hangars, in two runs out of two.
function M.ground(veh)
    if not NetworkHasControlOfEntity(veh) then return end
    Citizen.InvokeNative(CLEAR_PRIMARY_VEHICLE_TASK, veh)
    SetVehicleEngineOn(veh, false, true, true)
end

--- A plane a bot parked is held where it stands (pdParked: frozen) until it is flown again, by the bot (M.fly) or
--- by a player at its controls (client/peds.lua). Found 2026-11-26: parked at Sandy Shores with its engine off,
--- something still started it now and then, and the Velum crept 37 m into a hangar's wall; its propeller ground at
--- the wall from then on, and it caught fire and blew up as the crew boarded.
function M.park(veh)
    -- (by its frozen state, not the mark: client/bots.lua's off-screen hold lets it go again when it ends)
    if not NetworkHasControlOfEntity(veh) or IsEntityPositionFrozen(veh) == 1 or GetEntitySpeed(veh) > 1.0 then return end
    FreezeEntityPosition(veh, true)
    if not Entity(veh).state.pdParked then Entity(veh).state:set('pdParked', true, true) end
end

function M.unpark(veh)
    if not Entity(veh).state.pdParked or not NetworkHasControlOfEntity(veh) then return end
    FreezeEntityPosition(veh, false)
    Entity(veh).state:set('pdParked', nil, true)
end

--- The highest ground (GTA's heightmap, known everywhere, unlike the ground probe that needs the place streamed in)
--- on the straight line from a to b, sampled every 150 m.
local function terrainMax(a, b)
    local d = flat(a, b)
    local n = math.max(1, math.ceil(d / 150.0))
    local top = -100.0
    for i = 0, n do
        local q = a + (b - a) * (i / n)
        top = math.max(top, GetHeightmapTopZForPosition(q.x, q.y))
    end
    return top
end

local function nearestRunway(p)
    local best, bestD
    for _, r in ipairs(RUNWAYS) do
        local d = flat(p, (r.a + r.b) / 2)
        if not bestD or d < bestD then best, bestD = r, d end
    end
    return best, bestD
end

--- How far from the runway's line (on the map), and how far along it from a (0 to 1 inside it).
local function onRunway(r, p)
    local ab = r.b - r.a
    local len2 = ab.x * ab.x + ab.y * ab.y
    local t = ((p.x - r.a.x) * ab.x + (p.y - r.a.y) * ab.y) / len2
    local q = r.a + ab * math.max(0.0, math.min(1.0, t))
    return flat(p, q), t
end

local DF_ForceStraightLine, DF_PreferNavmeshRoute = 16777216, 4194304
local DF_TAXI = DF_PreferNavmeshRoute | 8 | 32 | 16           -- (and steer round stationary cars, objects and peds)

--- On the ground at taxi speed, by the navmesh round what is in the way. Their TASK_PLANE_TAXI didn't move the Velum
--- out of McKenzie Field's hangar at all (found 2026-11-22: it stood 6 m in, at 0 m/s, for minutes), and a straight
--- line taxied it into an LSIA hangar's back wall (wrecked); the game's drive task does move a plane on the ground.
local function taxi(ped, veh, to, straight)
    TaskVehicleDriveToCoord(ped, veh, to.x, to.y, to.z, TAXI_SPEED, 0, GetEntityModel(veh), straight and DF_ForceStraightLine or DF_TAXI, 6.0, 0.0)
end

--- The last stretch on the ground, by script: none of the game's own taxiing moves a plane here (found 2026-11-22:
--- TASK_PLANE_TAXI and a vehicle mission in DF_PlaneTaxiMode left the Velum standing on LSIA's apron, the drive task
--- took off with it). Turned toward the spot at most 15 degrees a look and rolled at taxi speed while three probes
--- 16 m ahead (the nose and both wingtips) are clear; blocked, it turns off 60 degrees one way, then the other.
local TAXI_ROLL = 6.0
local PROBE_AHEAD, WING = 16.0, 7.0

--- Is the way along `heading` clear for the plane (three probes from its nose and wingtips, PROBE_AHEAD long)?
local function clearAlong(veh, heading)
    local p = GetEntityCoords(veh)
    local r = math.rad(heading)
    local fx, fy = -math.sin(r), math.cos(r)                -- (GTA's heading: 0 is north, turning left)
    local sx, sy = fy, -fx
    for _, side in ipairs({ -WING, 0.0, WING }) do
        local a = vector3(p.x + sx * side + fx * 4.0, p.y + sy * side + fy * 4.0, p.z + 0.6)
        local b = vector3(a.x + fx * PROBE_AHEAD, a.y + fy * PROBE_AHEAD, a.z)
        local ray = StartExpensiveSynchronousShapeTestLosProbe(a.x, a.y, a.z, b.x, b.y, b.z, 1 | 16, veh, 7)
        local _, hit = GetShapeTestResult(ray)
        if hit == 1 then return false end
    end
    return true
end

local TAXI_BUMPS = 4
local LINE_UP_DEG, LINE_UP_AHEAD = 15.0, 80.0   -- a take-off roll starts with the nose this near the runway's line

local function scriptTaxi(ped, veh, to, x)
    if not NetworkHasControlOfEntity(veh) then return end
    if x.flyPhase ~= 'roll' then
        x.flyPhase, x.flyAt, x.detour, x.detourUntil, x.side = 'roll', now(), nil, 0, 1.0
        TaskVehicleTempAction(ped, veh, 1, 1000000)            -- (the pilot holds still; the script steers)
    end
    -- Bumping into what the probes miss (a wing on a hangar), out of every player's sight: after TAXI_BUMPS knocks that
    -- cost it health, put at its spot (found 2026-11-26: the Plane setup's Velum backed and filled against something
    -- 200 m from LSIA's hangar for 80 s, losing health at every knock, until it was lost).
    local hp = GetEntityHealth(veh)
    if x.taxiHp and hp < x.taxiHp - 3 then x.bumps = (x.bumps or 0) + 1 end
    x.taxiHp = hp
    if (x.bumps or 0) >= TAXI_BUMPS and (IsEntityOnScreen(veh) ~= 1 or (M.state and M.state.watch)) then
        x.bumps = 0
        SetEntityCoords(veh, to.x, to.y, to.z + 1.0, false, false, false, false)
        SetVehicleOnGroundProperly(veh)
        SetVehicleForwardSpeed(veh, 0.0)
        return
    end
    local p = GetEntityCoords(veh)
    local toward = GetHeadingFromVector_2d(to.x - p.x, to.y - p.y)
    local want = x.detour and now() < x.detourUntil and x.detour or toward
    if not clearAlong(veh, want) then
        -- Blocked: the first clear heading turning away on its own side (30 degrees at a time), for 1.5 s; it
        -- follows the wall round (to a hangar's door).
        want = nil
        for _, sign in ipairs({ x.side, -x.side }) do
            for step = 1, 6 do
                local h = toward + sign * step * 30.0
                if clearAlong(veh, h) then want = h break end
            end
            if want then
                if sign ~= x.side then x.side = sign end        -- (boxed in on its side: the other way round)
                break
            end
        end
        if not want then SetVehicleForwardSpeed(veh, 0.0) return end
        x.detour, x.detourUntil = want, now() + 1500
    end
    if want ~= toward and clearAlong(veh, toward) then want = toward end   -- round the corner as soon as it's clear
    local h = GetEntityHeading(veh)
    local diff = ((want - h + 180.0) % 360.0) - 180.0
    SetEntityHeading(veh, h + math.max(-20.0, math.min(20.0, diff)))
    SetVehicleForwardSpeed(veh, math.abs(diff) > 45.0 and 1.5 or math.min(TAXI_ROLL, math.max(2.0, flat(p, to) / 3.0)))
end

--- A plane on the ground that hasn't moved for 4 s (in a hangar, against a wall): straight ahead 40 m first.
local function unstickGround(ped, veh, x, from)
    if x.turnOutUntil then
        if now() < x.turnOutUntil then scriptTaxi(ped, veh, from, x) return true end
        x.turnOutUntil, x.flyPhase = nil, nil
    end
    if GetEntitySpeed(veh) > 0.5 then x.stillSince = nil return false end
    x.stillSince = x.stillSince or now()
    if now() - x.stillSince < 4000 then return false end
    x.stillSince = nil
    -- Nose to a wall: turned round by the script's taxi toward the runway's end for 8 s instead (found 2026-11-24:
    -- straight ahead was into an LSIA hangar's corner, by turns with the navmesh taxi, until the engine burned).
    if from and not clearAlong(veh, GetEntityHeading(veh)) then
        x.turnOutUntil = now() + 8000
        scriptTaxi(ped, veh, from, x)
        return true
    end
    local ahead = GetOffsetFromEntityInWorldCoords(veh, 0.0, 40.0, 0.0)
    taxi(ped, veh, ahead, true)
    x.flyPhase, x.flyAt = 'out ahead', now()
    return true
end

local function task(x, phase, fn)
    if x.flyPhase == phase and x.flyAt and now() - x.flyAt < RETASK_MS then return end
    x.flyPhase, x.flyAt = phase, now()
    fn()
end

--- Is another vehicle on the way ahead of this plane on the ground (within 120 m ahead, 14 m either side)?
local function runwayBlocked(veh)
    for _, v in ipairs(GetGamePool('CVehicle')) do
        if v ~= veh and not IsEntityDead(v) then
            local rel = GetOffsetFromEntityGivenWorldCoords(veh, GetEntityCoords(v))
            if rel.y > 4.0 and rel.y < 120.0 and math.abs(rel.x) < 14.0 and math.abs(rel.z) < 8.0 then return true end
        end
    end
    return false
end

local HYDRA = joaat('hydra')
local LIFT_TO, LIFT_SPEED = 45.0, 9.0       -- a jump jet: straight up to this height, then forward
local NO_RUNWAY = 2500.0                    -- no runway within this (the carrier): straight ahead from where it stands

--- A Hydra on the ground goes up on its nozzles (their pilots do; GTA's flying task doesn't by itself), then flies on.
--- True while it does.
local function liftOff(ped, veh, x)
    if GetEntityModel(veh) ~= HYDRA then return false end
    if not x.lifting then
        if IsEntityInAir(veh) and GetEntityHeightAboveGround(veh) > 3.0 then return false end
        x.lifting = now()
        if NetworkHasControlOfEntity(veh) then Citizen.InvokeNative(CLEAR_PRIMARY_VEHICLE_TASK, veh) end
        SetVehicleFlightNozzlePositionImmediate(veh, 1.0)
        TaskVehicleTempAction(ped, veh, 1, 1000)
        x.flyPhase = 'lift'
    end
    if not NetworkHasControlOfEntity(veh) then return true end
    if GetEntityHeightAboveGround(veh) < LIFT_TO and now() - x.lifting < 15000 then
        SetEntityVelocity(veh, 0.0, 0.0, LIFT_SPEED)
        return true
    end
    x.lifting, x.flyPhase = nil, nil
    SetVehicleFlightNozzlePosition(veh, 0.0)
    SetVehicleLandingGear(veh, 1)
    SetVehicleForwardSpeed(veh, 45.0)
    return false
end

local function planeFly(ped, veh, to, radius, x)
    local p = GetEntityCoords(veh)
    local gz = groundAt(to)
    local landing = to.z - gz < LAND_HEIGHT and radius < LAND_RADIUS
    local air = IsEntityInAir(veh) and GetEntityHeightAboveGround(veh) > 3.0     -- (not a bounce on the ground)
    if (x.lifting or not air and not (landing and flat(p, to) < 1000.0)) and liftOff(ped, veh, x) then return end
    if x.flyPhase == nil and GetEntityModel(veh) == HYDRA then air = IsEntityInAir(veh) and GetEntityHeightAboveGround(veh) > 3.0 end
    -- (on the ground, a plane takes off along the runway whatever its goal: found 2026-11-26, the Velum parked at the
    -- east end of Sandy Shores' runway was sent straight at the jump zone, rolled off the runway's end and crashed)
    if not landing and air then
        return task(x, 'cruise', function()
            TaskPlaneMission(ped, veh, 0, 0, to.x, to.y, to.z, MISSION_GOTO, PLANE_SPEED, radius + 0.0, -1.0,
                             math.floor(to.z), 50, false)
        end)
    end
    if not air then
        x.goArounds = nil
        if x.flyPhase == 'out ahead' and now() - x.flyAt < 8000 then return end
        -- Just landed: the landing rolls out first (found 2026-11-22: taxiing at 17 m/s off the runway, into a hangar),
        -- braked by hand if it is still fast near the runway's end (found 2026-11-22: the Velum rolled the length of
        -- LSIA's main runway at 20 m/s and off its end into the fence).
        if x.flyPhase == 'land' and GetEntitySpeed(veh) > 5.0 then
            if x.landEnd and flat(p, x.landEnd) < ROLL_BRAKE_FROM and NetworkHasControlOfEntity(veh) then
                SetVehicleForwardSpeed(veh, GetEntitySpeed(veh) * 0.8)
            end
            return
        end
        local here, runwayD = nearestRunway(p)
        if runwayD > NO_RUNWAY then
            return task(x, 'take off', function()
                local ahead = GetOffsetFromEntityInWorldCoords(veh, 0.0, 1500.0, 0.0)
                TaskPlaneMission(ped, veh, 0, 0, ahead.x, ahead.y, p.z + CRUISE_HEIGHT, MISSION_GOTO, PLANE_SPEED, 100.0, -1.0,
                                 math.floor(p.z + CRUISE_HEIGHT), 60, false)
            end)
        end
        local off, along = onRunway(here, p)
        local from, toward = here.a, here.b
        if along > 0.5 then from, toward = here.b, here.a end
        if (x.turnOutUntil or (x.flyPhase == 'to runway' and now() - (x.flyAt or 0) > 3000))
           and unstickGround(ped, veh, x, from) then
            return
        end
        local rw, rwD = nearestRunway(to)
        -- (up to 1 km: found 2026-11-24, the Velum's landing on LSIA rolled out 840 m from the hangar, and it set off
        -- back to a runway's end to take off again)
        if landing and flat(p, to) < 1000.0 and rwD < 3000.0 and onRunway(rw, p) < 400.0 then
            return scriptTaxi(ped, veh, to, x)                               -- landed: in to the spot
        end
        -- On the ground and far from the target: out to the nearest runway's end, then along it into the air.
        if off > 25.0 then
            -- (near it, by the script's taxi, which turns the plane round deliberately: found 2026-11-26, parked 30 m off
            -- the end of Sandy Shores' runway facing away from it, GTA's drive task took the Velum the wrong way into
            -- the fence, and the unsticking's "straight ahead" pushed it further in)
            if flat(p, from) < 150.0 then return scriptTaxi(ped, veh, from, x) end
            return task(x, 'to runway', function() taxi(ped, veh, from) end)
        end
        -- Lined up along the runway before the take-off roll: turned and rolled toward a point LINE_UP_AHEAD down it
        -- by the script's taxi till the nose is within LINE_UP_DEG of it (found 2026-11-26: parked just past the end of
        -- Sandy Shores' runway facing north-east, the Velum was given its take-off at once, set off the wrong way into
        -- a fence, and later started its roll facing south, across the runway's end, and crashed).
        do
            local d = (toward - from) / #(toward - from)
            local want = GetHeadingFromVector_2d(d.x, d.y)
            local diff = math.abs(((want - GetEntityHeading(veh) + 180.0) % 360.0) - 180.0)
            if diff > LINE_UP_DEG and x.flyPhase ~= 'take off' then
                return scriptTaxi(ped, veh, from + d * LINE_UP_AHEAD, x)
            end
        end
        -- A vehicle on the runway ahead: brakes and waits for it (found 2026-11-22: the Vagos' reinforcements drive
        -- in along McKenzie's runway, and the Velum on its take-off roll hit one and blew up).
        -- (for 25 s at most: a car parked there for good would hold it for ever)
        local blocked = runwayBlocked(veh)
        if blocked then x.blockedSince = x.blockedSince or now() else x.blockedSince = nil end
        if blocked and now() - x.blockedSince < 25000 then
            if x.flyPhase ~= 'runway blocked' then
                -- (its take-off taken from it for the wait: the brake alone hands it back as soon as the plane stops)
                if NetworkHasControlOfEntity(veh) then Citizen.InvokeNative(CLEAR_PRIMARY_VEHICLE_TASK, veh) end
                TaskVehicleTempAction(ped, veh, 27, 4000)
                x.flyPhase, x.flyAt = 'runway blocked', now()
            end
            return
        end
        local dir = (toward - from) / #(toward - from)
        local climb = toward + dir * 1500.0
        return task(x, 'take off', function()
            TaskPlaneMission(ped, veh, 0, 0, climb.x, climb.y, groundAt(climb) + CRUISE_HEIGHT, MISSION_GOTO, PLANE_SPEED,
                             100.0, -1.0, math.floor(CRUISE_HEIGHT), 100, false)
        end)
    end
    -- In line with the runway first: a point on its centreline APPROACH out from the end it touches down at (the end
    -- whose approach point is nearer), then their landing task (found 2026-11-22: started 2.2 km out and across the
    -- runway, the Velum came down in Del Perro). Once the landing is under way it is left to it.
    if x.flyPhase == 'land' then
        -- (past the runway's far end still in the air, or far off its line: round again from an approach, as a player
        -- goes round; found 2026-11-26, the Plane setup's Velum, shot up to a quarter of its health at McKenzie, came in
        -- high and slow, floated the length of LSIA's runway 20-30 m up at 21 m/s, and flew on out to sea the same way
        -- until it went in 1.5 km off the coast. From the second try on it is helped down over the runway, nose down,
        -- as a player who came in high would put it down.)
        local lr = x.landRunway
        local side, t = 0.0, 0.0
        if lr then
            -- (from the runway's line, not its ends: on the approach it is 2 km short of them)
            local ab = lr.b - lr.a
            local len = math.sqrt(ab.x * ab.x + ab.y * ab.y)
            t = ((p.x - lr.a.x) * ab.x + (p.y - lr.a.y) * ab.y) / (len * len)
            side = math.abs((p.x - lr.a.x) * ab.y - (p.y - lr.a.y) * ab.x) / len
        end
        if lr and (t > 1.0 or side > GO_AROUND_OFF) then
            x.flyPhase, x.landRunway, x.goArounds = nil, nil, (x.goArounds or 0) + 1
        else
            if lr and (x.goArounds or 0) >= 1 and t > 0.0 and t < LAND_STOP and GetEntityHeightAboveGround(veh) > 6.0
               and NetworkHasControlOfEntity(veh) then
                local v = GetEntityVelocity(veh)
                if v.z > -HELP_DOWN then SetEntityVelocity(veh, v.x, v.y, -HELP_DOWN) end
            end
            return task(x, 'land', function() end)
        end
    end
    local rw = nearestRunway(to)
    local a, b = rw.a, rw.b
    local function approachOf(touch, far)
        local dir = (far - touch) / #(far - touch)
        return touch - dir * APPROACH
    end
    local pa, pb = approachOf(a, b), approachOf(b, a)
    if flat(p, pb) < flat(p, pa) then a, b, pa = b, a, pb end
    -- High over the county (the hills west of Vinewood rise past 400 m: found 2026-11-22, a shot-up Velum flew into
    -- them at 263 m), down to the approach height for the last few kilometres.
    local high = flat(p, pa) > LOW_FROM
    if flat(p, pa) > APPROACH_NEAR then
        return task(x, high and 'approach high' or 'approach', function()
            -- (and always over the highest ground between here and there: found 2026-11-22, down to the approach
            -- height 5 km out, the Velum flew into the Chumash hills between it and the sea)
            local z = math.max(high and CRUISE_ALTITUDE or groundAt(pa) + APPROACH_HEIGHT, terrainMax(p, pa) + TERRAIN_CLEAR)
            TaskPlaneMission(ped, veh, 0, 0, pa.x, pa.y, z, MISSION_GOTO, PLANE_SPEED, APPROACH_NEAR * 0.5, -1.0,
                             math.floor(z), high and 150 or 60, false)
        end)
    end
    -- (stopping LAND_STOP of the way down, not at the far end, where the fence is)
    local stop = a + (b - a) * LAND_STOP
    x.landEnd, x.landRunway = b, { a = a, b = b }
    return task(x, 'land', function() TaskPlaneLand(ped, veh, a.x, a.y, a.z, stop.x, stop.y, stop.z) end)
end

local function heliFly(ped, veh, to, radius, x)
    local p = GetEntityCoords(veh)
    local gz = groundAt(to)
    local landing = to.z - gz < LAND_HEIGHT and radius < LAND_RADIUS
    SetHeliBladesFullSpeed(veh)
    if landing and flat(p, to) < 80.0 then
        return task(x, 'land', function()
            TaskHeliMission(ped, veh, 0, 0, to.x, to.y, gz, MISSION_LAND, 8.0, math.max(radius * 0.5, 2.0), -1.0, 0, 0,
                            -1.0, HF_LandOnArrival)
        end)
    end
    local height = landing and gz + 40.0 or to.z
    return task(x, 'fly', function()
        TaskHeliMission(ped, veh, 0, 0, to.x, to.y, height, MISSION_GOTO, HELI_SPEED, math.max(radius, 10.0), -1.0,
                        landing and 40 or math.floor(height), 30, -1.0, landing and HF_MaintainHeightAboveTerrain or 0)
    end)
end

--- Fly the aircraft the bot is at the controls of to `it.to` (within it.radius).
function M.fly(ped, veh, it, x)
    local to, radius = vec(it.to), (it.radius or 4.0) + 0.0
    M.unpark(veh)
    -- A plane already on the ground at its goal on the ground stays there (found 2026-11-26: set down on Sandy
    -- Shores' runway at its landing point by the off-screen hops, the Velum was throttled up for a take-off with its
    -- gear still in, and crashed 50 m on, killing its pilot).
    local p = GetEntityCoords(veh)
    -- (on the ground by its height, not IsEntityInAir, which a plane just set down reads for a moment: found the same
    -- day, set down at its landing point the Velum read as in the air, was throttled up for a take-off, and drove into
    -- Sandy Shores' hangars at 36 m/s)
    if M.aircraft(veh) == 'plane' and GetEntityHeightAboveGround(veh) < GROUND_H and flat(p, to) <= math.max(radius, 4.0)
       and math.abs(p.z - to.z) < 10.0 then
        return M.hold(ped, veh, x)
    end
    SetVehicleEngineOn(veh, true, true, false)
    if M.aircraft(veh) == 'plane' then
        -- (up only well clear of the ground: found 2026-11-26, taxiing over bumps read as in the air, the gear went up
        -- on the ground and the Velum scraped along LSIA on its belly, losing health until it was lost)
        SetVehicleLandingGear(veh, (IsEntityInAir(veh) and GetEntityHeightAboveGround(veh) > 3.0) and 1 or 0)
        return planeFly(ped, veh, to, radius, x)
    end
    return heliFly(ped, veh, to, radius, x)
end

--- Nowhere to go: a plane on the ground brakes, one in the air circles; a helicopter in the air holds where it is.
function M.hold(ped, veh, x)
    local p = GetEntityCoords(veh)
    -- (a plane on the ground that bounced, or was shot or hit, reads as in the air for a moment: found 2026-11-26, the
    -- Velum parked at Sandy Shores took off to "circle" at the runway's height and flew into the hills by the prison;
    -- only one well up circles)
    if not IsEntityInAir(veh) or M.aircraft(veh) == 'plane' and GetEntityHeightAboveGround(veh) < 30.0 then
        -- (a plane's engine off: the brake is a 10 s action after which GTA took up the pilot's last flight task again,
        -- found 2026-11-26, and the parked Velum took off by itself; M.fly starts it again)
        -- (and its flight task taken from it, and kept still whatever still drives it: M.ground)
        local still = M.aircraft(veh) == 'plane' and GetEntityHeightAboveGround(veh) < GROUND_H
        if still then
            SetVehicleEngineOn(veh, false, true, true)
            if GetEntitySpeed(veh) > 2.0 and NetworkHasControlOfEntity(veh) then SetVehicleForwardSpeed(veh, 0.0) end
            M.park(veh)
        end
        -- (and no brake for it: the temporary action is a driving task, which starts the engine, and the plane idled
        -- on between brakes; found 2026-11-26, set down at Sandy Shores the Velum crept 37 m into a hangar's wall)
        return task(x, 'hold ground', function()
            if still then M.ground(veh) return end
            TaskVehicleTempAction(ped, veh, 27, 10000)
        end)
    end
    if M.aircraft(veh) == 'plane' then
        return task(x, 'circle', function()
            TaskPlaneMission(ped, veh, 0, 0, p.x, p.y, p.z, 9, PLANE_SPEED, 300.0, -1.0, math.floor(p.z), 80, false)
        end)
    end
    return task(x, 'hover', function()
        TaskHeliMission(ped, veh, 0, 0, p.x, p.y, p.z, MISSION_GOTO, 5.0, 5.0, -1.0, math.floor(p.z), 20, -1.0, 0)
    end)
end

--- A helicopter keeping with a vehicle it protects (their MISSION_ESCORT_REAR), its guns on whatever threatens.
--- One that stands still (the Velum parked at Sandy Shores waiting for the ground team) is guarded from over it
--- (ours: found 2026-11-26, escorting from behind a plane that wasn't moving, the Buzzard never left its pad).
local GUARD_ABOVE = 35.0
function M.escort(ped, veh, target, x)
    SetVehicleEngineOn(veh, true, true, false)
    SetHeliBladesFullSpeed(veh)
    if GetEntitySpeed(target) < 5.0 then
        local t = GetEntityCoords(target)
        return task(x, ('guard %d,%d'):format(math.floor(t.x / 25.0), math.floor(t.y / 25.0)), function()
            TaskHeliMission(ped, veh, 0, 0, t.x, t.y, t.z + GUARD_ABOVE, MISSION_GOTO, HELI_SPEED, 15.0, -1.0,
                            math.floor(t.z + GUARD_ABOVE), 20, -1.0, 0)
        end)
    end
    return task(x, 'escort', function()
        TaskHeliMission(ped, veh, target, 0, 0.0, 0.0, 0.0, MISSION_ESCORT_REAR, HELI_SPEED + 20.0, 40.0, -1.0, 40, 30, -1.0, 0)
    end)
end

--- A helicopter's pilot fighting what threatens the vehicle it protects, with the helicopter's own guns (GTA's
--- combat from a vehicle with mounted guns: CA_USE_VEHICLE_ATTACK and ..._IF_VEHICLE_HAS_MOUNTED_GUNS), as a player
--- in the Buzzard does (ours: found 2026-11-26, the police Maverick and the NOOSE came at the Velum parked at Sandy
--- Shores with nobody to stop them).
function M.attack(ped, veh, target, x)
    SetVehicleEngineOn(veh, true, true, false)
    SetHeliBladesFullSpeed(veh)
    local tp = IsEntityAPed(target) and target or (IsEntityAVehicle(target) and GetPedInVehicleSeat(target, -1)) or 0
    if tp == 0 or IsPedDeadOrDying(tp, true) then return end
    SetPedCombatAttributes(ped, 1, true)                       -- CA_USE_VEHICLE
    SetPedCombatAttributes(ped, 52, true)                      -- CA_USE_VEHICLE_ATTACK
    SetPedCombatAttributes(ped, 53, true)                      -- CA_USE_VEHICLE_ATTACK_IF_VEHICLE_HAS_MOUNTED_GUNS
    return task(x, 'attack ' .. tostring(tp), function() TaskCombatPed(ped, tp, 0, 16) end)
end

-- Dev: the flying on its own, without a run (a run's bots may never get to their aircraft). A local pilot in a
-- local aircraft of `model` at `at` (vec4) is flown by M.fly to `to` within `radius`; devFlyTest() with no model
-- reads where it is: its phase log, position, height over the ground, speed.
local test
exports('devFlyTest', function(model, at, to, radius)
    if not model then
        if not test then return nil end
        local p = DoesEntityExist(test.veh) and GetEntityCoords(test.veh) or vector3(0, 0, 0)
        return { log = test.log, pos = p, air = IsEntityInAir(test.veh), speed = GetEntitySpeed(test.veh),
                 above = p.z - groundAt(p), left = flat(p, test.to), phase = test.x.flyPhase, done = test.done }
    end
    if test then
        test.stop = true
        if model == 'pause' then return true end                  -- (leaves the pilot and plane to other tasks)
        if DoesEntityExist(test.ped) then DeleteEntity(test.ped) end
        if DoesEntityExist(test.veh) then DeleteEntity(test.veh) end
        if model == 'stop' then test = nil return true end
    end
    model = type(model) == 'string' and joaat(model) or model
    RequestModel(model)
    RequestModel(joaat('s_m_m_pilot_01'))
    while not HasModelLoaded(model) or not HasModelLoaded(joaat('s_m_m_pilot_01')) do Wait(0) end
    local veh = CreateVehicle(model, at.x, at.y, at.z, at.w, false, false)
    local ped = CreatePedInsideVehicle(veh, 4, joaat('s_m_m_pilot_01'), -1, false, false)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetEntityLoadCollisionFlag(veh, true)
    test = { veh = veh, ped = ped, to = vector3(to.x, to.y, to.z), x = {}, log = {}, started = now() }
    local mine = test
    CreateThread(function()
        local last
        while not mine.stop and DoesEntityExist(veh) and DoesEntityExist(ped) do
            local p = GetEntityCoords(veh)
            if flat(p, mine.to) <= radius and math.abs(p.z - mine.to.z) <= math.max(radius, 4.0) then
                mine.done = math.floor((now() - mine.started) / 1000)
                M.hold(ped, veh, mine.x)
            else
                M.fly(ped, veh, { to = { mine.to.x, mine.to.y, mine.to.z }, radius = radius }, mine.x)
            end
            if mine.x.flyPhase ~= last then
                last = mine.x.flyPhase
                mine.log[#mine.log + 1] = { t = math.floor((now() - mine.started) / 1000), phase = last,
                                            pos = { math.floor(p.x), math.floor(p.y), math.floor(p.z) } }
            end
            Wait(500)
        end
    end)
    return true
end)

exports('devFlight', function()
    local out = {}
    for _, r in ipairs(RUNWAYS) do out[#out + 1] = r.name end
    return { runways = out, taxiNative = TaskPlaneTaxi ~= nil }
end)
