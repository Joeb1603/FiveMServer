-- The phone itself, as GTA Online's runs it (cellphone_controller.sc + cellphone_flashhand.sc, Online path):
-- taking it out and putting it away, the 3D phone's movement on screen, drawing their movie on the phone's
-- render target, the home screen and its navigation, launching apps.
-- One deliberate difference (Joe's ask): story mode's phone in the hand. Online switches the ped's phone
-- animations off (PCF_PhoneDisableTextingAnimations on spawn) and never hides the screen phone; here the
-- flags stay off, so the game's own phone task plays the texting animation, and story mode's first-person
-- rule applies (ShouldFirstPersonPhoneHudMovementBeHidden: the screen phone slides away and the phone in the
-- hand, which shows the same render target, takes over, with thumb presses through CELL_SET_INPUT).

local P = Phone

local MOVIE = 'cellphone_ifruit'
local FC = P.FRONTEND

-- Controls
local INPUT_PHONE = 27
local C_UP, C_DOWN, C_LEFT, C_RIGHT, C_SELECT, C_CANCEL = 172, 173, 174, 175, 176, 177
local C_OPTION, C_EXTRA = 178, 179
local C_SCROLL_FWD, C_SCROLL_BACK = 180, 181
local INPUT_AIM, INPUT_VEH_AIM = 25, 68

-- Their soft keys (BADGER_OTHER / _POS / _NEG) and the movie's input events (SET_INPUT_EVENT).
P.KEY_OTHER, P.KEY_POS, P.KEY_NEG = 1, 2, 3
local EV_UP, EV_RIGHT, EV_DOWN, EV_LEFT = 1, 2, 3, 4
-- CELL_INPUT for the hand's thumb (CELL_SET_INPUT).
local CELL_UP, CELL_DOWN, CELL_LEFT, CELL_RIGHT, CELL_SELECT = 1, 2, 3, 4, 5

-- Their movement (Create_3dPhoneObject, MovePhoneToDestination).
local POCKET_ROT = vector3(-90.0, -130.0, 0.0)
local UP_ROT = vector3(-90.0, 0.0, 0.0)
local UP_TIME, DOWN_TIME, INSTANT_TIME = 450.0, 350.0, 25.0
local BOUNCE = 0.670158
local DOWN_SCALE = 500.0
local SHUTDOWN_AFTER = 500

-- Natives by their own hashes (the source's names; some have no name in this runtime).
local function cellSetInput(input) Citizen.InvokeNative(0xBCA3FA8D0984A7D3, input) end
local function horizontalMode(on) Citizen.InvokeNative(0x2374AA601C2C4709, on) end
local function movingOffscreen(on) Citizen.InvokeNative(0x692D1ABAE39F0B00, on) end
local function phonePalette(index) Citizen.InvokeNative(0x801BBD5E2830170E, PlayerId(), index) end
local function interiorCam() -- IS_CINEMATIC_FIRST_PERSON_VEHICLE_INTERIOR_CAM_RENDERING
    return Citizen.InvokeNative(0x94398B6170DCA18C, Citizen.ResultAsInteger()) == 1
end
P.cellSetInput, P.horizontalMode = cellSetInput, horizontalMode

-- state: 'away' | 'loading' | 'up' (the home screen or an app) | 'down' (sliding away)
local state = 'away'
local s = {}
P.session = function() return state, s end

local function hdPositions()
    local sz = GetSafeZoneSize()
    if GetIsHidef() then
        return vector3(sz * 117.2, sz * -158.8, -113.0), vector3(sz * 117.2, sz * -53.3, -113.0)
    end
    return vector3(sz * 85.7, sz * -121.8, -91.5), vector3(sz * 85.7, sz * -35.3, -91.5)
end
P.positions = hdPositions

--- MovePhoneToDestination: ease-out-back up, sine down.
local function startMove(from, to, rfrom, rto, time, bounce, done)
    s.move = { from = from, to = to, rfrom = rfrom, rto = rto, time = time, bounce = bounce,
               t0 = GetGameTimer(), done = done }
end
P.startMove = startMove

local function stepMove()
    local m = s.move
    if not m then return end
    local t = math.min(1.0, math.max(0.0, (GetGameTimer() - m.t0) / m.time))
    local a
    if m.bounce then
        local x = t - 1.0
        a = x * x * ((BOUNCE + 1.0) * x + BOUNCE) + 1.0
    else
        a = math.sin(math.rad(t * 90.0))
    end
    local pos = m.from + (m.to - m.from) * a
    local rot = m.rfrom + (m.rto - m.rfrom) * a
    SetMobilePhonePosition(pos.x, pos.y, pos.z)
    SetMobilePhoneRotation(rot.x, rot.y, rot.z, 0)
    if m.bounce and t >= 0.75 then s.threeQuarters = true end
    if t >= 1.0 then
        s.move = nil
        if m.done then m.done() end
    end
end

-- ---- the moment: may the phone come out, must it go away ------------------------------------------

local function sniperScope(ped)
    if not IsFirstPersonAimCamActive() then return false end
    local _, weapon = GetCurrentPedWeapon(ped, true)
    return GetWeapontypeGroup(weapon) == joaat('GROUP_SNIPER')
end

local function menuOpen()
    local ok, open = pcall(function() return lib.getOpenMenu() end)
    if ok and open then return true end
    -- the interaction menu (pd_interaction: its arrows are the phone key)
    if GetResourceState('pd_interaction') == 'started' then
        local okI, pim = pcall(function() return exports.pd_interaction:menuState() end)
        if okI and pim and pim ~= 'closed' then return true end
    end
    -- the heists' games console (pd_heist's menu, the same DLL)
    if GetResourceState('pd_heist') == 'started' then
        local okH, heist = pcall(function() return exports.pd_heist:menuState() end)
        if okH and heist and heist ~= 'closed' then return true end
    end
    return IsNuiFocused()
end

--- pd_property's script menus (exit, buzzer, for-sale sign, garage...): their Up is the phone key too. Only
--- for taking the phone out: the Mechanic's and Mors Mutual's menus are pd_property menus shown during a call.
local function propertyMenuOpen()
    if GetResourceState('pd_property') ~= 'started' then return false end
    local ok, menu = pcall(function() return exports.pd_property:menuState() end)
    return ok and menu ~= nil and menu ~= 'closed'
end

-- Dev: keys pressed by code (tools/phone/drive.py), each taken once by the next check of that control.
P.devKeys = {}

--- Their wrapper around just-pressed: not while the pause menu, a warning or the onscreen keyboard is up.
local function pressed(control)
    if P.devKeys[control] then
        P.devKeys[control] = nil
        return true
    end
    if IsPauseMenuActive() or IsWarningMessageActive() then return false end
    if UpdateOnscreenKeyboard() == 0 then return false end -- OSK_PENDING
    return IsControlJustPressed(FC, control) or IsDisabledControlJustPressed(FC, control)
end
P.pressed = pressed

--- Their DISABLE_CELLPHONE_THIS_FRAME_ONLY for other resources (pd_property's activities call it every frame):
--- the phone can't come out, and one already out is put away (their HANG_UP_AND_PUT_AWAY_PHONE). Holds for the
--- frame it was called in and the next, so the order resources tick in doesn't matter.
local disabledAt = -10
exports('disableThisFrame', function() disabledAt = GetFrameCount() end)
local function disabledNow() return GetFrameCount() - disabledAt <= 1 end

--- Their DISABLE_CELLPHONE_CAMERA_APP_THIS_FRAME_ONLY for other resources (pd_taxi during a ride), the same
--- two-frame hold: Snapmatic's icon greyed out on the home screen (cellphone_private's i_HomescreenIcon_GreyedOut),
--- its launch voided (no sound, nothing opens), and an open camera put away (appCamera's abort).
local cameraDisabledAt = -10
exports('disableCameraThisFrame', function() cameraDisabledAt = GetFrameCount() end)
function P.cameraDisabled() return GetFrameCount() - cameraDisabledAt <= 1 end
local CAMERA_SLOT, ICON_GREYED = 4, 42   -- recorded alpha is their i_HomescreenIcon_FullAlpha (255)

--- The home screen's recorded calls, with the camera icon's alpha set as their Scaleform_Place_Items_on_Homescreen.
local function placeHome(movie)
    local greyed = P.cameraDisabled()
    s.cameraGreyed = greyed
    P.replay(movie, P.data.home, {
        SET_DATA_SLOT = function(params)
            if params[2][2] ~= CAMERA_SLOT or not greyed then return true end
            local out = {}
            for n, v in ipairs(params) do out[n] = v end
            out[#out] = { 'i', ICON_GREYED }
            return out
        end,
    })
end

--- Check_For_Takeout_Only / Check_User_Altering_PhoneDisplayStatus / the controller's gate, plus ours:
--- not in a shop (invBusy), not in a menu, not browsing, logged in.
local function mayTakeOut()
    local ped, pid = PlayerPedId(), PlayerId()
    if not LocalPlayer.state.isLoggedIn or LocalPlayer.state.invBusy or menuOpen() or propertyMenuOpen() then return false end
    if disabledNow() then return false end
    if P.browserOpen and P.browserOpen() then return false end
    if not IsPlayerPlaying(pid) or not IsPlayerControlOn(pid) or IsPedInjured(ped) or IsEntityDead(ped) then return false end
    if IsWarningMessageActive() or IsPauseMenuActive() then return false end
    if IsHudComponentActive(19) or IsStuntJumpInProgress() then return false end -- weapon wheel
    if (IsControlPressed(0, INPUT_AIM) or IsControlPressed(0, INPUT_VEH_AIM))
        and (sniperScope(ped) or IsPedAimingFromCover(ped)) then return false end
    if IsPedSwimmingUnderWater(ped) then return false end
    -- CHECK_AIMING_FIRING_RAGDOLL_STATE_FOR_DPAD_TAKEOUT
    if GetPedConfigFlag(ped, 78, true) or IsPedRagdoll(ped) or IsPedBeingStunned(ped, 0) then return false end
    local para = GetPedParachuteState(ped)
    if para == 0 or para == 1 then return false end -- free fall, deploying
    return true
end

local UNARMED, PHONE_IN_HAND = joaat('WEAPON_UNARMED'), joaat('OBJECT')   -- the phone in the hand is weapon OBJECT

--- Ours: a weapon came into the phone hand while the phone is up (only a script can do that: taking the phone out
--- holsters the gun, and aiming, the number keys and the weapon wheel don't draw one). The game then draws the gun
--- in the texting pose next to the phone. On foot only: in a vehicle the selected gun isn't in the hand. Only once
--- the phone has been in the hand this time: taking it out with a gun drawn holsters the gun over a few frames.
local function weaponInHand(ped)
    if IsPedInAnyVehicle(ped, false) then return false end
    local _, weapon = GetCurrentPedWeapon(ped, true)
    if weapon == PHONE_IN_HAND then s.phoneInHand = true end
    return s.phoneInHand == true and weapon ~= UNARMED and weapon ~= PHONE_IN_HAND
end

--- What makes them put it away at once (HANG_UP_AND_PUT_AWAY_PHONE(TRUE)), plus a weapon forced into the hand (ours).
local function mustPutAway()
    local ped, pid = PlayerPedId(), PlayerId()
    if not IsPlayerPlaying(pid) or IsEntityDead(ped) or IsPedInjured(ped) then return true end
    if IsPauseMenuActive() or disabledNow() then return true end
    if GetEntitySubmergedLevel(ped) >= 1.0 or IsPedSwimmingUnderWater(ped) then return true end
    if sniperScope(ped) then return true end
    if IsPedBeingJacked(ped) or IsPedBeingStunned(ped, 0) or IsPlayerBeingArrested(pid, true) then return true end
    if LocalPlayer.state.invBusy or not LocalPlayer.state.isLoggedIn then return true end
    if menuOpen() and not (s.app and s.app.allowsNui) then return true end
    if weaponInHand(ped) then return true end
    return false
end

--- Story mode's ShouldFirstPersonPhoneHudMovementBeHidden (the Online one always answers no).
local NO_HAND_VEHICLES = { [joaat('SEASHARK')] = true, [joaat('SEASHARK2')] = true, [joaat('RHINO')] = true, [joaat('SUBMERSIBLE')] = true,
                           [joaat('SUBMERSIBLE2')] = true, [joaat('TORO')] = true }

local function firstPersonHidden()
    local ped = PlayerPedId()
    if IsEntityDead(ped) or IsPedInCover(ped, false) then return false end
    local veh = GetVehiclePedIsIn(ped, false)
    local interior = interiorCam()
    if veh ~= 0 and not interior and IsEntityInWater(veh) then return false end
    if IsPedSwimming(ped) or IsPedSwimmingUnderWater(ped) or IsPedClimbing(ped) or IsPedHangingOnToVehicle(ped) then
        return false
    end
    local context = GetCamActiveViewModeContext()
    if GetCamViewModeForContext(context) ~= 4 then return false end -- CAM_VIEW_MODE_FIRST_PERSON
    if not (context == 0 or interior) then return false end         -- on foot, or the vehicle interior cam
    if veh ~= 0 then
        local model = GetEntityModel(veh)
        if IsThisModelABike(model) or IsThisModelABicycle(model) or IsThisModelAQuadbike(model)
            or NO_HAND_VEHICLES[model] then
            return false -- these show the screen phone: it isn't in the hand there
        end
    end
    return true
end
P.firstPerson = function() return GetCamViewModeForContext(GetCamActiveViewModeContext()) == 4 end

-- ---- the movie ------------------------------------------------------------------------------------------

local function softKeys(pos, posIcon, neg, negIcon, other, otherIcon)
    P.call(s.movie, 'SET_SOFT_KEYS', P.KEY_POS, pos and 1 or 0, posIcon or 1)
    P.call(s.movie, 'SET_SOFT_KEYS', P.KEY_NEG, neg and 1 or 0, negIcon or 1)
    P.call(s.movie, 'SET_SOFT_KEYS', P.KEY_OTHER, other and 1 or 0, otherIcon or 1)
end
P.softKeys = softKeys

local function softKeyColours()
    -- PC uses the Xbox colouring: green select, blue other, red back (HUD_COLOUR_GREEN / BLUE / RED).
    local function colour(button, hud)
        local r, g, b = GetHudColour(hud)
        P.call(s.movie, 'SET_SOFT_KEYS_COLOUR', button, r, g, b)
    end
    colour(P.KEY_POS, 18)
    colour(P.KEY_OTHER, 9)
    colour(P.KEY_NEG, 6)
end

--- SET_TITLEBAR_TIME, sent when the minute changes.
local function titlebar(force)
    local h, m = GetClockHours(), GetClockMinutes()
    if not force and s.clock == h * 60 + m then return end
    s.clock = h * 60 + m
    P.call(s.movie, 'SET_TITLEBAR_TIME', h, m, 'CELL_92' .. GetClockDayOfWeek())
end

--- SET_PROVIDER_ICON with the signal from the zone's scumminess (their table).
local function signal()
    local coords = GetEntityCoords(PlayerPedId())
    local scum = GetZoneScumminess(GetZoneAtCoords(coords.x, coords.y, coords.z))
    local bars = ({ [0] = 5, [1] = 5, [2] = 4, [3] = 4, [4] = 3, [5] = 2 })[scum] or 3
    if scum > 2 and math.random(1, 8) <= 2 then bars = bars - 1 end
    local veh = GetVehiclePedIsIn(PlayerPedId(), false)
    if veh ~= 0 and (GetEntityModel(veh) == joaat('SUBMERSIBLE') or GetEntityModel(veh) == joaat('SUBMERSIBLE2')) then bars = 0 end
    P.call(s.movie, 'SET_PROVIDER_ICON', 1, bars) -- PROVIDER_BADGER
end

--- Theme, phone colour and wallpaper from the player's settings (their MP stats read at takeout).
function P.applyLook()
    if not s.movie then return end
    local theme = P.settings.theme
    if theme < 1 or theme > 7 then theme = 1 end
    P.call(s.movie, 'SET_THEME', theme)
    phonePalette(theme - 1)
    -- Wallpaper 0 is the crew emblem; with no crew their code shows the default background (0).
    P.call(s.movie, 'SET_BACKGROUND_IMAGE', P.settings.wallpaper or 0)
end

--- The home screen (Update_Scaleform_VSE): their app sheet, the cursor, the soft keys.
function P.showHome()
    P.call(s.movie, 'SET_DATA_SLOT_EMPTY', 1)
    placeHome(s.movie)
    P.call(s.movie, 'DISPLAY_VIEW', 1, s.cursor)
    softKeys(true, 2, true, 4, false, 1)
end

--- Is there an app in this home screen slot? (Quick Job, Job List and SecuroServ are off the phone, so the
--- last row is empty: tools/phone/phonerules.py REMOVED_APPS.)
local function homeSlotFilled(slot)
    for _, a in ipairs(P.data.apps) do
        if a.slot == slot then return true end
    end
    return false
end

-- Their homescreen navigation (Check_For_New_MP_Single_Homescreen_Navigation), every slot filled.
local NAV = {
    [C_RIGHT] = { event = EV_RIGHT, cell = CELL_RIGHT, step = function(c) return (c % 3 == 2) and c - 2 or c + 1 end },
    [C_LEFT] = { event = EV_LEFT, cell = CELL_LEFT, step = function(c) return (c % 3 == 0) and c + 2 or c - 1 end },
    [C_UP] = { event = EV_UP, cell = CELL_UP, step = function(c) return c < 3 and c + 6 or c - 3 end },
    [C_DOWN] = { event = EV_DOWN, cell = CELL_DOWN, step = function(c) return c > 5 and c - 6 or c + 3 end },
}

--- A navigation press sent to the movie, as their Call_Scaleform_Input_Keypress_*: the input event, the
--- navigate sound and (first person) the thumb.
function P.navigate(event, cell)
    P.call(s.movie, 'SET_INPUT_EVENT', event)
    P.sound('Menu_Navigate')
    if P.firstPerson() then cellSetInput(cell) end
end
P.EV = { UP = EV_UP, RIGHT = EV_RIGHT, DOWN = EV_DOWN, LEFT = EV_LEFT }
P.CELL = { UP = CELL_UP, DOWN = CELL_DOWN, LEFT = CELL_LEFT, RIGHT = CELL_RIGHT, SELECT = CELL_SELECT }
P.C = { UP = C_UP, DOWN = C_DOWN, LEFT = C_LEFT, RIGHT = C_RIGHT, SELECT = C_SELECT, CANCEL = C_CANCEL,
        OPTION = C_OPTION, EXTRA = C_EXTRA }

-- ---- out and away -------------------------------------------------------------------------------------

local function finishAway()
    movingOffscreen(false)
    if s.movie then
        P.call(s.movie, 'SHUTDOWN_MOVIE')
        Wait(0)
        SetScaleformMovieAsNoLongerNeeded(s.movie)
    end
    s = {}
    state = 'away'
end

--- Move3dPhoneDownScreen_Then_Terminate. instant = HANG_UP_AND_PUT_AWAY_PHONE(TRUE).
function P.putAway(instant)
    if state ~= 'up' then return end
    -- The open app closes with it (a call ends: their HANG_UP). s.app is the app's state; its code is P.apps[key]
    -- (until 2026-12-09 this asked the state for close, so a forced put-away left a call going with the phone away).
    local app = s.app and P.apps[s.app.key]
    if app and app.close then app.close(true, s.app) end
    s.app = nil
    state = 'down'
    local start = hdPositions()
    SetMobilePhoneScale(DOWN_SCALE)
    movingOffscreen(true)
    horizontalMode(false)
    local from = s.hidden and start or (s.upPos or select(2, hdPositions()))
    local t0 = GetGameTimer()
    startMove(from, start, UP_ROT, POCKET_ROT, instant and INSTANT_TIME or DOWN_TIME, false, function()
        DestroyMobilePhone()
        CreateThread(function()
            while GetGameTimer() - t0 <= SHUTDOWN_AFTER do Wait(0) end
            finishAway()
        end)
    end)
end

local function takeOut()
    state = 'loading'
    s = { cursor = 4, opened = GetGameTimer() }
    local movie = RequestScaleformMovie(MOVIE)
    local deadline = GetGameTimer() + 20000
    while not HasScaleformMovieLoaded(movie) do
        if GetGameTimer() > deadline then
            state = 'away'
            return
        end
        Wait(0)
    end
    s.movie = movie
    P.drawnReset('phone')
    softKeyColours()
    -- Story mode's phone in the hand: the ped's phone animations stay on (Online turns texting off).
    local ped = PlayerPedId()
    SetPedConfigFlag(ped, 242, false) -- PCF_PhoneDisableTextingAnimations
    SetPedConfigFlag(ped, 243, false) -- PCF_PhoneDisableTalkingAnimations
    SetPedConfigFlag(ped, 244, false) -- PCF_PhoneDisableCameraAnimations
    CreateMobilePhone(0)              -- MOBILE_1, the iFruit
    local start, finish = hdPositions()
    s.upPos = finish
    SetMobilePhonePosition(start.x, start.y, start.z)
    SetMobilePhoneRotation(POCKET_ROT.x, POCKET_ROT.y, POCKET_ROT.z, 0)
    titlebar(true)
    signal()
    P.call(movie, 'SET_SLEEP_MODE', 0)
    P.applyLook()
    P.call(movie, 'SET_DATA_SLOT_EMPTY', 1)
    placeHome(movie)
    P.sound('Pull_Out')
    state = 'up'
    s.hidden = firstPersonHidden()
    if s.hidden then
        s.threeQuarters = true -- nothing to slide in: the phone is in the hand
    else
        startMove(start, finish, POCKET_ROT, UP_ROT, UP_TIME, true)
    end
    P.call(movie, 'DISPLAY_VIEW', 1, s.cursor)
    P.call(movie, 'SET_SLEEP_MODE', 0)
    softKeys(true, 2, true, 4, false, 1)
    s.signalAt = GetGameTimer()
end

-- ---- apps ---------------------------------------------------------------------------------------------

P.apps = P.apps or {} -- app key -> { open = function(session) ... }

--- Is this app still the one on the phone? A death or a forced put-away can come during any wait of its own.
function P.showing(app) return state == 'up' and s.app == app end

local function launch()
    local slot = P.ask(s.movie, 'GET_CURRENT_SELECTION', P.drawScreen)
    if state ~= 'up' then return end          -- put away while the movie answered
    s.cursor = slot >= 0 and slot or s.cursor
    local entry
    for _, a in ipairs(P.data.apps) do
        if a.slot == slot then entry = a end
    end
    if entry and entry.app == 'camera' and P.cameraDisabled() then return end   -- b_AppLaunchVoided
    local app = entry and P.apps[entry.app]
    if not app then
        P.sound('Menu_Back')
        return
    end
    P.call(s.movie, 'SET_SOFT_KEYS', P.KEY_OTHER, 0, 1)
    P.sound('Menu_Accept')
    if P.firstPerson() then cellSetInput(CELL_SELECT) end
    s.app = { key = entry.app, started = GetGameTimer() }
    app.open(s.app, s)
end

--- Back from an app to the home screen (their g_TerminateApp path): the theme again, the grid, the cursor.
function P.backToHome()
    if not s.app then return end
    local app = P.apps[s.app.key]
    if app and app.close then app.close(false, s.app) end
    s.app = nil
    P.sound('Menu_Back')
    P.call(s.movie, 'SET_THEME', math.max(1, math.min(7, P.settings.theme)))
    P.showHome()
end

--- An app may not take Back for 300 ms after it starts (g_App_Required_SafetyBuffer_Duration).
function P.appBackAllowed()
    return s.app and GetGameTimer() - s.app.started >= 300
end

--- Open an app from the home screen without the player choosing it (an incoming call opens Contacts).
function P.openApp(key)
    if state ~= 'up' or s.app or not P.apps[key] then return false end
    P.call(s.movie, 'SET_SOFT_KEYS', P.KEY_OTHER, 0, 1)
    s.app = { key = key, started = GetGameTimer() }
    P.apps[key].open(s.app, s)
    return true
end

-- ---- every frame --------------------------------------------------------------------------------------

local function draw()
    P.drawn('phone')
    SetTextRenderId(GetMobilePhoneRenderId())
    SetScriptGfxDrawOrder(4) -- GFX_ORDER_AFTER_HUD
    DrawScaleformMovie(s.movie, 0.1, 0.179, 0.2, 0.356, 255, 255, 255, 255, 0)
    SetTextRenderId(GetDefaultScriptRendertargetRenderId())
end

--- The phone's screen for one frame, for a wait in the phone's own thread (P.ask).
P.drawScreen = function()
    if s.movie then
        stepMove()
        draw()
    end
end

local function exclusiveControls()
    -- A contact's menu is up during a call (calls.lua): it reads Enter and Backspace itself.
    if P.suspendExclusive then return end
    for _, c in ipairs({ C_SELECT, C_CANCEL, C_EXTRA, C_SCROLL_FWD, C_SCROLL_BACK, C_LEFT, C_RIGHT, C_DOWN }) do
        SetInputExclusive(FC, c)
    end
    if not IsUsingKeyboard(FC) then -- melee is on the phone's buttons on a pad
        DisableControlAction(0, 140, true)
        DisableControlAction(0, 141, true)
        DisableControlAction(0, 142, true)
    end
    HideHudComponentThisFrame(6) -- vehicle name
    HideHudComponentThisFrame(7) -- area name
    HideHudComponentThisFrame(8) -- district
    HideHudComponentThisFrame(9) -- street name
end

local function homeInput()
    if s.navPause and GetGameTimer() - s.navPause < 50 then return end
    for control, nav in pairs(NAV) do
        if pressed(control) then
            -- Ours: the slots left empty by the removed apps are stepped over. The movie won't move its
            -- highlight into an empty slot (measured 2026-11-28: it stays where it was), so a press that skips
            -- one puts the highlight on the app directly (DISPLAY_VIEW, as their return to the home screen does).
            local c, steps = s.cursor, 0
            repeat
                c, steps = nav.step(c), steps + 1
            until homeSlotFilled(c) or steps >= 9
            s.cursor = c
            if steps == 1 then
                P.navigate(nav.event, nav.cell)
            else
                P.call(s.movie, 'DISPLAY_VIEW', 1, c)
                P.sound('Menu_Navigate')
                if P.firstPerson() then cellSetInput(nav.cell) end
            end
            s.navPause = GetGameTimer()
            return
        end
    end
    if pressed(C_SELECT) then
        launch()
    elseif pressed(C_CANCEL) and s.threeQuarters and IsPlayerControlOn(PlayerId()) then
        P.sound('Put_Away')
        P.putAway(false)
    end
end

local function followFirstPerson()
    if s.move or state ~= 'up' or s.app and s.app.noTransition then return end
    local hidden = firstPersonHidden()
    if hidden == s.hidden then return end
    s.hidden = hidden
    local start, finish = hdPositions()
    if hidden then
        startMove(finish, start, UP_ROT, UP_ROT, DOWN_TIME, false)
    else
        startMove(start, finish, UP_ROT, UP_ROT, UP_TIME, true)
    end
end

local function step()
    if state == 'away' then
        if pressed(INPUT_PHONE) and mayTakeOut() then
            takeOut()
        elseif P.incomingPending and P.incomingPending() and mayTakeOut() then
            takeOut()                              -- being called: the phone comes out by itself
            P.openApp('contacts')
        elseif P.wantApp and mayTakeOut() then
            local key = P.wantApp                  -- a job opens an app on it (their LAUNCH_CELLPHONE_APPLICATION)
            P.wantApp = nil
            takeOut()
            P.openApp(key)
        else
            Wait(0)
        end
    else
        stepMove()
        if s.movie then
            draw()
            if state == 'up' then
                -- the browser (and the menus over it) read their own keys while the phone stays in the hand
                if not (P.browserOpen and P.browserOpen()) then exclusiveControls() end
                titlebar(false)
                if GetGameTimer() - (s.signalAt or 0) > 5000 then
                    s.signalAt = GetGameTimer()
                    signal()
                end
                if mustPutAway() then
                    P.putAway(true)
                else
                    followFirstPerson()
                    if s.app and s.app.key == 'camera' and P.cameraDisabled() then
                        P.putAway()                -- appCamera: aborting due to disable camera app this frame
                    elseif s.app then
                        local app = P.apps[s.app.key]
                        if app and app.frame then app.frame(s.app, s) end
                    elseif P.incomingPending and P.incomingPending() and not (P.browserOpen and P.browserOpen()) then
                        P.openApp('contacts')      -- called while the phone is on its home screen
                    elseif s.threeQuarters then
                        -- their dynamic update of the camera icon on the home screen (cellphone_flashhand 9179)
                        if (s.cameraGreyed == true) ~= P.cameraDisabled() then P.showHome() end
                        homeInput()
                    end
                end
            end
        end
        Wait(0)
    end
end

-- An error in an app must not take the phone with it for the session (nothing else puts it away then, and the menus
-- and the taxi's controls stay off while it is out): it is put away, and works again.
CreateThread(function()
    while true do
        local ok, err = pcall(step)
        if not ok then
            print(('^1[pd_phone] %s^7'):format(tostring(err)))
            pcall(function() P.apps.contacts.close() end)
            pcall(function() P.apps.camera.close() end)
            movingOffscreen(false)
            DestroyMobilePhone()
            if s.movie then SetScaleformMovieAsNoLongerNeeded(s.movie) end
            s = {}
            state = 'away'
            Wait(0)
        end
    end
end)

-- Dying puts it away at once (pd_core's respawn), and so does a logout.
AddEventHandler('pd_core:client:localPlayerDied', function() P.putAway(true) end)
RegisterNetEvent('qbx_core:client:playerLoggedOut', function() P.putAway(true) end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    if state ~= 'away' then
        DestroyMobilePhone()
        if s.movie then SetScaleformMovieAsNoLongerNeeded(s.movie) end
    end
end)

P.state = function() return state end

-- Their HANG_UP_AND_PUT_AWAY_PHONE(TRUE) for other resources (pd_mission, after the photo a job wanted).
exports('putAway', function()
    P.wantApp, P.jobCamera = nil, nil                 -- (what the job asked for and never came up)
    P.putAway(true)
end)

-- Their IS_PHONE_ONSCREEN for other resources (pd_property's impound window, context prompts).
exports('onScreen', function() return state ~= 'away' end)
