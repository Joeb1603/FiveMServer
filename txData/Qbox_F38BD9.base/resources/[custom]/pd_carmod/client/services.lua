-- Los Santos Customs' GTA Online pages (Loss/Theft Prevention, Sell) come from pd_property, which keeps the
-- saved cars: what they show when a visit opens (pd_property:lscState), and each choice checked and charged
-- there (lscTracker / lscInsure / lscSell). The menu side is src/CarModShop/Services.cs.

local function state(s)
    return lib.callback.await('pd_property:lscState', false, s.net, lib.getVehicleProperties(s.veh))
end

function Carmod.sendServices(s)
    if s.shop.kind ~= 'lsc' or GetResourceState('pd_property') ~= 'started' then return end
    local st = state(s)
    if st and Carmod.session() == s then TriggerEvent('pd_carmod:cs:services', st) end
end

local CALLBACKS = { tracker = 'pd_property:lscTracker', insure = 'pd_property:lscInsure', sell = 'pd_property:lscSell' }

AddEventHandler('pd_carmod:lua:service', function(request, what)
    CreateThread(function()
        local s = Carmod.session()
        if not s or not CALLBACKS[what] then return end
        -- The server deletes the car before it answers, and the visit ends as the car goes: finish (session.lua) has
        -- to know by then that it was sold.
        if what == 'sell' then
            s.selling = true
            DoScreenFadeOut(500)
        end
        local r = Carmod.ask(CALLBACKS[what], s.net, lib.getVehicleProperties(s.veh)) or {}
        if type(r) ~= 'table' then r = {} end
        if not r.ok then s.selling = nil end
        if r.ok then s.bought = true end
        if what == 'sell' and r.ok then
            s.sold = true                            -- the visit ends by itself (the car is gone); finish puts
            return                                   -- the player outside the door (session.lua)
        end
        if what == 'sell' then DoScreenFadeIn(500) end
        local st = r.ok and state(s) or nil
        TriggerEvent('pd_carmod:cs:serviceResult', request, r.ok == true, r.label, st, st and st.cash, st and st.bank)
    end)
end)
