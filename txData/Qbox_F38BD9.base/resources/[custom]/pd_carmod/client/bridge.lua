-- Glue between this Lua side and the C# menu (CarModShop.net.dll, source in src/CarModShop).
-- Lua -> C#: pd_carmod:cs:open / result / close / dev        C# -> Lua: pd_carmod:lua:opened / buy / closed / notify
-- Purchases go through the server here; the menu never talks to the server itself.

local openWait -- promise while the menu is opening

AddEventHandler('pd_carmod:lua:opened', function(ok, reason)
    if openWait then openWait:resolve({ ok = ok, reason = reason }) end
end)

function Carmod.menuOpen(s)
    openWait = promise.new()
    local d = s.data
    TriggerEvent('pd_carmod:cs:open', s.net, d.model, d.root, d.version, d.cash, d.bank, s.shop.banner, s.shop.interior)
    local result = Citizen.Await(openWait)
    openWait = nil
    return result.ok, result.reason
end

function Carmod.menuClose(how)
    TriggerEvent('pd_carmod:cs:close', how)
end

AddEventHandler('pd_carmod:lua:closed', function()
    CreateThread(Carmod.leave)
end)

AddEventHandler('pd_carmod:lua:notify', function(text)
    Carmod.notify(text, 'inform')
end)

AddEventHandler('pd_carmod:lua:buy', function(request, page, index, price)
    CreateThread(function()
        local s = Carmod.session()
        if not s then return end
        local ok, data = lib.callback.await('pd_carmod:buy', false, page, index, price, s.data.version)
        if ok then
            s.bought = true
            local message = data.saved and 'Done. It will be on the car next time you take it out.' or nil
            TriggerEvent('pd_carmod:cs:result', request, true, message, data.cash, data.bank)
        else
            TriggerEvent('pd_carmod:cs:result', request, false, data or 'That did not work.', nil, nil)
        end
    end)
end)

-- Dev: drive the menu from devexec (tools/carmod/menu.py), and fire requests straight at the server
-- (tools/fivem/snippets/carmod_refusals.lua): the server must refuse whatever doesn't add up.
exports('devMenu', function(cmd, arg) TriggerEvent('pd_carmod:cs:dev', cmd, arg) end)
exports('devBuy', function(page, index, price, version)
    local ok, result = lib.callback.await('pd_carmod:buy', false, page, index, price, version or Carmod.version)
    return { ok = ok, result = result }
end)
exports('devEnterRaw', function(shopId, net)
    local ok, result, why = lib.callback.await('pd_carmod:enter', false, shopId, net)
    if ok then TriggerServerEvent('pd_carmod:server:exit') end -- only asking: no visit follows
    return { ok = ok, result = type(result) == 'string' and result or nil, why = why }
end)
exports('devPage', function(model)
    local car = Carmod.cars[model]
    return car and car.root
end)
exports('devVersion', function() return Carmod.version end)
