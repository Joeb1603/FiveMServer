-- Shop sessions and purchases. Everything that touches money or the database is checked here: the
-- client only sends a shop id, the car's network id, and which row of which page it wants (with the
-- price it showed). The price and what the row does to the car always come from this side's copy of
-- the data (data/menus.tsv), and only pages that car's own menu reaches are accepted.
--
-- Saving: a car the character owns (qbx player_vehicles) gets the bought part written into its saved
-- properties right here, field by field (never the whole table a client sends). A street car keeps
-- its parts as long as it exists and nothing is saved.

local BUY_COOLDOWN_MS = 250

local sessions = {}  -- source -> { shop, net, model, citizenid, vehicleId }
local inShop = {}    -- shop id -> source of the driver being served
local lastBuy = {}   -- source -> GetGameTimer() of the last purchase attempt
local busy = {}      -- source -> true while a purchase is running

-- ---- helpers ---------------------------------------------------------------------------------------

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
end

local function money(src)
    return exports.qbx_core:GetMoney(src, 'cash') or 0, exports.qbx_core:GetMoney(src, 'bank') or 0
end

--- Takes the price from cash, else from the bank. Returns the account used, or nil and why not.
local function pay(src, price)
    if price <= 0 then return 'free' end
    local cash, bank = money(src)
    local account
    if cash >= price then
        account = 'cash'
    elseif bank >= price then
        account = 'bank' -- checked here because the bank is allowed to go negative
    else
        return nil, "You can't afford that."
    end
    if not exports.qbx_core:RemoveMoney(src, account, price, 'los santos customs') then return nil, 'The payment failed.' end
    return account
end

local function refund(src, account, price)
    if account and account ~= 'free' then exports.qbx_core:AddMoney(src, account, price, 'los santos customs refund') end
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

local function endSession(src)
    local s = sessions[src]
    if not s then return end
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

-- ox_lib's property names for the mod slots (lib.getVehicleProperties).
local MOD_NAMES = {
    [0] = 'modSpoilers', 'modFrontBumper', 'modRearBumper', 'modSideSkirt', 'modExhaust', 'modFrame', 'modGrille',
    'modHood', 'modFender', 'modRightFender', 'modRoof', 'modEngine', 'modBrakes', 'modTransmission', 'modHorns',
    'modSuspension', 'modArmor', 'modNitrous', nil, 'modSubwoofer', nil, nil, nil, 'modFrontWheels', 'modBackWheels',
    'modPlateHolder', 'modVanityPlate', 'modTrimA', 'modOrnaments', 'modDashboard', 'modDial', 'modDoorSpeaker',
    'modSeats', 'modSteeringWheel', 'modShifterLeavers', 'modAPlate', 'modSpeakers', 'modTrunk', 'modHydrolic',
    'modEngineBlock', 'modAirFilter', 'modStruts', 'modArchCover', 'modAerials', 'modTrimB', 'modTank', 'modWindows',
    'modDoorR', 'modLivery', 'modLightbar',
}
local TOGGLE_NAMES = { [18] = 'modTurbo', [20] = 'modSmokeEnabled', [21] = 'modHydraulics', [22] = 'modXenon' }
local PLAIN = { tint = 'windowTint', pl = 'plateIndex', wt = 'wheels', lv = 'livery', lv2 = 'modRoofLivery',
    xe = 'xenonColor', ['in'] = 'interiorColor', da = 'dashboardColor', x0 = 'pearlescentColor', x1 = 'wheelColor' }

--- Writes one row's effect into a saved properties table (ox_lib's names).
local function applyToProps(props, effect)
    for key, value in pairs(effect) do
        local slot = tonumber(key:match('^m(%d+)$') or '')
        local toggle = tonumber(key:match('^t(%d+)$') or '')
        local var = tonumber(key:match('^v(%d+)$') or '')
        local neon = tonumber(key:match('^n(%d)$') or '')
        local extra = tonumber(key:match('^e(%d+)$') or '')
        if slot and MOD_NAMES[slot] then
            props[MOD_NAMES[slot]] = value
        elseif toggle and TOGGLE_NAMES[toggle] then
            props[TOGGLE_NAMES[toggle]] = value == 1
        elseif var == 23 then
            props.modCustomTiresF = value == 1
        elseif var == 24 then
            props.modCustomTiresR = value == 1
        elseif key == 'c0' then
            props.color1 = value
        elseif key == 'c1' then
            props.color2 = value
        elseif key == 'p1' and type(value) == 'table' then
            props.paintType1 = value[1]
        elseif key == 'p2' and type(value) == 'table' then
            props.paintType2 = value[1]
        elseif key == 'cp' then
            props.color1 = value or props.color1
        elseif key == 'cs' then
            props.color2 = value or props.color2
        elseif neon then
            props.neonEnabled = props.neonEnabled or { false, false, false, false }
            props.neonEnabled[neon + 1] = value == 1
        elseif key == 'nc' and type(value) == 'table' then
            props.neonColor = value
        elseif key == 'nd' and type(value) == 'table' then
            local now = type(props.neonColor) == 'table' and table.concat(props.neonColor, ',') or nil
            if not (now and Carmod.neonColours[now]) then props.neonColor = value end
        elseif key == 'sm' and type(value) == 'table' then
            props.tyreSmokeColor = value
        elseif key == 'bp' then
            props.bulletProofTyres = value == 1 -- ox_lib keeps GetVehicleTyresCanBurst under this name
        elseif extra then
            props.extras = props.extras or {}
            props.extras[tostring(extra)] = value == 1 and 0 or 1 -- ox_lib: 0 = on
        elseif PLAIN[key] then
            props[PLAIN[key]] = value
        end
    end
end

--- The character's own saved car behind this entity, or nil (a street car, or someone else's).
local function ownedRecord(vehicle, citizenid)
    if GetResourceState('qbx_vehicles') ~= 'started' then return nil end
    local id = Entity(vehicle).state.vehicleid or exports.qbx_vehicles:GetVehicleIdByPlate(GetVehicleNumberPlateText(vehicle))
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
    local car = model and Carmod.cars[model]
    if not car then return false, "We don't work on these." end
    if car.refused then
        return false, car.refused == 'VEH_MODEL_FAIL_COP_VEHICLE' and "We don't touch emergency vehicles." or "We don't work on these.", car.refused
    end
    local record, vehicleId, mine = ownedRecord(vehicle, citizenid)
    if record and not mine then return false, "That's not your car. The owner has to bring it in." end

    sessions[src] = { shop = shopId, net = netId, model = model, citizenid = citizenid, vehicleId = mine and vehicleId or nil }
    inShop[shopId] = src
    door(shopId, 'shut')
    local cash, bank = money(src)
    return true, { version = Carmod.version, model = model, root = car.root, owned = mine == true, cash = cash, bank = bank }
end)

--- page = page id, index = row index, expectedPrice = the price the menu showed.
lib.callback.register('pd_carmod:buy', function(src, page, index, expectedPrice, version)
    local s = sessions[src]
    if not s then return false, 'You are not in the shop.' end
    if version ~= Carmod.version then return false, 'The shop changed. Drive out and back in.' end
    if type(page) ~= 'string' or type(index) ~= 'number' then return false, 'That is not sold here.' end
    if not Carmod.reaches(s.model, page) then return false, 'That is not sold for this car.' end
    local row = Carmod.pages[page].rows[index]
    if not row or row.opens or row.locked then return false, 'That is not sold here.' end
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

    local account, why = pay(src, row.price)
    if not account then
        busy[src] = nil
        return false, why
    end

    if s.vehicleId then
        local record = exports.qbx_vehicles:GetPlayerVehicle(s.vehicleId)
        local props = record and record.props or {}
        applyToProps(props, Carmod.parseEffect(row.effect))
        local ok = record and pcall(MySQL.update.await, 'UPDATE player_vehicles SET mods = ? WHERE id = ?', { json.encode(props), s.vehicleId })
        if not ok then
            refund(src, account, row.price)
            busy[src] = nil
            return false, 'The garage could not record the work. You were not charged.'
        end
    end
    busy[src] = nil
    local cash, bank = money(src)
    return true, { account = account, cash = cash, bank = bank, saved = s.vehicleId ~= nil }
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
