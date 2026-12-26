-- Buying at the building, as AM_MP_PROPERTY_EXT:
--   * the for-sale sign (MAINTAIN_FOR_SALE_SIGN: their sign prop at their spot while the building has a
--     property you don't own) and, when you own nothing there, its short-range blip (MAINTAIN_FOR_SALE_BLIP:
--     "Property For Sale" / "Garage For Sale");
--   * in the sign's locate on foot: "Press E to purchase Apartment" (HANDLE_PURCHASE_LOCATE, MP_PROP_PUR0;
--     garages MP_PROP_PUR1; wanted: CUST_PROP_W);
--   * their purchase menu (MENU_TYPE_PURCHASE "BUY APARTMENT"): each property in the building with its
--     price, or a tick when it is yours, its blurb as the description; Enter asks to confirm
--     (CUST_GAR_M_CON), Enter again buys. A custom apartment first asks for its style (MENU_TYPE_SELECT_
--     CUSTOM_INTERIOR); owning a property already brings their trade-in menu ("Trade In Property": your
--     properties with half their price, and the next empty slot), and trading one in their warning screen
--     (BRDISPROPB1: the trade-in will save / make you $n).
-- After buying you go in, as theirs.
-- The server checks and charges (pd_property:buy); Dynasty 8 on the phone uses the same callback.

local PROPERTY_TYPE_GARAGE = 1
local RADAR_TRACE_PROPERTY_FOR_SALE, RADAR_TRACE_GARAGE_FOR_SALE = 374, 369
local FE_WARNING_OKCANCEL = 18

local signs, saleBlips = {}, {}

local function ownedSet()
    local _, byProperty = Prop.myOwned()
    return byProperty
end

local function somethingToBuy(building)
    local mine = ownedSet()
    for _, id in ipairs(Prop.buildingProperties(building)) do
        if not mine[id] then return true end
    end
    return false
end

local function ownsHere(building)
    local mine = ownedSet()
    for _, id in ipairs(Prop.buildingProperties(building)) do
        if mine[id] then return true end
    end
    return false
end

local function isGarageBuilding(building)
    local first = Prop.buildingProperties(building)[1]
    local p = first and Prop.prop(first)
    return p and p.itype == PROPERTY_TYPE_GARAGE
end

local function loadModel(model)
    if not IsModelInCdimage(model) then return false end
    RequestModel(model)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < t do Wait(0) end
    return HasModelLoaded(model)
end

local function maintainSign(building, near)
    local sale = Prop.t('GET_FOR_SALE_DETAILS', building)
    if not sale or not sale.locate or (sale.locate.fwidth or 0) == 0 then return end
    local want = near and somethingToBuy(building)
    if want and not signs[building] then
        local model = joaat(sale.salesign or 'PROP_FORSALE_DYN_01')
        if loadModel(model) then
            local p, r = Prop.vec(sale.vproploc), Prop.vec(sale.vproprot)
            local obj = CreateObjectNoOffset(model, p.x, p.y, p.z, false, false, true)
            SetEntityRotation(obj, r.x, r.y, r.z, 2, true)
            FreezeEntityPosition(obj, true)
            SetEntityInvincible(obj, true)
            SetEntityDynamic(obj, false)
            SetModelAsNoLongerNeeded(model)
            signs[building] = obj
        end
    elseif not want and signs[building] then
        if DoesEntityExist(signs[building]) then DeleteEntity(signs[building]) end
        signs[building] = nil
    end
    local blipWanted = want and signs[building] and not ownsHere(building)
    if blipWanted and not saleBlips[building] then
        local p = Prop.vec(sale.vproploc)
        local b = AddBlipForCoord(p.x, p.y, p.z)
        SetBlipAsShortRange(b, true)
        if isGarageBuilding(building) then
            SetBlipSprite(b, RADAR_TRACE_GARAGE_FOR_SALE)
            BeginTextCommandSetBlipName('MP_PROP_SALE0')
        else
            SetBlipSprite(b, RADAR_TRACE_PROPERTY_FOR_SALE)
            BeginTextCommandSetBlipName('MP_PROP_SALE1')
        end
        EndTextCommandSetBlipName(b)
        SetBlipPriority(b, 5)
        saleBlips[building] = b
    elseif not blipWanted and saleBlips[building] then
        RemoveBlip(saleBlips[building])
        saleBlips[building] = nil
    end
end

-- ---- the warning screen (SET_WARNING_MESSAGE_WITH_HEADER_AND_SUBSTRING_FLAGS) ------------------------

--- Their warning screen with OK / Cancel (or the buttons `flags` names) until one is pressed. Returns true
--- for OK / Yes.
--- stop: a function that says true when the question is over (the browser it was asked over closed): false then.
function Prop.warning(header, body, sub, number, substring, flags, stop)
    -- The key that opened it is still down: it counts only once let go (their PROP_BUTTON_BS_PRESSED_ACCEPT).
    local armed = false
    while true do
        if stop and stop() then return false end
        Citizen.InvokeNative(0x701919482c74b5ab, header, body, flags or FE_WARNING_OKCANCEL, sub or '', number ~= nil,
            number or -1, 0, substring or '', '', true, 0)
        local accept = IsControlPressed(2, 201) or IsDisabledControlPressed(2, 201)
        local cancel = IsControlPressed(2, 202) or IsDisabledControlPressed(2, 202)
        if armed and (accept or cancel) then
            -- ...and the answer's key is let go before whatever comes next reads the keys.
            while IsControlPressed(2, 201) or IsDisabledControlPressed(2, 201)
                or IsControlPressed(2, 202) or IsDisabledControlPressed(2, 202) do
                Wait(0)
            end
            return accept
        elseif not accept and not cancel then
            armed = true
        end
        Wait(0)
    end
end

-- ---- buying --------------------------------------------------------------------------------------------

local function finishPurchase(property, r)
    if not r or not r.ok then
        local reason = r and r.reason
        if reason == 'NO_MONEY' then Prop.help('CUST_GAR_M_NM') end
        Prop.me.stage = 'outside'
        Prop.me.buzzerCooldown = GetGameTimer() + 2000
        Prop.me.buzzerHeld = true
        return false
    end
    PlaySoundFrontend(-1, 'PROPERTY_PURCHASE', 'HUD_AWARDS', false)
    Prop.me.stage = 'outside'
    -- Their PURCHASE_PROPERTY then takes you in (HANDLE_WARP_INTO_HOUSE, LOCAL_BS_JUST_BOUGHT_PROPERTY).
    Wait(500)
    Prop.enter(property, 0, Prop.isGarageOnly(property) and 'garage' or 'house', 'bought')
    return true
end

local function buy(property, slot, variation, how)
    local r = lib.callback.await('pd_property:buy', false, property, slot, variation or 0, how, Prop.version)
    return finishPurchase(property, r)
end

--- Their trade-in menu (SETUP_REPLACE_PROPERTY_MENU) and, for an owned slot, their trade-in warning.
--- done(slot) with the chosen slot, or done(nil) when the player backs out or cancels. stop: see Prop.warning.
local function pickSlot(property, offers, done, stop)
    local rows, slots = {}, {}
    for _, o in ipairs(offers) do
        if o.property then
            rows[#rows + 1] = { text = GetLabelText(Prop.nameLabel(o.property)), right = Prop.money(o.tradeIn) }
        else
            rows[#rows + 1] = { text = GetLabelText('MP_REP_PROP_1') }
        end
        slots[#slots + 1] = o
    end
    local hasOwned = false
    for _, o in ipairs(offers) do if o.property then hasOwned = true end end
    Menu.open('replace', GetLabelText(hasOwned and 'MP_REP_PROP_0' or 'MP_REP_PROP_0b'), rows, {
        select = function(i)
            local o = slots[i]
            Menu.close()
            if o.property then
                local smaller = Prop.garageSize(property) < Prop.garageSize(o.property)
                local ok
                if smaller then
                    ok = Prop.warning('BRSCRWTEX', 'BRDISPROP2B1', 'BRSHETPROSUB1', nil, nil, nil, stop)
                else
                    ok = Prop.warning('BRSCRWTEX', 'BRDISPROPB1', 'BRSHETPROSUB1', o.tradeIn,
                        o.tradeIn < 0 and 'BRSHETMAK' or 'BRSHETPRSA', nil, stop)
                end
                if not ok then done(nil) return end
            end
            done(o.slot)
        end,
        back = function() Menu.close() done(nil) end,
    })
end

-- Dynasty 8 on the phone (pd_phone's browser): their BUY_MP_PROPERTY_FROM_WEBSITE waits in
-- RUN_REPLACE_PROPERTY_MENU when you own something already; the answer goes back to the browser, which
-- shows their success page or the site's error page.
-- The browser closed (hurt, dead, the pause menu): what it had asked ends with it, as in client/webcar.lua.
local gone = {}                       -- request -> true
AddEventHandler('pd_phone:client:browserClosed', function(request)
    gone[request] = true
    if Menu.isOpen('replace') then Menu.close() end
end)
function Prop.browserGone(request) return gone[request] == true end

AddEventHandler('pd_property:client:webBuy', function(property, variation, request)
    CreateThread(function()
        local function reply(ok, reason) TriggerEvent('pd_phone:client:webBought', request, ok, reason) end
        local o = lib.callback.await('pd_property:offers', false, property)
        if gone[request] then return end
        if not o then reply(false, 'NOT_SAFE') return end
        local ownsAny = false
        for _, s in ipairs(o.offers) do if s.property then ownsAny = true end end
        local slot
        if ownsAny then
            local chosen, waiting = nil, true
            pickSlot(property, o.offers, function(s) chosen, waiting = s, false end, function() return gone[request] end)
            while waiting and not gone[request] do Wait(0) end
            if gone[request] then return end
            if not chosen then reply(false, 'CANCELED') return end
            slot = chosen
        end
        local r = lib.callback.await('pd_property:buy', false, property, slot, variation or 0, 'web', Prop.version)
        if r and r.ok then PlaySoundFrontend(-1, 'PROPERTY_PURCHASE', 'HUD_AWARDS', false) end
        reply(r and r.ok, r and r.reason)
    end)
end)

--- Their trade-in menu (SETUP_REPLACE_PROPERTY_MENU), then the purchase.
local function replaceMenu(property, variation, offers, _price, how)
    pickSlot(property, offers, function(slot)
        if slot then buy(property, slot, variation, how) else Prop.me.stage = 'outside' end
    end)
end

--- After a property (and its style) is chosen: their trade-in menu when you own something, else buy.
local function proceed(property, variation, how)
    local o = lib.callback.await('pd_property:offers', false, property)
    if not o then Prop.me.stage = 'outside' return end
    local ownsAny = false
    for _, s in ipairs(o.offers) do if s.property then ownsAny = true end end
    if ownsAny then
        replaceMenu(property, variation, o.offers, o.price, how)
    else
        buy(property, nil, variation, how)
    end
end

--- Their style menu for a custom apartment (MENU_TYPE_SELECT_CUSTOM_INTERIOR: PM_APT_VAR_n).
local function styleMenu(property, how, after)
    local rows, vars = {}, {}
    local max = Prop.t('GET_MAX_INTERIOR_VARIATIONS_FOR_PROPERTY', property) or 0
    for i = 0, max - 1 do
        if Prop.t('DISABLE_INTERIOR_VARIATION', i, property) ~= true then
            rows[#rows + 1] = { text = GetLabelText(Prop.t('GET_PROPERTY_INTERIOR_NAME', i, property) or ('PM_APT_VAR_' .. i)) }
            vars[#vars + 1] = i + 1
        end
    end
    Menu.open('style', GetLabelText('PM_APT_TVARIANT'), rows, {
        select = function(i) Menu.close() after(vars[i]) end,
        back = function() Menu.close() Prop.purchaseMenu(Prop.building(property), how) end,
    })
end

--- Their MENU_TYPE_PURCHASE for a building.
function Prop.purchaseMenu(building, how)
    Prop.me.stage = 'busy'
    local mine = ownedSet()
    local props = Prop.buildingProperties(building)
    local confirming
    local function rowsOf()
        local rows = {}
        for i, id in ipairs(props) do
            local row = { text = GetLabelText(Prop.nameLabel(id)), desc = GetLabelText(Prop.t('GET_PROPERTY_DESCRIPTION', id) or '') }
            if mine[id] then row.badge = 'tick' else row.right = Prop.money(Prop.value(id)) end
            if confirming == i then row.desc = Prop.text('CUST_GAR_M_CON', row.text, Prop.value(id)) end
            rows[i] = row
        end
        return rows
    end
    local function open(index)
        Menu.open('purchase', GetLabelText(isGarageBuilding(building) and 'MP_PROP_GEN0b' or 'MP_PROP_GEN0'), rowsOf(), {
            select = function(i)
                local id = props[i]
                if mine[id] then
                    Prop.help('MP_PROP_FS_0')
                    return
                end
                if Prop.isCustom(id) then
                    Menu.close()
                    styleMenu(id, how, function(variation) proceed(id, variation, how) end)
                    return
                end
                if confirming ~= i then
                    -- Their PROP_BUTTON_BS_GIVEN_CONFIRMATION: the same list asking to confirm.
                    local o = lib.callback.await('pd_property:offers', false, id)
                    local ownsAny = false
                    for _, s in ipairs(o and o.offers or {}) do if s.property then ownsAny = true end end
                    if ownsAny then Menu.close() replaceMenu(id, 0, o.offers, o.price, how) return end
                    confirming = i
                    open(i)
                    return
                end
                Menu.close()
                buy(id, nil, 0, how)
            end,
            back = function()
                if confirming then confirming = nil open(index) return end
                Menu.close()
                Prop.me.stage = 'outside'
                Prop.me.buzzerCooldown = GetGameTimer() + 2000
                Prop.me.buzzerHeld = true
            end,
        }, index)
    end
    open(1)
end

-- ---- the loop ----------------------------------------------------------------------------------------

local wantedShown = false

CreateThread(function()
    local near = {}
    local nextScan = 0
    while true do
        local now = GetGameTimer()
        local pc = GetEntityCoords(PlayerPedId())
        if now >= nextScan then
            nextScan = now + 1000
            near = {}
            for id, b in pairs(Prop.buildings) do
                local isNear = #(pc - b.point) <= 120.0 and LocalPlayer.state.isLoggedIn
                if isNear then near[#near + 1] = id end
                maintainSign(id, isNear)
            end
        end
        local active = false
        if Prop.me.stage == 'outside' and (Prop.me.buzzerCooldown or 0) < now and not IsPedInAnyVehicle(PlayerPedId(), true)
            and not Prop.gunpointPrompt() then
            for _, building in ipairs(near) do
                local sale = Prop.t('GET_FOR_SALE_DETAILS', building)
                local l = sale and sale.locate
                if l and (l.fwidth or 0) ~= 0 and somethingToBuy(building) then
                    local a, b = Prop.vec(l.vpos1), Prop.vec(l.vpos2)
                    if IsEntityInAngledArea(PlayerPedId(), a.x, a.y, a.z, b.x, b.y, b.z, l.fwidth + 0.0, false, true, 0) then
                        active = true
                        if Prop.wanted() then
                            if not wantedShown then Prop.help('CUST_PROP_W') wantedShown = true end
                        else
                            Prop.helpFrame(isGarageBuilding(building) and 'MP_PROP_PUR1' or 'MP_PROP_PUR0')
                            if IsControlJustPressed(0, 51) then Prop.purchaseMenu(building, 'sign') end
                        end
                    end
                end
            end
        end
        if not active then wantedShown = false end
        Wait(#near > 0 and 0 or 500)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for _, obj in pairs(signs) do if DoesEntityExist(obj) then DeleteEntity(obj) end end
    for _, b in pairs(saleBlips) do RemoveBlip(b) end
end)
