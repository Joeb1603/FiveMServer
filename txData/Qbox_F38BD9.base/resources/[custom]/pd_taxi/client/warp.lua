-- The skip (AM_TAXI.sc's taxi service warp). In their source it is TAXI_SERVICE_ENABLE only (FEATURE_GEN9_EXCLUSIVE:
-- the PS5 / Xbox Series game), so PC Online never had it; kept here as theirs:
--   * ten hidden POI blips (CREATE_TAXI_SERVICE_WARP_DESTINATION_BLIPS 960), listed on the meter (stage 22),
--     shown on the radar while highlighted with the meter camera up (MAINTAIN_..._BLIP_DISPLAY 3718);
--   * the Skip button (TXS_IB_SKIP, $1000 + the fare) by GET_TAXI_SERVICE_WARP_AVAILABILITY (1048), its refusals
--     (TXS_HT_SKIP_IF / TXS_HT_SKIP_CD), REQUEST_TAXI_SERVICE_WARP and the payment (the server);
--   * the cab's owner: MAINTAIN_TAXI_SERVICE_TAXI_WARP_CLIENT (3833), doors locked, 30 m under the road,
--     then at the first free one of the destination's nodes;
--   * every passenger: MAINTAIN_TAXI_SERVICE_PLAYER_WARP (3966), the 800 ms fades, the 8 s wait in the dark,
--     the driver's ARRIVE, out of the cab.

local S = TX.S
local L = TX.L
local M = TX.M

local W = { blips = {}, stage = 'INIT', faded = false, attributes = false, cooldownUntil = 0, done = {} }
TX.W = W

local function blipFor(idx) return W.blips[idx] end
local function warpIndexOf(blip)
    for idx, b in pairs(W.blips) do if b == blip then return idx end end
end

-- ---- the blips --------------------------------------------------------------------------------------------

function TX.warpCreateBlips()
    for idx, d in ipairs(Taxi.WARP) do
        if not (W.blips[idx] and DoesBlipExist(W.blips[idx])) then
            local b = AddBlipForCoord(d.at.x, d.at.y, d.at.z)
            SetBlipSprite(b, 162)
            SetBlipAsShortRange(b, true)
            SetBlipDisplay(b, 0)
            W.blips[idx] = b
        end
    end
end

function TX.warpCleanupBlips()   -- CLEANUP_TAXI_SERVICE
    for idx, b in pairs(W.blips) do
        if DoesBlipExist(b) then RemoveBlip(b) end
        W.blips[idx] = nil
    end
end

--- Stage 22 of INIT_TAXI_DESTINATIONS (ADD_TAXI_SERVICE_WARP_DESTINATIONS_TO_TAXI_DESTINATIONS 6615)
function TX.warpDestinations(add)
    local me = GetEntityCoords(PlayerPedId())
    for idx = 1, #Taxi.WARP do
        if M.total >= Taxi.MAX_DESTINATIONS then return end
        local b = blipFor(idx)
        if b and DoesBlipExist(b) then
            local c = GetBlipCoords(b)
            if #(me - c) >= 250.0 then
                local h1, h2 = GetStreetNameAtCoord(c.x, c.y, c.z)
                add({ blip = b, h1 = h1, h2 = h2 }, false)
            end
        end
    end
end

--- MAINTAIN_TAXI_SERVICE_WARP_DESTINATION_BLIP_DISPLAY (3718)
function TX.warpBlipDisplay()
    local hl = M.list[M.highlight + 1]
    for _, b in pairs(W.blips) do
        if DoesBlipExist(b) then
            local on = M.firstPerson and hl and hl.blip == b
            if on ~= (W.shown == b) or (on and GetBlipInfoIdDisplay(b) ~= 5) or (not on and GetBlipInfoIdDisplay(b) ~= 0) then
                SetBlipDisplay(b, on and 5 or 0)
                if on then W.shown = b elseif W.shown == b then W.shown = nil end
            end
        end
    end
end

-- ---- GET_TAXI_SERVICE_WARP_AVAILABILITY (1048) --------------------------------------------------------------

local function cash()   -- theirs: the wallet alone; ours pays from cash, then the bank
    local d = exports.qbx_core:GetPlayerData()
    local m = d and d.money or {}
    return (m.cash or 0) + (m.bank or 0)
end

local function availability(t)
    if t.c ~= TX.me then return 4 end
    if t.s ~= S.DRIVING_TO_DESTINATION then return 8 end
    if M.selectingAnother then return 6 end
    if M.firstPerson then return 7 end
    if t.ws ~= 'INIT' then return 9 end
    if W.stage ~= 'INIT' then return 5 end
    if not (M.destBlip and warpIndexOf(M.destBlip)) then return 2 end
    if t.dr and #(GetEntityCoords(PlayerPedId()) - vector3(t.dr.x, t.dr.y, t.dr.z)) < Taxi.WARP_DISTANCE_MINIMUM then return 10 end
    if GetGameTimer() < W.cooldownUntil then return 3 end
    if cash() < M.price + Taxi.WARP_PRICE then return 1 end
    return 0
end

--- The price for the button (TXS_IB_SKIP), or nil when it isn't shown.
function TX.warpButton(_, t)
    local a = availability(t)
    if a == 0 or a == 1 or a == 3 then return Taxi.WARP_PRICE end
end

-- The skip's text isn't in build 3889 (the skip is gen9 only): Enhanced's own lines, from its global.gxt2
-- (update2.rpf, x64/data/lang/american_rel.rpf; read with CodeWalker 30_dev48, 2026-12-10), added under their labels.
local SKIP_TEXT = {
    TXS_IB_SKIP = 'Skip ($~1~)',
    TXS_HT_SKIP_IF = 'You have insufficient funds to skip to destination. GTA+ Members can use this feature for free.',
    TXS_HT_SKIP_IFM = 'You have insufficient funds to skip to destination.',
    TXS_HT_SKIP_CD = 'There is a short cooldown before you can skip to your destination again. GTA+ Members can use this '
        .. 'feature more frequently.',
    TXS_HT_SKIP_CDM = 'There is a short cooldown before you can skip to your destination again.',
}
for label, text in pairs(SKIP_TEXT) do
    if not DoesTextLabelExist(label) then AddTextEntry(label, text) end
end

-- GET_TAXI_SERVICE_WARP_INSUFFICIENT_FUNDS_HELP_TEXT_LABEL / _COOLDOWN_: the M labels while GTA+ content is enabled,
-- as it is on Enhanced PC, so Online shows the lines without the GTA+ advert.
local MEMBERSHIP_CONTENT = true
local function fundsLabel() return MEMBERSHIP_CONTENT and 'TXS_HT_SKIP_IFM' or 'TXS_HT_SKIP_IF' end
local function cooldownLabel() return MEMBERSHIP_CONTENT and 'TXS_HT_SKIP_CDM' or 'TXS_HT_SKIP_CD' end

local lastAvail
function TX.warpControls(i, t)
    local a = availability(t)
    if (a == 0 or a == 1 or a == 3) ~= (lastAvail == 0 or lastAvail == 1 or lastAvail == 3) then M.refresh = true end
    lastAvail = a
    if not IsControlJustPressed(2, 176) then return end
    if a == 0 then
        local idx = warpIndexOf(M.destBlip)
        W.stage = 'REQUESTED_PENDING'
        CreateThread(function()
            local ok, r = pcall(lib.callback.await, 'pd_taxi:warp', false, i, idx)
            if not ok then r = nil end
            local veh = TX.veh(TX.taxi(i))
            if r and r.ok and (veh == 0 or not IsPedInVehicle(PlayerPedId(), veh, false)) then
                W.stage = 'INIT'            -- out of the cab before the answer came: the server pays it back
            elseif r and r.ok then
                W.requested = true
                W.stage = 'INIT'
                W.cooldownUntil = GetGameTimer() + Taxi.WARP_COOLDOWN_S * 1000
            else
                W.stage = 'INIT'
                if r and r.reason == 1 and not IsHelpMessageBeingDisplayed() then
                    TX.help(fundsLabel())
                end
            end
            M.refresh = true
        end)
    elseif a == 1 then
        if not IsHelpMessageBeingDisplayed() then TX.help(fundsLabel()) end
    elseif a == 3 then
        if not IsHelpMessageBeingDisplayed() then TX.help(cooldownLabel()) end
    end
end

RegisterNetEvent('pd_taxi:client:skipOff', function()      -- paid back: the cab was left before it went
    W.requested, W.cooldownUntil = false, 0
end)

-- The cooldown, from the server (their stat MP_STAT_TAXI_SERVICE_LAST_WARP_TIME, read at the script's start)
CreateThread(function()
    while not LocalPlayer.state.isLoggedIn do Wait(1000) end
    local left = lib.callback.await('pd_taxi:warpCooldown', false) or 0
    W.cooldownUntil = GetGameTimer() + left * 1000
end)

-- ---- the cab's owner (MAINTAIN_TAXI_SERVICE_TAXI_WARP_CLIENT 3833) -----------------------------------------

--- FIND_TAXI_SERVICE_SAFE_SPAWN_LOCATION_AND_HEADING: their spawn search over the destination's three custom
--- nodes; ours: the first of them with nothing parked on it, else the road nearest the first.
local function spawnSpot(idx)
    local d = Taxi.WARP[idx]
    for _, n in ipairs(d.nodes) do
        if not IsAnyVehicleNearPoint(n.x, n.y, n.z, 3.0) then return vector3(n.x, n.y, n.z), n.w end
    end
    local ok, node, heading = GetClosestVehicleNodeWithHeading(d.at.x, d.at.y, d.at.z, 1, 3.0, 0)
    if ok then return node, heading end
    return vector3(d.nodes[1].x, d.nodes[1].y, d.nodes[1].z), d.nodes[1].w
end

local function done(i, step)
    W.done[i] = W.done[i] or {}
    if W.done[i][step] then return end
    W.done[i][step] = true
    TriggerServerEvent('pd_taxi:server:warpDone', i, step)
end

local function ownerWarp(i, t)
    local veh, drv = TX.veh(t), TX.driver(t)
    if veh == 0 or not IsVehicleDriveable(veh, false) or not NetworkHasControlOfEntity(veh) then return end
    local s = t.ws
    local mine = W.done[i] or {}
    if s == 'LOCK_DOORS' and not mine.locked then
        Citizen.InvokeNative(TX.N.SET_VEHICLE_RESPECTS_LOCKS_WHEN_HAS_DRIVER, veh, true)
        Citizen.InvokeNative(TX.N.SET_DONT_ALLOW_PLAYER_TO_ENTER_VEHICLE_IF_LOCKED_FOR_PLAYER, veh, true)
        SetVehicleDoorsLocked(veh, 2)
        done(i, 'locked')
    elseif s == 'WARP_UNDERGROUND' and not mine.underground then
        local p = GetEntityCoords(veh) + vector3(0.0, 0.0, -30.0)
        FreezeEntityPosition(veh, true)
        SetEntityVisible(veh, false, false)
        SetEntityInvincible(veh, true)
        SetEntityCompletelyDisableCollision(veh, false, false)
        SetEntityCoords(veh, p.x, p.y, p.z, false, false, false, false)
        if drv ~= 0 and NetworkHasControlOfEntity(drv) then
            TaskVehicleMission(drv, veh, 0, 5, 0.0, Taxi.MODE_WARP_STOP, 0.0, 0.0, false)
        end
        done(i, 'underground')
    elseif s == 'WARP_TO_DESTINATION' and not mine.destination and t.wd then
        local at, heading = spawnSpot(t.wd)
        FreezeEntityPosition(veh, false)
        SetEntityVisible(veh, true, false)
        SetEntityInvincible(veh, false)
        SetEntityCompletelyDisableCollision(veh, true, false)
        SetEntityCoords(veh, at.x, at.y, at.z, false, false, false, false)
        SetEntityHeading(veh, heading + 0.0)
        SetVehicleOnGroundProperly(veh)
        done(i, 'destination')
    elseif s == 'UNLOCK_DOORS' and not mine.unlocked then
        SetVehicleDoorsLocked(veh, 1)
        done(i, 'unlocked')
    elseif (s == 'CLEANUP' or s == 'INIT') and W.done[i] then
        W.done[i] = nil
    end
end

-- ---- every passenger (MAINTAIN_TAXI_SERVICE_PLAYER_WARP 3966) ------------------------------------------------

local ORDER = { INIT = 0, LOCK_DOORS = 1, WAIT_FOR_PASSENGERS = 2, WARP_UNDERGROUND = 3, WARP_TO_DESTINATION = 4,
                WARP_END_DELAY = 5, WAIT_AT_DESTINATION = 6, UNLOCK_DOORS = 7, COMPLETE = 8, CLEANUP = 9 }

function TX.warpInProgress() return W.stage ~= 'INIT' end

local function stage(s)
    W.stage = s
    TX.set('warpStage', s)
end

local function attributes(on)   -- SET_TAXI_SERVICE_PLAYER_WARP_ATTRIBUTES (1125)
    if on == W.attributes then return end
    W.attributes = on
    SetPedCanBeDraggedOut(PlayerPedId(), not on)
    SetPlayerControl(PlayerId(), not on, on and (128 | 256) or 0)
end

local function cleanupPlayer()   -- CLEANUP_TAXI_SERVICE_PLAYER_WARP (1295)
    attributes(false)
    if W.faded then DoScreenFadeIn(250) end
    W.faded, W.requested = false, false
    stage('INIT')
end
TX.warpCleanup = cleanupPlayer

local function playerWarp()
    local i = L.taxiNum
    if W.stage ~= 'INIT' and W.stage ~= 'REQUESTED_PENDING' and (not TX.playerOk() or not i) then
        cleanupPlayer()
        return
    end
    local t = i and TX.taxi(i)
    if not t then return end
    local s = W.stage
    if s == 'INIT' then
        if W.requested then
            attributes(true)
            stage('REQUESTED_WARP')
        elseif ORDER[t.ws] and ORDER[t.ws] > 0 then
            attributes(true)
            stage('FADE_OUT')
        end
    elseif s == 'REQUESTED_WARP' then
        if ORDER[t.ws] and ORDER[t.ws] > 0 then stage('FADE_OUT') end   -- (the cooldown started on the server)
    elseif s == 'FADE_OUT' then
        if not IsScreenFadedOut() and not IsScreenFadingOut() then
            DoScreenFadeOut(800)
            W.faded = true
        end
        if IsScreenFadedOut() then stage('WAIT_FOR_WARP') end
    elseif s == 'WAIT_FOR_WARP' then
        if ORDER[t.ws] and ORDER[t.ws] > ORDER.WARP_END_DELAY then
            -- FORCE_CAMERA_RELATIVE_HEADING_AND_PITCH(0, 0, 1) isn't in FiveM's list: the gameplay camera's own
            SetGameplayCamRelativeHeading(0.0)
            SetGameplayCamRelativePitch(0.0, 1.0)
            stage('FADE_IN')
        end
    elseif s == 'FADE_IN' then
        if not IsScreenFadedIn() and not IsScreenFadingIn() then DoScreenFadeIn(800) end
        if IsScreenFadedIn() then
            W.faded = false
            TX.say(i, 'ARRIVE')
            TX.requestLine(i, 'ARRIVE')
            stage('LEAVE_VEHICLE')
        end
    elseif s == 'LEAVE_VEHICLE' then
        local ped = PlayerPedId()
        if GetScriptTaskStatus(ped, TX.TASK.LEAVE_ANY_VEHICLE) == 1 then
            stage('COMPLETE')
        else
            TaskLeaveAnyVehicle(ped, 0, 0)
        end
    end
end

CreateThread(function()
    while true do
        local all = TX.taxis()
        for i = 1, Taxi.MAX do
            local t = all[i]
            if t and t.t then ownerWarp(i, t) end
        end
        playerWarp()
        Wait(0)
    end
end)

AddEventHandler('pd_core:client:localPlayerDied', function()
    if W.stage ~= 'INIT' then cleanupPlayer() end
end)
