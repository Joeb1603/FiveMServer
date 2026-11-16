-- The apartment TV's shared state (net_MP_TV.sch's server side), per instance:
--   * on / off, the channel (CNT or Weazel: their CAN_SWITCH_TO_THIS_MP_TV_CHANNEL for the apartment) and the
--     volume (-36 to 0 dB in steps of 4: MP_TV_MIN_VOLUME / MAX / VOLUME_INCREMENT), changed only by a member
--     sitting in one of its seats (their inputs come from the watching player), sent to every member in the
--     apartment (pd_property:client:tv); kept as the owner left it (their MAINTAIN_TV_SAVE_GAME);
--   * one player per seat (SERVER_MAINTAIN_SEATS): callback pd_property:tvSeat(i), event pd_property:server:tvStand.

local MIN_VOLUME, MAX_VOLUME, STEP = -36.0, 0.0, 4.0
local raw = LoadResourceFile(GetCurrentResourceName(), 'data/activities.json')
local data = raw and json.decode(raw) or { properties = {} }

local function entryOf(inst)
    return data.properties[('%d:%d'):format(inst.property, inst.variation or 0)] or data.properties[tostring(inst.property)]
end

local function inHouse(src)
    local inst = Instances.of(src)
    if inst and inst.members[src] == 'house' then return inst end
    return nil
end

local function tvOf(inst)
    if inst.tv then return inst.tv end
    local entry = entryOf(inst)
    local channels = entry and entry.tv and entry.tv.channels or {}
    local tv = { on = false, channel = channels[1] or 'MP_TV_CHANNEL_CNT', volume = MAX_VOLUME, seats = {} }
    local row = MySQL.single.await('SELECT tv_state FROM pd_property_owned WHERE citizenid = ? AND slot = ?', { inst.owner, inst.slot })
    local ok, saved = pcall(json.decode, row and row.tv_state or 'null')
    if ok and type(saved) == 'table' then
        tv.on = saved.on == true
        for _, c in ipairs(channels) do if c == saved.channel then tv.channel = c end end
        if type(saved.volume) == 'number' then tv.volume = math.max(MIN_VOLUME, math.min(MAX_VOLUME, saved.volume)) end
    end
    inst.tv = tv
    return tv
end

local function public(tv) return { on = tv.on, channel = tv.channel, volume = tv.volume, seats = tv.seats } end

local function broadcast(inst)
    local tv = tvOf(inst)
    for member, part in pairs(inst.members) do
        if part == 'house' then TriggerClientEvent('pd_property:client:tv', member, inst.key, public(tv)) end
    end
end

local function save(inst)
    local tv = inst.tv
    MySQL.update('UPDATE pd_property_owned SET tv_state = ? WHERE citizenid = ? AND slot = ?',
        { json.encode({ on = tv.on, channel = tv.channel, volume = tv.volume }), inst.owner, inst.slot })
end

lib.callback.register('pd_property:tvState', function(src)
    local inst = inHouse(src)
    if not inst then return nil end
    return { key = inst.key, tv = public(tvOf(inst)) }
end)

lib.callback.register('pd_property:tvSeat', function(src, seat)
    local inst = inHouse(src)
    seat = tonumber(seat)
    if not inst or not seat then return false end
    local entry = entryOf(inst)
    local seats = entry and entry.tv and entry.tv.seats or {}
    if not seats[seat + 1] then return false end
    local tv = tvOf(inst)
    local holder = tv.seats[tostring(seat)]
    if holder and holder ~= src and inst.members[holder] == 'house' then return false end
    for k, who in pairs(tv.seats) do if who == src then tv.seats[k] = nil end end
    tv.seats[tostring(seat)] = src
    broadcast(inst)
    return true
end)

local function stand(inst, src)
    local tv = inst.tv
    if not tv then return end
    local changed = false
    for k, who in pairs(tv.seats) do
        if who == src or inst.members[who] ~= 'house' then tv.seats[k] = nil changed = true end
    end
    if changed then broadcast(inst) end
end

RegisterNetEvent('pd_property:server:tvStand', function()
    local inst = Instances.of(source)
    if inst then stand(inst, source) end
end)

local lastInput = {}
RegisterNetEvent('pd_property:server:tvInput', function(what)
    local src = source
    local inst = inHouse(src)
    if not inst then return end
    local tv = tvOf(inst)
    local seated = false
    for _, who in pairs(tv.seats) do if who == src then seated = true end end
    if not seated or (lastInput[src] or 0) > GetGameTimer() then return end
    lastInput[src] = GetGameTimer() + 90                 -- MP_TV_INCREMENT_WAIT_TIME
    local entry = entryOf(inst)
    local channels = entry and entry.tv and entry.tv.channels or {}
    if what == 'power' then
        tv.on = not tv.on
    elseif (what == 'next' or what == 'prev') and tv.on and #channels > 0 then
        local at = 1
        for i, c in ipairs(channels) do if c == tv.channel then at = i end end
        at = ((at - 1 + (what == 'next' and 1 or -1)) % #channels) + 1
        tv.channel = channels[at]
    elseif (what == 'up' or what == 'down') and tv.on then
        tv.volume = math.max(MIN_VOLUME, math.min(MAX_VOLUME, tv.volume + (what == 'up' and STEP or -STEP)))
    else
        return
    end
    broadcast(inst)
    save(inst)
end)
AddEventHandler('playerDropped', function() lastInput[source] = nil end)

--- Members come and go: seats of those gone are free again.
local previous = Activities.membersChanged
function Activities.membersChanged(inst)
    previous(inst)
    if inst.tv then stand(inst, -1) end
end
