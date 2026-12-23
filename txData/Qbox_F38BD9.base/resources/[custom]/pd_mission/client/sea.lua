-- A boat's way over the water, for a bot at its wheel (client/bots.lua): a path over 50 m squares of GTA's own water
-- and height maps, which need nothing streamed in. Found 2026-12-23: Pacific Standard - Signal's crews set off in their
-- Seasharks from a bay whose way out is north, for a meeting point to the south; GTA's boat driving went straight
-- there and both ran aground on the sand at once.

local CELL = 50.0
local MAX_CELLS = 15000        -- squares looked at for one route (about 6 km each way): the nearest one found is taken
local PER_FRAME = 500          -- ... of them a frame
local LAND_COST = 1.3          -- the way left over land from where a boat puts in, against the same over water
local SHORE_COST = 8           -- a square that may hold land counts as this many of open water
local SWIM_COST = 5            -- ... and the swim from there to the land
local SHALLOWS = 3             -- the last squares of a way that ends ashore may be this many by the shore
local LEG_REACHED = 45.0       -- this near a turn of the route: on to the next
local ASTRAY = 200.0           -- this far from the leg it is on: a new route

local kinds = {}               -- square -> 0 land, 1 water with some land in it, 2 open water (it never changes)
local routes = {}              -- vehicle -> { to, points, i, searching }

local function key(cx, cy) return (cx + 500) * 1000 + cy + 500 end
local function cellOf(v) return math.floor(v / CELL + 0.5) end

local function kindOf(cx, cy)
    local k = key(cx, cy)
    if kinds[k] then return kinds[k] end
    local x, y = cx * CELL, cy * CELL
    local wet, wz = GetWaterHeightNoWaves(x, y, 50.0)
    local kind = 0
    if wet then
        if GetHeightmapTopZForPosition(x, y) < wz + 0.5 then kind = 2
        elseif GetHeightmapBottomZForPosition(x, y) < wz + 0.5 then kind = 1 end
    end
    kinds[k] = kind
    return kind
end

--- Open water all the way between two points?
local function clear(a, b)
    local d = #(a - b)
    local n = math.max(1, math.ceil(d / (CELL * 0.4)))
    for i = 0, n do
        local p = a + (b - a) * (i / n)
        if kindOf(cellOf(p.x), cellOf(p.y)) ~= 2 then return false end
    end
    return true
end

local function push(heap, node)
    local i = #heap + 1
    heap[i] = node
    while i > 1 do
        local up = i // 2
        if heap[up].f <= node.f then break end
        heap[i], heap[up] = heap[up], node
        i = up
    end
end

local function pop(heap)
    local top, last = heap[1], table.remove(heap)
    if #heap == 0 then return top end
    heap[1] = last
    local i = 1
    while true do
        local c = i * 2
        if c > #heap then break end
        if heap[c + 1] and heap[c + 1].f < heap[c].f then c = c + 1 end
        if heap[c].f >= last.f then break end
        heap[i], heap[c] = heap[c], last
        i = c
    end
    return top
end

--- What is left of the way from this square straight to the goal, on foot: by what it goes over, land or water to swim.
local function overland(cx, cy, goal)
    local from = vector2(cx * CELL, cy * CELL)
    local d = #(goal - from)
    local n, cost = math.max(1, math.ceil(d / CELL)), 0.0
    for i = 1, n do
        local at = from + (goal - from) * ((i - 0.5) / n)
        cost = cost + d / n * (kindOf(cellOf(at.x), cellOf(at.y)) == 0 and LAND_COST or SWIM_COST)
    end
    return cost
end

--- Is this place on the water, or by it: open water in its square or one next to it? A boat goes all the way there.
local function byWater(p)
    local cx, cy = cellOf(p.x), cellOf(p.y)
    for dx = -1, 1 do
        for dy = -1, 1 do
            if kindOf(cx + dx, cy + dy) == 2 then return true end
        end
    end
    return false
end

--- The turns of the way from `from` to open water within `reach` of `to`. A goal no water comes near: to where the
--- way there by sea and then by land is shortest (found 2026-12-23: from the Signal's island to Grapeseed the nearest
--- water is off the east coast, 8 km round the north; the shore across from the island is 700 m).
local function search(from, to, reach)
    local goal = vector2(to.x, to.y)
    local sx, sy = cellOf(from.x), cellOf(from.y)
    local wet = byWater(to)
    local first = { x = sx, y = sy, g = 0.0, f = 0.0, len = 0.0, shallow = 0 }
    local heap, seen, looked = { first }, { [key(sx, sy)] = 0.0 }, 0
    local best, bestD, found
    while #heap > 0 and looked < MAX_CELLS do
        local n = pop(heap)
        if n.g <= seen[key(n.x, n.y)] then
            looked = looked + 1
            if looked % PER_FRAME == 0 then Wait(0) end
            local d = #(vector2(n.x * CELL, n.y * CELL) - goal)
            local open = n == first or kindOf(n.x, n.y) == 2
            if open or n.shallow <= SHALLOWS then
                -- (by the water: the nearest open water to it, no landing short of it)
                local all = wet and (open and d or math.huge) or n.len * CELL + d * LAND_COST
                if not wet and (not best or all < bestD) then all = n.len * CELL + overland(n.x, n.y, goal) end
                if not best or all < bestD then best, bestD = n, all end
            end
            if open and d <= reach and n ~= first then found = n break end
            for dx = -1, 1 do
                for dy = -1, 1 do
                    local kind = (dx ~= 0 or dy ~= 0) and kindOf(n.x + dx, n.y + dy) or 0
                    if kind > 0 then
                        local step = math.sqrt(dx * dx + dy * dy)
                        local g = n.g + step * (kind == 2 and 1 or SHORE_COST)
                        local k = key(n.x + dx, n.y + dy)
                        if not seen[k] or g < seen[k] then
                            seen[k] = g
                            local m = { x = n.x + dx, y = n.y + dy, g = g, from = n, len = n.len + step,
                                        shallow = kind == 2 and 0 or n.shallow + 1 }
                            m.f = g + #(vector2(m.x * CELL, m.y * CELL) - goal) / CELL
                            push(heap, m)
                        end
                    end
                end
            end
        end
    end
    local all, n = {}, found or best
    while n and n ~= first do
        table.insert(all, 1, vector2(n.x * CELL, n.y * CELL))
        n = n.from
    end
    -- only the turns: a leg runs on for as long as the water is open the whole way
    local turns, at, i = {}, vector2(from.x, from.y), 1
    while i <= #all do
        local j = i
        while all[j + 1] and clear(at, all[j + 1]) do j = j + 1 end
        at = all[j]
        turns[#turns + 1] = at
        i = j + 1
    end
    -- (a goal in the water itself: to the very spot)
    if (not found or reach < CELL) and #turns > 0 and #(turns[#turns] - goal) < CELL * 1.5 and kindOf(cellOf(goal.x), cellOf(goal.y)) > 0 then
        turns[#turns + 1] = goal
    end
    return turns
end

--- Where the boat is to go next on its way to within `reach` of `to`, or nil while the way is being worked out.
function M.sail(veh, to, reach)
    local p = GetEntityCoords(veh)
    local r = routes[veh]
    if not r or #(r.to - to) > 5.0 or r.astray then
        r = { to = to, i = 1 }
        routes[veh] = r
        for v in pairs(routes) do if not DoesEntityExist(v) then routes[v] = nil end end
        CreateThread(function()
            local ok, turns = pcall(search, p, to, reach)
            r.points = ok and turns or {}
            r.start = vector2(p.x, p.y)
        end)
    end
    if not r.points then return nil end
    local here = vector2(p.x, p.y)
    while r.points[r.i + 1] and #(r.points[r.i] - here) < LEG_REACHED do r.i = r.i + 1 end
    local at = r.points[r.i]
    -- No way there by water: straight at a goal on the water, else here is as near as it goes (found 2026-12-23: beached
    -- by Paleto Forest with its goal in Grapeseed, a Seashark was hopped off-screen straight over the hills).
    if not at then
        if byWater(to) then return to end
        return p, true
    end
    -- off its way (it was moved, or drifted): the way from where it is now
    local a = r.points[r.i - 1] or r.start
    local along = at - a
    local t = math.max(0.0, math.min(1.0, ((here.x - a.x) * along.x + (here.y - a.y) * along.y) / math.max(1.0, along.x ^ 2 + along.y ^ 2)))
    if #(here - (a + along * t)) > ASTRAY then r.astray = true end
    local wet, wz = GetWaterHeightNoWaves(at.x, at.y, 50.0)
    r.leg = r.leg and r.legI == r.i and r.leg or vector3(at.x, at.y, wet and wz or 0.0)
    r.legI = r.i
    return r.leg, r.i == #r.points
end

--- Is the boat as near as the water goes to a place on land? Its crew goes on from there (the state bag pdLanded holds
--- the place: server/bots.lua travel). leg, last: M.sail's answers.
local LANDED, LANDED_AGROUND = 40.0, 150.0
--- aground: it gets no further (its driver's say): then the place its way ends counts from further off, whatever turn
--- of its way it is on (found 2026-12-23: creeping over the shallows short of it, a boat never came to its landing).
function M.landed(veh, to, reach, leg, last, aground)
    local points = aground and routes[veh] and routes[veh].points
    if points and #points > 0 then
        local at = points[#points]
        leg, last = vector3(at.x, at.y, leg.z), true
    end
    if not last or byWater(to) or #(vector2(leg.x, leg.y) - vector2(to.x, to.y)) <= reach + CELL then return false end
    if #(GetEntityCoords(veh).xy - leg.xy) > (aground and LANDED_AGROUND or LANDED) then return false end
    local was = Entity(veh).state.pdLanded
    if not was or was[1] ~= to.x or was[2] ~= to.y then Entity(veh).state:set('pdLanded', { to.x, to.y, to.z }, true) end
    return true
end

--- Dev: the way worked out for a boat.
--- For the traces (devBots): the turns of its way, and the one it is on.
function M.sailRoute(veh)
    local r = routes[veh]
    if not r then return nil end
    local turns = {}
    for i, p in ipairs(r.points or {}) do turns[i] = ('%d,%d'):format(math.floor(p.x), math.floor(p.y)) end
    return { on = r.i, turns = table.concat(turns, ' '), ready = r.points ~= nil }
end
