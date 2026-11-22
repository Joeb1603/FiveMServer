-- The way to the planning board in the apartment's heist room (the board itself: client/board.lua), Lester's calls,
-- and what a mission paid. The server decides everything (server/main.lua); this shows it.

local INPUT_CONTEXT = 51
local RANGE = 1.6
local locates                       -- property id -> vec3 of its planning locate

local function feed(title, subtitle, body)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(body)
    EndTextCommandThefeedPostMessagetext('CHAR_LESTER', 'CHAR_LESTER', false, 1, title, subtitle)
    EndTextCommandThefeedPostTicker(false, true)
end

-- Lester's calls (their heist flow's forced calls from CHAR_LESTER, lines from the DLC block LCAU): the server
-- says which, pd_phone rings the phone and answers it, his lines play, and what to do next is put in the feed.
-- One at a time: the next is asked for when the phone has put the last one down.
local LESTER = { label = 'CELL_111', picture = 'CELL_311', alpha = 1240 }          -- their character sheet's (name and picture labels)
local lesterCalls, lesterNow = {}, nil

local function lesterSays(c)
    if c.done then return end
    feed('Lester', '', ('I have a job for you: %s. Come to the planning room in your apartment when you are ready.'):format(c.name))
end

local function ringLester()
    if GetResourceState('pd_phone') ~= 'started' then                          -- no phone: his message alone
        for _, c in ipairs(lesterCalls) do lesterSays(c) end
        lesterCalls = {}
        return
    end
    TriggerEvent('pd_phone:client:incomingCall', 'lester', { forced = true, sheet = LESTER })
end

RegisterNetEvent('pd_heist:client:lester', function(c)
    if type(c) ~= 'table' then return end
    lesterCalls[#lesterCalls + 1] = c
    if not lesterNow and #lesterCalls == 1 then ringLester() end
end)

AddEventHandler('pd_phone:client:callConnected', function(contactId, callId)
    if contactId ~= 'lester' then return end
    lesterNow = table.remove(lesterCalls, 1) or {}
    lesterNow.id = callId
    if lesterNow.call then
        TriggerEvent('pd_phone:client:callSay', callId, { block = 'LCAU', dlc = true, root = lesterNow.call, speaker = 3, voice = 'LESTER' })
    end
    TriggerEvent('pd_phone:client:callEnd', callId)
end)

AddEventHandler('pd_phone:client:callEnded', function(callId)
    if not lesterNow or lesterNow.id ~= callId then return end
    local c = lesterNow
    lesterNow = nil
    if c.name then lesterSays(c) end
    if #lesterCalls > 0 then SetTimeout(4000, ringLester) end
end)

RegisterNetEvent('pd_heist:client:result', function(r)
    if r.amount > 0 then
        feed('Lester', r.name, ('%s. Your cut: $%d, in your bank.'):format(r.pass and 'Job done' or 'It went wrong', r.amount))
    elseif r.pass then
        feed('Lester', r.name, 'Job done. The leader pays for the setups: your cut comes with the finale.')
    end
end)

local function locate()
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
