-- Snapmatic, as GTA Online's runs it (appCamera.sc, Online path): the phone turns to landscape, the game's
-- phone camera takes over the screen (CELL_CAM_ACTIVATE) with their camera_gallery shutter movie and button
-- bar on top. Their filters, the self-portrait mode, the game's own zoom. Taking a photo plays their shutter
-- and sound and goes back to the viewfinder: nothing is saved or sent (Joe's choice).

local P = Phone
local PC = 0 -- PLAYER_CONTROL

local C_SELECT, C_CANCEL, C_UP, C_DOWN = 176, 177, 172, 173
local C_SELFIE, C_GRID = 184, 183            -- INPUT_CELLPHONE_CAMERA_SELFIE / _GRID
local C_ZOOM, C_RS = 39, 231                 -- INPUT_SNIPER_ZOOM, INPUT_FRONTEND_RS
local LOOK_GROUP = 1                         -- INPUTGROUP_LOOK

-- Their filter cycle (s_CurrentFilter, "Thomas D's changes"): 0 is no filter.
local FILTERS = { [0] = 'No_Filter', 'phone_cam1', 'phone_cam2', 'phone_cam3', 'phone_cam4', 'phone_cam5', 'phone_cam6',
                  'phone_cam7', 'phone_cam8', 'phone_cam9', 'phone_cam10', 'phone_cam11', 'phone_cam12' }

-- RotatePhoneToWidescreen: per-frame steps towards the landscape pose.
local WIDE_ROT = vector3(-90.3, 0.0, 90.0)
local WIDE_POS = vector3(1.5, 0.0, -17.0)
local ROT_STEP = vector3(-1.0, -0.5, 11.0)
local POS_STEP = vector3(-14.0, 7.0, 12.0)
local SHUTTER_SWITCH = 500 -- the shutter stays closed this long after a photo
-- Their selfie switch: the shutter shut for i_ShutterDelayForSelfieSwitch before the mode changes, then for
-- i_ShutterDelayForAnimation while the arm and the camera move, so the view opens on the new mode at rest.
local SELFIE_SWITCH, SELFIE_ANIMATION = 166, 1200
-- f_GameplayCamRelativePitch / Heading: the selfie camera's place, kept while in selfie mode.
local SELFIE_PITCH, SELFIE_HEADING = 0.0, 172.0

local function cellCam(on, firstPerson) Citizen.InvokeNative(0x13AD5FB4A6E050F1, on, firstPerson) end -- CELL_CAM_ACTIVATE
local function selfieMode(on) Citizen.InvokeNative(0x041ACBE09A018963, on) end                      -- CELL_CAM_ACTIVATE_SELFIE_MODE

local cam -- the camera while it is open

local function towards(value, target, step)
    if step > 0 then return math.min(target, value + step) end
    return math.max(target, value + step)
end

local function legacy(movie, method, ...)
    P.call(movie, method, ...)
end

--- Their button bar (SetUp_TakePhoto_No_Send_Buttons, Online): slot, the control's button, the label.
local function buttons()
    local m = cam.buttons
    legacy(m, 'CLEAR_ALL')
    legacy(m, 'SET_CLEAR_SPACE', 200)
    legacy(m, 'SET_DATA_SLOT_EMPTY', 3)
    local function slot(i, control, label, group)
        BeginScaleformMovieMethod(m, 'SET_DATA_SLOT')
        ScaleformMovieMethodAddParamInt(i)
        if group then
            ScaleformMovieMethodAddParamPlayerNameString(GetControlGroupInstructionalButton(PC, control, true))
        else
            ScaleformMovieMethodAddParamPlayerNameString(GetControlInstructionalButton(PC, control, true))
        end
        BeginTextCommandScaleformString(label)
        EndTextCommandScaleformString()
        EndScaleformMovieMethod()
    end
    slot(1, C_CANCEL, 'CELL_281')                   -- Exit
    slot(0, C_SELECT, 'CELL_280')                   -- Take Photo
    if cam.selfie then
        slot(2, C_SELFIE, 'CELL_SP_2NP_XB')         -- Normal Mode
        slot(3, C_GRID, 'CELL_GRID')
        slot(4, LOOK_GROUP, 'CELL_285', true)       -- Move
    else
        slot(2, C_SELFIE, 'CELL_SP_1NP_XB')         -- Self Portrait (their _XBNP label isn't in this build's text)
        slot(3, LOOK_GROUP, 'CELL_285', true)       -- Move
        slot(4, C_ZOOM, 'CELL_284')                 -- Zoom
    end
    legacy(m, 'SET_BACKGROUND_COLOUR', 0, 0, 0, 80)
    legacy(m, 'DRAW_INSTRUCTIONAL_BUTTONS', 1)
end

local function applyFilter()
    ClearTimecycleModifier()
    if cam.filter > 0 then SetTimecycleModifier(FILTERS[cam.filter]) end
end

--- SnapmaticHudHide and Disable_Camera_Movement_Controls (the parts that apply on foot).
local function hideHud()
    HideHudAndRadarThisFrame()
    HideHudComponentThisFrame(14) -- reticle
    DisableControlAction(PC, 24, true)  -- attack
    DisableControlAction(PC, 25, true)  -- aim
    DisableControlAction(PC, 37, true)  -- weapon wheel
    DisableControlAction(PC, 140, true)
    DisableControlAction(PC, 141, true)
    DisableControlAction(PC, 142, true)
end

local function drawMovies()
    P.drawn('camera')
    DrawScaleformMovieFullscreen(cam.shutter, 255, 255, 255, 255, 0)
    DrawScaleformMovieFullscreen(cam.buttons, 255, 255, 255, 255, 0)
end

local function shutterSwitch(change)
    legacy(cam.shutter, 'SHOW_PHOTO_FRAME', 0)
    legacy(cam.shutter, 'CLOSE_SHUTTER')
    cam.busyUntil = GetGameTimer() + SELFIE_SWITCH
    cam.afterShutter = change
    cam.thenWait = SELFIE_ANIMATION
end

local function openCamera(app, s)
    cam = { app = app, filter = 0, selfie = false, stage = 'rotate', s = s }
    cam.shutter = RequestScaleformMovie('camera_gallery')
    cam.buttons = RequestScaleformMovie('instructional_buttons')
    local mine = cam
    local deadline = GetGameTimer() + 5000
    while cam == mine and not (HasScaleformMovieLoaded(cam.shutter) and HasScaleformMovieLoaded(cam.buttons)) and GetGameTimer() < deadline do
        Wait(0)
        P.drawScreen() -- the phone's own loop waits on this: its screen would miss these frames
    end
    if cam ~= mine then return end           -- put away while they loaded (a death)
    legacy(cam.shutter, 'DISPLAY_VIEW', 2)   -- their shutter type in Online
    legacy(cam.shutter, 'CLOSE_SHUTTER')
    P.call(s.movie, 'DISPLAY_VIEW', 16)    -- the phone's own screen shows the camera view
    app.noTransition = true
    local pos = GetMobilePhonePosition()
    local rot = GetMobilePhoneRotation(0)
    cam.pos, cam.rot = vector3(pos.x, pos.y, pos.z), vector3(rot.x, rot.y, rot.z)
    if s.hidden then cam.stage = P.jobCamera and 'held' or 'activate' end -- first person: no turning on screen (their bypass)
end

local function activate()
    cellCam(true, true)
    selfieMode(false)
    P.horizontalMode(true)
    legacy(cam.shutter, 'OPEN_SHUTTER')
    legacy(cam.shutter, 'SHOW_PHOTO_FRAME', 1)
    legacy(cam.shutter, 'SHOW_REMAINING_PHOTOS', 1)
    PushTimecycleModifier()                  -- whatever was on (the drunk colours) comes back after
    cam.pushed = true
    SetTimecycleModifier('phone_cam')        -- SetUpScanlines' scan lines
    applyFilter()
    buttons()
    cam.stage = 'view'
    P.drawnReset('camera')
end

--- Common_Exit: the camera off, the phone back upright, the home screen.
local function closeCamera(toHome)
    if not cam then return end
    cellCam(false, false)
    selfieMode(false)
    P.horizontalMode(false)
    if cam.pushed then                       -- as their telescope: back to the drunk colours, or to none
        ClearTimecycleModifier()
        PopTimecycleModifier()
        local ok, drunk = pcall(function() return exports.pd_property:isDrunk() end)
        if not (ok and drunk) then ClearTimecycleModifier() end
    end
    SetScaleformMovieAsNoLongerNeeded(cam.shutter)
    SetScaleformMovieAsNoLongerNeeded(cam.buttons)
    local s = cam.s
    cam = nil
    P.jobCamera = nil
    if toHome and s and s.movie then
        local _, finish = P.positions()
        if not s.hidden then
            SetMobilePhonePosition(finish.x, finish.y, finish.z)
            SetMobilePhoneRotation(-90.0, 0.0, 0.0, 0)
        end
    end
end

local function frame()
    if not cam then return end
    if cam.stage == 'rotate' then
        cam.rot = vector3(towards(cam.rot.x, WIDE_ROT.x, ROT_STEP.x), towards(cam.rot.y, WIDE_ROT.y, ROT_STEP.y),
                          towards(cam.rot.z, WIDE_ROT.z, ROT_STEP.z))
        cam.pos = vector3(towards(cam.pos.x, WIDE_POS.x, POS_STEP.x), towards(cam.pos.y, WIDE_POS.y, POS_STEP.y),
                          towards(cam.pos.z, WIDE_POS.z, POS_STEP.z))
        SetMobilePhoneRotation(cam.rot.x, cam.rot.y, cam.rot.z, 0)
        SetMobilePhonePosition(cam.pos.x, cam.pos.y, cam.pos.z)
        if #(cam.rot - WIDE_ROT) < 0.01 and #(cam.pos - WIDE_POS) < 0.01 then cam.stage = P.jobCamera and 'held' or 'activate' end
        return
    end
    if cam.stage == 'held' then return end
    if cam.stage == 'activate' then
        activate()
        return
    end
    hideHud()
    drawMovies()
    if cam.busyUntil then
        if GetGameTimer() < cam.busyUntil then return end
        cam.busyUntil = nil
        if cam.afterShutter then cam.afterShutter() end
        cam.afterShutter = nil
        if cam.thenWait then -- the mode changed: the shutter stays shut while the camera gets there
            cam.busyUntil = GetGameTimer() + cam.thenWait
            cam.thenWait = nil
            return
        end
        legacy(cam.shutter, 'OPEN_SHUTTER')
        legacy(cam.shutter, 'SHOW_PHOTO_FRAME', 1)
        legacy(cam.shutter, 'SHOW_REMAINING_PHOTOS', 1)
        buttons()
        return
    end
    if cam.selfie then -- where the player has the selfie camera, for the next switch
        cam.selfiePitch, cam.selfieHeading = GetGameplayCamRelativePitch(), GetGameplayCamRelativeHeading()
    end
    if P.pressed(C_CANCEL) and P.appBackAllowed() then
        closeCamera(true)
        P.backToHome()
        return
    end
    if P.pressed(C_SELECT) then -- Check_For_Shutter_Press: the shot (not kept)
        legacy(cam.shutter, 'SHOW_PHOTO_FRAME', 0)
        legacy(cam.shutter, 'SHOW_REMAINING_PHOTOS', 0)
        P.sound('Camera_Shoot')
        TriggerEvent('pd_phone:photo')           -- their HAS_CELLPHONE_CAM_JUST_TAKEN_PIC (a job's photo: pd_mission)
        legacy(cam.shutter, 'CLOSE_SHUTTER')
        cam.busyUntil = GetGameTimer() + SHUTTER_SWITCH
        return
    end
    if IsDisabledControlJustPressed(PC, C_SELFIE) or IsDisabledControlJustPressed(PC, C_RS) or P.devKeys[C_SELFIE] then
        P.devKeys[C_SELFIE] = nil
        local ped = PlayerPedId()
        if not IsPedInAnyVehicle(ped, false) and GetPedParachuteState(ped) ~= 2 then
            P.sound('Menu_Navigate')
            shutterSwitch(function()
                cam.selfie = not cam.selfie
                selfieMode(cam.selfie)
                if cam.selfie then -- Set_Up_Selfie_PitchandHeading
                    SetGameplayCamRelativePitch(cam.selfiePitch or SELFIE_PITCH, 1.0)
                    SetGameplayCamRelativeHeading(cam.selfieHeading or SELFIE_HEADING)
                end
            end)
        end
        return
    end
    if IsControlJustPressed(PC, C_DOWN) or P.devKeys[C_DOWN] then -- filter choice down
        P.devKeys[C_DOWN] = nil
        cam.filter = (cam.filter + 1) % (#FILTERS + 1)
        P.sound('Menu_Navigate')
        applyFilter()
    elseif IsControlJustPressed(PC, C_UP) or P.devKeys[C_UP] then
        P.devKeys[C_UP] = nil
        cam.filter = (cam.filter - 1) % (#FILTERS + 1)
        P.sound('Menu_Navigate')
        applyFilter()
    end
    if IsControlJustPressed(PC, C_ZOOM) then P.sound('Camera_Zoom') end
end

P.apps.camera = {
    open = function(app, s)
        local ped = PlayerPedId()
        -- Their checks for opening the camera (aiming, climbing, entering a vehicle...).
        if IsPlayerFreeAiming(PlayerId()) or GetPedConfigFlag(ped, 78, true) or IsPedClimbing(ped)
            or GetIsTaskActive(ped, 160) or IsPlayerTargettingAnything(PlayerId()) then
            P.backToHome()
            return
        end
        openCamera(app, s)
    end,
    frame = frame,
    close = function() closeCamera(false) end,
}

P.cameraState = function()
    if not cam then return nil end
    return { stage = cam.stage, filter = FILTERS[cam.filter], selfie = cam.selfie, busy = cam.busyUntil ~= nil }
end

-- Is the phone's camera up (pd_mission takes the night vision off meanwhile, as theirs does)?
exports('cameraOn', function() return cam ~= nil end)

-- A job's security cameras are watched through the phone (their LAUNCH_CELLPHONE_APPLICATION of the camera, with
-- bSecurityCamActive: the picture never becomes the phone's own): it comes out and turns up to the face.
exports('openCamera', function()
    if P.state() ~= 'away' then return false end
    P.wantApp, P.jobCamera = 'camera', true
    return true
end)
exports('cameraReady', function() return cam ~= nil and cam.stage == 'held' end)
