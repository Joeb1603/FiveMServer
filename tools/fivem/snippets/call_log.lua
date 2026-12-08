-- Logs a phone call frame by frame: pd_phone's call events, the conversation's line, the subtitle, pd_property's
-- menu (its devMenu reads it), from the moment this runs. Read with: return CALLLOG
-- (OFF=true stops it.) Times are ms since start, game frame count alongside.
if OFF then CALLLOG_ON = false return 'off' end
CALLLOG = { t0 = GetGameTimer(), events = {} }
CALLLOG_ON = true
local log = CALLLOG
local function note(what)
    log.events[#log.events + 1] = ('%6d f%d %s'):format(GetGameTimer() - log.t0, GetFrameCount(), what)
end
for _, ev in ipairs({ 'callConnected', 'callSpeaking', 'callSaid', 'callEnded' }) do
    AddEventHandler('pd_phone:client:' .. ev, function(a, b) if CALLLOG_ON then note(ev .. ' ' .. tostring(a) .. ' ' .. tostring(b)) end end)
end
AddEventHandler('pd_property:cs:menu', function(id) if CALLLOG_ON then note('menu ' .. tostring(id)) end end)
AddEventHandler('pd_property:cs:close', function() if CALLLOG_ON then note('menu close') end end)
CreateThread(function()
    local last = ''
    while CALLLOG_ON do
        local s = ('conv=%s line=%d phonecall=%s'):format(tostring(IsScriptedConversationOngoing()),
            GetCurrentScriptedConversationLine(), tostring(IsMobilePhoneCallOngoing()))
        if s ~= last then note(s) last = s end
        Wait(0)
    end
end)
return 'logging'
