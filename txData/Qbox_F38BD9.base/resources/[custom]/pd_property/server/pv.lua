-- The personal vehicle (net_ambience.sch MAINTAIN_MP_SAVED_VEHICLE): the saved car a player last took out.
-- Only one is out at a time: taking another out sends the first back to its spot (deleted, the OUT flag
-- cleared) unless someone is sitting in it. It carries the entity state bag pdPV = citizenid; the owner's
-- client blips it (client/pv.lua). Leaving the game puts it back.

PV = {}

local current = {}     -- citizenid -> { entity, id, src }

--- Sets (or clears) a citizen's personal vehicle. The owner's player state bag pdPVOut says whether one is
--- out, so their client only asks where it is (pd_property:pvWhere) while there is one.
local function put(citizenid, pv)
    local old = current[citizenid]
    current[citizenid] = pv
    local src = (pv or old or {}).src
    if old and pv and old.src ~= pv.src and GetPlayerName(old.src) then Player(old.src).state:set('pdPVOut', nil, true) end
    if src and GetPlayerName(src) then Player(src).state:set('pdPVOut', pv and true or nil, true) end
end

local function setFlag(id, flag, on)
    if on then
        MySQL.query.await('UPDATE pd_property_vehicles SET flags = flags | ? WHERE vehicle_id = ?', { flag, id })
    else
        MySQL.query.await('UPDATE pd_property_vehicles SET flags = flags & ~? WHERE vehicle_id = ?', { flag, id })
    end
end

local function occupied(veh)
    for seat = -1, 6 do
        if GetPedInVehicleSeat(veh, seat) ~= 0 then return true end
    end
    return false
end

--- A car whose record goes on without it (it went back to its garage with somebody still in this one): it is
--- nobody's saved car any more, can't be saved or sold as one, and goes once it is empty.
function PV.letGo(veh)
    local st = Entity(veh).state
    for _, key in ipairs({ 'pdPV', 'vehicleid', 'pdDmgBy', 'pdDress', 'pdImpounded' }) do st:set(key, nil, true) end
    Garage.writeOff(veh)
    CreateThread(function()
        while DoesEntityExist(veh) and occupied(veh) do Wait(1000) end
        if DoesEntityExist(veh) then DeleteEntity(veh) end
    end)
end

--- Put a citizen's personal vehicle back in its garage (deleted; the OUT flag cleared).
function PV.returnToGarage(citizenid, force)
    local pv = current[citizenid]
    if not pv then return end
    Damage.flush(pv.entity)     -- its last damage, with its health as the server sees it now
    if DoesEntityExist(pv.entity) and (force or not occupied(pv.entity)) then
        DeleteEntity(pv.entity)
    elseif DoesEntityExist(pv.entity) then
        PV.letGo(pv.entity)                               -- left with whoever sits in it
    end
    put(citizenid, nil)
    setFlag(pv.id, Garage.FLAG_OUT, false)
    MySQL.query.await('UPDATE player_vehicles SET state = 1 WHERE id = ?', { pv.id })
end

--- A saved car just came out of a garage as `entity`.
function PV.taken(src, citizenid, record, entity)
    if current[citizenid] and current[citizenid].id ~= record.id then PV.returnToGarage(citizenid) end
    local old = current[citizenid]
    if old and old.entity ~= entity and DoesEntityExist(old.entity) then
        -- The same saved car as a new one (Benny's upgrade): only the new one is it.
        Entity(old.entity).state:set('pdPV', nil, true)
        Entity(old.entity).state:set('vehicleid', nil, true)
    end
    put(citizenid, { entity = entity, id = record.id, src = src })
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
function PV.forget(citizenid) put(citizenid, nil) end

--- The car came back into a garage (driven in): no longer out.
function PV.stored(citizenid, id)
    if current[citizenid] and current[citizenid].id == id then put(citizenid, nil) end
    setFlag(id, Garage.FLAG_OUT, false)
    MySQL.query.await('UPDATE player_vehicles SET state = 1, garage = ? WHERE id = ?', { 'pd_property', id })
end

--- Every car this player has out, back in its garage. (A copy of the list first: returning one waits on the
--- database, and other players' cars come and go meanwhile.)
function PV.returnAll(src)
    local mine = {}
    for citizenid, pv in pairs(current) do if pv.src == src then mine[#mine + 1] = citizenid end end
    for _, citizenid in ipairs(mine) do PV.returnToGarage(citizenid, true) end
end

-- Leaving the game puts the personal vehicle back (their CLEANUP_MP_SAVED_VEHICLE).
AddEventHandler('playerDropped', function()
    PV.returnAll(source)
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src) PV.returnAll(src) end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    -- Nothing here may wait: a stopping resource is never resumed. The OUT flags go as it starts again (below).
    for _, pv in pairs(current) do
        Damage.flush(pv.entity, true)
        if DoesEntityExist(pv.entity) then DeleteEntity(pv.entity) end
        MySQL.query('UPDATE player_vehicles SET state = 1 WHERE id = ?', { pv.id })
    end
end)

-- For pd_carmod: a car it saved (Benny's upgrade of a street car) becomes one of ours, in a garage spot when there
-- is one, else in vehicle storage.
exports('registerCar', function(src, id)
    local citizenid = Owned.citizenidOf(src)
    if not citizenid or not id then return false end
    if MySQL.scalar.await('SELECT 1 FROM pd_property_vehicles WHERE vehicle_id = ?', { id }) then return true end
    local row = MySQL.single.await('SELECT vehicle, hash FROM player_vehicles WHERE id = ? AND citizenid = ?', { id, citizenid })
    if not row then return false end
    local _, display = Storage.place(citizenid, Storage.isCycle(row.vehicle, tonumber(row.hash)))
    MySQL.query.await('INSERT INTO pd_property_vehicles (vehicle_id, citizenid, display, flags) VALUES (?, ?, ?, 0)',
        { id, citizenid, display })
    return true
end)

-- ...and the new car that stands for a saved one from now on is the personal vehicle.
exports('carReplaced', function(src, id, veh)
    local citizenid = Owned.citizenidOf(src)
    if not citizenid or not DoesEntityExist(veh) then return false end
    PV.taken(src, citizenid, { id = id }, veh)
    return true
end)

-- When the resource starts, nothing is out: every OUT flag goes (the cars were deleted with the server or
-- the resource).
CreateThread(function()
    DB.wait()
    MySQL.query.await('UPDATE pd_property_vehicles SET flags = flags & ~? WHERE flags & ? <> 0', { Garage.FLAG_OUT, Garage.FLAG_OUT })
end)
