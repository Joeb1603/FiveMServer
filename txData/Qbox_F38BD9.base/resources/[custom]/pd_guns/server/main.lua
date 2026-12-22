-- Shop sessions, ownership and purchases. Everything that touches money or the database is validated
-- here: the client only ever sends a shop id, what it wants (a weapon key, an attachment name, a tint
-- number) and the price it showed. Prices and stock always come from this side's copy of the data.

local BUY_COOLDOWN_MS = 150
local AMMO_SYNC_COOLDOWN_MS = 5000

local sessions = {}  -- source -> { shop, locate, citizenid }
local owned = {}     -- citizenid -> { weapons = { [key] = { comps = { [name] = equipped }, tints = { [index] = equipped } } }, ammo = { [type] = n } }
local busy = {}      -- citizenid -> true while a purchase is running
local lastBuy = {}   -- source -> GetGameTimer() of the last purchase attempt
local lastSync = {}  -- source -> GetGameTimer() of the last ammo report

-- The most ammo of each type the game lets a ped carry (the largest among the weapons that take it).
local maxOfType = {}
for _, weapon in pairs(Guns.weapons) do
    if weapon.ammoType ~= 0 then
        maxOfType[weapon.ammoType] = math.max(maxOfType[weapon.ammoType] or 0, weapon.maxAmmo)
    end
end

-- ---- database --------------------------------------------------------------------------------------

local TABLES = {
    { name = 'pd_guns_owned', body = [[
          `citizenid` VARCHAR(50) NOT NULL,
          `weapon` VARCHAR(40) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
          `item` VARCHAR(60) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT '',
          `equipped` TINYINT(1) NOT NULL DEFAULT 1,
          `price` INT UNSIGNED NOT NULL DEFAULT 0,
          `bought_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (`citizenid`, `weapon`, `item`)]] },
    { name = 'pd_guns_ammo', body = [[
          `citizenid` VARCHAR(50) NOT NULL,
          `ammo_type` INT UNSIGNED NOT NULL,
          `amount` INT UNSIGNED NOT NULL DEFAULT 0,
          PRIMARY KEY (`citizenid`, `ammo_type`)]] },
}

local ready = false
CreateThread(function()
    for _, t in ipairs(TABLES) do
        local withKey = ([[CREATE TABLE IF NOT EXISTS `%s` (%s,
          CONSTRAINT `fk_%s_player` FOREIGN KEY (`citizenid`) REFERENCES `players` (`citizenid`)
            ON DELETE CASCADE ON UPDATE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]):format(t.name, t.body, t.name)
        if not pcall(MySQL.query.await, withKey) then
            -- No foreign key possible (e.g. a collation mismatch): plain table instead. Deleting a character
            -- then leaves its rows behind, which is harmless (citizenids aren't reused).
            print(('^3[pd_guns] could not create %s with a foreign key, creating it without^7'):format(t.name))
            MySQL.query.await(('CREATE TABLE IF NOT EXISTS `%s` (%s) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci')
                :format(t.name, t.body))
        end
    end
    ready = true
end)

local function stateOf(citizenid)
    local state = owned[citizenid]
    if state then return state end
    state = { weapons = {}, ammo = {} }
    for _, row in ipairs(MySQL.query.await('SELECT weapon, item, equipped FROM pd_guns_owned WHERE citizenid = ?', { citizenid }) or {}) do
        if Guns.weapons[row.weapon] then -- anything no longer sold is ignored, not deleted
            local w = state.weapons[row.weapon]
            if not w then
                w = { comps = {}, tints = {} }
                state.weapons[row.weapon] = w
            end
            local on = row.equipped == 1 or row.equipped == true
            local tint = row.item:match('^tint:(%d+)$')
            if tint then
                w.tints[tonumber(tint)] = on
            elseif row.item ~= '' then
                w.comps[row.item] = on
            end
        end
    end
    for _, row in ipairs(MySQL.query.await('SELECT ammo_type, amount FROM pd_guns_ammo WHERE citizenid = ?', { citizenid }) or {}) do
        state.ammo[row.ammo_type] = row.amount
    end
    owned[citizenid] = state
    return state
end

--- What the client is told: plain tables with string keys (ammo types and tint numbers as text, so
--- nothing turns into an array on the way).
local function snapshot(state)
    local out = { weapons = {}, ammo = {} }
    for key, w in pairs(state.weapons) do
        local tints = {}
        for index, on in pairs(w.tints) do tints[tostring(index)] = on end
        out.weapons[key] = { comps = w.comps, tints = tints }
    end
    for ammoType, amount in pairs(state.ammo) do out.ammo[tostring(ammoType)] = amount end
    return out
end

local function saveAmmo(citizenid, ammoType, amount)
    MySQL.prepare.await('INSERT INTO pd_guns_ammo (citizenid, ammo_type, amount) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE amount = VALUES(amount)',
        { citizenid, ammoType, amount })
end

-- ---- helpers ---------------------------------------------------------------------------------------

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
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

local function refund(src, account, price)
    if account and account ~= 'free' then exports.qbx_core:AddMoney(src, account, price, 'gun shop refund') end
end

local function clampAmmo(ammoType, amount)
    amount = math.floor(tonumber(amount) or 0)
    return math.max(0, math.min(maxOfType[ammoType] or 0, amount))
end

--- Sets one row's equipped flag and clears it on the others in `siblings` (same attachment point / other tints).
local function setEquipped(citizenid, weaponKey, item, on, siblings)
    if #siblings > 0 then
        local marks = {}
        for i = 1, #siblings do marks[i] = '?' end
        local args = { citizenid, weaponKey }
        for _, name in ipairs(siblings) do args[#args + 1] = name end
        MySQL.update.await(('UPDATE pd_guns_owned SET equipped = 0 WHERE citizenid = ? AND weapon = ? AND item IN (%s)')
            :format(table.concat(marks, ',')), args)
    end
    if item then
        MySQL.update.await('UPDATE pd_guns_owned SET equipped = ? WHERE citizenid = ? AND weapon = ? AND item = ?',
            { on and 1 or 0, citizenid, weaponKey, item })
    end
end

--- The owned attachments of the same type as `comp` that are on (they come off when it goes on).
local function equippedSiblings(w, weaponKey, comp)
    local names = {}
    for name, on in pairs(w.comps) do
        local other = Guns.components[weaponKey].byName[name]
        if on and name ~= comp.name and other and other.modType == comp.modType then names[#names + 1] = name end
    end
    return names
end

local function otherTints(w, index)
    local items, indexes = {}, {}
    for other, on in pairs(w.tints) do
        if on and other ~= index then
            items[#items + 1] = ('tint:%d'):format(other)
            indexes[#indexes + 1] = other
        end
    end
    return items, indexes
end

-- ---- what can be bought ----------------------------------------------------------------------------
-- Each returns false + a reason, or the price and a function that records the purchase (run after the
-- payment went through; it returns the extra fields for the client).

local buyers = {}

function buyers.weapon(_, state, citizenid, key, _, ammoNow)
    local weapon = Guns.weapons[key]
    if not weapon or weapon.kind == 'armour' then return false, 'That is not sold here.' end
    local ammoType = weapon.ammoType
    if weapon.kind == 'nade' then
        local have = clampAmmo(ammoType, ammoNow)
        if have >= weapon.maxAmmo then return false, 'You cannot carry any more of those.' end
        return weapon.price, function()
            MySQL.insert.await('INSERT IGNORE INTO pd_guns_owned (citizenid, weapon, item, price) VALUES (?, ?, ?, ?)',
                { citizenid, key, '', weapon.price })
            state.weapons[key] = state.weapons[key] or { comps = {}, tints = {} }
            state.ammo[ammoType] = have + 1
            saveAmmo(citizenid, ammoType, have + 1)
            return { setAmmo = { [tostring(ammoType)] = have + 1 } }
        end
    end
    if weapon.kind == 'parachute' then
        -- Used up when opened, so it isn't kept as owned: the client only offers it while the ped has none.
        return weapon.price, function() return { give = key } end
    end
    if state.weapons[key] then return false, 'You already own that.' end
    return weapon.price, function()
        local inserted = MySQL.insert.await('INSERT IGNORE INTO pd_guns_owned (citizenid, weapon, item, price) VALUES (?, ?, ?, ?)',
            { citizenid, key, '', weapon.price })
        if inserted == nil then return nil end
        state.weapons[key] = { comps = {}, tints = {} }
        if ammoType ~= 0 and weapon.givenAmmo > 0 then
            local amount = clampAmmo(ammoType, clampAmmo(ammoType, ammoNow) + weapon.givenAmmo)
            state.ammo[ammoType] = amount
            saveAmmo(citizenid, ammoType, amount)
            return { setAmmo = { [tostring(ammoType)] = amount } }
        end
        return {}
    end
end

-- Ours (Joe, 2026-11-17: "option to buy max sticky bombs"): a throwable filled up to what the game lets you
-- carry, each one at the single price (theirs only sells throwables one at a time).
function buyers.nadefull(_, state, citizenid, key, _, ammoNow)
    local weapon = Guns.weapons[key]
    if not weapon or weapon.kind ~= 'nade' then return false, 'That is not sold here.' end
    local ammoType = weapon.ammoType
    local have = clampAmmo(ammoType, ammoNow)
    if have >= weapon.maxAmmo then return false, 'You cannot carry any more of those.' end
    local count = weapon.maxAmmo - have
    return weapon.price * count, function()
        MySQL.insert.await('INSERT IGNORE INTO pd_guns_owned (citizenid, weapon, item, price) VALUES (?, ?, ?, ?)',
            { citizenid, key, '', weapon.price })
        state.weapons[key] = state.weapons[key] or { comps = {}, tints = {} }
        state.ammo[ammoType] = weapon.maxAmmo
        saveAmmo(citizenid, ammoType, weapon.maxAmmo)
        return { setAmmo = { [tostring(ammoType)] = weapon.maxAmmo } }
    end
end

-- Their "Full Ammo" (GET_AMMO_MULTIPLIER_FOR_FULL_AMMO, story mode): as many packs as it takes to fill
-- up (at least one), each at the pack's price; the last one may overfill (the game caps it).
function buyers.ammofull(_, state, citizenid, key, _, ammoNow)
    local weapon = Guns.weapons[key]
    if not weapon or weapon.ammoPrice <= 0 or weapon.ammoCount <= 0 or weapon.kind == 'nade' or weapon.kind == 'petrol' then
        return false, 'There is no ammo to buy for that.'
    end
    if not state.weapons[key] then return false, 'You do not own that weapon.' end
    local have = clampAmmo(weapon.ammoType, ammoNow)
    if have >= weapon.maxAmmo then return false, 'You cannot carry any more ammo for that.' end
    local need, packs = weapon.maxAmmo - have, 1
    while need > weapon.ammoCount do
        packs = packs + 1
        need = need - weapon.ammoCount
    end
    return weapon.ammoPrice * packs, function()
        local amount = clampAmmo(weapon.ammoType, math.min(weapon.maxAmmo, have + weapon.ammoCount * packs))
        state.ammo[weapon.ammoType] = amount
        saveAmmo(citizenid, weapon.ammoType, amount)
        return { setAmmo = { [tostring(weapon.ammoType)] = amount } }
    end
end

function buyers.ammo(_, state, citizenid, key, _, ammoNow)
    local weapon = Guns.weapons[key]
    if not weapon or weapon.ammoPrice <= 0 or weapon.ammoCount <= 0 or weapon.kind == 'nade' then
        return false, 'There is no ammo to buy for that.'
    end
    if not state.weapons[key] then return false, 'You do not own that weapon.' end
    local have = clampAmmo(weapon.ammoType, ammoNow)
    if have >= weapon.maxAmmo then return false, 'You cannot carry any more ammo for that.' end
    return weapon.ammoPrice, function()
        local amount = clampAmmo(weapon.ammoType, math.min(weapon.maxAmmo, have + weapon.ammoCount))
        state.ammo[weapon.ammoType] = amount
        saveAmmo(citizenid, weapon.ammoType, amount)
        return { setAmmo = { [tostring(weapon.ammoType)] = amount } }
    end
end

function buyers.comp(_, state, citizenid, key, name)
    local set = Guns.components[key]
    local comp = set and type(name) == 'string' and set.byName[name]
    if not comp then return false, 'That attachment is not sold for this weapon.' end
    local w = state.weapons[key]
    if not w then return false, 'You do not own that weapon.' end
    if comp.default or w.comps[name] ~= nil then return false, 'You already own that.' end
    return comp.price, function()
        local inserted = MySQL.insert.await('INSERT IGNORE INTO pd_guns_owned (citizenid, weapon, item, price) VALUES (?, ?, ?, ?)',
            { citizenid, key, name, comp.price })
        if inserted == nil then return nil end
        local siblings = equippedSiblings(w, key, comp)
        setEquipped(citizenid, key, nil, false, siblings)
        for _, other in ipairs(siblings) do w.comps[other] = false end
        w.comps[name] = true
        return { weapon = key, removed = siblings } -- what it replaces comes off the gun
    end
end

function buyers.tint(_, state, citizenid, key, index)
    index = tonumber(index)
    local tint = index and Guns.tints[key] and Guns.tints[key][index]
    if not tint then return false, 'That tint is not sold for this weapon.' end
    local w = state.weapons[key]
    if not w then return false, 'You do not own that weapon.' end
    if index == 0 or w.tints[index] ~= nil then return false, 'You already own that.' end
    return tint.price, function()
        local inserted = MySQL.insert.await('INSERT IGNORE INTO pd_guns_owned (citizenid, weapon, item, price) VALUES (?, ?, ?, ?)',
            { citizenid, key, ('tint:%d'):format(index), tint.price })
        if inserted == nil then return nil end
        local items, indexes = otherTints(w, index)
        setEquipped(citizenid, key, nil, false, items)
        for _, other in ipairs(indexes) do w.tints[other] = false end
        w.tints[index] = true
        return {}
    end
end

function buyers.armour(src, _, _, key)
    local weapon = Guns.weapons[key]
    if not weapon or weapon.kind ~= 'armour' then return false, 'That is not sold here.' end
    local ped = GetPlayerPed(src)
    if GetPedArmour(ped) >= weapon.armour then return false, 'You are already wearing armour as good as that.' end
    return weapon.price, function()
        SetPedArmour(ped, weapon.armour)
        return { armour = weapon.armour }
    end
end

--- The clerk is pd_robbery's: is he serving (not being robbed, fighting, run off or dead)?
local function served(shop)
    return GetResourceState('pd_robbery') ~= 'started' or exports.pd_robbery:canServeAt(shop.clerk.pos.xyz + vec3(0.0, 0.0, 1.0), 4.0)
end

-- ---- callbacks -------------------------------------------------------------------------------------

lib.callback.register('pd_guns:enter', function(src, shopId, locateIndex)
    local shop = type(shopId) == 'number' and Guns.shops[shopId]
    local locate = shop and type(locateIndex) == 'number' and shop.locates[locateIndex]
    if not locate then return false, 'unknown shop' end
    if not ready then return false, 'The shop is not open yet.' end
    if sessions[src] then return false, 'You are already browsing.' end

    local citizenid = citizenidOf(src)
    if not citizenid then return false, 'Your character is not loaded.' end

    local ped = GetPlayerPed(src)
    if ped == 0 or #(GetEntityCoords(ped) - locate.pos) > Guns.SERVER_ENTER_RANGE then
        return false, 'Stand at the counter to browse.'
    end
    if GetVehiclePedIsIn(ped, false) ~= 0 then return false, 'Get out of the vehicle first.' end
    if GetEntityHealth(ped) <= 0 then return false, 'You are dead.' end
    if GetPlayerWantedLevel(src) > 0 then return false, "The clerk won't serve you while the police are after you.", 'cops' end
    if Player(src).state.pdMission then return false, 'You cannot shop right now.' end   -- (a heist run is sealed off: pd_core/shared/run.lua)
    if not served(shop) then return false, 'There is nobody to serve you.' end
    local player = exports.qbx_core:GetPlayer(src)
    if player.PlayerData.metadata.ishandcuffed or Player(src).state.invBusy then return false, 'You cannot shop right now.' end

    sessions[src] = { shop = shopId, locate = locateIndex, citizenid = citizenid }
    local read, state = pcall(function() return snapshot(stateOf(citizenid)) end)
    if not read then                                     -- the database: not left "browsing" for good
        sessions[src] = nil
        print(('^1[pd_guns] %s: %s^7'):format(citizenid, tostring(state)))
        return false, 'You cannot shop right now.'
    end
    local cash, bank = money(src)
    return true, { state = state, version = Guns.version, cash = cash, bank = bank }
end)

--- kind = weapon | ammo | comp | tint | armour; key = weapon key; sub = attachment name or tint number;
--- ammoNow = the rounds of that weapon's ammo type the ped holds right now (clamped here).
lib.callback.register('pd_guns:buy', function(src, kind, key, sub, expectedPrice, version, ammoNow)
    local session = sessions[src]
    if not session then return false, 'You are not in a shop.' end
    if version ~= Guns.version then return false, 'The shop stock changed. Leave and come back in.' end
    local buyer = type(kind) == 'string' and buyers[kind]
    if not buyer or type(key) ~= 'string' then return false, 'That is not sold here.' end
    local atArmour = Guns.shops[session.shop].locates[session.locate].kind == 'armour'
    if atArmour ~= (kind == 'armour') then return false, 'That is not sold at this counter.' end
    if not served(Guns.shops[session.shop]) then return false, 'There is nobody to serve you.' end

    local now = GetGameTimer()
    if lastBuy[src] and now - lastBuy[src] < BUY_COOLDOWN_MS then return false, 'Slow down.' end
    lastBuy[src] = now

    local citizenid = session.citizenid
    if busy[citizenid] then return false, 'Still processing your last purchase.' end
    busy[citizenid] = true

    local ok, result = pcall(function()
        local state = stateOf(citizenid)
        local price, record = buyer(src, state, citizenid, key, sub, ammoNow)
        if not price then return { false, record } end
        if price ~= expectedPrice or price < 0 then return { false, 'That price is out of date.' } end
        local account, why = pay(src, price, 'gun shop purchase')
        if not account then return { false, why } end
        local done, extra = pcall(record)
        if not done or extra == nil then
            refund(src, account, price)
            if not done then print(('^1[pd_guns] purchase error for %s: %s^7'):format(citizenid, tostring(extra))) end
            return { false, 'The purchase failed and you were refunded.' }
        end
        extra.account = account
        extra.state = snapshot(state)
        return { true, extra }
    end)
    busy[citizenid] = nil

    if not ok then
        print(('^1[pd_guns] purchase error for %s: %s^7'):format(citizenid, tostring(result)))
        return false, 'The purchase failed.'
    end
    if not result[1] then return false, result[2] end
    local cash, bank = money(src)
    result[2].cash, result[2].bank = cash, bank
    return true, result[2]
end)

--- Puts an owned attachment or tint on or off (free). item = attachment name, or 'tint:<n>'.
lib.callback.register('pd_guns:equip', function(src, key, item, on)
    local session = sessions[src]
    if not session then return false, 'You are not in a shop.' end
    if type(key) ~= 'string' or type(item) ~= 'string' then return false, 'unknown item' end
    local citizenid = session.citizenid
    if busy[citizenid] then return false, 'Still processing your last purchase.' end
    local state = stateOf(citizenid)
    local w = state.weapons[key]
    if not w then return false, 'You do not own that weapon.' end
    on = on == true

    busy[citizenid] = true
    local ok, result = pcall(function()
        local removed = {}
        local tint = tonumber(item:match('^tint:(%d+)$'))
        if tint then
            if tint ~= 0 and w.tints[tint] == nil then return { false, 'You do not own that tint.' } end
            if not on then tint = 0 end -- taking a tint off means back to the standard finish
            local items, indexes = otherTints(w, tint)
            setEquipped(citizenid, key, tint ~= 0 and ('tint:%d'):format(tint) or nil, true, items)
            for _, other in ipairs(indexes) do w.tints[other] = false end
            if tint ~= 0 then w.tints[tint] = true end
        else
            local comp = Guns.components[key] and Guns.components[key].byName[item]
            if not comp or w.comps[item] == nil then return { false, 'You do not own that attachment.' } end
            local siblings = on and equippedSiblings(w, key, comp) or {}
            setEquipped(citizenid, key, item, on, siblings)
            for _, other in ipairs(siblings) do
                w.comps[other] = false
                removed[#removed + 1] = other
            end
            w.comps[item] = on
            if not on then removed[#removed + 1] = item end
        end
        return { true, { state = snapshot(state), removed = removed, weapon = key } }
    end)
    busy[citizenid] = nil
    if not ok then
        print(('^1[pd_guns] equip error for %s: %s^7'):format(citizenid, tostring(result)))
        return false, 'That did not work.'
    end
    if not result[1] then return false, result[2] end
    return true, result[2]
end)

--- What the character owns, for the client to put on its ped after loading in or respawning.
lib.callback.register('pd_guns:loadout', function(src)
    local citizenid = citizenidOf(src)
    if not citizenid or not ready then return nil end
    return snapshot(stateOf(citizenid))
end)

--- The client's ammo counts for the ammo types of weapons it owns (shots fired, pickups). Kept so the
--- count survives a reconnect; clamped to what the game lets a ped carry.
RegisterNetEvent('pd_guns:server:ammo', function(counts)
    local src = source
    if type(counts) ~= 'table' then return end
    if Player(src).state.pdMission then return end          -- (rounds fired in a heist run are the run's kit, not saved)
    local now = GetGameTimer()
    if lastSync[src] and now - lastSync[src] < AMMO_SYNC_COOLDOWN_MS then return end
    lastSync[src] = now
    local citizenid = citizenidOf(src)
    if not citizenid or not ready or busy[citizenid] then return end
    local state = stateOf(citizenid)
    local mine = {}
    for key in pairs(state.weapons) do
        local ammoType = Guns.weapons[key].ammoType
        if ammoType ~= 0 then mine[ammoType] = true end
    end
    for text, amount in pairs(counts) do
        local ammoType = tonumber(text)
        if ammoType and mine[ammoType] then
            amount = clampAmmo(ammoType, amount)
            if state.ammo[ammoType] ~= amount then
                state.ammo[ammoType] = amount
                saveAmmo(citizenid, ammoType, amount)
            end
        end
    end
end)

RegisterNetEvent('pd_guns:server:exit', function()
    sessions[source] = nil
end)

AddEventHandler('playerDropped', function()
    local src = source
    local citizenid = sessions[src] and sessions[src].citizenid or citizenidOf(src)
    sessions[src], lastBuy[src], lastSync[src] = nil, nil, nil
    if citizenid then owned[citizenid] = nil end
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    sessions[src] = nil
end)

-- Dev/testing (console only): what a character owns, as the server holds it.
RegisterCommand('pd_guns_owned', function(source, args)
    if source ~= 0 then return end
    local src = tonumber(args[1]) or tonumber(GetPlayers()[1])
    local citizenid = src and citizenidOf(src)
    if not citizenid then return print('[pd_guns] no such player') end
    print(('[pd_guns] %s: %s'):format(citizenid, json.encode(snapshot(stateOf(citizenid)))))
end, true)
