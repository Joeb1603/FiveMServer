-- The games console on an apartment's TV (tools/heist/PLAN.md M3, H3): the way into the heists, which are a
-- sealed game (nothing on a run touches the real world). G while sitting at the TV or watching it (pd_property's
-- client/tv.lua fires pd_heist:client:console) opens it:
--   * the owner: the five heists in Lester's order (greyed until the one before is done as leader; the one on
--     marked), the heist-only balance; a heist picked (the first time, Lester's offer plays) lists its setups and
--     finale, each opening the board full screen on it as the lobby (client/board.lua Board.openConsole: crew,
--     difficulty, bots, Enter to launch), and Invite to Apartment (pd_property's invites) for the crew;
--   * a guest: the owner's board, read-only, to see what is being planned.
-- Drawn by PropertyMenu.net.dll (client/menu.lua). While it is up, the TV leaves its keys alone
-- (pd_property:client:consoleOpen / consoleClosed).

local open = false

local function money(n) return ('$%s'):format(tostring(math.floor(n or 0)):reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')) end

local function setOpen(on)
    open = on
    TriggerEvent(on and 'pd_property:client:consoleOpen' or 'pd_property:client:consoleClosed')
    LocalPlayer.state:set('invBusy', on, true)
end

local function closeAll()
    Menu.close()
    setOpen(false)
end

local openHeists, openHeist

--- What the console shows, or nil when it was closed (a run started, a death) while the server answered.
local function fetch()
    local ok, c = pcall(lib.callback.await, 'pd_heist:console', false)
    if not open then return nil end
    if not ok or not c then closeAll() return nil end
    return c
end

AddEventHandler('pd_heist:client:menuFailed', function() if open then closeAll() end end)

local function openInvite(back, index)
    local players = exports.pd_property:invitePlayers() or {}
    if not open then return end
    local rows, targets, free = {}, {}, 0
    for _, pl in ipairs(players) do if pl.available then free = free + 1 end end
    if #players > 1 then
        rows[#rows + 1] = { text = GetLabelText('PIM_INV_ALL'), enabled = free > 0 }
        targets[#targets + 1] = 'all'
    end
    for _, pl in ipairs(players) do
        rows[#rows + 1] = { text = pl.name, enabled = pl.available }
        targets[#targets + 1] = pl.id
    end
    if #rows == 0 then rows[1] = { text = GetLabelText('PIM_R2PNAP'), enabled = false } end
    Menu.open('invite', GetLabelText('PIM_INVAP'), rows, {
        select = function(i)
            if targets[i] and exports.pd_property:invite(targets[i]) then
                PDNotice(true, 'Invite sent.')
            end
            openInvite(back, i)
        end,
        back = back,
    }, index)
end

--- The heist on: its setups (done ones ticked), its finale (once they are), the fee if still to pay, invites.
openHeist = function(index)
    local c = fetch()
    if not c then return end
    if c.guest then closeAll() return end
    local on = c.heists[c.heist]
    local rows, acts = {}, {}
    for _, s in ipairs(c.setups) do
        rows[#rows + 1] = { text = s.name, badge = s.done and 'tick' or '', desc = s.done and 'Done.' or 'Plan it on the board.' }
        acts[#rows] = function() Menu.close() Board.openConsole(s.root) end
    end
    rows[#rows + 1] = { text = c.finale.name, enabled = c.finale.ready,
                        desc = c.finale.ready and 'Plan the finale on the board.' or 'Do the setups first.' }
    acts[#rows] = function() Menu.close() Board.openConsole() end
    rows[#rows + 1] = { text = GetLabelText('PIM_INVAP'), desc = 'Invite players to your apartment to play with you.' }
    local inviteRow = #rows
    acts[inviteRow] = function() openInvite(function() openHeist(inviteRow) end, 1) end
    rows[#rows + 1] = { text = 'Entry fee', right = c.paid and 'Paid' or money(c.fee), enabled = false,
                        desc = ('Paid from your heist money (%s) when the first mission is launched.'):format(money(c.cash)) }
    Menu.open('heist', on.name, rows, {
        select = function(i) if acts[i] then acts[i]() end end,
        back = function() openHeists(c.heist) end,
    }, index)
end

--- sure: the heist picked once already, which would drop what is under way (asked again before it does).
openHeists = function(index, sure)
    local c = fetch()
    if not c then return end
    if c.guest then
        Menu.close()
        Board.openConsole()
        return
    end
    local rows = {}
    for n, h in ipairs(c.heists) do
        rows[n] = { text = h.name, enabled = h.open,
                    right = n == c.heist and 'On' or (h.led > 0 and 'Done' or (h.open and '' or 'Locked')),
                    desc = h.open and (h.led > 0 and 'Play it again.' or 'Lester has a job for you.')
                        or 'Do the heist before it as leader first.' }
        if n == sure then
            rows[n].desc = ('Select again to switch. You lose the setups done and the fee paid for %s.'):format(c.heists[c.heist].name)
        end
    end
    rows[#rows + 1] = { text = 'Heist money', right = money(c.cash), enabled = false,
                        desc = 'Paid by the heists and spent on their fees. It is only for the heists.' }
    Menu.open('heists', 'Heists', rows, {
        select = function(i)
            if not c.heists[i] or not c.heists[i].open then return end
            local ok, call, ask = lib.callback.await('pd_heist:pick', false, i, i == sure)
            if not open then return end
            if ask then openHeists(i, i) return end
            if not ok then
                PDNotice(true, call or 'That heist is not open yet.')
                return
            end
            if call then Lester.say(call) end
            openHeist(1)
        end,
        back = closeAll,
    }, index)
end

RegisterNetEvent('pd_heist:client:console', function()
    if open or Board.isOpen() then return end
    setOpen(true)
    CreateThread(function() openHeists(1) end)
end)

-- The board was closed (Backspace): back to the heist's list, or out for a guest.
AddEventHandler('pd_heist:client:consoleBoardClosed', function()
    if not open then return end
    LocalPlayer.state:set('invBusy', true, true)           -- (a launch that failed had let go of it)
    CreateThread(function()
        local c = fetch()
        if not c then return end
        if c.guest then closeAll() return end
        openHeist(1)
    end)
end)

-- Leaving the apartment, dying or a run starting closes it.
CreateThread(function()
    while true do
        Wait(500)
        if open and (not LocalPlayer.state.pdProperty or LocalPlayer.state.pdMission or IsEntityDead(PlayerPedId())) then
            -- (found 2026-11-28 with two players: a guest's board stayed up on screen into the run, and their
            -- invBusy held, which keeps the Interaction Menu's Inventory away)
            open = false
            Board.close()
            closeAll()
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and open then closeAll() end
end)

exports('devConsole', function()
    return { open = open, menu = Menu.current and { id = Menu.current.id, index = Menu.current.index } or false,
             board = Board.isOpen(), lester = Lester.talking() }
end)
