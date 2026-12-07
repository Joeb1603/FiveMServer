-- What each character owns, with their rules (net_realty_new.sch, appInternet.sc BUY_MP_PROPERTY_FROM_WEBSITE):
--   * apartments and garages go in their owned slots 0-4, 7, 23, 24, 27, 28 (Prop.APT_SLOTS), in that order;
--   * buying with every slot so far filled offers the next empty slot (SETUP_REPLACE_PROPERTY_MENU), or
--     trading one in for half what was paid (GET_VALUE_OF_CURRENTLY_OWNED_PROPERTY: ROUND(value * 0.5));
--   * the price is CEIL(mpProperties[p].iValue * fPropertyMultiplier), the multiplier's default being 1.0;
--     a custom apartment's style is chosen at purchase at no extra cost.
-- Each player's owned list is published as the replicated player state bag `pdOwned` ({ {s, p, v}, ... }),
-- which every client reads for their blips, buzzers and "does anyone own a property in this building".

Owned = {}

local PROPERTY_MULTIPLIER = 1.0       -- g_sMPTunables.fPropertyMultiplier (MP_globals_Tunables.sch default)
local cache = {}                      -- citizenid -> { [slot] = { property, variation, value } }

local function citizenidOf(src)
    local player = exports.qbx_core:GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid
end
Owned.citizenidOf = citizenidOf

function Owned.price(property)
    return math.ceil(Prop.value(property) * PROPERTY_MULTIPLIER)
end

function Owned.get(citizenid)
    local list = cache[citizenid]
    if list then return list end
    DB.wait()
    list = {}
    for _, row in ipairs(MySQL.query.await('SELECT slot, property, variation, value FROM pd_property_owned WHERE citizenid = ?',
        { citizenid }) or {}) do
        if Prop.SOLD[row.property] then
            list[row.slot] = { property = row.property, variation = row.variation, value = row.value }
        end
    end
    cache[citizenid] = list
    return list
end

--- The slot holding `property` for this character, or nil.
function Owned.slotOf(citizenid, property)
    for slot, entry in pairs(Owned.get(citizenid)) do
        if entry.property == property then return slot end
    end
end

--- Their trade-in value of an owned slot.
function Owned.tradeIn(citizenid, slot)
    local entry = Owned.get(citizenid)[slot]
    return entry and math.floor(entry.value * 0.5 + 0.5) or 0
end

--- The slots their replace menu offers, in its order: every owned slot (trade in), and an empty slot when
--- the slot before it in their order is filled (slot 0 when nothing is owned).
function Owned.offeredSlots(citizenid)
    local list = Owned.get(citizenid)
    local out = {}
    for i, slot in ipairs(Prop.APT_SLOTS) do
        if list[slot] then
            out[#out + 1] = { slot = slot, owned = list[slot] }
        else
            local before = Prop.APT_SLOTS[i - 1]
            if i == 1 or (before and list[before]) then
                out[#out + 1] = { slot = slot }
            end
        end
    end
    return out
end

function Owned.publish(src)
    local citizenid = citizenidOf(src)
    local out = {}
    if citizenid then
        for slot, entry in pairs(Owned.get(citizenid)) do
            -- t: what selling it pays (Dynasty 8 shows it on an owned listing)
            out[#out + 1] = { s = slot, p = entry.property, v = entry.variation, t = Owned.tradeIn(citizenid, slot) }
        end
        table.sort(out, function(a, b) return a.s < b.s end)
    end
    Player(src).state:set('pdOwned', out, true)
end

--- Every player (source) owning `property`, and for which slot.
function Owned.ownersOf(property)
    local out = {}
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        for _, e in ipairs(Player(src).state.pdOwned or {}) do
            if e.p == property then out[#out + 1] = { src = src, slot = e.s } end
        end
    end
    return out
end

local function variationOk(property, variation)
    local max = Prop.t('GET_MAX_INTERIOR_VARIATIONS_FOR_PROPERTY', property) or 0
    if max == 0 then return variation == 0 end
    if variation < 1 or variation > max then return false end
    return Prop.t('DISABLE_INTERIOR_VARIATION', variation - 1, property) ~= true
end

--- Write `property` into `slot` for the player (after the money is taken). Returns the replaced entry.
local function store(citizenid, slot, property, variation, value)
    local list = Owned.get(citizenid)
    local old = list[slot]
    MySQL.query.await([[INSERT INTO pd_property_owned (citizenid, slot, property, variation, value) VALUES (?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE property = VALUES(property), variation = VALUES(variation), value = VALUES(value),
        bought_at = CURRENT_TIMESTAMP]], { citizenid, slot, property, variation, value })
    list[slot] = { property = property, variation = variation, value = value }
    return old
end

-- One purchase or sale per character at a time. Both wait on the database between taking the money and
-- writing the slot, so two sent at once could otherwise both trade in (or sell) the same property.
local busy = {}

--- Runs fn(citizenid, ...) with the character's purchase lock held. Returns false, 'NOT_SAFE' when they
--- already have one under way (or fn raised).
local function locked(src, fn, ...)
    local citizenid = citizenidOf(src)
    if not citizenid or busy[citizenid] then return false, 'NOT_SAFE' end
    busy[citizenid] = true
    local ok, a, b = pcall(fn, src, citizenid, ...)
    busy[citizenid] = nil
    if not ok then
        print(('^1[pd_property] %s^7'):format(tostring(a)))
        return false, 'NOT_SAFE'
    end
    return a, b
end
Owned.locked = locked

local function buy(src, citizenid, property, slot, variation)
    property, variation = tonumber(property), tonumber(variation) or 0
    if not property or not Prop.SOLD[property] then return false, 'NOT_SAFE' end
    if not variationOk(property, variation) then return false, 'NOT_SAFE' end
    if Owned.slotOf(citizenid, property) then return false, 'ALREADY_OWNED' end
    local list = Owned.get(citizenid)
    if slot == nil then
        if next(list) ~= nil then return false, 'NEED_SLOT' end
        slot = Prop.APT_SLOTS[1]
    end
    slot = tonumber(slot)
    local offered = false
    for _, o in ipairs(Owned.offeredSlots(citizenid)) do
        if o.slot == slot then offered = true end
    end
    if not offered then return false, 'NOT_SAFE' end
    if Instances and Instances.anyoneIn(citizenid, slot) and list[slot] then return false, 'OCCUPIED' end

    local price = Owned.price(property)
    local tradeIn = Owned.tradeIn(citizenid, slot)
    local player = exports.qbx_core:GetPlayer(src)
    local cash, bank = player.PlayerData.money.cash or 0, player.PlayerData.money.bank or 0
    -- Their check: NETWORK_CAN_SPEND_MONEY(price - trade-in) with wallet and bank together.
    local due = price - tradeIn
    if due > cash + bank then return false, 'NO_MONEY' end
    local fromCash = math.min(math.max(due, 0), cash)
    local fromBank = math.max(due, 0) - fromCash
    if fromCash > 0 and not player.Functions.RemoveMoney('cash', fromCash, 'pd-property-buy') then return false, 'NO_MONEY' end
    if fromBank > 0 and not player.Functions.RemoveMoney('bank', fromBank, 'pd-property-buy') then
        if fromCash > 0 then player.Functions.AddMoney('cash', fromCash, 'pd-property-refund') end
        return false, 'NO_MONEY'
    end
    if due < 0 then player.Functions.AddMoney('bank', -due, 'pd-property-trade-in') end
    local ok, old = pcall(store, citizenid, slot, property, variation, price)
    if not ok then
        if fromCash > 0 then player.Functions.AddMoney('cash', fromCash, 'pd-property-refund') end
        if fromBank > 0 then player.Functions.AddMoney('bank', fromBank, 'pd-property-refund') end
        if due < 0 then player.Functions.RemoveMoney('bank', -due, 'pd-property-refund') end
        print(('^1[pd_property] purchase write failed for %s: %s^7'):format(citizenid, tostring(old)))
        return false, 'NOT_SAFE'
    end
    if old and Instances then Instances.closeFor(citizenid, slot, 'traded') end
    if old and Garage then Garage.tradedIn(citizenid, slot, old.property, property) end
    Owned.publish(src)
    -- A new garage takes the cars waiting in vehicle storage.
    if Storage then Storage.fill(citizenid, src) end
    return true, { slot = slot, price = price, tradeIn = tradeIn, replaced = old and old.property or nil }
end

--- A purchase, checked as theirs. `slot` is the one the player picked in their replace menu (or nil when
--- nothing is owned yet: slot 0). Returns true, or false and their failure reason (MPSFR_*).
function Owned.buy(src, property, slot, variation)
    return locked(src, buy, property, slot, variation)
end

-- ---- selling (ours: Online only has the trade-in) -------------------------------------------------------

local SELL_COOLDOWN_MS = 2000
local lastSell = {}

--- What selling an owned slot would give and do: { slot, property, price, cars, moved, stored } or nil.
function Owned.sellInfo(citizenid, slot)
    local entry = Owned.get(citizenid)[slot]
    if not entry then return nil end
    local cars = Garage and #Garage.vehiclesOf(citizenid, slot) or 0
    local moved, stored = 0, 0
    if Garage and cars > 0 then moved, stored = Garage.saleOutcome(citizenid, slot) end
    return { slot = slot, property = entry.property, price = Owned.tradeIn(citizenid, slot), cars = cars,
             moved = moved, stored = stored }
end

local function sell(src, citizenid, slot, how)
    slot = math.tointeger(tonumber(slot))
    if not slot then return false, 'NOT_SAFE' end
    local now = GetGameTimer()
    if lastSell[src] and now - lastSell[src] < SELL_COOLDOWN_MS then return false, 'NOT_SAFE' end
    local list = Owned.get(citizenid)
    local entry = list[slot]
    if not entry then return false, 'NOT_OWNED' end
    local ped = GetPlayerPed(src)
    if ped == 0 or GetEntityHealth(ped) <= 0 then return false, 'NOT_SAFE' end
    if (Player(src).state.pdWanted or 0) > 0 then return false, 'WANTED' end
    local inst = Instances and Instances.of(src)
    if how == 'menu' then
        if not inst or inst.owner ~= citizenid or inst.slot ~= slot or Player(src).state.pdProperty == nil
            or Player(src).state.pdProperty.guest then
            return false, 'NOT_SAFE'
        end
    elseif how == 'web' then
        if inst and inst.owner == citizenid and inst.slot == slot then return false, 'NOT_SAFE' end
    else
        return false, 'NOT_SAFE'
    end
    lastSell[src] = now
    local price = Owned.tradeIn(citizenid, slot)
    local player = exports.qbx_core:GetPlayer(src)
    local ok, err = pcall(MySQL.query.await, 'DELETE FROM pd_property_owned WHERE citizenid = ? AND slot = ?', { citizenid, slot })
    if not ok then
        print(('^1[pd_property] sale write failed for %s: %s^7'):format(citizenid, tostring(err)))
        return false, 'NOT_SAFE'
    end
    list[slot] = nil
    if Instances then Instances.closeFor(citizenid, slot, 'sold') end
    local moved, stored = 0, 0
    if Garage then moved, stored = Garage.sold(citizenid, slot) end
    if price > 0 then player.Functions.AddMoney('bank', price, 'pd-property-sale') end
    Owned.publish(src)
    if Storage then Storage.fill(citizenid, src) end
    return true, { slot = slot, property = entry.property, price = price, moved = moved, stored = stored }
end

--- Sell an owned slot for half what was paid (the trade-in value), to the bank. how: 'menu' (the owner
--- inside it, the Interaction Menu) or 'web' (Dynasty 8, from outside it). Anyone inside is walked out;
--- its cars go to free spots in the other garages, else into vehicle storage.
function Owned.sell(src, slot, how)
    return locked(src, sell, slot, how)
end

lib.callback.register('pd_property:sellInfo', function(src, slot)
    local citizenid = citizenidOf(src)
    slot = math.tointeger(tonumber(slot))
    return citizenid and slot and Owned.sellInfo(citizenid, slot) or nil
end)

lib.callback.register('pd_property:sell', function(src, slot, how)
    local ok, result = Owned.sell(src, slot, how)
    if ok then return { ok = true, price = result.price, property = result.property, moved = result.moved, stored = result.stored } end
    return { ok = false, reason = result }
end)

AddEventHandler('playerDropped', function() lastSell[source] = nil end)

--- Dev / test menu: give a property for free (pd_core's test menu, devexec). Picks the first offered slot.
function Owned.grant(src, property, variation)
    local citizenid = citizenidOf(src)
    property = tonumber(property)
    if not citizenid or not property or not Prop.SOLD[property] then return false end
    if Owned.slotOf(citizenid, property) then Owned.publish(src) return true end
    variation = tonumber(variation) or (Prop.isCustom(property) and 1 or 0)
    if not variationOk(property, variation) then return false end
    local slot
    for _, o in ipairs(Owned.offeredSlots(citizenid)) do
        if not o.owned then slot = o.slot break end
    end
    if not slot then return false end
    store(citizenid, slot, property, variation, Owned.price(property))
    Owned.publish(src)
    if Storage then Storage.fill(citizenid, src) end
    return true, slot
end
exports('devGrant', function(src, property, variation) return Owned.grant(src, property, variation) end)

--- Dev (tools/playtest/drivein_sweep.py): give back one property granted for a test, with nothing paid back; anyone
--- inside is walked out and its cars go where a sale sends them.
exports('devRevoke', function(src, property)
    local citizenid = citizenidOf(src)
    local slot = citizenid and Owned.slotOf(citizenid, tonumber(property))
    if not slot then return false end
    MySQL.query.await('DELETE FROM pd_property_owned WHERE citizenid = ? AND slot = ?', { citizenid, slot })
    Owned.get(citizenid)[slot] = nil
    if Instances then Instances.closeFor(citizenid, slot, 'sold') end
    if Garage then Garage.sold(citizenid, slot) end
    Owned.publish(src)
    return true
end)

--- Dev: remove everything a character owns (cars stay in player_vehicles).
function Owned.clear(src)
    local citizenid = citizenidOf(src)
    if not citizenid then return false end
    MySQL.query.await('DELETE FROM pd_property_owned WHERE citizenid = ?', { citizenid })
    cache[citizenid] = nil
    Owned.publish(src)
    return true
end

RegisterNetEvent('QBCore:Server:OnPlayerLoaded', function()
    local src = source
    Owned.publish(src)
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    Player(src).state:set('pdOwned', {}, true)
end)

AddEventHandler('playerDropped', function()
    local citizenid = citizenidOf(source)
    if citizenid then cache[citizenid] = nil end
end)

CreateThread(function()
    DB.wait()
    for _, id in ipairs(GetPlayers()) do Owned.publish(tonumber(id)) end
end)

RegisterCommand('pd_property_owned', function(source, args)
    if source ~= 0 then return end
    for _, id in ipairs(args[1] and { args[1] } or GetPlayers()) do
        local cid = citizenidOf(tonumber(id))
        if cid then
            for slot, e in pairs(Owned.get(cid)) do
                print(('[pd_property] %s (%s) slot %d: property %d style %d paid $%d'):format(id, cid, slot, e.property, e.variation, e.value))
            end
        end
    end
end, true)

--- The interaction menu's Apartment Style (am_pi_menu_header.sch, ciPI_SUB_MENU_APT_VARIATION): the owner,
--- inside their own custom apartment, buys another style at their GET_MP_PROPERTY_INTERIOR_VALUE (cash then
--- bank, as NETWORK_CAN_SPEND_MONEY counts both; nothing back for the old one: COMPLETE_INTERIOR_PURCHASE).
local function buyStyle(src, citizenid, variation)
    local inst = Instances and Instances.of(src)
    variation = math.tointeger(tonumber(variation))
    if not inst or not citizenid or inst.owner ~= citizenid or inst.members[src] ~= 'house' then return false, 'NOT_SAFE' end
    if not Prop.isCustom(inst.property) or not variation or not variationOk(inst.property, variation) then return false, 'NOT_SAFE' end
    if variation == inst.variation then return false, 'OWNED' end
    local price = Prop.t('GET_MP_PROPERTY_INTERIOR_VALUE', variation - 1, inst.property) or 0
    local player = exports.qbx_core:GetPlayer(src)
    local cash, bank = player.PlayerData.money.cash or 0, player.PlayerData.money.bank or 0
    if price > cash + bank then return false, 'NO_MONEY' end
    local fromCash = math.min(price, cash)
    local fromBank = price - fromCash
    if fromCash > 0 and not player.Functions.RemoveMoney('cash', fromCash, 'pd-property-style') then return false, 'NO_MONEY' end
    if fromBank > 0 and not player.Functions.RemoveMoney('bank', fromBank, 'pd-property-style') then
        if fromCash > 0 then player.Functions.AddMoney('cash', fromCash, 'pd-property-refund') end
        return false, 'NO_MONEY'
    end
    local ok = pcall(MySQL.update.await, 'UPDATE pd_property_owned SET variation = ? WHERE citizenid = ? AND slot = ?',
        { variation, citizenid, inst.slot })
    if not ok then
        if fromCash > 0 then player.Functions.AddMoney('cash', fromCash, 'pd-property-refund') end
        if fromBank > 0 then player.Functions.AddMoney('bank', fromBank, 'pd-property-refund') end
        return false, 'NOT_SAFE'
    end
    cache[citizenid] = nil
    Instances.setVariation(inst, variation)
    Owned.publish(src)
    return true, price
end

lib.callback.register('pd_property:buyStyle', function(src, variation)
    return locked(src, buyStyle, variation)
end)
