-- The personal vehicle (net_ambience.sch MAINTAIN_MP_SAVED_VEHICLE): the saved car a player last took out.
-- Only one is out at a time: taking another out sends the first back to its spot (deleted, the OUT flag
-- cleared) unless someone is sitting in it. It carries the entity state bag pdPV = citizenid; the owner's
-- client blips it (client/pv.lua). Leaving the game puts it back.

PV = {}

local current = {}     -- citizenid -> { entity, id }

local function setFlag(id, flag, on)
    if on then
        MySQL.query.await('UPDATE pd_property_vehicles SET flags = flags | ? WHERE vehicle_id = ?', { flag, id })
    else
        MySQL.query.await('UPDATE pd_property_vehicles SET flags = flags & ~? WHERE vehicle_id = ?', { flag, id })
    end
end
PV.setFlag = setFlag

local function occupied(veh)
    for seat = -1, 6 do
        if GetPedInVehicleSeat(veh, seat) ~= 0 then return true end
    end
    return false
end

--- Put a citizen's personal vehicle back in its garage (deleted; the OUT flag cleared).
function PV.returnToGarage(citizenid, force)
    local pv = current[citizenid]
    if not pv then return end
    if DoesEntityExist(pv.entity) and (force or not occupied(pv.entity)) then
        DeleteEntity(pv.entity)
    elseif DoesEntityExist(pv.entity) then
        Entity(pv.entity).state:set('pdPV', nil, true)    -- left with whoever sits in it
    end
    setFlag(pv.id, Garage.FLAG_OUT, false)
    MySQL.query.await('UPDATE player_vehicles SET state = 1 WHERE id = ?', { pv.id })
    current[citizenid] = nil
end

--- A saved car just came out of a garage as `entity`.
function PV.taken(src, citizenid, record, entity)
    if current[citizenid] and current[citizenid].id ~= record.id then PV.returnToGarage(citizenid) end
    current[citizenid] = { entity = entity, id = record.id, src = src }
    setFlag(record.id, Garage.FLAG_OUT, true)
    MySQL.query.await('UPDATE player_vehicles SET state = 0, garage = ? WHERE id = ?', { 'pd_property', record.id })
    Entity(entity).state:set('pdPV', citizenid, true)
end

function PV.of(citizenid) return current[citizenid] end

-- Where your personal vehicle is, for its blip while it is too far away to be streamed to you (their PV blip
-- shows across the map; a car the client doesn't have can't carry an entity blip).
lib.callback.register('pd_property:pvWhere', function(src)
    local cid = Owned.citizenidOf(src)
    local pv = cid and current[cid]
    if not pv or not DoesEntityExist(pv.entity) then return nil end
    if GetEntityRoutingBucket(pv.entity) ~= GetPlayerRoutingBucket(src) then return nil end
    local c = GetEntityCoords(pv.entity)
    return { x = c.x, y = c.y, z = c.z, net = NetworkGetNetworkIdFromEntity(pv.entity) }
end)

--- No personal vehicle out any more (it was destroyed): forgotten, nothing deleted or flagged here.
function PV.forget(citizenid) current[citizenid] = nil end

--- The car came back into a garage (driven in): no longer out.
function PV.stored(citizenid, id)
    if current[citizenid] and current[citizenid].id == id then current[citizenid] = nil end
    setFlag(id, Garage.FLAG_OUT, false)
    MySQL.query.await('UPDATE player_vehicles SET state = 1, garage = ? WHERE id = ?', { 'pd_property', id })
end

-- Leaving the game puts the personal vehicle back (their CLEANUP_MP_SAVED_VEHICLE).
AddEventHandler('playerDropped', function()
    local src = source
    for citizenid, pv in pairs(current) do
        if pv.src == src then PV.returnToGarage(citizenid, true) end
    end
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    for citizenid, pv in pairs(current) do
        if pv.src == src then PV.returnToGarage(citizenid, true) end
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for citizenid in pairs(current) do PV.returnToGarage(citizenid, true) end
end)

-- When the resource starts, nothing is out: every OUT flag goes (the cars were deleted with the server or
-- the resource).
CreateThread(function()
    DB.wait()
    MySQL.query.await('UPDATE pd_property_vehicles SET flags = flags & ~? WHERE flags & ? <> 0', { Garage.FLAG_OUT, Garage.FLAG_OUT })
end)
