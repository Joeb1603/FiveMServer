-- The mask shop: its assistant (Rockstar's: S_M_Y_Shop_MASK at their spot, tools/clothing/maskshop.json) and
-- the stall's counter.
-- GTA Online doesn't let you rob the mask stall; here it can be (ours): while pd_robbery runs and has a post
-- at the stall, the assistant is its shared, robbable clerk and this file doesn't make one. Without it, every
-- client makes its own local, invincible assistant while it is near, as pd_guns does for its clerks.
-- The counter (ours): the stall has no till, and its hat rack stood right in front of him. Every client near
-- the stall hides the hat rack (a model hide, as pd_guns hides its wall props) and puts a market table with a
-- till in its place, local objects, so the cash bag can be reached from the pavement. pd_robbery's till and bag
-- spots for the stall (MASK_LAYOUT in tools/robbery/robrules.py) are on this table.

local MODEL = joaat("s_m_y_shop_mask")
-- Their spot is on the floor (as every clothes shop's: pd_robbery puts its clerks 1 m above it).
local POS, HEADING = vec3(-1334.8491, -1276.6334, 3.9635), 129.316
local NEAR, FAR = 60.0, 80.0

-- The hat rack (a map building, model known only by its hash) and the counter, in the assistant's frame.
local HAT_RACK = { pos = vec3(-1335.8412, -1276.7919, 4.3618), model = 0xFF93AA35 }
-- The table's left end leaves a gap to the T-shirt table wide enough to walk round to the till (measured: at 0.5
-- right of him it left 0.3 m and a ped stuck there).
local TABLE = { model = joaat('prop_ven_market_table1'), right = 0.75, forward = 0.9 }
local TILL = { model = joaat('prop_till_01'), right = 0.3, forward = 0.88 }

local clerk
local counter -- { table, till } while dressed

local function frame(right, forward, up)
    local h = math.rad(HEADING)
    return vec3(POS.x + right * math.cos(h) - forward * math.sin(h), POS.y + right * math.sin(h) + forward * math.cos(h), POS.z + up)
end

local function load(model)
    RequestModel(model)
    local deadline = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(0) end
    return HasModelLoaded(model)
end

local function dress()
    CreateModelHide(HAT_RACK.pos.x, HAT_RACK.pos.y, HAT_RACK.pos.z, 0.5, HAT_RACK.model, true)
    if not (load(TABLE.model) and load(TILL.model)) then return end
    -- CreateObject lifts an object by its own bounds: both are put exactly with SetEntityCoordsNoOffset
    local tmin, tmax = GetModelDimensions(TABLE.model)
    local at = frame(TABLE.right, TABLE.forward, -tmin.z)
    local tbl = CreateObject(TABLE.model, at.x, at.y, at.z, false, false, false)
    SetEntityCoordsNoOffset(tbl, at.x, at.y, at.z, false, false, false)
    SetEntityHeading(tbl, HEADING)
    FreezeEntityPosition(tbl, true)
    local lmin = GetModelDimensions(TILL.model)
    local top = at.z + tmax.z
    local lp = frame(TILL.right, TILL.forward, 0.0)
    local till = CreateObject(TILL.model, lp.x, lp.y, top - lmin.z, false, false, false)
    SetEntityCoordsNoOffset(till, lp.x, lp.y, top - lmin.z, false, false, false)
    SetEntityHeading(till, HEADING)
    FreezeEntityPosition(till, true)
    SetModelAsNoLongerNeeded(TABLE.model)
    SetModelAsNoLongerNeeded(TILL.model)
    counter = { tbl, till }
end

local function undress()
    RemoveModelHide(HAT_RACK.pos.x, HAT_RACK.pos.y, HAT_RACK.pos.z, 0.5, HAT_RACK.model, false)
    for _, obj in ipairs(counter or {}) do
        if DoesEntityExist(obj) then DeleteEntity(obj) end
    end
    counter = nil
end

local function robberyPost()
    if GetResourceState('pd_robbery') ~= 'started' then return false end
    local ok, has = pcall(function() return exports.pd_robbery:hasPostAt(vec3(POS.x, POS.y, POS.z + 1.0), 4.0) end)
    return ok and has
end

local function spawn()
    if not load(MODEL) then return end
    -- CreatePed takes the feet: their spot is on the stall's floor (measured: one 1 m higher left him in the air)
    clerk = CreatePed(26, MODEL, POS.x, POS.y, POS.z, HEADING, false, false)
    SetModelAsNoLongerNeeded(MODEL)
    SetEntityInvincible(clerk, true)
    SetBlockingOfNonTemporaryEvents(clerk, true)
    SetPedCanRagdoll(clerk, false)
    -- let him settle on the floor before freezing him there
    local settle = GetGameTimer() + 2000
    while DoesEntityExist(clerk) and not HasCollisionLoadedAroundEntity(clerk) and GetGameTimer() < settle do Wait(0) end
    Wait(500)
    if not DoesEntityExist(clerk) then return end
    FreezeEntityPosition(clerk, true)
    TaskStartScenarioInPlace(clerk, 'WORLD_HUMAN_STAND_IMPATIENT', 0, true)
end

local function remove()
    if clerk and DoesEntityExist(clerk) then DeleteEntity(clerk) end
    clerk = nil
end

CreateThread(function()
    while true do
        local distance = #(GetEntityCoords(cache.ped) - POS)
        if not counter and distance < NEAR then dress()
        elseif counter and distance > FAR then undress() end
        local ours = not robberyPost()
        if not clerk and ours and distance < NEAR then spawn()
        elseif clerk and (distance > FAR or not ours) then remove() end
        Wait(1000)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then
        remove()
        undress()
    end
end)
