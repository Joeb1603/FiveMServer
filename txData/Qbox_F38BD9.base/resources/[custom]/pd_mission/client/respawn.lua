-- Dying on a run. pd_core sends a dead player back to the PD; while a run has them, pd_mission holds that
-- (exports.pd_core:takeRespawn) and the server decides: a life left puts them back near where they fell, none left
-- fails the run (and pd_core's own respawn follows when the run lets go).

local SEE_DEATH_MS = 2500           -- the fall is seen before the fade, as Online's wasted moment
local FADE_MS = 500
local held = false

local function hold(on)
    if on == held or GetResourceState('pd_core') ~= 'started' then return end
    held = on
    if on then exports.pd_core:takeRespawn() else exports.pd_core:releaseRespawn() end
end

--- Indoors: somewhere to stand in the same building, 5-20 m off, else where they fell. The spots outside are no use:
--- the mission can have locked the doors.
local function spotInside(pos, interior)
    for _ = 1, 16 do
        local a, d = math.random() * 2 * math.pi, 5.0 + math.random() * 15.0
        local found, safe = GetSafeCoordForPed(pos.x + math.cos(a) * d, pos.y + math.sin(a) * d, pos.z, false, 0)
        if found and #(safe - pos) < 25.0 and math.abs(safe.z - pos.z) < 3.0
            and GetInteriorAtCoords(safe.x, safe.y, safe.z) == interior then return safe end
    end
    return pos
end

--- Somewhere to stand near `pos`, out of the fight: a safe pavement spot 20-40 m off, else a road node, else there.
local function spotNear(pos, interior)
    if interior ~= 0 then return spotInside(pos, interior) end
    for _ = 1, 8 do
        local a, d = math.random() * 2 * math.pi, 20.0 + math.random() * 20.0
        local found, safe = GetSafeCoordForPed(pos.x + math.cos(a) * d, pos.y + math.sin(a) * d, pos.z, true, 16)
        if found and #(safe - pos) < 80.0 and math.abs(safe.z - pos.z) < 15.0 and not M.noRespawn(safe) then return safe end
    end
    -- Where nobody is to come back (a placed zone): the nearest road outside it.
    if M.noRespawn(pos) then
        for n = 1, 60 do
            local ok, at = GetNthClosestVehicleNode(pos.x, pos.y, pos.z, n, 1, 3.0, 0.0)
            if ok and not M.noRespawn(at) then return at end
        end
    end
    local found, node = GetNthClosestVehicleNode(pos.x, pos.y, pos.z, 3, 1, 3.0, 0.0)
    if found and #(node - pos) < 120.0 then return node end
    return pos
end

--- Open water near a place, deep enough for a boat, or nil.
local function waterNear(pos)
    for ring = 0, 12 do
        for step = 0, ring == 0 and 0 or 11 do
            local a, d = step * math.pi / 6, ring * 12.0
            local x, y = pos.x + math.cos(a) * d, pos.y + math.sin(a) * d
            local wet, z = GetWaterHeight(x, y, pos.z + 50.0)
            if not wet then wet, z = GetWaterHeight(x, y, 5.0) end
            if wet then
                local ground, gz = GetGroundZFor_3dCoord(x, y, z + 1.0, false)
                if not ground or z - gz > 1.5 then return vec3(x, y, z) end
            end
        end
    end
end

--- Back in a vehicle of the team's on a rule that says so (their SET_PLAYER_RESPAWN_IN_VEHICLE): the Signal's jet ski.
local function rideOf()
    local t = M.mission and M.state and M.mission.teams[M.state.team + 1]
    local model = t and t.respawnIn and t.respawnIn[(M.state.rule or 0) + 1] or 0
    return model ~= 0 and IsModelInCdimage(model) and model or nil
end

local function rideFor(model, ped, at, heading)
    RequestModel(model)
    local t = GetGameTimer()
    while not HasModelLoaded(model) and GetGameTimer() - t < 5000 do Wait(0) end
    if not HasModelLoaded(model) then return end
    local veh = CreateVehicle(model, at.x, at.y, at.z, heading, true, false)
    SetModelAsNoLongerNeeded(model)
    if veh == 0 then return end
    SetVehicleOnGroundProperly(veh)
    SetPedIntoVehicle(ped, veh, -1)
    SetVehicleEngineOn(veh, true, true, false)
    SetEntityAsNoLongerNeeded(veh)                             -- (the world's once it is left)
end

RegisterNetEvent('pd_mission:client:respawn', function(sid)
    if not M.state or M.state.sid ~= sid then return end
    CreateThread(function()
        local fell, interior = GetEntityCoords(PlayerPedId()), GetInteriorFromEntity(PlayerPedId())
        local mine = M.place
        -- The run ended, failed or started again meanwhile: whoever does that stands the player up.
        local function off() return M.place ~= mine or not M.state or M.state.sid ~= sid or M.state.phase ~= 'running' end
        Wait(SEE_DEATH_MS)
        if off() then return end
        M.black()
        if off() then
            if M.place == mine then DoScreenFadeIn(FADE_MS) end
            return
        end
        -- In the area the rule has for it, facing where it says, else near where they fell.
        local area, look = M.respawnArea(fell)
        local at, heading
        if area then
            local c = Mission.centre(area)
            SetFocusPosAndVel(c.x, c.y, c.z, 0.0, 0.0, 0.0)           -- (its ground and pavements loaded, to find a spot)
            RequestCollisionAtCoord(c.x, c.y, c.z)
            local t = GetGameTimer()
            while GetGameTimer() - t < 1500 and not off() do Wait(0) end
            if off() then                      -- (over, or started again, while it loaded: as above)
                ClearFocus()
                if M.place == mine then DoScreenFadeIn(FADE_MS) end
                return
            end
            at = M.spotIn(area)
            ClearFocus()
            heading = look and GetHeadingFromVector_2d(look.x - at.x, look.y - at.y)
            M.respawnedIn = { at.x, at.y, at.z }
        else
            at = spotNear(fell, interior)
        end
        heading = heading or GetEntityHeading(PlayerPedId())
        local ride = rideOf()
        if ride and GetVehicleClassFromName(ride) == 14 then
            local water = waterNear(at)
            if water then at = water else ride = nil end
        end
        RequestCollisionAtCoord(at.x, at.y, at.z)
        NetworkResurrectLocalPlayer(at.x, at.y, at.z, heading, true, false)
        local ped = PlayerPedId()
        ClearPedTasksImmediately(ped)
        SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
        SetEntityHeading(ped, heading)
        SetGameplayCamRelativeHeading(0.0)
        SetEntityHealth(ped, GetEntityMaxHealth(ped))
        ClearPedBloodDamage(ped)
        M.respawns = (M.respawns or 0) + 1
        if held then exports.pd_core:respawnDone() end
        local t = GetGameTimer()
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() - t < 5000 do Wait(0) end
        if ride and not off() then rideFor(ride, ped, at, heading) end
        Wait(250)
        if M.place == mine then DoScreenFadeIn(FADE_MS) end
        -- (last: the server may start a cutscene that waited for this player, and the screen is the cutscene's then)
        TriggerServerEvent('pd_mission:server:respawned')
    end)
end)

-- The run has the player's respawn from its first state to its end, and while the wall puts them back as they were
-- (client/wall.lua: a player dead at the end is brought back there, not at the PD).
CreateThread(function()
    while true do
        hold(M.state ~= nil or M.restoring == true)
        Wait(200)
    end
end)

-- pd_core restarted in the middle of a run: it has forgotten, so it is asked again (within 200 ms, above).
AddEventHandler('onClientResourceStart', function(res)
    if res == 'pd_core' then held = false end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and held and GetResourceState('pd_core') == 'started' then exports.pd_core:releaseRespawn() end
end)
