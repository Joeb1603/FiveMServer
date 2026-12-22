-- Barber sessions and purchases. Everything that touches money is validated here: the client only sends a
-- menu, their option number, the colours and opacity it chose and the price it showed. Prices, which
-- colours a menu offers and which opacities their bar can reach come from this side's copy of the data.
--
-- Nothing is owned at a barber (in GTA Online a haircut is just your current look): a purchase is paid
-- for here and the client puts it on and saves the look through illenium-appearance, as the clothes
-- shops do.

local BUY_COOLDOWN_MS = 150

local sessions = {}  -- source -> { shop, citizenid, sex }
local busy = {}      -- source -> true while a purchase is running
local lastBuy = {}   -- source -> GetGameTimer() of the last purchase attempt

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
end

local function sexOf(src)
    local ped = GetPlayerPed(src)
    return ped ~= 0 and Barber.MODELS[GetEntityModel(ped)] or nil
end

local function money(src)
    return exports.qbx_core:GetMoney(src, 'cash') or 0, exports.qbx_core:GetMoney(src, 'bank') or 0
end

--- Takes the price from cash, else from the bank. Returns the account used, or nil and why not.
local function pay(src, price, reason)
    if price <= 0 then return 'free' end
    local cash, bank = money(src)
    local account
    if cash >= price then
        account = 'cash'
    elseif bank >= price then
        account = 'bank' -- checked here because bank is allowed to go negative
    else
        return nil, "You can't afford that."
    end
    if not exports.qbx_core:RemoveMoney(src, account, price, reason) then return nil, 'The payment failed.' end
    return account
end

local function shopInUse(shopId, src)
    for other, s in pairs(sessions) do
        if other ~= src and s.shop == shopId then return true end
    end
    return false
end

--- Is the keeper (pd_robbery's shared clerk while that runs) serving? Not while being robbed, fighting,
--- run off or dead.
local function keeperServes(shop)
    if GetResourceState('pd_robbery') ~= 'started' then return true end
    return exports.pd_robbery:canServeAt(shop.keeper.pos.xyz + vec3(0.0, 0.0, 1.0), 4.0) and true or false
end

lib.callback.register('pd_barber:enter', function(src, shopId)
    local shop = type(shopId) == 'number' and Barber.shops[shopId]
    if not shop then return false, 'unknown shop' end
    if sessions[src] then return false, 'You are already in the chair.' end

    local citizenid = citizenidOf(src)
    if not citizenid then return false, 'Your character is not loaded.' end
    local sex = sexOf(src)
    if not sex then return false, "The barber can't work on you looking like that." end

    local ped = GetPlayerPed(src)
    if ped == 0 or #(GetEntityCoords(ped) - shop.anim.pos) > Barber.SERVER_ENTER_RANGE then
        return false, 'Stand by the chair to get a makeover.'
    end
    if GetVehiclePedIsIn(ped, false) ~= 0 then return false, 'Get out of the vehicle first.' end
    if GetEntityHealth(ped) <= 0 then return false, 'You are dead.' end
    if GetPlayerWantedLevel(src) > 0 then return false, Barber.labels.SHOP_COPS or 'Lose the Cops.', 'cops' end
    if not keeperServes(shop) then return false, 'There is nobody to serve you.' end
    local player = exports.qbx_core:GetPlayer(src)
    if player.PlayerData.metadata.ishandcuffed or Player(src).state.invBusy then return false, 'You cannot shop right now.' end
    if shopInUse(shopId, src) then return false, 'The barber is busy with someone else.' end

    sessions[src] = { shop = shopId, citizenid = citizenid, sex = sex }
    local cash, bank = money(src)
    return true, { version = Barber.version, sex = sex, cash = cash, bank = bank, who = citizenid }
end)

--- A haircut, beard, makeup... at their price. `tint1` / `tint2` are game colours (-1 where the row takes
--- none), `opacity` their bar's value (ignored where the row has no bar).
lib.callback.register('pd_barber:buy', function(src, menu, option, tint1, tint2, opacity, expectedPrice, version)
    local session = sessions[src]
    if not session then return false, 'You are not in the chair.' end
    if version ~= Barber.version then return false, 'The barber changed. Leave and come back in.' end
    if type(menu) ~= 'string' or type(option) ~= 'number' then return false, 'That is not done here.' end
    local row = Barber.row(session.sex, menu, option)
    if not row or sexOf(src) ~= session.sex then return false, 'That is not done here.' end
    if row.price ~= expectedPrice then return false, 'That price is out of date.' end

    -- The colours must be the game's own (0-63; not only the ones their bar offers: the creator offers all 64, and a
    -- cut keeps the colour the customer came in with); the opacity one their bar can reach.
    local function colour(tint) return math.type(tint) == 'integer' and tint >= 0 and tint <= 63 end
    if row.colour > 0 and not colour(tint1) then return false, 'That colour is not available.' end
    if row.colour == 2 and not colour(tint2) then return false, 'That colour is not available.' end
    if row.opacity and not Barber.validOpacity(opacity) then return false, 'That is not done here.' end
    if not keeperServes(Barber.shops[session.shop]) then return false, 'There is nobody to serve you.' end

    local now = GetGameTimer()
    if lastBuy[src] and now - lastBuy[src] < BUY_COOLDOWN_MS then return false, 'Slow down.' end
    lastBuy[src] = now
    if busy[src] then return false, 'Still processing your last purchase.' end
    busy[src] = true
    local account, why = pay(src, row.price, 'barber')
    busy[src] = nil
    if not account then return false, why end
    local cash, bank = money(src)
    return true, { account = account, price = row.price, cash = cash, bank = bank }
end)

RegisterNetEvent('pd_barber:server:exit', function()
    sessions[source] = nil
end)

AddEventHandler('playerDropped', function()
    local src = source
    sessions[src], lastBuy[src], busy[src] = nil, nil, nil
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    sessions[src] = nil
end)

-- Other resources (pd_robbery's view of the shop, tests): is anyone in the chair here?
exports('sessionAt', function(shopId)
    for src, s in pairs(sessions) do
        if s.shop == shopId then return src end
    end
    return nil
end)
