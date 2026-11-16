-- The apartment activities' shared state (AM_MP_PROPERTY_INT.sc), per instance:
--   * their props: their script's host makes them as networked objects (LOAD_NEW_ACTIVITY_PROPS); here the
--     first member in the apartment is asked to (callback pd_property:actProps answers { create = true }),
--     makes them and reports their net ids (pd_property:server:actPropsMade); everyone else gets the list.
--     Deleted when the instance closes.
--   * one player per activity at a time (their REQUEST_PROPERTY_ACTIVITY / serverBD.activityControl):
--     callback pd_property:actRequest(name), event pd_property:server:actRelease(name).

Activities = {}

local CREATE_TIMEOUT = 15000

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
    if act.props then return { props = act.props } end
    if act.creator and act.creator ~= src and inst.members[act.creator] == 'house'
        and GetGameTimer() - act.since < CREATE_TIMEOUT then
        return { wait = true }
    end
    act.creator, act.since = src, GetGameTimer()
    return { create = true }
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
