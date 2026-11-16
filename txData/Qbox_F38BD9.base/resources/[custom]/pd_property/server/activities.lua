-- The apartment activities' shared state (AM_MP_PROPERTY_INT.sc), per instance:
--   * their props: their script's host makes them as networked objects (LOAD_NEW_ACTIVITY_PROPS); here the
--     first member in the apartment is asked to (callback pd_property:actProps answers { create = true }),
--     makes them and reports their net ids (pd_property:server:actPropsMade); everyone else gets the list.
--     Deleted when the instance closes.
--   * one player per activity at a time (their REQUEST_PROPERTY_ACTIVITY / serverBD.activityControl):
--     callback pd_property:actRequest(name), event pd_property:server:actRelease(name).

Activities = {}

local CREATE_TIMEOUT = 15000
-- Their cleaner (net_realty_new.sch CLEAN_APARTMENT_MESS_DATA): a messy apartment is cleaned once 7 game days
-- have passed since the last clean (7 x 48 real minutes). Their $50 cleaner fee is one of the utility bills,
-- which this server leaves out.
local CLEAN_AFTER = 7 * 48 * 60
local TIER_1_DRINKING, TIER_1_SMOKING = 1, 1

--- The owner's counters for this property, cleaned first when the cleaner is due (their SERVER_INIT_MESS).
local function messOf(inst)
    local row = MySQL.single.await('SELECT drank, smoked, cleaned_at FROM pd_property_owned WHERE citizenid = ? AND slot = ?',
        { inst.owner, inst.slot })
    if not row then return { drank = 0, smoked = 0 } end
    local now = os.time()
    local messy = row.drank > TIER_1_DRINKING or row.smoked > TIER_1_SMOKING
    if messy then
        if not row.cleaned_at or row.cleaned_at > now then
            MySQL.query.await('UPDATE pd_property_owned SET cleaned_at = ? WHERE citizenid = ? AND slot = ?', { now, inst.owner, inst.slot })
        elseif now - row.cleaned_at >= CLEAN_AFTER then
            MySQL.query.await('UPDATE pd_property_owned SET drank = 0, smoked = 0, cleaned_at = ? WHERE citizenid = ? AND slot = ?',
                { now, inst.owner, inst.slot })
            return { drank = 0, smoked = 0 }
        end
    end
    return { drank = row.drank, smoked = row.smoked }
end

local function actOf(inst)
    inst.act = inst.act or { locks = {} }
    return inst.act
end

local function inHouse(src)
    local inst = Instances.of(src)
    if inst and inst.members[src] == 'house' then return inst end
    return nil
end

lib.callback.register('pd_property:actProps', function(src)
    local inst = inHouse(src)
    if not inst then return nil end
    local act = actOf(inst)
    act.mess = act.mess or messOf(inst)                -- read once per opening, as their server's copy
    if act.props then return { props = act.props, mess = act.mess } end
    if act.creator and act.creator ~= src and inst.members[act.creator] == 'house'
        and GetGameTimer() - act.since < CREATE_TIMEOUT then
        return { wait = true }
    end
    act.creator, act.since = src, GetGameTimer()
    return { create = true, mess = act.mess }
end)

RegisterNetEvent('pd_property:server:actPropsMade', function(props)
    local src = source
    local inst = inHouse(src)
    if not inst or type(props) ~= 'table' then return end
    local act = actOf(inst)
    if act.creator ~= src or act.props then return end
    local clean, count = {}, 0
    for name, net in pairs(props) do
        local ent = type(name) == 'string' and NetworkGetEntityFromNetworkId(tonumber(net) or 0) or 0
        if ent ~= 0 and DoesEntityExist(ent) and GetEntityType(ent) == 3 and GetEntityRoutingBucket(ent) == inst.bucket then
            clean[name] = net
            count = count + 1
        end
        if count >= 64 then break end
    end
    act.props = clean
    for member, part in pairs(inst.members) do
        if part == 'house' then TriggerClientEvent('pd_property:client:actProps', member, inst.key, clean) end
    end
end)

lib.callback.register('pd_property:actRequest', function(src, name)
    local inst = inHouse(src)
    if not inst or type(name) ~= 'string' then return false end
    local act = actOf(inst)
    local holder = act.locks[name]
    if holder and holder ~= src and inst.members[holder] then return false end
    for other, who in pairs(act.locks) do            -- one activity per player
        if who == src and other ~= name then act.locks[other] = nil end
    end
    act.locks[name] = src
    return true
end)

RegisterNetEvent('pd_property:server:actRelease', function(name)
    local src = source
    local inst = Instances.of(src)
    if not inst or not inst.act then return end
    if inst.act.locks[name] == src then inst.act.locks[name] = nil end
end)

--- INCREMENT_MP_APT_DRINK_COUNTER / _SMOKE_COUNTER: whoever drank or smoked, the owner's apartment counts it
--- (theirs sends a guest's to the owner). It shows from the next visit on.
local lastMess = {}
RegisterNetEvent('pd_property:server:aptMess', function(kind)
    local src = source
    local inst = inHouse(src)
    if not inst or (kind ~= 'drink' and kind ~= 'smoke') then return end
    local holder
    for _, who in pairs(inst.act and inst.act.locks or {}) do
        if who == src then holder = true end
    end
    if not holder or (lastMess[src] or 0) > GetGameTimer() then return end   -- only from an activity in progress
    lastMess[src] = GetGameTimer() + 3000
    local column = kind == 'drink' and 'drank' or 'smoked'
    MySQL.query.await(('UPDATE pd_property_owned SET %s = LEAST(%s + 1, 999) WHERE citizenid = ? AND slot = ?'):format(column, column),
        { inst.owner, inst.slot })
end)
AddEventHandler('playerDropped', function() lastMess[source] = nil end)

--- A member left the apartment (or the instance): their locks go; an unfinished prop maker is replaced.
function Activities.membersChanged(inst)
    local act = inst.act
    if not act then return end
    for name, who in pairs(act.locks) do
        if inst.members[who] ~= 'house' then act.locks[name] = nil end
    end
    if act.creator and not act.props and inst.members[act.creator] ~= 'house' then act.creator = nil end
end

function Activities.instanceClosed(inst)
    local act = inst.act
    if not act then return end
    for _, net in pairs(act.props or {}) do
        local ent = NetworkGetEntityFromNetworkId(tonumber(net) or 0)
        if ent ~= 0 and DoesEntityExist(ent) then DeleteEntity(ent) end
    end
    inst.act = nil
end

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for _, inst in pairs(Instances.all()) do Activities.instanceClosed(inst) end
end)

--- The apartment wardrobe (pd_clothing asks): the player is in the apartment part of an instance and stands
--- at its wardrobe (their GET_PROPERTY_WARDROBE_LOCATION, data/activities.json `wardrobe`).
local wardrobeData
exports('wardrobeAt', function(src)
    local inst = Instances.of(src)
    if not inst or inst.members[src] ~= 'house' then return false end
    if not wardrobeData then
        local raw = LoadResourceFile(GetCurrentResourceName(), 'data/activities.json')
        wardrobeData = raw and json.decode(raw) or { properties = {} }
    end
    local entry = wardrobeData.properties[('%d:%d'):format(inst.property, inst.variation or 0)]
        or wardrobeData.properties[tostring(inst.property)]
    local w = entry and entry.wardrobe and entry.wardrobe.pos
    if not w then return false end
    return #(GetEntityCoords(GetPlayerPed(src)) - vector3(w.x, w.y, w.z)) < 3.0
end)
