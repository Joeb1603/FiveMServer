-- The internet, as GTA Online's runs it (appInternet.sc, Online path): the game's own web_browser movie, full
-- screen, every site inside it. What their script sends the movie (vehicle prices, property listings,
-- Eyefind's page) was recorded from their code (data/web.json) and is sent here at the moments theirs sends
-- it. A purchase goes the way theirs goes when the game server can't take it: the site's own failure page
-- with their "you may not purchase this at this time" text. No money moves. While pd_property runs, Dynasty 8's
-- apartments and garages and the car websites' cars are bought for real: the purchase is handed over to it
-- (pd_property:client:webBuy / webBuyVehicle) and its answer shows their success or error page.

local P = Phone
local W = P.web

-- A purchase's number, never used again: pd_property remembers the ones whose browser closed, and one counted from
-- 1 in each browser was taken for a closed one.
local requests = GetGameTimer()      -- not 0: this resource may restart while pd_property doesn't
local function nextRequest()
    requests = requests + 1
    return requests
end

local FC = P.FRONTEND

-- Frontend controls
local F_DOWN, F_UP, F_LEFT, F_RIGHT = 187, 188, 189, 190
local F_ACCEPT, F_CANCEL, F_Y = 201, 202, 204
local F_LB, F_RB, F_LT, F_RT, F_SELECT = 205, 206, 207, 208, 217
local CURSOR_ACCEPT, CURSOR_CANCEL, CURSOR_X, CURSOR_Y = 237, 238, 239, 240
local SCROLL_UP, SCROLL_DOWN = 241, 242
-- The movie's input events (SCALEFORM_INPUT_EVENT)
local EV_LB1, EV_LB2, EV_RB1, EV_RB2 = 4, 5, 6, 7
local EV_UP, EV_DOWN, EV_LEFT, EV_RIGHT, EV_SELECT = 8, 9, 10, 11, 13
local EV_TRIANGLE, EV_CROSS, EV_CIRCLE, EV_CLICK = 15, 16, 17, 1001
-- GET_GLOBAL_ACTIONSCRIPT_FLAG indexes
local FLAG_KEYBOARD, FLAG_BACK, FLAG_CLOSE = 0, 1, 5
local PENDING_GO = 1000 -- their GO_TO_WEBSITE waits this long before the page changes
local SENSITIVITY = 10.0 -- g_fWebCursorSensitivity

local function currentPage() return Citizen.InvokeNative(0x521B7005B6F45A1E, Citizen.ResultAsInteger()) end
local function currentSite() return Citizen.InvokeNative(0x377A5B907F1DA56D, Citizen.ResultAsInteger()) end
local function actionFlag(i) return Citizen.InvokeNative(0x974B1C69FC991E56, i, Citizen.ResultAsInteger()) end

local b -- the open browser (nil when closed)
local render -- draws the browser for a frame (below); also while a P.ask waits

P.browserOpen = function() return b ~= nil end

local function movieCall(method, ...)
    P.call(b.mov, method, ...)
end

local function floats(method, ...)
    BeginScaleformMovieMethod(b.mov, method)
    for _, v in ipairs({ ... }) do ScaleformMovieMethodAddParamFloat(v + 0.0) end
    EndScaleformMovieMethod()
end

local function goTo(url)
    BeginScaleformMovieMethod(b.mov, 'GO_TO_WEBPAGE')
    BeginTextCommandScaleformString('STRING')
    AddTextComponentSubstringWebsite(url)
    EndTextCommandScaleformString()
    EndScaleformMovieMethod()
end

--- Their GO_TO_WEBSITE: the page change is queued and made a second later.
local function queueGo(url)
    b.pending = { url = url, at = GetGameTimer() + PENDING_GO }
end

local hooks = {
    GO_TO_WEBSITE = function(params)
        queueGo(params[1][2])
        return false
    end,
}

local function replay(calls) P.replay(b.mov, calls, hooks, render) end

-- ---- Eyefind --------------------------------------------------------------------------------------------

--- Their SF_EYEFIND for page 1, with the moment's weather, zone, day and a news story put in.
local function eyefind()
    local e = W.eyefind
    replay(e.text)
    local story = e.stories[math.random(1, #e.stories)]
    local weather = 'CLEAR'
    local hash = GetNextWeatherTypeHashName()
    for name in pairs(e.weather) do
        if GetHashKey(name) == hash then weather = name end
    end
    local coords = GetEntityCoords(PlayerPedId())
    local zone = GetNameOfZone(coords.x, coords.y, coords.z)
    local day = GetClockDayOfWeek()
    local calls = {}
    for _, c in ipairs(e.base) do
        local name, params = c[1], c[2]
        if name == 'SET_DATA_SLOT' and params[1][1] == 'i' then
            local slot = params[1][2]
            if slot == 0 then
                params = { params[1], e.weather[weather][1] }
            elseif slot == 2 then
                params = { params[1], { 'l', zone, {} } }
            elseif slot == 3 then
                params = { params[1], e.days[day + 1][1] }
            elseif slot >= 4 and slot <= 6 then
                params = { params[1], story[slot - 3][1] }
            end
        end
        calls[#calls + 1] = { name, params }
    end
    movieCall('SET_DATA_SLOT_EMPTY')
    replay(calls)
end

-- ---- what each site gets when its page changes (DO_STATIC_SITE_CHANGE_TRIGGERS and friends) -------------

local function contains(list, value)
    for _, v in ipairs(list or {}) do
        if v == value then return true end
    end
    return false
end

local BUY_ON = {
    -- WWW_DYNASTY8EXECUTIVEREALTY_COM: to page 10, by button and the page it came from
    [27] = function(from, to, button)
        if to ~= 10 then return nil end
        if from == 9 and button == 7 then return 'office' end
        if from == 9 and button == 5 then return 'officegarage' end
        if from == 25 and button == 7 then return 'fixerhq' end
    end,
    -- FORECLOSURES_MAZE_D_BANK_COM: to page 9
    [28] = function(from, to, button)
        if to ~= 9 then return nil end
        if from == 8 and button == 7 then return 'clubhouse' end
        if from == 20 and (button == 6 or button == 1) then return 'bunker' end
        if from == 27 and (button == 7 or button == 1) then return 'hangar' end
        if from == 34 and button == 7 then return 'base' end
        if from == 41 and button == 7 then return 'nightclub' end
        if from == 48 and button == 7 then return 'arcade' end
        if from == 55 and button == 7 then return 'autoshop' end
    end,
    -- WWW_THEDIAMONDCASINOANDRESORT_COM
    [30] = function(_, to)
        if to == 4 then return 'casinomembership' end
        if to == 15 then return 'casinoapt' end
    end,
}

local function vehicleSite(site) return W.vehicleSites[tostring(site)] end

-- ---- Dynasty 8: the properties you own (ours) ----------------------------------------------------------
-- Online leaves them off the map (POPULATE_MP_PROPERTY_SITE_PIN_MAP); here they stay, with a red "OWNED"
-- banner on the picture (param 13 of POPULATE_MP_PROPERTY_PIN's SET_DATA_SLOT), and their Purchase Property
-- sells them (pd_property's Alert screen; pd_property:client:webSell).

AddTextEntry('PD_D8_OWNED', 'OWNED')
local D8_LISTING_URL = 'WWW_DYNASTY8REALESTATE_COM_S_LOS_D_SANTOS'
local BANNER_PARAM = 13
local PRICE_PARAM = 5

--- The properties this character owns (pd_property's pdOwned state bag): { [property] = what selling it
--- pays, or true }.
local function ownedProperties()
    local out = {}
    for _, e in ipairs(LocalPlayer.state.pdOwned or {}) do out[e.p] = e.t or true end
    return out
end

-- The details page's button is the game's text label DYN_PURCHASEPROP, which the movie reads each time that
-- page is built: on a property you own it reads "SELL PROPERTY" (set as the card or pin is clicked, before the
-- page is built). The listing's "BUY" (DYN_BUY) is read once when the site loads and is shared by every card,
-- so it stays.
-- Ours (Joe, 2026-11-18: "get rid of the buy label or change it to say sell"): one label for every card, so
-- when this character owns a Dynasty 8 property the cards say VIEW (their details page then says SELL PROPERTY
-- on yours, PURCHASE PROPERTY on the rest); with nothing owned they keep the game's BUY. Set as the browser opens.
local CARD_LABEL = 'DYN_BUY'
local cardBuyText = GetLabelText(CARD_LABEL)
if cardBuyText == 'NULL' or cardBuyText == 'VIEW' then cardBuyText = 'BUY' end
local function setCardLabel()
    local owns = #(LocalPlayer.state.pdOwned or {}) > 0
    AddTextEntry(CARD_LABEL, owns and 'VIEW' or cardBuyText)
end

local PURCHASE_LABEL = 'DYN_PURCHASEPROP'
local SELL_TEXT = 'SELL PROPERTY'
local purchaseText = GetLabelText(PURCHASE_LABEL)
if purchaseText == SELL_TEXT or purchaseText == 'NULL' then purchaseText = 'PURCHASE PROPERTY' end
local purchaseIsSell = nil

local function setPurchaseLabel(sell)
    sell = sell and true or false
    if purchaseIsSell == sell then return end
    purchaseIsSell = sell
    AddTextEntry(PURCHASE_LABEL, sell and SELL_TEXT or purchaseText)
end

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then AddTextEntry(PURCHASE_LABEL, purchaseText) end
end)

--- The label for one of the listing's slots (nil: not a property).
local function labelForSlot(slot)
    local slots = W.propertySites['18'] and W.propertySites['18'].slots or {}
    local property = slot and slot >= 0 and slots[tostring(slot)]
    if not property then return end
    setPurchaseLabel(ownedProperties()[property] and GetResourceState('pd_property') == 'started')
end

--- On Dynasty 8's listing the details page is built as the click lands, before GET_CURRENT_SELECTION
--- answers: so the label follows the property under the cursor (the movie's GET_CURRENT_ROLLOVER: a card,
--- its BUY button or its pin give its slot), asked without waiting about ten times a second.
local function followRollover()
    if b.site ~= 18 or b.page ~= 2 or b.loading then b.rollover = nil return end
    local r = b.rollover
    if r and r.ret then
        if not IsScaleformMovieMethodReturnValueReady(r.ret) then
            if GetGameTimer() < r.deadline then return end
            r.ret = nil
        else
            labelForSlot(GetScaleformMovieMethodReturnValueInt(r.ret))
            r.ret = nil
        end
        r.next = GetGameTimer() + 100
        return
    end
    if r and GetGameTimer() < r.next then return end
    BeginScaleformMovieMethod(b.mov, 'GET_CURRENT_ROLLOVER')
    b.rollover = { ret = EndScaleformMovieMethodReturnValue(), deadline = GetGameTimer() + 1000 }
end

--- Dynasty 8's listing calls with the owned properties' banner set.
local function dynasty8Listing(listing)
    local owned = ownedProperties()
    if next(owned) == nil then return listing.calls end
    local out = {}
    for i, c in ipairs(listing.calls) do
        local slot = c[1] == 'SET_DATA_SLOT' and c[2][1] and c[2][1][2]
        local property = slot and listing.slots[tostring(slot)]
        if property and owned[property] and c[2][BANNER_PARAM] then
            local params = {}
            for j, p in ipairs(c[2]) do params[j] = p end
            params[BANNER_PARAM] = { 'l', 'PD_D8_OWNED', {} }
            -- Ours: the price is what selling it pays (the card and the details page show param 5).
            if type(owned[property]) == 'number' and params[PRICE_PARAM] and params[PRICE_PARAM][1] == 'i' then
                params[PRICE_PARAM] = { 'i', owned[property] }
            end
            out[i] = { c[1], params }
        else
            out[i] = c
        end
    end
    return out
end

--- What a page gets from their script when the browser arrives on it. `refresh`: the same page again after
--- its site's movie loaded (data only, none of the purchase triggers).
local function pageChanged(site, from, to, refresh)
    local key = tostring(site)
    if W.blocked[key] and not refresh then -- the stock market sites in Online
        queueGo(W.blocked[key])
        return
    end
    if site == 2 and to == 1 then -- WWW_EYEFIND_INFO's front page
        eyefind()
    end
    local v = vehicleSite(site)
    if v then
        replay(v.calls) -- their price pass, on every page change
        if contains(v.errors, to) or b.expectFail == to then
            -- DO_VEHICLE_SITE_FAIL_PAGE_REASON with the reason the last purchase failed for.
            replay(W.vehicleReasons and W.vehicleReasons[b.vehFail or 'VSFR_NOT_SAFE'] or W.vehicleReason)
            b.vehFail = nil
        elseif contains(v.confirm, to) then
            replay(v.confirmCalls)
        end
    end
    local listing = W.propertySites[key]
    if listing and (to == 1 or to == 2) then -- DO_STATIC_SITE_CHECKS: the listing, on its pages 1 and 2
        replay(site == 18 and dynasty8Listing(listing) or listing.calls)
    end
    if site == 18 and to == 23 then -- WWW_DYNASTY8REALESTATE_COM's error page, with the reason it failed
        replay(W.dynasty8Errors and W.dynasty8Errors[b.d8Fail or 'MPSFR_NOT_SAFE'] or W.dynasty8Error)
    end
    if refresh or from == to then return end
    -- UPDATE_VEHICLE_SITES_PAGE_CHANGE: arriving on the purchase page from a vehicle runs their checks, and
    -- the game server can't take it: their failure path for that vehicle, which goes to the site's error page.
    if v and contains(v.purchase, to) and contains(v.valid, from) then
        local outcome = v.fail[tostring(from)]
        if GetResourceState('pd_property') == 'started' and W.vehicleReasons then
            -- A real purchase (pd_property): their checks, garage picker and replace-vehicle menu over the
            -- browser, the server charges; then their success page, or this failure path with the reason.
            -- The colour is their g_eLastBuyableVehicleColourSelected: the page's default, then the buttons
            -- clicked on it (pd_property works it out from these).
            b.buying = true
            b.buyRequest = nextRequest()
            b.vehBuy = { site = site, from = from, outcome = outcome }
            TriggerEvent('pd_property:client:webBuyVehicle', site, from, b.prevClicks or {}, b.buyRequest)
        elseif outcome ~= nil then
            replay(v.failOutcomes[outcome + 1])
            b.expectFailUrl = true
        end
    end
    if site == 18 then
        local index = b.d8Property
        local custom = index and contains(W.customisable, index)
        local sellable = index and to == 4 and (from == 21 or from == 27) and ownedProperties()[index]
            and GetResourceState('pd_property') == 'started'
        if sellable then
            -- Ours: Purchase Property on a property you own sells it (pd_property asks first).
            b.buying = true
            b.buyRequest = nextRequest()
            b.selling = true
            TriggerEvent('pd_property:client:webSell', index, b.buyRequest)
        elseif to == 4 and index and ((from == 21 and not custom) or (from == 27 and custom)) then
            if GetResourceState('pd_property') == 'started' and W.buysOk and W.buysOk.apartment then
                -- A real purchase (pd_property): their trade-in menu over the browser if needed, the server
                -- charges, then their success page or the site's error page with the reason.
                b.buying = true
                b.buyRequest = nextRequest()
                TriggerEvent('pd_property:client:webBuy', index, custom and (b.d8Style or 1) or 0, b.buyRequest)
                b.d8Style = 1
            else
                replay(W.buys.apartment)
            end
        end
    end
    if site == 29 and to == 12 then -- WWW_ARENAWAR_TV's garage purchase
        replay(W.buys.arenagarage)
    end
    local rule = BUY_ON[site]
    local kind = rule and rule(from, to, b.lastButton)
    if kind and W.buys[kind] then replay(W.buys[kind]) end
end

--- The site and page as the movie reports them (0 is a moment between pages: ignored).
local function followPages()
    local page, site = currentPage(), currentSite()
    if page <= 0 or site <= 0 then return end
    if site ~= b.site or page ~= b.page then
        local from = (site == b.site) and b.page or -1
        b.site, b.page = site, page
        -- The buttons clicked on the page just left (a car's colour), and a fresh list for this one.
        b.prevClicks, b.clicks = b.clicks, {}
        b.reread = false
        -- The page their failure path sent us to gets the reason (also the configurators' own fail pages).
        b.expectFail = b.expectFailArrive and page or nil
        b.expectFailArrive = false
        pageChanged(site, from, page)
    elseif b.reread then
        -- A site's movie finished loading: the IDs may have changed before it was in, so what that page
        -- gets is sent again now (prices, listings, Eyefind), without the purchase triggers.
        b.reread = false
        pageChanged(site, page, page, true)
    end
end

--- The site load handshake (their main loop): once the site's movie is in, INITIALISE_WEBSITE.
local function followLoad()
    local loaded = HasScaleformContainerMovieLoadedIntoParent(b.mov)
    if not loaded then
        b.loading = true
        return
    end
    if b.loading then
        b.loading = false
        movieCall('INITIALISE_WEBSITE')
        b.waitFrames = 10 -- "GET_CURRENT_WEBSITE_ID() takes a moment to line up"
        b.reread = true
    end
end

-- ---- input (PASS_INPUTS_TO_BROWSER) ------------------------------------------------------------------------

local function press(control)
    return IsControlPressed(FC, control) or IsDisabledControlJustPressed(FC, control)
end

local function edge(name, down, event, release)
    if down then
        if not b.held[name] then
            b.held[name] = true
            floats('SET_INPUT_EVENT', event)
        end
    elseif b.held[name] then
        b.held[name] = false
        if release then floats('SET_INPUT_RELEASE_EVENT', event) end
    end
end

local function close()
    b.closing = true
end

--- The button the movie says was clicked (g_iLastSelectedWebIndex), and on Dynasty 8's listing the
--- property under that pin (g_iPropertyIDStoredInWebSlot).
local function noteSelection(i)
    if i <= -1 then return end
    b.lastButton = i
    if vehicleSite(b.site) then
        b.clicks = b.clicks or {}
        if #b.clicks < 64 then b.clicks[#b.clicks + 1] = i end
    end
    -- Dynasty 8's interior buttons 11-18 pick a custom apartment's style 1-8 (their iCustomAptVariant). On the listing
    -- the same numbers are pins: picking a property starts it on the first style.
    if b.site == 18 and b.page ~= 2 and i >= 11 and i <= 18 then b.d8Style = i - 10 end
    if b.site == 18 and b.page == 2 then
        local slots = W.propertySites['18'] and W.propertySites['18'].slots or {}
        if slots[tostring(i)] then b.d8Property, b.d8Style = slots[tostring(i)], 1 end
        labelForSlot(i)
    end
end

local function click()
    local mouse = IsUsingKeyboard(FC) and not press(F_ACCEPT)
    floats('SET_INPUT_EVENT', mouse and EV_CLICK or EV_CROSS)
    if IsUsingKeyboard(FC) then
        floats('SET_MOUSE_INPUT', GetDisabledControlNormal(FC, CURSOR_X), GetDisabledControlNormal(FC, CURSOR_Y))
    else
        floats('SET_ANALOG_STICK_INPUT', 0.0, 0.0, 0.0)
        b.scroll = 0.0
    end
    local i = P.ask(b.mov, 'GET_CURRENT_SELECTION', render)
    noteSelection(i)
    return i
end

--- Dev: a click by code, as a real mouse makes it. The movie's cursor goes there and stays (the real cursor
--- isn't sent meanwhile); a few frames later the button goes down (LEFT_CLICK, then GET_CURRENT_SELECTION)
--- and a few frames after that it comes up (SET_INPUT_RELEASE_EVENT of INPUT_CURSOR_ACCEPT: some buttons,
--- such as Dynasty 8's "Select Interiors" and its price sort, act on the release).
local function devClick()
    local d = b.devClick
    local now = GetGameTimer()
    if not d.at then
        d.at = now
        floats('SET_MOUSE_INPUT', d[1], d[2])
    end
    if not d.down and now - d.at >= 250 then -- the movie needs the hover first (its rollover)
        d.down = now
        floats('SET_INPUT_EVENT', EV_CLICK)
        noteSelection(P.ask(b.mov, 'GET_CURRENT_SELECTION', render))
    end
    if not d.down or now - d.down < 150 then return end
    b.devClick = nil
    floats('SET_INPUT_RELEASE_EVENT', CURSOR_ACCEPT)
    b.cx, b.cy = GetDisabledControlNormal(FC, CURSOR_X), GetDisabledControlNormal(FC, CURSOR_Y)
end

local function inputs()
    if IsPauseMenuActive() or IsScreenFadedOut() or IsScreenFadingIn() then return end
    if b.buying then return end   -- pd_property's trade-in menu is up (their RUN_REPLACE_PROPERTY_MENU wait)
    if b.devClick then return devClick() end
    local keyboard = IsUsingKeyboard(FC)
    if keyboard then
        local x, y = GetDisabledControlNormal(FC, CURSOR_X), GetDisabledControlNormal(FC, CURSOR_Y)
        if x ~= b.cx or y ~= b.cy then
            floats('SET_MOUSE_INPUT', x, y)
            b.cx, b.cy = x, y
        end
        if press(F_DOWN) or press(F_LT) then
            b.scroll = 200.0
        elseif press(F_UP) or press(F_RT) then
            b.scroll = -200.0
        elseif IsControlPressed(FC, SCROLL_DOWN) or IsDisabledControlPressed(FC, SCROLL_DOWN) then
            b.scroll = b.scroll <= 0.0 and 200.0 or math.min(1000.0, b.scroll + 200.0)
        elseif IsControlPressed(FC, SCROLL_UP) or IsDisabledControlPressed(FC, SCROLL_UP) then
            b.scroll = b.scroll >= 0.0 and -200.0 or math.max(-1000.0, b.scroll - 200.0)
        end
    else
        local lx = GetControlUnboundNormal(FC, 218) * 127
        local ly = GetControlUnboundNormal(FC, 219) * 127
        local rx = GetControlUnboundNormal(FC, 220) * 127
        local ry = GetControlUnboundNormal(FC, 221) * 127
        local function dead(v) return (v < 10 and v > -10) and 0 or math.floor(v) end
        lx, ly, rx, ry = dead(lx), dead(ly), dead(rx), dead(ry)
        local delta = 1.0 + SENSITIVITY
        if lx ~= b.lx or ly ~= b.ly then
            floats('SET_ANALOG_STICK_INPUT', 1.0, lx * delta, ly * delta)
            b.lx, b.ly = lx, ly
        end
        if rx ~= b.rx or ry ~= b.ry then
            floats('SET_ANALOG_STICK_INPUT', 0.0, rx * delta, ry * delta)
            b.rx, b.ry = rx, ry
            b.scroll = 0.0
        end
    end
    if b.scroll ~= 0.0 then
        b.scroll = b.scroll * 0.9
        if b.scroll < 5.0 and b.scroll > -5.0 then b.scroll = 0.0 end
        BeginScaleformMovieMethod(b.mov, 'SET_ANALOG_STICK_INPUT')
        ScaleformMovieMethodAddParamFloat(0.0)
        ScaleformMovieMethodAddParamFloat(0.0)
        ScaleformMovieMethodAddParamFloat(b.scroll)
        ScaleformMovieMethodAddParamBool(true)
        EndScaleformMovieMethod()
    end
    edge('lb', press(F_LB), EV_LB1)
    edge('lt', press(F_LT), EV_LB2, true)
    edge('rb', press(F_RB), EV_RB1)
    edge('rt', press(F_RT), EV_RB2, true)
    if not keyboard then
        edge('up', press(F_UP), EV_UP)
        edge('down', press(F_DOWN), EV_DOWN)
        edge('left', press(F_LEFT), EV_LEFT)
        edge('right', press(F_RIGHT), EV_RIGHT)
    elseif IsControlReleased(FC, CURSOR_ACCEPT) and IsDisabledControlReleased(FC, CURSOR_ACCEPT) then
        if b.mouseDown then
            b.mouseDown = false
            floats('SET_INPUT_RELEASE_EVENT', CURSOR_ACCEPT)
        end
    else
        b.mouseDown = true
    end
    edge('select', press(F_SELECT), EV_SELECT)
    -- Accept / click
    local accept = press(F_ACCEPT) or ((IsControlPressed(FC, CURSOR_ACCEPT) or IsDisabledControlJustPressed(FC, CURSOR_ACCEPT))
        and not IsWarningMessageActive())
    if accept then
        if not b.held.cross then
            b.held.cross = true
            if not (actionFlag(FLAG_KEYBOARD) ~= 0 and keyboard and press(F_ACCEPT)) then
                click()
            end
        end
    else
        b.held.cross = false
    end
    -- Back / close
    if actionFlag(FLAG_KEYBOARD) ~= 0 and keyboard then DisableControlAction(FC, F_CANCEL, true) end
    local cancel = press(F_CANCEL) or ((IsControlJustPressed(FC, CURSOR_CANCEL) or IsDisabledControlJustPressed(FC, CURSOR_CANCEL))
        and not IsWarningMessageActive()) or P.devKeys[177]
    P.devKeys[177] = nil
    if cancel then
        if not b.held.circle then
            b.held.circle = true
            if not b.pending and not b.loading then
                if actionFlag(FLAG_BACK) == 1 then
                    floats('SET_INPUT_EVENT', EV_TRIANGLE)
                    movieCall('GO_BACK')
                    P.sound('CLICK_BACK', 'WEB_NAVIGATION_SOUNDS_PHONE')
                else
                    close()
                end
            end
        end
    else
        b.held.circle = false
    end
    if not keyboard and press(F_Y) then
        if not b.held.y and b.ySeenUp then
            b.held.y = true
            floats('SET_INPUT_EVENT', EV_CIRCLE)
            close()
        end
    else
        b.held.y = false
        b.ySeenUp = true
    end
    if actionFlag(FLAG_CLOSE) ~= 0 then close() end
end

-- ---- every frame (RENDER_BROWSER) -----------------------------------------------------------------------

local HIDE = { 1, 2, 6, 7, 8, 9, 10, 11, 12, 14, 16, 19, 20, 21, 22 }

render = function()
    P.drawn('browser')
    SetScriptGfxDrawOrder(1) -- GFX_ORDER_BEFORE_HUD
    DrawScaleformMovieFullscreen(b.mov, 255, 255, 255, 0, 0)
    for _, component in ipairs(HIDE) do HideHudComponentThisFrame(component) end
    ShowHudComponentThisFrame(3)  -- cash
    ShowHudComponentThisFrame(4)  -- MP cash
    ShowHudComponentThisFrame(13) -- cash change
    ThefeedHideThisFrame()
    DisplayRadar(false)
    SetGameplayCamRelativePitch(0.0, 1.0)
    SetGameplayCamRelativeHeading(0.0)
    -- DISABLE_CONTROL_ACTIONS_GENERAL: the player's controls off, the browser's and pause on.
    DisableAllControlActions(0)
    if not P.firstPerson() then
        EnableControlAction(0, 1, true)
        EnableControlAction(0, 2, true)
    end
    EnableControlAction(0, 199, true)
    EnableControlAction(0, 200, true)
end

--- DO_CHECK_FOR_RAGDOLL_OR_DEAD and their other closing reasons.
local function mustClose()
    local ped = PlayerPedId()
    if GetEntityHealth(ped) < b.health or IsPedRagdoll(ped) or IsEntityDead(ped) then return true end
    if IsPlayerBeingArrested(PlayerId(), true) or IsPauseMenuActive() then return true end
    if IsScreenFadedOut() or IsCutsceneActive() then return true end
    if LocalPlayer.state.invBusy or not LocalPlayer.state.isLoggedIn then return true end
    return false
end

local function shutdown()
    BeginScaleformMovieMethod(b.mov, 'SUPRESS_HISTORY')
    ScaleformMovieMethodAddParamBool(false)
    EndScaleformMovieMethod()
    movieCall('SHUTDOWN_MOVIE')
    Wait(0)
    SetScaleformMovieAsNoLongerNeeded(b.mov)
    SetScaleformMovieAsNoLongerNeeded(b.font)
    StopAudioScene('WEB_GENERAL_BROWSING_SCENE')
    DisplayRadar(true)
    SetPedConfigFlag(PlayerPedId(), 445, false) -- PCF_UseKinematicModeWhenStationary
    P.releaseText()
    local request = b.buying and b.buyRequest or nil
    b = nil
    -- A purchase whose menu was still up (pd_property) ends with the browser, as their while loops do.
    if request then TriggerEvent('pd_phone:client:browserClosed', request) end
    -- "to prevent button press spillover": the controls stay off for a moment.
    local until_ = GetGameTimer() + 500
    local frames = 0
    while GetGameTimer() < until_ or frames < 10 do
        DisableAllControlActions(0)
        DisableAllControlActions(2)
        frames = frames + 1
        Wait(0)
    end
end

--- Opens the browser (the Internet app). The phone stays in the hand (P.apps.internet below).
function P.openBrowser()
    if b then return end
    b = { held = {}, scroll = 0.0, health = GetEntityHealth(PlayerPedId()), loading = false }
    b.font = RequestScaleformMovie('font_lib_web')
    local deadline = GetGameTimer() + 10000
    while not HasScaleformMovieLoaded(b.font) do
        if GetGameTimer() > deadline then b = nil return end
        Wait(0)
    end
    b.mov = RequestScaleformMovie('web_browser')
    while not HasScaleformMovieLoaded(b.mov) do
        if GetGameTimer() > deadline then b = nil return end
        Wait(0)
    end
    floats('SET_WIDESCREEN', GetIsWidescreen() and 1.0 or 0.0)
    floats('SET_BROWSER_SKIN', 1.0) -- Online's
    movieCall('HIDE_CURSOR')
    SetPedConfigFlag(PlayerPedId(), 445, true) -- PCF_UseKinematicModeWhenStationary
    -- The game's own money display reads its wallet and bank stats, which nothing here sets: it showed
    -- "cash $0 bank $0" (feedback 2026-11-17). The player's real money goes into them first (cfx's money example).
    local data = exports.qbx_core:GetPlayerData()
    local money = data and data.money or {}
    StatSetInt(joaat('MP0_WALLET_BALANCE'), math.floor(money.cash or 0), true)
    StatSetInt(joaat('BANK_BALANCE'), math.floor(money.bank or 0), true)
    SetMultiplayerWalletCash()
    SetMultiplayerBankCash()
    setCardLabel()
    StartAudioScene('WEB_GENERAL_BROWSING_SCENE')
    P.drawnReset('browser')
    render()
    Wait(0)
    goTo('WWW_EYEFIND_INFO')
    replay(W.eyefind.text)
    movieCall('SET_DATA_SLOT_EMPTY')
    eyefind()
    render() -- this frame too: the loop below only starts on the next one
    CreateThread(function()
        while b and not b.closing do
            render()
            followLoad()
            if b.waitFrames then
                b.waitFrames = b.waitFrames - 1
                if b.waitFrames <= 0 then b.waitFrames = nil end
            elseif not b.loading then
                followPages()
                followRollover()
            end
            if b.pending and GetGameTimer() >= b.pending.at then
                local url = b.pending.url
                b.pending = nil
                b.expectFailArrive = b.expectFailUrl == true
                b.expectFailUrl = nil
                goTo(url)
            end
            inputs()
            if mustClose() then close() end
            Wait(0)
        end
        setPurchaseLabel(false)
        RemoveMultiplayerWalletCash()       -- always: left on, it stayed in the corner after the browser
        RemoveMultiplayerBankCash()
        if b then shutdown() end
    end)
end

-- Ours (Joe's ask): their appInternet puts the phone away at once (HANG_UP_AND_PUT_AWAY_PHONE(TRUE), in story
-- mode too). Here it stays in the hand, turned sideways as their landscape apps turn it
-- (CELL_HORIZONTAL_MODE_TOGGLE), while the screen phone slides out of the way under the full-screen browser;
-- closing the browser brings it back up on the home screen.
local UP_ROT = vector3(-90.0, 0.0, 0.0)
local SLIDE_MS = 350.0

P.apps.internet = {
    open = function(app, s)
        app.noTransition = true
        P.horizontalMode(true)
        if not s.hidden then
            local start, finish = P.positions()
            P.startMove(finish, start, UP_ROT, UP_ROT, SLIDE_MS, false)
        end
        CreateThread(function()
            P.openBrowser()
            app.browsing = b ~= nil
            if not app.browsing then app.done = true end
        end)
    end,
    frame = function(app, s)
        if app.browsing and not b then app.browsing, app.done = false, true end
        if app.done and not s.move then
            app.done = nil
            P.horizontalMode(false)
            if not s.hidden then
                local start, finish = P.positions()
                P.startMove(start, finish, UP_ROT, UP_ROT, SLIDE_MS + 100.0, true)
            end
            P.backToHome()
        end
    end,
    close = function(instant)
        P.horizontalMode(false)
        -- the phone put away (death, a shop...) closes the browser with it
        if instant == true and b then close() end
    end,
}

-- Dev
P.browserState = function()
    if not b then return nil end
    return { site = b.site, page = b.page, loading = b.loading, lastButton = b.lastButton, d8Property = b.d8Property,
             pending = b.pending and b.pending.url or nil }
end

exports('devWeb', function(what, a, c)
    if not b then return 'closed' end
    if what == 'go' then
        goTo(a)
    elseif what == 'click' then
        b.devClick = { a + 0.0, c + 0.0 }
    elseif what == 'scroll' then
        b.scroll = (a or 1000) + 0.0 -- as the mouse wheel: positive goes down
    elseif what == 'ask' then -- dev: a movie method's int answer (GET_CURRENT_ROLLOVER...)
        return P.ask(b.mov, a, render)
    elseif what == 'call' then -- dev: any movie method, numbers as floats (as their input calls send them)
        floats(a, table.unpack(c or {}))
    elseif what == 'close' then
        close()
    end
    return P.browserState()
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and b then
        SetScaleformMovieAsNoLongerNeeded(b.mov)
        DisplayRadar(true)
    end
end)

-- pd_property's answer to a car website purchase: their success page (GO_TO_WEBSITE of
-- GET_VEHICLE_PURCHASE_SUCCESS_PAGE), or their failure path for that vehicle and the reason on the error page.
AddEventHandler('pd_phone:client:webBoughtVehicle', function(request, ok, reason, successUrl)
    if not b or b.buyRequest ~= request then return end
    b.buying = false
    local buy = b.vehBuy
    b.vehBuy = nil
    if ok and successUrl then
        queueGo(successUrl)
        return
    end
    b.vehFail = 'VSFR_' .. (reason or 'NOT_SAFE')
    local v = buy and vehicleSite(buy.site)
    if v and buy.outcome ~= nil then
        replay(v.failOutcomes[buy.outcome + 1])
        b.expectFailUrl = true
    end
end)

-- pd_property's answer to a Dynasty 8 sale (ours): sold or cancelled, back to the listing (redrawn, the
-- banner gone after a sale; page 4, where the purchase button lands, is a blank holding page GO_BACK can't
-- leave, and the details page has no URL of its own); refused, the site's error page.
AddEventHandler('pd_phone:client:webSold', function(request, ok, reason)
    if not b or b.buyRequest ~= request then return end
    b.buying = false
    b.selling = false
    if ok or reason == 'CANCELED' then
        queueGo(D8_LISTING_URL)
    else
        b.d8Fail = 'MPSFR_NOT_SAFE'
        replay(W.buys.apartment)
    end
end)

-- pd_property's answer to a Dynasty 8 purchase: their success path, or their failure path with the reason.
AddEventHandler('pd_phone:client:webBought', function(request, ok, reason)
    if not b or b.buyRequest ~= request then return end
    b.buying = false
    if ok then
        replay(W.buysOk.apartment)
    else
        b.d8Fail = reason == 'NO_MONEY' and 'MPSFR_INSUFFICIENT_CASH' or reason == 'CANCELED' and 'MPSFR_CANCELED' or 'MPSFR_NOT_SAFE'
        replay(W.buys.apartment)
    end
end)
