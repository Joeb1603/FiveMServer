-- Glue between the shop session (client/session.lua) and the C# menu (ClothingShop.net.dll, source in
-- src/ClothingShop). The menu never talks to the server itself: purchases come through here.
--   Lua -> C#: pd_clothing:cs:open / buyResult / close / dev
--   C# -> Lua: pd_clothing:lua:opened / buy / dirty / notify / closed

local OPEN_TIMEOUT_MS = 5000
local waiting -- promise while the menu is opening

local function notify(text, _kind)
    PDNotice(Clothing.inSession(), text)
end

AddEventHandler('pd_clothing:lua:opened', function(ok, reason)
    if waiting then waiting:resolve({ ok == true, reason }) end
end)

--- Opens the menu for a session; returns true, or false and a reason. Blocks until the menu answers.
function Clothing.menuOpen(s)
    local p = promise.new()
    waiting = p
    SetTimeout(OPEN_TIMEOUT_MS, function()
        if waiting == p then p:resolve({ false, 'The shop menu did not respond.' }) end
    end)
    local shop, data = s.shop, s.data
    TriggerEvent('pd_clothing:cs:open', shop.tier, shop.brand, shop.banner, data.sex, data.version, data.owned,
        data.cash, data.bank, GetGameBuildNumber(), s.mode or 'shop', data.outfits or '')
    local result = Citizen.Await(p)
    waiting = nil
    return result[1], result[2]
end

--- Forced close (death, logout, leaving): the menu puts back anything only being previewed.
function Clothing.menuClose(how)
    TriggerEvent('pd_clothing:cs:close', how)
end

--- A server callback that always comes back: false and why when it fails (ox_lib throws on a lost answer), so the
--- menu is never left waiting for good.
local function ask(name, ...)
    local r = table.pack(pcall(lib.callback.await, name, false, ...))
    if r[1] then return table.unpack(r, 2, r.n) end
    print(('^3[pd_clothing] %s: %s^7'):format(name, tostring(r[2])))
    return false, 'That did not work. Try again.'
end

AddEventHandler('pd_clothing:lua:buy', function(request, key, price, name)
    local version = Clothing.sessionVersion()
    if not version then return end
    CreateThread(function()
        local ok, result = ask('pd_clothing:buy', key, price, version)
        if ok then
            notify(('Bought %s for $%d (%s).'):format(name or 'it', price, result.account), 'success')
            TriggerEvent('pd_clothing:cs:buyResult', request, true, result.cash, result.bank)
        else
            notify(result or 'You cannot buy that.', 'error')
            TriggerEvent('pd_clothing:cs:buyResult', request, false, false, false)
        end
    end)
end)

AddEventHandler('pd_clothing:lua:dirty', function() Clothing.markDirty() end)
AddEventHandler('pd_clothing:lua:notify', function(text)
    if Clothing.inSession() and type(text) == 'string' then notify(text) end
end)
AddEventHandler('pd_clothing:lua:closed', function() CreateThread(Clothing.leave) end)

-- Dev/testing: drive the menu (no keys needed; tools/fivem/input.py sends real ones). `cmd` = down/up/left/right/row/
-- select/back/open, e.g. TriggerEvent('pd_clothing:client:devMenu', 'open', 'Tops/Shirts').
AddEventHandler('pd_clothing:client:devMenu', function(cmd, arg) TriggerEvent('pd_clothing:cs:dev', cmd, arg) end)
-- Dev/testing: call the buy callback directly with any arguments (the server must refuse bad ones).
exports('devBuy', function(key, price, version)
    local ok, result = lib.callback.await('pd_clothing:buy', false, key, price, version or Clothing.sessionVersion())
    return { ok = ok, result = result }
end)
