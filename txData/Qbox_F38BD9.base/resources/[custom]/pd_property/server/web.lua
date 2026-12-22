-- Buying a car on the websites (pd_phone's browser), as appInternet.sc's GTA Online purchase path does it
-- (UPDATE_VEHICLE_SITES_PAGE_CHANGE, DO_MP_VEHICLE_BUY):
--   * the vehicle is the one on the page the purchase came from (GET_VEHICLE_FROM_SITE_AND_PAGE_ID), in the
--     colour their site picked: the page's default (SET_VEHICLE_DEFAULT_COLOUR), then each button clicked on
--     it (PICK_VEHICLE_COLOUR_FROM_BUTTON_INT and the armour / country / livery pickers);
--   * their checks in order: the money (VSFR_NO_MONEY), a vehicle for a garage at all (aircraft, boats and big
--     vehicles go to Pegasus, which isn't here: VSFR_NOT_SAFE), hangar, facility and warehouse vehicles
--     (VSFR_NO_STORAGE); ours: with no garage that takes it (theirs needs the property in owned slot 0:
--     DOES_PLAYER_OWN_VEHICLE_STORAGE_FOR_VEHICLE_MODEL) it goes into vehicle storage (server/storage.lua);
--   * where it goes: with one garage that takes it, its first free spot (CHECK_ONLY_ONE_SUITABLE_PROPERTY);
--     otherwise, or when that garage is full, their replace menu (HANDLE_REPLACE_MP_SV_MENU: a property, then
--     a spot; a spot with a car in it replaces that car after their warning);
--   * the car is saved with the set-up their CONFIGURE_STRUCT_FOR_BUYABLE_VEHICLE gave (data/vehicles.json,
--     tools/property/build.py), the model's own extras with theirs on top, insured unless it is a bicycle
--     (INSURE_MP_SAVED_VEHICLE_PRIVATE); the money comes from the bank, then the wallet (their
--     NETWORK_CAN_SPEND_MONEY(price, fromBank, fromBankAndWallet)).
-- Everything is worked out here from the site, page and clicks the client reports; the client only shows the
-- menus and reports which spot was picked.

local data = json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/vehicles.json') or '{}') or {}
local COOLDOWN_MS = 2000
local lastBuy = {}

local function contains(list, value)
    for _, v in ipairs(list or {}) do if v == value then return true end end
    return false
end

--- The vehicle a purchase is for and what their purchase path makes of it: v (the site's entry), buy (model,
--- price, props...), or nil.
local function vehicleOf(site, from, clicks)
    local s = data.sites and data.sites[tostring(site)]
    if not s then return nil end
    local name = s.pages[tostring(from)]
    local v = name and s.vehicles[name]
    if not v then return nil end
    local colour, armour = v.default[1], v.default[2]
    if v.picking and type(clicks) == 'table' then
        for i = 1, math.min(#clicks, 64) do
            local p = v.picks[tostring(math.floor(tonumber(clicks[i]) or -1))]
            if p then colour, armour = p[1], p[2] end
        end
    end
    local buy = v.buys[('%d:%d'):format(colour, armour and 1 or 0)]
        or v.buys[('%d:%d'):format(v.default[1], v.default[2] and 1 or 0)]
    return v, buy, name
end

local function money(src)
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return 0, 0, nil end
    return player.PlayerData.money.cash or 0, player.PlayerData.money.bank or 0, player
end

--- The owned slots whose garage could take this vehicle, in their order (their REPEAT MAX_OWNED_PROPERTIES).
local function garagesFor(citizenid, buy)
    local list = Owned.get(citizenid)
    local out = {}
    for _, slot in ipairs(Prop.APT_SLOTS) do
        local entry = list[slot]
        if entry and Garage.capacity(entry.property) > 0 and #Garage.displays(entry.property, slot, buy.cycle) > 0 then
            out[#out + 1] = { slot = slot, property = entry.property }
        end
    end
    return out
end

--- What a purchase can't get past before the menus (their order), or nil. Ours: with no garage that can
--- take it (their owned slot 0 rule is gone, as slots can be sold), it isn't refused: it goes into vehicle
--- storage (server/storage.lua).
local function refusal(src, _citizenid, buy)
    local cash, bank = money(src)
    if buy.price < 0 then return 'NOT_SAFE' end      -- their -1 / -3: not for sale (only in season)
    if buy.price > cash + bank then return 'NO_MONEY' end
    if buy.refuse == 'pegasus' then return 'NOT_SAFE' end
    if buy.refuse == 'storage' then return 'NO_STORAGE' end
end

--- The spots of one garage as their replace menu lists them: { display, id, hash, flags } (id nil = empty).
local function spotsOf(citizenid, slot, property, cycle)
    local cars = {}
    for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do cars[c.display] = c end
    local out = {}
    for _, d in ipairs(Garage.displays(property, slot, cycle)) do
        local c = cars[d]
        out[#out + 1] = { display = d, id = c and c.id, hash = c and c.hash, flags = c and c.flags }
    end
    return out
end

--- Step 1: what the browser's purchase is, and where it can go. { ok, label, price, model, auto = {slot,
--- display} | nil, garages = { { slot, property, empty, spots } } } or { ok = false, reason }.
lib.callback.register('pd_property:vehicleOffer', function(src, site, from, clicks)
    local citizenid = Owned.citizenidOf(src)
    local v, buy = vehicleOf(site, tonumber(from), clicks)
    if not citizenid or not buy then return { ok = false, reason = 'NOT_SAFE' } end
    local why = refusal(src, citizenid, buy)
    if why then return { ok = false, reason = why } end
    local garages = {}
    for _, g in ipairs(garagesFor(citizenid, buy)) do
        garages[#garages + 1] = { slot = g.slot, property = g.property,
                                  empty = Garage.emptyDisplay(citizenid, g.slot, g.property, buy.cycle),
                                  spots = spotsOf(citizenid, g.slot, g.property, buy.cycle) }
    end
    -- CHECK_ONLY_ONE_SUITABLE_PROPERTY: with one garage that can take it, it goes there if there's room
    -- (theirs: the property in owned slot 0, the only one owned).
    local auto
    if #garages == 1 and garages[1].empty then
        auto = { slot = garages[1].slot, display = garages[1].empty }
    end
    return { ok = true, label = v.label, price = buy.price, model = buy.model, cycle = buy.cycle,
             auto = auto, garages = garages, storage = #garages == 0 or nil, version = data.version }
end)

--- A car their purchase replaces (the spot's old car): out of the world if it's out, then deleted with its
--- record (their MP_SAVE_VEHICLE_STORE_CAR_DETAILS_IN_SLOT overwrites the saved car).
local function scrap(citizenid, id)
    local pv = PV.of(citizenid)
    if pv and pv.id == id then
        if DoesEntityExist(pv.entity) then DeleteEntity(pv.entity) end
        PV.forget(citizenid)
    end
    Garage.removeParked(id)
    Impound.drop(citizenid, id)
    MySQL.query.await('DELETE FROM player_vehicles WHERE id = ? AND citizenid = ?', { id, citizenid })
end

--- Step 2: the purchase into the chosen spot (display) of the chosen owned slot. extras: the model's own
--- extras as the client's look at a fresh car found them ({ ["1"] = true, ... }); theirs go on top.
--- Returns { ok, success = their success page, label, property } or { ok = false, reason }.
lib.callback.register('pd_property:vehicleBuy', function(src, site, from, clicks, slot, display, extras, version)
    if version ~= data.version then return { ok = false, reason = 'NOT_SAFE' } end
    local now = GetGameTimer()
    if lastBuy[src] and now - lastBuy[src] < COOLDOWN_MS then return { ok = false, reason = 'NOT_SAFE' } end
    lastBuy[src] = now
    local citizenid = Owned.citizenidOf(src)
    local v, buy = vehicleOf(site, tonumber(from), clicks)
    if not citizenid or not buy then return { ok = false, reason = 'NOT_SAFE' } end
    local why = refusal(src, citizenid, buy)
    if why then return { ok = false, reason = why } end
    local toStorage = slot == 'storage'
    local entry, replaced
    if toStorage then
        -- Only when no garage of theirs can take it (else their replace menu decides).
        if #garagesFor(citizenid, buy) > 0 then return { ok = false, reason = 'NOT_SAFE' } end
        slot, display = nil, nil
    else
        slot, display = tonumber(slot), tonumber(display)
        entry = slot and Owned.get(citizenid)[slot]
        if not entry or not display then return { ok = false, reason = 'NOT_SAFE' } end
        local okGarage = false
        for _, g in ipairs(garagesFor(citizenid, buy)) do if g.slot == slot then okGarage = true end end
        if not okGarage or not contains(Garage.displays(entry.property, slot, buy.cycle), display) then
            return { ok = false, reason = 'NOT_SAFE' }
        end
        for _, c in ipairs(Garage.vehiclesOf(citizenid, slot)) do
            if c.display == display then replaced = c.id end
        end
        if replaced and Instances.anyoneIn(citizenid, slot) then return { ok = false, reason = 'NOT_SAFE' } end
    end

    -- The money: bank first, then the wallet.
    local cash, bank, player = money(src)
    if buy.price > cash + bank then return { ok = false, reason = 'NO_MONEY' } end
    local fromBank = math.min(buy.price, bank)
    local fromCash = buy.price - fromBank
    if fromBank > 0 and not player.Functions.RemoveMoney('bank', fromBank, 'pd-property-website-vehicle') then
        return { ok = false, reason = 'NO_MONEY' }
    end
    if fromCash > 0 and not player.Functions.RemoveMoney('cash', fromCash, 'pd-property-website-vehicle') then
        if fromBank > 0 then player.Functions.AddMoney('bank', fromBank, 'pd-property-refund') end
        return { ok = false, reason = 'NO_MONEY' }
    end
    local function refund(reason)
        if fromBank > 0 then player.Functions.AddMoney('bank', fromBank, 'pd-property-refund') end
        if fromCash > 0 then player.Functions.AddMoney('cash', fromCash, 'pd-property-refund') end
        return { ok = false, reason = reason }
    end

    -- The car: the model's extras (as the client found them on a fresh one), theirs on top, their set-up.
    local props = {}
    for k, val in pairs(buy.props) do props[k] = val end
    props.extras = {}
    if type(extras) == 'table' then
        for n = 1, 12 do
            local on = extras[tostring(n)]
            if on ~= nil then props.extras[tostring(n)] = on and 0 or 1 end   -- ox_lib: 0 = on
        end
    end
    for n, on in pairs(buy.extras or {}) do props.extras[tostring(n)] = on and 0 or 1 end
    local okCreate, id = pcall(exports.qbx_vehicles.CreatePlayerVehicle, exports.qbx_vehicles,
        { model = buy.model, citizenid = citizenid, garage = 'pd_property', props = props })
    if not okCreate or not id then
        print(('^1[pd_property] website vehicle not saved for %s: %s^7'):format(citizenid, tostring(id)))
        return refund('NOT_SAFE')
    end
    -- Saved with no spot first, then the old car goes and it takes the spot: until it is saved the old one is safe,
    -- and if the spot can't be had after all it waits in vehicle storage.
    local flags = buy.cycle and 0 or Garage.FLAG_INSURED
    local okSaved, err = pcall(function()
        MySQL.query.await('UPDATE player_vehicles SET state = 1 WHERE id = ?', { id })
        MySQL.query.await([[INSERT INTO pd_property_vehicles (vehicle_id, citizenid, display, flags, price) VALUES (?, ?, NULL, ?, ?)
            ON DUPLICATE KEY UPDATE display = NULL, flags = VALUES(flags), price = VALUES(price)]],
            { id, citizenid, flags, buy.price })
    end)
    if not okSaved then
        print(('^1[pd_property] website vehicle not saved for %s: %s^7'):format(citizenid, tostring(err)))
        pcall(MySQL.query.await, 'DELETE FROM player_vehicles WHERE id = ?', { id })
        return refund('NOT_SAFE')
    end
    if display then
        local okSpot, spotErr = pcall(function()
            if replaced then scrap(citizenid, replaced) end
            MySQL.query.await('UPDATE pd_property_vehicles SET display = ? WHERE vehicle_id = ?', { display, id })
        end)
        if not okSpot then
            print(('^3[pd_property] %s bought %s: no spot, kept in storage: %s^7'):format(citizenid, buy.model, tostring(spotErr)))
            toStorage, display, slot = true, nil, nil
        end
    end
    TriggerClientEvent('pd_property:client:contactsChanged', src)     -- insured: Mors Mutual in the phone
    -- Someone already in that garage sees it on its spot.
    if slot then
        for _, inst in pairs(Instances.all and Instances.all() or {}) do
            if inst.owner == citizenid and inst.slot == slot and inst.carsMade then Garage.spawnFor(inst, true) end
        end
    end
    return { ok = true, success = v.success, label = v.label, property = entry and entry.property, display = display,
             replaced = replaced ~= nil, stored = toStorage or nil, picture = data.sites[tostring(site)].picture }
end)

AddEventHandler('playerDropped', function() lastBuy[source] = nil end)
