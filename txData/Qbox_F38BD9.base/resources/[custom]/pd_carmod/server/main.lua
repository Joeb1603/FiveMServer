-- Shop sessions and purchases. Everything that touches money or the database is checked here: the
-- client only sends a shop id, the car's network id, and which row of which page it wants (with the
-- price it showed). The price and what the row does to the car always come from this side's copy of
-- the data (data/menus.tsv), and only pages that car's own menu reaches are accepted.
--
-- Saving: a car the character owns (qbx player_vehicles) gets the bought part written into its saved
-- properties right here, field by field (never the whole table a client sends). A street car keeps
-- its parts as long as it exists and nothing is saved.

local BUY_COOLDOWN_MS = 250

local sessions = {}  -- source -> { shop, kind, net, model, citizenid, vehicleId }
local inShop = {}    -- shop id -> source of the driver being served
local lastBuy = {}   -- source -> GetGameTimer() of the last purchase attempt
local busy = {}      -- source -> true while a purchase is running
-- A street car's parts bought here, as ox_lib properties (nothing is saved for it while it is nobody's). When it
-- becomes a saved car (Benny's upgrade here, pd_property's Tracker or a garage), the parts that change how it
-- drives come from this, not from the client's report: see Carmod.trustStreetProps.
local streetParts = {}   -- vehicle entity -> properties

-- ---- helpers ---------------------------------------------------------------------------------------

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
end

local function money(src)
    return exports.qbx_core:GetMoney(src, 'cash') or 0, exports.qbx_core:GetMoney(src, 'bank') or 0
end

local REASON = { lsc = 'los santos customs', bennys = "benny's original motor works" }

--- Takes the price as GTA Online does (their NETWORK_CAN_SPEND_MONEY counts wallet and bank together): cash
--- first, the rest from the bank. Returns what came from where, or nil and why not.
local function pay(src, price, kind)
    if price <= 0 then return { cash = 0, bank = 0 } end
    local cash, bank = money(src)
    cash, bank = math.max(cash, 0), math.max(bank, 0) -- checked here because the bank is allowed to go negative
    if cash + bank < price then return nil, "You can't afford that." end
    local reason = REASON[kind] or REASON.lsc
    local paid = { cash = math.min(cash, price), bank = price - math.min(cash, price) }
    if paid.cash > 0 and not exports.qbx_core:RemoveMoney(src, 'cash', paid.cash, reason) then return nil, 'The payment failed.' end
    if paid.bank > 0 and not exports.qbx_core:RemoveMoney(src, 'bank', paid.bank, reason) then
        if paid.cash > 0 then exports.qbx_core:AddMoney(src, 'cash', paid.cash, reason .. ' refund') end
        return nil, 'The payment failed.'
    end
    return paid
end

local function refund(src, paid, kind)
    if type(paid) ~= 'table' then return end
    for account, amount in pairs(paid) do
        if amount > 0 then exports.qbx_core:AddMoney(src, account, amount, (REASON[kind] or REASON.lsc) .. ' refund') end
    end
end

--- Is the point inside the shop's entry box (their angled area, padded for lag)?
local function nearEntry(shop, pos)
    local a, b = shop.entry.a, shop.entry.b
    local mid = (a + b) / 2
    return #(pos.xy - mid.xy) < math.max(#(a.xy - b.xy), shop.entry.width) / 2 + Carmod.SERVER_ENTRY_RANGE
end

-- The garage door every client shows (client/doors.lua): shut while a car is worked on, open while it
-- drives out, then left to the game (unlocked: it opens for cars by itself).
local DOOR_OPEN_MS = 12000
local function door(shopId, state) GlobalState['pdCarmod:door:' .. shopId] = state end

local upgrading = {}   -- source -> { old, new } net ids while a Benny's swap is under way

local function endSession(src)
    local s = sessions[src]
    if not s then return end
    local swap = upgrading[src]
    upgrading[src] = nil
    if swap then
        -- The swap never finished on the client: whichever car the player isn't in goes.
        local new, old = NetworkGetEntityFromNetworkId(swap.new), NetworkGetEntityFromNetworkId(swap.old)
        local ped = GetPlayerPed(src)
        local gone = (new ~= 0 and GetVehiclePedIsIn(ped, false) == new) and old or new
        if gone ~= 0 and DoesEntityExist(gone) then DeleteEntity(gone) end
    end
    if inShop[s.shop] == src then
        inShop[s.shop] = nil
        door(s.shop, 'open')
        SetTimeout(DOOR_OPEN_MS, function()
            if not inShop[s.shop] and GlobalState['pdCarmod:door:' .. s.shop] == 'open' then door(s.shop, nil) end
        end)
    end
    sessions[src] = nil
end

-- ---- saving to an owned car ------------------------------------------------------------------------

--- The character's own saved car behind this entity, or nil (a street car, or someone else's).
local function ownedRecord(vehicle, citizenid)
    if GetResourceState('qbx_vehicles') ~= 'started' then return nil end
    -- A car whose plate was taken off here is known by the registration it keeps (state pdPlate).
    local st = Entity(vehicle).state
    local plate = st.pdNoPlate and st.pdPlate or GetVehicleNumberPlateText(vehicle)
    local id = st.vehicleid or exports.qbx_vehicles:GetVehicleIdByPlate(plate)
    if not id then return nil end
    local record = exports.qbx_vehicles:GetPlayerVehicle(id)
    if not record then return nil end
    return record, id, record.citizenid == citizenid
end

-- ---- callbacks -------------------------------------------------------------------------------------

lib.callback.register('pd_carmod:enter', function(src, shopId, netId)
    local shop = type(shopId) == 'number' and Carmod.shops[shopId]
    if not shop then return false, 'unknown shop' end
    if sessions[src] then return false, 'You are already in the shop.' end
    local citizenid = citizenidOf(src)
    if not citizenid then return false, 'Your character is not loaded.' end

    local ped = GetPlayerPed(src)
    local vehicle = type(netId) == 'number' and NetworkGetEntityFromNetworkId(netId) or 0
    if ped == 0 or vehicle == 0 or not DoesEntityExist(vehicle) then return false, 'Drive in to have your car looked at.' end
    if GetPedInVehicleSeat(vehicle, -1) ~= ped then return false, 'Only the driver can have the car worked on.' end
    if GetEntityHealth(ped) <= 0 then return false, 'You are dead.' end
    if not nearEntry(shop, GetEntityCoords(vehicle)) then return false, 'Drive into the garage.' end
    if (Player(src).state.pdWanted or 0) > 0 or GetPlayerWantedLevel(src) > 0 then
        return false, 'Lose the cops first.', 'cops'
    end
    local player = exports.qbx_core:GetPlayer(src)
    if player.PlayerData.metadata.ishandcuffed then return false, 'You cannot do that right now.' end
    if inShop[shopId] and inShop[shopId] ~= src and sessions[inShop[shopId]] then
        return false, 'Someone is already being served here. Come back in a moment.'
    end

    local model = Carmod.modelName(GetEntityModel(vehicle))
    local kind = shop.kind
    local car = model and Carmod.carsOf[kind][model]
    if not car then return false, "We don't work on these.", kind == 'bennys' and 'VEH_MODEL_FAIL_SUPERMOD_ONLY' or nil end
    if car.refused then
        return false, car.refused == 'VEH_MODEL_FAIL_COP_VEHICLE' and "We don't touch emergency vehicles." or "We don't work on these.", car.refused
    end
    -- A written-off personal vehicle put right again by a client is nobody's car (pd_property's services.lua).
    local okW, wreck = pcall(function() return exports.pd_property:writtenOff(vehicle) end)
    if okW and wreck then return false, "We don't work on these." end
    local record, vehicleId, mine = ownedRecord(vehicle, citizenid)
    if record and not mine then return false, "That's not your car. The owner has to bring it in.", 'VEH_MODEL_FAIL_PERSONAL' end

    -- plate: the registration as the car drove in (the menu's Remove Plate preview blanks it on the car).
    sessions[src] = { shop = shopId, kind = kind, net = netId, model = model, citizenid = citizenid, vehicleId = mine and vehicleId or nil,
        plate = GetVehicleNumberPlateText(vehicle) }
    inShop[shopId] = src
    door(shopId, 'shut')
    local cash, bank = money(src)
    -- Benny's first-visit scene and cutscene play once per character (their MP_STAT_HAS_WATCHED_BENNY_CUTSCE).
    local firstVisit = kind == 'bennys' and not player.PlayerData.metadata.pd_bennys_seen
    return true, { version = Carmod.version, kind = kind, model = model, root = car.root, owned = mine == true, cash = cash, bank = bank,
        firstVisit = firstVisit }
end)

--- A primary paint row's effect, with the pearlescent the paint brought: their SET_VEHICLE_MOD_COLOR_1 gives a
--- paint type its own pearlescent (Pure Gold's is 160), which the row's effect doesn't name, so the driver's
--- client reports it from the car. Only a colour index is taken, and only for a primary paint row.
local function withPearl(effect, pearl)
    if effect.p1 and math.type(pearl) == 'integer' and pearl >= 0 and pearl <= 255 then effect.x0 = pearl end
    return effect
end

--- page = page id, index = row index, expectedPrice = the price the menu showed, pearl = the car's
--- pearlescent with the row on (see withPearl; -1 when not known).
lib.callback.register('pd_carmod:buy', function(src, page, index, expectedPrice, version, pearl)
    local s = sessions[src]
    if not s then return false, 'You are not in the shop.' end
    if version ~= Carmod.version then return false, 'The shop changed. Drive out and back in.' end
    if type(page) ~= 'string' or type(index) ~= 'number' then return false, 'That is not sold here.' end
    if not Carmod.reaches(s.model, page, s.kind) then return false, 'That is not sold for this car.' end
    local row = Carmod.pages[page].rows[index]
    if not row or row.opens or row.locked or row.upgrade then return false, 'That is not sold here.' end
    if row.price ~= expectedPrice then return false, 'The price changed.' end

    local now = GetGameTimer()
    if busy[src] or (lastBuy[src] and now - lastBuy[src] < BUY_COOLDOWN_MS) then return false, 'Slow down.' end
    lastBuy[src], busy[src] = now, true

    local vehicle = NetworkGetEntityFromNetworkId(s.net)
    local ped = GetPlayerPed(src)
    if vehicle == 0 or not DoesEntityExist(vehicle) or GetPedInVehicleSeat(vehicle, -1) ~= ped then
        busy[src] = nil
        return false, 'Your car is gone.'
    end

    local account, why = pay(src, row.price, s.kind)
    if not account then
        busy[src] = nil
        return false, why
    end

    if s.vehicleId then
        local record = exports.qbx_vehicles:GetPlayerVehicle(s.vehicleId)
        local props = record and record.props or {}
        Carmod.applyToProps(props, withPearl(Carmod.parseEffect(row.effect), pearl))
        -- A car saved off the street keeps a list of what was really bought for it (Carmod.trustStreetProps).
        if type(props.pdBought) == 'table' then Carmod.applyToProps(props.pdBought, withPearl(Carmod.parseEffect(row.effect), pearl)) end
        local ok = record and pcall(MySQL.update.await, 'UPDATE player_vehicles SET mods = ? WHERE id = ?', { json.encode(props), s.vehicleId })
        if not ok then
            refund(src, account, s.kind)
            busy[src] = nil
            return false, 'The garage could not record the work. You were not charged.'
        end
    else
        local parts = streetParts[vehicle] or {}
        Carmod.applyToProps(parts, withPearl(Carmod.parseEffect(row.effect), pearl))
        streetParts[vehicle] = parts
    end
    busy[src] = nil
    local cash, bank = money(src)
    return true, { account = account, cash = cash, bank = bank, saved = s.vehicleId ~= nil }
end)

-- ---- The plate (ours, Joe's ask 2026-11-28: not in Online) -------------------------------------------------
-- "Remove Plate" ($500) leaves the plate blank: GTA can't hide the plate itself. The car's registration stays
-- what identifies it: player_vehicles.plate and the saved props' plate are untouched, the saved props carry
-- pdNoPlate, and the car carries the replicated state pdNoPlate (a street car also pdPlate, its registration).
-- Whichever client owns a car with pdNoPlate keeps its plate blank (client/plate.lua), so it stays blank when a
-- garage dresses the car with its props or control moves. "Refit Plate" (free) puts the registration back.
local PLATE_REMOVE_PRICE = 500
local BLANK_PLATE = '        '

local function blank(text) return type(text) ~= 'string' or text:gsub('%s', '') == '' end

lib.callback.register('pd_carmod:plate', function(src, action)
    local s = sessions[src]
    if not s then return false, 'You are not in the shop.' end
    if s.kind ~= 'lsc' then return false, 'That is not sold here.' end
    if action ~= 'remove' and action ~= 'refit' then return false, 'That is not sold here.' end
    local now = GetGameTimer()
    if busy[src] or (lastBuy[src] and now - lastBuy[src] < BUY_COOLDOWN_MS) then return false, 'Slow down.' end
    local vehicle = NetworkGetEntityFromNetworkId(s.net)
    if vehicle == 0 or not DoesEntityExist(vehicle) or GetPedInVehicleSeat(vehicle, -1) ~= GetPlayerPed(src) then
        return false, 'Your car is gone.'
    end
    local st = Entity(vehicle).state
    local off = st.pdNoPlate == true
    if action == 'remove' and off then return false, 'There is no plate on it.' end
    if action == 'refit' and not off then return false, 'It already has its plate.' end
    lastBuy[src], busy[src] = now, true

    local record = s.vehicleId and exports.qbx_vehicles:GetPlayerVehicle(s.vehicleId)
    if s.vehicleId and not record then busy[src] = nil return false, 'The garage could not record the work.' end
    local registration = record and record.plate or st.pdPlate
    if blank(registration) then registration = s.plate end
    if action == 'refit' and blank(registration) then busy[src] = nil return false, 'There is no plate to refit.' end

    local paid = { cash = 0, bank = 0 }
    if action == 'remove' then
        local why
        paid, why = pay(src, PLATE_REMOVE_PRICE, s.kind)
        if not paid then busy[src] = nil return false, why end
    end
    if record then
        local props = record.props or {}
        props.pdNoPlate = action == 'remove' or nil
        local ok = pcall(MySQL.update.await, 'UPDATE player_vehicles SET mods = ? WHERE id = ?', { json.encode(props), s.vehicleId })
        if not ok then
            refund(src, paid, s.kind)
            busy[src] = nil
            return false, 'The garage could not record the work. You were not charged.'
        end
    end
    local plate = action == 'remove' and BLANK_PLATE or registration
    if action == 'remove' then
        st:set('pdPlate', registration, true)
        st:set('pdNoPlate', true, true)
    else
        st:set('pdNoPlate', nil, true)
        st:set('pdPlate', nil, true)
    end
    SetVehicleNumberPlateText(vehicle, plate)
    busy[src] = nil
    local cash, bank = money(src)
    return true, { plate = plate, cash = cash, bank = bank }
end)

-- A saved car whose plate was taken off comes out of a garage without it: the state goes on as the car gets
-- its vehicleid (pd_property, qbx), and its owner's client blanks the plate.
AddStateBagChangeHandler('vehicleid', '', function(bagName, _, value)
    if type(value) ~= 'number' then return end
    local entity = GetEntityFromStateBagName(bagName)
    if entity == 0 then return end
    CreateThread(function()
        local row = MySQL.single.await('SELECT plate, mods FROM player_vehicles WHERE id = ?', { value })
        if not row or not DoesEntityExist(entity) then return end
        local ok, props = pcall(json.decode, row.mods or '{}')
        if ok and type(props) == 'table' and props.pdNoPlate then
            Entity(entity).state:set('pdPlate', row.plate, true)
            Entity(entity).state:set('pdNoPlate', true, true)
            SetVehicleNumberPlateText(entity, BLANK_PLATE)
        end
    end)
end)

-- ---- Benny's upgrade (their PROCCESS_SUPERMOD_VEHICLE_UPGRADE) ------------------------------------------
-- The row's custom model replaces the car: a new car of that model where the old one stands, with what their
-- conversion carries over (shared/upgrade.lua), worked out here from the old car's saved properties (or, for
-- a car that isn't saved yet, from what the driver's client reports, which only feeds their copy rules: the
-- custom model and the price are this side's). As in GTA Online, the upgraded car is the player's own from
-- then on: a street car is added to their vehicles (their tracker step).

--- page = page id, index = row index, expectedPrice = the price the menu showed, reported = the car's
--- properties as the client reads them (lib.getVehicleProperties): used only for a car that isn't saved.
lib.callback.register('pd_carmod:upgrade', function(src, page, index, expectedPrice, version, reported)
    local s = sessions[src]
    if not s or s.kind ~= 'bennys' then return false, 'You are not at a shop that does that.' end
    if version ~= Carmod.version then return false, 'The shop changed. Drive out and back in.' end
    if type(page) ~= 'string' or type(index) ~= 'number' then return false, 'That is not sold here.' end
    if not Carmod.reaches(s.model, page, s.kind) then return false, 'That is not sold for this car.' end
    local row = Carmod.pages[page].rows[index]
    if not row or not row.upgrade then return false, 'That is not sold here.' end
    if row.price ~= expectedPrice then return false, 'The price changed.' end
    if not (Carmod.upgrades[s.model] and Carmod.upgrades[s.model][row.upgrade]) then return false, 'That is not sold for this car.' end
    if busy[src] or upgrading[src] then return false, 'Slow down.' end
    busy[src] = true

    local vehicle = NetworkGetEntityFromNetworkId(s.net)
    local ped = GetPlayerPed(src)
    if vehicle == 0 or not DoesEntityExist(vehicle) or GetPedInVehicleSeat(vehicle, -1) ~= ped then
        busy[src] = nil
        return false, 'Your car is gone.'
    end

    -- The old car's properties: the saved ones, else (a street car) the client's report, of which only the
    -- fields their copy rules read are used, and its performance parts only as far as they were bought here.
    local record = s.vehicleId and exports.qbx_vehicles:GetPlayerVehicle(s.vehicleId)
    local old = record and record.props or Carmod.trustStreetProps(reported, streetParts[vehicle])
    -- A car whose plate was taken off (the plate section below) keeps its registration and stays without it.
    local noPlate = Entity(vehicle).state.pdNoPlate == true
    old.plate = noPlate and Entity(vehicle).state.pdPlate or GetVehicleNumberPlateText(vehicle)
    local props = Carmod.convertProps(old, s.model, row.upgrade)
    if not props then
        busy[src] = nil
        return false, 'That is not sold for this car.'
    end
    if type(old.pdBought) == 'table' then props.pdBought = old.pdBought end
    props.pdNoPlate = noPlate or nil

    local account, why = pay(src, row.price, s.kind)
    if not account then
        busy[src] = nil
        return false, why
    end

    -- Saved first: if that fails nothing has changed and the money goes back.
    local vehicleId = s.vehicleId
    local ok
    if vehicleId then
        ok = pcall(MySQL.update.await, 'UPDATE player_vehicles SET vehicle = ?, hash = ?, mods = ? WHERE id = ?',
            { row.upgrade, joaat(row.upgrade), json.encode(props), vehicleId })
    else
        local created, err
        ok, created, err = pcall(exports.qbx_vehicles.CreatePlayerVehicle, exports.qbx_vehicles,
            { model = row.upgrade, citizenid = s.citizenid, props = props })
        if ok and not created and err and err.code == 'duplicate_plate' then
            -- A street car with the plate of a saved car: it gets a plate of its own.
            props.plate = nil
            ok, created = pcall(exports.qbx_vehicles.CreatePlayerVehicle, exports.qbx_vehicles,
                { model = row.upgrade, citizenid = s.citizenid, props = props })
        end
        vehicleId = ok and created or nil
        ok = vehicleId ~= nil
    end
    if not ok then
        refund(src, account, s.kind)
        busy[src] = nil
        return false, 'The garage could not record the work. You were not charged.'
    end

    -- The new car where the old one stands.
    local at, heading = GetEntityCoords(vehicle), GetEntityHeading(vehicle)
    local new = CreateVehicleServerSetter(joaat(row.upgrade), 'automobile', at.x, at.y, at.z, heading)
    local deadline = GetGameTimer() + 3000
    while not DoesEntityExist(new) and GetGameTimer() < deadline do Wait(0) end
    if not DoesEntityExist(new) then
        busy[src] = nil
        print(('^1[pd_carmod] upgrade for %s: the %s could not be created (saved as vehicle %s)^7'):format(s.citizenid, row.upgrade, vehicleId))
        return false, 'Something went wrong. Your car is saved as upgraded: take it out of a garage.'
    end
    SetVehicleNumberPlateText(new, props.plate)
    Entity(new).state:set('vehicleid', vehicleId, true)
    local newNet = NetworkGetNetworkIdFromEntity(new)
    upgrading[src] = { old = s.net, new = newNet }
    s.model, s.vehicleId = row.upgrade, vehicleId
    busy[src] = nil
    local cash, bank = money(src)
    return true, { net = newNet, model = row.upgrade, root = Carmod.carsOf.bennys[row.upgrade] and Carmod.carsOf.bennys[row.upgrade].root,
        props = props, account = account, cash = cash, bank = bank, saved = true }
end)

-- The driver is in the new car: the old one goes, and the visit carries on with the new one.
RegisterNetEvent('pd_carmod:server:upgraded', function()
    local src = source
    local swap, s = upgrading[src], sessions[src]
    upgrading[src] = nil
    if not swap or not s then return end
    local new = NetworkGetEntityFromNetworkId(swap.new)
    if new == 0 or not DoesEntityExist(new) then return end
    -- The client says the player is in the new car; the server sees it a moment later.
    local deadline = GetGameTimer() + 3000
    while GetPedInVehicleSeat(new, -1) ~= GetPlayerPed(src) and GetGameTimer() < deadline do Wait(100) end
    local old = NetworkGetEntityFromNetworkId(swap.old)
    if old ~= 0 and DoesEntityExist(old) and GetPedInVehicleSeat(old, -1) ~= GetPlayerPed(src) then DeleteEntity(old) end
    s.net = swap.new
end)

RegisterNetEvent('pd_carmod:server:seenBennys', function()
    local src = source
    local s = sessions[src]
    if not s or s.kind ~= 'bennys' then return end
    exports.qbx_core:SetMetadata(src, 'pd_bennys_seen', true)
end)

RegisterNetEvent('pd_carmod:server:exit', function() endSession(source) end)
AddEventHandler('playerDropped', function() endSession(source) end)
AddEventHandler('qbx_core:server:playerLoggedOut', function(src) endSession(src) end)

-- Dev/testing only (console): who is in which shop.
RegisterCommand('pd_carmod_sessions', function(src)
    if src ~= 0 then return end
    for player, s in pairs(sessions) do
        print(('[pd_carmod] %s: shop %d, %s (net %d), %s'):format(player, s.shop, s.model, s.net, s.vehicleId and ('owned #' .. s.vehicleId) or 'street car'))
    end
end, true)

-- A restart forgets who was in the shops: every door goes back to the game.
for id in pairs(Carmod.shops) do door(id, nil) end

-- ---- what the fitted parts are worth (pd_property's LSC Sell page) -------------------------------------
-- Their GET_CARMOD_MOD_SELL_VALUE: every fitted part at its menu price times the sale modifier
-- (g_sMPTunables.fpurchasedcarmodsalemodifier, 0.5). Their prices are Online's; ours are the prices this
-- Los Santos Customs charges (story mode's), so a car sells back for half of what its parts cost here.
local MOD_SALE_MODIFIER = 0.5

local function sets(row)
    if row.setsCache == nil then
        local p = {}
        Carmod.applyToProps(p, Carmod.parseEffect(row.effect))
        row.setsCache = p
    end
    return row.setsCache
end

exports('partsValue', function(model, props)
    if type(model) ~= 'string' or type(props) ~= 'table' then return 0 end
    local car = Carmod.carsOf.lsc[model]
    if not car or not car.root then return 0 end
    local best = {}                          -- property name -> the dearest fitted row that sets it
    for pid in pairs(Carmod.pages) do
        if Carmod.reaches(model, pid, 'lsc') then
            for _, row in pairs(Carmod.pages[pid].rows) do
                if not row.opens and (row.price or 0) > 0 then
                    local set, fitted, key = sets(row), true, nil
                    for k, v in pairs(set) do
                        if k:find('^mod') then key = key or k end
                        if props[k] ~= v then fitted = false end
                    end
                    if fitted and key and (best[key] or 0) < row.price then best[key] = row.price end
                end
            end
        end
    end
    local total = 0
    for _, price in pairs(best) do total = total + price end
    return math.floor(total * MOD_SALE_MODIFIER)
end)

--- pd_property: what a street car's client report can be believed of (Carmod.trustStreetProps, with the parts
--- bought here for that car), before the car is saved as somebody's.
exports('streetProps', function(vehicle, reported)
    return Carmod.trustStreetProps(reported, streetParts[vehicle])
end)

--- pd_property's LSC Sell page: the parts bought here for a street car (its sale value counts only these).
exports('streetParts', function(vehicle)
    return streetParts[vehicle] or {}
end)

AddEventHandler('entityRemoved', function(entity) streetParts[entity] = nil end)

--- pd_property's LSC pages: is this player in a Los Santos Customs visit with this car?
exports('inVisit', function(src, net)
    local s = sessions[tonumber(src)]
    return s ~= nil and s.kind == 'lsc' and s.net == tonumber(net)
end)

--- pd_property's Tracker made the car one of the player's saved cars: what is bought from now on is saved.
exports('markOwned', function(src, vehicleId)
    local s = sessions[tonumber(src)]
    if s then s.vehicleId = vehicleId end
end)

-- ---- Repair (carmod_shop_core.sch CMM_MAINTAIN; client/repair.lua works out their GET_CARMOD_REPAIR_COST) ----

local REPAIR_MAX, SUPERMOD_REPAIR_MAX = 1250, 13000      -- CARMOD_REPAIR_COST_MAX, ilow_supermod_repair_cost_max

--- The part of their cost the server can see for itself (engine, tank, body health, tyres, dirt), so a client
--- can't claim less than that.
local function repairFloor(veh)
    local function tier(v, steps) for _, s in ipairs(steps) do if v > s[1] then return s[2] end end return steps[#steps][2] end
    local total = tier(GetVehicleEngineHealth(veh) / 1000, { { 0.99, 0 }, { 0.8, 20 }, { 0.6, 40 }, { 0.4, 80 }, { -1e9, 100 } })
        + tier(GetVehiclePetrolTankHealth(veh) / 1000, { { 0.99, 0 }, { 0.8, 20 }, { 0.6, 40 }, { 0.4, 60 }, { -1e9, 75 } })
        + tier(GetEntityHealth(veh) / 1000, { { 0.99, 0 }, { 0.8, 40 }, { 0.6, 80 }, { 0.4, 150 }, { -1e9, 200 } })
    for wheel = 0, 7 do
        if IsVehicleTyreBurst(veh, wheel, false) then total = total + 25 end
    end
    local dirt = GetVehicleDirtLevel(veh)
    if dirt > 10.0 then total = total + 8 elseif dirt > 5.0 then total = total + 4 end
    return total
end

local function payBankFirst(src, price, kind)
    local cash, bank = money(src)
    cash, bank = math.max(cash, 0), math.max(bank, 0)
    if cash + bank < price then return nil, 'CMOD_AFF_REP' end
    local reason = REASON[kind] or REASON.lsc
    local paid = { bank = math.min(bank, price), cash = price - math.min(bank, price) }
    if paid.bank > 0 and not exports.qbx_core:RemoveMoney(src, 'bank', paid.bank, reason) then return nil, 'CMOD_AFF_REP' end
    if paid.cash > 0 and not exports.qbx_core:RemoveMoney(src, 'cash', paid.cash, reason) then
        if paid.bank > 0 then exports.qbx_core:AddMoney(src, 'bank', paid.bank, reason .. ' refund') end
        return nil, 'CMOD_AFF_REP'
    end
    return paid
end

lib.callback.register('pd_carmod:repair', function(src, cost, price)
    local s = sessions[src]
    if not s then return false, 'You are not in the shop.' end
    cost, price = math.tointeger(tonumber(cost)), math.tointeger(tonumber(price))
    if not cost or cost ~= price or cost <= 0 then return false, 'CMOD_REPAIED' end
    local vehicle = NetworkGetEntityFromNetworkId(s.net)
    if vehicle == 0 or not DoesEntityExist(vehicle) or GetPedInVehicleSeat(vehicle, -1) ~= GetPlayerPed(src) then
        return false, 'Your car is gone.'
    end
    -- Their cap and multiplier go by the car's model (IS_VEHICLE_A_SUPERMOD_MODEL), checked here.
    local supermod = Carmod.isSupermodModel(GetEntityModel(vehicle))
    local cap = supermod and SUPERMOD_REPAIR_MAX or REPAIR_MAX
    local floor = repairFloor(vehicle)
    if supermod then floor = math.floor(floor * 7.0) end
    if cost > cap or cost < math.min(floor, cap) then return false, 'The price changed.' end
    if busy[src] then return false, 'Slow down.' end
    busy[src] = true
    local paid, why = payBankFirst(src, cost, s.kind)
    if not paid then busy[src] = nil return false, why end
    if s.vehicleId then
        local record = exports.qbx_vehicles:GetPlayerVehicle(s.vehicleId)
        if record then
            local props = record.props or {}
            props.bodyHealth, props.engineHealth, props.tankHealth, props.dirtLevel = 1000.0, 1000.0, 1000.0, 0.0
            props.windows, props.doors, props.tyres = {}, {}, {}
            pcall(MySQL.update.await, 'UPDATE player_vehicles SET mods = ? WHERE id = ?', { json.encode(props), s.vehicleId })
        end
    end
    busy[src] = nil
    local cash, bank = money(src)
    return true, { cash = cash, bank = bank }
end)
