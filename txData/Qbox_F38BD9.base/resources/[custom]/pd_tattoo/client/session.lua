-- Browsing, as GTA Online's parlour does it: a copy of the player (a local clone nobody else sees) stands
-- at their browse spot stripped to underwear, and every tattoo is tried on the clone. The player's own ped
-- stays where it stood, frozen, clothed for everyone else and hidden from this player's camera. The C# side
-- (client/bridge.lua opens it) has the menu and the camera. A clean exit on leaving, death, logout or
-- resource stop.

local session -- { shop, ped, data, clone, menu, busy, armWant, armShown, armClip, armHold }
local entering = false

local FADE_MS = 250
local HIDE_OTHERS_RANGE = 6.0 -- peds this close to the browse spot are hidden (locally) so nobody stands in the shot
local HIDE_SCAN_MS = 500
local CLONE_READY_MS = 5000   -- their wait for the clone's head blend
local ARM_DICT = 'misstattoo_parlour@shop_ig_4bplayer'

-- Their PREPARE_PLAYER_FOR_TATTOO for the two freemode bodies: component, drawable, texture.
-- Top, arms and under-layer bare; no accessory, decal, gloves or mask; their shoes and underwear.
local UNDRESSED = {
    m = { { 11, 15, 0 }, { 3, 15, 0 }, { 8, 15, 0 }, { 9, 0, 0 }, { 10, 0, 0 }, { 5, 0, 0 }, { 6, 5, 0 }, { 4, 14, 0 }, { 7, 0, 0 }, { 1, 0, 0 } },
    f = { { 11, 15, 0 }, { 3, 15, 0 }, { 8, 15, 0 }, { 9, 0, 0 }, { 10, 0, 0 }, { 5, 0, 0 }, { 4, 15, 0 }, { 6, 5, 0 }, { 7, 0, 0 }, { 1, 0, 0 } },
}

function Tattoo.inSession() return session ~= nil end
function Tattoo.session() return session end

local lastNotice -- the last thing the player was told (dev tooling reads it: screenshots don't show notifications)

function Tattoo.notify(text, kind)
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

--- The clone at their browse spot, undressed as theirs. Nil if it couldn't be made.
local function makeClone(shop, ped, sex)
    local clone = ClonePed(ped, false, false, false)
    if not clone or clone == 0 then return nil end
    local at = shop.browse
    SetEntityCoordsNoOffset(clone, at.x, at.y, at.z, false, false, false)
    SetEntityHeading(clone, at.w)
    SetEntityCollision(clone, false, false)
    FreezeEntityPosition(clone, true)
    SetEntityInvincible(clone, true)
    SetBlockingOfNonTemporaryEvents(clone, true)
    SetPedCanRagdoll(clone, false)
    ClearPedBloodDamage(clone)
    ResetPedVisibleDamage(clone)
    for _, c in ipairs(UNDRESSED[sex] or UNDRESSED.m) do SetPedComponentVariation(clone, c[1], c[2], c[3], 0) end
    ClearAllPedProps(clone)
    -- no mask on the clone: its real head, not the small one a mask puts on the player (pd_clothing)
    if GetResourceState('pd_clothing') == 'started' then exports.pd_clothing:dressHead(clone) end
    local deadline = GetGameTimer() + CLONE_READY_MS
    while GetGameTimer() < deadline and not (HasPedHeadBlendFinished(clone) and HaveAllStreamingRequestsCompleted(clone)) do
        Wait(0)
    end
    return clone
end

--- Ends the session. `how` = 'leave' (normal), 'abort' (death/logout: the other system owns the ped),
--- 'stop' (resource stopping: nothing may Wait).
local function finish(how)
    local s = session
    if not s then return end
    session = nil

    if s.menu then Tattoo.menuClose(how) end -- synchronous: the camera goes right here
    RenderScriptCams(false, false, 0, true, false)
    if s.clone and DoesEntityExist(s.clone) then DeleteEntity(s.clone) end
    setFrozen(s.ped, false)
    TriggerServerEvent('pd_tattoo:server:exit')
    Tattoo.artistBrowsing(nil)
    Tattoo.doneWithText()
    if how == 'stop' then
        DoScreenFadeIn(0)
        return
    end
    Tattoo.refresh() -- the real ped wears what was bought
    DoScreenFadeIn(FADE_MS)
end

local function canEnter()
    local ped = cache.ped
    if IsPedInAnyVehicle(ped, false) then return false, 'Get out of the vehicle first.' end
    if IsEntityDead(ped) then return false, 'You are dead.' end
    if GetPlayerWantedLevel(PlayerId()) > 0 then return false, Tattoo.text('SHOP_COPS') or 'Lose the Cops.', 'cops' end
    return true
end

function Tattoo.enter(shop)
    if session or entering then return end
    local ok, reason, why = canEnter()
    local data
    if ok then
        entering = true
        ok, data, why = lib.callback.await('pd_tattoo:enter', false, shop.id)
        entering = false
        if not ok then reason = data or 'You cannot shop right now.' end
    end
    if not ok then
        if why == 'cops' then Tattoo.artistSay(shop, 'SHOP_NO_COPS') end
        return Tattoo.notify(reason, 'error')
    end

    local ped = cache.ped
    session = { shop = shop, ped = ped, data = data, armWant = '-', armShown = '-' }
    local s = session
    Tattoo.wantText()
    fadeOut()
    if session ~= s then return end -- ended while fading (death, logout)
    SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
    setFrozen(ped, true)
    ClearPedTasksImmediately(ped)
    RequestAnimDict(ARM_DICT)

    s.clone = makeClone(shop, ped, data.sex)
    if session ~= s then
        if s.clone and DoesEntityExist(s.clone) then DeleteEntity(s.clone) end
        return
    end
    if not s.clone then
        Tattoo.notify('The parlour could not be opened.', 'error')
        s.busy = true
        return finish('leave')
    end
    Tattoo.dress(s.clone, data.state.worn)

    local opened, whyNot = Tattoo.menuOpen(s)
    if session ~= s then
        if opened then Tattoo.menuClose('abort') end
        return
    end
    if not opened then
        Tattoo.notify(whyNot, 'error')
        s.busy = true
        return finish('leave')
    end
    s.menu = true
    Tattoo.artistBrowsing(shop)
    DoScreenFadeIn(FADE_MS)
end

function Tattoo.leave()
    if not session or session.busy then return end
    session.busy = true
    fadeOut()
    finish('leave')
end

--- What the clone shows: these tattoos, and their arm pose ('left', 'right' or '-').
function Tattoo.show(keys, arm)
    local s = session
    if not s or not s.clone then return end
    Tattoo.dress(s.clone, keys)
    s.armWant = arm or '-'
end

-- Their UPDATE_TATTOO_BROWSE_ANIM: an arm tattoo on the wrist, inner forearm or bicep has the clone hold
-- that arm out (intro, then the held pose); going back to none plays the outro.
local function updateArm(s)
    local clone = s.clone
    if not HasAnimDictLoaded(ARM_DICT) then return end
    if s.armWant ~= s.armShown then
        local clip
        if s.armWant == '-' then
            clip = s.armShown == 'left' and 'LEFT_ARM_OUTRO' or 'RIGHT_ARM_OUTRO'
            s.armHold = false
        else
            clip = s.armWant:upper() .. '_ARM_INTRO'
            s.armHold = s.armWant:upper() .. '_ARM_BASE'
        end
        TaskPlayAnim(clone, ARM_DICT, clip, 1.0, -1.0, -1, 2, 0.0, false, false, false) -- hold the last frame
        s.armShown, s.armClip = s.armWant, clip
    elseif s.armHold ~= nil and s.armClip and IsEntityPlayingAnim(clone, ARM_DICT, s.armClip, 3)
        and GetEntityAnimCurrentTime(clone, ARM_DICT, s.armClip) >= 0.95 then
        if s.armHold then
            TaskPlayAnim(clone, ARM_DICT, s.armHold, 8.0, -8.0, -1, 1, 0.0, false, false, false) -- loop
            s.armClip = s.armHold
        else
            ClearPedTasks(clone)
            s.armClip = nil
        end
        s.armHold = nil
    end
end

-- Peds standing by the browse spot (players and passers-by), rescanned twice a second. The artist stays.
local function pedsNear(s)
    local list = {}
    local artist = Tattoo.artistPed()
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= s.ped and ped ~= s.clone and ped ~= artist and #(GetEntityCoords(ped) - s.shop.browse.xyz) < HIDE_OTHERS_RANGE then
            list[#list + 1] = ped
        end
    end
    return list
end

-- While browsing: the player's own ped and anyone by the spot are hidden (locally only, so nobody can use
-- it to turn invisible), the HUD is out of the way, and the session ends if the ped dies or is replaced.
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
                if s.clone and DoesEntityExist(s.clone) then updateArm(s) end
            end
            Wait(0)
        end
    end
end)

local function serving(s)
    local at = s.shop.artist.pos
    return exports.pd_robbery:servingAt(vec3(at.x, at.y, at.z + 1.0), 4.0)
end

-- The artist stopped serving (somebody robs the shop): the visit ends, and only then the player is told, or the
-- message goes to the menu that is closing.
CreateThread(function()
    while true do
        Wait(500)
        local s = session
        if s and s.menu and GetResourceState('pd_robbery') == 'started' and not serving(s) and session == s then
            finish('abort')
            Tattoo.notify('There is nobody to serve you.', 'error')
        end
    end
end)

AddEventHandler('pd_core:client:localPlayerDied', function() finish('abort') end)
RegisterNetEvent('qbx_core:client:playerLoggedOut', function() finish('abort') end)
AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then finish('stop') end
end)

-- Dev/testing: start browsing without pressing E (the server still checks you are by the chair).
AddEventHandler('pd_tattoo:client:devEnter', function(shopId)
    local shop = Tattoo.shops[shopId]
    if shop then CreateThread(function() Tattoo.enter(shop) end) end
end)
AddEventHandler('pd_tattoo:client:devLeave', function() CreateThread(Tattoo.leave) end)
exports('devShop', function(id) return Tattoo.shops[id] end)
-- Dev/testing: a tattoo by its text label and body (m/f).
exports('devTattoo', function(label, sex)
    for _, t in pairs(Tattoo.tattoos) do
        if t.label == label and t.sex == sex then return t end
    end
    return nil
end)
exports('devState', function()
    if not session then return { inSession = false, notice = lastNotice } end
    return { inSession = true, shop = session.shop.id, menu = session.menu == true, clone = session.clone,
             arm = session.armShown, armClip = session.armClip, notice = lastNotice }
end)
