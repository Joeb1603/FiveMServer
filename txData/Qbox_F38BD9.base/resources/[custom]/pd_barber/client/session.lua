-- A visit to the chair, as GTA Online's barber does it: the player sits down (client/chair.lua), a local clone
-- nobody else sees sits with them and wears every preview, and the player's own ped is hidden from this
-- player's camera while staying in the chair for everyone else. Hat, glasses and mask come off both when
-- you sit down (their MP code takes them off the player too) and go back on when you leave, the hat only if
-- it fits over the new hair (their RESTORE_HEAD_PROP with DO_HAT_AND_HAIR_CHECK_MP; pd_clothing's table).
-- The C# side (client/bridge.lua opens it) has the menu, the colour bar and the browse camera. A clean exit
-- on leaving, death, logout, the barber no longer serving, or resource stop.

local session -- { shop, ped, data, clone, look, stripped, menu, busy, cutting, ... }
local entering = false

local FADE_MS = 250
local HIDE_OTHERS_RANGE = 6.0 -- peds this close to the chair are hidden (locally) so nobody stands in the shot
local HIDE_SCAN_MS = 500
local SERVE_CHECK_MS = 500
local CLONE_READY_MS = 5000   -- their wait for the clone's head blend

function Barber.inSession() return session ~= nil end
function Barber.session() return session end
exports('inSession', function() return session ~= nil end)

local lastNotice -- the last thing the player was told (dev tooling reads it: screenshots don't show notifications)

function Barber.notify(text, kind)
    lastNotice = ('%s: %s'):format(kind or 'inform', tostring(text))
    PDNotice(session ~= nil, text)
end

local function fadeOut()
    DoScreenFadeOut(FADE_MS)
    while not IsScreenFadedOut() do Wait(0) end
end

--- In the chair: no control, nothing hurts, the inventory is busy. Not frozen: the chair's scenes move the ped.
local function setBusy(ped, busy)
    SetEntityInvincible(ped, busy)
    SetPlayerControl(PlayerId(), not busy, 0)
    LocalPlayer.state:set('invBusy', busy, true)   -- replicated: the other shops' servers refuse a customer who is busy
end

-- ---- hat, glasses and mask ----------------------------------------------------------------------------

local function strip(ped)
    local out = {
        hat = { GetPedPropIndex(ped, 0), GetPedPropTextureIndex(ped, 0) },
        glasses = { GetPedPropIndex(ped, 1), GetPedPropTextureIndex(ped, 1) },
        mask = { GetPedDrawableVariation(ped, 1), GetPedTextureVariation(ped, 1) },
    }
    ClearPedProp(ped, 0)
    ClearPedProp(ped, 1)
    SetPedComponentVariation(ped, 1, 0, 0, 0)
    return out
end

--- Does the hat they came in with go back on over this hair? (pd_clothing holds their table.)
local function hatFits(s, ped)
    local hat = s.stripped.hat
    if hat[1] < 0 then return true end
    if GetResourceState('pd_clothing') ~= 'started' then return true end
    return exports.pd_clothing:hatFits(s.data.sex, GetPedDrawableVariation(ped, 2), hat[1], hat[2]) and true or false
end

local function unstrip(s, ped)
    local st = s.stripped
    if not st then return end
    if st.hat[1] >= 0 and hatFits(s, ped) then SetPedPropIndex(ped, 0, st.hat[1], st.hat[2], true) end
    if st.glasses[1] >= 0 then SetPedPropIndex(ped, 1, st.glasses[1], st.glasses[2], true) end
    SetPedComponentVariation(ped, 1, st.mask[1], st.mask[2], 0)
end

--- Saves the player's look through illenium, with what they took off in the chair back in it (the hat only if
--- it fits the new hair), so a save mid-visit never loses it.
local function saveLook(s)
    local ped = s.ped
    local appearance = GetResourceState('pd_clothing') == 'started' and exports.pd_clothing:appearance(ped)
        or exports['illenium-appearance']:getPedAppearance(ped)
    local st = s.stripped
    if st and appearance then
        for _, p in ipairs(appearance.props or {}) do
            if p.prop_id == 0 then
                p.drawable, p.texture = -1, -1
                if st.hat[1] >= 0 and hatFits(s, ped) then p.drawable, p.texture = st.hat[1], st.hat[2] end
            elseif p.prop_id == 1 then
                p.drawable, p.texture = st.glasses[1], st.glasses[1] >= 0 and st.glasses[2] or -1
            end
        end
        for _, c in ipairs(appearance.components or {}) do
            if c.component_id == 1 then c.drawable, c.texture = st.mask[1], st.mask[2] end
        end
    end
    TriggerServerEvent('illenium-appearance:server:saveAppearance', appearance)
end

-- ---- the clone ----------------------------------------------------------------------------------------

local function makeClone(shop, ped)
    local clone = ClonePed(ped, false, false, false)
    if not clone or clone == 0 then return nil end
    -- the mask is off: the clone gets the real head, not the small one a mask puts on (pd_clothing)
    if GetResourceState('pd_clothing') == 'started' then exports.pd_clothing:dressHead(clone) end
    local at = shop.anim.pos
    SetEntityCoordsNoOffset(clone, at.x, at.y, at.z, false, false, false)
    SetEntityHeading(clone, shop.anim.rot.z)
    SetEntityCollision(clone, false, false)
    SetEntityInvincible(clone, true)
    SetBlockingOfNonTemporaryEvents(clone, true)
    SetPedCanRagdoll(clone, false)
    ClearPedBloodDamage(clone)
    ResetPedVisibleDamage(clone)
    local deadline = GetGameTimer() + CLONE_READY_MS
    while GetGameTimer() < deadline and not (HasPedHeadBlendFinished(clone) and HaveAllStreamingRequestsCompleted(clone)) do
        Wait(0)
    end
    return clone
end

-- ---- ending -------------------------------------------------------------------------------------------

--- Ends the session. `how` = 'leave' (after their exit), 'abort' (death/logout/the barber stopped serving:
--- no animation), 'stop' (resource stopping: nothing may Wait).
local function finish(how)
    local s = session
    if not s then return end
    session = nil

    if s.menu then Barber.menuClose(how) end -- synchronous: the browse camera goes right here
    Barber.chairCleanup(s)
    RenderScriptCams(false, false, 0, true, false)
    if s.clone and DoesEntityExist(s.clone) then DeleteEntity(s.clone) end
    if how ~= 'abort' or not IsEntityDead(s.ped) then ClearPedTasksImmediately(s.ped) end
    unstrip(s, s.ped)
    if s.changed and how ~= 'stop' then saveLook(s) end
    setBusy(s.ped, false)
    TriggerServerEvent('pd_barber:server:exit')
    Barber.doneWithText()
    if how ~= 'abort' then
        Barber.keeperSay(s.shop, 'SHOP_GOODBYE')
        local ped = Barber.keeperPed()
        if ped and Barber.keeperShared() then exports.pd_robbery:clerkText(ped, 'bye') end
    end
    if s.stripped and s.stripped.hat[1] >= 0 and not hatFits(s, s.ped) and how ~= 'stop' then
        Barber.notify('Your hat does not go over this hairstyle, so you left it off.')
    end
    if how == 'stop' then
        DoScreenFadeIn(0)
        return
    end
    Barber.redecorate(s.ped)
    DoScreenFadeIn(FADE_MS)
end

local function canEnter()
    local ped = cache.ped
    if IsPedInAnyVehicle(ped, false) then return false, 'Get out of the vehicle first.' end
    if IsEntityDead(ped) then return false, 'You are dead.' end
    if GetPlayerWantedLevel(PlayerId()) > 0 then return false, Barber.text('SHOP_COPS') or 'Lose the Cops.', 'cops' end
    return true
end

function Barber.enter(shop)
    if session or entering then return end
    local ok, reason, why = canEnter()
    local data
    if ok then
        entering = true
        ok, data, why = lib.callback.await('pd_barber:enter', false, shop.id)
        entering = false
        if not ok then reason = data or 'You cannot shop right now.' end
    end
    if not ok then
        if why == 'cops' then Barber.keeperSay(shop, 'SHOP_NO_COPS') end
        return Barber.notify(reason, 'error')
    end

    local ped = cache.ped
    session = { shop = shop, ped = ped, data = data }
    local s = session
    Barber.wantText()
    fadeOut()
    if session ~= s then return end -- ended while fading (death, logout)
    SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
    setBusy(ped, true)
    ClearPedTasksImmediately(ped)
    s.stripped = strip(ped)
    s.look = Barber.readLook(ped)

    s.clone = makeClone(shop, ped)
    if session ~= s then
        if s.clone and DoesEntityExist(s.clone) then DeleteEntity(s.clone) end
        return
    end
    if not s.clone then
        Barber.notify('The barber could not seat you.', 'error')
        s.busy = true
        return finish('abort')
    end
    Barber.redecorate(s.clone)

    if not Barber.chairEnter(s) then
        if session == s then
            Barber.notify('The barber could not seat you.', 'error')
            finish('abort')
        end
        return
    end
    if session ~= s then return end

    local opened, whyNot = Barber.menuOpen(s)
    if session ~= s then
        if opened then Barber.menuClose('abort') end
        return
    end
    if not opened then
        Barber.notify(whyNot, 'error')
        s.busy = true
        return finish('abort')
    end
    s.menu = true
    SetTimeout(100, function()
        if session == s then Barber.keeperSay(shop, 'SHOP_HAIR_WHAT_WANT') end
    end)
end

function Barber.leave()
    local s = session
    if not s or s.busy then return end
    s.busy = true
    if s.menu then
        Barber.menuClose('leave')
        s.menu = false
    end
    Barber.restore(s.clone, s.look)
    Barber.chairExit(s)
    if session ~= s then return end
    fadeOut()
    finish('leave')
end

-- ---- previews and purchases (from the menu, through client/bridge.lua) --------------------------------

--- What the clone shows: the player's look with this row on it (option < 0: the look as it is).
function Barber.show(menu, option, tint1, tint2, opacity)
    local s = session
    if not s or not s.clone or s.cutting then return end
    local clone = s.clone
    Barber.restore(clone, s.look)
    local row = option and option >= 0 and Barber.row(s.data.sex, menu, option)
    if row then Barber.apply(clone, row, tint1, tint2, opacity, s.look) end
    if s.data.sex == 'm' then
        local bare = menu == 'HME_NGMP_CHEST'
        if bare ~= (s.chestBare == true) then
            Barber.chestBare(clone, bare, s.ped)
            s.chestBare = bare
        end
    end
    local hair = GetPedDrawableVariation(clone, 2) .. ':' .. GetPedTextureVariation(clone, 2)
    if hair ~= s.cloneHair then
        s.cloneHair = hair
        Barber.redecorate(clone)
    end
end

--- A paid purchase: their cut plays, and at its 0.4 the item goes on the player and the clone and the look is
--- saved. Returns once the cut is over (false if the session ended on the way).
function Barber.cut(menu, row, tint1, tint2, opacity)
    local s = session
    if not s then return false end
    s.cutting = true
    local ok = Barber.chairCut(s, menu, function()
        Barber.apply(s.ped, row, tint1, tint2, opacity, s.look)
        if s.clone and DoesEntityExist(s.clone) then Barber.apply(s.clone, row, tint1, tint2, opacity, s.look) end
        if row.kind == 'hair' then
            Barber.redecorate(s.ped)
            if s.clone then Barber.redecorate(s.clone) end
            s.cloneHair = nil
        end
        s.look = Barber.readLook(s.ped)
        s.changed = true
        saveLook(s)
    end)
    s.cutting = false
    return ok
end

--- A purchase whose answer came after the visit had ended (it was lost for a while, or a hold-up): it is paid for,
--- so it goes on the player and is saved.
function Barber.late(s, row, tint1, tint2, opacity)
    local ped = cache.ped
    Barber.apply(ped, row, tint1, tint2, opacity, Barber.readLook(ped))
    if row.kind == 'hair' then Barber.redecorate(ped) end
    saveLook({ ped = ped, data = s.data })
end

-- ---- every frame --------------------------------------------------------------------------------------

-- Peds standing by the chair (players and passers-by), rescanned twice a second. The barber stays.
local function pedsNear(s)
    local list = {}
    local keeper = Barber.keeperPed()
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= s.ped and ped ~= s.clone and ped ~= keeper and #(GetEntityCoords(ped) - s.shop.anim.pos) < HIDE_OTHERS_RANGE then
            list[#list + 1] = ped
        end
    end
    return list
end

local function keeperServing(s)
    if GetResourceState('pd_robbery') ~= 'started' then return true end
    local at = s.shop.keeper.pos
    return exports.pd_robbery:servingAt(vec3(at.x, at.y, at.z + 1.0), 4.0) and true or false
end

-- While seated: the player's own ped and anyone by the chair are hidden (locally only, so nobody can use it to
-- turn invisible), the HUD is out of the way, and the session ends if the ped dies or is replaced, or the barber
-- stops serving (a hold-up).
CreateThread(function()
    local hidden, nextScan, nextServe = {}, 0, 0
    while true do
        local s = session
        if not s then
            Wait(250)
        else
            if IsEntityDead(s.ped) or PlayerPedId() ~= s.ped then
                finish('abort')
            else
                HideHudAndRadarThisFrame()
                if s.clone then SetEntityLocallyInvisible(s.ped) end
                if not s.menu then
                    DisableAllControlActions(0) -- sitting down, cutting, getting up; once open, the menu handles controls
                end
                DisableControlAction(0, 199, true) -- pause menu (P)
                DisableControlAction(0, 200, true) -- pause menu (Esc): Esc/Backspace go back in the menu
                EnableControlAction(0, 249, true) -- push to talk
                local now = GetGameTimer()
                if now >= nextScan then
                    hidden, nextScan = pedsNear(s), now + HIDE_SCAN_MS
                end
                for _, other in ipairs(hidden) do
                    if DoesEntityExist(other) then SetEntityLocallyInvisible(other) end
                end
                if now >= nextServe then
                    nextServe = now + SERVE_CHECK_MS
                    if not keeperServing(s) then
                        finish('abort')
                        Barber.notify('There is nobody to serve you.', 'error')   -- after: the menu it would go to is closing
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

-- Dev/testing: sit down without pressing E (the server still checks you are by the chair).
AddEventHandler('pd_barber:client:devEnter', function(shopId)
    local shop = Barber.shops[shopId]
    if shop then CreateThread(function() Barber.enter(shop) end) end
end)
AddEventHandler('pd_barber:client:devLeave', function() CreateThread(Barber.leave) end)
exports('devShop', function(id) return Barber.shops[id] end)
exports('devState', function()
    if not session then return { inSession = false, notice = lastNotice } end
    local s = session
    return { inSession = true, shop = s.shop.id, menu = s.menu == true, clone = s.clone, cutting = s.cutting == true,
             busy = s.busy == true, stripped = s.stripped, look = s.look,
             keeper = { ped = Barber.keeperPed(), shared = Barber.keeperShared(), mine = Barber.keeperMine() },
             scenes = { player = s.playerScene, keeper = s.keeperScene, keeperLocal = s.keeperLocal },
             animCam = s.animCam, notice = lastNotice }
end)
