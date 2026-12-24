-- Shared spawn helpers used by the join, creator and death flows.

local function waitFor(check, timeout)
    local start = GetGameTimer()
    while not check() and GetGameTimer() - start < timeout do
        Wait(0)
    end
end

function PD.fadeOut(ms)
    if IsScreenFadedOut() then return end
    DoScreenFadeOut(ms or 500)
    waitFor(IsScreenFadedOut, (ms or 500) + 2000)
end

function PD.fadeIn(ms)
    DoScreenFadeIn(ms or 500)
end

function PD.shutdownLoadingScreen()
    ShutdownLoadingScreen()
    ShutdownLoadingScreenNui()
    -- the game's own "Loading game (2%)" spinner can be left in the corner for good (2026-12-23), and BUSYSPINNER_OFF
    -- only takes away one a script put up
    BeginTextCommandBusyspinnerOn('STRING')
    EndTextCommandBusyspinnerOn(4)
    BusyspinnerOff()
end

--- Teleport the local ped to a vec4 and wait for collision. Does not touch fades.
function PD.teleport(coords)
    local ped = PlayerPedId()
    RequestCollisionAtCoord(coords.x, coords.y, coords.z)
    SetEntityCoordsNoOffset(ped, coords.x, coords.y, coords.z, false, false, false)
    SetEntityHeading(ped, coords.w)
    waitFor(function() return HasCollisionLoadedAroundEntity(PlayerPedId()) end, 5000)
end

--- Tells Qbox (and everything listening, e.g. illenium-appearance) that the character is in the world.
function PD.firePlayerLoaded()
    TriggerServerEvent('QBCore:Server:OnPlayerLoaded')
    TriggerEvent('QBCore:Client:OnPlayerLoaded')
end

local FREEMODE = { [joaat('mp_m_freemode_01')] = true, [joaat('mp_f_freemode_01')] = true }

--- Waits (5 s at most) until the character's saved look is on: the login makes illenium-appearance swap the model
--- and dress it, and the screen faded in on the PD lobby half a second before the player was there (2026-11-30).
function PD.waitForLook()
    local start, ped, since = GetGameTimer(), PlayerPedId(), GetGameTimer()
    while GetGameTimer() - start < 5000 do
        local now = PlayerPedId()
        if now ~= ped then ped, since = now, GetGameTimer() end
        if FREEMODE[GetEntityModel(ped)] and GetGameTimer() - since > 400 and HaveAllStreamingRequestsCompleted(ped) then return end
        Wait(0)
    end
end

--- Put the logged-in character at the PD and finish the login.
function PD.spawnAtPd()
    PD.fadeOut(500)

    local ped = PlayerPedId()
    FreezeEntityPosition(ped, true)
    PD.teleport(PD.config.pdSpawn)
    ClearPedTasksImmediately(ped)
    ClearPlayerWantedLevel(PlayerId())
    SetEntityVisible(ped, true, false)
    SetEntityCollision(ped, true, true)
    FreezeEntityPosition(ped, false)
    TriggerEvent('playerSpawned', { x = PD.config.pdSpawn.x, y = PD.config.pdSpawn.y, z = PD.config.pdSpawn.z })

    PD.firePlayerLoaded()
    PD.waitForLook()
    PD.shutdownLoadingScreen()
    DisplayRadar(true)
    PD.fadeIn(750)
end

-- Passed out drunk (pd_property's port of their drunk system): GTA Online wakes the player at a spawn point
-- (g_SpawnData.bPassedOutDrunk); here, as every respawn, at the PD. The screen is already faded out and the
-- wanted level stays (their bPassedOutDrunkWithWantedLevel).
AddEventHandler('pd_core:client:passedOut', function()
    local ped = PlayerPedId()
    if not IsScreenFadedOut() then PD.fadeOut(500) end
    FreezeEntityPosition(ped, true)
    PD.teleport(PD.config.pdSpawn)
    ClearPedTasksImmediately(ped)
    SetEntityVisible(ped, true, false)
    NetworkFadeInEntity(ped, false)
    SetEntityCollision(ped, true, true)
    FreezeEntityPosition(ped, false)
    PD.fadeIn(750)
end)
