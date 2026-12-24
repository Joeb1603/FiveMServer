-- The bots' long ways (client/bots.lua): the shortest road to a far-off place against a clock, and a jump off a cliff with a
-- parachute. (A file of their own: Lua allows 200 local names in one.)

local PARACHUTE = joaat('GADGET_PARACHUTE')

local function now() return GetGameTimer() end
local function flat(a, b) return #(vector2(a.x, a.y) - vector2(b.x, b.y)) end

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
local LEG_A_FRAME = 2                -- points tried in a frame (all 32 in one: a frame of 57 ms, measured 2026-12-24)

local function nextLeg(p, to)
    if flat(p, to) < LEG_NEAR then return nil end
    local best, sum
    local tried = 0
    for r = 700.0, 1000.0, 300.0 do
        for turn = 0, 15 do
            tried = tried + 1
            if tried % LEG_A_FRAME == 0 then Wait(0) end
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

--- The leg a car driven the long way against a clock is on, in x.leg (.at: where to; nil: as GTA goes). `seq`: its intent's
--- number, false when it isn't driven so. True when it changed.
function M.legs(veh, seq, p, to, x)
    if not seq or flat(p, to) <= WAY_FAR then
        if not x.leg then return false end
        x.leg = nil
        return true
    end
    local l = x.leg
    if not loadWay(veh, p, to) then
        x.leg = nil
        return l ~= nil
    end
    if l and l.to == seq then
        if l.found then                                -- (looked for, below: on to it)
            l.at, l.found, l.since = l.found.at, nil, now()
            return true
        end
        if l.busy or l.at and flat(p, l.at) >= LEG_ON or not l.at and now() - l.since <= 10000 then return false end
    else
        l = { to = seq, since = now() }
        x.leg = l
    end
    -- (over some frames, driving on meanwhile)
    l.busy = true
    CreateThread(function()
        local ok, at = pcall(nextLeg, p, to)
        l.busy, l.found = nil, { at = ok and at or nil }
    end)
    return false
end

local LEAP_DROP, LEAP_FAR = 60.0, 80.0         -- a goal this far down, and this far off on the map
local LEAP_REACH, LEAP_STEP = 48.0, 4.0        -- how far off an edge to jump from is looked for
local LEAP_MS = 15000                          -- a run at one that didn't end in the air: another way down
local GLIDE, GLIDE_TO = 2.5, 200.0             -- metres forward per metre down under a parachute; as far as that must be clear
local LEAP_OUT, LEAP_UP = 14.0, 5.0            -- m/s off the edge, a running jump's (theirs is a player's, off a bike or not)
local LEAP_GAP_MS = 3000                       -- one at a time (four at once, one caught in another's canopy fell)
local LEAP_AGAIN_MS = 20000                    -- a place where it came to nothing: tried again after so long
local lastLeap = 0

--- Is the way down from p to `to` clear of the hills?
function M.glideClear(p, to)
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
function M.leap(ped, to, x)
    local p = GetEntityCoords(ped)
    if x.leapOff then return now() - x.leapOff < 3000 end
    if p.z - to.z < LEAP_DROP or flat(p, to) < LEAP_FAR or not HasPedGotWeapon(ped, PARACHUTE, false) then return false end
    if x.leapNot and #(x.leapNot - p) < 30.0 and now() - x.leapNotAt < LEAP_AGAIN_MS then return false end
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
            x.leapNot, x.leapNotAt = p, now()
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
        x.leapNot, x.leapNotAt = p, now()              -- (still up here after it: another way down)
        SetEntityHeading(ped, GetHeadingFromVector_2d(way.x, way.y))
        TaskParachute(ped, true, true)
        SetEntityVelocity(ped, way.x * LEAP_OUT, way.y * LEAP_OUT, LEAP_UP)
    elseif now() - x.leapAt > LEAP_MS then
        x.leapTo, x.leapNot, x.leapNotAt = nil, p, now()
        return false
    elseif now() - x.leapTold > 1500 and GetEntitySpeed(ped) < 0.5 then
        -- (told while it was still getting off its bike, the run is dropped: found 2026-12-24, it stood at the edge till the
        -- clock ran out)
        x.leapTold = now()
        TaskGoStraightToCoord(ped, x.leapTo.x, x.leapTo.y, p.z, 3.0, LEAP_MS, GetHeadingFromVector_2d(x.leapWay.x, x.leapWay.y), 0.5)
    end
    return true
end

--- A passenger of an aircraft high over its goal, with a parachute on: out of the door, one at a time, and down to it
--- (client/bots.lua steers it). Found 2026-12-24, the Humane Labs Raid: the ground team told to go to the parking lot stayed
--- in the Valkyrie, which never landed, and with a player on that team the rule waits for their bot too. True while at it.
local OUT_ABOVE, OUT_FAR = 80.0, 400.0          -- at least this high over the goal and the ground; at most this far off on the map
local OUT_MS = 4000                             -- its own way out of the door that long, then put out
function M.jumpFrom(ped, veh, to, x)
    local p = GetEntityCoords(ped)
    if not IsThisModelAHeli(GetEntityModel(veh)) and not IsThisModelAPlane(GetEntityModel(veh)) then return false end
    if GetPedInVehicleSeat(veh, -1) == ped or not HasPedGotWeapon(ped, PARACHUTE, false) then return false end
    if p.z - to.z < OUT_ABOVE or GetEntityHeightAboveGround(veh) < OUT_ABOVE or flat(p, to) > OUT_FAR then return false end
    if not x.outAt then
        if now() - lastLeap < LEAP_GAP_MS then return true end
        lastLeap, x.outAt = now(), now()
        TaskLeaveVehicle(ped, veh, 4160)                       -- (out, however high and fast)
    elseif now() - x.outAt > OUT_MS then
        local side = GetOffsetFromEntityInWorldCoords(veh, 5.0, -2.0, -4.0)
        x.outAt = nil
        ClearPedTasksImmediately(ped)
        SetEntityCoordsNoOffset(ped, side.x, side.y, side.z, false, false, false)
    end
    return true
end
