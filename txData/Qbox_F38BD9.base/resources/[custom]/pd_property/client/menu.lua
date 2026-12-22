-- Their script menus (menu_public.sch: SET_MENU_TITLE, ADD_MENU_ITEM_TEXT rows with a right-hand text,
-- greyed-out rows, a description) drawn by PropertyMenu.net.dll (C#/NativeUI). The Lua decides the rows and
-- what a choice does, as their SETUP_* / HANDLE_* procedures do; C# only draws and reports keys.
--   Lua -> C#  pd_property:cs:menu (id, title, rows, index)   pd_property:cs:close   pd_property:cs:dev
--   C# -> Lua  pd_property:lua:menu (id, action 'select' | 'back' | 'hover', index)
-- A C# event's handler must not call into other resources (the barber's TRIGGER_EVENT_INTERNAL crash), so
-- the actions are queued for a Lua thread.

Menu = { current = nil }

local queue = {}

--- rows: { { text = 'Exit Apartment', right = '$100', enabled = true, desc = '...' }, ... }
--- handlers: { select = fn(index, row), back = fn(), hover = fn(index, row) } (indexes from 1)
--- opts: { noKeys = true } hides the help keys (a contact's menu while the phone is up).
function Menu.open(id, title, rows, handlers, index, opts)
    if not Menu.current then TriggerEvent('pd_interaction:client:close') end   -- the Interaction Menu goes first
    Menu.current = { id = id, title = title, rows = rows, handlers = handlers or {}, index = index or 1, opts = opts }
    local plain = {}
    for i, r in ipairs(rows) do
        plain[i] = { text = r.text or '', right = r.right or '', enabled = r.enabled ~= false, desc = r.desc or '', badge = r.badge or '' }
    end
    TriggerEvent('pd_property:cs:menu', id, title, plain, (index or 1) - 1, opts and opts.noKeys == true or false)
end

function Menu.close()
    if Menu.current then
        Menu.current = nil
        TriggerEvent('pd_property:cs:close')
    end
end

function Menu.isOpen(id)
    return Menu.current ~= nil and (id == nil or Menu.current.id == id)
end

--- The menu that was just opened goes away (its back handler runs) once the player walks `range` metres from
--- where it opened (feedback 2026-11-17: the exit menu stayed up after walking off from the door).
function Menu.closeWhenAway(range)
    local m = Menu.current
    if not m then return end
    local from = GetEntityCoords(PlayerPedId())
    CreateThread(function()
        while Menu.current == m do
            if #(GetEntityCoords(PlayerPedId()) - from) > (range or 1.5) then
                if m.handlers.back then m.handlers.back() else Menu.close() end
                return
            end
            Wait(100)
        end
    end)
end

AddEventHandler('pd_property:lua:menu', function(id, action, index)
    queue[#queue + 1] = { id = id, action = action, index = (tonumber(index) or 0) + 1 }
end)

CreateThread(function()
    while true do
        if #queue > 0 then
            local item = table.remove(queue, 1)
            local m = Menu.current
            if m and m.id == item.id then
                m.index = item.index
                local fn = m.handlers[item.action]
                -- One queue for every menu: an error in one choice must not leave the rest dead.
                local ok, err = true, nil
                if fn then ok, err = pcall(fn, item.index, m.rows[item.index]) end
                if not ok then print(('^1[pd_property] menu %s (%s): %s^7'):format(tostring(item.id), tostring(item.action), tostring(err))) end
            end
            Wait(0)
        else
            Wait(0)
        end
    end
end)

-- Dev: drive the open menu ('down', 'up', 'select', 'back', or a row number to highlight).
exports('devMenu', function(what)
    -- On a thread of this resource, not inside the caller's export call (the C# event from there crashed the
    -- game: poppedRuntime == runtime).
    CreateThread(function() TriggerEvent('pd_property:cs:dev', tostring(what)) end)
    Wait(300)
    local m = Menu.current
    if not m then return { open = false } end
    local rows = {}
    for i, r in ipairs(m.rows) do rows[i] = (r.enabled == false and '(x) ' or '') .. (r.text or '') .. (r.right and r.right ~= '' and ('  ' .. r.right) or '') end
    return { open = true, id = m.id, title = m.title, index = m.index, rows = rows }
end)
