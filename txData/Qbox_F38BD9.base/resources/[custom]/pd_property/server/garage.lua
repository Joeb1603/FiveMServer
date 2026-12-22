-- Garage cars, as AM_MP_PROPERTY_INT keeps them (MAINTAIN_CUSTOM_CARS, CREATE_MODDED_CAR_FOR_GARAGE):
--   * each saved vehicle has a display slot (their MP saved-vehicle display slot); an owned slot's range is
--     GET_PROPERTY_SLOT_DISPLAY_START_INDEX .. _END_INDEX (13 per slot); spot i = display - start, placed at
--     GET_GARAGE_VEH_CREATION_POSITION(i, property);
--   * the cars of an instance exist only in its bucket, made by the server (here) once someone is in the
--     garage, owned and dressed by a client there (client/garage.lua applies the saved properties);
--   * a car that is out (the personal vehicle) is not in the garage; one car never exists twice.
-- Driving out: the garage car goes, its occupants go to bucket 0, and the same car is made outside with
-- them in it, at their scene 6 start (or their exit spots), and becomes the personal vehicle (pv.lua).
-- Ours: a car driven in is not remade but moved, with its riders, into the bucket and back out ("the real car").

Garage = {}

Garage.FLAG_OUT = 1           -- out of the garage (the personal vehicle, or left somewhere)
Garage.FLAG_DESTROYED = 2     -- destroyed; Mors Mutual can replace it when insured
Garage.FLAG_IMPOUNDED = 4     -- in the police impound
Garage.FLAG_INSURED = 8       -- insured (their tracker and insurance)
Garage.FLAG_IMPOUND_PAID = 32 -- ours: impounded, and its fee is paid (kept, so it isn't asked for again after a crash)

local function bit(n, f) return (n // f) % 2 == 1 end
Garage.has = bit

local function rangeOf(slot)
    local s = Prop.t('GET_PROPERTY_SLOT_DISPLAY_START_INDEX', slot)
    local e = Prop.t('GET_PROPERTY_SLOT_DISPLAY_END_INDEX', slot)
    return s, e
end
Garage.rangeOf = rangeOf

--- How many vehicles this property holds (their GET_MAX_NUMBER_OF_VEHICLES_IN_PROPERTY).
function Garage.capacity(property)
    return Prop.t('GET_MAX_NUMBER_OF_VEHICLES_IN_PROPERTY', -1, property) or 0
end

--- Every saved vehicle of an owned slot: { { id, display, flags, model, plate, props }, ... }.
function Garage.vehiclesOf(citizenid, slot)
    local s, e = rangeOf(slot)
    if not s then return {} end
    local rows = MySQL.query.await([[SELECT pv.id, pv.vehicle, pv.hash, pv.plate, pv.mods, v.display, v.flags
        FROM pd_property_vehicles v JOIN player_vehicles pv ON pv.id = v.vehicle_id
        WHERE v.citizenid = ? AND v.display >= ? AND v.display < ?]], { citizenid, s, e }) or {}
    local out = {}
    for _, r in ipairs(rows) do
        local ok, props = pcall(json.decode, r.mods or '{}')
        out[#out + 1] = { id = r.id, display = r.display, flags = r.flags, model = r.vehicle, hash = tonumber(r.hash) or 0,
                          plate = r.plate, props = ok and props or {} }
    end
    return out
end

local function vehicleType(model)
    local hash = type(model) == 'number' and model or joaat(model)
    local info = exports.qbx_core:GetVehiclesByHash(hash)
    if info and info.type then return info.type end
    return 'automobile'
end

--- Make a car (server-side, in a bucket) and wait for a client to own it. Returns the entity or nil.
local function makeCar(model, pos, heading, bucket)
    local veh = CreateVehicleServerSetter(type(model) == 'number' and model or joaat(model), vehicleType(model),
        pos.x, pos.y, pos.z, heading + 0.0)
    local t = GetGameTimer() + 3000
    while not DoesEntityExist(veh) and GetGameTimer() < t do Wait(0) end
    if not DoesEntityExist(veh) then return nil end
    SetEntityRoutingBucket(veh, bucket)
    return veh
end
Garage.makeCar = makeCar

--- The spot of display slot `display` in `property` (their GET_GARAGE_VEH_CREATION_POSITION: below 10,
--- garage.vCarLoc[i] facing fCarHeading[i]; from MP_PROP_BIKE_INDEX_1 on, the bicycle brackets,
--- GET_GARAGE_BIKE_BRACKET_LOCATION(garage size, bracket)).
local function spotOf(property, slot, display)
    local s = rangeOf(slot)
    local i = display - s
    if i >= Garage.BIKE_INDEX then
        local b = Prop.t('GET_GARAGE_BIKE_BRACKET_LOCATION', Prop.garageSize(property), i - Garage.BIKE_INDEX)
        if not b or Prop.isZero(b.vloc) then return nil end
        return Prop.vec(b.vloc), (b.vrot and b.vrot.z) or 0.0, i, true
    end
    local g = Prop.prop(property).garage
    local loc = g.vcarloc and g.vcarloc[tostring(i)]
    if not loc or Prop.isZero(loc) then return nil end
    return Prop.vec(loc), (g.fcarheading and g.fcarheading[tostring(i)]) or 0.0, i
end
Garage.BIKE_INDEX = 10        -- MP_PROP_BIKE_INDEX_1: the brackets are display slots start+10 .. start+12

--- The display slots of an owned slot's garage, as their DOES_DISPLAY_SLOT_EXIST_IN_PROPERTY counts them:
--- the car spots (start .. start+size-1), then the bicycle brackets (start+10, one per extra capacity).
function Garage.displays(property, slot, cycles)
    local s = rangeOf(slot)
    local size, cap = Prop.garageSize(property), Garage.capacity(property)
    local out = {}
    if cycles then
        for j = 0, cap - size - 1 do out[#out + 1] = s + Garage.BIKE_INDEX + j end
    else
        for i = 0, size - 1 do out[#out + 1] = s + i end
    end
    return out
end

-- One car per spot, ever (feedback 2026-11-17: a bike and a car duplicated, and the stilt house's garage
-- showed the other garage's cars). makeCar waits, so the spot is reserved before it starts; a car made after
-- its instance closed (its bucket may already belong to the next instance) is deleted at once.
local function alive(inst) return not inst.closed and Instances.get(inst.key) == inst end

local function spawnOne(inst, car)
    if not alive(inst) or inst.cars[car.display] then return end
    local pos, heading = spotOf(inst.property, inst.slot, car.display)
    if not pos then return end
    inst.cars[car.display] = { pending = true, id = car.id }
    local veh = makeCar(car.hash ~= 0 and car.hash or car.model, pos, heading, inst.bucket)
    if not veh then
        if inst.cars[car.display] and inst.cars[car.display].pending then inst.cars[car.display] = nil end
        return
    end
    if not alive(inst) or not (inst.cars[car.display] and inst.cars[car.display].pending) then
        DeleteEntity(veh)
        return
    end
    SetVehicleNumberPlateText(veh, car.plate)
    local st = Entity(veh).state
    st:set('vehicleid', car.id, true)
    Damage.made(veh, car.props)
    st:set('pdGarageCar', { key = inst.key, display = car.display, owner = inst.owner, props = car.props }, true)
    inst.cars[car.display] = { entity = veh, id = car.id }
end

--- Make the instance's cars (once someone is in its garage). again: also the ones missing since (a car
--- just bought on a website while someone is in there).
function Garage.spawnFor(inst, again)
    if inst.carsMade and not again then return end
    inst.carsMade = true
    inst.cars = inst.cars or {}
    inst.making = (inst.making or 0) + 1
    CreateThread(function()
        -- The copy that just closed is still writing its cars' damage: read after it.
        local t = GetGameTimer() + 5000
        while Instances.closing(inst.key) and GetGameTimer() < t do Wait(0) end
        for _, car in ipairs(Garage.vehiclesOf(inst.owner, inst.slot)) do
            if not bit(car.flags, Garage.FLAG_OUT) and not bit(car.flags, Garage.FLAG_DESTROYED)
                and not bit(car.flags, Garage.FLAG_IMPOUNDED) and not inst.cars[car.display] then
                spawnOne(inst, car)       -- one at a time, as theirs
            end
        end
        inst.making = inst.making - 1
    end)
end

--- Has the player's garage made all its cars? (false, or the net ids of its cars: the client waits until it
--- has each and has dressed it before fading in, client/garage.lua Prop.waitGarageDressed.)
lib.callback.register('pd_property:garageMade', function(src)
    local inst = Instances.of(src)
    if not inst then return {} end
    if (inst.making or 0) > 0 then return false end
    local nets = {}
    for _, c in pairs(inst.cars or {}) do
        if c.pending then return false end
        if c.entity and DoesEntityExist(c.entity) then nets[#nets + 1] = NetworkGetNetworkIdFromEntity(c.entity) end
    end
    return nets
end)

-- ---- the real car (ours, Joe's idea 2026-12-07) ---------------------------------------------------------------
-- A car driven in is not remade: the car itself moves into the instance's bucket with everyone in it and onto its
-- spot (arriveByCar), so the games of the players who rode in keep it exactly as it was outside: its dents, the torn
-- paint and loose bumpers of a crash, glass cracked in one, every scrape and hole, none of which the rebuild from
-- the record can make. Only their games: anyone else's (a guest standing in the garage) has the network's copy,
-- six damage levels and no decals, as of any car. So the real car stays while one of its riders (its viewers) is
-- in the garage; when the last one leaves it (up to the apartment, out, death, the game), its damage is written
-- and it is deleted, and anyone still in the garage gets the car rebuilt from its record, as every garage car is
-- (or the next visit does). inst.realCar = { display, viewers = { [src] = true } }.

--- The real car goes: flushed and deleted, its spot made again from the record by the next spawnFor.
function Garage.retireReal(inst)
    local real = inst.realCar
    inst.realCar = nil
    if not real then return end
    local c = inst.cars and inst.cars[real.display]
    if not (c and c.real) then return end
    inst.cars[real.display] = nil
    if c.entity and DoesEntityExist(c.entity) then
        Damage.flush(c.entity)
        DeleteEntity(c.entity)
    end
    inst.refill = true
end

function Garage.membersChanged(inst)
    local real = inst.realCar
    if real then
        for src in pairs(real.viewers) do
            if inst.members[src] ~= 'garage' then real.viewers[src] = nil end
        end
        if next(real.viewers) == nil then Garage.retireReal(inst) end
    end
    for _, part in pairs(inst.members) do
        if part == 'garage' then
            local again = inst.refill
            inst.refill = nil
            Garage.spawnFor(inst, again)
            return
        end
    end
end

function Garage.instanceClosed(inst)
    inst.closed = true
    inst.realCar, inst.refill = nil, nil
    for _, c in pairs(inst.cars or {}) do
        if c.entity and DoesEntityExist(c.entity) then
            Damage.flush(c.entity)
            DeleteEntity(c.entity)
        end
    end
    inst.cars = {}
    inst.carsMade = false
end

--- A saved car is leaving its garage some other way than driven out (the Mechanic brings it, it was replaced):
--- the one parked in an open garage goes.
function Garage.removeParked(id)
    for _, inst in pairs(Instances.all()) do
        for display, c in pairs(inst.cars or {}) do
            if c.id == id then
                if c.entity and DoesEntityExist(c.entity) then DeleteEntity(c.entity) end
                inst.cars[display] = nil
                if inst.realCar and inst.realCar.display == display then inst.realCar = nil end
            end
        end
    end
end

--- A car of this instance's garage, by entity: its display slot and record.
function Garage.carOf(inst, veh)
    for display, c in pairs(inst.cars or {}) do
        if c.entity and c.entity == veh then return display, c end
    end
end

-- Safety net: a garage car whose instance is gone, or that its instance doesn't know (a spot made twice),
-- is deleted. Checked every 10 s.
CreateThread(function()
    while true do
        Wait(10000)
        for _, veh in ipairs(GetAllVehicles()) do
            local st = Entity(veh).state.pdGarageCar
            if st and not Instances.closing(st.key) then
                local inst = Instances.get(st.key)
                local c = inst and not inst.closed and inst.cars and inst.cars[st.display]
                if not c or (c.entity and c.entity ~= veh) then
                    print(('[pd_property] deleting a stray garage car (%s, spot %s)'):format(tostring(st.key), tostring(st.display)))
                    DeleteEntity(veh)
                end
            end
        end
    end
end)

-- Where a car comes out: their scene 6 start for the building when it has one, else the first of their
-- exit spots (garage.vCarExitLoc, highest weight first) with nothing on it.
local function exitSpot(property)
    local s6 = Prop.scene(6, Prop.building(property))
    if s6 and s6.ok then
        local start = s6.scene.mplacers and s6.scene.mplacers['0']
        if start and not Prop.isZero(start.vpos) then return Prop.vec(start.vpos), start.frot or 0.0, true end
    end
    local g = Prop.prop(property).garage
    local best, bestW, bestH
    for i = 0, 4 do
        local loc = g.vcarexitloc and g.vcarexitloc[tostring(i)]
        local w = g.fcarexitweight and g.fcarexitweight[tostring(i)] or 0
        if loc and not Prop.isZero(loc) and (not best or w > bestW) then
            local p = Prop.vec(loc)
            local blocked = false
            for _, v in ipairs(GetAllVehicles()) do
                if GetEntityRoutingBucket(v) == 0 and #(GetEntityCoords(v) - p) < 3.0 then blocked = true break end
            end
            if not blocked then best, bestW, bestH = p, w, g.fcarexitheading[tostring(i)] end
        end
    end
    return best, bestH or 0.0, false
end

--- Driving a garage car out (their CAN_PLAYER_DRIVE_OUT_OF_GARAGE + CREATE_VEHICLE_WHEN_LEAVING).
lib.callback.register('pd_property:driveOut', function(src, netId)
    local inst = Instances.of(src)
    if not inst then return { ok = false, reason = 'OUTSIDE' } end
    local veh = NetworkGetEntityFromNetworkId(netId)
    if veh == 0 or not DoesEntityExist(veh) then return { ok = false, reason = 'NOT_SAFE' } end
    local display, car = Garage.carOf(inst, veh)
    if not display then return { ok = false, reason = 'NOT_SAFE' } end
    if GetPedInVehicleSeat(veh, -1) ~= GetPlayerPed(src) then return { ok = false, reason = 'NOT_DRIVER' } end
    if Owned.citizenidOf(src) ~= inst.owner then return { ok = false, reason = 'NOT_OWNER' } end
    local pos, heading, scene = exitSpot(inst.property)
    if not pos then return { ok = false, reason = 'BLOCKED' } end
    if car.leaving then return { ok = false, reason = 'NOT_SAFE' } end
    -- Who is in it: they come out with the car.
    local function ridersOf()
        local riders = {}
        for seat = -1, 14 do
            local ped = GetPedInVehicleSeat(veh, seat)
            if ped ~= 0 then
                for _, id in ipairs(GetPlayers()) do
                    if GetPlayerPed(tonumber(id)) == ped then riders[#riders + 1] = { src = tonumber(id), seat = seat } end
                end
            end
        end
        return riders
    end
    Damage.flush(veh)       -- shot or dented in the garage: the record first
    local record
    for _, c in ipairs(Garage.vehiclesOf(inst.owner, inst.slot)) do
        if c.id == car.id then record = c end
    end
    if not record then return { ok = false, reason = 'NOT_SAFE' } end
    -- Still so after the waits above?
    local function ready()
        return not inst.closed and inst.cars and inst.cars[display] == car and DoesEntityExist(veh)
            and Instances.of(src) == inst and GetPedInVehicleSeat(veh, -1) == GetPlayerPed(src)
    end
    if not ready() then return { ok = false, reason = 'NOT_SAFE' } end
    if car.real then
        local riders = ridersOf()
        -- Ours: the real car (driven in, never remade) goes back out as itself. The car and everyone in it move to
        -- bucket 0 in one go (a seated player moved alone leaves the car behind), then onto the exit spot; each
        -- rider's game loads the street round it (client/garage.lua Prop.carTo). The spot stays taken until the
        -- record says the car is out, so nothing makes it again meanwhile.
        inst.cars[display] = { pending = true, id = car.id }
        if inst.realCar and inst.realCar.display == display then inst.realCar = nil end
        SetEntityRoutingBucket(veh, 0)
        for _, r in ipairs(riders) do SetPlayerRoutingBucket(r.src, 0) end
        SetEntityCoords(veh, pos.x, pos.y, pos.z, false, false, false, false)
        SetEntityHeading(veh, heading + 0.0)
        Entity(veh).state:set('pdGarageCar', nil, true)
        if PV then PV.taken(src, inst.owner, record, veh) end
        if inst.cars[display] and inst.cars[display].pending then inst.cars[display] = nil end
        for _, r in ipairs(riders) do Instances.leave(r.src, 'drive') end
        local net = NetworkGetNetworkIdFromEntity(veh)
        local at = { x = pos.x, y = pos.y, z = pos.z, h = heading }
        for _, r in ipairs(riders) do
            if r.src ~= src then TriggerClientEvent('pd_property:client:droveOut', r.src, net, inst.property, nil, false, at, r.seat, true) end
        end
        return { ok = true, net = net, scene = scene, property = inst.property, at = at, seat = -1, real = true }
    end
    -- The car outside first: when it can't be made, everyone is still in their garage.
    car.leaving = true
    local out = makeCar(record.hash ~= 0 and record.hash or record.model, pos, heading, 0)
    if not out or not ready() then
        car.leaving = nil
        if out then DeleteEntity(out) end
        return { ok = false, reason = 'NOT_SAFE' }
    end
    local riders = ridersOf()
    -- Then the garage car goes, before anyone in it moves: a seated player changing bucket leaves the car behind
    -- (M0). Its spot stays taken until the record says it is out.
    inst.cars[display] = { pending = true, id = car.id }
    DeleteEntity(veh)
    SetVehicleNumberPlateText(out, record.plate)
    Entity(out).state:set('vehicleid', record.id, true)
    Damage.made(out, record.props)
    -- The server can't seat a player in a car their client doesn't have yet (a kilometre away): each rider's
    -- client warps itself beside it and into its seat (client/garage.lua afterDriveOut).
    if PV then PV.taken(src, inst.owner, record, out) end
    if inst.cars[display] and inst.cars[display].pending then inst.cars[display] = nil end
    for _, r in ipairs(riders) do Instances.leave(r.src, 'drive') end
    local outNet = NetworkGetNetworkIdFromEntity(out)
    local at = { x = pos.x, y = pos.y, z = pos.z, h = heading }
    for _, r in ipairs(riders) do
        if r.src ~= src then TriggerClientEvent('pd_property:client:droveOut', r.src, outNet, inst.property, record.props, false, at, r.seat) end
    end
    return { ok = true, net = outNet, props = record.props, scene = scene, property = inst.property, at = at, seat = -1 }
end)

--- The owner traded an owned slot in for another property: the cars stay in the slot's display range;
--- those beyond the new property's room go (their MOVE_VEHICLES_BETWEEN_SLOTS: to other garages first),
--- else into vehicle storage (server/storage.lua).
function Garage.tradedIn(citizenid, slot, _oldProperty, newProperty)
    local s = rangeOf(slot)
    if not s then return end
    local keep = {}
    for _, d in ipairs(Garage.displays(newProperty, slot, false)) do keep[d] = true end
    for _, d in ipairs(Garage.displays(newProperty, slot, true)) do keep[d] = true end
    for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do
        if not keep[c.display] then
            local _, display = Storage.place(citizenid, Storage.isCycle(c.model, c.hash), slot)
            MySQL.query.await('UPDATE pd_property_vehicles SET display = ? WHERE vehicle_id = ?', { display, c.id })
        end
    end
end

--- The owner sold this slot: each car goes to a free spot in another garage, else into vehicle storage.
--- Returns how many moved and how many were stored.
function Garage.sold(citizenid, slot)
    local moved, stored = 0, 0
    for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do
        local _, display = Storage.place(citizenid, Storage.isCycle(c.model, c.hash), slot)
        MySQL.query.await('UPDATE pd_property_vehicles SET display = ? WHERE vehicle_id = ?', { display, c.id })
        if display then moved = moved + 1 else stored = stored + 1 end
    end
    return moved, stored
end

--- What a sale of this slot would do with its cars: { moved, stored } (nothing is changed).
function Garage.saleOutcome(citizenid, slot)
    local moved, stored, taken = 0, 0, {}
    for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do
        local _, display = Storage.place(citizenid, Storage.isCycle(c.model, c.hash), slot, taken)
        if display then moved = moved + 1 taken[display] = true else stored = stored + 1 end
    end
    return moved, stored
end

-- ---- driving in ---------------------------------------------------------------------------------------

-- A drive-in that didn't happen leaves the car faded and frozen 10 m under the street (FORCE_UNDERMAP_FOR_ENTRY,
-- state pdDriveInFrom = where it was). Whichever game controls it puts it back; the driver's own restore isn't
-- enough: a driver killed mid-scene lost control of it as they respawned and it stayed under (2026-12-07). So the
-- server asks the car's owner game until the car has stayed back by its mark for 2 s (control can move to a
-- passenger's game as it comes back, and that game's copy may still be under), then clears the mark.
local function bringBack(net)
    CreateThread(function()
        local t, back = GetGameTimer() + 20000, 0
        while GetGameTimer() < t do
            local veh = NetworkGetEntityFromNetworkId(net)
            if veh == 0 or not DoesEntityExist(veh) then return end
            local from = Entity(veh).state.pdDriveInFrom
            if not from then return end
            if #(GetEntityCoords(veh) - vector3(from.x, from.y, from.z)) < 3.0 then
                back = back + 1
                if back >= 4 then
                    Entity(veh).state:set('pdDriveInFrom', nil, true)
                    return
                end
            else
                back = 0
                local owner = NetworkGetEntityOwner(veh)
                if owner and owner > 0 then TriggerClientEvent('pd_property:client:restoreCar', owner, net) end
            end
            Wait(500)
        end
    end)
end

local pendingIn = {}    -- src -> { property, slot, display, vehicleId, net, props, model, at, citizenid, riders }

--- The players in a car other than `src`: { { src, seat } }.
local function playersIn(veh, src)
    local out = {}
    for seat = -1, 14 do
        local ped = GetPedInVehicleSeat(veh, seat)
        if ped ~= 0 then
            for _, sid in ipairs(GetPlayers()) do
                sid = tonumber(sid)
                if sid ~= src and GetPlayerPed(sid) == ped then out[#out + 1] = { src = sid, seat = seat } end
            end
        end
    end
    return out
end
local VEHICLE_CLASS_CYCLE = 13

--- Their MP_SAVE_VEHICLE_GET_EMPTY_DISPLAY_SLOT for one property: the first free car spot (bicycles: the
--- first free bracket). Cars that are out still hold their spot.
local function emptyDisplay(citizenid, slot, property, isCycle)
    local used = {}
    for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do used[c.display] = true end
    for _, d in ipairs(Garage.displays(property, slot, isCycle)) do
        if not used[d] then return d end
    end
end
Garage.emptyDisplay = emptyDisplay

-- Their model rules (the client checks them first, by class): no aircraft, boats, trains or emergency
-- vehicles. Checked here too, from the entity's type and qbx_core's category for the model.
local REFUSED_TYPES = { boat = true, heli = true, plane = true, train = true, submarine = true, trailer = true, blimp = true }
local REFUSED_CATEGORIES = { boats = true, helicopters = true, planes = true, trains = true, emergency = true }

-- qbx_core's lookups answer the whole table for an unknown key: only an entry with a model counts.
local function vehicleInfo(veh)
    local info = exports.qbx_core:GetVehiclesByHash(GetEntityModel(veh))
    return info and info.model and info or nil
end

--- Is it a bicycle (their bike brackets)? qbx_core's category where it knows the model, else the client's class.
local function cycleOf(veh, class)
    local info = vehicleInfo(veh)
    if info then return info.category == 'cycles' end
    return class == VEHICLE_CLASS_CYCLE
end

-- Their IS_VEHICLE_SUITABLE_FOR_PROPERTY, the parts that need the entity: the kind of vehicle, NPCs aboard,
-- another player's personal vehicle or saved car.
local function suitable(citizenid, veh)
    if REFUSED_TYPES[GetVehicleType(veh) or ''] then return false, 'MP_PROP_IVD_VEH' end
    if Garage.writtenOff and Garage.writtenOff(veh) then return false, 'MP_PROP_IVD_VEH' end
    local info = vehicleInfo(veh)
    if info and REFUSED_CATEGORIES[info.category] then return false, 'MP_PROP_IVD_VEH' end
    for seat = -1, 6 do
        local ped = GetPedInVehicleSeat(veh, seat)
        if ped ~= 0 and not IsPedAPlayer(ped) then return false, 'INV_VEH_GAR0' end
    end
    local pvOwner = Entity(veh).state.pdPV
    if pvOwner and pvOwner ~= citizenid then return false, 'MP_PROP_IVD_VEH' end
    local id = Entity(veh).state.vehicleid
    if id then
        local row = MySQL.single.await('SELECT citizenid FROM player_vehicles WHERE id = ?', { id })
        if row and row.citizenid ~= citizenid then return false, 'MP_PROP_IVD_VEH' end
    end
    return true
end

lib.callback.register('pd_property:driveIn', function(src, property, entrance, netId, props, class, version)
    property, entrance = tonumber(property), tonumber(entrance)
    if version ~= Prop.version then return { ok = false, reason = 'VERSION' } end
    local citizenid = Owned.citizenidOf(src)
    if not citizenid or not property then return { ok = false, reason = 'NOT_SAFE' } end
    local slot = Owned.slotOf(citizenid, property)
    if not slot then return { ok = false, reason = 'NOT_OWNER' } end
    if Instances.of(src) then return { ok = false, reason = 'INSIDE' } end
    local w = Player(src).state.pdWanted
    if type(w) == 'number' and w > 0 then return { ok = false, reason = 'WANTED' } end
    local veh = NetworkGetEntityFromNetworkId(netId)
    local ped = GetPlayerPed(src)
    if veh == 0 or not DoesEntityExist(veh) or GetPedInVehicleSeat(veh, -1) ~= ped then return { ok = false, reason = 'NOT_DRIVER' } end
    local ent = Prop.entrances(property)[(entrance or 0) + 1]
    if not ent or #(GetEntityCoords(veh) - Prop.vec(ent.ventrancemarkerloc)) > 25.0 then return { ok = false, reason = 'TOO_FAR' } end
    local ok, label = suitable(citizenid, veh)
    if not ok then return { ok = false, reason = 'UNSUITABLE', label = label } end
    -- The car's saved record (one of ours) keeps its spot when it already has one in this property.
    local id = Entity(veh).state.vehicleid
    local display
    if id then
        local row = MySQL.single.await('SELECT display FROM pd_property_vehicles WHERE vehicle_id = ?', { id })
        local s, e = rangeOf(slot)
        if row and row.display and row.display >= s and row.display < e then display = row.display end
    end
    display = display or emptyDisplay(citizenid, slot, property, cycleOf(veh, class))
    if not display then return { ok = false, reason = 'FULL' } end
    local riders = playersIn(veh, src)
    pendingIn[src] = { property = property, slot = slot, display = display, vehicleId = id, net = netId,
                       props = type(props) == 'table' and props or {}, model = GetEntityModel(veh), at = GetGameTimer(),
                       citizenid = citizenid, riders = riders }
    -- Every player in the car plays the drive-in on their own game too (theirs runs it per player in the car).
    for _, r in ipairs(riders) do TriggerClientEvent('pd_property:client:driveInScene', r.src, property, entrance, netId) end
    return { ok = true, display = display }
end)

local function modelName(hash)
    local info = exports.qbx_core:GetVehiclesByHash(hash)
    return info and info.model or nil
end

--- The car's wear, saved with it: health and dirt as the server sees them, broken windows and doors, burst
--- tyres and its dents, lights and bullet holes (pdDamage, server/damage.lua) from the driver's report
--- (whole numbers only). Returns `props`.
function Garage.wear(veh, props, reported)
    for k, v in pairs(Damage.health(veh)) do props[k] = v end
    local parts = Damage.cleanParts(reported)
    props.windows, props.doors, props.tyres = parts.windows, parts.doors, parts.tyres
    props.pdDamage = Damage.clean(type(reported) == 'table' and reported.pdDamage) or props.pdDamage
    return props
end

--- A street car's properties, to save when it becomes somebody's: the driver's report with its performance
--- parts only as far as pd_carmod sold them for this car (its streetProps), and the plate the server sees.
function Garage.streetProps(veh, reported)
    local ok, props = pcall(function() return exports.pd_carmod:streetProps(veh, reported) end)
    if not ok or type(props) ~= 'table' then
        -- pd_carmod isn't running: nothing was bought for it, so it is stock where it counts.
        props = {}
        for k, v in pairs(type(reported) == 'table' and reported or {}) do props[k] = v end
        for _, key in ipairs({ 'modEngine', 'modBrakes', 'modTransmission', 'modSuspension', 'modArmor', 'modNitrous' }) do
            props[key] = -1
        end
        props.modTurbo, props.model, props.pdBought = false, nil, {}
    end
    -- A car whose plate was taken off at LSC (pd_carmod, state pdNoPlate) is saved under its registration,
    -- still without its plate (pd_carmod blanks it again when it comes out).
    local st = Entity(veh).state
    props.plate = st.pdNoPlate and st.pdPlate or GetVehicleNumberPlateText(veh)
    props.pdNoPlate = st.pdNoPlate and true or nil
    return Garage.wear(veh, props, reported)
end

--- Save the car of a drive-in (`p`, pendingIn's entry) in its spot. Returns its player_vehicles id (or nil) and
--- the properties saved.
local function storeDrivenIn(p, citizenid, veh)
    local props
    local id = p.vehicleId
    if id then
        -- One of ours: its record holds every part (pd_carmod writes what is bought into it), so only the
        -- wear is taken from the car; a client's report can't add parts or change the plate.
        local row = MySQL.single.await('SELECT mods FROM player_vehicles WHERE id = ? AND citizenid = ?', { id, citizenid })
        if not row then return nil end
        local okDecode, saved = pcall(json.decode, row.mods or '{}')
        props = Garage.wear(veh, okDecode and type(saved) == 'table' and saved or {}, p.props)
        Damage.drop(id)
        MySQL.query.await('UPDATE player_vehicles SET mods = ?, state = 1, garage = ? WHERE id = ? AND citizenid = ?',
            { json.encode(props), 'pd_property', id, citizenid })
    else
        props = Garage.streetProps(veh, p.props)
        local name = modelName(p.model) or tostring(p.model)
        local okCreate, created = pcall(exports.qbx_vehicles.CreatePlayerVehicle, exports.qbx_vehicles,
            { model = name, citizenid = citizenid, garage = 'pd_property', props = props })
        if not okCreate or not created then
            props.plate = nil  -- that plate is saved for another car: a fresh one, as qbx does
            okCreate, created = pcall(exports.qbx_vehicles.CreatePlayerVehicle, exports.qbx_vehicles,
                { model = name, citizenid = citizenid, garage = 'pd_property', props = props })
        end
        if not okCreate or not created then return nil end
        id = created
        MySQL.query.await('UPDATE player_vehicles SET state = 1 WHERE id = ?', { id })
    end
    MySQL.query.await([[INSERT INTO pd_property_vehicles (vehicle_id, citizenid, display, flags) VALUES (?, ?, ?, 0)
        ON DUPLICATE KEY UPDATE display = VALUES(display), flags = flags & ~?]], { id, citizenid, p.display, Garage.FLAG_OUT })
    PV.stored(citizenid, id)
    return id, props
end

--- A car saved in its garage whose driver isn't going in with it: whoever sits in it out first (their games warp
--- them to the entrance), then it goes.
function Garage.storedAway(veh)
    local t = GetGameTimer() + 3000
    while DoesEntityExist(veh) and #playersIn(veh, nil) > 0 and GetGameTimer() < t do Wait(100) end
    if DoesEntityExist(veh) then DeleteEntity(veh) end
end

--- The drive-in scene is over: save the car in its spot, take the car's players inside. Ours: the car itself goes
--- in with them in it ("the real car" above); a car made from the record (the way before) only if its spot is taken
--- or the car is gone.
lib.callback.register('pd_property:arriveByCar', function(src)
    local p = pendingIn[src]
    pendingIn[src] = nil
    local function refuse(reason)
        if p then for _, r in ipairs(p.riders or {}) do TriggerClientEvent('pd_property:client:driveInAbort', r.src) end end
        if p then bringBack(p.net) end
        return { ok = false, reason = reason }
    end
    -- Their real scene can take 5 s of streaming, then 5 + 10 + 10 s of door and driving at most.
    if not p or GetGameTimer() - p.at > 45000 then return refuse('NOT_SAFE') end
    local citizenid = Owned.citizenidOf(src)
    local entry = citizenid and Owned.get(citizenid)[p.slot]
    if not entry or entry.property ~= p.property then return refuse('NOT_OWNER') end
    local veh = NetworkGetEntityFromNetworkId(p.net)
    if veh == 0 or not DoesEntityExist(veh) or GetPedInVehicleSeat(veh, -1) ~= GetPlayerPed(src) then return refuse('NOT_SAFE') end
    local inst = Instances.open(citizenid, p.slot, p.property, entry.variation)
    if not inst then return refuse('FULL') end
    inst.cars = inst.cars or {}
    local spot, spotHeading = spotOf(p.property, p.slot, p.display)
    local at = spot and { x = spot.x, y = spot.y, z = spot.z, h = spotHeading } or nil
    -- The spot is held while the record is written (its OUT flag goes): a guest walking into the garage meanwhile
    -- doesn't get the car made from its record as well.
    local real
    local function hold()
        inst.cars = inst.cars or {}
        real = spot ~= nil and not inst.cars[p.display]
        if real then inst.cars[p.display] = { pending = true, real = true } end
    end
    hold()
    local function release()
        if real and inst.cars[p.display] and inst.cars[p.display].pending then inst.cars[p.display] = nil end
        real = false
    end
    local id, saved = storeDrivenIn(p, citizenid, veh)
    if not id then
        release()
        if next(inst.members) == nil then Instances.closeFor(citizenid, p.slot, 'empty') end
        return refuse('NOT_SAFE')
    end
    -- Saving waited: the instance may have closed (its last guest left), the property gone, or the driver left the
    -- game. The car is in its garage either way.
    local now = Owned.get(citizenid)[p.slot]
    local there = GetPlayerName(src) ~= nil and now ~= nil and now.property == p.property
    if there and inst.closed then
        inst = Instances.open(citizenid, p.slot, p.property, now.variation)
        there = inst ~= nil
        if there then hold() end
    end
    if not there then
        if inst and not inst.closed then
            release()
            if next(inst.members) == nil then Instances.closeFor(citizenid, p.slot, 'empty') end
        end
        for _, r in ipairs(p.riders or {}) do TriggerClientEvent('pd_property:client:driveInAbort', r.src) end
        CreateThread(function() Garage.storedAway(veh) end)
        return { ok = false, reason = 'NOT_SAFE' }
    end
    if not DoesEntityExist(veh) then release() end
    -- Whoever is in it goes in with the car.
    local riders = DoesEntityExist(veh) and playersIn(veh, src) or {}
    table.insert(riders, 1, { src = src, seat = -1 })
    -- A player who was in the car at the start and got out meanwhile won't come in: their scene stops.
    for _, r in ipairs(p.riders or {}) do
        local still = false
        for _, rider in ipairs(riders) do if rider.src == r.src then still = true end end
        if not still then TriggerClientEvent('pd_property:client:driveInAbort', r.src) end
    end
    if real then
        -- One go, nothing in between: the car and every player in it into the bucket (moved alone, a seated
        -- player leaves the car behind; together, every game keeps its own copy of the car, the same entity with
        -- its dents and decals: tested 2026-12-07), then onto its spot. The game that controls it shows it again
        -- and parks it (client/garage.lua); the riders' games load the garage round it (Prop.carTo).
        SetEntityRoutingBucket(veh, inst.bucket)
        for _, r in ipairs(riders) do SetPlayerRoutingBucket(r.src, inst.bucket) end
        SetEntityCoords(veh, spot.x, spot.y, spot.z, false, false, false, false)
        SetEntityHeading(veh, spotHeading + 0.0)
        local st = Entity(veh).state
        st:set('pdDriveInFrom', nil, true)     -- it was under the street for the scene: not to be put back there
        st:set('pdPV', nil, true)              -- in its garage, no longer out (PV.stored)
        st:set('vehicleid', id, true)          -- a street car has its record now
        local holes = type(saved) == 'table' and type(saved.pdDamage) == 'table' and saved.pdDamage.holes
        st:set('pdHoles', type(holes) == 'table' and #holes > 0 and holes or nil, true)    -- a guest's game draws them
        st:set('pdGarageCar', { key = inst.key, display = p.display, owner = inst.owner, props = saved, real = true }, true)
        inst.cars[p.display] = { entity = veh, id = id, real = true }
        for _, r in ipairs(riders) do Instances.join(r.src, inst, 'garage', r.src ~= src) end
        local viewers = {}
        for _, r in ipairs(riders) do if inst.members[r.src] == 'garage' then viewers[r.src] = true end end
        inst.realCar = { display = p.display, viewers = viewers }
        local net = NetworkGetNetworkIdFromEntity(veh)
        for _, r in ipairs(riders) do
            if r.src ~= src then TriggerClientEvent('pd_property:client:droveIn', r.src, inst.property, net, at, r.seat, true) end
        end
        return { ok = true, key = inst.key, net = net, at = at, seat = -1, real = true }
    end
    -- The way before: the car deleted here and made in the garage from its record.
    if DoesEntityExist(veh) then DeleteEntity(veh) end
    local alreadyMade = inst.carsMade
    for _, r in ipairs(riders) do Instances.join(r.src, inst, 'garage', r.src ~= src) end
    if alreadyMade and not inst.cars[p.display] then
        for _, car in ipairs(Garage.vehiclesOf(citizenid, p.slot)) do
            if car.id == id then spawnOne(inst, car) end
        end
    end
    local t = GetGameTimer() + 8000
    while not (inst.cars[p.display] and inst.cars[p.display].entity) and GetGameTimer() < t do Wait(50) end
    local car = inst.cars[p.display]
    local net = car and car.entity and NetworkGetNetworkIdFromEntity(car.entity) or nil
    -- Each rider's client warps itself to the spot and into its seat (the server can't seat them in a car
    -- their client doesn't have yet).
    for _, r in ipairs(riders) do
        if r.src ~= src then TriggerClientEvent('pd_property:client:droveIn', r.src, inst.property, net, at, r.seat) end
    end
    return { ok = true, key = inst.key, net = net, at = at, seat = -1 }
end)

-- The driver's scene asks its garage door open or shut: the players near the building in the street see it move
-- (their door system is networked; FiveM's isn't). Only from a driver in a drive-in, for that property's building.
RegisterNetEvent('pd_property:server:garageDoor', function(building, open)
    local src = source
    local p = pendingIn[src]
    if not p or type(building) ~= 'number' or Prop.building(p.property) ~= building then return end
    local skip = { [src] = true }
    for _, r in ipairs(p.riders or {}) do skip[r.src] = true end
    local at = GetEntityCoords(GetPlayerPed(src))
    local bucket = GetPlayerRoutingBucket(src)
    for _, sid in ipairs(GetPlayers()) do
        sid = tonumber(sid)
        if not skip[sid] and GetPlayerRoutingBucket(sid) == bucket and #(GetEntityCoords(GetPlayerPed(sid)) - at) < 250.0 then
            TriggerClientEvent('pd_property:client:garageDoor', sid, building, open == true)
        end
    end
end)

-- The driver's game gave up the drive-in (they died mid-scene, or the scene couldn't start): the passengers' scenes stop.
RegisterNetEvent('pd_property:server:driveInAbort', function()
    local src = source
    local p = pendingIn[src]
    pendingIn[src] = nil
    if p then
        for _, r in ipairs(p.riders or {}) do TriggerClientEvent('pd_property:client:driveInAbort', r.src) end
        bringBack(p.net)
    end
end)

-- The driver left the game mid-scene: the car (faded out under the map by then) is saved in the garage it was going
-- into, as if it had arrived, and the passengers are put back at the entrance.
AddEventHandler('playerDropped', function()
    local src = source
    local p = pendingIn[src]
    pendingIn[src] = nil
    if not p then return end
    for _, r in ipairs(p.riders or {}) do TriggerClientEvent('pd_property:client:driveInAbort', r.src) end
    local veh = NetworkGetEntityFromNetworkId(p.net)
    if veh == 0 or not DoesEntityExist(veh) or not p.citizenid then return end
    CreateThread(function()
        if storeDrivenIn(p, p.citizenid, veh) then Garage.storedAway(veh) end
    end)
end)
