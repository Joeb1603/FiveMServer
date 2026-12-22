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
    -- 99 bytes a component, never cut inside a letter of several bytes (UTF-8 continuation bytes are 0x80-0xBF).
    local i = 1
    while i <= #text do
        local e = math.min(#text, i + 98)
        while e > i and e < #text and text:byte(e + 1) >= 0x80 and text:byte(e + 1) <= 0xBF do e = e - 1 end
        AddTextComponentSubstringPlayerName(text:sub(i, e))
        i = e + 1
    end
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
