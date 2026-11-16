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

-- ---- Kill Yourself -----------------------------------------------------------------------------------

local function killNow()
    SetEntityHealth(PlayerPedId(), 0)                          -- SET_PLAYERS_HEALTH_ZERO_FOR_SUICIDE
end

local function killYourself()
    Menu.close()
    local ok, cooldown = lib.callback.await('pd_interaction:killYourself', false)
    if not ok then
        if cooldown then I.killUntil = GetGameTimer() + cooldown end
        return
    end
    I.killUntil = GetGameTimer() + (cooldown or 300000)
    local ped = PlayerPedId()
    ClearPedTasks(ped)
    -- MAINTAIN_KILL_YOURSELF: no animation in a vehicle, deep water, the air or a ragdoll
    if IsPedInAnyVehicle(ped, false) or IsEntityInWater(ped) and GetEntitySubmergedLevel(ped) > 0.7
        or IsPedRagdoll(ped) or IsEntityInAir(ped) then
        killNow()
        return
    end
    RequestAnimDict('MP_SUICIDE')
    local t = GetGameTimer() + 3000
    while not HasAnimDictLoaded('MP_SUICIDE') and GetGameTimer() < t do Wait(0) end
    local pistol
    for _, w in ipairs({ GetHashKey('WEAPON_PISTOL'), GetHashKey('WEAPON_PISTOL_MK2') }) do
        if not pistol and HasPedGotWeapon(ped, w, false) and GetAmmoInPedWeapon(ped, w) > 0 then pistol = w end
    end
    if pistol and HasPedGotWeaponComponent(ped, GetHashKey('WEAPON_PISTOL'), GetHashKey('COMPONENT_AT_PI_SUPP_02')) and pistol == GetHashKey('WEAPON_PISTOL') then
        pistol = nil
    end
    local anim, ragdollAt
    if pistol then
        SetCurrentPedWeapon(ped, pistol, true)
        anim, ragdollAt = 'PISTOL', 0.365
    else
        SetCurrentPedWeapon(ped, GetHashKey('WEAPON_UNARMED'), true)
        anim, ragdollAt = 'PILL', 0.536
    end
    -- AF_ENDS_IN_DEAD_POSE | AF_EXIT_AFTER_INTERRUPTED | AF_USE_ALTERNATIVE_FP_ANIM
    TaskPlayAnim(ped, 'MP_SUICIDE', anim, 8.0, -8.0, -1, 1048576 + 2048 + 8388608, 0.0, false, false, false)
    SetPlayerControl(PlayerId(), false, 0)
    local fired = false
    t = GetGameTimer() + 10000
    Wait(100)
    while GetGameTimer() < t do
        DisableControlAction(2, 199, true)
        if not IsEntityPlayingAnim(ped, 'MP_SUICIDE', anim, 3) then break end
        if pistol and not fired and HasAnimEventFired(ped, GetHashKey('Fire')) then
            SetPedShootsAtCoord(ped, 0.0, 0.0, 0.0, true)
            fired = true
        end
        if GetEntityAnimCurrentTime(ped, 'MP_SUICIDE', anim) > ragdollAt then break end
        Wait(0)
    end
    SetPedToRagdoll(ped, 0, 250, 0, false, false, false)
    killNow()
    SetPlayerControl(PlayerId(), true, 0)
    RemoveAnimDict('MP_SUICIDE')
end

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
        local wearing = (g.worn and pick.key == g.worn) or (not g.worn and pick.key:sub(1, 5) == 'none:')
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
            if not ok and message and message ~= '' then lib.notify({ description = message, type = 'error' }) end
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

function openStyle(index)
    I.outfits = exports.pd_clothing:outfits()
    local outfit = I.outfits[I.outfit] or I.outfits[1]
    local rows = {
        { text = label('PIM_TACCE', 'Accessories'), desc = 'Put on or take off your accessories.' },
        { text = label('PIM_TOUTF', 'Outfit'), right = outfit and outfit.name or '',
          enabled = outfit ~= nil, desc = outfit and 'Choose with left and right, then select to wear it.' or 'Save outfits at your apartment wardrobe.' },
    }
    Menu.open('style', label('PIM_TITLESTYL', 'Style'), rows, {
        select = function(i)
            if i == 1 then I.groups = nil I.acc = {} openAccessories(1)
            elseif i == 2 and outfit then exports.pd_clothing:wearOutfit(outfit.slot) openStyle(2) end
        end,
        back = function() openMain(2) end,
        lr = function(i, step)
            if i == 2 and #I.outfits > 0 then I.outfit = cycle(I.outfits, I.outfit, step) openStyle(2) end
        end,
    }, index)
end

-- ---- the main page -----------------------------------------------------------------------------------

function openMain(index)
    local rows = {
        { text = label('PIM_TSTYL', 'Style'), desc = 'Change your accessories and outfit.' },
        { text = label('PIM_TKILS', 'Kill Yourself'), right = ('$%d'):format(math.min(KILL_COST, I.cash or KILL_COST)),
          enabled = canKill(), desc = 'Suicide' },
    }
    -- the Style row is the second in theirs (after Quick GPS and the rest we leave out): kept first here
    Menu.open('main', GetPlayerName(PlayerId()), rows, {
        select = function(i)
            if i == 1 then I.outfit = 1 openStyle(1)
            elseif i == 2 and canKill() then CreateThread(killYourself) end
        end,
        back = function() Menu.close() end,
    }, index)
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
                    CreateThread(function() m.handlers.lr(i, step) end)
                end
            end
        elseif IsControlJustPressed(0, INPUT_INTERACTION_MENU) and playerOk() and not LocalPlayer.state.invBusy
            and not (GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen()) then
            I.cash = lib.callback.await('pd_interaction:cash', false)
            openMain(1)
        end
        Wait(sleep)
    end
end)

exports('devOpen', function() I.cash = lib.callback.await('pd_interaction:cash', false) openMain(1) return true end)
exports('devState', function() return { killUntil = I.killUntil and math.max(0, I.killUntil - GetGameTimer()) or 0, canKill = canKill() } end)
