-- Lester's lines and what a mission paid, for the games console (client/console.lua) and its board (client/
-- board.lua). The server decides everything (server/main.lua); this shows it. Lester no longer calls the real
-- phone (tools/heist/PLAN.md M3: the heists are a sealed game): his offer plays when a heist is first picked at the
-- console, and his word after a finale back in the apartment, as a phone conversation's audio (their LCAU lines).
-- Dev only (convar pd_heist_wallboard true): the old way in, the heist room's marker and E to its wall board.

local INPUT_CONTEXT = 51
local RANGE = 1.6
local locates                       -- property id -> vec3 of its planning locate

local function feed(title, subtitle, body)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(body)
    EndTextCommandThefeedPostMessagetext('CHAR_LESTER', 'CHAR_LESTER', false, 1, title, subtitle)
    EndTextCommandThefeedPostTicker(false, true)
end

-- Lester's lines (their heist flow's calls from CHAR_LESTER, lines from the DLC block LCAU), as pd_phone's calls
-- play them (client/calls.lua speak): line n of a root has its audio in the label root_nA and its subtitle in
-- root_n; <root>SL holds speaker, listener and volume (three characters a line); only Lester's own lines (the
-- player has no voice). One conversation at a time: the next waits for the last.
local DIALOGUE_SLOT, LESTER_SPEAKER = 14, 3
Lester = {}
local queue, talking = {}, false

local function loadBlock(block)
    if HasThisAdditionalTextLoaded(block, DIALOGUE_SLOT) then return true end
    RequestAdditionalTextForDlc(block, DIALOGUE_SLOT)
    local deadline = GetGameTimer() + 3000
    while not HasThisAdditionalTextLoaded(block, DIALOGUE_SLOT) and GetGameTimer() < deadline do Wait(0) end
    return HasThisAdditionalTextLoaded(block, DIALOGUE_SLOT)
end

local function speakerOf(sl, n)
    local i = (n - 1) * 3 + 1
    local function digit(at)
        local c = sl:sub(at, at)
        return c:match('%d') and tonumber(c) or (c ~= '' and (c:byte() - 55)) or nil
    end
    return digit(i), digit(i + 1), digit(i + 2)
end

local function speak(root)
    -- (not into a call or anybody else's conversation: they share the text slot, and the game says one at a time)
    while IsScriptedConversationOngoing() or IsMobilePhoneCallOngoing()
        or GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen() do Wait(250) end
    if not loadBlock('LCAU') then return false end
    CreateNewScriptedConversation()
    AddPedToConversation(LESTER_SPEAKER, 0, 'LESTER')
    local sl = DoesTextLabelExist(root .. 'SL') and GetFilenameForAudioConversation(root .. 'SL') or ''
    local added = 0
    for n = 1, math.max(1, #sl // 3) do
        local label = ('%s_%d'):format(root, n)
        if DoesTextLabelExist(label .. 'A') then
            local speaker, listener, volume = speakerOf(sl, n)
            local subtitled = DoesTextLabelExist(label)
            if speaker == nil or speaker == LESTER_SPEAKER or not subtitled then
                local audio = GetFilenameForAudioConversation(label .. 'A')
                AddLineToConversation(LESTER_SPEAKER, audio, subtitled and label or audio, listener or 9, volume or 0,
                    false, true, true, false, 0, false, false, false)
                if subtitled then added = added + 1 end
            end
        end
    end
    if added == 0 then return false end
    StartScriptPhoneConversation(true, true)
    return true
end

--- Lester says `root` (a call of theirs), after anything he is saying already.
function Lester.say(root)
    if not root then return end
    queue[#queue + 1] = root
    if talking then return end
    talking = true
    CreateThread(function()
        while #queue > 0 do
            local r = table.remove(queue, 1)
            if speak(r) then
                local t = GetGameTimer()
                while not IsScriptedConversationOngoing() and GetGameTimer() - t < 3000 do Wait(0) end
                while IsScriptedConversationOngoing() do Wait(100) end
            end
        end
        talking = false
    end)
end

function Lester.talking() return talking end

RegisterNetEvent('pd_heist:client:lester', function(c)
    if type(c) == 'table' and c.call then Lester.say(c.call) end
end)

RegisterNetEvent('pd_heist:client:result', function(r)
    -- (a passed run's results screen, still on the run; the messages below once they are back)
    local wall = r.pass and exports.pd_mission:celebrate({ finale = r.finale, leader = r.leader, medals = r.medals, pay = r.amount,
                                                           take = r.take, elite = r.elite })
    local t = GetGameTimer()
    while wall and (exports.pd_mission:celebrating() or LocalPlayer.state.pdMission) and GetGameTimer() - t < 180000 do Wait(500) end
    if r.amount > 0 then
        feed('Lester', r.name, ('%s. Your cut: $%d of heist money (you have $%d).'):format(r.pass and 'Job done' or 'It went wrong',
                                                                                    r.amount, r.cash or 0))
    elseif r.pass then
        feed('Lester', r.name, 'Job done. The leader pays for the setups: your cut comes with the finale.')
    end
    -- the Elite Challenge, part by part, in the game's own words for each
    if r.elite and not wall then
        local function clock(ms) return ('%d:%02d'):format(ms // 60000, ms // 1000 % 60) end
        local LINES = { time = { 'CELEB_EL_COMPT', clock }, extraction = { 'CELEB_EL_EXTTM', clock }, kills = { 'CELEB_EL_KLLEN', tostring },
                        vehDamage = { 'CELEB_EL_VEHDM', function(n) return n .. '%' end, none = 'CELEB_EL_NVEHDM' },
                        pedDamage = { 'CELEB_EL_RCHDM', function(n) return n .. '%' end, none = 'CELEB_EL_NRCHDM' },
                        noose = { 'CELEB_EL_NOOSE' }, noDeaths = { 'CELEB_EL_NODIE' }, restart = { 'CELEB_EL_NOQR' }, tripSkip = { 'CELEB_EL_NOTRIP' } }
        local out = {}
        for _, part in ipairs(r.elite.parts) do
            local l = LINES[part.what]
            if l then
                local label = part.target == 0 and l.none or l[1]
                local text = GetLabelText(label):gsub('~a~', function() return l[2] and part.target and l[2](part.target) or '' end)
                out[#out + 1] = (part.ok and '~g~' or '~r~') .. text .. '~s~'
            end
        end
        feed('Lester', GetLabelText(r.elite.done and 'CELEB_EL_CH_P' or 'CELEB_EL_CH_F'),
             table.concat(out, '~n~') .. (r.elite.done and ('~n~+$%d'):format(r.elite.reward) or ''))
    end
end)

local WALL = GetConvar('pd_heist_wallboard', 'false') == 'true'

local function locate()
    if not WALL then return nil end
    local state = LocalPlayer.state.pdProperty
    if not state or state.part ~= 'house' or state.guest then return nil end
    if not locates then
        locates = {}
        local data = json.decode(LoadResourceFile('pd_property', 'data/property.json'))
        for id, prop in pairs(data.properties) do
            local at = prop.house and prop.house.vheistplanninglocate
            if at and (at.x ~= 0 or at.y ~= 0) then locates[tonumber(id)] = vec3(at.x + 0.0, at.y + 0.0, at.z + 0.0) end
        end
    end
    return locates[state.property]
end

CreateThread(function()
    while true do
        local at = locate()
        if at and not Board.isOpen() then
            local dist = #(GetEntityCoords(PlayerPedId()) - at)
            if dist < 12.0 and (GetResourceState('pd_core') ~= 'started' or exports.pd_core:shopCircles()) then
                DrawMarker(1, at.x, at.y, at.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.4, 240, 200, 80, 120,
                           false, false, 2, false, nil, nil, false)
            end
            if dist < RANGE then
                BeginTextCommandDisplayHelp('STRING')
                AddTextComponentSubstringPlayerName('Press ~INPUT_CONTEXT~ to plan a heist.')
                EndTextCommandDisplayHelp(0, false, false, -1)
                if IsControlJustPressed(0, INPUT_CONTEXT) then Board.open() end
            end
            Wait(0)
        else
            Wait(at and 200 or 1000)
        end
    end
end)

exports('devBoard', function() return { open = Board.isOpen(), at = locate() } end)
