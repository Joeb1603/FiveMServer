-- Browsing: the player stays where they stand, frozen and out of the picture, while the C# side
-- (client/bridge.lua opens it) shows the wall, the camera and the menu. A clean exit on leaving,
-- death, logout or resource stop.

local session -- { shop, locate, ped, data, menu, busy }
local entering = false

local FADE_MS = 250
local HIDE_OTHERS_RANGE = 7.0 -- peds this close to the wall are hidden (locally) so nobody stands in the camera's way
local HIDE_SCAN_MS = 500

function Guns.inSession() return session ~= nil end
function Guns.session() return session end

local lastNotice -- the last thing the player was told (dev tooling reads it: screenshots don't show notifications)

function Guns.notify(text, kind)
    lastNotice = ('%s: %s'):format(kind or 'inform', tostring(text))
    PDNotice(session ~= nil, text)
end

local function fadeOut()
    DoScreenFadeOut(FADE_MS)
    while not IsScreenFadedOut() do Wait(0) end
end

local function setFrozen(ped, frozen)
    FreezeEntityPosition(ped, frozen)
    SetEntityInvincible(ped, frozen)
    SetPlayerControl(PlayerId(), not frozen, 0)
    LocalPlayer.state:set('invBusy', frozen, true)   -- replicated: the other shops' servers refuse a customer who is busy
end

--- Ends the session. `how` = 'leave' (normal), 'abort' (death/logout: the other system owns the ped),
--- 'stop' (resource stopping: nothing may Wait).
local function finish(how)
    local s = session
    if not s then return end
    session = nil

    if s.menu then Guns.menuClose(how) end -- synchronous: the wall and camera go right here
    RenderScriptCams(false, false, 0, true, false)
    setFrozen(s.ped, false)
    TriggerServerEvent('pd_guns:server:exit')
    Guns.clerkBrowsing(nil)
    Guns.doneWithText()

    if how == 'stop' then
        DoScreenFadeIn(0)
        return
    end
    if how == 'leave' then Guns.reportAmmo() end
    DoScreenFadeIn(FADE_MS)
end

local function canEnter()
    local ped = cache.ped
    if IsPedInAnyVehicle(ped, false) then return false, 'Get out of the vehicle first.' end
    if IsEntityDead(ped) then return false, 'You are dead.' end
    if GetPlayerWantedLevel(PlayerId()) > 0 then return false, "The clerk won't serve you while the police are after you.", 'cops' end
    return true
end

function Guns.enter(shop, locate)
    if session or entering then return end
    local ok, reason, why = canEnter()
    local data
    if ok then
        entering = true
        ok, data, why = lib.callback.await('pd_guns:enter', false, shop.id, locate.index)
        entering = false
        if not ok then reason = data or 'You cannot shop right now.' end
    end
    if not ok then
        if why == 'cops' then Guns.clerkSay(shop, 'SHOP_NO_COPS') end
        return Guns.notify(reason, 'error')
    end

    local ped = cache.ped
    session = { shop = shop, locate = locate, ped = ped, data = data }
    local s = session
    Guns.wantText()
    fadeOut()
    if session ~= s then return end -- ended while fading (death, logout)
    SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
    setFrozen(ped, true)
    ClearPedTasksImmediately(ped)

    local opened, whyNot = Guns.menuOpen(s)
    if session ~= s then
        if opened then Guns.menuClose('abort') end
        return
    end
    if not opened then
        Guns.notify(whyNot, 'error')
        session.busy = true
        return finish('leave')
    end
    s.menu = true
    Guns.clerkBrowsing(shop)
    DoScreenFadeIn(FADE_MS)
end

function Guns.leave()
    if not session or session.busy then return end
    session.busy = true
    fadeOut()
    finish('leave')
end

-- Peds standing by the wall (players and passers-by), rescanned twice a second. The clerk stays.
local function pedsNear(s)
    local list = {}
    local clerk = Guns.clerkPed()
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= s.ped and ped ~= clerk and #(GetEntityCoords(ped) - s.locate.pos) < HIDE_OTHERS_RANGE then
            list[#list + 1] = ped
        end
    end
    return list
end

-- While browsing: the player's own ped and anyone by the wall are hidden (locally only, so nobody can
-- use it to turn invisible), the HUD is out of the way, and the session ends if the ped dies or is replaced.
CreateThread(function()
    local hidden, nextScan = {}, 0
    while true do
        local s = session
        if not s then
            Wait(250)
        else
            if IsEntityDead(s.ped) or PlayerPedId() ~= s.ped then
                finish('abort')
            else
                HideHudAndRadarThisFrame()
                SetEntityLocallyInvisible(s.ped)
                if not s.menu then
                    DisableAllControlActions(0) -- fading in/out; once open, the menu handles controls
                end
                DisableControlAction(0, 199, true) -- pause menu (P)
                DisableControlAction(0, 200, true) -- pause menu (Esc): Esc/Backspace go back in the menu
                EnableControlAction(0, 249, true) -- push to talk
                if GetGameTimer() >= nextScan then
                    hidden, nextScan = pedsNear(s), GetGameTimer() + HIDE_SCAN_MS
                end
                for _, other in ipairs(hidden) do
                    if DoesEntityExist(other) then
                        SetEntityLocallyInvisible(other)
                        SetEntityNoCollisionEntity(s.ped, other, true)
                    end
                end
            end
            Wait(0)
        end
    end
end)

local function serving(s)
    local at = s.shop.clerk.pos
    return exports.pd_robbery:servingAt(vec3(at.x, at.y, at.z + 1.0), 4.0)
end

-- The clerk stopped serving (somebody robs the shop): the visit ends, and only then the player is told, or the
-- message goes to the menu that is closing.
CreateThread(function()
    while true do
        Wait(500)
        local s = session
        if s and s.menu and GetResourceState('pd_robbery') == 'started' and not serving(s) and session == s then
            finish('abort')
            Guns.notify('There is nobody to serve you.', 'error')
        end
    end
end)

AddEventHandler('pd_core:client:localPlayerDied', function() finish('abort') end)
RegisterNetEvent('qbx_core:client:playerLoggedOut', function() finish('abort') end)
AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then finish('stop') end
end)

-- Dev/testing: start browsing without pressing E (the server still checks you are at the wall).
AddEventHandler('pd_guns:client:devEnter', function(shopId, locateIndex)
    local shop = Guns.shops[shopId]
    local locate = shop and shop.locates[locateIndex or 0]
    if locate then CreateThread(function() Guns.enter(shop, locate) end) end
end)
AddEventHandler('pd_guns:client:devLeave', function() CreateThread(Guns.leave) end)
exports('devShop', function(id) return Guns.shops[id] end)
exports('devState', function()
    if not session then return { inSession = false, notice = lastNotice } end
    return { inSession = true, shop = session.shop.id, locate = session.locate.index, menu = session.menu == true, notice = lastNotice }
end)
