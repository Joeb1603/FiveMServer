-- GTA Online's taxi, the host's half (AM_TAXI.sc): their serverBD and the host loop.
--   * reservations (RESERVE_TAXI 3250, IS_THERE_A_FREE_TAXI 3325): a player who called gets one of 8 slots;
--   * MAINTAIN_MAX_PARTICIPANT_CHECKS_SERVER (4131): per player, who hailed / is getting in / sits in a cab,
--     who is in charge (the first player found in it: the payer), hurry / stop / start, the destination, the
--     flee bit, the dialogue relay, and the "far from everyone" / "can wander" bits;
--   * CONTROL_TAXI_BRAIN (7864): the state machine;
--   * the fare (UPDATE_THE_FARE 3043 runs on the in-charge passenger's machine in theirs: here the server keeps
--     it, from the player's own position, and sends the meter the price) and ATTEMPT_PAYMENT's money (3117);
--   * the skip (gen9 only in their source; Joe's call to keep it): MAINTAIN_TAXI_SERVICE_TAXI_WARP_SERVER.
-- Their host wrote into players' broadcast data and players into the host's: here those are events.
-- What only the machine that owns the cab and driver can see (task states, IS_VEHICLE_STOPPED) it reports in
-- `facts`; the rest the server reads itself (OneSync).
-- Clients read the taxis from GlobalState.pdTaxis.

local S = Taxi.STATE
local T = {}          -- [i] = their TAXI_DATA (plus the skip's TAXI_SERVICE_SERVER_TAXI)
local P = {}          -- [src] = their PLAYER_TAXI_DATA and iPlayerBitSet bits
local numReserved = 0 -- serverBD.iNumTaxisReserved
local dirty = true

local function newTaxi(i)
    return {
        i = i, state = S.CLEANUP, reserved = nil, inCharge = nil, fleeFrom = nil,
        far = false, canWander = false, speedUp = false, creating = false,
        dest = nil, destHeading = 0.0, destKey = nil, dialogue = nil,
        netTaxi = nil, netDriver = nil, pickup = nil, dropOff = nil, hitLocate = false,
        facts = {}, warp = { stage = 'INIT', dest = nil, at = 0, done = {} },
    }
end
for i = 1, Taxi.MAX do T[i] = newTaxi(i) end

local function player(src)
    local p = P[src]
    if not p then
        p = { called = false, reservedBit = false, taxiNum = nil, hailed = nil, entering = {}, flee = {},
              hurry = false, stop = false, start = false, dest = nil, destHeading = 0.0, destKey = nil,
              dialogue = nil, dialogueTaxi = nil, dialoguePlayed = false,
              warpRequest = nil, warpStage = 'INIT',
              fare = { on = false, fare = 0.0, last = nil, at = 0, price = 0 }, ride = nil }
        P[src] = p
    end
    return p
end

-- ---- what clients see ------------------------------------------------------------------------------------

local function vec(v) return v and { x = v.x, y = v.y, z = v.z } or nil end

local function publish()
    if not dirty then return end
    dirty = false
    local out = {}
    for i, t in ipairs(T) do
        out[i] = {
            s = t.state, r = t.reserved, c = t.inCharge, f = t.fleeFrom, u = t.speedUp,
            t = t.netTaxi, d = t.netDriver, dest = vec(t.dest), dk = t.destKey, dl = t.dialogue,
            pk = vec(t.pickup), dr = vec(t.dropOff), hl = t.hitLocate,
            ws = t.warp.stage, wd = t.warp.dest, wn = t.warp.done,
        }
    end
    GlobalState.pdTaxis = out
end

local function changed() dirty = true end

local function setState(t, s)   -- SET_MP_TAXI_STATE (1533)
    if t.state ~= s then
        t.state = s
        changed()
    end
end

-- ---- players ---------------------------------------------------------------------------------------------

local function ped(src) return GetPlayerPed(src) end

--- Their IS_NET_PLAYER_OK: in the game, loaded and alive.
local function playerOk(src)
    local pd = ped(src)
    return pd ~= 0 and DoesEntityExist(pd) and GetEntityHealth(pd) > 0 and Player(src).state.isLoggedIn == true
end

local function wanted(src) return Player(src).state.pdWanted or 0 end

local function entity(net)
    if not net then return 0 end
    local e = NetworkGetEntityFromNetworkId(net)
    return (e ~= 0 and DoesEntityExist(e)) and e or 0
end

local function vehOf(t) return entity(t.netTaxi) end
local function driverOf(t) return entity(t.netDriver) end

--- IS_NET_PED_INJURED / IS_NET_VEHICLE_DRIVEABLE, from what the server sees and what the owner reported.
local function driverOk(t)
    local d = driverOf(t)
    return d ~= 0 and GetEntityHealth(d) > 0 and t.facts.driverOk ~= false
end
local function driveable(t)
    local v = vehOf(t)
    return v ~= 0 and GetEntityHealth(v) > 0 and t.facts.driveable ~= false
end

local function inVehicle(src, veh)   -- IS_THIS_PLAYER_IN_THIS_VEHICLE (any seat)
    return veh ~= 0 and GetVehiclePedIsIn(ped(src), false) == veh
end

local function passengers(veh)       -- GET_VEHICLE_NUMBER_OF_PASSENGERS
    local n = 0
    for seat = 0, 2 do
        if GetPedInVehicleSeat(veh, seat) ~= 0 then n = n + 1 end
    end
    return n
end

--- IS_ENTITY_AT_ENTITY(a, b, <<r, r, r>>): an axis-aligned box.
local function within(a, b, r)
    local pa, pb = GetEntityCoords(a), GetEntityCoords(b)
    return math.abs(pa.x - pb.x) <= r and math.abs(pa.y - pb.y) <= r and math.abs(pa.z - pb.z) <= r
end

local function tell(src, name, ...) TriggerClientEvent('pd_taxi:client:' .. name, src, ...) end

-- ---- reservations ----------------------------------------------------------------------------------------

--- CLEAR_TAXI_DESTINATION_DATA (1596)
local function clearDestination(t, force)
    if not (t.reserved or t.dest or force) then return end
    if t.reserved then
        local p = P[t.reserved]
        if p then
            p.called, p.reservedBit = false, false
            tell(t.reserved, 'called', false)
        end
        t.reserved = nil
        numReserved = numReserved - 1
    end
    t.dest, t.destHeading, t.destKey, t.dialogue = nil, 0.0, nil, nil
    t.speedUp = false
    changed()
end

--- RESERVE_TAXI (3250): the first slot with no reservation and no cab.
local function reserve(src)
    for _, t in ipairs(T) do
        if not t.reserved and not t.netTaxi then
            t.reserved = src
            numReserved = numReserved + 1
            local p = player(src)
            p.called = false
            t.creating = true
            t.creatingAt = GetGameTimer()
            t.pickup, t.dropOff, t.hitLocate, t.facts = nil, nil, false, {}
            changed()
            tell(src, 'called', true, t.i)
            return true
        end
    end
    return false
end

local function freeTaxi() return numReserved < Taxi.MAX end   -- IS_THERE_A_FREE_TAXI

-- ---- the fare (UPDATE_THE_FARE, 3043) --------------------------------------------------------------------

local function fareStep(src, p, t)
    local f = p.fare
    local now = GetGameTimer()
    local pos = GetEntityCoords(ped(src))
    local rate = Taxi.FARE_RATE * ((t.speedUp or p.hurry) and Taxi.FARE_HURRY_MULTIPLIER or 1.0)
    if now - f.at > Taxi.FARE_TIMER then
        f.fare = f.fare + rate
        f.at = now
    end
    if f.last and #(vector2(pos.x, pos.y) - vector2(f.last.x, f.last.y)) > Taxi.FARE_DISTANCE then
        f.fare = f.fare + rate
        f.at = now
        f.last = pos
    end
    local price = math.min(math.ceil(f.fare - 1e-9), Taxi.FARE_CAP)
    if price ~= f.price then
        f.price = price
        tell(src, 'price', price)
    end
end

-- The in-charge passenger chose a destination: the meter runs from here (PROCESS_PLAYER_CONTROL_INPUTS 6036).
RegisterNetEvent('pd_taxi:server:fareStart', function(i)
    local src = source
    local t = T[tonumber(i) or 0]
    if not t or t.inCharge ~= src then return end
    local p = player(src)
    p.fare.on = true
    p.fare.last = GetEntityCoords(ped(src))
    p.fare.at = GetGameTimer()
    fareStep(src, p, t)
end)

--- PAY_TAXI_FARE (3103). Theirs takes the bank, then the wallet, and only if the wallet alone covers it
--- (GET_PLAYER_CASH). Ours (Joe, 2026-12-10): cash first, the bank for the rest, and either can pay.
local function payFrom(src, amount, reason)
    local pl = exports.qbx_core:GetPlayer(src)
    if not pl then return false end
    local bank, cash = pl.PlayerData.money.bank or 0, pl.PlayerData.money.cash or 0
    if bank + cash < amount then return false end
    local fromCash = math.min(cash, amount)
    if fromCash > 0 and not pl.Functions.RemoveMoney('cash', fromCash, reason) then return false end
    if amount - fromCash > 0 and not pl.Functions.RemoveMoney('bank', amount - fromCash, reason) then
        pl.Functions.AddMoney('cash', fromCash, reason .. '-refund')
        return false
    end
    return true
end

local function resetFare(p)
    p.fare.on, p.fare.fare, p.fare.last, p.fare.price = false, 0.0, nil, 0
end

--- ATTEMPT_PAYMENT (3117), the money: the client asks as the payer leaves (or sits in a cab that arrived).
lib.callback.register('pd_taxi:pay', function(src, i, beingJacked)
    local t = T[tonumber(i) or 0]
    local p = P[src]
    if not t or not p or not p.ride or p.ride.i ~= t.i or p.ride.paid then return { result = 'none' } end
    if p.warpRequest or p.warpStage ~= 'INIT' then return { result = 'none' } end          -- a skip is paid for apart
    if not Taxi.stateIn(p.ride.state, S.PULL_OVER, S.CHOOSE_LOCATION, S.DRIVING_TO_DESTINATION, S.ARRIVED,
        S.STOP_BY_REQUEST) then return { result = 'none' } end
    local veh, drv = vehOf(t), driverOf(t)
    if veh == 0 or drv == 0 or GetVehiclePedIsIn(drv, false) ~= veh then return { result = 'none' } end -- no driver, no fare
    p.ride.paid = true
    local price = p.fare.price
    local result
    if #GetEntityVelocity(veh) > 5.0 then
        result = 'ran'
        if price > Taxi.INITIAL_PRICE and not beingJacked then p.flee[t.i] = true end
    elseif price > 0 then
        if payFrom(src, price, 'pd-taxi-fare') then
            result = p.ride.state == S.ARRIVED and 'arrived' or 'early'
        else
            result = 'nomoney'
            if not beingJacked then p.flee[t.i] = true end
        end
    else
        result = 'free'
    end
    resetFare(p)
    return { result = result, price = price, crime = p.flee[t.i] == true }
end)

-- ---- what the cab's owner reports ------------------------------------------------------------------------

RegisterNetEvent('pd_taxi:server:facts', function(i, f)
    local src = source
    local t = T[tonumber(i) or 0]
    if not t or type(f) ~= 'table' then return end
    local veh = vehOf(t)
    if veh == 0 or NetworkGetEntityOwner(veh) ~= src then return end
    t.facts = {
        driverOk = f.driverOk == true, driveable = f.driveable == true, stopped = f.stopped == true,
        atLights = f.atLights == true, parking = f.parking == true, seqFinished = f.seqFinished == true,
        pullOverDone = f.pullOverDone == true, speed = tonumber(f.speed) or 0.0, at = GetGameTimer(),
    }
end)

-- The reserving player's client made the cab and driver (CREATE_MP_TAXI on their host).
RegisterNetEvent('pd_taxi:server:created', function(i, netTaxi, netDriver)
    local src = source
    local t = T[tonumber(i) or 0]
    if not t or t.reserved ~= src or t.netTaxi then return end
    -- the event can arrive before this server knows the new entities: wait for them (up to 3 s)
    local veh, drv = entity(netTaxi), entity(netDriver)
    local until_ = GetGameTimer() + 3000
    while (veh == 0 or drv == 0) and GetGameTimer() < until_ do
        Wait(50)
        veh, drv = entity(netTaxi), entity(netDriver)
    end
    if t.reserved ~= src or t.netTaxi then return end
    if veh == 0 or drv == 0 or GetEntityModel(veh) ~= Taxi.MODEL or GetEntityModel(drv) ~= Taxi.DRIVER then return end
    if #(GetEntityCoords(veh) - GetEntityCoords(ped(src))) > Taxi.START_WANDER_DISTANCE + 30.0 then return end
    t.netTaxi, t.netDriver = netTaxi, netDriver
    t.creating = false
    t.facts = {}
    Entity(veh).state:set('pdTaxi', t.i, true)
    setState(t, S.DRIVE_TO_PLAYER)
    changed()
end)

-- The owner let the cab and driver go (CONTROL_TAXI_BODY's CLEANUP: CLEANUP_NET_ID).
RegisterNetEvent('pd_taxi:server:released', function(i)
    local t = T[tonumber(i) or 0]
    if not t or not t.netTaxi then return end
    local veh = vehOf(t)
    if veh ~= 0 and NetworkGetEntityOwner(veh) ~= source then return end
    if veh ~= 0 then Entity(veh).state:set('pdTaxi', nil, true) end
    t.netTaxi, t.netDriver, t.facts = nil, nil, {}
    changed()
end)

-- Their player broadcast data, field by field.
local function slot(v)   -- a taxi's number from a client, or nil
    v = tonumber(v)
    return v and T[v] and v or nil
end

local SETTERS = {
    taxiNum = function(p, v) p.taxiNum = tonumber(v) end,
    hailed = function(p, v) p.hailed, p.hailedAt = slot(v), GetGameTimer() end,
    entering = function(p, v, on) if slot(v) then p.entering[slot(v)] = on == true end end,
    hurry = function(p, v) p.hurry = v == true end,
    stop = function(p, v) p.stop = v == true end,
    start = function(p, v) p.start = v == true end,
    flee = function(p, v) if slot(v) then p.flee[slot(v)] = true end end,
    clearReservation = function(_, _, _, src)
        for _, t in ipairs(T) do
            if t.reserved == src then clearDestination(t) end
        end
    end,
    dest = function(p, v, key)
        if type(v) == 'table' and tonumber(v.x) and tonumber(v.y) and tonumber(v.z) then
            p.dest = vector3(v.x + 0.0, v.y + 0.0, v.z + 0.0)
            p.destHeading = tonumber(v.h) or 0.0
            p.destKey = tostring(key)
        end
    end,
    dialogue = function(p, v, taxi)
        if Taxi.LINES[v] and tonumber(taxi) then p.dialogue, p.dialogueTaxi = v, tonumber(taxi) end
    end,
    dialoguePlayed = function(p) p.dialoguePlayed = true end,
    warpStage = function(p, v)
        if type(v) ~= 'string' then return end
        p.warpStage = v
        -- CLEANUP_TAXI_SERVICE_PLAYER_WARP: the request is cleared. One the cab hasn't gone off on yet stays: the
        -- player got out, and the server pays it back when it sees that (dropSkip).
        local w = p.warpTaxi and T[p.warpTaxi].warp.stage
        if v == 'INIT' and not (w == 'INIT' or w == 'LOCK_DOORS' or w == 'WAIT_FOR_PASSENGERS') then p.warpRequest = nil end
    end,
    -- CLEAR_PLAYER_TAXI_DATA's reset of the player's broadcast data
    reset = function(p)
        p.hurry, p.stop, p.start = false, false, false
        p.dest, p.destHeading, p.destKey = nil, 0.0, nil
        p.dialogue, p.dialogueTaxi = nil, nil
        p.entering, p.hailed, p.taxiNum = {}, nil, nil
    end,
}

RegisterNetEvent('pd_taxi:server:set', function(field, v, extra)
    local src = source
    local f = SETTERS[field]
    if f then f(player(src), v, extra, src) end
end)

-- What the cab's owner works out for it: the pick-up spot, the drop-off spot, "reached the drop-off".
RegisterNetEvent('pd_taxi:server:spot', function(i, kind, v)
    local src = source
    local t = T[tonumber(i) or 0]
    if not t then return end
    local veh = vehOf(t)
    if veh == 0 or NetworkGetEntityOwner(veh) ~= src then return end
    local p = type(v) == 'table' and tonumber(v.x) and vector3(v.x + 0.0, v.y + 0.0, v.z + 0.0) or nil
    if kind == 'pickup' then t.pickup = p
    elseif kind == 'dropOff' then t.dropOff = p
    elseif kind == 'hitLocate' then t.hitLocate = v == true end
    changed()
end)

-- PHONE: the player called Downtown Cab Co. and the call went through (CALL_FOR_A_TAXI_CLIENT: biP_CalledTaxi).
RegisterNetEvent('pd_taxi:server:call', function()
    local src = source
    player(src).called = true
end)

-- A driver line the cab's owner played (PLAY_FM_TAXI_DIALOGUE with cloneConversation): the other passengers hear it.
RegisterNetEvent('pd_taxi:server:line', function(i, line)
    local src = source
    local t = T[tonumber(i) or 0]
    if not t or not Taxi.LINES[line] then return end
    local veh = vehOf(t)
    if veh == 0 then return end
    for seat = -1, 2 do
        local occupant = GetPedInVehicleSeat(veh, seat)
        if occupant ~= 0 then
            local owner = NetworkGetEntityOwner(occupant)
            if IsPedAPlayer(occupant) and owner ~= src then tell(owner, 'line', t.i, line) end
        end
    end
end)

-- ---- the skip (gen9's taxi service warp) -----------------------------------------------------------------

local function warpKey(src)
    local pl = exports.qbx_core:GetPlayer(src)
    return pl and ('warp:%s'):format(pl.PlayerData.citizenid) or nil
end

--- GET_TAXI_SERVICE_WARP_COOLDOWN_TIME_REMAINING_S (872): their cloud time; here the server's clock.
local function cooldownLeft(src)
    local key = warpKey(src)
    local last = key and GetResourceKvpInt(key) or 0
    return math.max(0, Taxi.WARP_COOLDOWN_S - (os.time() - last))
end

lib.callback.register('pd_taxi:warpCooldown', function(src) return cooldownLeft(src) end)

--- REQUEST_TAXI_SERVICE_WARP + PAY_TAXI_FARE(fare + price): GET_TAXI_SERVICE_WARP_AVAILABILITY's checks again.
lib.callback.register('pd_taxi:warp', function(src, i, destIndex)
    local t = T[tonumber(i) or 0]
    local p = P[src]
    local dest = Taxi.WARP[tonumber(destIndex) or 0]
    if not t or not p or not dest then return { ok = false, reason = 2 } end
    if t.inCharge ~= src then return { ok = false, reason = 4 } end
    if t.state ~= S.DRIVING_TO_DESTINATION then return { ok = false, reason = 8 } end
    if t.warp.stage ~= 'INIT' then return { ok = false, reason = 9 } end
    if p.warpRequest or p.warpStage ~= 'INIT' then return { ok = false, reason = 5 } end
    if t.dropOff and #(GetEntityCoords(ped(src)) - t.dropOff) < Taxi.WARP_DISTANCE_MINIMUM then
        return { ok = false, reason = 10 }
    end
    if cooldownLeft(src) > 0 then return { ok = false, reason = 3 } end
    local amount = p.fare.price + Taxi.WARP_PRICE
    if not payFrom(src, amount, 'pd-taxi-skip') then return { ok = false, reason = 1 } end
    p.warpRequest, p.warpTaxi = tonumber(destIndex), t.i
    if p.ride then p.ride.paid = true end
    resetFare(p)
    local key = warpKey(src)
    if key then SetResourceKvpInt(key, os.time()) end   -- SET_TAXI_SERVICE_LAST_WARP_TIME
    return { ok = true, price = amount }
end)

-- The owner of the cab did a step of the skip (their TAXI_SERVICE_TAXI_CLIENT bits).
RegisterNetEvent('pd_taxi:server:warpDone', function(i, step)
    local t = T[tonumber(i) or 0]
    if not t or type(step) ~= 'string' then return end
    local veh = vehOf(t)
    if veh ~= 0 and NetworkGetEntityOwner(veh) ~= source then return end
    t.warp.done[step] = true
    changed()
end)

local function passengersInStage(t, stage)   -- ARE_ALL_TAXI_SERVICE_PASSENGERS_IN_PLAYER_WARP_STAGE
    for _, p in pairs(P) do
        if p.taxiNum == t.i and p.warpStage ~= stage then return false end
    end
    return true
end

local function warpStage(t, s)
    t.warp.stage = s
    changed()
end

--- Ours: the player who paid for a skip left the cab. If it hasn't gone yet the skip is off and paid back: left
--- standing, it took over their next ride.
local function dropSkip(src)
    local p = P[src]
    if not p or not p.warpRequest then return end
    local t = T[p.warpTaxi]
    local veh, stage = vehOf(t), t.warp.stage
    local unused = stage == 'INIT'
    if (stage == 'LOCK_DOORS' or stage == 'WAIT_FOR_PASSENGERS') and (veh == 0 or passengers(veh) == 0) then
        unused = true
        warpStage(t, 'UNLOCK_DOORS')
    end
    p.warpRequest = nil
    if not unused then return end
    local pl = exports.qbx_core:GetPlayer(src)
    if pl then pl.Functions.AddMoney('bank', Taxi.WARP_PRICE, 'pd-taxi-skip-refund') end
    local key = warpKey(src)
    if key then DeleteResourceKvp(key) end
    tell(src, 'skipOff')
end

local function leaveCharge(t)
    local src = t.inCharge
    if not src then return end
    t.inCharge = nil
    changed()
    dropSkip(src)
end

--- MAINTAIN_TAXI_SERVICE_TAXI_WARP_SERVER (3734)
local function warpServer(t)
    local w = t.warp
    if w.stage ~= 'INIT' and w.stage ~= 'CLEANUP' and not driveable(t) then warpStage(t, 'CLEANUP') end
    local s = w.stage
    if s == 'INIT' then
        local p = t.inCharge and P[t.inCharge]
        if p and p.warpRequest then
            setState(t, S.WARPING_TO_DESTINATION)
            w.dest = p.warpRequest
            w.done = {}
            warpStage(t, 'LOCK_DOORS')
        end
    elseif s == 'LOCK_DOORS' then
        if w.done.locked then warpStage(t, 'WAIT_FOR_PASSENGERS') end
    elseif s == 'WAIT_FOR_PASSENGERS' then
        if passengersInStage(t, 'WAIT_FOR_WARP') then warpStage(t, 'WARP_UNDERGROUND') end
    elseif s == 'WARP_UNDERGROUND' then
        if w.done.underground then warpStage(t, 'WARP_TO_DESTINATION') end
    elseif s == 'WARP_TO_DESTINATION' then
        if w.done.destination then
            w.at = GetGameTimer()
            warpStage(t, 'WARP_END_DELAY')
        end
    elseif s == 'WARP_END_DELAY' then
        if GetGameTimer() - w.at > Taxi.WARP_END_DELAY then warpStage(t, 'WAIT_AT_DESTINATION') end
    elseif s == 'WAIT_AT_DESTINATION' then
        if passengersInStage(t, 'COMPLETE') then warpStage(t, 'UNLOCK_DOORS') end
    elseif s == 'UNLOCK_DOORS' then
        if w.done.unlocked then warpStage(t, 'COMPLETE') end
    elseif s == 'COMPLETE' then
        local veh = vehOf(t)
        if veh == 0 or passengers(veh) == 0 then
            setState(t, S.WANDER)
            warpStage(t, 'CLEANUP')
        end
    elseif s == 'CLEANUP' then
        -- CLEANUP_TAXI_SERVICE_TAXI_WARP_SERVER: their check waits for every client's bits to clear; the owner
        -- clears its own on this stage
        w.dest, w.at, w.done = nil, 0, {}
        warpStage(t, 'INIT')
    end
end

-- ---- MAINTAIN_MAX_PARTICIPANT_CHECKS_SERVER (4131) ----------------------------------------------------------

local function participantChecks(src, p)
    if not playerOk(src) then
        for _, t in ipairs(T) do
            if t.reserved == src then clearDestination(t) end
            if t.inCharge == src then leaveCharge(t) end
        end
        return
    end
    if p.called and not p.reservedBit then
        if freeTaxi() and reserve(src) then
            p.reservedBit = true
        else
            p.called = false
            tell(src, 'called', false)
        end
    end
    if p.hailed and GetGameTimer() - p.hailedAt > Taxi.HAIL_TIME then p.hailed = nil end
    local pp = ped(src)
    for _, t in ipairs(T) do
        if p.flee[t.i] and not Taxi.stateIn(t.state, S.CLEANUP, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT) then
            t.fleeFrom = src
            setState(t, S.FLEE_IN_TAXI)
            clearDestination(t, true)
        end
        local veh = vehOf(t)
        if driverOk(t) and driveable(t) then
            if not t.inCharge then
                if p.hailed == t.i and t.state == S.WANDER then
                    setState(t, S.STOP_IN_PLACE)
                    if not t.reserved then
                        t.reserved = src
                        numReserved = numReserved + 1
                    end
                    p.hailed = nil
                    tell(src, 'hailTaken', t.i)
                    changed()
                end
                if p.entering[t.i] and Taxi.stateIn(t.state, S.WANDER, S.DRIVE_TO_PLAYER, S.PULL_OVER) then
                    setState(t, S.STOP_IN_PLACE)
                end
                if inVehicle(src, veh) and not Taxi.stateIn(t.state, S.ARRIVED, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT, S.CLEANUP) then
                    t.far, t.canWander = false, false
                    if t.reserved then
                        local r = P[t.reserved]           -- whoever called it, not whoever got in
                        if r then r.called, r.reservedBit = false, false end
                        if t.reserved ~= src then tell(t.reserved, 'called', false) end
                        t.reserved = nil
                        numReserved = numReserved - 1
                    end
                    t.inCharge = src
                    p.ride = { i = t.i, state = t.state, paid = false }
                    resetFare(p)
                    changed()
                elseif within(pp, veh, Taxi.START_WANDER_DISTANCE) then
                    if not t.reserved or t.reserved == src then t.canWander = false end
                    t.far = false
                elseif within(pp, veh, Taxi.FAR_FROM_DISTANCE) then
                    t.far = false
                end
                if wanted(src) > 0 and t.reserved == src then t.canWander = true end
            elseif t.inCharge == src then
                if not inVehicle(src, veh) then
                    clearDestination(t, true)
                    leaveCharge(t)
                else
                    if Taxi.stateIn(t.state, S.DRIVING_TO_DESTINATION, S.STOP_BY_REQUEST) then
                        if p.hurry and not t.speedUp then
                            t.speedUp = true
                            p.stop, p.start = false, false
                            setState(t, S.DRIVING_TO_DESTINATION)
                            tell(src, 'clearBits', { 'stop', 'start' })
                            changed()
                        elseif p.stop then
                            p.stop = false
                            setState(t, S.STOP_BY_REQUEST)
                            tell(src, 'clearBits', { 'stop' })
                        elseif t.state == S.STOP_BY_REQUEST and p.start then
                            p.start = false
                            setState(t, S.DRIVING_TO_DESTINATION)
                            tell(src, 'clearBits', { 'start' })
                        end
                    end
                    if Taxi.stateIn(t.state, S.DRIVING_TO_DESTINATION, S.STOP_BY_REQUEST, S.CHOOSE_LOCATION)
                        and p.destKey and p.destKey ~= t.destKey then
                        t.dest, t.destHeading, t.destKey = p.dest, p.destHeading, p.destKey
                        setState(t, S.DRIVING_TO_DESTINATION)
                        t.hitLocate = false
                        changed()
                    end
                    t.far, t.canWander = false, false
                    p.ride = p.ride and p.ride.i == t.i and p.ride or { i = t.i, paid = false }
                    p.ride.state = t.state
                end
            end
            -- the dialogue relay
            if p.dialogueTaxi == t.i and not t.dialogue and p.dialogue then
                t.dialogue = p.dialogue
                p.dialogue, p.dialogueTaxi = nil, nil
                changed()
            elseif p.dialoguePlayed then
                t.dialogue = nil
                p.dialoguePlayed = false
                changed()
            end
        else
            if p.called or t.reserved == src then
                t.far, t.canWander = false, false
            elseif t.netTaxi or t.netDriver then
                -- CLEANUP_NET_ID: the owner lets them go (CONTROL_TAXI_BODY) or they are already gone
                if veh == 0 then
                    t.netTaxi, t.netDriver = nil, nil
                    changed()
                end
                if not t.reserved then clearDestination(t) end
                if t.inCharge then
                    clearDestination(t, true)
                    leaveCharge(t)
                end
            end
        end
    end
end

-- ---- CONTROL_TAXI_BRAIN (7864) -------------------------------------------------------------------------------

local function brain(t)
    local veh, drv = vehOf(t), driverOf(t)
    if t.netTaxi and veh == 0 then   -- the cab is gone from the game (nobody near it any more)
        t.netTaxi, t.netDriver = nil, nil
        changed()
    end
    if t.creating and GetGameTimer() - (t.creatingAt or 0) > Taxi.TAXI_CREATION_TIME_LIMIT + 15000 and not t.reserved then
        t.creating = false
    end
    if t.state ~= S.CLEANUP and not t.creating and t.warp.stage == 'INIT' then
        if t.far then
            setState(t, S.CLEANUP)
            clearDestination(t)
        elseif not driverOk(t) or not driveable(t) then
            setState(t, S.CLEANUP)
            clearDestination(t)
        elseif GetVehiclePedIsIn(drv, false) ~= veh then
            setState(t, S.CLEANUP)
            clearDestination(t)
        end
    end
    if not (driverOk(t) and driveable(t)) then
        -- their switch (CLEANUP's CLEAR_TAXI_DESTINATION_DATA included) runs only for a working cab: a slot
        -- still being created keeps its reservation. Their reservation cleanup still runs.
        if not t.netTaxi and not t.netDriver then
            leaveCharge(t)
            if t.fleeFrom then t.fleeFrom = nil changed() end
        end
        return
    end
    local f = t.facts
    local n = passengers(veh)
    local s = t.state
    if s == S.WAIT then
        if n > 0 then setState(t, S.CHOOSE_LOCATION) end
    elseif s == S.DRIVE_TO_PLAYER then
        if t.reserved then
            local rp = ped(t.reserved)
            if t.pickup and #(GetEntityCoords(veh) - t.pickup) <= Taxi.TARGET_REACHED then
                setState(t, S.PULL_OVER)
            elseif playerOk(t.reserved) and #(GetEntityCoords(rp) - GetEntityCoords(veh)) <= 5.0 then
                setState(t, S.PULL_OVER)
            end
        else
            setState(t, S.WANDER)
        end
        if n > 0 then setState(t, S.CHOOSE_LOCATION) end
    elseif s == S.PULL_OVER then
        if t.reserved then
            if f.pullOverDone then
                if not f.parking and f.stopped then setState(t, S.STOP_IN_PLACE) end
            elseif playerOk(t.reserved) and #(GetEntityCoords(ped(t.reserved)) - GetEntityCoords(veh)) <= 5.0 then
                if f.stopped or f.atLights then
                    setState(t, S.STOP_IN_PLACE)
                elseif not t.pickup or #(GetEntityCoords(veh) - t.pickup) > 10.0 then
                    setState(t, S.STOP_IN_PLACE)
                end
            end
        else
            setState(t, S.WANDER)
        end
        if t.canWander then setState(t, S.WANDER) end
        if n > 0 then setState(t, S.CHOOSE_LOCATION) end
    elseif s == S.STOP_IN_PLACE then
        if t.canWander then setState(t, S.WANDER) end
        if n > 0 then setState(t, S.CHOOSE_LOCATION) end
    elseif s == S.CHOOSE_LOCATION then
        if n <= 0 then
            setState(t, S.WANDER)
        elseif t.inCharge and t.dest then
            setState(t, S.DRIVING_TO_DESTINATION)
        end
    elseif s == S.DRIVING_TO_DESTINATION then
        -- IS_TAXI_AT_DESTINATION: inside 45 x 45 x 20 m of the drop-off once (latched), and the drive-and-park
        -- sequence finished; then stopped or under 2 m/s
        if t.inCharge and t.dropOff then
            local p = GetEntityCoords(veh)
            local d = t.dropOff
            if t.hitLocate or (math.abs(p.x - d.x) <= 45.0 and math.abs(p.y - d.y) <= 45.0 and math.abs(p.z - d.z) <= 20.0) then
                if not t.hitLocate then
                    t.hitLocate = true
                    changed()
                end
                if f.seqFinished and (f.stopped or #GetEntityVelocity(veh) < 2.0) then setState(t, S.ARRIVED) end
            end
        end
        if n <= 0 then setState(t, S.WANDER) end
    elseif s == S.ARRIVED then
        if n <= 0 then setState(t, S.WANDER) end
        -- TASK_ALL_PASSENGERS_OUT_OF_TAXI: done by the passengers' own machines (client), told by the state
    elseif s == S.STOP_BY_REQUEST then
        if n <= 0 then setState(t, S.WANDER) end
    elseif s == S.WANDER then
        clearDestination(t)
        if n > 0 then
            t.speedUp = false
            t.hitLocate = false
            setState(t, S.CHOOSE_LOCATION)
            changed()
        end
    elseif s == S.CLEANUP then
        clearDestination(t)
    end
    if not t.netTaxi and not t.netDriver then
        leaveCharge(t)
        if t.fleeFrom then t.fleeFrom = nil changed() end
    end
end

-- ---- the loops -----------------------------------------------------------------------------------------------

--- One player's or one cab's error is theirs alone: these threads run the taxis for everybody.
local function try(f, ...)
    local ok, err = pcall(f, ...)
    if not ok then print(('^1[pd_taxi] %s^7'):format(tostring(err))) end
end

CreateThread(function()
    -- PROCESS_STAGGERED_LOOP_SERVER: every participant's checks, then every taxi's brain on later frames, each
    -- taxi's far / can-wander flags set right after its brain for the next player pass to clear. The two halves
    -- are published apart, as theirs run frames apart: a state the player pass sets (FLEE_IN_TAXI when a fare
    -- runs off) reaches the cab's owner before the brain moves on from it (CLEANUP, as nobody is near any more).
    while true do
        for _, id in ipairs(GetPlayers()) do
            local src = tonumber(id)
            try(participantChecks, src, player(src))
        end
        publish()
        Wait(250)
        for _, t in ipairs(T) do
            try(warpServer, t)
            try(brain, t)
            t.far, t.canWander = true, true
        end
        -- a player's flee bit clears once the host acted on it (UPDATE_TAXI_FLEE_FLAGS)
        for _, p in pairs(P) do
            for i in pairs(p.flee) do
                local t = T[i]
                if not t or Taxi.stateIn(t.state, S.CLEANUP, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT) or not t.netDriver then p.flee[i] = nil end
            end
        end
        publish()
        Wait(250)
    end
end)

-- The fare, ten times a second for whoever is in charge of a cab with a destination.
CreateThread(function()
    while true do
        for _, t in ipairs(T) do
            local src = t.inCharge
            local p = src and P[src]
            if p and p.fare.on and t.state ~= S.WARPING_TO_DESTINATION then try(fareStep, src, p, t) end
        end
        Wait(100)
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    for _, t in ipairs(T) do
        if t.reserved == src then clearDestination(t) end
        if t.inCharge == src then
            t.inCharge = nil
            changed()
        end
        if t.fleeFrom == src then t.fleeFrom = nil end
    end
    P[src] = nil
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    GlobalState.pdTaxis = nil
end)

-- ---- dev ----------------------------------------------------------------------------------------------------

exports('devState', function()
    local out = { taxis = {}, players = {}, reserved = numReserved }
    for i, t in ipairs(T) do
        out.taxis[i] = { state = t.state, reserved = t.reserved, inCharge = t.inCharge, netTaxi = t.netTaxi,
            creating = t.creating, far = t.far, canWander = t.canWander, dest = vec(t.dest), dropOff = vec(t.dropOff),
            pickup = vec(t.pickup), facts = t.facts, warp = t.warp.stage, speedUp = t.speedUp }
    end
    for src, p in pairs(P) do
        out.players[tostring(src)] = { called = p.called, taxiNum = p.taxiNum, fare = p.fare.price, warp = p.warpStage,
            hurry = p.hurry, ride = p.ride }
    end
    return out
end)
