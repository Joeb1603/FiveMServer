-- Entering and leaving a shop: fade, move to the changing spot, freeze, camera, and a clean exit on
-- leave, death, logout or resource stop. The menu itself (C#) plugs in through Clothing.menu*.

local session -- { shop, spot (vec4), ped, cam, returnTo (vec4), dirty, busy }

local FADE_MS = 400
local HIDE_OTHERS_RANGE = 6.0

function Clothing.inSession() return session ~= nil end

local function notify(text, kind)
    lib.notify({ title = 'Clothes shop', description = text, type = kind or 'inform' })
end

local function fadeOut()
    DoScreenFadeOut(FADE_MS)
    while not IsScreenFadedOut() do Wait(0) end
end

local function placePed(ped, pos)
    SetEntityCoordsNoOffset(ped, pos.x, pos.y, pos.z, false, false, false)
    SetEntityHeading(ped, pos.w)
    local deadline = GetGameTimer() + 3000
    while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < deadline do Wait(0) end
end

-- Placeholder full-body camera until the C# menu takes over the camera (milestone M3).
local function startCamera(ped)
    local pos = GetOffsetFromEntityInWorldCoords(ped, 0.0, 2.8, 0.3)
    local look = GetOffsetFromEntityInWorldCoords(ped, 0.0, 0.0, 0.0)
    local cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', pos.x, pos.y, pos.z, 0.0, 0.0, 0.0, 45.0, false, 0)
    PointCamAtCoord(cam, look.x, look.y, look.z)
    SetCamActive(cam, true)
    RenderScriptCams(true, false, 0, true, false)
    return cam
end

local function stopCamera(cam)
    if not cam then return end
    RenderScriptCams(false, false, 0, true, false)
    DestroyCam(cam, false)
end

local function setFrozen(ped, frozen)
    FreezeEntityPosition(ped, frozen)
    SetEntityInvincible(ped, frozen)
    SetPlayerControl(PlayerId(), not frozen, 0)
    LocalPlayer.state:set('invBusy', frozen, false)
end

--- Ends the session. `how` = 'leave' (normal: back to the till, look saved), 'abort' (death/logout:
--- no teleport, the other system owns the ped), 'stop' (resource stopping: nothing may Wait).
local function finish(how)
    local s = session
    if not s then return end
    session = nil

    if Clothing.menuClose then Clothing.menuClose(how) end
    stopCamera(s.cam)
    setFrozen(s.ped, false)
    TriggerServerEvent('pd_clothing:server:exit')

    if how == 'stop' then
        SetEntityCoordsNoOffset(s.ped, s.returnTo.x, s.returnTo.y, s.returnTo.z, false, false, false)
        DoScreenFadeIn(0)
        return
    end
    if how == 'leave' then
        if s.dirty then
            local appearance = exports['illenium-appearance']:getPedAppearance(s.ped)
            TriggerServerEvent('illenium-appearance:server:saveAppearance', appearance)
        end
        placePed(s.ped, s.returnTo)
    end
    DoScreenFadeIn(FADE_MS)
end

local function canEnter()
    local ped = cache.ped
    if IsPedInAnyVehicle(ped, false) then return false, 'Get out of the vehicle first.' end
    if IsEntityDead(ped) then return false, 'You are dead.' end
    if GetPlayerWantedLevel(PlayerId()) > 0 then return false, "The staff won't serve you while the police are after you." end
    if IsPedArmed(ped, 7) then SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true) end
    return true
end

function Clothing.enter(shop)
    if session then return end
    local ok, reason = canEnter()
    if not ok then return notify(reason, 'error') end

    local entered, data = lib.callback.await('pd_clothing:enter', false, shop.id)
    if not entered then return notify(data or 'You cannot shop right now.', 'error') end

    local ped = cache.ped
    local here = GetEntityCoords(ped)
    session = {
        shop = shop, spot = shop.spots[data.spot], ped = ped, data = data,
        returnTo = vec4(here.x, here.y, here.z, GetEntityHeading(ped)),
    }
    fadeOut()
    setFrozen(ped, true)
    ClearPedTasksImmediately(ped)
    placePed(ped, session.spot)
    session.cam = startCamera(ped)
    if Clothing.menuOpen then Clothing.menuOpen(session) end
    DoScreenFadeIn(FADE_MS)
end

function Clothing.leave()
    if not session or session.busy then return end
    session.busy = true
    fadeOut()
    finish('leave')
end

--- Called by the menu after it puts something on (the look is saved when the player leaves).
function Clothing.markDirty()
    if session then session.dirty = true end
end

-- While shopping: hide and walk through other players near the changing spot (local only), keep
-- the HUD and controls out of the way, and end the session if the ped dies or is replaced.
CreateThread(function()
    while true do
        local s = session
        if not s then
            Wait(250)
        else
            if IsEntityDead(s.ped) or PlayerPedId() ~= s.ped then
                finish('abort')
            else
                HideHudAndRadarThisFrame()
                DisableAllControlActions(0)
                EnableControlAction(0, 249, true) -- push to talk
                if not Clothing.menuOpen then
                    BeginTextCommandDisplayHelp('STRING')
                    AddTextComponentSubstringPlayerName('Press ~INPUT_FRONTEND_CANCEL~ to leave.')
                    EndTextCommandDisplayHelp(0, false, false, -1)
                    if IsDisabledControlJustReleased(0, 202) or IsDisabledControlJustReleased(0, 177) then
                        CreateThread(Clothing.leave)
                    end
                end
                local spot = s.spot.xyz
                for _, player in ipairs(GetActivePlayers()) do
                    local other = GetPlayerPed(player)
                    if other ~= s.ped and #(GetEntityCoords(other) - spot) < HIDE_OTHERS_RANGE then
                        SetEntityLocallyInvisible(other)
                        SetEntityNoCollisionEntity(s.ped, other, true)
                    end
                end
            end
            Wait(0)
        end
    end
end)

AddEventHandler('pd_core:client:localPlayerDied', function() finish('abort') end)
RegisterNetEvent('qbx_core:client:playerLoggedOut', function() finish('abort') end)
AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then finish('stop') end
end)

-- Dev/testing: enter a shop without pressing E (the server still checks you are at its till).
AddEventHandler('pd_clothing:client:devEnter', function(shopId)
    local shop = Clothing.shops[shopId]
    if shop then CreateThread(function() Clothing.enter(shop) end) end
end)
AddEventHandler('pd_clothing:client:devLeave', function() CreateThread(Clothing.leave) end)
exports('devShop', function(id) return Clothing.shops[id] end)
exports('devState', function()
    if not session then return { inSession = false } end
    return { inSession = true, shop = session.shop.id, spot = session.spot, data = session.data }
end)
