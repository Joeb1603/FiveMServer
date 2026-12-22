-- The closest cab, for the local player (AM_TAXI.sc PROCESS_CLOSEST_TAXI 7677):
--   CONTROL_ENTERING_TAXI (5236), CONTROL_HAILING_TAXI (5450), PROCESS_INSIDE_TAXI (7352), ATTEMPT_PAYMENT (3117),
--   PROCESS_CLOSEST_TAXI_CLEANUP_CHECKS (7640), UPDATE_TAXI_BLIP (7506), TASK_ALL_PASSENGERS_OUT_OF_TAXI (4551) for
--   the local player's own ped (a passenger's ped can only be tasked by its own machine in FiveM).

local S = TX.S
local L = TX.L
local DICT = 'ODDJOBS@TAXI@DRIVER'
local HAIL_DICT = 'TAXI_HAIL'

local timerB = GetGameTimer()                           -- their TIMERB
local helpTimer = GetGameTimer()                        -- iEnterTaxiHelpTimer, started with the script (their 3618)
local blips = {}                                        -- TaxiBlip[i]

local function helpTimerExpired(ms)   -- HAS_NET_TIMER_EXPIRED: starts the timer if it isn't running
    if not helpTimer then helpTimer = GetGameTimer() return false end
    return GetGameTimer() - helpTimer > ms
end
local function resetHelpTimer() helpTimer = GetGameTimer() end
TX.resetHelpTimer = resetHelpTimer

--- MP_STAT_TUTORIAL_BITSET bits 7, 8, 9: the enter help is shown at most three times per character.
local function helpKey()
    local d = exports.qbx_core:GetPlayerData()
    return d and d.citizenid and ('help:%s'):format(d.citizenid) or nil
end

local function busyInMenu()
    -- SAFE_TO_DO_INPUT_CHECK and IS_PLAYER_BROWSING_ITEMS_IN_ANY_SHOP / IS_CUSTOM_MENU_ON_SCREEN
    return IsPauseMenuActive() or exports.pd_phone:onScreen() or LocalPlayer.state.invBusy == true
end
TX.busyInMenu = busyInMenu

--- IS_ENTITY_AT_ENTITY(a, b, <<x, y, z>>): an axis-aligned box.
local function atEntity(a, b, x, y, z)
    local pa, pb = GetEntityCoords(a), GetEntityCoords(b)
    return math.abs(pa.x - pb.x) <= x and math.abs(pa.y - pb.y) <= y and math.abs(pa.z - pb.z) <= z
end

local function passengers(veh)   -- GET_VEHICLE_NUMBER_OF_PASSENGERS
    local n = 0
    for seat = 0, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        if not IsVehicleSeatFree(veh, seat) then n = n + 1 end
    end
    return n
end

-- ---- the blip (UPDATE_TAXI_BLIP 7506, ADD_TAXI_BLIP 1583, REMOVE_TAXI_BLIP 1574) -------------------------

local function removeBlip(i)
    if blips[i] and DoesBlipExist(blips[i]) then RemoveBlip(blips[i]) end
    blips[i] = nil
    L.bits['blip' .. i] = nil
end

function TX.blipCount()
    local n = 0
    for _, b in pairs(blips) do if DoesBlipExist(b) then n = n + 1 end end
    return n
end

function TX.updateBlip(i, t)
    if t.r == TX.me and not t.c and t.s == S.STOP_IN_PLACE and TX.playerOk() and TX.driverOk(t) and TX.driveable(t)
        and IsPedInVehicle(TX.driver(t), TX.veh(t), false) then
        if not blips[i] then
            local b = AddBlipForEntity(TX.veh(t))
            SetBlipSprite(b, 198)
            BeginTextCommandSetBlipName('TXM_BLIP')
            EndTextCommandSetBlipName(b)
            SetBlipFlashes(b, true)
            SetBlipFlashTimer(b, 7000)
            blips[i] = b
            L.bits['blip' .. i] = true
        end
        return
    end
    removeBlip(i)
end

-- ---- TASK_ALL_PASSENGERS_OUT_OF_TAXI (4551), for the local player ------------------------------------------

local function getOut(veh, waitForStop)
    local ped = PlayerPedId()
    if not IsPedInVehicle(ped, veh, false) or IsPedInjured(ped) then return end
    if TX.runningOrStarting(ped, TX.TASK.LEAVE_ANY_VEHICLE) then return end
    if waitForStop then TaskLeaveAnyVehicle(ped, 0, 0) else TaskLeaveAnyVehicle(ped, 0, 64) end
end

-- ---- ATTEMPT_PAYMENT (3117) -------------------------------------------------------------------------------

local paying = false
local function attemptPayment(i, t)
    if L.bits.payment or paying then return end
    if TX.warpInProgress and TX.warpInProgress() then return end
    if not Taxi.stateIn(t.s, S.PULL_OVER, S.CHOOSE_LOCATION, S.DRIVING_TO_DESTINATION, S.ARRIVED, S.STOP_BY_REQUEST) then return end
    local veh, drv = TX.veh(t), TX.driver(t)
    if not IsPedSittingInVehicle(drv, veh) then return end
    if L.ridingIn ~= i then return end   -- only the payer pays (their iInChargeParticipant = PARTICIPANT_ID)
    paying = true
    L.bits.payment = true
    local jacked = IsPedBeingJacked(PlayerPedId())
    resetHelpTimer()
    CreateThread(function()   -- the money is the server's: the answer comes back a moment later
        local r = lib.callback.await('pd_taxi:pay', false, i, jacked)
        paying = false
        if r and r.result ~= 'none' then TX.paid(i, r) end
    end)
end

function TX.paid(i, r)
    if r.result == 'ran' then
        TX.say(i, 'RUN_AWAY')
        TX.requestLine(i, 'RUN_AWAY')
        if r.crime then
            ReportCrime(PlayerId(), 37, GetWantedLevelThreshold(2))
            if not IsHelpMessageBeingDisplayed() then TX.help('TXI_HWRUN') end
        end
    elseif r.result == 'arrived' or r.result == 'early' then
        local line = r.result == 'arrived' and 'ARRIVE' or 'OUT_EARLY'
        TX.say(i, line)
        TX.requestLine(i, line)
    elseif r.result == 'nomoney' then
        TX.say(i, 'NO_MONEY')
        TX.requestLine(i, 'NO_MONEY')
        if r.crime then
            ReportCrime(PlayerId(), 37, GetWantedLevelThreshold(2))
            if not IsHelpMessageBeingDisplayed() then TX.help('TXI_HNMON') end
        end
    else
        TX.say(i, 'OUT_EARLY')
        TX.requestLine(i, 'OUT_EARLY')
    end
end

--- A driver line from a passenger who doesn't own the driver: their DialogueToPlay through the host.
function TX.requestLine(i, line)
    local t = TX.taxi(i)
    if t and not NetworkHasControlOfEntity(TX.driver(t)) then TX.set('dialogue', line, i) end
end

-- ---- CONTROL_ENTERING_TAXI (5236) ---------------------------------------------------------------------------

local function nearestSide(veh)   -- GET_NEAREST_PASSENGER_SIDE (taxi_functions.sch 1184)
    if not IsVehicleDriveable(veh, false) then return -1 end
    local p = GetEntityCoords(PlayerPedId())
    local r = GetOffsetFromEntityInWorldCoords(veh, 1.0, -0.5, 0.0)
    local l = GetOffsetFromEntityInWorldCoords(veh, -1.0, -0.5, 0.0)
    return #(p - r) < #(p - l) and 2 or 1
end

local function setEntering(i, on)
    if (L.entering[i] == true) ~= on then
        L.entering[i] = on or nil
        TX.set('entering', i, on)
    end
end

local stickMovedAt = nil
local function controlEntering(i, t)
    local ped, veh = PlayerPedId(), TX.veh(t)
    local inRange = atEntity(ped, veh, 10.0, 10.0, 2.0) and not IsPedInAnyVehicle(ped, false) and GetEntitySpeed(veh) < 3.0
        and passengers(veh) < GetVehicleMaxNumberOfPassengers(veh) and TX.wanted() <= 0
        and not Taxi.stateIn(t.s, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT, S.CLEANUP)
    if not inRange then
        L.helpShown[i] = nil
        if TX.helpShowing('TXM_H02') then ClearHelp(true) end
        if L.entering[i] and not IsPedInAnyVehicle(ped, false) then ClearPedTasks(ped) end
        setEntering(i, false)
        return
    end
    if L.entering[i] then
        -- moving the stick for over 275 ms cancels it
        local lx = math.floor(GetControlNormal(2, 218) * 127)
        local ly = math.floor(GetControlNormal(2, 219) * 127)
        if math.abs(lx) > Taxi.STICK_DEAD_ZONE or math.abs(ly) > Taxi.STICK_DEAD_ZONE then
            stickMovedAt = stickMovedAt or GetGameTimer()
            if GetGameTimer() - stickMovedAt > Taxi.ENTER_CAR_AS_PASSENGER_TIME and not IsPedInAnyVehicle(ped, false) then
                ClearPedTasks(ped)
                setEntering(i, false)
            end
        else
            stickMovedAt = nil
        end
    elseif not L.helpShown[i] and not IsHelpMessageBeingDisplayed() then
        local key = helpKey()
        local shown = key and GetResourceKvpInt(key) or 3
        if shown < 3 and helpTimerExpired(Taxi.ENTER_TAXI_HELP_DELAY)
            and GetInteriorFromEntity(ped) == GetInteriorFromEntity(veh) and IsEntityUpright(veh, 90.0)
            and not IsEntityInWater(veh) and IsPlayerControlOn(PlayerId()) then
            TX.help('TXM_H02')
            SetResourceKvpInt(key, shown + 1)
            resetHelpTimer()
            L.helpShown[i] = true
        end
    end
    if IsControlPressed(0, 23) then
        if GetGameTimer() - timerB > Taxi.ENTER_CAR_AS_PASSENGER_TIME and not L.entering[i] then
            local seat
            if nearestSide(veh) == 1 then
                seat = IsVehicleSeatFree(veh, 1) and 1 or (IsVehicleSeatFree(veh, 2) and 2 or 0)
            else
                seat = IsVehicleSeatFree(veh, 2) and 2 or (IsVehicleSeatFree(veh, 0) and 0 or 1)
            end
            ClearPedTasks(ped)
            TaskEnterVehicle(ped, veh, -1, seat, 1.0, 8388608, 0)
            setEntering(i, true)
            stickMovedAt = nil
            if TX.M then TX.M.refresh = true end
        end
    else
        timerB = GetGameTimer()
    end
end

-- ---- CONTROL_HAILING_TAXI (5450) ----------------------------------------------------------------------------

local function canHail()   -- CAN_PLAYER_HAIL_A_TAXI (5406)
    local ped = PlayerPedId()
    -- Ours: a cab that didn't stop (somebody else's by then) no longer blocks every later hail.
    if L.hailed and GetGameTimer() - (L.hailedAt or 0) > Taxi.HAIL_TIME then L.hailed = nil end
    return TX.playerOk() and not L.hailed and not IsPedInAnyVehicle(ped, true) and not IsPedGettingIntoAVehicle(ped)
        and TX.wanted() == 0 and not busyInMenu() and IsPlayerControlOn(PlayerId())
end

local function controlHailing(i, t)
    local ped, veh = PlayerPedId(), TX.veh(t)
    if canHail() and t.s == S.WANDER and atEntity(ped, veh, 20.0, 20.0, 3.0) then
        RequestAnimDict(HAIL_DICT)
        -- REGISTER_CONTEXT_INTENTION(…, "TXM_H01", noHelp TRUE): E armed at the lowest priority, no prompt shown.
        -- Ours: E with no other script's prompt on screen.
        if IsControlJustPressed(0, 51) and not IsHelpMessageBeingDisplayed() then
            ClearPedTasks(ped)
            if IsPedArmed(ped, 7) then
                local seq = OpenSequenceTask()
                TaskSwapWeapon(0, false)
                TaskPlayAnim(0, HAIL_DICT, 'HAIL_TAXI', 8.0, -8.0, -1, 48, 0.0, false, false, false)
                CloseSequenceTask(seq)
                TaskPerformSequence(ped, seq)
                ClearSequenceTask(seq)
            else
                TaskPlayAnim(ped, HAIL_DICT, 'HAIL_TAXI', 8.0, -8.0, -1, 48, 0.0, false, false, false)
            end
            if TX.helpShowing('TXM_H01') then ClearHelp(true) end
            L.hailed, L.hailedAt = i, GetGameTimer()
            TX.set('hailed', i)
        end
    else
        RemoveAnimDict(HAIL_DICT)
    end
end

RegisterNetEvent('pd_taxi:client:hailTaken', function()
    L.hailed = nil   -- the host clears iTaxiNumHailed once it took the hail
end)

-- ---- PROCESS_INSIDE_TAXI (7352) -----------------------------------------------------------------------------

local function insideTaxi(i, t)
    local ped, veh, drv = PlayerPedId(), TX.veh(t), TX.driver(t)
    if IsPedInVehicle(ped, veh, false) and not IsPedJacking(ped) and not IsPedBeingJacked(drv) and not L.flee[i] then
        RequestAnimDict(DICT)
        if TX.createMeter(veh) and HasAnimDictLoaded(DICT) then
            if t.s == S.ARRIVED then
                TX.destroyCam()
                if IsVehicleStopped(veh) then attemptPayment(i, t) end
                getOut(veh, true)   -- the owner's TASK_ALL_PASSENGERS_OUT_OF_TAXI (waits for the stop)
            else
                local warping = TX.warpInProgress and TX.warpInProgress()
                if not warping and (TX.wanted() > 0 or Taxi.stateIn(t.s, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT)) then
                    getOut(veh, false)
                end
                TX.inCharge(i, t)
            end
            if L.taxiNum ~= i then
                L.taxiNum = i
                TX.set('taxiNum', i)
                LocalPlayer.state:set('pdTaxiUsing', true, false)
            end
            if t.c == TX.me then L.ridingIn = i end
            -- CONTROL_MISC_DIALOGUE_TRIGGERS (7337)
            if not L.bits.driveBy and IsPedShooting(ped) then
                L.bits.driveBy = true
                if NetworkHasControlOfEntity(drv) then TX.say(i, 'DRIVE_BY_REACTION')
                else TX.set('dialogue', 'DRIVE_BY_REACTION', i) end
            end
        end
        TX.buttons(i, t)
        if TX.warpBlipDisplay then TX.warpBlipDisplay() end
        exports.pd_phone:disableCameraThisFrame()   -- DISABLE_CELLPHONE_CAMERA_APP_THIS_FRAME_ONLY
        SetPedCombatAttributes(ped, 2, false)
        DisableControlAction(0, 99, true)
        DisableControlAction(0, 100, true)
        DisableControlAction(0, 25, true)
        DisableControlAction(0, 73, true)
        DisableControlAction(0, 200, true)
        if t.c == TX.me then SetPedResetFlag(ped, 376, true) end
        if exports.pd_phone:onScreen() then DisableControlAction(0, 75, true) end
    elseif L.taxiNum == i then
        -- the frame after getting out
        if IsPlayerControlOn(PlayerId()) and not (TX.warpInProgress and TX.warpInProgress()) then
            if TX.wanted() == 0 then
                if not Taxi.stateIn(t.s, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT) and not L.flee[i] then attemptPayment(i, t) end
            else
                L.flee[i] = true
                TX.set('flee', i)
            end
        end
        L.ridingIn = nil
        TX.clearPlayer()
        resetHelpTimer()
    end
end

-- ---- PROCESS_CLOSEST_TAXI (7677) / PROCESS_CLOSEST_TAXI_CLEANUP_CHECKS (7640) --------------------------------

function TX.closestCleanup(i)
    if L.helpShown[i] then
        L.helpShown[i] = nil
        if helpTimer then resetHelpTimer() end
        if TX.helpShowing('TXM_H02') then ClearHelp(true) end
    end
    if L.entering[i] then
        if not IsPedInAnyVehicle(PlayerPedId(), false) then ClearPedTasks(PlayerPedId()) end
        setEntering(i, false)
    end
    if L.taxiNum == i then TX.clearPlayer() end
    removeBlip(i)
end

function TX.processClosest(i, t, ok)
    local veh, drv = TX.veh(t), TX.driver(t)
    if ok and TX.driverOk(t) and TX.driveable(t) and IsPedInVehicle(drv, veh, false) then
        controlEntering(i, t)
        controlHailing(i, t)
        insideTaxi(i, t)
    else
        TX.closestCleanup(i)
    end
end

-- The host acted on the flee bit (UPDATE_TAXI_FLEE_FLAGS 7616)
CreateThread(function()
    while true do
        for i in pairs(L.flee) do
            local t = TX.taxi(i)
            if not t or not t.d or Taxi.stateIn(t.s, S.CLEANUP, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT) then L.flee[i] = nil end
        end
        -- the owner's FLEE task for its passengers: everyone in a fleeing cab jumps out (no wait for the stop)
        local ped = PlayerPedId()
        local v = GetVehiclePedIsIn(ped, false)
        local i = v ~= 0 and Entity(v).state.pdTaxi
        local t = i and TX.taxi(i)
        if t and Taxi.stateIn(t.s, S.FLEE_IN_TAXI, S.FLEE_ON_FOOT) then getOut(v, false) end
        Wait(250)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for i in pairs(blips) do removeBlip(i) end
end)
