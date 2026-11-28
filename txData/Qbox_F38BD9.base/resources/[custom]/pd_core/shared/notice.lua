-- Included by the shops' client_scripts ('@pd_core/shared/notice.lua', before their own files): what a shop says,
-- the way Rockstar's shops say it. While the shop's menu is up, the text goes to its C# menu
-- (`<resource>:cs:notice`, src/Shared/MenuNotice.cs), which puts it in the highlighted row's description for 4 s
-- (their SETUP_SHOP_INFO_LABEL / SET_CURRENT_MENU_ITEM_DESCRIPTION(label, 4000)); otherwise (refused at the door,
-- a session that ended) it is GTA's help text for 4 s, drawn every frame so the shop's own "Press ~ to browse"
-- prompt doesn't replace it (the prompts skip a frame while PDNoticeShowing()). Replaced the ox_lib
-- notifications (switched off 2026-11-28, which left the shops' refusals silent).

local HELP_MS = 4000
local helpUntil, helpText = 0, nil

local function drawHelp(text, beep)
    BeginTextCommandDisplayHelp('STRING')
    for i = 1, #text, 99 do AddTextComponentSubstringPlayerName(text:sub(i, i + 98)) end   -- 99 a component
    EndTextCommandDisplayHelp(0, false, beep, -1)
end

--- True while a help-text notice is up: the shop's own prompt waits.
function PDNoticeShowing()
    return GetGameTimer() < helpUntil
end

--- inMenu: the shop's session is open (its menu, or the menu's help text when the menu isn't drawn).
function PDNotice(inMenu, text)
    if type(text) ~= 'string' or text == '' then return end
    if inMenu then
        TriggerEvent(GetCurrentResourceName() .. ':cs:notice', text)
        return
    end
    local running = PDNoticeShowing()
    helpText, helpUntil = text, GetGameTimer() + HELP_MS
    if running then return end
    CreateThread(function()
        local beep = true
        while PDNoticeShowing() do
            drawHelp(helpText, beep)
            beep = false
            Wait(0)
        end
    end)
end
