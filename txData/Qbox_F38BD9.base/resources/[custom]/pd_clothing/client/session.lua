-- Entering and leaving a shop: fade, move to the changing spot, freeze, and a clean exit on leave,
-- death, logout or resource stop. The menu and its camera are C# (client/bridge.lua opens them).

local session -- { shop, spot (vec4), ped, data, returnTo (vec4), menu, dirty, busy }

local FADE_MS = 400
local HIDE_OTHERS_RANGE = 6.0 -- players and passers-by this close to the changing spot are hidden (locally)
local HIDE_SCAN_MS = 500

function Clothing.inSession() return session ~= nil end

local function notify(text, _kind)
    PDNotice(Clothing.inSession(), text)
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

local function setFrozen(ped, frozen)
    FreezeEntityPosition(ped, frozen)
    SetEntityInvincible(ped, frozen)
    SetPlayerControl(PlayerId(), not frozen, 0)
    LocalPlayer.state:set('invBusy', frozen, true)   -- replicated: the other shops' servers refuse a customer who is busy
end

--- Ends the session. `how` = 'leave' (normal: back to the till, look saved), 'abort' (death/logout:
--- no teleport, the other system owns the ped), 'stop' (resource stopping: nothing may Wait).
local function saveLook(ped)
    local appearance = HeadShrink.appearance(ped)
    TriggerServerEvent('illenium-appearance:server:saveAppearance', appearance)
end

local function finish(how)
    local s = session
    if not s then return end
    session = nil

    if s.menu then Clothing.menuClose(how) end -- synchronous: the menu drops any preview right here
    RenderScriptCams(false, false, 0, true, false)
    setFrozen(s.ped, false)
    TriggerServerEvent('pd_clothing:server:exit')

    if how == 'stop' then
        SetEntityCoordsNoOffset(s.ped, s.returnTo.x, s.returnTo.y, s.returnTo.z, false, false, false)
        DoScreenFadeIn(0)
        return
    end
    -- Bought or changed something: save it, also when the session was cut short (it is paid for).
    if s.dirty and DoesEntityExist(s.ped) then saveLook(s.ped) end
    if how == 'leave' and s.mode ~= 'wardrobe' then placePed(s.ped, s.returnTo) end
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
    local s = session
    fadeOut()
    if session ~= s then return end -- ended while fading (death, logout)
    setFrozen(ped, true)
    ClearPedTasksImmediately(ped)
    placePed(ped, s.spot)
    if session ~= s then return end
    local opened, why = Clothing.menuOpen(s)
    if session ~= s then -- ended while the menu was opening (death, logout)
        if opened then Clothing.menuClose('abort') end
        return
    end
    if not opened then
        notify(why, 'error')
        session.busy = true
        return finish('leave')
    end
    s.menu = true
    DoScreenFadeIn(FADE_MS)
end

--- The apartment wardrobe (pd_property, at the wardrobe of an apartment the player is in): the player stands
--- at their wardrobe spot facing it, the menu shows owned clothes and the saved outfits, nothing is bought.
function Clothing.enterWardrobe(spot)
    if session then return end
    local ok, reason = canEnter()
    if not ok then return notify(reason, 'error') end
    local entered, data = lib.callback.await('pd_clothing:enterWardrobe', false)
    if not entered then return notify(data or 'You cannot change right now.', 'error') end
    local ped = cache.ped
    local here = GetEntityCoords(ped)
    session = {
        shop = { tier = 0, brand = 'Wardrobe', banner = '' }, mode = 'wardrobe', spot = spot, ped = ped, data = data,
        returnTo = vec4(here.x, here.y, here.z, GetEntityHeading(ped)),
    }
    local s = session
    fadeOut()
    if session ~= s then return end
    setFrozen(ped, true)
    ClearPedTasksImmediately(ped)
    placePed(ped, spot)
    if session ~= s then return end
    local opened, why = Clothing.menuOpen(s)
    if session ~= s then
        if opened then Clothing.menuClose('abort') end
        return
    end
    if not opened then
        notify(why, 'error')
        session.busy = true
        return finish('leave')
    end
    s.menu = true
    DoScreenFadeIn(FADE_MS)
end

function Clothing.inWardrobe() return session ~= nil and session.mode == 'wardrobe' end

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

--- The catalogue version the server gave this session (purchases must match it).
function Clothing.sessionVersion()
    return session and session.data.version
end

-- Peds (players and NPCs) standing near the changing spot, rescanned twice a second.
local function pedsNear(s)
    local list = {}
    for _, ped in ipairs(GetGamePool('CPed')) do
        -- the shop's own assistant (pd_robbery's clerk) stays, as in GTA Online: hidden, she vanished from behind
        -- the counter as the menu opened in the shops where she stands within range (about 4 m in the Suburbans
        -- and Ponsonbys)
        if ped ~= s.ped and #(GetEntityCoords(ped) - s.spot.xyz) < HIDE_OTHERS_RANGE and not Entity(ped).state.pdClerk then
            list[#list + 1] = ped
        end
    end
    return list
end

-- While shopping: hide and walk through other peds near the changing spot (local only, so nobody can
-- use it to turn invisible), keep the HUD out of the way, and end the session if the ped dies or is
-- replaced.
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
    return s.mode == 'wardrobe' or exports.pd_robbery:servingAt(s.shop.circle, 15.0)
end

-- The assistant stopped serving (somebody robs the shop): the visit ends, and only then the player is told, or the
-- message goes to the menu that is closing.
CreateThread(function()
    while true do
        Wait(500)
        local s = session
        if s and s.menu and GetResourceState('pd_robbery') == 'started' and not serving(s) and session == s then
            finish('abort')
            notify('There is nobody to serve you.', 'error')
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
