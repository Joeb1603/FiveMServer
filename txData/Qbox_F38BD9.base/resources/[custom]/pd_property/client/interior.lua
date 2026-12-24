-- Going in and being inside, as AM_MP_PROPERTY_EXT hands over to AM_MP_PROPERTY_INT:
--   * a house entry plays the front-door cutscene (scenes.lua), then the player stands at the property's
--     entrance[0].vInPlayerLoc (HANDLE_WARP_INTO_HOUSE); a garage entry on foot puts them at the garage's
--     vInPlayerLoc;
--   * inside, walking into one of the apartment's exits (house.exits[n].autoExitLoc) opens their exit menu
--     (SETUP_PROPERTY_OPTIONS_MENU, MENU_TYPE_AUTH_ENTRY: "APARTMENT" with "Exit Apartment" and "Enter Garage");
--     in the garage the door to the apartment (garage.autoExitToApart) opens "GARAGE";
--   * "Exit Apartment" walks out of the building's front door (the exit cutscene); "Enter Garage" goes down.
-- The server moves the player between routing buckets (server/main.lua, instances.lua).

local REASON_HELP = {
    WANTED = 'CUST_APT_WH',
}

local function placeInside(property, part)
    local p = Prop.prop(property)
    if part == 'garage' then
        Prop.warp(Prop.vec(p.garage.vinplayerloc), p.garage.finplayerheading)
    else
        local e0 = p.entrance and p.entrance['0']
        Prop.extraIpls(property, Prop.vec(e0.vinplayerloc))
        Prop.warp(Prop.vec(e0.vinplayerloc), e0.finplayerheading)
    end
    SetGameplayCamRelativeHeading(0.0)
    SetGameplayCamRelativePitch(0.0, 1.0)
end

--- pd_property:arrive: into the instance. When the visit ended while the server answered: a player who died is
--- taken out of it again; one the server threw out is still walked out of the door (`kicked`, which waits for this).
local function arrive(visit, property)
    local a = lib.callback.await('pd_property:arrive', false)
    if a and a.ok then
        if Prop.me.visit ~= visit and Prop.me.over ~= 'kicked' then
            TriggerServerEvent('pd_property:server:died')
        else
            Prop.me.property = a.property or property
        end
    end
    return a
end

--- Go into your own property (property, their entrance index, 'house' | 'garage'). how = 'bought': just
--- bought at the sign, warped in under a fade (their HANDLE_WARP_INTO_HOUSE), no door scene.
local function enter(property, entrance, part, how)
    -- Only from the street: an entry, exit or menu already running ('busy') refuses a second one. Until
    -- 2026-12-05 'busy' was let through, and an entry started over a running one left a clone of the player
    -- standing at the door (Joe, 2026-12-04, while a dev entry ran on his client).
    if Prop.me.stage ~= 'outside' then return end
    Prop.me.stage = 'busy'
    local visit = Prop.me.visit
    Prop.clearHelp()
    Block.starting()
    local r = lib.callback.await('pd_property:enter', false, property, entrance, part, Prop.version)
    if Prop.me.visit ~= visit then return end
    if not r or not r.ok then
        local label = r and REASON_HELP[r.reason]
        if label then Prop.help(part == 'garage' and 'CUST_GAR_WH' or label) end
        Prop.me.interiorStarting = nil
        Prop.me.stage = 'outside'
        Prop.me.buzzerCooldown = GetGameTimer() + 2000
        Prop.me.buzzerHeld = true
        return
    end
    part = r.part
    if part == 'house' and how ~= 'bought' then
        Scenes.walkIn(property, entrance)
    else
        Prop.control(false)
        Prop.fadeOut(500)
        -- Their HANDLE_WARP_INTO_GARAGE: the garage door's sound as the screen goes (not the high-end ones).
        if part == 'garage' and how ~= 'bought' then Sounds.garageDoor(true, property) end
    end
    if Prop.me.visit ~= visit then return end
    local a = arrive(visit, property)
    if Prop.me.visit ~= visit then return end
    if not a or not a.ok then
        Prop.me.interiorStarting = nil
        Scenes.cleanup()
        Prop.fadeIn(500)
        Prop.me.stage = 'outside'
        return
    end
    Prop.me.part, Prop.me.entrance = a.part, entrance
    placeInside(property, a.part)
    if Prop.me.visit ~= visit then return end
    Block.run(property)          -- their interior script starting: BLOCK_SCENARIOS_FOR_INTERIOR
    -- Ours: the garage's cars are all there with their damage on before the screen opens.
    if a.part == 'garage' then Prop.waitGarageDressed() end
    if Prop.me.visit ~= visit then return end
    Scenes.cleanup()
    -- Their arrival inside (TRAN_ANIM_WALK_INTO_PROPERTY, or into the garage); none when just bought (their
    -- HANDLE_WARP_INTO_HOUSE warps under the fade).
    -- Ours (Joe, 2026-11-17): in from the street on foot you come through the garage's big door, so the
    -- 10-car garage's walk out of the lift is left out; their vInPlayerLoc already stands inside that door.
    local fromStreetToLift = a.part == 'garage' and (Prop.garageSize(property) or 0) >= 10
    local played = how ~= 'bought' and not fromStreetToLift and Trans.arrive(property, a.part)
    if Prop.me.visit ~= visit then return end
    Prop.me.stage = 'inside'
    Prop.me.exitCooldown = GetGameTimer() + 2000
    if not played then
        Wait(250)
        if Prop.me.visit == visit then Prop.fadeIn(500) end
    end
end
function Prop.enter(...) return Prop.run(enter, ...) end

--- An accepted invite (client/invites.lua): taken in as a guest under a fade (Online warps from the job list).
local function enterAsGuest(key)
    if Prop.me.stage ~= 'outside' then return false end
    Prop.me.stage = 'busy'
    local visit = Prop.me.visit
    Prop.clearHelp()
    local r = lib.callback.await('pd_property:acceptInvite', false, key)
    if Prop.me.visit ~= visit then return false end
    if not r or not r.ok then
        Prop.me.stage = 'outside'
        return false, r and r.reason
    end
    Prop.control(false)
    Prop.fadeOut(500)
    if Prop.me.visit ~= visit then return false end
    Block.starting()
    local a = arrive(visit, r.property)
    if Prop.me.visit ~= visit then return false end
    if not a or not a.ok then
        Prop.me.interiorStarting = nil
        Prop.control(true)
        Prop.fadeIn(500)
        Prop.me.stage = 'outside'
        return false, a and a.reason
    end
    Prop.me.property, Prop.me.part, Prop.me.entrance = a.property, a.part, 0
    placeInside(a.property, a.part)
    if Prop.me.visit ~= visit then return false end
    Block.run(a.property)
    if a.part == 'garage' then Prop.waitGarageDressed() end
    if Prop.me.visit ~= visit then return true end
    Prop.me.stage = 'inside'
    Prop.me.exitCooldown = GetGameTimer() + 2000
    Wait(250)
    if Prop.me.visit ~= visit then return true end
    Prop.control(true)
    Prop.fadeIn(500)
    return true
end
function Prop.enterAsGuest(...) return Prop.run(enterAsGuest, ...) end

--- Out to the street through the front door (their exit menu's "Exit Apartment").
local function exitToStreet(viaGarageDoor)
    local property, visit = Prop.me.property, Prop.me.visit
    Prop.me.stage = 'busy'
    Prop.control(false)
    -- Their TRAN_ANIM_APT_TO_WORLD: out through the apartment's front door (none from the garage: their
    -- GARAGE_TO_WORLD is never started).
    if not viaGarageDoor and Prop.me.part == 'house' then Trans.leave(property, 'house', 'world') end
    if Prop.me.visit ~= visit then return end
    Prop.fadeOut(500)
    if Prop.me.visit ~= visit then return end
    local r = lib.callback.await('pd_property:leave', false)
    if Prop.me.visit ~= visit then return end
    -- 'OUTSIDE': the server already has them out (the instance closed): out they go.
    if not r or not r.ok and r.reason ~= 'OUTSIDE' then Scenes.cleanup() Prop.fadeIn(500) Prop.control(true) Prop.me.stage = 'inside' return end
    Prop.me.stage = 'busy'
    Sounds.exitStart()
    if viaGarageDoor or Prop.isGarageOnly(property) then
        Sounds.garageDoor(false)     -- their PLAY_EXITING_GARAGE_SOUND (an exit by the garage)
        local g = Prop.prop(property).garage
        Prop.warp(Prop.vec(g.vexitplayerpos), g.fexitplayerheading, true)
        if Prop.me.visit ~= visit then Sounds.exitDone() return end
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
        Scenes.cleanup()
        Prop.fadeIn(500)
    else
        Scenes.walkOut(property, 0)
    end
    if Prop.me.visit ~= visit then Sounds.exitDone() return end
    Prop.me.stage = 'outside'
    Prop.me.property, Prop.me.part = nil, nil
    Prop.me.buzzerCooldown = GetGameTimer() + 2000
    Prop.me.buzzerHeld = true
    Sounds.exitDone()
end

--- Between the apartment and its garage.
local function moveTo(part)
    local property, visit = Prop.me.property, Prop.me.visit
    Prop.me.stage = 'busy'
    Prop.control(false)
    -- Their TRAN_ANIM_APT_TO_GARAGE / GARAGE_TO_APT on the way out of this part.
    Trans.leave(property, Prop.me.part, part)
    if Prop.me.visit ~= visit then return end
    Prop.fadeOut(500)
    local r = lib.callback.await('pd_property:move', false, part)
    if Prop.me.visit ~= visit then return end
    if r and r.reason == 'OUTSIDE' then exitToStreet(Prop.isGarageOnly(property)) return end      -- the server has them out
    local played = false
    if r and r.ok then
        local p = Prop.prop(property)
        if part == 'garage' then
            Prop.warp(Prop.vec(p.garage.vfromhouseplayerloc), p.garage.ffromhouseplayerheading)
        else
            placeInside(property, 'house')
        end
        if Prop.me.visit ~= visit then return end
        Prop.me.part = part
        if part == 'garage' then Prop.waitGarageDressed() end
        if Prop.me.visit ~= visit then return end
        Scenes.cleanup()
        -- And their arrival in the other part (bTransitionedWithinInterior): the front door, the lift or the
        -- garage door.
        played = Trans.arrive(property, part)
    else
        Scenes.cleanup()
    end
    if Prop.me.visit ~= visit then return end
    Prop.me.stage = 'inside'
    Prop.me.exitCooldown = GetGameTimer() + 2000
    if not played then
        Wait(250)
        if Prop.me.visit == visit then Prop.fadeIn(500) end
    end
end

-- ---- their exit menu ---------------------------------------------------------------------------------

local function exitMenu()
    Prop.me.stage = 'busy'
    local property, part = Prop.me.property, Prop.me.part
    local rows, actions = {}, {}
    local hasHouse = not Prop.isGarageOnly(property)
    local title
    if part == 'garage' then
        title = GetLabelText('MP_PROP_GEN2b')
        if hasHouse then
            -- Ours: their row here reads "Exit Apartment" (MP_PROP_MENU2d), which says the opposite of where it goes.
            rows[#rows + 1] = { text = 'Enter Apartment' }
            actions[#actions + 1] = function() Prop.run(moveTo, 'house') end
        end
        rows[#rows + 1] = { text = GetLabelText('MP_PROP_GEN2b') == 'GARAGE' and 'Exit Garage' or GetLabelText('MP_PROP_GEN2b') }
        actions[#actions + 1] = function() Prop.run(exitToStreet, true) end
    else
        title = GetLabelText('MP_PROP_GEN2a')
        rows[#rows + 1] = { text = GetLabelText('MP_PROP_MENU2d') }
        actions[#actions + 1] = function() Prop.run(exitToStreet, false) end
        -- Their row only for a property with a garage of its own, and not the stilt houses.
        if not Prop.isStilt(property) then
            rows[#rows + 1] = { text = GetLabelText('MP_PROP_GOGAR') }
            actions[#actions + 1] = function() Prop.run(moveTo, 'garage') end
        end
    end
    -- Whoever is at the buzzer is answered here, at the door (client/buzzer.lua).
    local answers = Buzzer.rows()
    for i, a in ipairs(answers) do
        table.insert(rows, i, { text = a.text })
        table.insert(actions, i, function()
            a.answer()
            Prop.me.stage = 'inside'
            Prop.me.exitCooldown = GetGameTimer() + 2000
        end)
    end
    Menu.open('exit', title, rows, {
        select = function(i) Menu.close() actions[i]() end,
        back = function()
            Menu.close()
            Prop.me.stage = 'inside'
            Prop.me.exitCooldown = GetGameTimer() + 2000
        end,
    })
    Menu.closeWhenAway(1.5)
end

local function inLocate(l, tolerance)
    if not l or Prop.isZero(l.vpos1) then return false end
    local ped = PlayerPedId()
    local a, b = Prop.vec(l.vpos1), Prop.vec(l.vpos2)
    if not IsEntityInAngledArea(ped, a.x, a.y, a.z, b.x, b.y, b.z, (l.fwidth or 1) + 0.0, false, true, 0) then return false end
    return tolerance == nil or Prop.headingOk(GetEntityHeading(ped), l.fenterheading or 0, tolerance)
end

AddTextEntry('PD_GAR_WALKOUT', 'Press ~INPUT_CONTEXT~ to leave through the garage door.')

-- Their CREATE_PROPERTY_EXTERIOR_MODEL_HIDE: the clutter on the ledges outside the windows, hidden while
-- inside (feedback 2026-11-17: Eclipse Towers' view showed the building's ledge). Building 1's high-end
-- apartments lose the roof vents and air-con units within 50 m of their point; two stilt houses one prop each
-- (73's and 74's are commented out in theirs).
local EXTERIOR_HIDES = {
    building1 = { pos = vector3(-782.660889, 329.140015, 108.125153), radius = 50.0,
                  models = { 'prop_roofvent_01a', 'prop_roofvent_03a', 'prop_aircon_m_02', 'prop_aircon_m_10' } },
    [77] = { pos = vector3(118.0516, 537.2405, 181.7310), radius = 5.0, models = { 'prop_wall_light_04a' } },
    [75] = { pos = vector3(-763.4967, 623.8115, 147.5057), radius = 5.0, models = { 'prop_aircon_m_03' } },
}
local hidden

local function exteriorHidesFor(property)
    if Prop.sizeType(property) ~= Prop.PROP_SIZE_TYPE_LARGE_APT then return nil end
    if Prop.building(property) == 1 then return EXTERIOR_HIDES.building1 end
    return EXTERIOR_HIDES[property]
end

CreateThread(function()
    while true do
        local property = (Prop.me.stage == 'inside' or Prop.me.stage == 'busy') and Prop.me.property or nil
        local want = property and exteriorHidesFor(property)
        if want ~= hidden then
            if hidden then
                for _, m in ipairs(hidden.models) do RemoveModelHide(hidden.pos.x, hidden.pos.y, hidden.pos.z, hidden.radius, joaat(m), false) end
            end
            if want then
                for _, m in ipairs(want.models) do CreateModelHide(want.pos.x, want.pos.y, want.pos.z, want.radius, joaat(m), true) end
            end
            hidden = want
        end
        Wait(500)
    end
end)

-- Their CULL_MODEL_NAMES_OF_BUILDING (net_realty_new.sch), called by AM_MP_PROPERTY_INT every frame while the
-- player is in a large apartment through its front door: the building's own exterior models (the tower round
-- the shell, its emissive windows, its LODs) are culled, occlusion is off and decals aren't drawn. Without it the
-- tower showed half-drawn outside the windows: a floating slab of the balcony below with nothing under it
-- (feedback 2026-11-18, Eclipse Towers). Their table per property is recorded by tools/property/rockstar.py
-- (`CULL_MODEL_NAMES_OF_BUILDING`: models, shadow-culled models, occlusion off). Not while walking out (busy).
local SHADOW_CULL = 0x50C375537449F369                      -- ENABLE_SHADOW_CULL_MODEL_THIS_FRAME (not there by name)
CreateThread(function()
    while true do
        local me = Prop.me
        local cull = me.stage == 'inside' and me.part == 'house' and me.property
            and Prop.sizeType(me.property) == Prop.PROP_SIZE_TYPE_LARGE_APT
            and Prop.t('CULL_MODEL_NAMES_OF_BUILDING', me.property)
        if cull then
            SetDisableDecalRenderingThisFrame()
            for _, m in ipairs(cull[1] or {}) do EnableExteriorCullModelThisFrame(type(m) == 'string' and joaat(m) or m) end
            for _, m in ipairs(cull[2] or {}) do Citizen.InvokeNative(SHADOW_CULL, type(m) == 'string' and joaat(m) or m) end
            if cull[3] then DisableOcclusionThisFrame() end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() or not hidden then return end
    for _, m in ipairs(hidden.models) do RemoveModelHide(hidden.pos.x, hidden.pos.y, hidden.pos.z, hidden.radius, joaat(m), false) end
end)

-- No weapon in hand while an apartment activity plays (drinks, bong, bed, shower, a TV seat, a radio), from the
-- walk to it until it is over, and no switching to one meanwhile. Theirs keeps the player unarmed everywhere
-- inside (AM_MP_PROPERTY_INT, "Setting current weapontype to unarmed" every frame); ours, Joe's ask
-- (2026-11-18): a gun may be out in a property, only never during an animation that doesn't use it.
-- The door, lift and garage cutscenes play on a clone, which has no weapon.
local WEAPON_CONTROLS = { 14, 15, 16, 17, 37, 157, 158, 159, 160, 161, 162, 163, 164, 165 }
CreateThread(function()
    local UNARMED = joaat('WEAPON_UNARMED')
    while true do
        if Prop.activityRunning or Prop.restBusy or Prop.tvBusy or Prop.radioBusy or Prop.telescopeBusy then
            local ped = PlayerPedId()
            local _, weapon = GetCurrentPedWeapon(ped, true)
            if weapon ~= UNARMED then SetCurrentPedWeapon(ped, UNARMED, true) end
            for _, c in ipairs(WEAPON_CONTROLS) do DisableControlAction(0, c, true) end
            Wait(0)
        else
            Wait(100)
        end
    end
end)

-- Inside: the exits.
CreateThread(function()
    while true do
        if Prop.me.stage == 'inside' and Prop.me.property and not IsPedInAnyVehicle(PlayerPedId(), false) and (Prop.me.exitCooldown or 0) < GetGameTimer() then
            local p = Prop.prop(Prop.me.property)
            local hit = false
            if Prop.me.part == 'house' then
                for i = 0, 2 do
                    local e = p.house.exits[tostring(i)]
                    if e and inLocate(e.autoexitloc, 90) then hit = true end
                end
            else
                if inLocate(p.garage.autoexittoapart, 90) then hit = true end
                -- On foot, out through the big door the cars use: their bCheckGarageExit (autoExitLoc on foot,
                -- then SET_PLAYER_EXIT through the garage entrance). Theirs walks you out as you step in;
                -- ours asks for E, as the entrances do (Joe, 2026-11-17).
                if not hit and inLocate(p.garage.autoexitloc, nil) then
                    Prop.helpFrame('PD_GAR_WALKOUT')
                    if IsControlJustPressed(0, 51) then Prop.run(exitToStreet, true) end
                end
            end
            if hit then exitMenu() end
            Wait(0)
        else
            Wait(Prop.me.stage == 'inside' and 0 or 250)
        end
    end
end)

AddEventHandler('pd_property:client:devExitMenu', function()
    if Prop.me.stage == 'inside' then exitMenu() end
end)

-- The server closed the instance (the owner left the game, the property was traded in).
RegisterNetEvent('pd_property:client:kicked', function(why)
    if Prop.me.stage ~= 'inside' and Prop.me.stage ~= 'busy' then return end
    -- The seller is 'busy' (client/sell.lua) and gets the sale's own message; a guest is told.
    local guestOfSale = why == 'sold' and Prop.me.stage == 'inside'
    Prop.visitOver('kicked')
    local visit = Prop.me.visit
    Menu.close()
    Prop.me.stage = 'busy'
    Prop.fadeOut(500)
    Prop.waitRuns()                     -- a scene of theirs still running (going in, the shower) stops first
    if Prop.me.visit ~= visit then return end
    local property = Prop.me.property   -- read only now: somebody still on the way in has it since they arrived
    Prop.fadeOut(500)
    Sounds.exitStart()
    if why == 'owner_left' then Prop.help('MP_PROP_PUR_KICK2') end
    if guestOfSale then
        AddTextEntry('PD_SOLD_KICK', 'The owner sold this property.')
        Prop.help('PD_SOLD_KICK')
    end
    if property then Scenes.walkOut(property, 0) end
    if Prop.me.visit ~= visit then Sounds.exitDone() return end
    Scenes.cleanup()
    Prop.fadeIn(500)
    Prop.me.stage = 'outside'
    Prop.me.property, Prop.me.part = nil, nil
    Prop.me.buzzerHeld = true
    Sounds.exitDone()
end)

-- Dying inside: pd_core takes the player to the PD; out of the instance first.
-- Passing out drunk (client/drunk.lua) takes the player out of the instance the same way.
local function leaveOnDeath()
    if Prop.me.stage ~= 'outside' then
        Prop.visitOver('death')
        Menu.close()
        Scenes.cleanup()
        TriggerServerEvent('pd_property:server:died')
        Prop.me.stage = 'outside'
        Prop.me.property, Prop.me.part = nil, nil
    end
end
AddEventHandler('pd_core:client:localPlayerDied', leaveOnDeath)

-- pd_heist took the player out of the instance on the server (a heist starting from the planning board):
-- drop what was up here, with no walk out. pd_mission moves the player next, under a black screen.
RegisterNetEvent('pd_property:client:handOff', function()
    if Prop.me.stage == 'outside' then return end
    Prop.visitOver('handOff')
    Menu.close()
    Scenes.cleanup()
    Prop.me.stage = 'outside'
    Prop.me.property, Prop.me.part = nil, nil
end)
AddEventHandler('pd_property:client:passingOut', leaveOnDeath)

-- The reverse: a heist run launched from here has ended and the server put the player back in the instance
-- (server/main.lua returnFromRun). pd_mission's wall puts them where they stood, under its own fade: this only
-- takes up being inside again (the interior's extra IPLs, the stage the exits and activities go by).
RegisterNetEvent('pd_property:client:returned', function(property)
    local p = Prop.prop(property)
    local e0 = p and p.entrance and p.entrance['0']
    if not e0 then return end
    Prop.extraIpls(property, Prop.vec(e0.vinplayerloc))
    Block.run(property)
    Prop.me.stage = 'inside'
    Prop.me.property, Prop.me.part, Prop.me.entrance = property, 'house', 0
    Prop.me.exitCooldown = GetGameTimer() + 4000
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    Scenes.cleanup()
    if not IsScreenFadedIn() then DoScreenFadeIn(0) end
end)
