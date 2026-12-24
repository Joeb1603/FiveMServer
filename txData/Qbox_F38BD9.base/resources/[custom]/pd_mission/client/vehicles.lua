-- The rest of their SET_UP_FMMC_VEH_RC (tools/heist/build.py `vehicle_look`): a mission vehicle's paint, livery, extras,
-- doors, lights, siren, weak spots and locks, what it carries in the back, and what they do to it as the mission goes on
-- (the locks opening on a rule, the boot opening for a delivery). The vehicle's owner does all of it; what the game syncs
-- is done once in its life, what each game keeps for itself by every owner in turn.

-- (natives without a name in FiveM)
local CAN_MISFIRE = 0x206BC5DC9D1AC70A          -- SET_VEHICLE_CAN_ENGINE_MISSFIRE
local BULLETS_HURT = 0x4D9D109F63FEE1D4         -- SET_FORCE_VEHICLE_ENGINE_DAMAGE_BY_BULLET
local DOOR_BREAKS = 0x2FA133A4A9D37ED8          -- SET_DOOR_ALLOWED_TO_BE_BROKEN_OFF
local LOCKED_STAYS_SHUT = 0xDBC631F109350B8C    -- SET_DONT_ALLOW_PLAYER_TO_ENTER_VEHICLE_IF_LOCKED_FOR_PLAYER
local LOCKS_WITH_DRIVER = 0x2311DD7159F00582    -- SET_VEHICLE_RESPECTS_LOCKS_WHEN_HAS_DRIVER
local EXCLUSIVE_SEATS = 0x41062318F23ED854      -- SET_VEHICLE_AI_CAN_USE_EXCLUSIVE_SEATS
-- SET_PED_VEHICLE_FORCED_SEAT_USAGE. FiveM's own SetPedVehicleForcedSeatUsage loses the last argument (the one
-- seat allowed, -2 for any), which then reads as 0 and pins the player to the front passenger's seat.
local FORCED_SEAT = 0x952F06BEECD775CC

local LIGHTS_ON = 3                             -- SET_VEHICLE_LIGHTS_ON
local LOCKED, UNLOCKED = 2, 1
local FRAIL = 400.0
local MULE = { [joaat('mule')] = true, [joaat('mule3')] = true }
local BENSON = joaat('benson')

local function paint(v, look)
    if look.colour then
        local a, b = look.colour[1], look.colour[2]
        SetVehicleModKit(v, 0)
        SetVehicleColours(v, a, b)
        SetVehicleExtraColours(v, a, a)
        ClearVehicleCustomSecondaryColour(v)
    elseif look.comb and look.comb < GetNumberOfVehicleColours(v) then
        SetVehicleColourCombination(v, look.comb)
    end
    if look.livery then
        SetVehicleModKit(v, 0)
        local n = GetNumVehicleMods(v, 48)
        if n > 0 then SetVehicleMod(v, 48, math.max(-1, math.min(look.livery - 1, n - 1)), false)
        elseif look.livery < GetVehicleLiveryCount(v) then SetVehicleLivery(v, look.livery) end
    end
    SetVehicleDirtLevel(v, 0.0)
end

local function extras(v, look)
    local function set(n, on)
        if DoesExtraExist(v, n) then SetVehicleExtra(v, n, not on) end
    end
    local model = GetEntityModel(v)
    if look.extras then
        for n = 0, 13 do set(n + 1, look.extras >> n & 1 == 1) end
    elseif look.plain and MULE[model] then
        for n = 1, 7 do set(n, n == 1) end
    elseif look.plain and model == BENSON then
        for n = 1, 7 do set(n, n == 7) end
    elseif MULE[model] and look.livery then
        for n = 1, 7 do set(n, n == look.livery + 2) end
    end
end

--- What is inside keeps its doors shut (their LOCK_VEHICLE_DOORS_FOR_CRATES).
local function shutOnCargo(v, look)
    for _, door in ipairs(look.cargo and look.cargo.doors or {}) do SetVehicleIndividualDoorsLocked(v, door, LOCKED) end
end

local function atNight()
    local h = GetClockHours()
    return h <= 5 or h >= 21
end

--- A mission vehicle as it is made: once (`first`), and what every game that comes to own it sets for itself.
function M.dressVehicle(v, d, first)
    local look = d.look or {}
    if first then
        paint(v, look)
        extras(v, look)
        if look.engine then SetVehicleEngineHealth(v, look.engine) elseif look.frail then SetVehicleEngineHealth(v, FRAIL) end
        if look.tank then SetVehiclePetrolTankHealth(v, look.tank) elseif look.frail then SetVehiclePetrolTankHealth(v, FRAIL) end
        if look.body then SetVehicleBodyHealth(v, look.body) end
        for _, door in ipairs(look.open or {}) do
            SetVehicleDoorOpen(v, door, false, true)
            SetVehicleDoorControl(v, door, 0, 1.0)
        end
        for _, window in ipairs(look.glass or {}) do RemoveVehicleWindow(v, window) end
        if not look.locked then shutOnCargo(v, look) end
        if look.sirenLight then SetVehicleSiren(v, true) end
        if d.type == 'boat' and CanAnchorBoatHere(v) then
            SetBoatAnchor(v, true)
        end
    end
    if look.lights then SetVehicleLights(v, LIGHTS_ON) end
    if look.sirenLight then SetVehicleHasMutedSirens(v, not look.sirenSound)
    elseif look.sirenSound then SetSirenWithNoDriver(v, true) end
    for _, door in ipairs(look.firm or {}) do Citizen.InvokeNative(DOOR_BREAKS, v, door, false) end
    if look.noMisfire then Citizen.InvokeNative(CAN_MISFIRE, v, false) end
    if look.frail then Citizen.InvokeNative(BULLETS_HURT, v, true) end
    if look.strong then SetVehicleStrong(v, true) end
    if look.resist then SetPlaneResistToExplosion(v, true) end
    if look.search and d.type == 'heli' and atNight() then SetVehicleSearchlight(v, true, true) end
    if look.locked or look.shut then
        Citizen.InvokeNative(LOCKED_STAYS_SHUT, v, true)
        Citizen.InvokeNative(LOCKS_WITH_DRIVER, v, true)
    end
    -- (the crew's to take: getting into it is no crime, unless the mission says it is stolen)
    if look.stolen then SetVehicleIsStolen(v, true)
    else
        SetVehicleIsStolen(v, false)
        SetVehicleInfluencesWantedLevel(v, false)
        SetVehicleHasBeenOwnedByPlayer(v, true)
    end
    SetVehicleCanBeUsedByFleeingPeds(v, true)
    SetDisableVehiclePetrolTankDamage(v, false)
    Citizen.InvokeNative(EXCLUSIVE_SEATS, v, true)
end

--- Is somebody at its door? (Theirs waits with the lock until nobody is.)
local function atTheDoor(v)
    for _, player in ipairs(GetActivePlayers()) do
        if GetVehiclePedIsTryingToEnter(GetPlayerPed(player)) == v then return true end
    end
    return false
end

--- The teams it is shut to can't get in, by each player's lock, until the server says it is open (pdUnlocked).
local function locks(v, look)
    if not look.locked and not look.shut then return end
    local bag = Entity(v).state
    if bag.pdUnlocked then
        if bag.pdOpened or atTheDoor(v) then return end
        bag:set('pdOpened', true, true)
        SetVehicleDoorsLocked(v, UNLOCKED)
        SetVehicleDoorsLockedForAllPlayers(v, false)
        shutOnCargo(v, look)
        return
    end
    if not look.shut then return end
    for src, team in pairs(M.state.crew or {}) do
        local player = GetPlayerFromServerId(tonumber(src) or -1)
        if player ~= -1 then
            local shut = false
            for _, t in ipairs(look.shut) do shut = shut or t == team end
            if (GetVehicleDoorsLockedForPlayer(v, player) and true or false) ~= shut then SetVehicleDoorsLockedForPlayer(v, player, shut) end
        end
    end
end

--- A truck a team delivers into: its boot is open while they have what goes in it, and shut otherwise.
local BOOT = 5
local function boot(v, i)
    local s, open = M.state, false
    for t, team in ipairs(M.mission.teams) do
        local r = s.rules and s.rules[tostring(t - 1)] or -1
        if r >= 0 and r < team.rules and team.dropOffType[r + 1] == Mission.DROP.VEHICLE and team.dropOffVehicle[r + 1] == i then
            for _, m in ipairs(s.midpoints and s.midpoints[tostring(t - 1)] or {}) do open = open or m == r end
        end
    end
    local at = GetVehicleDoorAngleRatio(v, BOOT)
    if open and at < 0.95 then SetVehicleDoorOpen(v, BOOT, false, false)
    elseif not open and at > 0.05 then SetVehicleDoorShut(v, BOOT, false) end
end

--- For the vehicles this game owns, a few times a second (client/peds.lua).
local priced = {}

--- The heist's own car: what it would cost to put right, for the server to take off a setup's pay.
local function repairCost(v, i)
    local track = M.mission and M.mission.track
    if not track or not NetworkHasControlOfEntity(v) or GetResourceState('pd_carmod') ~= 'started' then return end
    if priced[v] and GetGameTimer() - priced[v] < 2000 then return end
    for _, k in ipairs(track.vehicles) do
        if k == i then
            priced[v] = GetGameTimer()
            local cost = exports.pd_carmod:repairCost(v)
            if Entity(v).state.pdRepair ~= cost then Entity(v).state:set('pdRepair', cost, true) end
        end
    end
end

function M.tendVehicle(v, d, i)
    -- (by the boat itself, not by what this game remembers: found 2026-12-24, the Signal's boat had been out of range since it
    -- was made, or was made by another game, and lay at anchor for good with the crew at its wheel)
    if d.type == 'boat' and not IsVehicleSeatFree(v, -1) and IsBoatAnchoredAndFrozen(v) and not M.stopping(v) then
        SetBoatAnchor(v, false)
    end
    if not IsEntityDead(v) then repairCost(v, i) end
    if not d.look or IsEntityDead(v) then return end
    locks(v, d.look)
    if d.look.boot and M.mission then boot(v, i) end
end

-- ---- what it carries ----------------------------------------------------------------------------------------------

--- The server's object for vehicle i's load (the state's extras 'v<i>': server/session.lua spawnCargo).
local function cargoOf(i)
    local parts = M.state.extras and M.state.extras['v' .. i]
    local net = parts and parts.load
    local e = net and NetworkDoesNetworkIdExist(net) and NetworkGetEntityFromNetworkId(net)
    return e and e ~= 0 and DoesEntityExist(e) and e or nil
end

local function loadUp(v, load, c)
    if IsEntityAttachedToEntity(load, v) then return end
    if not NetworkHasControlOfEntity(load) then
        if NetworkHasControlOfEntity(v) then NetworkRequestControlOfEntity(load) end
        return
    end
    local bone = GetEntityBoneIndexByName(v, c.bone)
    FreezeEntityPosition(load, false)
    AttachEntityToEntity(load, v, bone, c.offset[1] + 0.0, c.offset[2] + 0.0, c.offset[3] + 0.0,
                         c.rot[1] + 0.0, c.rot[2] + 0.0, c.rot[3] + 0.0, true, false, c.solid, false, 2, true)
    SetEntityLodDist(load, 100)
    SetEntityVisible(load, true, false)
end

local hums = {}                                 -- the vehicles whose load is humming here

CreateThread(function()
    while true do
        local s, emp = M.state, nil
        if s and s.phase == 'running' and M.mission then
            for i, d in ipairs(M.mission.vehicles or {}) do
                local c = d.look and d.look.cargo
                local v = c and M.entity('vehicles', i - 1)
                local load = v and cargoOf(i - 1)
                if load then
                    loadUp(v, load, c)
                    if c.emp then
                        emp = load
                        if not hums[v] and not IsEntityDead(v) then
                            hums[v] = true
                            PlaySoundFromEntity(-1, 'EMP_Vehicle_Hum', v, 'DLC_HEIST_BIOLAB_DELIVER_EMP_SOUNDS', false, 0)
                        end
                    end
                end
            end
        else
            hums = {}
        end
        if emp then
            local till = GetGameTimer() + 500
            while GetGameTimer() < till and DoesEntityExist(emp) do
                UpdateLightsOnEntity(emp)
                Wait(0)
            end
        end
        Wait(emp and 0 or 500)
    end
end)

-- ---- who sits where ----------------------------------------------------------------------------------------------
-- Their CHECK_SEATING_PREFERENCES: a team kept to the front or the back of a vehicle (three of them at most a player), and
-- the driver's team its wheel. Set once a life on each player's own ped.

local FRONT, REAR, MAX_SLOTS = 1, 2, 3
local seated = {}                   -- vehicle -> true, seen to for this ped
local slots, seatedFor = 0, nil

--- How many of the crew before this player have the wheel of it too (GET_PARTICIPANT_VEHICLE_EXCLUSIVE_DRIVER_NUMBER).
local function driversBefore(seats)
    local me, n = GetPlayerServerId(PlayerId()), 0
    for src, team in pairs(M.state.crew or {}) do
        local id = tonumber(src)
        if id and id > 0 and id < me and seats[team + 1] == 'driver' then n = n + 1 end
    end
    return n
end

local function unseat()
    if seatedFor and DoesEntityExist(seatedFor) then ClearAllPedVehicleForcedSeatUsage(seatedFor) end
    seated, slots, seatedFor = {}, 0, nil
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission then
            local ped = PlayerPedId()
            if seatedFor ~= ped then unseat() seatedFor = ped end
            for i, d in ipairs(M.mission.vehicles) do
                local want = d.seats and d.seats[(s.team or 0) + 1]
                local v = want and M.entity('vehicles', i - 1)
                if v and not seated[v] and slots < MAX_SLOTS and not IsPedDeadOrDying(ped, true) then
                    seated[v] = true
                    if want == 'driver' then
                        local n = driversBefore(d.seats)
                        if n < 2 then SetVehicleExclusiveDriver_2(v, ped, n) end            -- (the game keeps two of them)
                    end
                    Citizen.InvokeNative(FORCED_SEAT, ped, v, slots, want == 'rear' and REAR or FRONT, -2)
                    slots = slots + 1
                end
            end
        elseif seatedFor then
            unseat()
        end
        Wait(500)
    end
end)

AddEventHandler('pd_core:client:respawned', unseat)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then unseat() end
end)
