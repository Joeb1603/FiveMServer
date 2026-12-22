-- Glue between the visit (client/session.lua, client/chair.lua) and the C# side (BarberShop.net.dll, source in
-- src/BarberShop), which owns the menu, the colour bar and the browse camera. The menu never talks to the
-- server itself: purchases come through here.
--   Lua -> C#: pd_barber:cs:open / result / close / cam / dev
--   C# -> Lua: pd_barber:lua:opened / show / buy / notify / closed

local OPEN_TIMEOUT_MS = 8000
local waiting -- promise while the menu is opening

--- The player's look as the text the C# side reads:
---   hair <drawable> <texture> <colour> <highlight>
---   ov <slot> <index or -1> <opacity> <colour> <second colour>
---   eyes <colour>
local function lookText(look)
    local lines = { ('hair\t%d\t%d\t%d\t%d'):format(look.hair[1], look.hair[2], look.hair[3], look.hair[4]) }
    for slot, o in pairs(look.overlays) do
        lines[#lines + 1] = ('ov\t%d\t%d\t%.4f\t%d\t%d'):format(slot, o[1], o[2] or 1.0, o[3] or 0, o[4] or 0)
    end
    lines[#lines + 1] = ('eyes\t%d'):format(look.eyes)
    return table.concat(lines, '\n')
end

AddEventHandler('pd_barber:lua:opened', function(ok, reason)
    if waiting then waiting:resolve({ ok == true, reason }) end
end)

--- Opens the menu and browse camera for a visit; returns true, or false and a reason. Blocks until C# answers.
function Barber.menuOpen(s)
    local p = promise.new()
    waiting = p
    SetTimeout(OPEN_TIMEOUT_MS, function()
        if waiting == p then p:resolve({ false, 'The barber did not respond.' }) end
    end)
    local data = s.data
    TriggerEvent('pd_barber:cs:open', s.shop.id, s.clone, data.version, data.sex, lookText(s.look), data.cash, data.bank, data.who)
    local result = Citizen.Await(p)
    waiting = nil
    return result[1], result[2]
end

--- Forced close (death, logout, leaving): the camera goes.
function Barber.menuClose(how)
    TriggerEvent('pd_barber:cs:close', how)
end

--- A server callback that always comes back: false and why when it fails (ox_lib throws on a lost answer), so the
--- menu is never left waiting for good.
local function ask(name, ...)
    local r = table.pack(pcall(lib.callback.await, name, false, ...))
    if r[1] then return table.unpack(r, 2, r.n) end
    print(('^3[pd_barber] %s: %s^7'):format(name, tostring(r[2])))
    return false, 'That did not work. Try again.'
end

local function answer(request, ok, look, cash, bank, message)
    TriggerEvent('pd_barber:cs:result', request, ok, look and lookText(look) or '', cash or -1, bank or -1, message or '')
end

-- The highlighted row (or its colours/opacity) changed: the clone shows it. option -1 = the look as it is.
-- Applied from our own thread, not inside the C# event: dressing the clone goes through pd_tattoo and illenium
-- and back into this resource (the hair overlay), and doing that nested inside a call from the C# runtime
-- crashed the game (FiveM's "poppedRuntime == runtime"). The latest request wins.
local queuedShow
AddEventHandler('pd_barber:lua:show', function(menu, option, tint1, tint2, opacity)
    queuedShow = { menu, tonumber(option), tonumber(tint1), tonumber(tint2), tonumber(opacity) }
end)
CreateThread(function()
    while true do
        if queuedShow then
            local q = queuedShow
            queuedShow = nil
            Barber.show(q[1], q[2], q[3], q[4], q[5])
            Wait(0)
        else
            Wait(Barber.inSession() and 0 or 250)
        end
    end
end)

AddEventHandler('pd_barber:lua:buy', function(request, menu, option, tint1, tint2, opacity, price, name)
    local s = Barber.session()
    if not s then return end
    option, tint1, tint2, opacity, price = tonumber(option), tonumber(tint1), tonumber(tint2), tonumber(opacity), tonumber(price)
    local row = Barber.row(s.data.sex, menu, option)
    if not row then return answer(request, false, nil, -1, -1, 'That is not done here.') end
    CreateThread(function()
        local ok, result = ask('pd_barber:buy', menu, option, tint1, tint2, opacity, price, s.data.version)
        if not ok then return answer(request, false, nil, -1, -1, result or 'You cannot buy that.') end
        if Barber.session() ~= s then return Barber.late(s, row, tint1, tint2, opacity) end
        TriggerEvent('pd_barber:cs:cam', false)          -- their cut camera takes over
        -- An error in the scene must not leave the customer in the chair with no menu: the browse camera and the
        -- answer come back whatever happens.
        local ran, done = pcall(Barber.cut, menu, row, tint1, tint2, opacity)
        if not ran then
            print(('^1[pd_barber] cut: %s^7'):format(tostring(done)))
            s.cutting = false
            Barber.dropAnimatedCam(s)
        end
        if Barber.session() ~= s then return end
        if done or not ran then TriggerEvent('pd_barber:cs:cam', true) end
        local text = Barber.text('HAIR_PURCHASED') or 'Item purchased.'
        if price > 0 then text = ('%s, $%d (%s).'):format(name or 'Item purchased', price, result.account) end
        Barber.notify(text, 'success')
        answer(request, true, s.look, result.cash, result.bank, '')
    end)
end)

AddEventHandler('pd_barber:lua:notify', function(text)
    if Barber.inSession() and type(text) == 'string' then Barber.notify(text) end
end)
AddEventHandler('pd_barber:lua:closed', function() CreateThread(Barber.leave) end)

-- Dev/testing: drive the menu (no keys needed; tools/fivem/input.py sends real ones). `cmd` = down, up, row <n>,
-- find <text>, open <menu name or text>, select, back, colour <+n|-n>, highlight <+n|-n>, opacity <+n|-n>,
-- turn <degrees>.
AddEventHandler('pd_barber:client:devMenu', function(cmd, arg) TriggerEvent('pd_barber:cs:dev', cmd, arg) end)
-- Dev/testing: call the server callback directly with any arguments (the server must refuse bad ones).
exports('devBuy', function(menu, option, tint1, tint2, opacity, price, version)
    local s = Barber.session()
    local ok, result = lib.callback.await('pd_barber:buy', false, menu, option, tint1, tint2, opacity, price,
        version or (s and s.data.version))
    return { ok = ok, result = result }
end)
exports('devLook', function() return Barber.readLook(cache.ped) end)
-- Dev/testing: a row of the data (sex, their menu name, their option number), and a menu's colours.
exports('devRow', function(sex, menu, option) return Barber.row(sex, menu, option) end)
exports('devRows', function(sex, menu) return Barber.rows[sex] and Barber.rows[sex][menu] end)
exports('devPalette', function(sex, menu) return Barber.palettes[sex] and Barber.palettes[sex][menu] end)
