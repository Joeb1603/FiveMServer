-- Invite to Apartment (am_pi_menu_header.sch ciPI_SUB_MENU_INVITE_TO_APARTMENT): the owner, inside their
-- apartment, picks a player (or Invite All when more than one can be asked: PIM_INV_ALL); a player already in
-- the same property is greyed out, and each player can be asked again after their SEND_MESSAGE_COOLDOWN (30 s).
-- The invitee accepts it to be taken in as a guest (Online puts the invite in the phone's job list; here it
-- comes as a feed message accepted with a key: client/invites.lua). Nobody is taken in without accepting.

local COOLDOWN = 30000                     -- SEND_MESSAGE_COOLDOWN
local LIFETIME = 300000                    -- an invite stays open this long (ours)
local sent = {}                            -- [owner src][target src] = time
local invites = {}                         -- [target src][instance key] = expires

local function ownerInside(src)
    local inst = Instances.of(src)
    if not inst or inst.members[src] ~= 'house' then return nil end
    if Owned.citizenidOf(src) ~= inst.owner then return nil end
    return inst
end

lib.callback.register('pd_property:invitePlayers', function(src)
    local inst = ownerInside(src)
    if not inst then return nil end
    local now, list = GetGameTimer(), {}
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if id ~= src and Owned.citizenidOf(id) then
            local cooling = sent[src] and sent[src][id] and now - sent[src][id] < COOLDOWN
            list[#list + 1] = { id = id, name = GetPlayerName(id), available = not cooling and not inst.members[id] }
        end
    end
    return list
end)

local function send(src, inst, target)
    sent[src] = sent[src] or {}
    sent[src][target] = GetGameTimer()
    invites[target] = invites[target] or {}
    invites[target][inst.key] = GetGameTimer() + LIFETIME
    TriggerClientEvent('pd_property:client:invited', target, inst.key, GetPlayerName(src), inst.property)
end

lib.callback.register('pd_property:invite', function(src, target)
    local inst = ownerInside(src)
    if not inst then return false end
    local now, count = GetGameTimer(), 0
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if id ~= src and (target == 'all' or id == tonumber(target)) and Owned.citizenidOf(id) and not inst.members[id]
            and not (sent[src] and sent[src][id] and now - sent[src][id] < COOLDOWN) then
            send(src, inst, id)
            count = count + 1
        end
    end
    return count > 0, count
end)

lib.callback.register('pd_property:acceptInvite', function(src, key)
    local mine = invites[src]
    if not mine or not mine[key] or mine[key] < GetGameTimer() then return { ok = false, reason = 'EXPIRED' } end
    local inst = Instances.get(key)
    if not inst then
        mine[key] = nil
        return { ok = false, reason = 'CLOSED' }
    end
    if Instances.of(src) then return { ok = false, reason = 'INSIDE' } end
    if not Prop.serverAlive(src) then return { ok = false, reason = 'DEAD' } end
    if Prop.serverWanted(src) then return { ok = false, reason = 'WANTED' } end
    mine[key] = nil            -- used only once it lets them in: a star or two can be lost and the invite tried again
    Prop.pendingGuest(src, key)
    return { ok = true, property = inst.property }
end)

--- The owner let somebody in at the buzzer (server/buzzer.lua): theirs to accept at once.
function Prop.letIn(target, key)
    invites[target] = invites[target] or {}
    invites[target][key] = GetGameTimer() + 15000
end

AddEventHandler('playerDropped', function()
    local src = source
    sent[src], invites[src] = nil, nil
end)
