-- Any ped at gunpoint (tools/robbery/OVERHAUL.md, 2.6): who is held and by whom, how they take it, what they have on
-- them and when the police hear of it. Only people the game itself put on the street: never a player, the police or a
-- ped of ours. The robber's client reports ("I have been aiming at this one for half a second", "still am"); each is
-- checked here. What the ped does is client/street.lua's, on whichever client simulates them, from the ped's own state
-- bag `pdStreet`: { s = 'held' | 'run' | 'fight', by = the robber, down = on their knees, paid = has handed it over }.

local R = Rob.rules
local U = Rob.util
local AIM_FRESH_MS = 1200               -- an "I am aiming" report counts for this long
local LIMITS = { take = 400, aim = 250, rob = 400, kneel = 700 }
local AFTER_MS = 4000                   -- how long the state stays on somebody who runs or fights: enough for a new owner
local AMBIENT = { [4] = true, [5] = true }      -- population types: from a scenario, or walking about
local NEVER = { [joaat('COP') & 0xFFFFFFFF] = true, [joaat('ARMY') & 0xFFFFFFFF] = true }     -- relationship groups

-- Things in the hand that don't make somebody armed (as client/player.lua's): a phone or a coffee is an OBJECT.
local HARMLESS = {}
for _, name in ipairs({ 'WEAPON_UNARMED', 'WEAPON_FLASHLIGHT', 'WEAPON_SNOWBALL', 'WEAPON_FLARE', 'WEAPON_BALL', 'OBJECT' }) do
    HARMLESS[joaat(name) & 0xFFFFFFFF] = true
end

local holds = {}        -- ped -> { net, by, s, since, aimAt, real, seen, down, crime, ended }
local paid = {}         -- ped -> true: has nothing left (as long as this ped exists)
local takings = {}      -- src -> the times they were paid
local lastClaim = {}
local forced            -- dev: how the next ones take it

local function limited(src, kind)
    local now, mine = GetGameTimer(), lastClaim[src] or {}
    lastClaim[src] = mine
    if mine[kind] and now - mine[kind] < LIMITS[kind] then return true end
    mine[kind] = now
    return false
end

local function publish(ped, hold)
    if not DoesEntityExist(ped) then return end
    Entity(ped).state:set('pdStreet', hold and { s = hold.s, by = hold.by, down = hold.down, paid = paid[ped] } or nil, true)
end

--- The robber's ped, if they can be holding somebody up at `at` now.
local function robberAt(src, at, range)
    local player = exports.qbx_core:GetPlayer(src)
    local ped = GetPlayerPed(src)
    if not player or ped == 0 or GetEntityHealth(ped) <= 0 then return nil end
    if GetPlayerRoutingBucket(src) ~= 0 or Player(src).state.pdMission ~= nil then return nil end
    if #(GetEntityCoords(ped) - at) > range then return nil end
    return ped
end

--- Somebody the game put there, on foot, alive, and nobody else's.
local function anybody(ped)
    return ped ~= 0 and DoesEntityExist(ped) and GetEntityType(ped) == 1 and not IsPedAPlayer(ped)
        and AMBIENT[GetEntityPopulationType(ped)] and not NEVER[GetPedRelationshipGroupHash(ped) & 0xFFFFFFFF]
        and GetEntityHealth(ped) >= 100 and GetVehiclePedIsIn(ped, false) == 0 and GetEntityRoutingBucket(ped) == 0
end

--- How do they take a gun in their face? `tough`: the client's word for a gang member.
local function temper(ped, tough)
    if forced then return forced end
    local weapon = GetSelectedPedWeapon(ped)
    if tough or (weapon ~= 0 and not HARMLESS[weapon & 0xFFFFFFFF]) then
        return math.random(100) <= R.streetTough and 'fight' or 'held'
    end
    local roll = math.random(100)
    if roll <= R.streetBrave then return 'fight' end
    return roll <= R.streetBrave + R.streetRuns and 'run' or 'held'
end

--- The police hear of it: once, for the one who did it, unless they are dead or gone.
local function report(ped, hold, by)
    if hold.crime or hold.void or not hold.real then return end
    local robber = GetPlayerPed(hold.by)
    if robber == 0 or GetEntityHealth(robber) <= 0 then return end
    hold.crime = exports.pd_core:reportCrime({
        kind = 'mugging', by = by, coords = DoesEntityExist(ped) and GetEntityCoords(ped) or hold.at,
        stars = { [hold.by] = R.streetWanted }, delay = math.random(math.floor(R.copDelayMin), math.floor(R.copDelayMax)),
    })
end

local function turn(ped, hold, s)
    hold.s, hold.down, hold.ended = s, nil, GetGameTimer()
    publish(ped, hold)
end

local claims = {}

function claims.take(src, ped, arg)
    local hold = holds[ped]
    if hold or not anybody(ped) then return end
    local robber = robberAt(src, GetEntityCoords(ped), R.streetRange + 3.0)
    if not robber or not U.armed(robber) then return end
    for _, other in pairs(holds) do         -- one at a time
        if other.by == src and other.s == 'held' then return end
    end
    local now = GetGameTimer()
    hold = { net = NetworkGetNetworkIdFromEntity(ped), by = src, s = 'held', since = now, aimAt = now, seen = 0, at = GetEntityCoords(ped) }
    holds[ped] = hold
    local s = temper(ped, arg == true)
    if s == 'held' then publish(ped, hold) else turn(ped, hold, s) end
end

function claims.aim(_, _, seen, hold)
    hold.aimAt = GetGameTimer()
    hold.seen = math.max(0, math.min(50, math.floor(tonumber(seen) or 0)))
end

--- E: what they have on them. Once per person, and not from one after the other for ever.
function claims.rob(src, ped, seen, hold)
    claims.aim(src, ped, seen, hold)
    hold.real = true
    if paid[ped] then return end
    paid[ped] = true
    local now, times = GetGameTimer(), {}
    for _, at in ipairs(takings[src] or {}) do
        if now - at < R.streetPaysMs then times[#times + 1] = at end
    end
    takings[src] = times
    local amount = 0
    if #times < R.streetPays then
        times[#times + 1] = now
        amount = U.pay(src, math.random(math.floor(R.streetCashMin), math.floor(R.streetCashMax)), 'robbed somebody on the street')
    end
    publish(ped, hold)
    TriggerClientEvent('pd_robbery:client:streetPaid', src, amount)
end

function claims.kneel(src, ped, seen, hold)
    claims.aim(src, ped, seen, hold)
    hold.down = not hold.down or nil
    publish(ped, hold)
end

RegisterNetEvent('pd_robbery:server:street', function(net, kind, arg)
    local src = source
    local claim = type(kind) == 'string' and claims[kind]
    if not claim or type(net) ~= 'number' or limited(src, kind) then return end
    local ped = NetworkGetEntityFromNetworkId(net)
    if ped == 0 or not DoesEntityExist(ped) then return end
    if kind == 'take' then return claim(src, ped, arg) end
    local hold = holds[ped]
    if not hold or hold.by ~= src or hold.s ~= 'held' then return end
    local robber = robberAt(src, GetEntityCoords(ped), R.leaveRange)
    if robber and U.armed(robber) then claim(src, ped, arg, hold) end
end)

local function tick(ped, hold, now)
    local there = DoesEntityExist(ped)
    if there and NetworkGetEntityOwner(ped) ~= -1 and GetEntityHealth(ped) < 100 then       -- killed: the game's own police have that
        publish(ped, nil)
        holds[ped] = nil
        return
    end
    if hold.s ~= 'held' then
        -- They got away (or the game took them away out there): a moment later they call.
        if there and now - hold.ended >= AFTER_MS and not hold.freed then
            hold.freed = true
            publish(ped, nil)
        end
        if now - hold.ended >= R.streetCallMs then
            report(ped, hold, 'victim')
            holds[ped] = nil
        end
        return
    end
    if not there then
        holds[ped] = nil
        return
    end
    hold.at = GetEntityCoords(ped)
    -- How long they were aimed at, not how long ago it began: a lowered gun takes longer than that to end it.
    if not hold.real and hold.aimAt - hold.since >= R.holdCrimeMs then hold.real = true end
    if hold.real and hold.seen > 0 then report(ped, hold, 'witness') end
    if not robberAt(hold.by, hold.at, R.leaveRange) then return turn(ped, hold, 'run') end
    if now - hold.aimAt >= AIM_FRESH_MS + (hold.down and R.downMs or R.streetLowerMs) then turn(ped, hold, 'run') end
end

CreateThread(function()
    while true do
        Wait(250)
        local now = GetGameTimer()
        for ped, hold in pairs(holds) do tick(ped, hold, now) end
    end
end)

--- The robber died or left the server: the one they held runs, and nobody answers for it.
local function robberGone(src)
    for ped, hold in pairs(holds) do
        if hold.by == src then
            hold.void = true
            if hold.s == 'held' then turn(ped, hold, 'run') end
        end
    end
end
AddEventHandler('pd_robbery:server:died', function() robberGone(source) end)
AddEventHandler('playerDropped', function()
    robberGone(source)
    takings[source], lastClaim[source] = nil, nil
end)

AddEventHandler('entityRemoved', function(entity) paid[entity] = nil end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for ped in pairs(holds) do publish(ped, nil) end
end)

-- ---- dev ----------------------------------------------------------------------------------------------------

-- Console: how the next people take it. pd_robbery_street held | fight | run | clear   (clear: the limits as well)
RegisterCommand('pd_robbery_street', function(source, args)
    if source ~= 0 or GetConvar('pd_devbridge', 'false') ~= 'true' then return end
    local what = args[1]
    forced = (what == 'held' or what == 'fight' or what == 'run') and what or nil
    if what == 'clear' then takings = {} end
    print('[pd_robbery dev] people on the street: ' .. (forced or 'as they are'))
end, true)

--- Why a ped can or can't be held up, and how a hold stands (server-side callers only).
exports('devStreet', function(net)
    local ped = NetworkGetEntityFromNetworkId(net)
    if ped == 0 or not DoesEntityExist(ped) then return false end
    local hold = holds[ped]
    return {
        anybody = anybody(ped) and true or false, population = GetEntityPopulationType(ped), paid = paid[ped] or false,
        s = hold and hold.s, by = hold and hold.by, real = hold and hold.real or false, crime = hold and hold.crime or false,
    }
end)
