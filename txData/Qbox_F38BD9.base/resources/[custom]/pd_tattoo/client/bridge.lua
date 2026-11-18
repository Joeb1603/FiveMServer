-- Glue between the browsing session (client/session.lua) and the C# side (TattooShop.net.dll, source in
-- src/TattooShop), which owns the menu and the camera. The menu never talks to the server itself:
-- purchases come through here.
--   Lua -> C#: pd_tattoo:cs:open / result / close / dev
--   C# -> Lua: pd_tattoo:lua:opened / show / buy / remove / notify / closed

local OPEN_TIMEOUT_MS = 8000
local waiting -- promise while the menu is opening

--- What the character has, as the text the C# side reads:  w <key> (worn)   o <key> (bought, taken off)
local function ownedText(state)
    local lines = {}
    for _, key in ipairs(state.worn or {}) do lines[#lines + 1] = 'w\t' .. key end
    for _, key in ipairs(state.off or {}) do lines[#lines + 1] = 'o\t' .. key end
    return table.concat(lines, '\n')
end

AddEventHandler('pd_tattoo:lua:opened', function(ok, reason)
    if waiting then waiting:resolve({ ok == true, reason }) end
end)

--- Opens the menu and camera for a session; returns true, or false and a reason. Blocks until C# answers.
function Tattoo.menuOpen(s)
    local p = promise.new()
    waiting = p
    SetTimeout(OPEN_TIMEOUT_MS, function()
        if waiting == p then p:resolve({ false, 'The parlour did not respond.' }) end
    end)
    local data = s.data
    TriggerEvent('pd_tattoo:cs:safe', data.safe ~= false)   -- the Interaction Menu's Safe Tattoos (ours)
    TriggerEvent('pd_tattoo:cs:open', s.shop.id, s.clone, data.version, data.sex, ownedText(data.state), data.cash, data.bank, data.who)
    local result = Citizen.Await(p)
    waiting = nil
    return result[1], result[2]
end

--- Forced close (death, logout, leaving): the camera goes.
function Tattoo.menuClose(how)
    TriggerEvent('pd_tattoo:cs:close', how)
end

local function answer(request, ok, result, message)
    if ok then
        TriggerEvent('pd_tattoo:cs:result', request, true, ownedText(result.state), result.cash or -1, result.bank or -1, message or '')
    else
        TriggerEvent('pd_tattoo:cs:result', request, false, '', -1, -1, message or '')
    end
end

-- The highlighted row changed: the clone shows these tattoos (comma separated keys) with this arm pose.
AddEventHandler('pd_tattoo:lua:show', function(keys, arm)
    local list = {}
    for key in tostring(keys or ''):gmatch('[^,]+') do list[#list + 1] = key end
    Tattoo.show(list, arm)
end)

local function changed(result)
    local s = Tattoo.session()
    if s then s.data.state = result.state end
    Tattoo.setWorn(result.state.all)   -- the player's own ped wears it at once (the camera doesn't see it)
end

AddEventHandler('pd_tattoo:lua:buy', function(request, key, price, name)
    local s = Tattoo.session()
    if not s then return end
    CreateThread(function()
        local ok, result = lib.callback.await('pd_tattoo:buy', false, key, price, s.data.version)
        if ok then
            changed(result)
            Tattoo.artistApplied()
            local text = Tattoo.text('TAT_BUY') or 'Item purchased.'
            if price > 0 then text = ('%s %s, $%d (%s).'):format(text, name or '', price, result.account) end
            Tattoo.notify(text, 'success')
            answer(request, true, result)
        else
            answer(request, false, nil, result or 'You cannot buy that.')
        end
    end)
end)

AddEventHandler('pd_tattoo:lua:remove', function(request, key, name)
    if not Tattoo.session() then return end
    CreateThread(function()
        local ok, result = lib.callback.await('pd_tattoo:remove', false, key)
        if ok then
            changed(result)
            Tattoo.notify(('%s %s'):format(Tattoo.text('TAT_REM') or 'Item removed.', name or ''))
            answer(request, true, result)
        else
            answer(request, false, nil, result or 'That did not work.')
        end
    end)
end)

AddEventHandler('pd_tattoo:lua:notify', function(text)
    if Tattoo.inSession() and type(text) == 'string' then Tattoo.notify(text) end
end)
AddEventHandler('pd_tattoo:lua:closed', function() CreateThread(Tattoo.leave) end)

-- Dev/testing: drive the menu (no keys needed; tools/fivem/input.py sends real ones). `cmd` = down, up,
-- row <n>, find <text>, open <zone row>, select, back, zoom on|off, turn <degrees>.
AddEventHandler('pd_tattoo:client:devMenu', function(cmd, arg) TriggerEvent('pd_tattoo:cs:dev', cmd, arg) end)
-- Dev/testing: call the server callbacks directly with any arguments (the server must refuse bad ones).
exports('devBuy', function(key, price, version)
    local s = Tattoo.session()
    local ok, result = lib.callback.await('pd_tattoo:buy', false, key, price, version or (s and s.data.version))
    if ok then changed(result) end
    return { ok = ok, result = result }
end)
exports('devRemove', function(key)
    local ok, result = lib.callback.await('pd_tattoo:remove', false, key)
    if ok then changed(result) end
    return { ok = ok, result = result }
end)
