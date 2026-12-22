-- Their script menus (menu_public.sch: SET_MENU_TITLE, ADD_MENU_ITEM_TEXT rows with a right-hand text,
-- greyed-out rows, a description) drawn by PropertyMenu.net.dll (C#/NativeUI). The Lua decides the rows and
-- what a choice does, as their SETUP_* / HANDLE_* procedures do; C# only draws and reports keys.
--   Lua -> C#  pd_interaction:cs:menu (id, title, rows, index)   pd_interaction:cs:close   pd_interaction:cs:dev
--   C# -> Lua  pd_interaction:lua:menu (id, action 'select' | 'back' | 'hover', index)
-- A C# event's handler must not call into other resources (the barber's TRIGGER_EVENT_INTERNAL crash), so
-- the actions are queued for a Lua thread.

Menu = { current = nil }

local queue = {}

-- A page often waits for the server before it draws. What the player did meanwhile counts: each thing they do runs
-- as a chain (Menu.run, or the queue below), and a chain may only draw while the menu is as it was when the chain began,
-- or as the chain itself left it. Closing the menu (M, a death, a property's menu) ends every chain.
local epoch, drawn = 0, 0
local chains = setmetatable({}, { __mode = 'k' })      -- coroutine -> { epoch, drawn }

local function begin() chains[coroutine.running()] = { epoch = epoch, drawn = drawn } end

--- May the running chain still draw?
function Menu.live()
    local c = chains[coroutine.running()]
    return not c or (c.epoch == epoch and c.drawn == drawn)
end

local acting = 0            -- the player's own chains under way (not a page's background refresh)

--- Is something the player chose still waiting to draw? A refresh then leaves the page alone, or it would end that chain.
function Menu.acting() return acting > 0 end

local function guarded(fn, ...)
    begin()
    acting = acting + 1
    local ok, err = pcall(fn, ...)
    acting = acting - 1
    if not ok then
        print(('^1[pd_interaction] %s^7'):format(tostring(err)))
        Menu.close()
    end
end

--- A page's own refresh from the server, as a chain that doesn't count as the player's.
function Menu.background(fn)
    CreateThread(function()
        begin()
        local ok, err = pcall(fn)
        if not ok then print(('^1[pd_interaction] %s^7'):format(tostring(err))) end
    end)
end

--- Runs `fn` as a chain on a thread of its own; an error closes the menu, no more.
function Menu.run(fn, ...)
    local args = table.pack(...)
    CreateThread(function() guarded(fn, table.unpack(args, 1, args.n)) end)
end

--- rows: { { text = 'Exit Apartment', right = '$100', enabled = true, desc = '...' }, ... }
--- handlers: { select = fn(index, row), back = fn(), hover = fn(index, row), closed = fn() } (indexes from 1; closed: the
--- menu was shut from this page, not left with Back)
--- opts: { noKeys = true } hides the help keys (a contact's menu while the phone is up).
function Menu.open(id, title, rows, handlers, index, opts)
    if not Menu.live() then return false end
    drawn = drawn + 1
    local c = chains[coroutine.running()]
    if c then c.drawn = drawn end
    Menu.current = { id = id, title = title, rows = rows, handlers = handlers or {}, index = index or 1, opts = opts }
    local plain = {}
    for i, r in ipairs(rows) do
        plain[i] = { text = r.text or '', right = r.right or '', enabled = r.enabled ~= false, desc = r.desc or '', badge = r.badge or '' }
    end
    TriggerEvent('pd_interaction:cs:menu', id, title, plain, (index or 1) - 1, opts and opts.noKeys == true or false)
    return true
end

--- Off the screen for a moment; the chain that did it opens a page again.
function Menu.hide()
    if Menu.current then
        Menu.current = nil
        TriggerEvent('pd_interaction:cs:close')
    end
end

function Menu.close()
    epoch = epoch + 1
    local m = Menu.current
    Menu.hide()
    if m and m.handlers.closed then CreateThread(m.handlers.closed) end
end

function Menu.isOpen(id)
    return Menu.current ~= nil and (id == nil or Menu.current.id == id)
end

AddEventHandler('pd_interaction:lua:menu', function(id, action, index)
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
                if fn then guarded(fn, item.index, m.rows[item.index]) end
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
    -- game: poppedRuntime == runtime; pd_property's menu.lua).
    CreateThread(function() TriggerEvent('pd_interaction:cs:dev', tostring(what)) end)
    Wait(300)
    local m = Menu.current
    if not m then return { open = false } end
    local rows = {}
    for i, r in ipairs(m.rows) do rows[i] = (r.enabled == false and '(x) ' or '') .. (r.text or '') .. (r.right and r.right ~= '' and ('  ' .. r.right) or '') end
    return { open = true, id = m.id, title = m.title, index = m.index, rows = rows }
end)
