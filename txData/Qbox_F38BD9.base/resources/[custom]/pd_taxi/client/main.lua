-- GTA Online's taxi, each player's half (AM_TAXI.sc): what their participants run.
--   main.lua     shared state, the driver's lines (PLAY_FM_TAXI_DIALOGUE), CLEAR_PLAYER_TAXI_DATA, the loop
--                (PROCESS_TAXI_LOOP_CLIENT 7760)
--   body.lua     CONTROL_TAXI_BODY (4756) for the cabs this machine owns: the driver's tasks, the spawn search
--                and creation, the pick-up / pull-over / drop-off searches
--   ride.lua     the closest cab: CONTROL_ENTERING_TAXI, CONTROL_HAILING_TAXI, PROCESS_INSIDE_TAXI, ATTEMPT_PAYMENT,
--                the blip
--   meter.lua    the meter, its destination list, the camera, the buttons and the in-cab controls
--   call.lua     Downtown Cab Co. on the phone (CALL_FOR_A_TAXI_CLIENT, IS_PLAYER_ABLE_TO_MAKE_CALL)
--   warp.lua     the skip (gen9's taxi service warp)

local S = Taxi.STATE

TX = TX or {}
TX.S = S
TX.me = GetPlayerServerId(PlayerId())

-- Their PLAYER_TAXI_DATA and the script's locals for the local player
TX.L = {
    taxiNum = nil, hailed = nil, flee = {}, entering = {}, helpShown = {},
    bits = {},                 -- biPT_ bits: payment, hurry, stop, start, whereTo, populated, driveBy, pauseMenu
    called = false,
}
local L = TX.L

--- serverBD.TaxiData[i] as the server publishes it.
function TX.taxi(i)
    local all = GlobalState.pdTaxis
    return all and all[i] or nil
end
function TX.taxis() return GlobalState.pdTaxis or {} end

local function fromNet(net)
    if not net or not NetworkDoesNetworkIdExist(net) then return 0 end
    local e = NetworkGetEntityFromNetworkId(net)
    return DoesEntityExist(e) and e or 0
end
function TX.veh(t) return t and fromNet(t.t) or 0 end
function TX.driver(t) return t and fromNet(t.d) or 0 end

--- IS_NET_PED_INJURED / IS_NET_VEHICLE_DRIVEABLE
function TX.driverOk(t)
    local d = TX.driver(t)
    return d ~= 0 and not IsPedInjured(d)
end
function TX.driveable(t)
    local v = TX.veh(t)
    return v ~= 0 and not IsEntityDead(v) and IsVehicleDriveable(v, false)
end

function TX.owns(t)
    local v, d = TX.veh(t), TX.driver(t)
    return v ~= 0 and d ~= 0 and NetworkHasControlOfEntity(v) and NetworkHasControlOfEntity(d)
end

--- IS_NET_PLAYER_OK(PLAYER_ID())
function TX.playerOk()
    return LocalPlayer.state.isLoggedIn == true and not IsPedInjured(PlayerPedId()) and IsPlayerPlaying(PlayerId())
end

function TX.wanted() return GetPlayerWantedLevel(PlayerId()) end

function TX.set(field, v, extra) TriggerServerEvent('pd_taxi:server:set', field, v, extra) end

function TX.help(label, ...)
    BeginTextCommandDisplayHelp(label)
    for _, n in ipairs({ ... }) do AddTextComponentInteger(n) end
    EndTextCommandDisplayHelp(0, false, true, -1)
end

function TX.helpShowing(label)
    BeginTextCommandIsThisHelpMessageBeingDisplayed(label)
    return EndTextCommandIsThisHelpMessageBeingDisplayed(0)
end

-- ---- the driver's lines (PLAY_FM_TAXI_DIALOGUE, 2740) ------------------------------------------------------

local DIALOGUE_SLOT = 14
local function loadBlock()
    if HasThisAdditionalTextLoaded(Taxi.BLOCK, DIALOGUE_SLOT) then return true end
    -- CREATE_CONVERSATION_USING_V_CONTENT_IN_DLC: the block may be in the base text or a DLC's
    RequestAdditionalText(Taxi.BLOCK, DIALOGUE_SLOT)
    local deadline = GetGameTimer() + 1500
    while not HasThisAdditionalTextLoaded(Taxi.BLOCK, DIALOGUE_SLOT) and GetGameTimer() < deadline do Wait(0) end
    if HasThisAdditionalTextLoaded(Taxi.BLOCK, DIALOGUE_SLOT) then return true end
    RequestAdditionalTextForDlc(Taxi.BLOCK, DIALOGUE_SLOT)
    deadline = GetGameTimer() + 1500
    while not HasThisAdditionalTextLoaded(Taxi.BLOCK, DIALOGUE_SLOT) and GetGameTimer() < deadline do Wait(0) end
    return HasThisAdditionalTextLoaded(Taxi.BLOCK, DIALOGUE_SLOT)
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

--- A root as their dialogue handler plays it: a random line (root .. "A" names its audio) or its numbered lines.
function TX.converse(ped, speaker, voice, root)
    if not loadBlock() then return false end
    CreateNewScriptedConversation()
    AddPedToConversation(speaker, ped, voice)
    if DoesTextLabelExist(root .. 'A') then
        local _, listener, volume = speakerOf(root, 1)
        AddLineToConversation(speaker, GetFilenameForAudioConversation(root .. 'A'), root, listener or 9, volume or 0,
            true, true, true, false, 0, false, false, false)
    else
        local n = 1
        while DoesTextLabelExist(('%s_%d'):format(root, n)) or DoesTextLabelExist(('%s_%dA'):format(root, n)) do
            local label = ('%s_%d'):format(root, n)
            local who, listener, volume = speakerOf(root, n)
            local audio = DoesTextLabelExist(label .. 'A') and GetFilenameForAudioConversation(label .. 'A')
                or GetFilenameForAudioConversation(label)
            AddLineToConversation(who or speaker, audio, label, listener or 9, volume or 0,
                false, true, true, false, 0, false, false, false)
            n = n + 1
        end
        if n == 1 then return false end
    end
    -- their CONV_PRIORITY_FLOW_ONLY_USE_AMBIENT_SLOT, DISPLAY_SUBTITLES, DO_ADD_TO_BRIEF_SCREEN
    StartScriptConversation(true, true, false, true)
    return true
end

--- IS_ANY_CONVERSATION_ONGOING_OR_QUEUED
function TX.talking() return IsScriptedConversationOngoing() or IsMobilePhoneCallOngoing() end

local function playLine(i, line, relay)
    local t = TX.taxi(i)
    local drv = TX.driver(t)
    if drv == 0 or IsPedInjured(drv) or TX.talking() then return end
    local root = Taxi.LINES[line]
    if not root then return end
    if TX.playerOk() then TaskLookAtEntity(drv, PlayerPedId(), 4000, 0, 2) end
    CreateThread(function() TX.converse(drv, Taxi.DRIVER_SPEAKER, Taxi.DRIVER_VOICE, root) end)
    if relay then TriggerServerEvent('pd_taxi:server:line', i, line) end
end

--- PLAY_FM_TAXI_DIALOGUE: only the machine that owns the driver makes him speak; their cloneConversation lets the
--- other players in the cab hear it (here the server passes it on).
function TX.say(i, line)
    local t = TX.taxi(i)
    if not t or not NetworkHasControlOfEntity(TX.driver(t)) then return end
    playLine(i, line, true)
end

RegisterNetEvent('pd_taxi:client:line', function(i, line) playLine(i, line, false) end)

-- ---- CLEAR_PLAYER_TAXI_DATA (1630) -----------------------------------------------------------------------

function TX.clearPlayer(clearCreation, clearBits, force)
    if clearCreation == nil then clearCreation = true end
    if clearBits == nil then clearBits = true end
    local M = TX.M or {}
    if L.taxiNum or L.dest or (M.price or 0) ~= 0 or L.bits.populated or force then
        if L.taxiNum or L.dest or L.bits.hurry or L.bits.stop or L.bits.start or L.hailed or next(L.entering) then
            TX.set('reset')
        end
        L.bits = {}
        L.dest, L.destKey, L.dropOff = nil, nil, nil
        L.taxiNum, L.hailed, L.entering = nil, nil, {}
        if TX.meterReset then TX.meterReset() end
        SetCinematicButtonActive(true)
        RemoveAnimDict('ODDJOBS@TAXI@DRIVER')
        L.creationTimer = nil
        if TX.warpCleanupBlips then TX.warpCleanupBlips() end
    end
    if clearCreation then L.creation = nil end
    if LocalPlayer.state.pdTaxiUsing then LocalPlayer.state:set('pdTaxiUsing', false, false) end
    if TX.meterRelease then TX.meterRelease() end
    if clearBits then L.called = false end
end

-- ---- PROCESS_TAXI_LOOP_CLIENT (7760) ---------------------------------------------------------------------

TX.closest = nil

CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local pos = GetEntityCoords(ped)
        local all = TX.taxis()
        if TX.migrate then TX.migrate(all) end
        if TX.creation then TX.creation(all) end
        if TX.endPhonecall then TX.endPhonecall() end
        local best, bestD = nil, 99999.0
        for i = 1, Taxi.MAX do
            local t = all[i]
            if t then
                if TX.body then TX.body(i, t) end
                if TX.updateBlip then TX.updateBlip(i, t) end
                local v = TX.veh(t)
                if v ~= 0 and TX.playerOk() then
                    local d = #(GetEntityCoords(v) - pos)
                    if d < bestD then best, bestD = i, d end
                end
            end
        end
        if TX.closest and TX.closest ~= best and TX.closestCleanup then TX.closestCleanup(TX.closest) end
        TX.closest = best
        local ok = TX.playerOk()
        if best and TX.processClosest then TX.processClosest(best, all[best], ok) end
        if ok then
            if not IsPedInAnyVehicle(ped, false) then
                for i = 1, Taxi.MAX do
                    local t = all[i]
                    if t and t.c == TX.me then TX.clearPlayer(true, true, true) end
                end
                TX.clearPlayer(false, false)
            end
        else
            for i = 1, Taxi.MAX do
                local t = all[i]
                if t and t.c == TX.me then TX.clearPlayer(true, true, true) end
            end
            TX.clearPlayer()
        end
        Wait(0)
    end
end)

-- What the host writes into this player's data.
RegisterNetEvent('pd_taxi:client:clearBits', function(names)
    for _, n in ipairs(type(names) == 'table' and names or {}) do L.bits[n] = nil end
end)

AddEventHandler('pd_core:client:localPlayerDied', function() TX.clearPlayer() end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    -- SCRIPT_CLEANUP (4052)
    if TX.meterReset then TX.meterReset() end
    if TX.meterRelease then TX.meterRelease() end
    SetCinematicButtonActive(true)
    if TX.warpCleanup then TX.warpCleanup() end
end)
