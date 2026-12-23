-- Shop sessions, ownership and purchases. Everything that touches money or the database is validated
-- here: the client only ever sends a shop id, an item key and the price it showed.

local MALE, FEMALE = joaat('mp_m_freemode_01'), joaat('mp_f_freemode_01')
local BUY_COOLDOWN_MS = 150

local sessions = {}   -- source -> { shop, spot, sex, citizenid }
local spotsInUse = {} -- "shopId:spot" -> source
local owned = {}      -- citizenid -> { [key] = true }
local buying = {}     -- citizenid -> true while a purchase is running
local lastBuy = {}    -- source -> GetGameTimer() of the last purchase attempt

-- ---- database --------------------------------------------------------------------------------------

CreateThread(function()
    local ok = pcall(MySQL.query.await, [[
        CREATE TABLE IF NOT EXISTS `pd_clothing_owned` (
          `citizenid` VARCHAR(50) NOT NULL,
          `item` VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
          `price` INT UNSIGNED NOT NULL DEFAULT 0,
          `bought_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (`citizenid`, `item`),
          CONSTRAINT `fk_pd_clothing_owned_player` FOREIGN KEY (`citizenid`)
            REFERENCES `players` (`citizenid`) ON DELETE CASCADE ON UPDATE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
    if not ok then
        -- No foreign key possible (e.g. a collation mismatch): plain table instead. Deleting a character
        -- then leaves its rows behind, which is harmless (citizenids aren't reused).
        print('^3[pd_clothing] could not create pd_clothing_owned with a foreign key, creating it without^7')
        MySQL.query.await([[
            CREATE TABLE IF NOT EXISTS `pd_clothing_owned` (
              `citizenid` VARCHAR(50) NOT NULL,
              `item` VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
              `price` INT UNSIGNED NOT NULL DEFAULT 0,
              `bought_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
              PRIMARY KEY (`citizenid`, `item`)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
    end
end)

local function ownedFor(citizenid)
    if not owned[citizenid] then
        local set = {}
        for _, row in ipairs(MySQL.query.await('SELECT item FROM pd_clothing_owned WHERE citizenid = ?', { citizenid }) or {}) do
            set[row.item] = true
        end
        owned[citizenid] = set
    end
    return owned[citizenid]
end

--- Drops the cached ownership of a character (it changed in the database: migrate.lua).
function Clothing.forgetOwned(citizenid)
    owned[citizenid] = nil
end

-- ---- helpers ---------------------------------------------------------------------------------------

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
end

local function sexOf(ped)
    local model = GetEntityModel(ped)
    if model == MALE then return 'm' end
    if model == FEMALE then return 'f' end
    return nil
end

local function endSession(src)
    local session = sessions[src]
    if not session then return end
    if session.spot then spotsInUse[('%d:%d'):format(session.shop, session.spot)] = nil end
    sessions[src] = nil
end

function Clothing.sessionOf(src) return sessions[src] end

--- Owned and starter keys of a character for a body (the interaction menu's accessories).
function Clothing.ownedKeys(citizenid, sex)
    local catalog = Clothing.catalog[sex]
    if not catalog then return nil end
    local keys = {}
    for key in pairs(ownedFor(citizenid)) do keys[#keys + 1] = key end
    for _, key in ipairs(catalog.starters) do keys[#keys + 1] = key end
    return table.concat(keys, '\n')
end

--- The apartment wardrobe's session (server/wardrobe.lua checks where the player is): owned clothes only.
function Clothing.openWardrobe(src, citizenid, ped)
    local sex = sexOf(ped)
    if not sex then return nil, 'Only your own character can change clothes.' end
    local catalog = Clothing.catalog[sex]
    if not catalog then return nil, 'No catalogue.' end
    sessions[src] = { wardrobe = true, sex = sex, citizenid = citizenid }
    local keys = {}
    for key in pairs(ownedFor(citizenid)) do keys[#keys + 1] = key end
    for _, key in ipairs(catalog.starters) do keys[#keys + 1] = key end
    return { sex = sex, owned = table.concat(keys, '\n'), version = catalog.version, cash = 0, bank = 0 }
end

--- The shop's assistant is pd_robbery's: is she serving (not being robbed, run off or dead)?
local function served(shop)
    return GetResourceState('pd_robbery') ~= 'started' or exports.pd_robbery:canServeAt(shop.circle, 15.0)
end

-- ---- callbacks -------------------------------------------------------------------------------------

lib.callback.register('pd_clothing:enter', function(src, shopId)
    local shop = type(shopId) == 'number' and Clothing.shops[shopId]
    if not shop then return false, 'unknown shop' end
    if sessions[src] then return false, 'You are already in a shop.' end

    local citizenid = citizenidOf(src)
    if not citizenid then return false, 'Your character is not loaded.' end

    local ped = GetPlayerPed(src)
    if ped == 0 or #(GetEntityCoords(ped) - shop.circle) > Clothing.SERVER_ENTER_RANGE then
        return false, 'Stand at the till to browse.'
    end
    if GetVehiclePedIsIn(ped, false) ~= 0 then return false, 'Get out of the vehicle first.' end
    if GetEntityHealth(ped) <= 0 then return false, 'You are dead.' end
    if GetPlayerWantedLevel(src) > 0 then return false, "The staff won't serve you while the police are after you." end
    if not served(shop) then return false, 'There is nobody to serve you.' end
    local player = exports.qbx_core:GetPlayer(src)
    if player.PlayerData.metadata.ishandcuffed or Player(src).state.invBusy then return false, 'You cannot shop right now.' end

    local sex = sexOf(ped)
    if not sex then return false, 'Only your own character can try on clothes.' end
    local catalog = Clothing.catalog[sex]
    if not catalog then return false, 'The shop is closed (no catalogue).' end

    -- Claim a changing spot before any database wait, so two players can't get the same one.
    local spot
    for i in ipairs(shop.spots) do
        local key = ('%d:%d'):format(shopId, i)
        if not spotsInUse[key] then
            spot = i
            spotsInUse[key] = src
            break
        end
    end
    if not spot then return false, 'Someone is already using the changing room. Try again in a moment.' end
    sessions[src] = { shop = shopId, spot = spot, sex = sex, citizenid = citizenid }

    local keys = {}
    local read, set = pcall(ownedFor, citizenid)
    if not read then                                     -- the database: the visit and the changing spot are let go
        endSession(src)
        print(('^1[pd_clothing] %s: %s^7'):format(citizenid, tostring(set)))
        return false, 'You cannot shop right now.'
    end
    for key in pairs(set) do keys[#keys + 1] = key end
    for _, key in ipairs(catalog.starters) do keys[#keys + 1] = key end

    return true, {
        spot = spot,
        sex = sex,
        owned = table.concat(keys, '\n'),
        version = catalog.version,
        cash = exports.qbx_core:GetMoney(src, 'cash') or 0,
        bank = exports.qbx_core:GetMoney(src, 'bank') or 0,
    }
end)

lib.callback.register('pd_clothing:buy', function(src, key, expectedPrice, version)
    local session = sessions[src]
    if not session or session.wardrobe then return false, 'You are not in a shop.' end
    local catalog = Clothing.catalog[session.sex]
    if version ~= catalog.version then return false, 'The shop stock changed. Leave and come back in.' end
    local item = type(key) == 'string' and catalog.items[key]
    if not item then return false, 'That item is not sold here.' end
    if item.tier ~= Clothing.shops[session.shop].tier then return false, 'That item is not sold in this shop.' end
    if item.price ~= expectedPrice or item.price <= 0 then return false, 'That price is out of date.' end
    if not served(Clothing.shops[session.shop]) then return false, 'There is nobody to serve you.' end

    local now = GetGameTimer()
    if lastBuy[src] and now - lastBuy[src] < BUY_COOLDOWN_MS then return false, 'Slow down.' end
    lastBuy[src] = now

    local citizenid = session.citizenid
    if buying[citizenid] then return false, 'Still processing your last purchase.' end
    buying[citizenid] = true

    local ok, result = pcall(function()
        local set = ownedFor(citizenid)
        if set[key] then return { false, 'You already own that.' } end

        local account
        if (exports.qbx_core:GetMoney(src, 'cash') or 0) >= item.price then
            account = 'cash'
        elseif (exports.qbx_core:GetMoney(src, 'bank') or 0) >= item.price then
            account = 'bank' -- checked here because bank is allowed to go negative
        else
            return { false, "You can't afford that." }
        end
        if not exports.qbx_core:RemoveMoney(src, account, item.price, 'clothing purchase') then
            return { false, 'The payment failed.' }
        end

        -- (a database error raises: found 2026-12-23, the money was gone and nothing given back)
        local done, inserted = pcall(MySQL.insert.await,
            'INSERT IGNORE INTO pd_clothing_owned (citizenid, item, price) VALUES (?, ?, ?)', { citizenid, key, item.price })
        if not done or inserted == nil then
            if not done then print(('^1[pd_clothing] purchase error for %s: %s^7'):format(citizenid, tostring(inserted))) end
            exports.qbx_core:AddMoney(src, account, item.price, 'clothing purchase refund')
            return { false, 'The purchase failed and you were refunded.' }
        end
        set[key] = true
        return { true, account }
    end)
    buying[citizenid] = nil

    if not ok then
        print(('^1[pd_clothing] purchase error for %s: %s^7'):format(citizenid, tostring(result)))
        return false, 'The purchase failed.'
    end
    if not result[1] then return false, result[2] end
    return true, {
        account = result[2],
        cash = exports.qbx_core:GetMoney(src, 'cash') or 0,
        bank = exports.qbx_core:GetMoney(src, 'bank') or 0,
    }
end)

RegisterNetEvent('pd_clothing:server:exit', function()
    endSession(source)
end)

AddEventHandler('playerDropped', function()
    local src = source
    local session = sessions[src]
    endSession(src)
    lastBuy[src] = nil
    if session then owned[session.citizenid] = nil end
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    endSession(src)
end)
