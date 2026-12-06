-- The apartment telescope (Joe, 2026-12-06: "telescope should work"): their ob_telescope.sc, the domestic path
-- (prop_t_telescope_01b, in the high-end apartments 1-7, 34-43, 61-65, the stilt houses 73-82 and the custom
-- apartments 83-85), ported call by call:
--   * their brain runs the script within 4 m of the telescope (REGISTER_OBJECT_SCRIPT_BRAIN, activation range 4):
--     it loads the "observatory_scope" movie and MINI@TELESCOPE (hinting the TELESCOPES audio bank while they
--     load), takes its sound ids (sound set TELESCOPE_DOMESTIC) and keeps the telescope frozen; leaving the range
--     is their missionCleanup;
--   * waitForPlayer: at their spot (1.14 m to the telescope's side, within 1.2 m, same interior, no car within
--     3 m, nobody else at the spot or in the area, alive, not ragdolling or hurt, control on), TELEHOME; E (once
--     the TELESCOPES bank loads) stores the helmet and mask, walks to the start of ENTER_FRONT
--     (TASK_GO_STRAIGHT_TO_COORD), no Interaction Menu, control off (still targetable and hurtable), weapon away,
--     PC controls "Ob_Telescope";
--   * grabPlayer: once there, ENTER_FRONT on the telescope's position and rotation; mask, helmet, night-vision
--     goggles and pilot-suit teeth off, a hazmat hood swapped down. Not there in 2.5 s: back as before;
--   * playEnter: ENTER_FRONT over, the IDLE loop, their camera (65 degrees, 0.34 m behind and 0.2 m above the
--     telescope, its heading less 270), the movie drawn full screen before the HUD, timecycle "telescope";
--   * runScope: RUN_FIRST_PERSON_CAMERA every frame (the sticks or mouse turn within +-70 / +-40 degrees, the left
--     stick zooms 65..10 degrees, turning slows as it zooms; Turn, Turn_Limit, Zoom and Zoom_Limit, with their
--     limit logic; the population and traffic are made around the camera, traffic out to 8x as far), TELEUSE
--     forever; E or Esc (released) leaves;
--   * resetScope: hood, helmet and mask back, the sounds stopped, the camera off, EXIT_FRONT, control and weapon
--     back.
-- The phone stays away from the walk in to the exit (cellphone_controller hides it while bUsingTelescope).
-- REMOVE_MP_HEIST_GEAR in full (Joe, 2026-12-06: "do the gear step for future proofing"), though nothing here sells
-- the heist night-vision goggles yet: their stats' stored hairdo and head are the character's saved appearance.
-- Not ported: their public telescopes (coin-op, observatory) aren't in any property.

local MODEL = GetHashKey('prop_t_telescope_01b')
local RANGE = 4.0                                          -- their brain's activation range
local DICT = 'MINI@TELESCOPE'
local ENTER, IDLE, EXIT = 'ENTER_FRONT', 'IDLE', 'EXIT_FRONT'
local SOUNDSET, BANK = 'TELESCOPE_DOMESTIC', 'TELESCOPES'
local C = {
    CONTEXT = 51, SCRIPT_RB = 227, PAUSE_ALT = 200, CURSOR_X = 239, CURSOR_Y = 240,
    LOOK_LR = 290, LOOK_UD = 291, LEFT_Y = 219, RIGHT_X = 220, RIGHT_Y = 221, SELECTOR = 19,
}
local FRONTEND, PLAYER = 2, 0
local AF_LOOPING, AF_EXTRACT_INITIAL_OFFSET, AF_USE_MOVER_EXTRACTION, AF_HIDE_WEAPON = 1, 4096, 524288, 1048576
local ENTER_FLAGS = AF_HIDE_WEAPON | AF_EXTRACT_INITIAL_OFFSET | AF_USE_MOVER_EXTRACTION
local REALLY_SLOW_BLEND_IN, SLOW_BLEND_OUT = 2.0, -4.0
local PEDMOVE_WALK, DEFAULT_TIME_BEFORE_WARP = 1.0, 20000
local SPC_ALLOW_PLAYER_DAMAGE = 512
local PRF_ForcePedToStrafe, MS_AIMING = 69, 1063765679
local TASK_GO_STRAIGHT, TASK_PLAY_ANIM = GetHashKey('SCRIPT_TASK_GO_STRAIGHT_TO_COORD'), GetHashKey('SCRIPT_TASK_PLAY_ANIM')
local FINISHED_TASK = 7
local GFX_ORDER_BEFORE_HUD = 1
local STICK_DEAD_ZONE, MOUSE_CAMERA_SPEED_ADJUST = 28, 0.1
local MIN_Y, MAX_Y, MIN_X, MAX_X = -40.0, 40.0, -70.0, 70.0
local MAX_FOV, MIN_FOV = 10.0, 65.0
local ZOOM_SPEED, SPEED_MULTIPLIER = 1.0, 50.0
local HOME_OFFSET = 0.34                                   -- fHomeTelescopeOffset
local LOCATE = vector3(1.2, 1.2, 1.2)

local N = {
    initPc = 0x9E4A185A00C358E1, shutdownPc = 0x027F803A942FB98F,          -- INIT_ / SHUTDOWN_PC_SCRIPTED_CONTROLS
    multiheadFade = 0x10B0B2BEC7FAA911, multiheadUp = 0x131A54781ECD3789,  -- SET_CUTSCENE_MULTIHEAD_FADE, IS_MULTIHEAD_FADE_UP
    compTag = 0x7796B21B76221BC5,                                          -- DOES_CURRENT_PED_COMPONENT_HAVE_RESTRICTION_TAG
    hasTag = 0x341DE7ED1D2A1BFD,                                           -- DOES_SHOP_PED_APPAREL_HAVE_RESTRICTION_TAG
    shopComponent = 0x74C0E2A57EC66760,                                    -- GET_SHOP_PED_COMPONENT
}
local SHOP_PED_COMPONENT, SHOP_PED_PROP = 0, 1

-- T.stage: 'off' (out of range) | 'waitForPlayer' | 'grabPlayer' | 'playEnter' | 'runScope'
local T = { stage = 'off' }
Prop.telescopeBusy = false                                 -- walking in until the exit (weapon away, circles off)
Prop.noInteractionMenu = false                             -- their DISABLE_INTERACTION_MENU

local function u(v) return (v or 0) & 0xFFFFFFFF end
local function truthy(r) return r == true or r == 1 end

local function shopItem(hash)
    local buf = string.rep('\0', 256)
    Citizen.InvokeNative(N.shopComponent, hash, buf)
    return (string.unpack('<i4', buf, 25)), (string.unpack('<i4', buf, 33))
end

local function hasTag(hash, tag, kind)
    return truthy(Citizen.InvokeNative(N.hasTag, hash, GetHashKey(tag), kind, Citizen.ReturnResultAnyway()))
end

local function isMale(ped) return GetEntityModel(ped) == GetHashKey('mp_m_freemode_01') end

--- SET_MULTIHEAD_SAFE: the side monitors' blinders (PC only).
local function multiheadSafe(on, instant)
    if truthy(Citizen.InvokeNative(N.multiheadUp, Citizen.ReturnResultAnyway())) ~= on then
        Citizen.InvokeNative(N.multiheadFade, on, instant == true, true, false)
    end
end

local function pcControls(on)
    if on and not T.pc then
        Citizen.InvokeNative(N.initPc, 'Ob_Telescope')
        T.pc = true
    elseif not on and T.pc then
        Citizen.InvokeNative(N.shutdownPc)
        T.pc = false
    end
end

local function helpShown(label)
    BeginTextCommandIsThisHelpMessageBeingDisplayed(label)
    return truthy(EndTextCommandIsThisHelpMessageBeingDisplayed(0))
end

-- ---- the gear (grabPlayer's MP block and its restoring) -----------------------------------------------

--- IS_ITEM_A_HELMET for the head prop: the base helmets (16-18) or a HELMET-tagged DLC hat.
local function wearingHelmet(ped)
    local d = GetPedPropIndex(ped, 0)
    if d < 0 then return false end
    if d >= 16 and d <= 18 then return true end
    return hasTag(u(GetHashNameForProp(ped, 0, d, GetPedPropTextureIndex(ped, 0))), 'HELMET', SHOP_PED_PROP)
end

--- Their hair re-applied from MP_STAT_CHAR_FM_STORED_HAIRDO: here the character's saved hair (illenium's saved
--- appearance, what the barber last sold), asked of the server in its own thread so no frame is missed.
local function reapplyHair(ped)
    CreateThread(function()
        local ok, look = pcall(lib.callback.await, 'illenium-appearance:server:getAppearance', false)
        if not ok or type(look) ~= 'table' or not DoesEntityExist(ped) then return end
        for _, c in ipairs(look.components or {}) do
            if c.component_id == 2 and c.drawable and c.drawable >= 0 then
                SetPedComponentVariation(ped, 2, c.drawable, c.texture or 0, 0)
            end
        end
    end)
end

--- RESET_PLAYER_HEAD_BLEND_TO_NORM: the saved head blend put back if the head isn't it (their stats: here the
--- saved appearance's headBlend). Reached only when the goggles' mask was still on, which the telescope's own
--- BERD_FMM_0_0 before it rules out; ported for whoever calls it next.
local function resetHeadBlend(ped)
    CreateThread(function()
        local ok, look = pcall(lib.callback.await, 'illenium-appearance:server:getAppearance', false)
        local b = ok and type(look) == 'table' and look.headBlend
        if not b or not DoesEntityExist(ped) then return end
        local cur = exports['illenium-appearance']:getPedHeadBlend(ped)
        local same = true
        for _, k in ipairs({ 'shapeFirst', 'shapeSecond', 'shapeThird', 'skinFirst', 'skinSecond', 'skinThird' }) do
            if (cur[k] or 0) ~= (b[k] or 0) then same = false end
        end
        for _, k in ipairs({ 'shapeMix', 'skinMix', 'thirdMix' }) do
            if math.abs((cur[k] or 0) - (b[k] or 0)) > 0.001 then same = false end
        end
        if same then return end                                    -- "Head already set to normal"
        SetPedHeadBlendData(ped, b.shapeFirst or 0, b.shapeSecond or 0, b.shapeThird or 0, b.skinFirst or 0,
            b.skinSecond or 0, b.skinThird or 0, (b.shapeMix or 0) + 0.0, (b.skinMix or 0) + 0.0,
            (b.thirdMix or 0) + 0.0, false)
    end)
end

--- REMOVE_MP_HEIST_GEAR(HEIST_GEAR_NIGHTVISION): the goggles' mask and hair items off (the hair item gives the
--- character's own hair back, the mask the head blend), then ENABLE_NIGHTVISION(VISUALAID_OFF): night vision
--- and thermal off, silently.
local function removeNightVision(ped)
    local sex = isMale(ped) and 'M' or 'F'
    local hair, berd = false, false
    for comp, name in pairs({ [1] = ('DLC_MP_HEIST_%s_BERD_0_0'):format(sex), [2] = ('DLC_MP_HEIST_%s_HAIR_0_0'):format(sex) }) do
        local d, t = shopItem(GetHashKey(name))
        if d and d >= 0 and GetPedDrawableVariation(ped, comp) == d and GetPedTextureVariation(ped, comp) == t then
            if comp == 1 then berd = true else hair = true end
            SetPedComponentVariation(ped, comp, 0, 0, 0)
        end
    end
    if hair then reapplyHair(ped) end
    if berd then resetHeadBlend(ped) end
    if truthy(GetRequestingnightvision()) or truthy(GetUsingnightvision()) then SetNightvision(false) end
    if truthy(GetUsingseethrough()) then SetSeethrough(false) end
end

--- SWAP_CHEM_SUIT_HOOD_FOR_ALTERNATE: a hazmat hood up goes down, down goes up. True if it swapped.
local function swapHood(ped)
    local tex = GetPedTextureVariation(ped, 8)
    local hash = u(GetHashNameForComponent(ped, 8, GetPedDrawableVariation(ped, 8), tex))
    if not hasTag(hash, 'HAZ_HOOD', SHOP_PED_COMPONENT) then return false end
    local male = isMale(ped)
    local up = hasTag(hash, 'HOOD_UP', SHOP_PED_COMPONENT)
    if not up and not hasTag(hash, 'HOOD_DOWN', SHOP_PED_COMPONENT) then return false end
    -- GET_CHEMSUIT_HOOD_VARIATION(bHoodUp = not up)
    local name
    if male then name = up and 'DLC_MP_HEIST_M_SPECIAL_6_0' or 'DLC_MP_HEIST_M_SPECIAL_7_0'
    else name = up and 'DLC_MP_HEIST_F_SPECIAL_10_0' or 'DLC_MP_HEIST_F_SPECIAL_11_0' end
    local d = shopItem(GetHashKey(name))
    SetPedComponentVariation(ped, 8, d, tex, 0)
    return true
end

local function hoodUp(ped)
    local hash = u(GetHashNameForComponent(ped, 8, GetPedDrawableVariation(ped, 8), GetPedTextureVariation(ped, 8)))
    return hasTag(hash, 'HAZ_HOOD', SHOP_PED_COMPONENT) and hasTag(hash, 'HOOD_UP', SHOP_PED_COMPONENT)
end

local function stripGear(ped)
    SetPedComponentVariation(ped, 1, 0, 0, 0)                                   -- BERD_FMM_0_0
    if wearingHelmet(ped) then ClearPedProp(ped, 0) end
    removeNightVision(ped)
    if truthy(Citizen.InvokeNative(N.compTag, ped, 7, GetHashKey('PILOT_SUIT'), Citizen.ReturnResultAnyway())) then
        SetPedComponentVariation(ped, 7, 0, 0, 0)
    end
    if hoodUp(ped) then
        swapHood(ped)
        T.swappedHood = true
    end
end

local function restoreGear(ped)
    if T.swappedHood then
        swapHood(ped)
        T.swappedHood = false
    end
    if T.helmet and T.helmet[1] >= 0 then
        SetPedPropIndex(ped, 0, T.helmet[1], T.helmet[2], true)
    end
    T.helmet = nil
    if T.mask then SetPedComponentVariation(ped, 1, T.mask[1], T.mask[2], 0) end
    T.mask = nil
end

-- ---- checks -------------------------------------------------------------------------------------------

--- IS_PLAYER_OK (network game): alive, not ragdolling, not taking damage.
local function playerOk()
    local ped = PlayerPedId()
    if IsEntityDead(ped) or IsPedRagdoll(ped) then return false end
    if HasEntityBeenDamagedByAnyObject(ped) or HasEntityBeenDamagedByAnyPed(ped) or HasEntityBeenDamagedByAnyVehicle(ped) then
        ClearEntityLastDamageEntity(ped)
        return false
    end
    return true
end

local function at(entity, p, size)
    return IsEntityAtCoord(entity, p.x, p.y, p.z, size.x + 0.0, size.y + 0.0, size.z + 0.0, false, true, 0)
end

--- Living peds other than the player at p within size (their GET_PED_NEARBY_PEDS loops).
local function pedAt(p, size)
    local me = PlayerPedId()
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= me and not IsPedInjured(ped) and #(GetEntityCoords(ped) - p) < 6.0 and at(ped, p, size) then return true end
    end
    return false
end

--- IS_AREA_CLEAR_OF_OBSTRUCTION: no car within 3 m, the player's last car not within 3 m, nobody at the spot.
local function areaClear(p)
    if GetRandomVehicleInSphere(p.x, p.y, p.z, 3.0, 0, 2 | 4) ~= 0 then return false end
    local last = GetPlayersLastVehicle()
    if last ~= 0 and DoesEntityExist(last) and at(last, p, vector3(3.0, 3.0, 3.0)) then return false end
    return not pedAt(p, vector3(0.5, 0.5, 1.0))
end

local function fallen(o)
    local r = GetEntityRotation(o, 2)
    return r.x < -5.0 or r.x > 5.0 or r.y < -5.0 or r.y > 5.0
end

--- CAN_PLAYER_START_CUTSCENE / CAN_PLAYER_USE_TELESCOPE, ours: no other apartment activity, menu or shop running.
local function free()
    return not Prop.activityRunning and not Prop.restBusy and not Prop.tvBusy and not Prop.radioBusy
        and not Menu.isOpen() and not LocalPlayer.state.invBusy
end

-- ---- the camera ---------------------------------------------------------------------------------------

--- GET_CAM_POS_AND_ROTATION_FOR_SCOPE (domestic).
local function camPosRot()
    local o = T.scope
    local _, max = GetModelDimensions(GetEntityModel(o))
    local rot = GetEntityRotation(o, 2)
    local z = rot.z - 270.0
    if z < 0 then z = z + 360.0 end
    T.lookRot = vector3(rot.x, rot.y, z)
    T.lookPos = GetOffsetFromEntityInWorldCoords(o, -HOME_OFFSET, 0.0, max.z + 0.2)
end

local function cleanUpCamera()
    ClearHelp(true)
    RenderScriptCams(false, false, 0, true, false)
    if T.cam then
        if IsCamActive(T.cam) then SetCamActive(T.cam, false) end
        DestroyCam(T.cam, false)
        T.cam = nil
    end
    SetGameplayCamRelativeHeading(0.0)
    ClearTimecycleModifier()
    PopTimecycleModifier()
    if not Drunk.isDrunk() then ClearTimecycleModifier() end
end

local function setUpCamera()
    T.cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', T.lookPos.x, T.lookPos.y, T.lookPos.z, T.lookRot.x, T.lookRot.y,
        T.lookRot.z, MIN_FOV, true, 2)
    SetCamNearClip(T.cam, 0.1)
    SetCamControlsMiniMapHeading(T.cam, true)
    SetScriptGfxDrawOrder(GFX_ORDER_BEFORE_HUD)
    PushTimecycleModifier()
    DrawScaleformMovieFullscreen(T.movie, 0, 0, 0, 255, 0)
    SetTimecycleModifier('telescope')
    RenderScriptCams(true, false, 0, true, false)
end

--- HAS_MOUSE_JUST_MOVED: the cursor moved within the last 200 ms.
local function mouseJustMoved()
    local x, y = GetDisabledControlNormal(FRONTEND, C.CURSOR_X), GetDisabledControlNormal(FRONTEND, C.CURSOR_Y)
    if x ~= T.mouseX or y ~= T.mouseY then
        T.mouseX, T.mouseY = x, y
        if not T.mouseTimer then T.mouseTimer = GetGameTimer() end
    end
    if T.mouseTimer then
        if GetGameTimer() - T.mouseTimer >= 200 then
            T.mouseTimer = nil
            return false
        end
        return true
    end
    return false
end

local function play(id, name)
    PlaySoundFromEntity(id, name, T.scope, SOUNDSET, false, 0)
    T.plays = T.plays or {}
    T.plays[name] = (T.plays[name] or 0) + 1                   -- dev: devTelescope().plays
end
local function finished(id) return truthy(HasSoundFinished(id)) end

--- GET_CONTROL_VALUE_OF_ANALOGUE_STICKS_UNBOUND: -127..127 (the disabled value: player control is off).
local function stick(control) return math.floor(GetDisabledControlUnboundNormal(FRONTEND, control) * 127.0) end

local function runCamera()
    if not T.cam or not IsCamActive(T.cam) or IsPlayerSwitchInProgress() then return end
    UseScriptCamForAmbientPopulationOriginThisFrame(true, false)
    SetAmbientVehicleRangeMultiplierThisFrame(8.0)
    SetScriptGfxDrawOrder(GFX_ORDER_BEFORE_HUD)
    SetScriptGfxDrawBehindPausemenu(true)
    DrawScaleformMovieFullscreen(T.movie, 0, 0, 0, 255, 0)
    if IsPauseMenuActive() then return end
    local s = T.snd
    local kbm = IsUsingKeyboard(PLAYER)
    local leftY, rightX, rightY = stick(C.LEFT_Y), stick(C.RIGHT_X), stick(C.RIGHT_Y)
    if not IsLookInverted() then rightY = -rightY end
    if kbm then
        rightX = math.floor(GetDisabledControlUnboundNormal(FRONTEND, C.LOOK_LR) * 127.0)
        rightY = math.floor(GetDisabledControlUnboundNormal(FRONTEND, C.LOOK_UD) * 127.0)
    end
    local dz2 = (128 - STICK_DEAD_ZONE) * (128 - STICK_DEAD_ZONE)
    local temp
    local playTurn, playZoom = true

    -- up and down
    if rightY > STICK_DEAD_ZONE or rightY < -STICK_DEAD_ZONE or kbm then
        temp = rightY + 0.0
        if kbm then
            temp = temp * -MOUSE_CAMERA_SPEED_ADJUST
        else
            temp = temp * temp / dz2
            if rightY < 0 then temp = -temp end
        end
        temp = temp * T.camSpeed
        T.changeY = T.changeY + temp
        if finished(s.turnVert) and not T.hitVert and not kbm then play(s.turnVert, 'Turn') end
        if finished(s.turnVert) and not T.hitVert and kbm and mouseJustMoved() then play(s.turnVert, 'Turn') end
        if not finished(s.turnVert) and kbm and not mouseJustMoved() then StopSound(s.turnVert) end
        playTurn = true
        if T.changeY < MIN_Y then T.changeY, playTurn = MIN_Y, false end
        if T.changeY > MAX_Y then T.changeY, playTurn = MAX_Y, false end
        if T.changeY ~= MIN_Y and T.changeY ~= MAX_Y then T.hitVert = false end
    else
        if not finished(s.turnVert) then StopSound(s.turnVert) end
        if T.changeY ~= MIN_Y and T.changeY ~= MAX_Y then T.hitVert = false end
    end
    -- (PLAY_SQUEAK when turning is for their public telescopes only)
    if not playTurn and not finished(s.turnVert) and not T.hitVert then
        StopSound(s.turnVert)
        play(s.turnLimit, 'Turn_Limit')
        T.hitVert = true
    end

    -- left and right
    if rightX > STICK_DEAD_ZONE or rightX < -STICK_DEAD_ZONE or kbm then
        temp = rightX + 0.0
        if kbm then
            temp = temp * -MOUSE_CAMERA_SPEED_ADJUST
        else
            temp = temp * temp / dz2
            if rightX > 0 then temp = -temp end
        end
        temp = temp * T.camSpeed
        T.changeX = T.changeX + temp
        if finished(s.turnHori) and not T.hitHori and not kbm then play(s.turnHori, 'Turn') end
        if finished(s.turnHori) and not T.hitHori and kbm and mouseJustMoved() then play(s.turnHori, 'Turn') end
        -- Theirs stops the sound here only when it has already finished (HAS_SOUND_FINISHED, not NOT): with the
        -- mouse a sideways Turn plays to its end. Kept as theirs.
        if finished(s.turnHori) and kbm and not mouseJustMoved() then StopSound(s.turnHori) end
        playTurn = true
        if T.changeX < MIN_X then T.changeX, playTurn = MIN_X, false end
        if T.changeX > MAX_X then T.changeX, playTurn = MAX_X, false end
        if T.changeX ~= MIN_X and T.changeX ~= MAX_X then T.hitHori = false end
    else
        if not finished(s.turnHori) then StopSound(s.turnHori) end
        if T.changeX ~= MIN_X and T.changeX ~= MAX_X then T.hitHori = false end
        playTurn = false
    end
    if not playTurn and not finished(s.turnHori) and not T.hitHori then
        StopSound(s.turnHori)
        play(s.turnLimit, 'Turn_Limit')
        T.hitHori = true
    end

    -- zoom in and out
    if leftY > STICK_DEAD_ZONE or leftY < -STICK_DEAD_ZONE then
        temp = (leftY + 0.0) * leftY / dz2 * ZOOM_SPEED
        if leftY < 0 then temp = -temp end
        if finished(s.zoom) and not T.hitZoom then play(s.zoom, 'Zoom') end
        playZoom = true
        T.zoom = T.zoom + temp
        if T.zoom < MAX_FOV then T.zoom, playZoom = MAX_FOV, false end
        if T.zoom > MIN_FOV then T.zoom, playZoom = MIN_FOV, false end
        if T.zoom ~= MAX_FOV and T.zoom ~= MIN_FOV then T.hitZoom = false end
    else
        if T.zoom ~= MAX_FOV and T.zoom ~= MIN_FOV then T.hitZoom = false end
        playZoom = false
    end
    if not playZoom and not finished(s.zoom) and not T.hitZoom then
        StopSound(s.zoom)
        play(s.zoomLimit, 'Zoom_Limit')
        T.hitZoom = true
    end

    -- INPUT_SCRIPT_RB: everything to 0 (their zoom too, so the field of view falls back to 65 and turning stops
    -- until the stick zooms again: theirs)
    if IsControlJustPressed(PLAYER, C.SCRIPT_RB) then T.changeX, T.changeY, T.zoom = 0.0, 0.0, 0.0 end
    SetCamRot(T.cam, T.lookRot.x + T.changeY, T.lookRot.y, T.lookRot.z + T.changeX, 2)
    T.camSpeed = T.zoom / SPEED_MULTIPLIER
    SetCamFov(T.cam, T.zoom > 0 and T.zoom or MIN_FOV)
end

-- ---- the stages ---------------------------------------------------------------------------------------

local function using(on)
    T.using = on                                          -- MPGlobalsAmbience.bUsingTelescope
    Prop.telescopeBusy = on
end

--- The way back used when the walk in fails or the player moves off mid-use (no gear restored: theirs).
local function giveBack(ped)
    Prop.noInteractionMenu = false                         -- ENABLE_INTERACTION_MENU
    SetPlayerControl(PlayerId(), true, 0)
    multiheadSafe(false)
    using(false)
    pcControls(false)
    SetCurrentPedWeapon(ped, T.weapon or GetHashKey('WEAPON_UNARMED'), true)
end

local function waitForPlayer(buyPos)
    local ped = PlayerPedId()
    if not playerOk() or not free() then return end
    if not (at(ped, buyPos, LOCATE) and not IsPedInAnyVehicle(ped, false) and areaClear(buyPos)
        and GetInteriorFromEntity(ped) == GetInteriorFromEntity(T.scope) and not fallen(T.scope)
        and not pedAt(buyPos, LOCATE)) then return end
    if not (IsPlayerPlaying(PlayerId()) and IsPlayerControlOn(PlayerId())) then return end
    if IsPauseMenuActive() or IsEntityPlayingAnim(ped, DICT, EXIT, 3) then return end
    BeginTextCommandDisplayHelp('TELEHOME')
    EndTextCommandDisplayHelp(0, false, false, -1)
    if not (IsControlJustPressed(PLAYER, C.CONTEXT) and RequestAmbientAudioBank(BANK, false, -1)) then return end
    T.helmet = { GetPedPropIndex(ped, 0), GetPedPropTextureIndex(ped, 0) }
    T.mask = { GetPedDrawableVariation(ped, 1), GetPedTextureVariation(ped, 1) }
    ClearHelp(true)
    camPosRot()
    local sp = GetEntityCoords(T.scope)
    local heading = GetEntityHeading(T.scope)
    local start = GetAnimInitialOffsetPosition(DICT, ENTER, sp.x, sp.y, sp.z, 0.0, 0.0, heading, 0.0, 2)
    local rot = GetAnimInitialOffsetRotation(DICT, ENTER, sp.x, sp.y, sp.z, 0.0, 0.0, heading, 0.0, 2)
    multiheadSafe(true, true)
    TaskGoStraightToCoord(ped, start.x, start.y, start.z, PEDMOVE_WALK, DEFAULT_TIME_BEFORE_WARP, rot.z, 0.05)
    Prop.noInteractionMenu = true                          -- DISABLE_INTERACTION_MENU
    SetPlayerControl(PlayerId(), false, SPC_ALLOW_PLAYER_DAMAGE)
    using(true)
    if GetFollowPedCamViewMode() == 4 then
        local me = GetEntityCoords(ped)
        SetPedDesiredHeading(ped, GetHeadingFromVector_2d(sp.x - me.x, sp.y - me.y))
        ForcePedMotionState(ped, MS_AIMING, false, 0, false)
        SetPedResetFlag(ped, PRF_ForcePedToStrafe, true)
    end
    local _, weapon = GetCurrentPedWeapon(ped, true)
    T.weapon = weapon
    SetCurrentPedWeapon(ped, GetHashKey('WEAPON_UNARMED'), true)
    SetPedStealthMovement(ped, false, 'DEFAULT_ACTION')
    T.timerA = GetGameTimer()
    T.stage = 'grabPlayer'
    pcControls(true)
end

local function grabPlayer()
    local ped = PlayerPedId()
    if not playerOk() then
        ClearPedTasks(ped)
        giveBack(ped)
        T.stage = 'waitForPlayer'
        return
    end
    local sp = GetEntityCoords(T.scope)
    if GetFollowPedCamViewMode() == 4 then
        local me = GetEntityCoords(ped)
        SetPedDesiredHeading(ped, GetHeadingFromVector_2d(sp.x - me.x, sp.y - me.y))
        SetPedResetFlag(ped, PRF_ForcePedToStrafe, true)
    end
    if GetScriptTaskStatus(ped, TASK_GO_STRAIGHT) == FINISHED_TASK then
        DisableControlAction(PLAYER, C.SELECTOR, true)      -- DISABLE_SELECTOR_THIS_FRAME
        local r = GetEntityRotation(T.scope, 2)
        TaskPlayAnimAdvanced(ped, DICT, ENTER, sp.x, sp.y, sp.z, r.x, r.y, r.z, REALLY_SLOW_BLEND_IN, 0.1, -1, ENTER_FLAGS, 0.0, 2, 0)
        T.stage = 'playEnter'
        stripGear(ped)
    elseif GetGameTimer() - T.timerA > 2500 then
        ClearPedTasks(ped)
        giveBack(ped)
        multiheadSafe(false)
        T.stage = 'waitForPlayer'
    end
end

local function playEnter()
    local ped = PlayerPedId()
    if GetScriptTaskStatus(ped, TASK_PLAY_ANIM) ~= FINISHED_TASK then return end
    local sp, r = GetEntityCoords(T.scope), GetEntityRotation(T.scope, 2)
    TaskPlayAnimAdvanced(ped, DICT, IDLE, sp.x, sp.y, sp.z, r.x, r.y, r.z, REALLY_SLOW_BLEND_IN, 0.1, -1,
        ENTER_FLAGS | AF_LOOPING, 0.0, 2, 0)
    setUpCamera()
    runCamera()
    T.stage = 'runScope'
end

local function resetScope()
    local ped = PlayerPedId()
    restoreGear(ped)
    StopSound(T.snd.turnVert)
    StopSound(T.snd.turnHori)
    StopSound(T.snd.zoom)
    if RequestAmbientAudioBank(BANK, false, -1) then ReleaseAmbientAudioBank() end
    cleanUpCamera()
    TaskPlayAnim(ped, DICT, EXIT, REALLY_SLOW_BLEND_IN, SLOW_BLEND_OUT, -1, AF_HIDE_WEAPON, 0.0, false, false, false)
    Prop.noInteractionMenu = false
    SetPlayerControl(PlayerId(), true, 0)
    multiheadSafe(false)
    using(false)
    SetCurrentPedWeapon(ped, T.weapon or GetHashKey('WEAPON_UNARMED'), true)
    if helpShown('TELEUSE') then ClearHelp(true) end
    pcControls(false)
    T.stage = 'waitForPlayer'
end

local function runScope(buyPos)
    local ped = PlayerPedId()
    DisableControlAction(FRONTEND, C.PAUSE_ALT, true)
    if playerOk() and at(ped, buyPos, vector3(1.0, 1.0, 1.5)) then
        DisableControlAction(PLAYER, C.SELECTOR, true)
        runCamera()
        if not helpShown('TELEUSE') then
            BeginTextCommandDisplayHelp('TELEUSE')                 -- PRINT_HELP_FOREVER
            EndTextCommandDisplayHelp(0, true, true, -1)
        end
        if IsControlJustPressed(FRONTEND, C.CONTEXT) or IsDisabledControlJustReleased(FRONTEND, C.PAUSE_ALT) or fallen(T.scope) then
            resetScope()
        end
    else
        cleanUpCamera()
        ClearPedTasks(ped)
        giveBack(ped)
        T.stage = 'waitForPlayer'
    end
end

-- ---- the script's life (their brain, ambCanRun, missionCleanup) ----------------------------------------

local function start(scope)
    T.scope = scope
    T.movie = RequestScaleformMovie('observatory_scope')
    RequestAnimDict(DICT)
    local t = GetGameTimer() + 10000
    while (not HasScaleformMovieLoaded(T.movie) or not HasAnimDictLoaded(DICT)) and GetGameTimer() < t do
        HintAmbientAudioBank(BANK, false, -1)
        Wait(0)
    end
    T.snd = { turnVert = GetSoundId(), turnHori = GetSoundId(), turnLimit = GetSoundId(), zoom = GetSoundId(),
        zoomLimit = GetSoundId() }
    T.changeX, T.changeY, T.zoom = 0.0, 0.0, MIN_FOV
    T.camSpeed = T.zoom / SPEED_MULTIPLIER
    T.hitVert, T.hitHori, T.hitZoom = false, false, false
    T.mouseX = GetDisabledControlNormal(FRONTEND, C.CURSOR_X)
    T.mouseY = GetDisabledControlNormal(FRONTEND, C.CURSOR_Y)
    camPosRot()
    T.stage = 'waitForPlayer'
end

local function cleanup()
    local ped = PlayerPedId()
    Prop.noInteractionMenu = false
    if helpShown('TELEHOME') then ClearHelp(true) end
    restoreGear(ped)
    if T.cam then cleanUpCamera() end
    if T.movie then SetScaleformMovieAsNoLongerNeeded(T.movie) end
    using(false)
    pcControls(false)
    for _, id in pairs(T.snd or {}) do StopSound(id) ReleaseSoundId(id) end
    RemoveAnimDict(DICT)
    T = { stage = 'off' }
end

local function inside()
    local state = LocalPlayer.state.pdProperty
    return state and state.part == 'house' and Prop.me.stage == 'inside'
end

CreateThread(function()
    while true do
        local sleep = 500
        local ped = PlayerPedId()
        if T.stage == 'off' then
            if inside() then
                local p = GetEntityCoords(ped)
                local o = GetClosestObjectOfType(p.x, p.y, p.z, RANGE, MODEL, false, false, false)
                if o ~= 0 then start(o) end
            end
        elseif not DoesEntityExist(T.scope) or #(GetEntityCoords(ped) - GetEntityCoords(T.scope)) > RANGE or not inside() then
            -- (theirs can't leave the range mid-use: runScope lets go 1 m off the spot; ours also when the
            -- property is left another way, so control comes back here)
            if T.stage ~= 'waitForPlayer' then ClearPedTasks(ped) giveBack(ped) end
            cleanup()
        else
            sleep = 0
            FreezeEntityPosition(T.scope, true)
            local buyPos = GetOffsetFromEntityInWorldCoords(T.scope, 1.14, 0.02, 0.0)
            T.buyPos = buyPos
            if IsPlayerPlaying(PlayerId()) then
                if T.stage == 'waitForPlayer' then waitForPlayer(buyPos)
                elseif T.stage == 'grabPlayer' then grabPlayer()
                elseif T.stage == 'playEnter' then playEnter()
                elseif T.stage == 'runScope' then runScope(buyPos) end
            elseif T.cam then
                cleanUpCamera()
            end
            if T.using and Prop.phoneOff then Prop.phoneOff() end
        end
        Wait(sleep)
    end
end)

AddEventHandler('pd_core:client:localPlayerDied', function()
    if T.stage ~= 'off' and T.stage ~= 'waitForPlayer' then
        if T.cam then cleanUpCamera() end
        giveBack(PlayerPedId())
        T.stage = 'waitForPlayer'
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() or T.stage == 'off' then return end
    if T.cam then cleanUpCamera() end
    if T.stage ~= 'waitForPlayer' then
        ClearPedTasks(PlayerPedId())
        SetPlayerControl(PlayerId(), true, 0)
        SetCurrentPedWeapon(PlayerPedId(), T.weapon or GetHashKey('WEAPON_UNARMED'), true)
    end
    restoreGear(PlayerPedId())
    pcControls(false)
end)

--- The telescope's floor spot for circles.lua, while one is in range.
function Prop.telescopeSpot()
    if T.stage == 'off' or not T.buyPos then return nil end
    return T.buyPos
end

exports('interactionBlocked', function() return Prop.noInteractionMenu == true end)

exports('devTelescope', function(what)
    if what == 'buyPos' then
        local p = T.buyPos
        return p and { x = p.x, y = p.y, z = p.z, h = T.scope and GetEntityHeading(T.scope) } or false
    end
    local cam = T.cam
    return {
        stage = T.stage, using = T.using == true, scope = T.scope ~= nil, changeX = T.changeX, changeY = T.changeY,
        zoom = T.zoom, fov = cam and GetCamFov(cam) or nil, interactionBlocked = Prop.noInteractionMenu,
        control = truthy(IsPlayerControlOn(PlayerId())), helmet = T.helmet, mask = T.mask,
        snd = T.snd and { turnVert = finished(T.snd.turnVert), turnHori = finished(T.snd.turnHori), zoom = finished(T.snd.zoom),
            turnLimit = finished(T.snd.turnLimit), zoomLimit = finished(T.snd.zoomLimit) },
        plays = T.plays,
    }
end)
