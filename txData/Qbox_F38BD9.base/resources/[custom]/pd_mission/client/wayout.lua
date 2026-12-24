-- A bot's way out of a yard that GTA's driving knows no road in. Its driving goes by road points only: from a place with none
-- it steers straight for the nearest, walls or not, and stays there (found 2026-12-24: Weed's Benson, parked in the
-- sawmill's timber yard; seven trucks out of seven stuck within ten metres, whatever the way of driving, the navmesh one
-- too). So the ground round it is felt out here: squares as wide as a car, from one to the next where the ground is even
-- enough and a body of the vehicle's width goes through, to the nearest road point that can be got to.

local STEP = 3.0                        -- m: a square
local REACH = 45                        -- squares from the vehicle at most
local MAX_SQUARES = 2600
local PER_FRAME = 40                    -- squares looked at in a frame
local NO_ROAD = 13.0                    -- further than this from any road point: a yard
local AT_ROAD = 6.0
local WIDE, TIGHT_COST = 1.6, 2.5       -- m of room beyond its width that it likes to have; what a square without costs
local MAX_RISE = 0.45                   -- m of height for a metre along
local AHEAD = 5                         -- squares along it the vehicle is sent at most
local OFF_IT = 25.0
local BEYOND = 20.0                     -- m: how far off the road beyond something parked across it is
local STUCK_MS, STUCK_UNSEEN_MS = 40000, 12000
local BLOCKED_AGAIN_MS = 15000
local AGAIN_MS = 45000
local ways = {}                         -- vehicle -> { state = 'busy' | 'ok' | 'none', pts, n, at, from }

local trail = {}                        -- vehicle -> where it has driven, every TRAIL_STEP m, the last of them last
local TRAIL_STEP, TRAIL_MAX, TRAIL_WIDE = 6.0, 40, 16.0

local function flat(a, b) return #(vector2(a.x, a.y) - vector2(b.x, b.y)) end

--- Does a body of radius r get from a to b (points on the ground)?
local function clear(a, b, r, veh)
    local up = r + 0.45                 -- (over kerbs and the lie of the ground)
    local h = StartExpensiveSynchronousShapeTestLosProbe(a.x, a.y, a.z + 1.0, b.x, b.y, b.z + 1.0, 1 | 2 | 16, veh, 7)
    local _, hit = GetShapeTestResult(h)
    if hit == 1 or hit == true then return false end
    h = StartShapeTestSweptSphere(a.x, a.y, a.z + up, b.x, b.y, b.z + up, r, 1 | 2 | 16, veh, 7)
    local tries, status = 0
    repeat
        status, hit = GetShapeTestResult(h)
        if status == 1 then Wait(0) end
        tries = tries + 1
    until status ~= 1 or tries > 10
    return status == 2 and hit ~= 1 and hit ~= true
end

local function byRoad(a, b)
    local l = CalculateTravelDistanceBetweenPoints(a.x, a.y, a.z, b.x, b.y, b.z)
    return l < 99999.0 and l or nil
end

local function search(veh, w, blocked)
    local from = GetEntityCoords(veh)
    local lo, hi = GetModelDimensions(GetEntityModel(veh))
    local r = (hi.x - lo.x) / 2 + 0.1
    local ok, gz = GetGroundZFor_3dCoord(from.x, from.y, from.z + 1.0, false)
    local start = vector3(from.x, from.y, ok and gz or from.z)
    -- (the road points about, nearest first; the way is to whichever is come to first)
    local nodes = {}
    local whole = blocked and byRoad(from, blocked)
    for n = 1, 40 do
        local found, q = GetNthClosestVehicleNode(from.x, from.y, from.z, n, 1, 3.0, 0)
        if not found or flat(q, from) > REACH * STEP then break end
        if not blocked then
            nodes[#nodes + 1] = q
        elseif flat(q, from) > BEYOND then                               -- (where it hasn't come by: its road goes on there)
            local been = false
            for _, o in ipairs(trail[veh] or {}) do if flat(q, o) < TRAIL_WIDE then been = true break end end
            -- (and nearer by road to where it is going: found 2026-12-24, the way round led back to the yard's other end)
            if not been and whole and (byRoad(q, blocked) or whole) > whole - BEYOND * 0.5 then been = true end
            if not been then nodes[#nodes + 1] = q end
        end
    end
    w.nodes = #nodes
    if #nodes == 0 then w.state = 'none' return end
    local function left(p)
        local best = math.huge
        for _, q in ipairs(nodes) do
            if math.abs(q.z - p.z) < 4.0 or flat(q, p) > 20.0 then best = math.min(best, flat(q, p)) end
        end
        return best
    end
    local open, seen, looked = { { ix = 0, iy = 0, p = start, g = 0.0, f = left(start) } }, { ['0:0'] = 0.0 }, 0
    while #open > 0 and looked < MAX_SQUARES do
        local bi = 1
        for i = 2, #open do if open[i].f < open[bi].f then bi = i end end
        local c = table.remove(open, bi)
        looked = looked + 1
        if looked % PER_FRAME == 0 then Wait(0) end
        if not DoesEntityExist(veh) then return end
        if left(c.p) < AT_ROAD then
            local pts = {}
            while c do table.insert(pts, 1, c.p) c = c.from end
            if #pts < 2 then return end
            w.pts, w.n, w.to, w.state, w.looked = pts, 1, pts[2], 'ok', looked
            M.lastWay = { pts = pts, looked = looked, ms = GetGameTimer() - w.at, blocked = blocked ~= nil }
            return r
        end
        for dx = -1, 1 do
            for dy = -1, 1 do
                local ix, iy = c.ix + dx, c.iy + dy
                local key = ix .. ':' .. iy
                local len = STEP * math.sqrt(dx * dx + dy * dy)
                if len > 0.0 and math.abs(ix) <= REACH and math.abs(iy) <= REACH and (not seen[key] or seen[key] > c.g + len + 0.1) then
                    local x, y = start.x + ix * STEP, start.y + iy * STEP
                    local g, z = GetGroundZFor_3dCoord(x, y, c.p.z + 2.0, false)
                    if g and math.abs(z - c.p.z) <= MAX_RISE * len then
                        local at = vector3(x, y, z)
                        if clear(c.p, at, r, veh) then
                            local cost = c.g + len * (clear(c.p, at, r + WIDE, veh) and 1.0 or TIGHT_COST)
                            if not seen[key] or cost < seen[key] - 0.1 then
                                seen[key] = cost
                                open[#open + 1] = { ix = ix, iy = iy, p = at, g = cost, f = cost + left(at), from = c }
                            end
                        end
                    end
                end
            end
        end
    end
    w.state, w.looked = 'none', looked
end

--- Put it further along its way, facing along it (stuck for good on the way it is on).
local function putOn(veh, w, n)
    local a, b = w.pts[n], w.pts[math.min(n + 1, #w.pts)]
    if n == #w.pts then a, b = w.pts[n - 1] or w.pts[n], w.pts[n] end
    local at = w.pts[n]
    SetEntityCoords(veh, at.x, at.y, at.z + 0.5, false, false, false, false)
    if a ~= b then SetEntityHeading(veh, GetHeadingFromVector_2d(b.x - a.x, b.y - a.y)) end
    SetVehicleForwardSpeed(veh, 0.0)
    M.toGround(veh)
end

--- Along the way: w.to is the furthest point of it that the vehicle can go straight to without touching anything (found
--- 2026-12-24: sent to one round a corner, the Benson cut it, into the sawmill's chip bin).
local function follow(veh, w, r)
    local best, since = 0, GetGameTimer()
    while ways[veh] == w and w.state == 'ok' and DoesEntityExist(veh) do
        local p = GetEntityCoords(veh)
        local near, nd = w.n, math.huge
        for i = w.n, math.min(w.n + 6, #w.pts) do
            local d = flat(p, w.pts[i])
            if d < nd then near, nd = i, d end
        end
        if nd > OFF_IT then ways[veh] = nil return end                  -- (put somewhere else)
        w.n = near
        if near == #w.pts or flat(p, w.pts[#w.pts]) < 6.0 then
            ways[veh] = { state = 'none', at = GetGameTimer(), from = p }
            return
        end
        local ok, gz = GetGroundZFor_3dCoord(p.x, p.y, p.z + 1.0, false)
        local from = vector3(p.x, p.y, ok and gz or w.pts[near].z)
        local to = w.pts[near + 1]
        for i = math.min(near + AHEAD, #w.pts), near + 2, -1 do
            if clear(from, w.pts[i], r + 0.2, veh) then to = w.pts[i] break end
        end
        w.to = to
        local t = GetGameTimer()
        if near > best or t - w.asked > 2000 then best, since = math.max(best, near), t end
        if t - since > (M.botUnseen(veh) and STUCK_UNSEEN_MS or STUCK_MS) and not M.playerAboard(veh) and NetworkHasControlOfEntity(veh) then
            putOn(veh, w, math.min(near + 3, #w.pts))
            since = t
        end
        if t - w.asked > 30000 then ways[veh] = nil return end           -- (left, or on other orders)
        Wait(200)
    end
end

--- Where the bot at this vehicle's wheel is to drive next to get out of a yard; nil where it needs no help (a road by it,
--- or no way found), false while the way is being looked for. `blocked`: where it is going, when something stands on the
--- road it is on (a car parked across it): a way round it, to the road beyond.
function M.wayOut(veh, blocked)
    local p = GetEntityCoords(veh)
    local w = ways[veh]
    if w then w.asked = GetGameTimer() end
    local tr = trail[veh]
    if not tr then tr = {} trail[veh] = tr end
    if #tr == 0 or flat(tr[#tr], p) > TRAIL_STEP then
        tr[#tr + 1] = p
        if #tr > TRAIL_MAX then table.remove(tr, 1) end
    end
    if w and w.state == 'ok' then return w.to end
    if w and w.state == 'busy' then return false end
    if w and GetGameTimer() - w.at < (blocked and BLOCKED_AGAIN_MS or AGAIN_MS) and #(p - w.from) < 60.0 then return nil end
    local ok, node = GetClosestVehicleNode(p.x, p.y, p.z, 1, 3.0, 0)
    -- (road points stand far apart on a highway: on the road itself, or driving along, it needs no help)
    if not blocked and (GetEntitySpeed(veh) > 3.0 or ok and #(node - p) < NO_ROAD or IsPointOnRoad(p.x, p.y, p.z, veh)) then return nil end
    if not HasCollisionLoadedAroundEntity(veh) then return nil end
    w = { state = 'busy', at = GetGameTimer(), asked = GetGameTimer(), from = p }
    ways[veh] = w
    CreateThread(function()
        local r = search(veh, w, blocked)
        if w.state ~= 'ok' then w.state = 'none' return end
        follow(veh, w, r)
    end)
    return false
end

CreateThread(function()
    while true do
        Wait(10000)
        for v in pairs(ways) do if not DoesEntityExist(v) then ways[v] = nil end end
        for v in pairs(trail) do if not DoesEntityExist(v) then trail[v] = nil end end
    end
end)

--- A run is over: the game reuses entity numbers.
function M.forgetWays() ways, trail = {}, {} end

exports('devWays', function() return ways, M.lastWay end)
--- Feel out a way for this vehicle now: { state, nodes, looked, pts } (dest: as wayOut's `blocked`).
exports('devFeel', function(veh, dest)
    local w = { state = 'busy', at = GetGameTimer() }
    CreateThread(function() search(veh, w, dest) w.done = true end)
    while not w.done do Wait(50) end
    local pts = {}
    for i, q in ipairs(w.pts or {}) do pts[i] = ('%.0f,%.0f,%.0f'):format(q.x, q.y, q.z) end
    return { state = w.state, nodes = w.nodes, looked = w.looked, pts = pts }
end)
