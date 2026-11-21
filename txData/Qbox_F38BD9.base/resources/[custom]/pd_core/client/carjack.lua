-- Ours (Joe, 2026-11-17): story mode's carjack at gunpoint. On foot with a pistol of any kind in hand, F (enter)
-- at a car someone (not a player) is driving, slow enough to reach: the player holds the gun on the driver,
-- the driver gets out with their hands up and then runs; passengers get out and run too; the player gets in.
-- Any other weapon, or none, and GTA's own pull-out-of-the-car jack happens as before.
-- Every client runs this for its own player; the driver ped needs this client's network control for the tasks,
-- so it is asked for first (an ambient driver near the player is nearly always this client's already).

local GROUP_PISTOL = 416676503            -- `GROUP_PISTOL`
local INPUT_ENTER = 23
local REACH = 4.0                         -- metres from the car's driver door
local MAX_SPEED = 3.0                     -- m/s: a car moving faster can't be held up on foot

local busy = false

local function holdingPistol(ped)
    local _, weapon = GetCurrentPedWeapon(ped, true)
    return weapon ~= joaat('WEAPON_UNARMED') and GetWeapontypeGroup(weapon) == GROUP_PISTOL
end

-- Nobody holds up the law: cops (ped types 6 cop, 27 SWAT, 29 army, as client/police.lua), emergency and
-- military vehicles (classes 18, 19), and anyone already fighting the player keep GTA's own reaction.
local LAW_PED_TYPES = { [6] = true, [27] = true, [29] = true }
local LAW_CLASSES = { [18] = true, [19] = true }

--- The car the player could hold up: closest within reach of its driver's door, driven by an NPC who isn't
--- the law, slow.
local function target(ped)
    local pos = GetEntityCoords(ped)
    local best, bestD
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        local d = #(GetEntityCoords(veh) - pos)
        if d < 8.0 then
            local driver = GetPedInVehicleSeat(veh, -1)
            if driver ~= 0 and not IsPedAPlayer(driver) and not IsPedDeadOrDying(driver, true)
                and GetEntitySpeed(veh) < MAX_SPEED and not IsThisModelABike(GetEntityModel(veh))
                and not LAW_PED_TYPES[GetPedType(driver)] and not LAW_CLASSES[GetVehicleClass(veh)]
                and not IsPedInCombat(driver, ped) and not Entity(driver).state.pdBot then   -- (a heist bot is crew)
                local door = GetEntryPositionOfDoor(veh, 0)
                local dd = #(door - pos)
                if dd < REACH and (not bestD or dd < bestD) then best, bestD = veh, dd end
            end
        end
    end
    return best
end

local function control(ent)
    local t = GetGameTimer() + 1000
    while not NetworkHasControlOfEntity(ent) and GetGameTimer() < t do
        NetworkRequestControlOfEntity(ent)
        Wait(0)
    end
    return NetworkHasControlOfEntity(ent)
end

local function holdUp(ped, veh)
    busy = true
    local driver = GetPedInVehicleSeat(veh, -1)
    if control(driver) then
        SetBlockingOfNonTemporaryEvents(driver, true)
        ClearPedTasks(driver)
        SetVehicleForwardSpeed(veh, 0.0)
        -- The gun on the driver while they climb out.
        TaskAimGunAtEntity(ped, driver, 3500, false)
        PlayPedAmbientSpeechNative(driver, 'GENERIC_FRIGHTENED_HIGH', 'SPEECH_PARAMS_FORCE_SHOUTED')
        TaskLeaveVehicle(driver, veh, 256)          -- 256: leave the door open
        -- Passengers out and away.
        for seat = 0, GetVehicleMaxNumberOfPassengers(veh) - 1 do
            local p = GetPedInVehicleSeat(veh, seat)
            if p ~= 0 and not IsPedAPlayer(p) and control(p) then
                TaskLeaveVehicle(p, veh, 256)
                TaskSmartFleePed(p, ped, 100.0, -1, false, false)
            end
        end
        local t = GetGameTimer() + 4000
        while IsPedInVehicle(driver, veh, false) and GetGameTimer() < t do Wait(50) end
        -- Hands up for a moment, then run.
        TaskHandsUp(driver, 1500, ped, -1, false)
        SetBlockingOfNonTemporaryEvents(driver, false)
        CreateThread(function()
            Wait(1500)
            if DoesEntityExist(driver) and not IsPedDeadOrDying(driver, true) and NetworkHasControlOfEntity(driver) then
                TaskSmartFleePed(driver, ped, 150.0, -1, false, false)
            end
        end)
        Wait(600)
    end
    ClearPedTasks(ped)
    if IsVehicleSeatFree(veh, -1) then TaskEnterVehicle(ped, veh, 5000, -1, 2.0, 1, 0) end
    local t = GetGameTimer() + 6000
    while not IsPedInVehicle(ped, veh, false) and GetGameTimer() < t do Wait(100) end
    busy = false
end

CreateThread(function()
    local veh, nextScan = nil, 0
    while true do
        local ped = PlayerPedId()
        if not busy and not IsPedInAnyVehicle(ped, true) and not IsPedDeadOrDying(ped, true)
            and not LocalPlayer.state.invBusy and holdingPistol(ped) then
            -- Every frame while a pistol is out (F must be taken before GTA sees it); the car looked for 5 times a second.
            if GetGameTimer() >= nextScan then veh, nextScan = target(ped), GetGameTimer() + 200 end
            if veh and DoesEntityExist(veh) then
                DisableControlAction(0, INPUT_ENTER, true)   -- ours instead of GTA's pull-out jack
                if IsDisabledControlJustPressed(0, INPUT_ENTER) then
                    local v = veh
                    veh = nil
                    CreateThread(function() holdUp(ped, v) end)
                end
            end
            Wait(0)
        else
            veh = nil
            Wait(250)
        end
    end
end)
