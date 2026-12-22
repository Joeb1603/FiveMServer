-- Downtown Cab Co. on the phone (AM_TAXI.sc):
--   * CALL_FOR_A_TAXI_CLIENT (3484): while the player is calling CHAR_TAXI, IS_PLAYER_ABLE_TO_MAKE_CALL (3350)
--     decides: 0 → the dispatcher's MPTXI_P1 and, once the call ends without being cut short, biP_CalledTaxi (the
--     server reserves a cab); 9 → nobody picks up (the phone's engaged call); n → the dispatcher's MPTXI_N<n>;
--   * PROCESS_END_PHONECALL (7697): no spawn point found within 30 s → the dispatcher calls back (MPTXI_E1) and the
--     reservation is dropped once the phone is put away. Theirs does that once per session and then keeps the
--     reservation for good (its bits are never cleared): ours drops later ones too, without a call.

local L = TX.L
local C = Taxi.CONTACT
local SHEET = { label = C.label, picture = C.picture, alpha = C.alpha }

local function sendContact()
    if GetResourceState('pd_phone') ~= 'started' then return end
    TriggerEvent('pd_phone:client:addContact', 'taxi', SHEET)
end
AddEventHandler('pd_phone:client:contactsWanted', sendContact)
CreateThread(function() Wait(500) sendContact() end)
AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then TriggerEvent('pd_phone:client:removeContact', 'taxi') end
end)

-- ---- IS_PLAYER_ABLE_TO_MAKE_CALL (3350) ---------------------------------------------------------------------

local function freeTaxi()   -- IS_THERE_A_FREE_TAXI: fewer than 8 reserved, fewer than 8 made
    local reserved, exist = 0, 0
    for i = 1, Taxi.MAX do
        local t = TX.taxi(i)
        if t and t.r then reserved = reserved + 1 end
        if t and t.t then exist = exist + 1 end
    end
    return reserved < Taxi.MAX and exist < Taxi.MAX
end

local function mine(field)
    for i = 1, Taxi.MAX do
        local t = TX.taxi(i)
        if t and t[field] == TX.me then return true end
    end
    return false
end

function TX.ableToCall()
    local ped = PlayerPedId()
    local data = exports.qbx_core:GetPlayerData()
    local money = data and data.money or {}
    if (money.cash or 0) + (money.bank or 0) <= Taxi.INITIAL_PRICE * 1.5 then   -- theirs: cash alone (ours pays from both)
        if not IsHelpMessageBeingDisplayed() then TX.help('TXM_H03') end
        return 9
    end
    if TX.wanted() > 0 then return 2 end
    if not freeTaxi() then return 1 end
    if mine('c') then return 9 end
    if IsPedSittingInAnyVehicle(ped) then
        local v = GetVehiclePedIsIn(ped, false)
        if IsVehicleDriveable(v, false) and GetEntityModel(v) == Taxi.MODEL then return 9 end
    end
    if mine('r') then return 4 end
    if L.taxiNum then return 4 end
    if L.called then return 4 end
    if LocalPlayer.state.pdMission then return 1 end   -- IS_PLAYER_ON_ANY_FM_MISSION: a heist run
    if GetEntitySpeed(ped) >= 6.0 then return 9 end
    if LocalPlayer.state.pdProperty then return 9 end
    local p = GetEntityCoords(ped)
    if TaxiAreas.unhailable(p) then return 3 end
    local flags = TaxiAreas.deadEndZone(GetNameOfZone(p.x, p.y, p.z)) and 1 or 9
    local ok, node = GetClosestVehicleNode(p.x, p.y, p.z, flags, 100.0, 2.5)
    if not ok then return 3 end
    if not IsEntityAtCoord(ped, node.x, node.y, node.z, 50.0, 50.0, 20.0, false, true, 0) then return 3 end
    if TaxiAreas.restricted(p, true) then return 3 end
    return 0
end

-- ---- the call -----------------------------------------------------------------------------------------------

local call   -- { id, result, incoming }

AddEventHandler('pd_phone:client:callDialling', function(contactId, callId)
    if contactId ~= 'taxi' then return end
    local r = TX.ableToCall()
    call = { id = callId, result = r }
    if r == 9 then TriggerEvent('pd_phone:client:callEngaged', callId) end
end)

local function say(root, after)
    call.after = after
    TriggerEvent('pd_phone:client:callSay', call.id, { block = Taxi.BLOCK, root = root, speaker = Taxi.DISPATCH_SPEAKER,
        voice = Taxi.DISPATCH_VOICE })
end

AddEventHandler('pd_phone:client:callConnected', function(contactId, callId)
    if contactId ~= 'taxi' then return end
    if L.endCallExpected then
        -- the dispatcher's call back: no cab could be sent
        L.endCallExpected = false
        call = { id = callId, incoming = true }
        say('MPTXI_E1', function() TriggerEvent('pd_phone:client:callEnd', callId) end)
        return
    end
    if not call or call.id ~= callId then
        call = { id = callId, result = TX.ableToCall() }
    end
    if call.result == 0 then
        say('MPTXI_P1', function()
            call.done = true
            TriggerEvent('pd_phone:client:callEnd', callId)
        end)
    elseif call.result ~= 9 then
        say('MPTXI_N' .. call.result, function() TriggerEvent('pd_phone:client:callEnd', callId) end)
    end
end)

AddEventHandler('pd_phone:client:callSaid', function(id, root)
    if call and call.id == id and call.after then
        local f = call.after
        call.after = nil
        f(root)
    end
end)

AddEventHandler('pd_phone:client:callEnded', function(id, why, contactId, incoming)
    -- the call back is over, however it ended (rejected, rung off, the phone put away): the next call is the player's own
    if incoming and contactId == 'taxi' then L.endCallExpected = false end
    if not call or call.id ~= id then return end
    -- InCallWithTaxi: the call finished and wasn't cut short → biP_CalledTaxi
    if call.result == 0 and call.done and why == 'done' then
        L.called = true
        L.created, L.creation, L.creationTimer = nil, nil, nil
        TriggerServerEvent('pd_taxi:server:call')
    end
    call = nil
end)

-- The host reserved a cab (it cleared biP_CalledTaxi) or had none to give.
RegisterNetEvent('pd_taxi:client:called', function(reserved)
    L.called = false
    if not reserved then L.created, L.creation, L.creationTimer = nil, nil, nil end
end)

-- ---- PROCESS_END_PHONECALL (7697) ---------------------------------------------------------------------------

function TX.endPhonecall()
    if not L.doEndPhonecall then return end
    local onScreen = exports.pd_phone:onScreen()
    if L.epDone then
        -- ours: a later cab that can't be sent is dropped without a call
        L.doEndPhonecall = false
        TX.clearPlayer(true, false)
        TX.set('clearReservation', true)
        return
    end
    if L.epReceived and not onScreen then
        L.epDone = true
        L.doEndPhonecall = false
        TX.clearPlayer(true, false)
        TX.set('clearReservation', true)
    end
    if L.epSetup and not L.epReceived and onScreen then L.epReceived = true end
    if not L.epSetup then
        L.endCallExpected = true
        TriggerEvent('pd_phone:client:incomingCall', 'taxi', { sheet = SHEET })
        L.epSetup = true
    end
end
