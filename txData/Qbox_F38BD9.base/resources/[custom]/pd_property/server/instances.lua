-- Property instances. Online runs one copy of its interior script per owner and owned slot and hides the
-- players of other copies (net_realty_new.sch CLIENT_REQUEST_PROPERTY_INSTANCE_ID / MAINTAIN_SERVER_INSTANCE_
-- REQUESTS, CHECK_PLAYER_CONCEAL_STATE). Here each is a routing bucket, so players, garage cars and anything
-- else in one copy never meet another (the low and medium shells and the three garages are one place shared
-- by every property of that size). Every player inside has the replicated state bag
--   pdProperty = { key, owner (citizenid), slot, property, variation, part = 'house' | 'garage', guest }.

Instances = {}

local byKey = {}     -- key -> { key, bucket, owner, slot, property, variation, members = { [src] = part } }
local bySrc = {}     -- src -> key
local closing = {}   -- key -> how many closed copies are still writing their cars' damage
local freeBuckets = {}
for i = Prop.BUCKET_COUNT - 1, 0, -1 do freeBuckets[#freeBuckets + 1] = Prop.BUCKET_BASE + i end

local function keyOf(citizenid, slot) return citizenid .. ':' .. slot end

function Instances.get(key) return byKey[key] end
function Instances.all() return byKey end
function Instances.closing(key) return (closing[key] or 0) > 0 end
function Instances.of(src) local key = bySrc[src] return key and byKey[key] end

function Instances.anyoneIn(citizenid, slot)
    local inst = byKey[keyOf(citizenid, slot)]
    return inst ~= nil and next(inst.members) ~= nil
end

local function open(citizenid, slot, property, variation)
    local key = keyOf(citizenid, slot)
    local inst = byKey[key]
    if inst then return inst end
    local bucket = table.remove(freeBuckets)
    if not bucket then return nil end
    SetRoutingBucketPopulationEnabled(bucket, true)       -- traffic and people through the high-end windows
    SetRoutingBucketEntityLockdownMode(bucket, 'inactive')
    inst = { key = key, bucket = bucket, owner = citizenid, slot = slot, property = property,
             variation = variation or 0, members = {} }
    byKey[key] = inst
    return inst
end
Instances.open = open

local function publish(src, inst, part, guest)
    Player(src).state:set('pdProperty', inst and {
        key = inst.key, owner = inst.owner, slot = inst.slot, property = inst.property,
        variation = inst.variation, part = part, guest = guest or nil,
    } or nil, true)
end

--- Put a player into an instance (bucket and state bag). part: 'house' or 'garage'.
function Instances.join(src, inst, part, guest)
    local current = bySrc[src]
    if current and current ~= inst.key then Instances.leave(src, 'switch') end
    inst.members[src] = part
    inst.cids = inst.cids or {}
    inst.cids[src] = Owned.citizenidOf(src)
    bySrc[src] = inst.key
    exports.qbx_core:SetPlayerBucket(src, inst.bucket)
    publish(src, inst, part, guest)
    if Garage then Garage.membersChanged(inst) end
    if Activities then Activities.membersChanged(inst) end
end

--- Move a member between the apartment and the garage (their elevator / the exit menu's Enter Garage).
function Instances.setPart(src, part)
    local inst = Instances.of(src)
    if not inst then return false end
    inst.members[src] = part
    local state = Player(src).state.pdProperty
    publish(src, inst, part, state and state.guest)
    if Garage then Garage.membersChanged(inst) end
    if Activities then Activities.membersChanged(inst) end
    return true
end

local function close(inst, why)
    if inst.closed then return end
    -- Gone first: what follows waits on the database, and somebody arriving meanwhile gets a new instance, not
    -- this one on its way out.
    inst.closed = true
    byKey[inst.key] = nil
    for src in pairs(inst.members) do
        bySrc[src] = nil
        exports.qbx_core:SetPlayerBucket(src, 0)
        publish(src, nil)
        TriggerClientEvent('pd_property:client:kicked', src, why)
    end
    inst.members = {}
    if Activities then Activities.instanceClosed(inst) end
    closing[inst.key] = (closing[inst.key] or 0) + 1
    local ok, err = pcall(Garage.instanceClosed, inst)
    closing[inst.key] = closing[inst.key] > 1 and closing[inst.key] - 1 or nil
    if not ok then print(('^1[pd_property] closing %s: %s^7'):format(inst.key, tostring(err))) end
    -- To the back of the queue (it is popped from the end): a just-closed bucket is not handed straight to
    -- the next instance, so anything still arriving in it can't show up in someone else's property.
    table.insert(freeBuckets, 1, inst.bucket)
end

--- A player leaves (exit, death, logout, drop, a kick). Empties close; an owner leaving the game takes the
--- guests out with them (their bKickOwnerNotOK: MP_PROP_PUR_KICK2).
function Instances.leave(src, why)
    local key = bySrc[src]
    if not key then return end
    local inst = byKey[key]
    bySrc[src] = nil
    if why ~= 'drop' then
        exports.qbx_core:SetPlayerBucket(src, 0)
        publish(src, nil)
    end
    if not inst then return end
    local leaver = inst.cids and inst.cids[src]
    inst.members[src] = nil
    if inst.cids then inst.cids[src] = nil end
    if (why == 'drop' or why == 'logout') and leaver == inst.owner and next(inst.members) ~= nil then
        close(inst, 'owner_left')
        return
    end
    if next(inst.members) == nil then
        close(inst, 'empty')
    else
        if Garage then Garage.membersChanged(inst) end
        if Activities then Activities.membersChanged(inst) end
    end
end

--- The owner traded the property in (their KICK0 / KICK1).
function Instances.closeFor(citizenid, slot, why)
    local inst = byKey[keyOf(citizenid, slot)]
    if inst then close(inst, why) end
end

AddEventHandler('playerDropped', function() Instances.leave(source, 'drop') end)
AddEventHandler('QBCore:Server:OnPlayerUnload', function(src) Instances.leave(src, 'logout') end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for _, inst in pairs(byKey) do
        for src in pairs(inst.members) do
            exports.qbx_core:SetPlayerBucket(src, 0)
            Player(src).state:set('pdProperty', nil, true)
        end
    end
end)

exports('instanceOf', function(src) local inst = Instances.of(src) return inst and inst.key end)

--- A custom apartment's style changed (the interaction menu's Apartment Style): every member sees it.
function Instances.setVariation(inst, variation)
    inst.variation = variation
    if Activities then Activities.instanceClosed(inst) end     -- its props stand where the old style had them
    for member, part in pairs(inst.members) do publish(member, inst, part, inst.owner ~= Owned.citizenidOf(member)) end
end
