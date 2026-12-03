-- Vehicle damage probe: copy car VNET's dents onto a fresh local car beside it by SetVehicleDamage, and say
-- how close it got and how long it took. GRID, GAIN (force per metre missing), MAXF, TOL, ITER, PERFRAME.
local src = NetToVeh(VNET)
local model = GetEntityModel(src)
local min, max = GetModelDimensions(model)
-- the box's surface at about STEP metres (the faces' points; corners and edges once)
local step = STEP or 0.25
local function count(a, b) return math.max(2, math.floor((b - a) / step + 0.5) + 1) end
local nx, ny, nz = count(min.x, max.x), count(min.y, max.y), count(min.z, max.z)
local pts, surf = {}, {}
for i = 0, nx - 1 do for j = 0, ny - 1 do for k = 0, nz - 1 do
    if i == 0 or i == nx - 1 or j == 0 or j == ny - 1 or k == nz - 1 then
        pts[#pts + 1] = vector3(min.x + (max.x - min.x) * i / (nx - 1), min.y + (max.y - min.y) * j / (ny - 1), min.z + (max.z - min.z) * k / (nz - 1))
        surf[#pts] = true
    end
end end end
local target = {}
for n, o in ipairs(pts) do target[n] = #GetVehicleDeformationAtPos(src, o.x, o.y, o.z) end

if CLONE and DoesEntityExist(CLONE) then DeleteEntity(CLONE) end
local p = GetOffsetFromEntityInWorldCoords(PlayerPedId(), 0.0, 8.0, 0.5)
local v = CreateVehicle(model, p.x, p.y, p.z, GetEntityHeading(src), false, false)
SetVehicleOnGroundProperly(v)
local c1, c2 = GetVehicleColours(src)
SetVehicleColours(v, c1, c2)
CLONE = v
Wait(300)
if FREEZE then FreezeEntityPosition(v, true) end
SetEntityDynamic(v, true)
ActivatePhysics(v)
local static0 = IsEntityStatic(v)

local maxF, tol = MAXF or 20.0, TOL or 0.01
local t0, f0 = GetGameTimer(), GetFrameCount()
local hits, iter = 0, 0
local sep = SEP or 1.2
local gainOf, last, stuck = {}, {}, {}
local function read(n) local o = pts[n] return #GetVehicleDeformationAtPos(v, o.x, o.y, o.z) end
for it = 1, ITER or 12 do
    iter = it
    for n, l in pairs(last) do
        local got = read(n) - l.before
        if got < 0.002 and l.f >= 8 then stuck[n] = true end
        gainOf[n] = math.max(got / l.f, 0.0005)
    end
    last = {}
    local todo = {}
    for n, o in ipairs(pts) do
        if target[n] > 0.005 and (surf[n] or not SURFONLY) and not stuck[n] then
            local cur = read(n)
            local miss = target[n] - cur
            if miss > tol then todo[#todo + 1] = { n = n, o = o, miss = miss, cur = cur } end
        end
    end
    if #todo == 0 then break end
    table.sort(todo, function(a, b) return a.miss > b.miss end)
    local done = {}
    for _, t in ipairs(todo) do
        local clear = true
        for _, d in ipairs(done) do if #(d - t.o) < sep then clear = false break end end
        if clear then
            local g = gainOf[t.n]
            local f = g and math.min(maxF, math.max(0.5, t.miss / g * (DAMP or 0.8))) or (FIRST or 2.0)
            SetVehicleDamage(v, t.o.x, t.o.y, t.o.z, f, 1000.0, true)
            last[t.n] = { before = t.cur, f = f }
            done[#done + 1] = t.o
            hits = hits + 1
        end
    end
    Wait(ROUNDMS or 100)
end
local nstuck = 0 for _ in pairs(stuck) do nstuck = nstuck + 1 end
STUCK = nstuck
local ms, frames = GetGameTimer() - t0, GetFrameCount() - f0
local errs, over, maxErr, overs = 0, 0, 0, {}
for n, o in ipairs(pts) do
    local cur = #GetVehicleDeformationAtPos(v, o.x, o.y, o.z)
    local e = cur - target[n]
    if math.abs(e) > 0.01 then errs = errs + 1 end
    if math.abs(e) > 0.01 then if e > 0 then over = over + 1 end overs[#overs + 1] = ('%s %.2f,%.2f,%.2f t%.3f c%.3f'):format(surf[n] and 'S' or 'i', o.x, o.y, o.z, target[n], cur) end
    maxErr = math.max(maxErr, math.abs(e))
end
local fine = {}
if VERIFY then
    local fe, fmax, fn = 0, 0, 0
    for i = 0, VERIFY[1] - 1 do for j = 0, VERIFY[2] - 1 do for k = 0, VERIFY[3] - 1 do
        local o = vector3(min.x + (max.x - min.x) * i / (VERIFY[1] - 1), min.y + (max.y - min.y) * j / (VERIFY[2] - 1),
            min.z + (max.z - min.z) * k / (VERIFY[3] - 1))
        local a, b = #GetVehicleDeformationAtPos(src, o.x, o.y, o.z), #GetVehicleDeformationAtPos(v, o.x, o.y, o.z)
        if a > 0.01 or b > 0.01 then fn = fn + 1 fe = fe + math.abs(a - b) fmax = math.max(fmax, math.abs(a - b)) end
    end end end
    fine = { dented = fn, meanErr = fn > 0 and fe / fn or 0, maxErr = fmax }
end
return { npts = #pts, ndent = (function() local c = 0 for i = 1, #pts do if target[i] > 0.005 then c = c + 1 end end return c end)(), fine = fine, iter = iter, hits = hits, ms = ms, frames = frames, off = errs, over = over, maxErr = maxErr,
    stuck = STUCK, static0 = static0, static = IsEntityStatic(v), overs = overs, body = GetVehicleBodyHealth(v), windowsOk = IsVehicleWindowIntact(v, 6) }
