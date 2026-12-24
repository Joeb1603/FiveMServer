-- What a delivery does to the vehicle it comes in, as theirs (FM_Mission_Controller_ObjectiveCompletion.sch,
-- IS_MY_VEHICLE_STOPPED, FMMC_FORCE_EVERYONE_FROM_VEHICLE, SHOULD_LOCK_VEHICLE_ON_DELIVERY): in the drop-off it is
-- brought to a halt, half a second later everybody is put out if the rule says so, and only then does it count. After
-- that it may be held where it is for a while (or for good), and one nobody needs any more is locked.
-- The rule's part is the team's dropStop (build.py): [metres, who gets out, ms held]. client/deliver.lua does it.

Deliver = {}

local L = Mission.LOGIC
local STOPPED, STOPPED_BOAT = 0.6, 2.5       -- m/s (theirs 0.1: an entity standing still reads a little more from here)
local SETTLE_MS = 500                        -- stopped this long before anything else
local OUT_MS = 10000                         -- how long the crew has to get out (their tdDeliverBackupTimer)
local KEEP_MS = 1500                         -- a vehicle that isn't asked about for this long isn't at the drop-off any more

local function state(s)
    s.deliver = s.deliver or { at = {}, hold = {} }
    return s.deliver
end

local function aboard(s, veh)
    for _, a in ipairs(s:actors()) do
        if GetVehiclePedIsIn(a.ped, false) == veh then return true end
    end
    return false
end

--- Is this the last thing of the rule still to deliver?
local function last(s, t, r)
    local n = 0
    for _, kind in ipairs({ 'vehicles', 'peds', 'objects' }) do
        for i, o in pairs(s.obj[kind]) do
            local pri, logic = Mission.current(o.data.chain[t + 1], o.cursor[t])
            if pri == r and logic == L.GET_AND_DELIVER and o.done[t] ~= r and not s.released[kind][i] then n = n + 1 end
        end
    end
    return n <= 1
end

--- Does what came in this vehicle count now? Asked every tick while it is in the drop-off.
function Deliver.done(s, t, r, veh)
    local team = s.mission.teams[t + 1]
    local how = team.dropStop and team.dropStop[r + 1]
    if not how or how == 0 or not veh or veh == 0 or team.dropOffType[r + 1] == Mission.DROP.VEHICLE then return true end
    local st, now = state(s), GetGameTimer()
    local net = NetworkGetNetworkIdFromEntity(veh)
    -- (kept per team: two teams that deliver the one car, as the Kuruma at the Fleeca bank, are both asked every tick)
    local key = ('%d:%d'):format(net, t)
    local d = st.at[key]
    if not d or d.r ~= r then
        d = { net = net, t = t, r = r, dist = how[1], phase = 'stop', since = now }
        st.at[key] = d
        s:broadcast()
    end
    d.asked = now
    if #GetEntityVelocity(veh) > (GetVehicleType(veh) == 'boat' and STOPPED_BOAT or STOPPED) then
        if d.phase == 'stop' then d.still = nil end
        return false
    end
    d.still = d.still or now
    if now - d.still < SETTLE_MS then return false end
    if how[2] == 1 or how[2] == 2 and not last(s, t, r) then
        if d.phase ~= 'out' then
            d.phase, d.outAt = 'out', now
            s:broadcast()
        end
        if aboard(s, veh) and now - d.outAt < OUT_MS then return false end
    end
    st.at[key] = nil
    if how[3] ~= 0 then st.hold[net] = { till = how[3] > 0 and now + how[3] or nil } end
    s:broadcast()
    return true
end

--- A vehicle was delivered: locked once no team has anything more to do with it.
function Deliver.lock(s, i, team, r)
    local o, veh = s.obj.vehicles[i], s:entity('vehicles', i)
    if not o or not veh or not o.data.lockDelivered then return end
    for t = 0, s.mission.teamCount - 1 do
        for _, step in ipairs(o.data.chain[t + 1] or {}) do
            if step[1] > (t == team and r or s.rule[t]) then return end
        end
    end
    SetVehicleDoorsLocked(veh, 2)
    s:log('vehicle %d is locked: delivered', i)
end

function Deliver.tick(s)
    local st = s.deliver
    if not st then return end
    local now, changed = GetGameTimer(), false
    for key, d in pairs(st.at) do
        if now - (d.asked or d.since) > KEEP_MS then st.at[key], changed = nil, true end
    end
    for net, h in pairs(st.hold) do
        if h.till and now > h.till or not DoesEntityExist(NetworkGetEntityFromNetworkId(net)) then st.hold[net], changed = nil, true end
    end
    if changed then s:broadcast() end
end

--- For the clients: network id -> what is done to that vehicle now (everybody out, once any team's delivery says so).
function Deliver.snapshot(s)
    local st = s.deliver
    if not st or not next(st.at) and not next(st.hold) then return nil end
    local out = {}
    for net in pairs(st.hold) do out[tostring(net)] = { phase = 'hold' } end
    for _, d in pairs(st.at) do
        local had = out[tostring(d.net)]
        if not had or had.phase ~= 'out' then out[tostring(d.net)] = { phase = d.phase, dist = d.dist } end
    end
    return out
end
