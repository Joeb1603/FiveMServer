-- Contacts and phone calls, as their phone does them (appContacts.sc, cellphone_private.sch, dialogue_handler.sc):
--   * the contact list: their rows (SET_DATA_SLOT 2: label, label, picture) in their alphabetical order (the
--     character sheet's alpha int), header "Contacts", soft keys Call / Back / Enter No.; with nobody in it
--     their "no contacts" row;
--   * calling one (Do_Call): their call screen (SET_DATA_SLOT 4: name, picture, "Calling..."), only the red
--     End Call key (Set_SF_Buttons_SuppText_For_ConnectedCall), the phone to the ear on foot (Put_Cellphone_To_Ear:
--     not in a vehicle, not under a helmet), their dial tone (Remote_Ring after 1.7 s, looped), then the call
--     is answered and the contact talks: their lines as a scripted phone conversation (subtitled, through the
--     phone);
--   * End Call (Backspace) hangs up (Hang_Up), unless the contact's menu is up (their contact menus own the
--     keys then); when the contact is done the call ends and the phone goes away.
-- Contacts come from the resources that answer them (pd_property: the Mechanic and Mors Mutual):
--   pd_phone:client:addContact (id, { label, picture, alpha })       who is in the phone book
--   pd_phone:client:callConnected (contactId, callId)               the call was answered (to the owner)
--   pd_phone:client:callSay (callId, { block, root, speaker, voice }) a line (pd_phone:client:callSaid after)
--   pd_phone:client:callHold (callId, held)                          their menu is up: End Call is off
--   pd_phone:client:callEnd (callId)                                 the contact is done: hang up after the line
--   pd_phone:client:callEnded (callId, why)                          the call is over ('done', 'player', 'phone')

local P = Phone
local DIALOGUE_SLOT = 14          -- the text slot their dialogue blocks load into
local RING_AFTER = 1700           -- their #1543287: the remote ring starts 1.7 s after dialling
local ANSWER_AFTER = 3500         -- ours: their connection pause before the contact picks up

P.contacts = P.contacts or {}

AddEventHandler('pd_phone:client:addContact', function(id, sheet)
    if type(id) ~= 'string' or type(sheet) ~= 'table' then return end
    P.contacts[id] = { id = id, label = sheet.label, picture = sheet.picture, alpha = sheet.alpha or 0 }
end)
AddEventHandler('pd_phone:client:removeContact', function(id) P.contacts[id] = nil end)
-- On start: whoever answers contacts sends them (again).
CreateThread(function() TriggerEvent('pd_phone:client:contactsWanted') end)

local function sortedContacts()
    local list = {}
    for _, c in pairs(P.contacts) do list[#list + 1] = c end
    table.sort(list, function(a, b) return a.alpha < b.alpha end)
    return list
end

-- ---- the call -------------------------------------------------------------------------------------------

local call            -- { id, contact, stage = 'dialling' | 'talking' | 'ending', at, held, lines = {}, ring }
local nextId = 0

local function toEar(on)
    local ped = PlayerPedId()
    if not on then
        if call and call.ear then TaskUseMobilePhone(ped, false) end
        return
    end
    if IsPedInAnyVehicle(ped, false) then return end
    local hat = GetPedPropIndex(ped, 0)
    if (hat >= 15 and hat <= 19) or IsPedWearingHelmet(ped) then return end -- their problem headgear (MP)
    TaskUseMobilePhone(ped, true)
    call.ear = true
end

local function stopRing()
    if call and call.ring then
        StopSound(call.ring)
        ReleaseSoundId(call.ring)
        call.ring = nil
    end
end

local function loadBlock(block)
    if HasThisAdditionalTextLoaded(block, DIALOGUE_SLOT) then return true end
    RequestAdditionalText(block, DIALOGUE_SLOT)
    local deadline = GetGameTimer() + 3000
    while not HasThisAdditionalTextLoaded(block, DIALOGUE_SLOT) and GetGameTimer() < deadline do Wait(0) end
    return HasThisAdditionalTextLoaded(block, DIALOGUE_SLOT)
end

--- Speaker / listener / volume of line n of a root, from its SL label (three characters a line).
local function speakerOf(root, n)
    local sl = DoesTextLabelExist(root .. 'SL') and GetFilenameForAudioConversation(root .. 'SL') or ''
    local i = (n - 1) * 3 + 1
    local function digit(at)
        local c = sl:sub(at, at)
        return c:match('%d') and tonumber(c) or (c ~= '' and (c:byte() - 55)) or nil
    end
    return digit(i), digit(i + 1), digit(i + 2)
end

--- One of their roots as a phone conversation: a random line of the root (root .. "A" names its audio), or
--- its numbered lines; only the contact's own lines (the player has no voice in Online).
local function speak(line)
    if not loadBlock(line.block) then return false end
    CreateNewScriptedConversation()
    AddPedToConversation(line.speaker, 0, line.voice)
    local added = 0
    if DoesTextLabelExist(line.root .. 'A') then
        local _, listener, volume = speakerOf(line.root, 1)
        AddLineToConversation(line.speaker, GetFilenameForAudioConversation(line.root .. 'A'), line.root, listener or 9,
            volume or 0, true, true, true, false, 0, false, false, false)
        added = 1
    else
        local n = 1
        while DoesTextLabelExist(('%s_%d'):format(line.root, n)) do
            local speaker, listener, volume = speakerOf(line.root, n)
            if speaker == nil or speaker == line.speaker then
                local label = ('%s_%d'):format(line.root, n)
                AddLineToConversation(line.speaker, GetFilenameForAudioConversation(label), label, listener or 9,
                    volume or 0, false, true, true, false, 0, false, false, false)
                added = added + 1
            end
            n = n + 1
        end
    end
    if added == 0 then return false end
    StartScriptPhoneConversation(true, true)
    return true
end

local function finish(why)
    if not call then return end
    local c = call
    stopRing()
    if IsScriptedConversationOngoing() or IsMobilePhoneCallOngoing() then StopScriptedConversation(false) end
    toEar(false)
    call = nil
    P.sound('Hang_Up')
    TriggerEvent('pd_phone:client:callEnded', c.id, why)
    if why ~= 'phone' and P.state() == 'up' then P.putAway(false) end
end

local function startCall(app, s, contact)
    nextId = nextId + 1
    call = { id = nextId, contact = contact, stage = 'dialling', at = GetGameTimer(), lines = {} }
    app.calling = true
    P.call(s.movie, 'SET_DATA_SLOT_EMPTY', 4)
    P.call(s.movie, 'SET_DATA_SLOT', 4, 0, 3, contact.label, contact.picture, 'CELL_211', contact.label)
    P.call(s.movie, 'DISPLAY_VIEW', 4, 0)
    P.softKeys(false, 1, true, 6, false, 1)
    toEar(true)
end

local function callFrame()
    local now = GetGameTimer()
    if call.stage == 'dialling' then
        if now - call.at > RING_AFTER and (not call.ring or HasSoundFinished(call.ring)) then
            if not call.ring then call.ring = GetSoundId() end
            PlaySoundFrontend(call.ring, 'Remote_Ring', P.SOUNDSET, true)
        end
        if now - call.at > ANSWER_AFTER then
            stopRing()
            call.stage = 'talking'
            TriggerEvent('pd_phone:client:callConnected', call.contact.id, call.id)
        end
    elseif call.speaking then
        -- A conversation takes a few frames to load before it reports as playing: done only once it has
        -- played (or never started within 3 s).
        local ongoing = IsScriptedConversationOngoing() or IsMobilePhoneCallOngoing()  -- a phone line reports here
        if ongoing then call.started = true end
        if not ongoing and (call.started or now - call.speakAt > 3000) then
            local said = call.speaking
            call.speaking = nil
            TriggerEvent('pd_phone:client:callSaid', call.id, said.root)
        end
    elseif #call.lines > 0 then
        local line = table.remove(call.lines, 1)
        if speak(line) then
            call.speaking, call.speakAt, call.started = line, now, false
        else
            TriggerEvent('pd_phone:client:callSaid', call.id, line.root)
        end
    elseif call.stage == 'ending' then
        finish('done')
        return
    end
    if not call.held and P.pressed(P.C.CANCEL) then finish('player') end
end

AddEventHandler('pd_phone:client:callSay', function(id, line)
    if call and call.id == id and type(line) == 'table' then call.lines[#call.lines + 1] = line end
end)
AddEventHandler('pd_phone:client:callHold', function(id, held)
    if call and call.id == id then
        call.held = held == true
        P.suspendExclusive = call.held     -- their menu reads Enter / Backspace while it is up
    end
end)
AddEventHandler('pd_phone:client:callEnd', function(id)
    if call and call.id == id then
        call.held = false
        P.suspendExclusive = false
        call.stage = 'ending'
    end
end)

-- ---- the contacts app ---------------------------------------------------------------------------------

local function showList(app, s)
    app.list = sortedContacts()
    P.call(s.movie, 'SET_DATA_SLOT_EMPTY', 2)
    if #app.list == 0 then
        P.replay(s.movie, P.data.screens.contacts)   -- their "no contacts" row
    else
        for i, c in ipairs(app.list) do P.call(s.movie, 'SET_DATA_SLOT', 2, i - 1, 0, c.label, c.label, c.picture) end
    end
    P.call(s.movie, 'DISPLAY_VIEW', 2, 0)
    P.call(s.movie, 'SET_HEADER', 'CELL_0')
    P.softKeys(#app.list > 0, 5, true, 4, true, 9)
end

P.apps.contacts = {
    open = function(app, s) showList(app, s) end,
    frame = function(app, s)
        if call then
            P.suspendExclusive = call.held
            callFrame()
            return
        end
        if app.calling then -- the call ended without putting the phone away (put back the list)
            app.calling = false
            showList(app, s)
        end
        P.listNav(app)
        if P.pressed(P.C.SELECT) and app.list and #app.list > 0 then
            local i = P.ask(s.movie, 'GET_CURRENT_SELECTION', P.drawScreen)
            local contact = app.list[(i or 0) + 1]
            if contact then
                P.sound('Menu_Accept')
                startCall(app, s, contact)
            end
        elseif P.pressed(P.C.CANCEL) and P.appBackAllowed() then
            P.backToHome()
        end
    end,
    close = function()
        if call then finish('phone') end
        P.suspendExclusive = false
    end,
}

-- Dev: the call in progress.
P.callState = function()
    return call and { id = call.id, contact = call.contact.id, stage = call.stage, held = call.held,
                      speaking = call.speaking and call.speaking.root or nil, queued = #call.lines } or nil
end
