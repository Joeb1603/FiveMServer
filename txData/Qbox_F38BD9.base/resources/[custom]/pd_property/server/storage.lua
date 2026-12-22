-- Vehicle storage (ours, not Online's): a place nobody can go to, for saved cars that have no garage spot.
-- A saved car is in storage when its pd_property_vehicles row has no display slot (display IS NULL):
--   * a car bought on a website when you own no garage that can take it (server/web.lua);
--   * a car that didn't fit in your other garages when its garage was sold (Owned.sell) or traded in for a
--     smaller one (Garage.tradedIn).
-- Stored cars can't be used (the Mechanic and Mors Mutual only list garages). Whenever a garage spot is free
-- they move in by themselves (Storage.fill: after buying a property, a sale, a trade-in, an LSC sale, and on
-- loading in). The Interaction Menu lists them, swaps one with a garage car, or sells one at LSC's value.

Storage = {}

local function citizenidOf(src) return Owned.citizenidOf(src) end

-- qbx_core's lookups answer the whole table for an unknown key: only an entry with a model counts.
local function isCycle(model, hash)
    local info = hash and hash ~= 0 and exports.qbx_core:GetVehiclesByHash(hash)
    if not (info and info.model) and model then info = exports.qbx_core:GetVehiclesByName(model:lower()) end
    return info ~= nil and info.model ~= nil and info.category == 'cycles'
end
Storage.isCycle = isCycle

--- Every stored car of a character: { { id, model, hash, plate, props, flags, price, cycle }, ... }.
function Storage.rows(citizenid)
    local rows = MySQL.query.await([[SELECT pv.id, pv.vehicle, pv.hash, pv.plate, pv.mods, v.flags, v.price
        FROM pd_property_vehicles v JOIN player_vehicles pv ON pv.id = v.vehicle_id
        WHERE v.citizenid = ? AND v.display IS NULL ORDER BY pv.id]], { citizenid }) or {}
    local out = {}
    for _, r in ipairs(rows) do
        local ok, props = pcall(json.decode, r.mods or '{}')
        local hash = tonumber(r.hash) or 0
        out[#out + 1] = { id = r.id, model = r.vehicle, hash = hash, plate = r.plate, props = ok and props or {},
                          flags = r.flags or 0, price = r.price, cycle = isCycle(r.vehicle, hash) }
    end
    return out
end

--- What the menu lists: the stored cars that aren't out in the world as the personal vehicle.
function Storage.list(citizenid)
    local pv = PV and PV.of(citizenid)
    local out = {}
    for _, c in ipairs(Storage.rows(citizenid)) do
        if not (pv and pv.id == c.id) then out[#out + 1] = c end
    end
    return out
end

--- The first free spot in any owned garage that can take the car, in their owned-slot order, skipping
--- `exceptSlot` (the garage being sold). Returns slot, display or nil.
function Storage.place(citizenid, cycle, exceptSlot, taken)
    local list = Owned.get(citizenid)
    for _, slot in ipairs(Prop.APT_SLOTS) do
        local entry = list[slot]
        if entry and slot ~= exceptSlot and Garage.capacity(entry.property) > 0 then
            local used = {}
            for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do used[c.display] = true end
            for d in pairs(taken or {}) do used[d] = true end
            for _, d in ipairs(Garage.displays(entry.property, slot, cycle)) do
                if not used[d] then return slot, d end
            end
        end
    end
end

--- A stored car that isn't there to sell or move: destroyed (Mors Mutual first) or in the police impound.
function Storage.awayWhy(car)
    if Garage.has(car.flags, Garage.FLAG_DESTROYED) then return 'DESTROYED' end
    if Garage.has(car.flags, Garage.FLAG_IMPOUNDED) then return 'IMPOUNDED' end
end

local function setDisplay(id, display)
    MySQL.query.await('UPDATE pd_property_vehicles SET display = ? WHERE vehicle_id = ?', { display, id })
end

--- Anyone in that garage sees cars that just moved in.
local function respawn(citizenid, slot)
    for _, inst in pairs(Instances.all and Instances.all() or {}) do
        if inst.owner == citizenid and inst.slot == slot and inst.carsMade then Garage.spawnFor(inst, true) end
    end
end

--- Move every stored car into a free spot, if there is one. Returns how many moved; tells the player.
function Storage.fill(citizenid, src)
    local moved, slots = 0, {}
    for _, c in ipairs(Storage.rows(citizenid)) do
        local slot, display = Storage.place(citizenid, c.cycle)
        if slot then
            setDisplay(c.id, display)
            moved = moved + 1
            slots[slot] = true
        end
    end
    for slot in pairs(slots) do respawn(citizenid, slot) end
    if moved > 0 and src then
        TriggerClientEvent('pd_property:client:storageMoved', src, moved)
    end
    return moved
end

--- The menu's list: name data for each car, its sale value (and why it can't be sold right now), and the
--- garages it could go to.
lib.callback.register('pd_property:storage', function(src)
    local citizenid = citizenidOf(src)
    if not citizenid then return nil end
    local player = exports.qbx_core:GetPlayer(src)
    local cars = {}
    for _, c in ipairs(Storage.list(citizenid)) do
        cars[#cars + 1] = { id = c.id, model = c.model, hash = c.hash, plate = c.plate, cycle = c.cycle,
                            value = LSC and LSC.recordValue(c) or 0,
                            blocked = Storage.awayWhy(c) or LSC and player and LSC.saleBlocked(player, c) or nil }
    end
    local garages = {}
    local list = Owned.get(citizenid)
    for _, slot in ipairs(Prop.APT_SLOTS) do
        local entry = list[slot]
        if entry and Garage.capacity(entry.property) > 0 then
            local spots, byDisplay = {}, {}
            for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do byDisplay[c.display] = c end
            local carSpots, cycleSpots = Garage.displays(entry.property, slot, false), Garage.displays(entry.property, slot, true)
            for _, group in ipairs({ { carSpots, false }, { cycleSpots, true } }) do
                for _, d in ipairs(group[1]) do
                    local c = byDisplay[d]
                    spots[#spots + 1] = { display = d, cycle = group[2], id = c and c.id, model = c and c.model,
                                          hash = c and c.hash, plate = c and c.plate,
                                          out = c and (Garage.has(c.flags, Garage.FLAG_OUT) or Garage.has(c.flags, Garage.FLAG_IMPOUNDED)) or nil }
                end
            end
            garages[#garages + 1] = { slot = slot, property = entry.property, spots = spots,
                                      busy = Instances.anyoneIn(citizenid, slot) }
        end
    end
    return { cars = cars, garages = garages }
end)

local function storedCar(citizenid, id)
    for _, c in ipairs(Storage.list(citizenid)) do
        if c.id == id then return c end
    end
end

--- The stored car takes a garage spot; a car already there goes into storage (swapped).
lib.callback.register('pd_property:storageSwap', function(src, id, slot, display)
    local citizenid = citizenidOf(src)
    id, slot, display = tonumber(id), tonumber(slot), tonumber(display)
    if not citizenid or not id or not slot or not display then return false, 'NOT_SAFE' end
    local car = storedCar(citizenid, id)
    local entry = Owned.get(citizenid)[slot]
    if not car or not entry then return false, 'NOT_SAFE' end
    if Storage.awayWhy(car) then return false, Storage.awayWhy(car) end
    local ok = false
    for _, d in ipairs(Garage.displays(entry.property, slot, car.cycle)) do if d == display then ok = true end end
    if not ok then return false, 'WRONG_SPOT' end
    if Instances.anyoneIn(citizenid, slot) then return false, 'OCCUPIED' end
    local other
    for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do
        if c.display == display then other = c end
    end
    if other and (Garage.has(other.flags, Garage.FLAG_OUT) or Garage.has(other.flags, Garage.FLAG_IMPOUNDED)) then
        return false, 'OUT'
    end
    if other then setDisplay(other.id, nil) end
    setDisplay(car.id, display)
    return true
end)

--- Sell a stored car at LSC's value (their GET_CARMOD_SELL_VALUE for a car of yours): the money to the bank.
--- A car that wasn't bought on a website goes by LSC's once-every-48-minutes rule (LSC.saleBlocked).
lib.callback.register('pd_property:storageSell', function(src, id)
    local citizenid = citizenidOf(src)
    id = tonumber(id)
    local car = citizenid and id and storedCar(citizenid, id)
    if not car or not LSC then return false, 'NOT_SAFE' end
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return false, 'NOT_SAFE' end
    local blocked = Storage.awayWhy(car) or LSC.saleBlocked(player, car)
    if blocked then return false, blocked end
    local value = LSC.recordValue(car)
    local undo = LSC.noteSale(player, car)
    local deleted = MySQL.update.await('DELETE FROM player_vehicles WHERE id = ? AND citizenid = ?', { id, citizenid })
    if not deleted or deleted < 1 then
        undo()
        return false, 'NOT_SAFE'
    end
    if value > 0 then player.Functions.AddMoney('bank', value, 'pd-property-storage-sale') end
    return true, value
end)

RegisterNetEvent('QBCore:Server:OnPlayerLoaded', function()
    local src = source
    local citizenid = citizenidOf(src)
    if not citizenid then return end
    CreateThread(function()
        DB.wait()
        Storage.fill(citizenid, src)
    end)
end)
