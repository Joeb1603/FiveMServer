-- The police impound, the player's side (net_impound.sch MAINTAIN_PV_IMPOUND, MAINAIN_PV_GATE_FINE,
-- UPDATE_WANTED_LEVEL_IN_IMPOUND_YARD_CHECK); the server keeps the car (server/impound.lua) and tells us
-- through our player state bag pdImpound = { since, paid, warp, times, fee }.
--   * 6 s after the impound, once alive: their help PLYVEHIMP_NEWB (the fee);
--   * at their windows, on foot, not wanted: "Press E to retrieve your impounded vehicle for $250"
--     (MP_IMPOUND_FINEB), MP_IMPOUND_OK once paid; without the money MP_IMPOUND_CASHB, once a visit;
--   * anyone in the yard is given 2 stars (every 3 s), except whoever just paid, until their car has left it;
--   * with an impounded car, being in the yard without having paid gives stars by how often it was impounded
--     this session (2, 2, 3, 3, 4), once a visit; driving off in another car from in there, 2;
--   * getting into the impounded car without paying: 2 stars (stolen back);
--   * while the car is within 200 m: their police scenario groups at the yard, POLICE_POUND1..5 by times.

local CHECKS_DELAY = 3000            -- SVD_CHECKS_DELAY
local HELP_DELAY = 6000
local FINE_CENTRE = vector3(409.8, -1639.5, 28.6)
local PERSONAL_RANGE = 200.0         -- VD_PERSONAL_RANGE
local INPUT_CONTEXT = 51

local retrieving = false             -- MP_SAVED_VEH_FLAG_RETRIEVING_AFTER_FINE (or just collected)
local gaveWanted = false             -- MP_SAVED_VEH_FLAG_PLAYER_GIVE_WANTED
local stoleAmbient = false           -- MP_SAVED_VEH_FLAG_PLAYER_STOLE_IMPOUND_AMBIENT
local helpShownFor = nil             -- the impound (its `since`) whose help was shown
local helpTimer = nil
local cashHelpShown = false          -- biIMP_NOT_ENOUGH_CASH_HELP
local paying = false

local function citizenid()
    local data = exports.qbx_core:GetPlayerData()
    return data and data.citizenid
end

local function myPV()
    local cid = citizenid()
    if not cid then return nil end
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if Entity(veh).state.pdPV == cid then return veh end
    end
    return nil
end

local function wanted() return GetPlayerWantedLevel(PlayerId()) end

local function setWanted(n)
    SetPlayerWantedLevel(PlayerId(), n, false)
    SetPlayerWantedLevelNow(PlayerId(), false)
end

--- Their IS_PHONE_ONSCREEN: pd_phone's phone (or the game's, without it).
local function phoneOnScreen()
    local ok, on = pcall(function() return exports.pd_phone:onScreen() end)
    if ok then return on == true end
    return CanPhoneBeSeen() == 1 or CanPhoneBeSeen() == true
end

local function playerOk()
    local ped = PlayerPedId()
    return not IsEntityDead(ped) and not IsPlayerSwitchInProgress()
end

local GROUPS = { 'POLICE_POUND1', 'POLICE_POUND2', 'POLICE_POUND3', 'POLICE_POUND4', 'POLICE_POUND5' }
local function scenarioGroups(count)
    for i, g in ipairs(GROUPS) do
        if DoesScenarioGroupExist(g) then
            local on = i <= count
            if (IsScenarioGroupEnabled(g) == 1 or IsScenarioGroupEnabled(g) == true) ~= on then SetScenarioGroupEnabled(g, on) end
        end
    end
end

-- Their checks every 3 s.
CreateThread(function()
    while true do
        Wait(CHECKS_DELAY)
        local ped = PlayerPedId()
        local imp = LocalPlayer.state.pdImpound
        local inYard = Impound.inYard(GetEntityCoords(ped))
        local pv = myPV()

        -- UPDATE_WANTED_LEVEL_IN_IMPOUND_YARD_CHECK
        if inYard then
            if not (imp and imp.paid) and not retrieving and wanted() < 2 then setWanted(2) end
        elseif retrieving and (not pv or not Impound.inYard(GetEntityCoords(pv))) then
            retrieving = false
        end

        -- MAINTAIN_PV_IMPOUND: in the yard (MP_SAVED_VEH_FLAG_PLAYER_NEAR_IMPOUND)
        local near = inYard and playerOk() and not (imp and imp.warp)
        if near and not stoleAmbient then
            local veh = GetVehiclePedIsIn(ped, false)
            if veh ~= 0 and veh ~= pv then
                if wanted() < 2 then setWanted(2) end
                stoleAmbient = true
            end
        elseif not near then
            stoleAmbient = false
        end
        if imp and not imp.warp and near and not imp.paid then
            if not gaveWanted then
                local t, w = imp.times or 1, wanted()
                if t >= 5 then if w < 3 then setWanted(4) end
                elseif t >= 4 then if w < 3 then setWanted(3) end
                elseif t >= 3 then if w < 2 then setWanted(3) end
                elseif w < 2 then setWanted(2) end
                gaveWanted = true
            end
        else
            gaveWanted = false
        end

        -- The yard's police while the car is near (MP_SAVED_VEH_FLAG_NEAR_PLAYER).
        local count = 0
        if imp and not imp.warp and pv and #(GetEntityCoords(pv) - GetEntityCoords(ped)) < PERSONAL_RANGE then
            count = math.min(imp.times or 1, #GROUPS)
        end
        scenarioGroups(count)
    end
end)

-- The help after the impound, and paying at the window (every frame near the yard).
CreateThread(function()
    while true do
        local imp = LocalPlayer.state.pdImpound
        local sleep = 500
        if imp then
            if helpShownFor ~= imp.since then
                if playerOk() and not IsScreenFadedOut() and not phoneOnScreen() then
                    helpTimer = helpTimer or GetGameTimer()
                    if GetGameTimer() - helpTimer > HELP_DELAY then
                        Prop.help('PLYVEHIMP_NEWB', imp.fee)
                        helpShownFor, helpTimer = imp.since, nil
                    end
                else
                    helpTimer = nil
                end
            end
            local ped = PlayerPedId()
            local pos = GetEntityCoords(ped)
            if #(pos - FINE_CENTRE) < 50.0 then
                sleep = 0
                local inFine = playerOk() and wanted() == 0 and not IsPedInAnyVehicle(ped, false) and Impound.inFine(pos)
                if inFine and not imp.paid and not paying then
                    local money = (exports.qbx_core:GetPlayerData() or {}).money or {}
                    if (money.bank or 0) + (money.cash or 0) > imp.fee then
                        if not phoneOnScreen() and not IsCutscenePlaying() and not Prop.gunpointPrompt() then
                            BeginTextCommandDisplayHelp('MP_IMPOUND_FINEB')
                            AddTextComponentInteger(imp.fee)
                            EndTextCommandDisplayHelp(0, false, false, 50)
                            if IsControlJustPressed(0, INPUT_CONTEXT) then
                                paying = true
                                local r = lib.callback.await('pd_property:impoundPay', false)
                                paying = false
                                if r and r.ok then
                                    PlaySoundFrontend(-1, 'PURCHASE', 'HUD_LIQUOR_STORE_SOUNDSET', true)
                                    Prop.help('MP_IMPOUND_OK')
                                    retrieving = true
                                elseif r and r.label then
                                    Prop.help(r.label, imp.fee)
                                end
                            end
                        end
                    elseif not cashHelpShown then
                        Prop.help('MP_IMPOUND_CASHB', imp.fee)
                        cashHelpShown = true
                    end
                elseif not inFine then
                    cashHelpShown = false
                end
            end
        end
        Wait(sleep)
    end
end)

-- The impound is over: collected (paid or stolen back) or towed out.
RegisterNetEvent('pd_property:client:impoundRetrieved', function(how, paid)
    if how == 'collected' then
        if not paid and not gaveWanted and wanted() < 1 then setWanted(2) end
        retrieving = true
    end
    gaveWanted = false
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then scenarioGroups(0) end
end)

-- Dev.
exports('devImpound', function()
    local imp = LocalPlayer.state.pdImpound
    return { imp = imp, retrieving = retrieving, gaveWanted = gaveWanted, inYard = Impound.inYard(GetEntityCoords(PlayerPedId())),
             inFine = Impound.inFine(GetEntityCoords(PlayerPedId())), wanted = wanted() }
end)
