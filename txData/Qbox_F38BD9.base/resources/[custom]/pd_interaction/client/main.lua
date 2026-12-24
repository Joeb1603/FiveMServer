-- GTA Online's Interaction Menu (AM_PI_MENU.sc / am_pi_menu_header.sch), cut down to Joe's rows: M (GTA's own
-- INPUT_INTERACTION_MENU, read directly so GTA's key settings apply) opens it with the player's name as the
-- title (their PIM_TITLE1 header):
--   * Style (PIM_TSTYL) > Accessories (PIM_TACCE > PIM_UACCE: glasses, hats, masks, earrings, watches,
--     bracelets the character owns; left / right picks, Enter puts it on or "None" takes it off, by the clothes
--     shops' try-on rules: pd_clothing) and Outfit (PIM_TOUTF: left / right picks one of the outfits saved at an
--     apartment wardrobe, Enter puts it on);
--   * Kill Yourself (PIM_TKILS, PIM_CASH $500): their CAN_PLAYER_USE_KILL_YOURSELF (greyed out inside a
--     property, while not in control, within their 5-minute cooldown), the healthcare cost and cooldown on the
--     server, their MP_SUICIDE animation (PISTOL with a pistol that has ammo, else PILL; straight to death in a
--     vehicle, deep water, the air or ragdolling), and their IMPOUND_PV_ON_KILL_YOURSELF (pd_property).
-- Backspace goes back; on the first page it closes.

local INPUT_INTERACTION_MENU = 244
local FRONTEND_LEFT, FRONTEND_RIGHT = 189, 190
local KILL_COST = 500                                  -- KILL_YOURSELF_COST_NORMAL

local I = { acc = {}, outfit = 1 }

local function label(name, fallback)
    local text = GetLabelText(name)
    return (text and text ~= 'NULL') and text or fallback
end

local function playerOk()
    local ped = PlayerPedId()
    return not IsEntityDead(ped) and not IsPauseMenuActive()
end

local function inProperty()
    return LocalPlayer.state.pdProperty ~= nil
end

--- CAN_PLAYER_USE_KILL_YOURSELF, the parts that apply here.
local function canKill()
    if IsEntityDead(PlayerPedId()) or not IsPlayerControlOn(PlayerId()) then return false end
    if inProperty() then return false end                       -- IS_PLAYER_IN_PROPERTY
    if (I.killUntil or 0) > GetGameTimer() then return false end -- isuicidetimer
    if LocalPlayer.state.invBusy then return false end
    return true
end

local openMain, openStyle, openAccessories

--- One of pd_property's menus is up (exit, buzzer, for-sale sign...): the Interaction Menu doesn't open over it.
local function propertyMenuOpen()
    if GetResourceState('pd_property') ~= 'started' then return false end
    local ok, state = pcall(function() return exports.pd_property:menuState() end)
    if ok and state ~= nil and state ~= 'closed' then return true end
    -- their DISABLE_INTERACTION_MENU (the apartment telescope, from the walk to it until the exit)
    local ok2, blocked = pcall(function() return exports.pd_property:interactionBlocked() end)
    return ok2 and blocked == true
end

-- pd_property opens one of its menus (walking into an exit or a buzzer): ours goes, so two never stack.
AddEventHandler('pd_interaction:client:close', function() Menu.close() end)
-- (pd_core brings the player back in the same frame: watching for a dead ped missed it)
AddEventHandler('pd_core:client:localPlayerDied', function() Menu.close() end)

-- ---- Kill Yourself -----------------------------------------------------------------------------------

-- Their flags: SET_PLAYER_CONTROL(FALSE, SPC_ALLOW_PLAYER_DAMAGE | SPC_CLEAR_TASKS | SPC_LEAVE_CAMERA_CONTROL_ON |
-- SPC_REENABLE_CONTROL_ON_DEATH) and TASK_PLAY_ANIM(AF_ENDS_IN_DEAD_POSE | AF_EXIT_AFTER_INTERRUPTED |
-- AF_USE_ALTERNATIVE_FP_ANIM). (Until 2026-12-05 the animation went with 1048576 + 2048 + 8388608, each flag one bit
-- off: AF_HIDE_WEAPON among them, so the pistol was never seen, Joe 2026-12-04.)
local SPC_KILL = 512 + 4 + 256 + 128
local AF_KILL = 2097152 + 8192 + 268435456
local PISTOL, PISTOL_MK2 = GetHashKey('WEAPON_PISTOL'), GetHashKey('WEAPON_PISTOL_MK2')

--- DISABLE_CONTROLS_ON_KILL_YOURSELF (every frame while it runs).
local function disableKillControls()
    DisableControlAction(2, 199, true)   -- INPUT_FRONTEND_PAUSE
    DisableControlAction(2, 189, true)   -- INPUT_FRONTEND_LEFT
    DisableControlAction(2, 190, true)   -- INPUT_FRONTEND_RIGHT
    DisableControlAction(2, 187, true)   -- INPUT_FRONTEND_DOWN
    -- SUPPRESS_CONTEXT_BUTTON_ACTIONS_THIS_FRAME is a script proc of theirs, not a native: it sets
    -- g_bSuppressContextActionsThisFrame, and their context controller then fires no "Press [context]" action
    -- this frame. Every context action of ours is INPUT_CONTEXT read with IsControlJustPressed, which a disabled
    -- control never answers. (Called as a native until 2026-12-05: a nil call that ended the thread with control
    -- already off.)
    DisableControlAction(0, 51, true)    -- INPUT_CONTEXT
end

--- The end of MAINTAIN_KILL_YOURSELF: (ragdoll,) SET_PLAYERS_HEALTH_ZERO_FOR_SUICIDE, KILL_YOURSELF_CLEANUP.
local function killNow(ped, ragdoll)
    if ragdoll then SetPedToRagdoll(ped, 0, 250, 0, false, false, false) end   -- TASK_RELAX
    ClearEntityLastDamageEntity(ped)
    SetEntityHealth(ped, 0)
    SetWantedLevelMultiplier(1.0)
    RemoveAnimDict('MP_SUICIDE')
end

--- Their MAINTAIN_KILL_YOURSELF, after the server took the money (INIT_KILL_YOURSELF's spend).
local function runKill()
    Menu.close()
    local ok, cooldown, short = lib.callback.await('pd_interaction:killYourself', false)
    if not ok then
        if cooldown then I.killUntil = GetGameTimer() + cooldown end
        return
    end
    I.killUntil = GetGameTimer() + (cooldown or 300000)
    I.damagePack = short == true       -- bDoDamageEffect: not the whole cost in cash
    local ped = PlayerPedId()
    -- INIT_KILL_YOURSELF
    ClearPedTasks(ped)
    SetPlayerControl(PlayerId(), false, SPC_KILL)
    SetPedStealthMovement(ped, false, 0)
    SetWantedLevelMultiplier(0.0)
    disableKillControls()
    -- No animation in a vehicle, deep water (IS_ENTITY_IN_DEEP_WATER: WATER_SUBMERGED_LEVEL 0.7), a ragdoll, the
    -- air, or not free for an ambient task.
    if IsPedInAnyVehicle(ped, false) or (IsEntityInWater(ped) and GetEntitySubmergedLevel(ped) >= 0.7)
        or IsPedRagdoll(ped) or IsEntityInAir(ped) or not IsPlayerFreeForAmbientTask(PlayerId()) then
        killNow(ped, false)
        return
    end
    -- HAVE_KILL_YOURSELF_ANIMS_LOADED
    RequestAnimDict('MP_SUICIDE')
    local t = GetGameTimer() + 5000
    while not HasAnimDictLoaded('MP_SUICIDE') and GetGameTimer() < t do
        disableKillControls()
        if IsPedRagdoll(ped) then killNow(ped, false) return end
        Wait(0)
    end
    -- PISTOL: a pistol (or Mk II) with ammo, the pistol without its suppressor, not in a property or a shop.
    local hasPistol, hasMk2 = HasPedGotWeapon(ped, PISTOL, false), HasPedGotWeapon(ped, PISTOL_MK2, false)
    local anim, ragdollAt
    if (hasPistol or hasMk2)
        and (GetAmmoInPedWeapon(ped, PISTOL) > 0 or GetAmmoInPedWeapon(ped, PISTOL_MK2) > 0)
        and not HasPedGotWeaponComponent(ped, PISTOL, GetHashKey('COMPONENT_AT_PI_SUPP_02'))
        and not inProperty() and not LocalPlayer.state.invBusy then
        SetCurrentPedWeapon(ped, hasPistol and PISTOL or PISTOL_MK2, true)
        anim, ragdollAt = 'PISTOL', 0.365
    else
        SetCurrentPedWeapon(ped, GetHashKey('WEAPON_UNARMED'), true)
        anim, ragdollAt = 'PILL', 0.536
    end
    TaskPlayAnim(ped, 'MP_SUICIDE', anim, 8.0, -8.0, -1, AF_KILL, 0.0, false, false, false)
    I.killAnim, I.killFired = anim, false
    -- The task shows as playing a frame after it is given (theirs checks from the next frame on).
    t = GetGameTimer() + 500
    repeat disableKillControls() Wait(0) until IsEntityPlayingAnim(ped, 'MP_SUICIDE', anim, 3) or GetGameTimer() > t
    local fired = false
    while true do
        disableKillControls()
        if IsPedRagdoll(ped) then killNow(ped, false) return end
        if not IsEntityPlayingAnim(ped, 'MP_SUICIDE', anim, 3) then killNow(ped, true) return end
        if anim == 'PISTOL' and not fired and HasAnimEventFired(ped, GetHashKey('Fire')) then
            ClearEntityLastDamageEntity(ped)
            local w = GetSelectedPedWeapon(ped)
            if w == PISTOL or w == PISTOL_MK2 then SetPedShootsAtCoord(ped, 0.0, 0.0, 0.0, true) end
            fired = true
            I.killFired = true
        end
        if GetEntityAnimCurrentTime(ped, 'MP_SUICIDE', anim) > ragdollAt then killNow(ped, true) return end
        Wait(0)
    end
end

-- Ours: an error once control is off would leave the player frozen (it did, 2026-12-05). The money is spent by
-- then, so it ends as theirs always does: dead (SPC_REENABLE_CONTROL_ON_DEATH gives control back).
local function killYourself()
    local ok, err = pcall(runKill)
    if not ok then
        print(('^1pd_interaction: Kill Yourself failed: %s^7'):format(err))
        local ped = PlayerPedId()
        if not IsPlayerControlOn(PlayerId()) and not IsEntityDead(ped) then killNow(ped, false) end
    end
end

-- SET_PLAYER_ATTRIBUTES_AFTER_SPAWN: killed without the cash for the whole cost, the player comes back battered.
AddEventHandler('pd_core:client:respawned', function()
    if not I.damagePack then return end
    I.damagePack = false
    ApplyPedDamagePack(PlayerPedId(), 'Explosion_Med', 0.0, 1.0)
end)

-- ---- Style -------------------------------------------------------------------------------------------

local function cycle(list, index, step)
    if #list == 0 then return index end
    return ((index - 1 + step) % #list) + 1
end

--- PIM_UACCE: one row per group; the choices are "None" then the owned items.
function openAccessories(index)
    I.groups = I.groups or exports.pd_clothing:accessories()
    local rows = {}
    for gi, g in ipairs(I.groups) do
        local choices = { { key = 'none:' .. g.name, name = 'None' } }
        for _, it in ipairs(g.items) do choices[#choices + 1] = it end
        g.choices = choices
        if not I.acc[g.name] then
            I.acc[g.name] = 1
            for ci, c in ipairs(choices) do if c.key == g.worn then I.acc[g.name] = ci end end
        end
        local pick = choices[I.acc[g.name]] or choices[1]
        rows[gi] = { text = g.name, right = pick.name, enabled = #g.items > 0,
            desc = #g.items > 0 and 'Choose with left and right, then select to wear it.' or 'You own none of these.',
            badge = '' }
    end
    Menu.open('acc', label('PIM_UACCE', 'Accessories'), rows, {
        select = function(i)
            local g = I.groups[i]
            if not g then return end
            local pick = g.choices[I.acc[g.name]]
            local ok, message = exports.pd_clothing:wearAccessory(pick.key)
            if not ok and message and message ~= '' then PDNotice(true, message) end
            I.groups = nil
            openAccessories(i)
        end,
        back = function() openStyle(1) end,
        lr = function(i, step)
            local g = I.groups[i]
            if not g or #g.items == 0 then return end
            I.acc[g.name] = cycle(g.choices, I.acc[g.name], step)
            openAccessories(i)
        end,
    }, index)
end

--- PIM_TITLESTYL: Accessories, Outfit, Helmet Visor (PIM_THELV), Hood (PIM_TCHOOD), Jacket (PIM_TCJACK).
--- The three toggles pick their state with left / right (their arrows) and apply it on select (client/style.lua).
function openStyle(index)
    I.outfits = exports.pd_clothing:outfits()
    local outfit = I.outfits[I.outfit] or I.outfits[1]
    local visor, hood, jacket = Style.visor(), Style.hood(), Style.jacket()
    if I.pickVisor == nil or visor == nil then I.pickVisor = visor or 0 end
    if I.pickHood == nil or hood == nil then I.pickHood = hood or 0 end
    if I.pickJacket == nil or jacket == nil then I.pickJacket = jacket or 1 end
    local rows = {
        { text = label('PIM_TACCE', 'Accessories'), desc = 'Put on or take off your accessories.' },
        { text = label('PIM_TOUTF', 'Outfit'), right = outfit and outfit.name or '',
          enabled = outfit ~= nil,
          desc = not outfit and 'Save outfits at your apartment wardrobe.'
              or (#I.outfits > 1 and 'Choose with left and right, then select to wear it.' or 'Select to wear it.') },
        { text = label('PIM_THELV', 'Helmet Visor'), right = label('PIM_HELV' .. I.pickVisor, I.pickVisor == 1 and 'Up' or 'Down'),
          enabled = visor ~= nil, desc = 'Raise or lower the visor of your helmet.' },
        { text = label('PIM_TCHOOD', 'Hood'), right = label('PM_CHOOD_' .. I.pickHood, ({ [0] = 'Down', 'Up', 'Tucked' })[I.pickHood]),
          enabled = hood ~= nil and Style.hoodAvailable(), desc = 'Put your hood up or down.' },
        { text = label('PIM_TCJACK', 'Jacket'), right = label('PM_CJACK_' .. I.pickJacket, I.pickJacket == 0 and 'Open' or 'Closed'),
          enabled = jacket ~= nil, desc = 'Open or close your jacket.' },
    }
    Menu.open('style', label('PIM_TITLESTYL', 'Style'), rows, {
        select = function(i)
            if i == 1 then I.groups = nil I.acc = {} openAccessories(1)
            elseif i == 2 and outfit then exports.pd_clothing:wearOutfit(outfit.slot) openStyle(2)
            elseif i == 3 and visor ~= nil then
                if I.pickVisor ~= visor then Style.toggleVisor() end
                openStyle(3)
            elseif i == 4 and hood ~= nil then
                Style.setHood(I.pickHood) openStyle(4)
            elseif i == 5 and jacket ~= nil then
                Style.setJacket(I.pickJacket == 0) openStyle(5)
            end
        end,
        back = function() openMain(I.styleRow or 1) end,
        lr = function(i, step)
            if i == 2 and #I.outfits > 0 then I.outfit = cycle(I.outfits, I.outfit, step) openStyle(2)
            elseif i == 3 and visor ~= nil then I.pickVisor = 1 - I.pickVisor openStyle(3)
            elseif i == 4 and hood ~= nil then I.pickHood = (I.pickHood + step) % 3 openStyle(4)
            elseif i == 5 and jacket ~= nil then I.pickJacket = 1 - I.pickJacket openStyle(5) end
        end,
    }, index)
end

-- ---- the main page -----------------------------------------------------------------------------------

-- ---- Apartment Style and Invite to Apartment (pd_property) ---------------------------------------------

local function property()
    return GetResourceState('pd_property') == 'started' and exports.pd_property or nil
end

--- PM_APT_VARCAPS: the styles with their price, the owned one marked (PIM_COWN) and greyed out. Selecting a
--- style previews it, selecting the previewed one again asks to confirm (PM_APT_CONFIRM), again buys it;
--- selecting the owned one or going back returns to it.
local openStyles

--- The menu went while a style was only being looked at (M, a death, the exit's menu): back to the owned one, once no menu
--- of the property's is up (its exit menu: leaving drops the preview anyway).
local function dropPreview()
    local p = property()
    if not p then return end
    while propertyMenuOpen() do Wait(250) end
    Wait(250)
    local now = p:styleInfo()
    if now and now.preview and not Menu.isOpen('styles') then p:stylePreview(nil) end
end

function openStyles(index, confirming)
    local p = property()
    local info = p and p:styleInfo()
    if not info then openMain(1) return end
    local rows = {}
    for i, r in ipairs(info.rows) do
        local owned = r.variation == info.owned
        rows[i] = { text = r.name, right = owned and label('PIM_COWN', 'Owned') or ('$%s'):format(r.price), enabled = not owned,
            desc = (confirming == r.variation and label('PM_APT_CONFIRM', 'Confirm Buy'))
                or (info.preview == r.variation and 'Select again to buy this style.') or 'Select to preview this style.' }
    end
    Menu.open('styles', label('PM_APT_VARCAPS', 'Apartment Style'), rows, {
        select = function(i)
            local r = info.rows[i]
            if not r then return end
            if r.variation == info.owned then p:stylePreview(nil) openStyles(i) return end
            if info.preview ~= r.variation then
                Menu.hide()
                p:stylePreview(r.variation)                   -- INITIATE_APT_INTERIOR_CHANGE
                if not Menu.live() then CreateThread(dropPreview) return end
                openStyles(i)
            elseif confirming ~= r.variation then
                openStyles(i, r.variation)                    -- bAwaitingConfirmPurchase
            else
                local ok, result = p:styleBuy(r.variation)
                if ok then
                    PDNotice(true, ('Bought %s for $%s.'):format(r.name, result))
                elseif result == 'NO_MONEY' then
                    PDNotice(true, "You don't have enough money for this style.")
                end
                openStyles(i)
            end
        end,
        back = function()
            local now = p:styleInfo()
            if now and now.preview then Menu.hide() p:stylePreview(nil) end     -- RETURN_TO_OWNED_INTERIOR
            openMain(1)
        end,
        closed = dropPreview,
    }, index)
end

--- PIM_INVAP's list: Invite All (PIM_INV_ALL) when more than one can be asked, then each player
--- (greyed out inside already or within their 30 s), or "No Available Players" (PIM_R2PNAP).
local function openInvite(index)
    local p = property()
    local players = p and p:invitePlayers() or {}
    local rows, targets, free = {}, {}, 0
    for _, pl in ipairs(players) do if pl.available then free = free + 1 end end
    if #players > 1 then
        rows[#rows + 1] = { text = label('PIM_INV_ALL', 'Invite All'), enabled = free > 0 }
        targets[#targets + 1] = 'all'
    end
    for _, pl in ipairs(players) do
        rows[#rows + 1] = { text = pl.name, enabled = pl.available }
        targets[#targets + 1] = pl.id
    end
    if #rows == 0 then rows[1] = { text = label('PIM_R2PNAP', 'No Available Players'), enabled = false } end
    Menu.open('invite', label('PIM_INVAP', 'Invite to Apartment'), rows, {
        select = function(i)
            if targets[i] and p:invite(targets[i]) then
                PDNotice(true, 'Invite sent.')
            end
            openInvite(i)
        end,
        back = function() openMain(1) end,
    }, index)
end

-- ---- Vehicle Storage (ours, pd_property's server/storage.lua) ----------------------------------------
-- The stored cars; one picked: Move to Garage (a garage, then a spot: an empty spot takes it, a car on the
-- spot swaps into storage) or Sell (LSC's value, select again to confirm).

local openStorage

local function money(n)
    local s = tostring(math.floor(n or 0)):reverse():gsub('(%d%d%d)', '%1,'):reverse()
    if s:sub(1, 1) == ',' then s = s:sub(2) end
    return '$' .. s
end

local function openSpots(car, g, gIndex, carIndex)
    local rows, spots = {}, {}
    for _, sp in ipairs(g.spots) do
        if sp.cycle == car.cycle then
            spots[#spots + 1] = sp
            rows[#rows + 1] = { text = sp.id and ('%s (%s)'):format(sp.name, sp.plate) or 'Empty',
                                right = sp.id and (sp.out and 'Out' or 'Swap') or '', enabled = not sp.out,
                                desc = sp.id and ('Your %s goes into storage in its place.'):format(sp.name)
                                    or ('Your %s moves into this spot.'):format(car.name) }
        end
    end
    if #rows == 0 then rows[1] = { text = 'No spots for this vehicle', enabled = false } end
    Menu.open('storageSpots', g.name, rows, {
        select = function(i)
            local sp = spots[i]
            if not sp or sp.out then return end
            local ok, why = property():storageSwap(car.id, g.slot, sp.display)
            if ok then
                PDNotice(true, ('Your %s moved into %s.'):format(car.name, g.name))
                openStorage(1)
            else
                PDNotice(true, why == 'OCCUPIED' and 'Someone is in that garage right now.'
                    or "That vehicle can't be moved there.")
                openSpots(car, g, gIndex, carIndex)
            end
        end,
        back = function() openStorage(carIndex, car.id) end,
    })
end

local function openGarages(car, carIndex, s)
    local rows = {}
    for i, g in ipairs(s.garages) do
        rows[i] = { text = g.name, enabled = not g.busy, desc = g.busy and 'Someone is in this garage right now.' or 'Pick a spot in this garage.' }
    end
    Menu.open('storageGarages', 'Move to Garage', rows, {
        select = function(i)
            local g = s.garages[i]
            if g and not g.busy then openSpots(car, g, i, carIndex) end
        end,
        back = function() openStorage(carIndex, car.id) end,
    })
end

-- LSC's CMOD_NOSELL3 in our words (their text block isn't loaded outside a pd_carmod visit).
local AWAY = { DESTROYED = "It was destroyed. Call Mors Mutual about it first.", IMPOUNDED = "It is in the police impound." }
local SELL_LIMIT = "You can only sell one vehicle that wasn't bought on a website every 48 minutes."

local function openCar(car, carIndex, s, confirming)
    local hasGarage = #s.garages > 0
    local rows = {
        { text = 'Move to Garage', enabled = hasGarage and not AWAY[car.blocked],
          desc = AWAY[car.blocked] or hasGarage and 'Put it in a garage spot. A car already there swaps into storage.' or 'You need a garage first.' },
        { text = 'Sell', right = money(car.value), enabled = not car.blocked,
          desc = car.blocked and (AWAY[car.blocked] or SELL_LIMIT)
              or confirming and 'Select again to sell this vehicle.' or "Sell it for what Los Santos Customs would pay." },
    }
    Menu.open('storageCar', ('%s (%s)'):format(car.name, car.plate), rows, {
        select = function(i)
            if i == 1 and hasGarage and not AWAY[car.blocked] then
                openGarages(car, carIndex, s)
            elseif i == 2 and not car.blocked then
                if not confirming then openCar(car, carIndex, s, true) return end
                local ok, value = property():storageSell(car.id)
                if ok then
                    PDNotice(true, ('Sold your %s for %s.'):format(car.name, money(value)))
                    openStorage(1)
                else
                    if value == 'CMOD_NOSELL3' then
                        car.blocked = value
                        PDNotice(true, SELL_LIMIT)
                    end
                    openCar(car, carIndex, s)
                end
            end
        end,
        back = function() openStorage(carIndex) end,
    }, confirming and 2 or 1)
end

function openStorage(index, carId)
    local p = property()
    local s = p and p:storageList()
    I.stored = s and #s.cars or 0
    if I.stored == 0 then openMain(1) return end
    if carId then
        for i, c in ipairs(s.cars) do if c.id == carId then openCar(c, i, s) return end end
    end
    local rows = {}
    for i, c in ipairs(s.cars) do
        rows[i] = { text = c.name, right = c.plate,
                    desc = "In vehicle storage. It moves into a garage of yours by itself when a spot is free." }
    end
    Menu.open('storage', 'Vehicle Storage', rows, {
        select = function(i) if s.cars[i] then openCar(s.cars[i], i, s) end end,
        back = function() openMain(1) end,
    }, index)
end

-- ---- the main page -----------------------------------------------------------------------------------

local openGps

-- ---- On a heist run: Inventory (their PIM_TINVE) > Body Armor (PIM_TARMOR) and Snacks (PIM_TSNAC) ------------
-- The kit is pd_mission's (the server counts it, as the bots'); each row is an item with how many are left, and
-- selecting one uses it. Their rows: am_pi_menu_header.sch, WT_BA_0..4 and PIM_TSNK1..4, 7.
local KIT_ROWS = {
    armour = { title = { 'PIM_TARMOR', 'Body Armor' }, items = { { 'WT_BA_0', 'Super Light Armor' }, { 'WT_BA_1', 'Light Armor' },
               { 'WT_BA_2', 'Standard Armor' }, { 'WT_BA_3', 'Heavy Armor' }, { 'WT_BA_4', 'Super Heavy Armor' } } },
    food = { title = { 'PIM_TSNAC', 'Snacks' }, items = { { 'PIM_TSNK1', "P's & Q's" }, { 'PIM_TSNK2', 'EgoChaser' },
             { 'PIM_TSNK3', 'Meteorite' }, { 'PIM_TSNK4', 'eCola' }, { 'PIM_TSNK7', 'Sprunk' } } },  -- (5 Pisswasser, 6 champagne: not in the kit)
}

local function runKit()
    return GetResourceState('pd_mission') == 'started' and exports.pd_mission:kit() or nil
end

local openRunInventory

local function openRunKit(what, index, kit)
    kit = kit or runKit() or {}
    local def, rows = KIT_ROWS[what], {}
    for i, it in ipairs(def.items) do
        local n = kit[what] and kit[what][i] or 0
        rows[i] = { text = label(it[1], it[2]), right = tostring(n), enabled = n > 0 }
    end
    Menu.open('kit_' .. what, label(def.title[1], def.title[2]), rows, {
        select = function(i)
            if (kit[what] and kit[what][i] or 0) <= 0 then return end
            exports.pd_mission:useKit(what, i)
            kit[what][i] = kit[what][i] - 1              -- (shown at once; the server's count comes back with the use)
            openRunKit(what, i, kit)
        end,
        back = function() openRunInventory(what == 'armour' and 1 or 2) end,
    }, index)
end

openRunInventory = function(index)
    local rows = {
        { text = label('PIM_TARMOR', 'Body Armor'), desc = label('PIM_HARMOR', 'Use your body armor.') },
        { text = label('PIM_TSNAC', 'Snacks'), desc = label('PIM_HSNAC', 'Eat a snack to restore health.') },
    }
    Menu.open('inventory', label('PIM_TINVE', 'Inventory'), rows, {
        select = function(i) openRunKit(i == 1 and 'armour' or 'food', 1) end,
        back = function() openMain(2) end,
    }, index)
end

-- Quit Job (ours in this menu: Online's is in the pause menu, which a script can't add to here): select, then
-- select again to confirm; pd_mission takes the player off the run and back to the apartment it was launched from.
local openRunMain

--- Their "SPECTATE CREW" page (PROCESS_HEIST_SPECTATE_SUB_MENU): who to watch, greyed out where it isn't safe.
local function openSpectate()
    local s = exports.pd_mission:spectateCrew()
    if not s then return openRunMain(1) end
    local rows = {}
    for i, c in ipairs(s.crew) do
        rows[i] = { text = c.name, enabled = s.why == nil, desc = label(s.why or 'PIM_HHEISP', 'Select to Spectate this player.') }
    end
    if #rows == 0 then rows[1] = { text = label('PIM_R2PNAP', 'No Available Players'), enabled = false } end
    Menu.open('spectate', label('PIM_TITLE16', 'SPECTATE CREW'), rows, {
        select = function(i)
            local again = exports.pd_mission:spectateCrew()
            if not s.crew[i] or not again then return openRunMain(1) end
            if again.why then return openSpectate() end
            Menu.close()
            exports.pd_mission:spectate(s.crew[i].id)
        end,
        back = function() openRunMain(3) end,
    })
end

function openRunMain(index, confirming)
    -- Quick GPS (their PIM_TQGPS): a waypoint to what the job is about now
    local gps = GetResourceState('pd_mission') == 'started' and exports.pd_mission:quickGps() or nil
    local rows = {
        { text = label('PIM_TQGPS', 'Quick GPS'), right = gps or label('PIM_QGPS0', 'None'), enabled = gps ~= nil,
          desc = label('PIM_HQGPS', 'Set a waypoint to your selected destination.') },
        { text = label('PIM_TINVE', 'Inventory') },
        { text = confirming and 'Quit Job: select again to confirm' or 'Quit Job',
          desc = 'Leave the heist. You go back to the apartment, as you were before it started.' },
    }
    -- (on a rule that allows it: a team done with its own part)
    local spectate = GetResourceState('pd_mission') == 'started' and exports.pd_mission:spectateCrew() ~= nil
    if spectate then table.insert(rows, 3, { text = label('PIM_HEISP', 'Spectate Crew') }) end
    Menu.open('main', GetPlayerName(PlayerId()), rows, {
        select = function(i)
            if spectate and i == 3 then return openSpectate() end
            if i == 1 then
                exports.pd_mission:setQuickGps()
                return
            end
            if i == 2 then openRunInventory(1) return end
            if not confirming then openRunMain(#rows, true) return end
            Menu.close()
            TriggerServerEvent('pd_mission:server:leave')
        end,
        back = function() Menu.close() end,
    }, index)
end

--- The player's cash as this client has it (qbx_core's player data): only the Kill Yourself row's price. It was asked
--- of the server on every M, and the menu came up 0.18 s after the key (Joe, 2026-11-28: "m menu is a bit slow").
--- The server still checks and takes the real figure when the row is chosen.
local function localCash()
    local data = exports.qbx_core:GetPlayerData()
    return data and data.money and data.money.cash or 0
end

--- What two of the main page's rows ask the server: how many cars are stored, and what this property would sell for.
--- The page is drawn from the last answers at once; a new one that differs draws it again, on the same row.
local function refreshMain()
    local p = property()
    if not p then return end
    local state = LocalPlayer.state.pdProperty
    local sale = state and not state.guest and p:sellInfoHere() or nil
    local s = p:storageList()
    local stored = s and #s.cars or 0
    local at = sale and state.property or nil
    local same = stored == (I.stored or 0) and at == I.saleAt and (sale and sale.price) == (I.sale and I.sale.price)
    I.stored, I.sale, I.saleAt = stored, sale, at
    if same or not Menu.isOpen('main') or not Menu.live() or Menu.acting() then return end
    local row = Menu.current.rows[Menu.current.index]
    openMain(1, row and row.text)
end

--- keep: the text of the row to stay on (a redraw with other rows above it).
function openMain(index, keep)
    local rows, actions = {}, {}
    -- On a heist run (pd_core/shared/run.lua): the real world's rows are sealed off (nothing may be bought, sold,
    -- saved or moved), and Kill Yourself is off as on any of their missions (CAN_PLAYER_USE_KILL_YOURSELF:
    -- FMMC_TYPE_MISSION). What's left is Online's Inventory with the run's kit.
    if LocalPlayer.state.pdMission then
        openRunMain(index or 1)
        return
    end
    local p = property()
    local state = LocalPlayer.state.pdProperty
    -- IS_PLAYER_IN_CUSTOM_APT, not a guest, not in the garage: PM_APT_TVARIANT
    if p and p:styleInfo() then
        rows[#rows + 1] = { text = label('PM_APT_TVARIANT', 'Apartment Style'), desc = 'Change the style of your apartment.' }
        actions[#actions + 1] = function() openStyles(1) end
    end
    -- the owner inside their apartment (not a garage): PIM_INVAP
    if p and state and state.part == 'house' and not state.guest then
        rows[#rows + 1] = { text = label('PIM_INVAP', 'Invite to Apartment'), desc = 'Invite players to your apartment.' }
        actions[#actions + 1] = function() openInvite(1) end
    end
    -- ours: the owner inside their own apartment or garage, on foot
    local sale = p and state and not state.guest and not IsPedInAnyVehicle(PlayerPedId(), false) and I.saleAt == state.property and I.sale
    if sale then
        rows[#rows + 1] = { text = 'Sell Property', right = money(sale.price),
            desc = ('Sell %s for half what you paid. Its vehicles move to your other garages, or into vehicle storage.'):format(sale.name) }
        actions[#actions + 1] = function()
            Menu.close()
            CreateThread(function() p:sellHere() end)
        end
    end
    if p and (I.stored or 0) > 0 then
        rows[#rows + 1] = { text = 'Vehicle Storage', right = tostring(I.stored),
            desc = 'Vehicles with no garage spot. They move into a garage by themselves when a spot is free.' }
        actions[#actions + 1] = function() openStorage(1) end
    end
    rows[#rows + 1] = { text = label('PIM_TSTYL', 'Style'), desc = 'Change your accessories and outfit.' }
    actions[#actions + 1] = function() I.outfit = 1 I.pickVisor, I.pickHood, I.pickJacket = nil, nil, nil openStyle(1) end
    I.styleRow = #rows
    -- ours: GPS to your properties (pd_property's ownedPlaces)
    if GetResourceState('pd_property') == 'started' then
        local places = exports.pd_property:ownedPlaces() or {}
        if #places > 0 then
            rows[#rows + 1] = { text = 'GPS', desc = 'Set a waypoint to one of your properties.' }
            local gpsRow = #rows
            actions[gpsRow] = function() openGps(places, gpsRow) end
        end
    end
    -- ours: switches, select or left / right flips them (client/helmet.lua, tattoo.lua)
    local toggles, cycles = {}, {}
    local function toggle(text, on, desc, set)
        rows[#rows + 1] = { text = text, right = on and 'On' or 'Off', desc = desc }
        local i = #rows
        actions[i] = function() set(not on) openMain(i) end
        toggles[i] = true
    end
    toggle('Auto Bike Helmet', Helmet.enabled(),
        'When on, you put a helmet on when you get on a motorbike.', Helmet.set)
    toggle('Safe Tattoos', SafeTattoos.enabled(),
        'When on, a new tattoo takes off the ones it overlaps (as GTA does). When off, tattoos can overlap.', SafeTattoos.set)
    -- ours: which jack F does with a gun out (pd_core client/carjack.lua), select or left / right flips it
    if GetResourceState('pd_core') == 'started' then
        local story = exports.pd_core:hijackStyle() == 'story'
        rows[#rows + 1] = { text = 'Hijack Style', right = story and 'Story Mode' or 'GTA Online',
            desc = story and 'Story Mode: with a gun out you open the door, point it at the driver and pull them out.'
                or 'GTA Online: you pull the driver out by hand, gun or not.' }
        local i = #rows
        actions[i] = function() exports.pd_core:hijackStyle(story and 'online' or 'story') openMain(i) end
        toggles[i] = true
        -- the jack F does with no gun: a story character's, or Online's; left / right steps through them
        local order = { 'franklin', 'michael', 'trevor', 'online' }
        local names = { franklin = 'Franklin', michael = 'Michael', trevor = 'Trevor', online = 'GTA Online' }
        local cur = exports.pd_core:unarmedJack()
        local at = 1
        for k, v in ipairs(order) do if v == cur then at = k end end
        rows[#rows + 1] = { text = 'Unarmed Hijack', right = names[cur],
            desc = cur == 'online' and 'GTA Online: you pull the driver out by hand.'
                or ("Story Mode: %s's own jack when you have no gun out."):format(names[cur]) }
        local u = #rows
        cycles[u] = function(step)
            exports.pd_core:unarmedJack(order[(at - 1 + step) % #order + 1])
            openMain(u)
        end
        actions[u] = function() cycles[u](1) end
    end
    rows[#rows + 1] = { text = label('PIM_TKILS', 'Kill Yourself'), right = ('$%d'):format(math.min(KILL_COST, I.cash or KILL_COST)),
        enabled = canKill(), desc = 'Suicide' }
    actions[#actions + 1] = function() if canKill() then CreateThread(killYourself) end end
    if keep then for i, r in ipairs(rows) do if r.text == keep then index = i end end end
    Menu.open('main', GetPlayerName(PlayerId()), rows, {
        select = function(i) if actions[i] then actions[i]() end end,
        back = function() Menu.close() end,
        lr = function(i, step)
            if toggles[i] then actions[i]() elseif cycles[i] then cycles[i](step) end
        end,
    }, index)
    if not keep and p then Menu.background(refreshMain) end
end

-- ---- GPS (ours) ----------------------------------------------------------------------------------------

openGps = function(places, back)
    local rows = {}
    for _, pl in ipairs(places) do
        rows[#rows + 1] = { text = pl.name, right = pl.kind == 'garage' and 'Garage' or 'Apartment',
            desc = 'Set a waypoint here.' }
    end
    Menu.open('gps', 'GPS', rows, {
        select = function(i)
            local pl = places[i]
            if not pl then return end
            SetNewWaypoint(pl.x + 0.0, pl.y + 0.0)
            PlaySoundFrontend(-1, 'WAYPOINT_SET', 'HUD_FRONTEND_DEFAULT_SOUNDSET', false)
            Menu.close()
        end,
        back = function() openMain(back) end,
    }, 1)
end

CreateThread(function()
    while true do
        local sleep = 0
        if Menu.isOpen() then
            DisableControlAction(0, INPUT_INTERACTION_MENU, true)
            if IsDisabledControlJustPressed(0, INPUT_INTERACTION_MENU) or IsEntityDead(PlayerPedId()) then
                Menu.close()
            else
                local m = Menu.current
                local step = IsControlJustPressed(2, FRONTEND_LEFT) and -1 or IsControlJustPressed(2, FRONTEND_RIGHT) and 1 or 0
                if step ~= 0 and m and m.handlers.lr then
                    local i = m.index
                    Menu.run(m.handlers.lr, i, step)
                end
            end
        elseif IsControlJustPressed(0, INPUT_INTERACTION_MENU) and playerOk() and not LocalPlayer.state.invBusy
            and not (GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen())
            and not propertyMenuOpen() then
            I.cash = localCash()
            Menu.run(openMain, 1)
        end
        Wait(sleep)
    end
end)

exports('devOpen', function() I.cash = localCash() openMain(1) return true end)
exports('devState', function()
    return { killUntil = I.killUntil and math.max(0, I.killUntil - GetGameTimer()) or 0, canKill = canKill(),
        killAnim = I.killAnim or false, killFired = I.killFired or false, damagePack = I.damagePack or false }
end)
