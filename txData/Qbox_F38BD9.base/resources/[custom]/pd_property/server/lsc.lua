-- Los Santos Customs' GTA Online pages (carmod_shop_core.sch DO_STAGE_LOSS_THEFT, DO_STAGE_SELL), for
-- pd_carmod's menu:
--   * Loss/Theft Prevention: the Tracker ($2,000 for every car: their GET_CARMOD_MENU_OPTION_COST(CMM_INSURANCE, 0)
--     in Online) makes a street car your saved car (MP_SAVE_VEHICLE_PUT_VEH_INTO_GARAGE: it gets a spot in
--     your garages and you drive it away as your personal vehicle); Full Coverage (GET_VEHICLE_VALUE's
--     iInsurance) insures your own car, locked until the tracker is on (CMOD_NOTRACK);
--   * Sell (GET_CARMOD_SELL_VALUE): a car bought on a website for 60% of what you paid
--     (fpurchasedcarsalemodifier), any other car for its iSellValue; plus its fitted parts at half their price
--     (pd_carmod's partsValue); a car worth under $50 that isn't yours can't be sold; a car that wasn't bought
--     on a website only once every 48 minutes (2880 s / imaxnumberstolenvehiclessolddaily = 1: CMOD_NOSELL3).
--     The money goes to the bank; the car is gone (and so is its record when it was yours).

local values = (json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/values.json') or '{}') or {}).models or {}
local TRACKER_COST = 2000
local CAR_SALE_MODIFIER = 0.6          -- fpurchasedcarsalemodifier
local MIN_SELL = 50
local STOLEN_SALE_GAP = 2880           -- seconds between sales of cars not bought on a website

local has = Garage.has

local function citizen(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player, player and player.PlayerData.citizenid
end

--- The car the player is in at LSC (pd_carmod's visit), by net id, with the player its driver. Not a written-off
--- personal vehicle (services.lua).
local function carOf(src, net)
    local veh = NetworkGetEntityFromNetworkId(tonumber(net) or 0)
    if veh == 0 or not DoesEntityExist(veh) or Garage.writtenOff(veh) then return nil end
    if GetPedInVehicleSeat(veh, -1) ~= GetPlayerPed(src) then return nil end
    if not exports.pd_carmod:inVisit(src, net) then return nil end
    return veh
end

--- Its saved record when it is one of this character's cars: { id, flags, price, props, model }.
local function recordOf(veh, citizenid)
    local id = Entity(veh).state.vehicleid
    if not id then return nil end
    local row = MySQL.single.await([[SELECT pv.id, pv.citizenid, pv.vehicle, pv.mods, v.flags, v.price
        FROM player_vehicles pv LEFT JOIN pd_property_vehicles v ON v.vehicle_id = pv.id WHERE pv.id = ?]], { id })
    if not row or row.citizenid ~= citizenid then return nil end
    local ok, props = pcall(json.decode, row.mods or '{}')
    return { id = row.id, flags = row.flags or 0, price = row.price, props = ok and props or {}, model = row.vehicle }
end

local function modelOf(veh, record)
    if record and record.model then return record.model:lower() end
    local info = exports.qbx_core:GetVehiclesByHash(GetEntityModel(veh))
    return info and info.model and info.model:lower() or ''
end

--- The parts a saved car's sale counts: all of them for a car bought on a website (they came with it or were bought
--- for it here); for a car saved off the street, only those bought for it (its pdBought list: the rest is the
--- client's report of how it looked); a car saved before that list existed, all of them.
local function partsBasis(record)
    local props = record.props or {}
    if record.price or type(props.pdBought) ~= 'table' then return props end
    return props.pdBought
end

--- What LSC pays: the car, plus its fitted parts at half pd_carmod's prices. A street car's parts are only the
--- ones pd_carmod sold for it (its streetParts), not whatever the client reports.
local function sellValue(veh, record)
    local model = modelOf(veh, record)
    local v = values[model]
    local car
    if record and record.price then
        car = math.floor(record.price * CAR_SALE_MODIFIER)
    else
        car = v and v.sell or 0
    end
    local bought = record and partsBasis(record)
    if not bought then
        local ok, parts = pcall(function() return exports.pd_carmod:streetParts(veh) end)
        bought = ok and type(parts) == 'table' and parts or {}
    end
    local parts = exports.pd_carmod:partsValue(model, bought)
    return math.max(0, car + parts)
end

--- The same value for a saved car from its record alone (vehicle storage's Sell): { model, props, price }.
LSC = {}
function LSC.recordValue(record)
    local model = (record.model or ''):lower()
    local v = values[model]
    local car = record.price and math.floor(record.price * CAR_SALE_MODIFIER) or (v and v.sell or 0)
    local ok, parts = pcall(exports.pd_carmod.partsValue, exports.pd_carmod, model, partsBasis(record))
    return math.max(0, car + (ok and parts or 0))
end

local function lastSale(player)
    return player.PlayerData.metadata and player.PlayerData.metadata.pd_last_car_sale or 0
end

--- Their CMOD_NOSELL3: a car that wasn't bought on a website sells once every 48 minutes, here or from
--- vehicle storage (one clock for both). Returns the label, or nil when it may be sold.
function LSC.saleBlocked(player, record)
    if record and record.price then return nil end
    if os.time() - lastSale(player) < STOLEN_SALE_GAP then return 'CMOD_NOSELL3' end
end

--- Starts that clock for a sale about to happen (before anything can yield, so two sales at once can't both
--- pass the check). Returns a function that puts it back if the sale then fails.
function LSC.noteSale(player, record)
    if record and record.price then return function() end end
    local before = lastSale(player)
    player.Functions.SetMetaData('pd_last_car_sale', os.time())
    return function() player.Functions.SetMetaData('pd_last_car_sale', before) end
end

--- What the two pages show for this car.
lib.callback.register('pd_property:lscState', function(src, net)   -- the client still sends its report of the car: not used (sellValue)
    local player, citizenid = citizen(src)
    local veh = player and carOf(src, net)
    if not veh then return nil end
    local record = recordOf(veh, citizenid)
    local model = modelOf(veh, record)
    local v = values[model]
    local sell = sellValue(veh, record)
    local sellBlocked
    if not record and sell < MIN_SELL then
        sellBlocked = 'CMOD_NOSELL5'
    else
        sellBlocked = LSC.saleBlocked(player, record)
    end
    return {
        tracker = { price = TRACKER_COST, fitted = record ~= nil },
        insurance = { price = v and v.insurance or 0, fitted = record ~= nil and has(record.flags, Garage.FLAG_INSURED),
                      locked = record == nil },
        sell = { price = sell, blocked = sellBlocked },
        cash = player.PlayerData.money.cash, bank = player.PlayerData.money.bank,
    }
end)

--- Takes the money: true, and what gives it back should the work not be saved.
local function charge(player, amount)
    local cash, bank = player.PlayerData.money.cash or 0, player.PlayerData.money.bank or 0
    if amount > cash + bank then return false end
    local fromCash = math.min(amount, cash)
    if fromCash > 0 and not player.Functions.RemoveMoney('cash', fromCash, 'pd-property-lsc') then return false end
    if amount - fromCash > 0 and not player.Functions.RemoveMoney('bank', amount - fromCash, 'pd-property-lsc') then
        if fromCash > 0 then player.Functions.AddMoney('cash', fromCash, 'pd-property-refund') end
        return false
    end
    return true, function()
        if fromCash > 0 then player.Functions.AddMoney('cash', fromCash, 'pd-property-refund') end
        if amount - fromCash > 0 then player.Functions.AddMoney('bank', amount - fromCash, 'pd-property-refund') end
    end
end

--- The Tracker: the street car becomes a saved car of yours, in the first free spot of your garages.
lib.callback.register('pd_property:lscTracker', function(src, net, props)
    local player, citizenid = citizen(src)
    local veh = player and carOf(src, net)
    if not veh then return { ok = false, label = 'CMOD_INVALID' } end
    if recordOf(veh, citizenid) then return { ok = false, label = 'CMOD_HAVE_F' } end
    if Entity(veh).state.vehicleid or Entity(veh).state.pdPV then return { ok = false, label = 'CMOD_INVALID' } end
    local model = modelOf(veh, nil)
    local list = Owned.get(citizenid)
    if model == '' then return { ok = false, label = 'CMOD_INVALID' } end
    local display, garage
    for _, s in ipairs(Prop.APT_SLOTS) do
        local entry = list[s]
        if entry and Garage.capacity(entry.property) > 0 then garage = true end
        if entry and not display then
            local d = Garage.emptyDisplay(citizenid, s, entry.property, false)
            if d then display = d end
        end
    end
    if not garage then return { ok = false, label = 'CMOD_NOGAR' } end
    if not display then return { ok = false, label = 'CMOD_FULLGAR' } end
    local paid, giveBack = charge(player, TRACKER_COST)
    if not paid then return { ok = false, label = 'CMOD_AFF' } end
    props = Garage.streetProps(veh, props)
    local okCreate, id = pcall(exports.qbx_vehicles.CreatePlayerVehicle, exports.qbx_vehicles,
        { model = model, citizenid = citizenid, garage = 'pd_property', props = props })
    if not okCreate or not id then
        props.plate = nil
        okCreate, id = pcall(exports.qbx_vehicles.CreatePlayerVehicle, exports.qbx_vehicles,
            { model = model, citizenid = citizenid, garage = 'pd_property', props = props })
    end
    if not okCreate or not id then
        giveBack()
        return { ok = false, label = 'CMOD_INVALID' }
    end
    local okSaved, err = pcall(MySQL.query.await, 'INSERT INTO pd_property_vehicles (vehicle_id, citizenid, display, flags) VALUES (?, ?, ?, 0)',
        { id, citizenid, display })
    if not okSaved then
        print(('^1[pd_property] tracker not saved for %s: %s^7'):format(citizenid, tostring(err)))
        pcall(MySQL.query.await, 'DELETE FROM player_vehicles WHERE id = ?', { id })
        giveBack()
        return { ok = false, label = 'CMOD_INVALID' }
    end
    Entity(veh).state:set('vehicleid', id, true)
    PV.taken(src, citizenid, { id = id }, veh)
    exports.pd_carmod:markOwned(src, id)
    return { ok = true, label = 'CMOD_BUY' }
end)

--- Full Coverage on your own car.
lib.callback.register('pd_property:lscInsure', function(src, net)
    local player, citizenid = citizen(src)
    local veh = player and carOf(src, net)
    local record = veh and recordOf(veh, citizenid)
    if not record then return { ok = false, label = 'CMOD_NOTRACK' } end
    if has(record.flags, Garage.FLAG_INSURED) then return { ok = false, label = 'CMOD_HAVE_I' } end
    local v = values[modelOf(veh, record)]
    local paid, giveBack = charge(player, v and v.insurance or 0)
    if not paid then return { ok = false, label = 'CMOD_AFF' } end
    local okSaved, err = pcall(MySQL.query.await, 'UPDATE pd_property_vehicles SET flags = flags | ? WHERE vehicle_id = ?',
        { Garage.FLAG_INSURED, record.id })
    if not okSaved then
        print(('^1[pd_property] insurance not saved for %s: %s^7'):format(citizenid, tostring(err)))
        giveBack()
        return { ok = false, label = 'CMOD_INVALID' }
    end
    TriggerClientEvent('pd_property:client:contactsChanged', src)     -- Mors Mutual in the phone
    return { ok = true, label = 'CMOD_BUY' }
end)

--- Sell: the car is gone, the money in the bank.
lib.callback.register('pd_property:lscSell', function(src, net)
    local player, citizenid = citizen(src)
    local veh = player and carOf(src, net)
    if not veh then return { ok = false, label = 'CMOD_INVALID' } end
    local record = recordOf(veh, citizenid)
    if not record and (Entity(veh).state.vehicleid or Entity(veh).state.pdPV) then return { ok = false, label = 'CMOD_NOSELL5' } end
    local value = sellValue(veh, record)
    if not record and value < MIN_SELL then return { ok = false, label = 'CMOD_NOSELL5' } end
    local blocked = LSC.saleBlocked(player, record)
    if blocked then return { ok = false, label = blocked } end
    local undo = LSC.noteSale(player, record)
    if record then
        local deleted = MySQL.update.await('DELETE FROM player_vehicles WHERE id = ? AND citizenid = ?', { record.id, citizenid })
        if not deleted or deleted < 1 then
            undo()
            return { ok = false, label = 'CMOD_INVALID' }
        end
        if PV.of(citizenid) and PV.of(citizenid).id == record.id then PV.forget(citizenid) end
    end
    if not DoesEntityExist(veh) then
        undo()
        return { ok = false, label = 'CMOD_INVALID' }
    end
    DeleteEntity(veh)
    if value > 0 then player.Functions.AddMoney('bank', value, 'pd-property-lsc-sale') end
    -- A garage spot may have come free: stored cars move in.
    if record and Storage then Storage.fill(citizenid, src) end
    return { ok = true, label = 'CMOD_SEL', value = value }
end)
