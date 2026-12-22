-- Selling an apartment or garage, and vehicle storage (ours: Online only has the trade-in, and no storage).
--   * Prop.sellConfirm(slot, how): their Alert screen (the trade-in's) asking "Sell ... for $...?", with
--     what happens to the garage's cars; then the server's pd_property:sell (half what was paid, to the bank).
--   * From Dynasty 8 (pd_phone's browser: Purchase Property on a property you own): pd_property:client:webSell,
--     answered with pd_phone:client:webSold.
--   * From the Interaction Menu (pd_interaction): exports sellInfoHere(), sellHere(), and the vehicle storage
--     exports storageList(), storageSwap(), storageSell().

local SELL_HEADER = 'BRSCRWTEX'      -- their trade-in warning's header

AddTextEntry('PD_STOR_DEL', 'Your ~a~ has been put in vehicle storage. It will move into the first garage of yours with room.')
AddTextEntry('PD_D8_OWNED', 'OWNED')

local function carsLine(info)
    if not info or (info.cars or 0) == 0 then return nil end
    local parts = {}
    if info.moved > 0 then parts[#parts + 1] = ('%d %s will move to your other garages'):format(info.moved, info.moved == 1 and 'vehicle' or 'vehicles') end
    if info.stored > 0 then parts[#parts + 1] = ('%d %s will go into vehicle storage'):format(info.stored, info.stored == 1 and 'vehicle' or 'vehicles') end
    return table.concat(parts, ', ') .. '.'
end

local function feed(text)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandThefeedPostTicker(false, true)
end

--- The slot a property of mine is in, or nil.
local function slotOf(property)
    local _, byProperty = Prop.myOwned()
    return byProperty[property]
end

--- Ask, then sell. Returns ok, reason ('CANCELED', 'NOT_SAFE', 'WANTED'...).
--- stop: see Prop.warning.
function Prop.sellConfirm(slot, how, stop)
    local info = lib.callback.await('pd_property:sellInfo', false, slot)
    if not info then return false, 'NOT_SAFE' end
    local name = GetLabelText(Prop.nameLabel(info.property))
    AddTextEntry('PD_SELL_Q', ('Sell %s for %s?'):format(name, Prop.money(info.price)))
    local line = carsLine(info)
    if line then AddTextEntry('PD_SELL_CARS', line) end
    if not Prop.warning(SELL_HEADER, 'PD_SELL_Q', line and 'PD_SELL_CARS' or nil, nil, nil, nil, stop)
        or stop and stop() then return false, 'CANCELED' end
    local r = lib.callback.await('pd_property:sell', false, slot, how)
    if not r or not r.ok then
        if r and r.reason == 'WANTED' then Prop.help('CUST_PROP_W') end
        return false, r and r.reason or 'NOT_SAFE'
    end
    PlaySoundFrontend(-1, 'PROPERTY_PURCHASE', 'HUD_AWARDS', false)
    feed(('Sold %s for %s.'):format(name, Prop.money(r.price)))
    return true
end

-- Dynasty 8: Purchase Property on a property you own sells it.
AddEventHandler('pd_property:client:webSell', function(property, request)
    CreateThread(function()
        local slot = slotOf(property)
        local ok, reason = false, 'NOT_OWNED'
        if slot then ok, reason = Prop.sellConfirm(slot, 'web', function() return Prop.browserGone(request) end) end
        TriggerEvent('pd_phone:client:webSold', request, ok, reason)
    end)
end)

-- ---- the Interaction Menu's side ------------------------------------------------------------------------

local function here()
    local st = LocalPlayer.state.pdProperty
    if not st or st.guest or st.owner == nil then return nil end
    if Prop.me.stage ~= 'inside' then return nil end
    return st
end

--- The property the player owns and stands in, with its sale price: { name, price } or nil.
exports('sellInfoHere', function()
    local st = here()
    if not st then return nil end
    local info = lib.callback.await('pd_property:sellInfo', false, st.slot)
    if not info then return nil end
    return { name = GetLabelText(Prop.nameLabel(info.property)), price = info.price }
end)

--- Sell the property the player stands in (their confirmation first). The server walks everyone out.
exports('sellHere', function()
    local st = here()
    if not st then return false end
    Prop.me.stage = 'busy'
    local ok = Prop.sellConfirm(st.slot, 'menu')
    if not ok and Prop.me.stage == 'busy' then Prop.me.stage = 'inside' end
    return ok
end)

local function carName(hash, model)
    local label = GetDisplayNameFromVehicleModel(hash ~= 0 and hash or joaat(model or ''))
    local text = GetLabelText(label)
    return text ~= 'NULL' and text or label
end

--- Vehicle storage: { cars = { { id, name, plate, value, cycle } }, garages = { { slot, name, busy,
--- spots = { { display, cycle, id, name, plate, out } } } } } or nil.
exports('storageList', function()
    local s = lib.callback.await('pd_property:storage', false)
    if not s then return nil end
    for _, c in ipairs(s.cars) do c.name = carName(c.hash, c.model) end
    for _, g in ipairs(s.garages) do
        g.name = GetLabelText(Prop.nameLabel(g.property))
        for _, sp in ipairs(g.spots) do
            if sp.id then sp.name = carName(sp.hash, sp.model) end
        end
    end
    return s
end)

exports('storageSwap', function(id, slot, display)
    return lib.callback.await('pd_property:storageSwap', false, id, slot, display)
end)

exports('storageSell', function(id)
    return lib.callback.await('pd_property:storageSell', false, id)
end)

RegisterNetEvent('pd_property:client:storageMoved', function(n)
    feed(('%d %s moved out of vehicle storage into your garages.'):format(n, n == 1 and 'vehicle' or 'vehicles'))
end)
