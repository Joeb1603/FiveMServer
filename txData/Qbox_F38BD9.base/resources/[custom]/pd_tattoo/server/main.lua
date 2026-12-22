-- Parlour sessions, what each character owns and wears, purchases. Everything that touches money or the
-- database is validated here: the client only sends a shop id, a tattoo key and the price it showed.
-- Prices, which body a tattoo is for and which tattoos a new one takes off come from this side's copy of
-- the data (Rockstar's own rule, shared/data.lua).


-- Ours (Joe, 2026-11-17): the Interaction Menu's "Safe Tattoos". On (the default, GTA's rule): a tattoo takes
-- off the worn ones it overlaps. Off: they stay on. Kept per character in qbx metadata pd_safe_tattoos.
local function safeTattoos(src)
    local player = exports.qbx_core:GetPlayer(src)
    local v = player and player.PlayerData.metadata and player.PlayerData.metadata.pd_safe_tattoos
    return v ~= false
end

RegisterNetEvent('pd_tattoo:server:safe', function(on)
    local player = exports.qbx_core:GetPlayer(source)
    if player and type(on) == 'boolean' then player.Functions.SetMetaData('pd_safe_tattoos', on) end
end)

local BUY_COOLDOWN_MS = 150

local sessions = {}  -- source -> { shop, citizenid, sex }
local owned = {}     -- citizenid -> { [key] = worn (true) / bought but off (false) }
local busy = {}      -- citizenid -> true while a purchase is running
local lastBuy = {}   -- source -> GetGameTimer() of the last purchase attempt

-- ---- database --------------------------------------------------------------------------------------

local BODY = [[
          `citizenid` VARCHAR(50) NOT NULL,
          `tattoo` VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
          `current` TINYINT(1) NOT NULL DEFAULT 1,
          `price` INT UNSIGNED NOT NULL DEFAULT 0,
          `bought_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (`citizenid`, `tattoo`)]]

local ready = false
CreateThread(function()
    local withKey = ([[CREATE TABLE IF NOT EXISTS `pd_tattoo_owned` (%s,
      CONSTRAINT `fk_pd_tattoo_owned_player` FOREIGN KEY (`citizenid`) REFERENCES `players` (`citizenid`)
        ON DELETE CASCADE ON UPDATE CASCADE
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]):format(BODY)
    if not pcall(MySQL.query.await, withKey) then
        -- No foreign key possible (e.g. a collation mismatch): plain table instead. A deleted character's rows
        -- then stay behind, which is harmless (citizenids aren't reused).
        print('^3[pd_tattoo] could not create pd_tattoo_owned with a foreign key, creating it without^7')
        MySQL.query.await(('CREATE TABLE IF NOT EXISTS `pd_tattoo_owned` (%s) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci')
            :format(BODY))
    end
    ready = true
end)

local function stateOf(citizenid)
    local state = owned[citizenid]
    if state then return state end
    state = {}
    for _, row in ipairs(MySQL.query.await('SELECT tattoo, current FROM pd_tattoo_owned WHERE citizenid = ?', { citizenid }) or {}) do
        if Tattoo.tattoos[row.tattoo] then -- anything no longer sold is ignored, not deleted
            state[row.tattoo] = row.current == 1 or row.current == true
        end
    end
    owned[citizenid] = state
    return state
end

-- ---- helpers ---------------------------------------------------------------------------------------

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
end

local function sexOf(src)
    local ped = GetPlayerPed(src)
    return ped ~= 0 and Tattoo.MODELS[GetEntityModel(ped)] or nil
end

--- The tattoos worn, for this body, in a stable order.
local function wornList(state, sex)
    local list = {}
    for key, on in pairs(state) do
        local t = Tattoo.tattoos[key]
        if on and t and t.sex == sex then list[#list + 1] = key end
    end
    table.sort(list)
    return list
end

--- Every tattoo worn, whatever body it is for (the client puts on those of the body its ped has).
local function allWorn(state)
    local list = {}
    for key, on in pairs(state) do
        if on then list[#list + 1] = key end
    end
    table.sort(list)
    return list
end

--- What the client is told: worn keys and the keys bought but not worn (for this body), and all worn keys.
local function snapshot(state, sex)
    local off = {}
    for key, on in pairs(state) do
        local t = Tattoo.tattoos[key]
        if not on and t and t.sex == sex then off[#off + 1] = key end
    end
    table.sort(off)
    return { worn = wornList(state, sex), off = off, all = allWorn(state) }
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
        return nil, Tattoo.labels.TAT_AFF or "You can't afford that."
    end
    if not exports.qbx_core:RemoveMoney(src, account, price, reason) then return nil, 'The payment failed.' end
    return account
end

local function refund(src, account, price)
    if account and account ~= 'free' then exports.qbx_core:AddMoney(src, account, price, 'tattoo parlour refund') end
end

local function shopInUse(shopId, src)
    for other, s in pairs(sessions) do
        if other ~= src and s.shop == shopId then return true end
    end
    return false
end

--- The artist is pd_robbery's: is he serving (not being robbed, fighting, run off or dead)?
local function served(shop)
    return GetResourceState('pd_robbery') ~= 'started' or exports.pd_robbery:canServeAt(shop.artist.pos.xyz + vec3(0.0, 0.0, 1.0), 4.0)
end

-- ---- callbacks -------------------------------------------------------------------------------------

lib.callback.register('pd_tattoo:enter', function(src, shopId)
    local shop = type(shopId) == 'number' and Tattoo.shops[shopId]
    if not shop then return false, 'unknown shop' end
    if not ready then return false, 'The parlour is not open yet.' end
    if sessions[src] then return false, 'You are already browsing.' end

    local citizenid = citizenidOf(src)
    if not citizenid then return false, 'Your character is not loaded.' end
    local sex = sexOf(src)
    if not sex then return false, "The artist can't work on you looking like that." end

    local ped = GetPlayerPed(src)
    if ped == 0 or #(GetEntityCoords(ped) - shop.browse.xyz) > Tattoo.SERVER_ENTER_RANGE then
        return false, 'Stand by the chair to browse.'
    end
    if GetVehiclePedIsIn(ped, false) ~= 0 then return false, 'Get out of the vehicle first.' end
    if GetEntityHealth(ped) <= 0 then return false, 'You are dead.' end
    if GetPlayerWantedLevel(src) > 0 then return false, Tattoo.labels.SHOP_COPS or 'Lose the Cops.', 'cops' end
    if not served(shop) then return false, 'There is nobody to serve you.' end
    local player = exports.qbx_core:GetPlayer(src)
    if player.PlayerData.metadata.ishandcuffed or Player(src).state.invBusy then return false, 'You cannot shop right now.' end
    if shopInUse(shopId, src) then return false, 'The artist is busy with someone else.' end

    sessions[src] = { shop = shopId, citizenid = citizenid, sex = sex }
    local read, state = pcall(function() return snapshot(stateOf(citizenid), sex) end)
    if not read then                                     -- the database: the visit is let go, and the artist with it
        sessions[src] = nil
        print(('^1[pd_tattoo] %s: %s^7'):format(citizenid, tostring(state)))
        return false, 'You cannot shop right now.'
    end
    local cash, bank = money(src)
    return true, { state = state, version = Tattoo.version, sex = sex, cash = cash, bank = bank, safe = safeTattoos(src),
                   who = citizenid }
end)

--- Buys a tattoo (their price), or puts back on one bought before (their fee).
lib.callback.register('pd_tattoo:buy', function(src, key, expectedPrice, version)
    local session = sessions[src]
    if not session then return false, 'You are not in a parlour.' end
    if version ~= Tattoo.version then return false, 'The parlour stock changed. Leave and come back in.' end
    local t = type(key) == 'string' and Tattoo.tattoos[key]
    if not t or t.sex ~= session.sex or sexOf(src) ~= session.sex then return false, 'That is not done here.' end
    if not served(Tattoo.shops[session.shop]) then return false, 'There is nobody to serve you.' end

    local now = GetGameTimer()
    if lastBuy[src] and now - lastBuy[src] < BUY_COOLDOWN_MS then return false, 'Slow down.' end
    lastBuy[src] = now

    local citizenid = session.citizenid
    if busy[citizenid] then return false, 'Still processing your last purchase.' end
    busy[citizenid] = true

    local ok, result = pcall(function()
        local state = stateOf(citizenid)
        if state[key] == true then return { false, 'You already have that tattoo.' } end
        local price = state[key] == false and Tattoo.fee or t.price
        if price ~= expectedPrice or price < 0 then return { false, 'That price is out of date.' } end
        local account, why = pay(src, price, 'tattoo parlour')
        if not account then return { false, why } end
        -- Their overlap rule, unless the player switched Safe Tattoos off (pd_interaction; ours)
        local removed = safeTattoos(src) and Tattoo.removedBy(wornList(state, session.sex), key) or {}
        local done, err = pcall(function()
            MySQL.prepare.await([[INSERT INTO pd_tattoo_owned (citizenid, tattoo, current, price) VALUES (?, ?, 1, ?)
                ON DUPLICATE KEY UPDATE current = 1]], { citizenid, key, price })
            for _, other in ipairs(removed) do
                MySQL.prepare.await('UPDATE pd_tattoo_owned SET current = 0 WHERE citizenid = ? AND tattoo = ?', { citizenid, other })
            end
        end)
        if not done then
            refund(src, account, price)
            owned[citizenid] = nil -- read again from the database next time
            print(('^1[pd_tattoo] purchase error for %s: %s^7'):format(citizenid, tostring(err)))
            return { false, 'The purchase failed and you were refunded.' }
        end
        state[key] = true
        for _, other in ipairs(removed) do state[other] = false end
        return { true, { state = snapshot(state, session.sex), account = account, price = price, removed = removed } }
    end)
    busy[citizenid] = nil

    if not ok then
        print(('^1[pd_tattoo] purchase error for %s: %s^7'):format(citizenid, tostring(result)))
        return false, 'The purchase failed.'
    end
    if not result[1] then return false, result[2] end
    local cash, bank = money(src)
    result[2].cash, result[2].bank = cash, bank
    return true, result[2]
end)

--- Takes a worn tattoo off (free, as theirs). It stays bought: the fee puts it back on.
lib.callback.register('pd_tattoo:remove', function(src, key)
    local session = sessions[src]
    if not session then return false, 'You are not in a parlour.' end
    local citizenid = session.citizenid
    if busy[citizenid] then return false, 'Still processing your last purchase.' end
    local state = stateOf(citizenid)
    if type(key) ~= 'string' or state[key] ~= true then return false, 'You are not wearing that tattoo.' end
    busy[citizenid] = true
    local done, err = pcall(MySQL.prepare.await, 'UPDATE pd_tattoo_owned SET current = 0 WHERE citizenid = ? AND tattoo = ?',
        { citizenid, key })
    busy[citizenid] = nil
    if not done then
        print(('^1[pd_tattoo] remove error for %s: %s^7'):format(citizenid, tostring(err)))
        return false, 'That did not work.'
    end
    state[key] = false
    local cash, bank = money(src)
    return true, { state = snapshot(state, session.sex), cash = cash, bank = bank }
end)

--- The tattoos the character wears, for the client to put on its ped after loading in. All of them: at
--- that moment the ped may not have its freemode body yet.
lib.callback.register('pd_tattoo:worn', function(src)
    local citizenid = citizenidOf(src)
    if not citizenid or not ready then return nil end
    return allWorn(stateOf(citizenid))
end)

RegisterNetEvent('pd_tattoo:server:exit', function()
    sessions[source] = nil
end)

AddEventHandler('playerDropped', function()
    local src = source
    local citizenid = sessions[src] and sessions[src].citizenid or citizenidOf(src)
    sessions[src], lastBuy[src] = nil, nil
    if citizenid then owned[citizenid] = nil end
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    sessions[src] = nil
end)

-- Other resources (pd_robbery's view of the parlour, tests): is anyone being served at this shop?
exports('sessionAt', function(shopId)
    for src, s in pairs(sessions) do
        if s.shop == shopId then return src end
    end
    return nil
end)

-- Dev/testing (console only): what a character owns and wears, as the server holds it.
RegisterCommand('pd_tattoo_owned', function(source, args)
    if source ~= 0 then return end
    local src = tonumber(args[1]) or tonumber(GetPlayers()[1])
    local citizenid = src and citizenidOf(src)
    if not citizenid then return print('[pd_tattoo] no such player') end
    local list = {}
    for key, on in pairs(stateOf(citizenid)) do
        list[#list + 1] = ('%s%s'):format(Tattoo.tattoos[key] and Tattoo.tattoos[key].label or key, on and '' or ' (off)')
    end
    table.sort(list)
    print(('[pd_tattoo] %s (%s): %s'):format(citizenid, sexOf(src) or '?', table.concat(list, ', ')))
end, true)
