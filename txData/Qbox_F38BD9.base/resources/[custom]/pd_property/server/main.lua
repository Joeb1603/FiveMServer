-- Going in and out, checked here. The client follows their exterior and interior scripts (the scenes, the
-- menus); the server decides who may be where and moves players between buckets:
--   pd_property:enter(property, entrance, part)  at a door: may this player go in? (owner of that property,
--                                                 near that entrance, alive, not wanted). Remembered for 30 s.
--   pd_property:arrive()                         the walk-in scene is over: into the instance's bucket.
--   pd_property:leave()                          out to the street (bucket 0).
--   pd_property:move(part)                       between the apartment and its garage.

local ENTER_RANGE = 15.0          -- metres from the entrance's marker the client may ask from
local PENDING_MS = 30000

local pending = {}                -- src -> { property, slot, part, entrance, at }
local justBought = {}             -- src -> { property, at }: their LOCAL_BS_JUST_BOUGHT_PROPERTY (warped in)

local function refuse(reason) return { ok = false, reason = reason } end

local function wanted(src)
    local w = Player(src).state.pdWanted
    return type(w) == 'number' and w > 0
end

local function alive(src)
    local ped = GetPlayerPed(src)
    return ped ~= 0 and GetEntityHealth(ped) > 0
end

lib.callback.register('pd_property:enter', function(src, property, entrance, part, version)
    property, entrance = tonumber(property), tonumber(entrance)
    if version ~= Prop.version then return refuse('VERSION') end
    local citizenid = Owned.citizenidOf(src)
    if not citizenid or not property or not Prop.SOLD[property] then return refuse('NOT_SAFE') end
    if Instances.of(src) then return refuse('INSIDE') end
    if not alive(src) then return refuse('DEAD') end
    if wanted(src) then return refuse('WANTED') end
    local slot = Owned.slotOf(citizenid, property)
    if not slot then return refuse('NOT_OWNER') end
    local ent = Prop.entrances(property)[(entrance or 0) + 1]
    if not ent then return refuse('NOT_SAFE') end
    local marker = Prop.vec(ent.ventrancemarkerloc)
    local bought = justBought[src]
    local warpedIn = bought and bought.property == property and GetGameTimer() - bought.at < 15000
    justBought[src] = nil
    if not warpedIn and #(GetEntityCoords(GetPlayerPed(src)) - marker) > ENTER_RANGE then return refuse('TOO_FAR') end
    part = part == 'garage' and 'garage' or 'house'
    if part == 'house' and Prop.isGarageOnly(property) then part = 'garage' end
    pending[src] = { property = property, slot = slot, part = part, entrance = entrance, at = GetGameTimer() }
    return { ok = true, slot = slot, part = part }
end)

lib.callback.register('pd_property:arrive', function(src)
    local p = pending[src]
    pending[src] = nil
    if not p or GetGameTimer() - p.at > PENDING_MS then return refuse('NOT_SAFE') end
    if p.guestKey then                                    -- an accepted invite (server/invites.lua)
        local inst = Instances.get(p.guestKey)
        if not inst then return refuse('CLOSED') end
        local part = Prop.isGarageOnly(inst.property) and 'garage' or 'house'      -- a garage can be buzzed too
        Instances.join(src, inst, part, true)
        return { ok = true, key = inst.key, part = part, variation = inst.variation, property = inst.property }
    end
    local citizenid = Owned.citizenidOf(src)
    local entry = citizenid and Owned.get(citizenid)[p.slot]
    if not entry or entry.property ~= p.property then return refuse('NOT_OWNER') end
    local inst = Instances.open(citizenid, p.slot, p.property, entry.variation)
    if not inst then return refuse('FULL') end
    Instances.join(src, inst, p.part, false)
    return { ok = true, key = inst.key, part = p.part, variation = entry.variation }
end)

lib.callback.register('pd_property:leave', function(src)
    if not Instances.of(src) then return refuse('OUTSIDE') end
    Instances.leave(src, 'exit')
    return { ok = true }
end)

lib.callback.register('pd_property:move', function(src, part)
    local inst = Instances.of(src)
    if not inst then return refuse('OUTSIDE') end
    part = part == 'garage' and 'garage' or 'house'
    if part == 'house' and Prop.isGarageOnly(inst.property) then return refuse('NOT_SAFE') end
    if not alive(src) then return refuse('DEAD') end
    Instances.setPart(src, part)
    return { ok = true, part = part }
end)

-- ---- buying ----------------------------------------------------------------------------------------

--- What their trade-in menu offers this player, and the price of `property`.
lib.callback.register('pd_property:offers', function(src, property)
    local citizenid = Owned.citizenidOf(src)
    property = tonumber(property)
    if not citizenid or not property or not Prop.SOLD[property] then return nil end
    local out = {}
    for _, o in ipairs(Owned.offeredSlots(citizenid)) do
        out[#out + 1] = { slot = o.slot, property = o.owned and o.owned.property or nil,
                          tradeIn = o.owned and Owned.tradeIn(citizenid, o.slot) or 0 }
    end
    return { price = Owned.price(property), offers = out }
end)

local SIGN_RANGE = 15.0

--- A purchase: at the building's for-sale sign ('sign') or on Dynasty 8 ('web', from pd_phone).
lib.callback.register('pd_property:buy', function(src, property, slot, variation, how, version)
    if version ~= Prop.version then return refuse('VERSION') end
    property = tonumber(property)
    if not property or not Prop.SOLD[property] then return refuse('NOT_SAFE') end
    if not alive(src) then return refuse('DEAD') end
    if Instances.of(src) then return refuse('INSIDE') end
    if how == 'sign' then
        local sale = Prop.t('GET_FOR_SALE_DETAILS', Prop.building(property))
        if not sale or #(GetEntityCoords(GetPlayerPed(src)) - Prop.vec(sale.vproploc)) > SIGN_RANGE then return refuse('TOO_FAR') end
        if wanted(src) then return refuse('WANTED') end
    elseif how ~= 'web' then
        return refuse('NOT_SAFE')
    end
    local ok, result = Owned.buy(src, property, slot, variation)
    if not ok then return refuse(result) end
    if how == 'sign' then justBought[src] = { property = property, at = GetGameTimer() } end
    return { ok = true, slot = result.slot, price = result.price, tradeIn = result.tradeIn, replaced = result.replaced }
end)

-- Death inside: pd_core respawns the player at the PD under its own black fade; out of the bucket first.
RegisterNetEvent('pd_property:server:died', function()
    Instances.leave(source, 'death')
end)

AddEventHandler('playerDropped', function() pending[source] = nil end)

-- For pd_mission (a heist's "deliver to the leader's garage", their ciFMMC_DROP_OFF_TYPE_LEADER_GARAGE): every
-- garage entrance of the properties this player owns that have a garage, { { property, pos = {x, y, z} }, ... }.
exports('garageEntrances', function(src)
    local out = {}
    for _, owned in ipairs(Player(src).state.pdOwned or {}) do
        local id = owned.p
        if id and Prop.garageSize(id) > 0 then
            for _, ent in ipairs(Prop.entrances(id)) do
                if ent.itype == Prop.ENTRANCE_TYPE_GARAGE and not Prop.isZero(ent.ventrancemarkerloc) then
                    local p = Prop.vec(ent.ventrancemarkerloc)
                    out[#out + 1] = { property = id, building = Prop.building(id), pos = { x = p.x, y = p.y, z = p.z } }
                end
            end
        end
    end
    return out
end)

-- For pd_mission (their ciFMMC_DROP_OFF_TYPE_PROPERTY, and a location that returns to the heist apartment): the
-- front entrances of the apartments this player owns, the same shape as garageEntrances.
exports('houseEntrances', function(src)
    local out = {}
    for _, owned in ipairs(Player(src).state.pdOwned or {}) do
        local id = owned.p
        if id then
            for _, ent in ipairs(Prop.entrances(id)) do
                if ent.itype == Prop.ENTRANCE_TYPE_HOUSE and not Prop.isZero(ent.ventrancemarkerloc) then
                    local p = Prop.vec(ent.ventrancemarkerloc)
                    out[#out + 1] = { property = id, pos = { x = p.x, y = p.y, z = p.z } }
                end
            end
        end
    end
    return out
end)

-- For pd_heist: who is in the same apartment as this player (the crew at the planning board), and taking a
-- player out of their instance without the walk out (a heist starting: pd_mission moves them next).
exports('instanceMembers', function(src)
    local inst = Instances.of(src)
    if not inst then return nil end
    local members = {}
    for member, part in pairs(inst.members) do
        if part == 'house' then members[#members + 1] = member end
    end
    table.sort(members)
    return { owner = inst.owner, property = inst.property, slot = inst.slot, members = members }
end)

exports('handOff', function(src)
    if not Instances.of(src) then return false end
    Instances.leave(src, 'heist')
    TriggerClientEvent('pd_property:client:handOff', src)
    return true
end)

-- For pd_mission, the reverse of handOff (tools/heist/PLAN.md M3, H2): a member of a heist run launched from
-- this apartment ({ owner = citizenid, slot, property }) goes back into it as the run ends, the owner as owner,
-- the rest as guests. The instance is opened again if it closed (it does once all have left for the run). The
-- player's game is told (pd_property:client:returned); pd_mission's wall then puts them back where they stood.
-- When the apartment can't be had (its owner offline, the property sold meanwhile), the answer is its building's
-- front door to put them at instead, in the shared world: { at = { x, y, z, w } }. Else { inside = true }.
local function frontDoor(property)
    local ent = Prop.entrances(property)[1]
    if not ent then return nil end
    local p = Prop.isZero(ent.vbuzzerloc) and Prop.vec(ent.ventrancemarkerloc) or Prop.vec(ent.vbuzzerloc)
    return { x = p.x, y = p.y, z = p.z, w = (ent.fbuzzerheading or 0.0) + 0.0 }
end

exports('returnFromRun', function(src, home)
    local property, slot = tonumber(home and home.property), tonumber(home and home.slot)
    if not property or not slot or type(home.owner) ~= 'string' or not Prop.SOLD[property] then return nil end
    local owner = exports.qbx_core:GetPlayerByCitizenId(home.owner)
    local entry = owner and Owned.get(home.owner)[slot]
    local inst = entry and entry.property == property and Instances.open(home.owner, slot, property, entry.variation)
    if not inst then return { at = frontDoor(property) } end
    local guest = Owned.citizenidOf(src) ~= home.owner
    Instances.join(src, inst, 'house', guest)
    TriggerClientEvent('pd_property:client:returned', src, property)
    return { inside = true }
end)

-- Dev: put a player into another player's apartment instance on the server only (no walk in on their client):
-- enough for pd_heist to count them as crew in a test.
exports('devJoin', function(src, ownerSrc)
    local inst = Instances.of(ownerSrc)
    if not inst then return false end
    Instances.join(src, inst, 'house', true)
    return true
end)

-- Dev: throw everyone out of the instance a player is in, as a trade-in or the owner leaving does.
exports('devKick', function(src)
    local inst = Instances.of(src)
    if not inst then return false end
    Instances.closeFor(inst.owner, inst.slot, 'owner_left')
    return true
end)

-- Dev hooks (devexec, pd_core's test menu): clear a player's properties; where a property's front door is.
exports('devClear', function(src) return Owned.clear(src) end)
exports('devDoor', function(property)
    local ent = Prop.entrances(tonumber(property))[1]
    if not ent then return nil end
    local p = Prop.vec(ent.vbuzzerloc)
    if Prop.isZero(ent.vbuzzerloc) then p = Prop.vec(ent.ventrancemarkerloc) end
    return { x = p.x, y = p.y, z = p.z + 0.5 }
end)

--- For server/invites.lua: an accepted invite waits for the guest's pd_property:arrive like an entry does.
function Prop.pendingGuest(src, key)
    pending[src] = { guestKey = key, part = 'house', at = GetGameTimer() }
end
Prop.serverAlive, Prop.serverWanted = alive, wanted
