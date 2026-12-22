-- Glue between the browsing session (client/session.lua) and the C# side (GunShop.net.dll, source in
-- src/GunShop), which owns the wall, the camera and the menu. The menu never talks to the server
-- itself: purchases come through here.
--   Lua -> C#: pd_guns:cs:open / result / close / dev
--   C# -> Lua: pd_guns:lua:opened / buy / equip / focus / notify / closed

local OPEN_TIMEOUT_MS = 8000
local waiting -- promise while the menu is opening

--- What the character owns, as the text the C# side reads:
---   w <weapon>   c <weapon> <attachment> <0|1 on>   t <weapon> <tint> <0|1 on>   a <ammo type> <rounds>
local function ownedText(state)
    local lines = {}
    for key, w in pairs(state.weapons) do
        lines[#lines + 1] = ('w\t%s'):format(key)
        for name, on in pairs(w.comps) do lines[#lines + 1] = ('c\t%s\t%s\t%d'):format(key, name, on and 1 or 0) end
        for index, on in pairs(w.tints) do lines[#lines + 1] = ('t\t%s\t%s\t%d'):format(key, index, on and 1 or 0) end
    end
    for ammoType, amount in pairs(state.ammo) do lines[#lines + 1] = ('a\t%s\t%d'):format(ammoType, amount) end
    return table.concat(lines, '\n')
end

AddEventHandler('pd_guns:lua:opened', function(ok, reason)
    if waiting then waiting:resolve({ ok == true, reason }) end
end)

--- Opens the wall and menu for a session; returns true, or false and a reason. Blocks until C# answers.
function Guns.menuOpen(s)
    local p = promise.new()
    waiting = p
    SetTimeout(OPEN_TIMEOUT_MS, function()
        if waiting == p then p:resolve({ false, 'The shop did not respond.' }) end
    end)
    local data = s.data
    TriggerEvent('pd_guns:cs:open', s.shop.id, s.locate.index, data.version, ownedText(data.state), data.cash, data.bank)
    local result = Citizen.Await(p)
    waiting = nil
    return result[1], result[2]
end

--- Forced close (death, logout, leaving): the wall props come back and the camera goes.
function Guns.menuClose(how)
    TriggerEvent('pd_guns:cs:close', how)
end

--- A server callback that always comes back: false and why when it fails (ox_lib throws on a lost answer), so the
--- menu is never left waiting for good.
local function ask(name, ...)
    local r = table.pack(pcall(lib.callback.await, name, false, ...))
    if r[1] then return table.unpack(r, 2, r.n) end
    print(('^3[pd_guns] %s: %s^7'):format(name, tostring(r[2])))
    return false, 'That did not work. Try again.'
end

local function answer(request, ok, result)
    if ok then
        TriggerEvent('pd_guns:cs:result', request, true, ownedText(result.state), result.cash or -1, result.bank or -1)
    else
        TriggerEvent('pd_guns:cs:result', request, false, '', -1, -1)
    end
end

AddEventHandler('pd_guns:lua:buy', function(request, kind, key, sub, price, name)
    local s = Guns.session()
    if not s then return end
    CreateThread(function()
        local ok, result = ask('pd_guns:buy', kind, key, sub, price, s.data.version, Guns.ammoNow(key))
        if ok then
            Guns.apply(result.state, 'buy', result)
            if price > 0 then
                Guns.notify(('Bought %s for $%d (%s).'):format(name or 'it', price, result.account), 'success')
            end
            Guns.clerkSold()
        else
            Guns.notify(result or 'You cannot buy that.', 'error')
        end
        answer(request, ok, result)
    end)
end)

AddEventHandler('pd_guns:lua:equip', function(request, key, item, on)
    if not Guns.session() then return end
    CreateThread(function()
        local ok, result = ask('pd_guns:equip', key, item, on == true)
        if ok then
            Guns.apply(result.state, 'buy', result)
        else
            Guns.notify(result or 'That did not work.', 'error')
        end
        answer(request, ok, result)
    end)
end)

-- The gun the player is looking at changed: the clerk looks at it and may say something.
AddEventHandler('pd_guns:lua:focus', function(key, group, x, y, z)
    Guns.clerkFocus(key, tonumber(group), vec3(x + 0.0, y + 0.0, z + 0.0))
end)

AddEventHandler('pd_guns:lua:notify', function(text)
    if Guns.inSession() and type(text) == 'string' then Guns.notify(text) end
end)
AddEventHandler('pd_guns:lua:closed', function() CreateThread(Guns.leave) end)

-- Dev/testing: drive the menu (no keys needed; tools/fivem/input.py sends real ones). `cmd` = up/down/left/right (on the
-- wall), select, back, zoom, row <n>, find <text>.
AddEventHandler('pd_guns:client:devMenu', function(cmd, arg) TriggerEvent('pd_guns:cs:dev', cmd, arg) end)
-- Dev/testing: call the server callbacks directly with any arguments (the server must refuse bad ones).
exports('devBuy', function(kind, key, sub, price, version, ammoNow)
    local s = Guns.session()
    local ok, result = lib.callback.await('pd_guns:buy', false, kind, key, sub, price, version or (s and s.data.version), ammoNow or 0)
    if ok then Guns.apply(result.state, 'buy', result) end
    return { ok = ok, result = result }
end)
exports('devEquip', function(key, item, on)
    local ok, result = lib.callback.await('pd_guns:equip', false, key, item, on)
    return { ok = ok, result = result }
end)
