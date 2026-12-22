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
--   pd_phone:client:callSay (callId, { block, root, speaker, voice }) a line (pd_phone:client:callSpeaking
--                                                                    (callId, root) as it starts, callSaid after)
--   pd_phone:client:callHold (callId, held)                          their menu is up: End Call is off
--   pd_phone:client:callEnd (callId)                                 the contact is done: hang up after the line
--   pd_phone:client:callEnded (callId, why, contactId, incoming)     the call is over ('done', 'player', 'phone')
--   pd_phone:client:callDialling (contactId, callId)                 the player is calling (their IS_CALLING_CONTACT:
--                                                                    the owner decides now)
--   pd_phone:client:callEngaged (callId)                             the owner won't take it: their engaged call (no
--                                                                    answerphone: 4 s of silence, then "BUSY" and the
--                                                                    engaged tone until the player hangs up)
--   * being called (their CHAR_CALL_PLAYER_CELLPHONE and ..._FORCE_ANSWER): pd_phone:client:incomingCall
--     (contactId, { forced, sheet }). Once the phone may come out it does, by itself, on their call screen
--     ("INCOMING CALL", the caller's picture) with the player's ringtone. A forced call is answered for the
--     player after a moment; otherwise Answer / Reject, and it rings off unanswered after 15 s
--     (callEnded with 'rejected'). Answered ("CONNECTED"), it goes on as a call the player made:
--     callConnected to the owner, who says its lines and ends it. A call asked for while the phone is busy
--     (another call, an app, the browser) waits until the phone is free.

local P = Phone
local DIALOGUE_SLOT = 14          -- the text slot their dialogue blocks load into
local RING_AFTER = 1700           -- their #1543287: the remote ring starts 1.7 s after dialling
local FORCED_ANSWER_AFTER = 2500  -- ours: how long a forced call rings before it is answered for the player
local RING_OFF_AFTER = 15000      -- ours: an unanswered call gives up
local ANSWER_AFTER = 3500         -- ours: their connection pause before the contact picks up
local ENGAGED_AFTER = 4000        -- their Connection_EngagedPauseLength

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

local function loadBlock(block, dlc)
    if HasThisAdditionalTextLoaded(block, DIALOGUE_SLOT) then return true end
    if dlc then RequestAdditionalTextForDlc(block, DIALOGUE_SLOT) else RequestAdditionalText(block, DIALOGUE_SLOT) end
    local deadline = GetGameTimer() + 3000
    while not HasThisAdditionalTextLoaded(block, DIALOGUE_SLOT) and GetGameTimer() < deadline do
        Wait(0)
        P.drawScreen()      -- the phone's own thread waits here: its screen would miss these frames
    end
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
--- its numbered lines (line n's audio is named by the label root_nA, its subtitle is root_n; a line with audio
--- and no subtitle is a pause); only the contact's own lines and the pauses (the player has no voice in Online).
--- `line.dlc`: the block is a DLC one (Lester's heist calls, LCAU).
local function speak(line)
    local c = call
    if not loadBlock(line.block, line.dlc) or call ~= c then return false end      -- (over meanwhile: a death)
    CreateNewScriptedConversation()
    AddPedToConversation(line.speaker, 0, line.voice)
    local added = 0
    if DoesTextLabelExist(line.root .. 'A') then
        local _, listener, volume = speakerOf(line.root, 1)
        AddLineToConversation(line.speaker, GetFilenameForAudioConversation(line.root .. 'A'), line.root, listener or 9,
            volume or 0, true, true, true, false, 0, false, false, false)
        added = 1
    else
        local sl = DoesTextLabelExist(line.root .. 'SL') and GetFilenameForAudioConversation(line.root .. 'SL') or ''
        for n = 1, math.max(1, #sl // 3) do
            local label = ('%s_%d'):format(line.root, n)
            if DoesTextLabelExist(label .. 'A') then
                local speaker, listener, volume = speakerOf(line.root, n)
                local subtitled = DoesTextLabelExist(label)
                if speaker == nil or speaker == line.speaker or not subtitled then
                    local audio = GetFilenameForAudioConversation(label .. 'A')
                    AddLineToConversation(line.speaker, audio, subtitled and label or audio, listener or 9,
                        volume or 0, false, true, true, false, 0, false, false, false)
                    if subtitled then added = added + 1 end
                end
            end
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
    if c.ringing then StopPedRingtone(PlayerPedId()) end
    if c.dict then SetStreamedTextureDictAsNoLongerNeeded(c.dict) end
    if IsScriptedConversationOngoing() or IsMobilePhoneCallOngoing() then StopScriptedConversation(false) end
    toEar(false)
    call = nil
    P.sound('Hang_Up')
    TriggerEvent('pd_phone:client:callEnded', c.id, why, c.contact.id, c.incoming == true)
    if why ~= 'phone' and P.state() == 'up' then P.putAway(false) end
end

--- The contact's picture is a texture dictionary named by the sheet's picture label (CELL_311 says CHAR_LESTER):
--- asked for when a call starts, so the call screen has it (without it the screen shows their blank head).
local function wantPicture(contact)
    local dict = contact.picture and DoesTextLabelExist(contact.picture) and GetLabelText(contact.picture) or nil
    if dict and dict ~= '' and dict ~= 'NULL' then
        RequestStreamedTextureDict(dict, false)
        call.dict = dict
    end
end

local function startCall(app, s, contact)
    nextId = nextId + 1
    call = { id = nextId, contact = contact, stage = 'dialling', at = GetGameTimer(), lines = {} }
    wantPicture(contact)
    app.calling = true
    P.call(s.movie, 'SET_DATA_SLOT_EMPTY', 4)
    P.call(s.movie, 'SET_DATA_SLOT', 4, 0, 3, contact.label, contact.picture, 'CELL_211', contact.label)
    P.call(s.movie, 'DISPLAY_VIEW', 4, 0)
    P.softKeys(false, 1, true, 6, false, 1)
    toEar(true)
    TriggerEvent('pd_phone:client:callDialling', contact.id, call.id)
end

-- ---- being called ----------------------------------------------------------------------------------------

local pending           -- the call that waits for the phone: { contact = sheet with id, forced }

--- The player's ringtone (the Settings app's choice), as their PLAY_PED_RINGTONE gets it.
local function ringtone()
    local settings = P.data.settings
    local row = settings and settings.rows and settings.rows['1']
    local chosen = P.settings and settings and P.settings[settings.stats['1']] or 0
    for _, o in ipairs(row and row.options or {}) do
        if o.index == chosen and o.file ~= '' and o.file ~= 'Silent Ringtone Dummy' then return o.file end
    end
end

AddEventHandler('pd_phone:client:incomingCall', function(contactId, opts)
    opts = type(opts) == 'table' and opts or {}
    local sheet = P.contacts[contactId] or opts.sheet
    if type(contactId) ~= 'string' or type(sheet) ~= 'table' then return end
    pending = { contact = { id = contactId, label = sheet.label, picture = sheet.picture }, forced = opts.forced == true }
end)

--- Is a call waiting for the phone (read by the phone's loop, which takes the phone out and opens Contacts)?
P.incomingPending = function() return pending ~= nil and call == nil end

local function startIncoming(app, s)
    local req = pending
    pending = nil
    nextId = nextId + 1
    call = { id = nextId, contact = req.contact, stage = 'ringing', at = GetGameTimer(), lines = {}, incoming = true, forced = req.forced }
    wantPicture(req.contact)
    app.calling = true
    P.call(s.movie, 'SET_DATA_SLOT_EMPTY', 4)
    P.call(s.movie, 'SET_DATA_SLOT', 4, 0, 3, req.contact.label, req.contact.picture, 'CELL_217', req.contact.label)   -- INCOMING CALL
    P.call(s.movie, 'DISPLAY_VIEW', 4, 0)
    if req.forced then P.softKeys(false, 1, false, 1, false, 1) else P.softKeys(true, 5, true, 6, false, 1) end
    local tone = ringtone()
    if tone then
        PlayPedRingtone(tone, PlayerPedId(), true)
        call.ringing = true
    end
end

local function answer(s)
    if call.ringing then StopPedRingtone(PlayerPedId()) end
    call.ringing = nil
    call.stage = 'talking'
    P.call(s.movie, 'SET_DATA_SLOT_EMPTY', 4)
    P.call(s.movie, 'SET_DATA_SLOT', 4, 0, 3, call.contact.label, call.contact.picture, 'CELL_219', call.contact.label)        -- CONNECTED
    P.call(s.movie, 'DISPLAY_VIEW', 4, 0)
    P.softKeys(false, 1, true, 6, false, 1)
    toEar(true)
    TriggerEvent('pd_phone:client:callConnected', call.contact.id, call.id)
end

local function callFrame(s)
    local now = GetGameTimer()
    if call.stage == 'ringing' then
        if call.forced then
            if now - call.at > FORCED_ANSWER_AFTER then answer(s) end
        elseif P.pressed(P.C.SELECT) then
            P.sound('Menu_Accept')
            answer(s)
        elseif P.pressed(P.C.CANCEL) or now - call.at > RING_OFF_AFTER then
            finish('rejected')
        end
        return
    end
    if call.stage == 'dialling' and call.engaged then
        -- CC_CONNECTION_PAUSE with the engaged pause (no remote ring), then CC_ENGAGED
        if not call.busy and now - call.at > ENGAGED_AFTER then
            call.busy = true
            P.call(s.movie, 'SET_DATA_SLOT_EMPTY', 4)
            P.call(s.movie, 'SET_DATA_SLOT', 4, 0, 5, call.contact.label, call.contact.picture, 'CELL_220', call.contact.label)
            P.call(s.movie, 'DISPLAY_VIEW', 4, 0)
        end
        if call.busy and (not call.ring or HasSoundFinished(call.ring)) then
            if not call.ring then call.ring = GetSoundId() end
            PlaySoundFrontend(call.ring, 'Remote_Engaged', P.SOUNDSET, true)
        end
    elseif call.stage == 'dialling' then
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
        local c, line = call, table.remove(call.lines, 1)
        local spoken = speak(line)
        if call ~= c then return end           -- the call ended while the voice text loaded
        if spoken then
            call.speaking, call.speakAt, call.started = line, now, false
            -- Their dialogue handler sets CONV_STATE_PLAYING as it calls START_SCRIPT_CONVERSATION, and their
            -- contact requests show the menu on it (AM_CONTACT_REQUESTS: CR_BS_CALL_CONNECTED).
            TriggerEvent('pd_phone:client:callSpeaking', call.id, line.root)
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
AddEventHandler('pd_phone:client:callEngaged', function(id)
    if call and call.id == id and call.stage == 'dialling' then call.engaged = true end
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
    open = function(app, s)
        if pending then startIncoming(app, s) else showList(app, s) end
    end,
    frame = function(app, s)
        if call then
            P.suspendExclusive = call.held
            callFrame(s)
            return
        end
        if app.calling then -- the call ended without putting the phone away (put back the list)
            app.calling = false
            showList(app, s)
        end
        P.listNav(app)
        if P.pressed(P.C.SELECT) and app.list and #app.list > 0 then
            local i = P.ask(s.movie, 'GET_CURRENT_SELECTION', P.drawScreen)
            if not P.showing(app) then return end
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
    if not call then return pending and { pending = pending.contact.id } or nil end
    return call and { id = call.id, contact = call.contact.id, stage = call.stage, held = call.held, engaged = call.engaged, busy = call.busy, incoming = call.incoming,
                      speaking = call.speaking and call.speaking.root or nil, queued = #call.lines } or nil
end
