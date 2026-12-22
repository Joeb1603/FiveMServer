-- Buying a car on the websites (pd_phone's browser hands the purchase over), as appInternet.sc's GTA Online
-- path: the server works out the vehicle, colour, price and their checks (server/web.lua); here their
-- replace menu over the browser when they'd show it (HANDLE_REPLACE_MP_SV_MENU: "DEL_VEH_SEL0" the
-- properties, "DEL_VEH_SEL3" a garage's spots, their warning before a car is replaced), the model's own
-- extras read off a hidden car (their CREATE_AND_POPULATE_VEHICLE_DETAILS_FOR_MP_WEBSITE_VEHICLE_BUY makes
-- one 200 m above the player), and afterwards their feed message (DO_VEHICLE_PURCHASE_NOTIFICATION_FEED_MESSAGE:
-- the site's picture, "Your ~a~ will be delivered to your Garage shortly.").
-- The answer goes back to the browser (pd_phone:client:webBoughtVehicle), which shows their success page or
-- the site's error page with the reason.

local FE_WARNING_YES_NO = 4 + 32                 -- FE_WARNING_YES | FE_WARNING_NO

local cancelled = {}

-- The browser closed (their DO_CHECK_TO_TERMINATE_WHILE_LOOPS): the purchase ends with it.
AddEventHandler('pd_phone:client:browserClosed', function(request)
    cancelled[request] = true
    if Menu.isOpen('webveh0') or Menu.isOpen('webveh1') then Menu.close() end
end)

local function has(n, f) return math.floor((n or 0) / f) % 2 == 1 end

local function carName(hash)
    local label = GetDisplayNameFromVehicleModel(hash or 0)
    local text = GetLabelText(label)
    return text ~= 'NULL' and text or label
end

--- A garage spot's row (SETUP_REPLACE_MP_SV_MENU level 1): the car in it, or "Empty".
local function spotRow(s)
    if not s.id then
        return { text = GetLabelText('MP_MAN_VEH_S'), desc = GetLabelText('DEL_VEH_SEL2') }
    end
    local label = 'PIL_MP_VEH_01'
    if has(s.flags, 4) then label = 'MP_MAN_VEH_S11'                     -- impounded
    elseif has(s.flags, 2) and has(s.flags, 8) then label = 'MP_MAN_VEH_S01' end -- destroyed, insured
    return { text = Prop.text(label, carName(s.hash)), desc = GetLabelText('MP_PROP_SC_1') }
end

--- Their replace menu. done(slot, display) or done(nil) when the player backs out.
local function pickSpot(offer, done, stop)
    local level0
    local function level1(g, from)
        local rows = {}
        for i, s in ipairs(g.spots) do rows[i] = spotRow(s) end
        Menu.open('webveh1', GetLabelText('DEL_VEH_SEL3'), rows, {
            select = function(i)
                local s = g.spots[i]
                Menu.close()
                if s.id and not Prop.warning('PLYVEH_CM_CONT', 'PLYVEH_CM_1B', nil, nil, nil, FE_WARNING_YES_NO, stop) then
                    if stop() then return end
                    level1(g, from)
                    return
                end
                done(g.slot, s.display)
            end,
            back = function() Menu.close() level0(from) end,
        })
    end
    level0 = function(index)
        local rows = {}
        for i, g in ipairs(offer.garages) do
            rows[i] = { text = GetLabelText(Prop.nameLabel(g.property)), desc = GetLabelText('DEL_VEH_SEL1') }
        end
        Menu.open('webveh0', GetLabelText('DEL_VEH_SEL0'), rows, {
            select = function(i)
                local g = offer.garages[i]
                -- A property with room takes it straight away (MP_SAVE_VEHICLE_GET_EMPTY_DISPLAY_SLOT).
                if g.empty then Menu.close() done(g.slot, g.empty) return end
                Menu.close()
                level1(g, i)
            end,
            back = function() Menu.close() done(nil) end,
        }, index)
    end
    level0(1)
end

--- Which extras a fresh car of this model has on (their temporary vehicle, never networked).
local function modelExtras(model)
    local hash = joaat(model)
    if not IsModelInCdimage(hash) then return {} end
    RequestModel(hash)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(hash) and GetGameTimer() < t do Wait(0) end
    if not HasModelLoaded(hash) then return {} end
    local p = GetEntityCoords(PlayerPedId())
    local veh = CreateVehicle(hash, p.x, p.y, p.z + 200.0, 0.0, false, false)
    SetModelAsNoLongerNeeded(hash)
    if veh == 0 then return {} end
    FreezeEntityPosition(veh, true)
    SetEntityVisible(veh, false, false)
    SetEntityCollision(veh, false, false)
    local out = {}
    for n = 1, 12 do
        if DoesExtraExist(veh, n) then out[tostring(n)] = IsVehicleExtraTurnedOn(veh, n) and true or false end
    end
    DeleteEntity(veh)
    return out
end

local function feed(picture, label, stored)
    -- Ours for a car that went into vehicle storage (client/sell.lua's PD_STOR_DEL).
    BeginTextCommandThefeedPost(stored and 'PD_STOR_DEL' or 'DELVIRL')
    AddTextComponentSubstringTextLabel(label)
    EndTextCommandThefeedPostMessagetext(picture, picture, false, 0, GetLabelText('DELPURCN'), '')
    EndTextCommandThefeedPostTicker(false, true)
end

AddEventHandler('pd_property:client:webBuyVehicle', function(site, from, clicks, request)
    CreateThread(function()
        local function reply(ok, reason, url)
            TriggerEvent('pd_phone:client:webBoughtVehicle', request, ok, reason, url)
        end
        local o = lib.callback.await('pd_property:vehicleOffer', false, site, from, clicks)
        if cancelled[request] then return end
        if not o or not o.ok then reply(false, o and o.reason or 'NOT_SAFE') return end
        local slot, display
        if o.storage then
            slot = 'storage'          -- no garage of yours takes it: vehicle storage (ours)
        elseif o.auto then
            slot, display = o.auto.slot, o.auto.display
        else
            local waiting = true
            pickSpot(o, function(s, d) slot, display, waiting = s, d, false end, function() return cancelled[request] end)
            while waiting and not cancelled[request] do Wait(0) end
            if cancelled[request] then return end
            if not slot then reply(false, 'CANCELED') return end
        end
        local extras = modelExtras(o.model)
        if cancelled[request] then return end
        local r = lib.callback.await('pd_property:vehicleBuy', false, site, from, clicks, slot, display, extras,
            o.version)
        if not r or not r.ok then reply(false, r and r.reason or 'NOT_SAFE') return end
        reply(true, nil, r.success)
        feed(r.picture, r.label, r.stored)
    end)
end)
