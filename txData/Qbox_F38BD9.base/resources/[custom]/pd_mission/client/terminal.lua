-- The hacks at a terminal (their PROCESS_HACKING_MINI_GAME and hacking_public.sch), full screen on the Hacking_PC movie:
--   HACK_COMPUTER   the Pacific Standard's vault: the laptop out of the bag, then BruteForce.exe, the eight-letter
--                   password one column at a time, with four lives and a minute;
--   HACK_COMPUTER2  the Humane Labs door: the phone held at the panel, then eight blocks to stop on the red line.
-- Out of lives or time, or stepping back, puts the kit away with nothing done: it is started over. The phone hack that
-- a mission's dialogue sets off is another one (client/hack.lua).

local Terminal = {}
M.games = M.games or {}
M.games.HACK_COMPUTER, M.games.HACK_COMPUTER2 = Terminal, Terminal

local LAPTOP = { dict = 'anim@heists@ornate_bank@hack', heels = 'anim@heists@ornate_bank@hack_heels', enter = 'hack_enter', off = vec3(0.0, 0.07, 0.0), turn = 0.0,
                 models = { bag = joaat('hei_p_m_bag_var22_arm_s'), laptop = joaat('hei_prop_hst_laptop'), card = joaat('hei_prop_heist_card_hack_02') } }
local PANEL = { dict = 'anim@heists@humane_labs@emp@hack_door', enter = 'hack_intro', off = vec3(0.0, 0.0, 0.0), turn = 100.0, models = { phone = joaat('prop_phone_ing_03') } }
local BONE_R_HAND = 28422
local SCENE_FLAGS = 4 | 1024 | 1 | 8 | 256 | 2048          -- don't interrupt, hide weapon, physics, abort stops, capsule, abort on death
local LOOP, STAY, OFFSET, KINEMATIC, HIDE, ABORT = 1, 8, 4096, 262144, 1048576, 16777216
local PERFORMING = 1
local TEXTURES = 'HACKING_PC_desktop_'                     -- 0 to 6
local BLOCKS, PINS = 'hackingNG', 'DLC_HEIST_BIOLAB_PREP_HACKING_SOUNDS'
local SCENE = 'DLC_HEIST_PACIFIC_BANK_HACK_PASSWORD_SCENE'
local WALLPAPER = 4                                        -- (WALL_GENERIC: no mission's rule asks for another)
local LEAVE = 5.0                                          -- further than this from the terminal: it is over
local INPUT_CONTEXT, ACCEPT, CANCEL, CURSOR_ACCEPT, DELETE = 51, 201, 202, 237, 214
local LOOK_X, LOOK_Y, CURSOR_X, CURSOR_Y = 1, 2, 239, 240
local LEFT_X, LEFT_Y = 218, 219
local STICK_GROUP = 20                                     -- INPUTGROUP_SCRIPT_LSTICK_ALL
-- A direction for the movie (its input event), by the keys and by the pad.
local ARROWS = { { 8, { 32, 172 }, 188 }, { 9, { 33, 173 }, 187 }, { 10, { 34, 174 }, 189 }, { 11, { 35, 175 }, 190 } }
-- Lives, the columns' speed and how it falls (one off it every 10 s / decay, to 20 at the least), by the object's difficulty.
local LEVEL = { easy = { 5, 25.0, 12 }, medium = { 4, 50.0, 7 }, hard = { 3, 90.0, 1 } }
local SLOWEST, MINUTE = 20.0, 60000
local WORDS = { 'PASSWORD', 'PETSNAME', 'DYNAMITE', 'BACKDOOR', 'MORPHEUS', 'CREAMPIE', 'WORMSIGN', 'UNLOCKED' }
-- What the movie answers to a press.
local MY_COMPUTER, DENIED, DRIVE, CONNECT, BRUTE, RIGHT, WRONG, AGAIN, SHUT, TICK = 4, 80, 81, 82, 83, 86, 87, 88, 89, 92
local POPUP_MIN, POPUP_MS = 500, 2500
-- The blocks: across the screen, how fast (a share of the way a second), where one counts and where it sits then.
local COLUMN_X = { 0.35, 0.39, 0.43, 0.47, 0.51, 0.55, 0.59, 0.63 }
local COLUMN_SPEED = { 0.02, 0.025, 0.03, 0.035, 0.04, 0.045, 0.048, 0.05 }
local EASE, PER_SECOND = 0.55, 25.0
local BOTTOM, TOP, LINE_FROM, LINE_TO, ON_LINE = 0.744, 0.4, 0.53, 0.6, 0.572
local LOCKOUT = 300
-- The sound a door unlocks with, by its model (their GET_DOOR_SOUND_FROM_MODEL_NAME).
local DOOR_SOUND = { [joaat('hei_v_ilev_bk_gate2_pris')] = 'Metal_Bar_Door', [joaat('hei_v_ilev_bk_gate_pris')] = 'Metal_Bar_Door', [joaat('v_ilev_bk_vaultdoor')] = 'vault',
                     [joaat('prop_biolab_g_door')] = 'Garage', [joaat('prop_gd_ch2_08')] = 'Garage', [joaat('v_ilev_ss_door01')] = 'Standard_Door',
                     [joaat('prop_lrggate_02_ld')] = 'Metal_Gate_Large', [joaat('prop_facgate_01')] = 'ChainLink', [joaat('prop_gate_airport_01')] = 'ChainLink',
                     [joaat('v_ilev_gb_vauldr')] = 'vault' }

local D                                                    -- the hack this player is at
local asked
local last = {}

local function help(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local function kitOf(i) return M.mission.objects[i + 1].minigame == 'HACK_COMPUTER' and LAPTOP or PANEL end

local function sound(name, set) PlaySoundFrontend(-1, name, set or 0, false) end

local function pressed(...)
    if IsPauseMenuActive() then return false end
    for _, c in ipairs({ ... }) do
        if IsDisabledControlJustPressed(2, c) then return true end
    end
    return false
end

local function keys() return IsUsingKeyboard(2) and true or false end

-- ---- the movie ----------------------------------------------------------------------------------------------------

--- One of its methods: numbers go as floats, as theirs do, strings as text labels.
local function call(d, name, ...)
    BeginScaleformMovieMethod(d.movie, name)
    for _, v in ipairs({ ... }) do
        if type(v) == 'number' then
            ScaleformMovieMethodAddParamFloat(v + 0.0)
        elseif type(v) == 'boolean' then
            ScaleformMovieMethodAddParamBool(v)
        else
            BeginTextCommandScaleformString(v)
            EndTextCommandScaleformString()
        end
    end
    EndScaleformMovieMethod()
end

local function event(d, code)
    BeginScaleformMovieMethod(d.movie, 'SET_INPUT_EVENT')
    ScaleformMovieMethodAddParamInt(code)
    EndScaleformMovieMethod()
end

--- A press whose answer comes a frame or more later (`answer`).
local function ask(d, name)
    BeginScaleformMovieMethod(d.movie, name)
    d.waiting = EndScaleformMovieMethodReturnValue()
end

local function answer(d)
    if not d.waiting or not IsScaleformMovieMethodReturnValueReady(d.waiting) then return nil end
    local v = GetScaleformMovieMethodReturnValueInt(d.waiting)
    d.waiting = nil
    return v
end

local function loop(d, name)
    d.loop = GetSoundId()
    PlaySoundFrontend(d.loop, name, 0, true)
end

local function hush(d)
    if d.loop then
        StopSound(d.loop)
        ReleaseSoundId(d.loop)
        d.loop = nil
    end
end

local function popup(d, label)
    if label then
        if d.popup then return end
        sound('HACKING_CLICK_BAD')
        call(d, 'OPEN_ERROR_POPUP', 1, label)
        d.popup = GetGameTimer()
    else
        call(d, 'OPEN_ERROR_POPUP', 0)
        d.popup = nil
    end
end

local function buttons(d)
    local sf = RequestScaleformMovie('instructional_buttons')
    d.buttons = sf
    if not HasScaleformMovieLoaded(sf) then return end
    local slots = { { GetControlInstructionalButton(2, keys() and CURSOR_ACCEPT or ACCEPT, true), 'HACK_SEL' }, { GetControlInstructionalButton(2, CANCEL, true), 'HACK_BAC' } }
    if d.kit == LAPTOP then slots[3] = { GetControlGroupInstructionalButton(2, STICK_GROUP, true), 'HACK_MOV' } end
    BeginScaleformMovieMethod(sf, 'CLEAR_ALL')
    EndScaleformMovieMethod()
    for n, slot in ipairs(slots) do
        BeginScaleformMovieMethod(sf, 'SET_DATA_SLOT')
        ScaleformMovieMethodAddParamInt(n - 1)
        ScaleformMovieMethodAddParamTextureNameString(slot[1])
        ScaleformMovieMethodAddParamTextureNameString(GetLabelText(slot[2]))
        EndScaleformMovieMethod()
    end
    BeginScaleformMovieMethod(sf, 'DRAW_INSTRUCTIONAL_BUTTONS')
    EndScaleformMovieMethod()
    DrawScaleformMovieFullscreen(sf, 255, 255, 255, 255, 0)
end

--- The desktop drawn for this frame, and the pointer moved.
local function draw(d)
    HideHudAndRadarThisFrame()
    ThefeedHideThisFrame()
    if not IsPauseMenuActive() then
        SetScriptGfxDrawOrder(4)                           -- (behind the HUD, which the buttons and the help are)
        DrawScaleformMovieFullscreen(d.movie, 255, 255, 255, 255, 0)
    end
    if keys() then
        local x, y = GetDisabledControlUnboundNormal(2, CURSOR_X), GetDisabledControlUnboundNormal(2, CURSOR_Y)
        if x ~= d.cx or y ~= d.cy then call(d, 'SET_CURSOR', x, y) end
        d.cx, d.cy = x, y
    elseif d.kit == LAPTOP then
        local dt = GetFrameTime()
        local x, y = GetDisabledControlNormal(2, LEFT_X) * 127.0 * 8.0 * dt, GetDisabledControlNormal(2, LEFT_Y) * 127.0 * 8.0 * dt
        if math.abs(x) > 1.0 or math.abs(y) > 1.0 then
            call(d, 'MOVE_CURSOR', x, y)
            if not d.moved or HasSoundFinished(d.moved) then
                d.moved = d.moved or GetSoundId()
                PlaySoundFrontend(d.moved, 'HACKING_MOVE_CURSOR', 0, true)
            end
        end
    end
    buttons(d)
end

-- ---- BruteForce.exe -----------------------------------------------------------------------------------------------

--- Along the columns: the arrows, or the mouse pushed one way (looked at every 0.15 s).
local function along(d)
    if keys() then
        local m = d.mouse
        m.x, m.y, m.n, m.t = m.x + GetDisabledControlNormal(2, LOOK_X), m.y + GetDisabledControlNormal(2, LOOK_Y), m.n + 1, m.t + GetFrameTime()
        if m.t > 0.15 then
            local x, y, moved = m.x / m.n, m.y / m.n, false
            if math.abs(y) < 0.2 and x ~= 0.0 then
                moved = true
                event(d, x < 0.0 and 10 or 11)
            end
            if math.abs(x) < 0.2 and y ~= 0.0 then
                moved = true
                event(d, y < 0.0 and 8 or 9)
            end
            if moved then sound('HACKING_MOVE_CURSOR') end
            d.mouse = { x = 0.0, y = 0.0, n = 0, t = 0.0 }
        end
    end
    for _, a in ipairs(ARROWS) do
        local hit
        if keys() then hit = pressed(a[2][1], a[2][2]) else hit = pressed(a[3]) end
        if hit then
            sound('HACKING_MOVE_CURSOR')
            event(d, a[1])
            break
        end
    end
end

local function columns(d)
    for n = 0, 7 do call(d, 'SET_COLUMN_SPEED', n, d.speed) end
end

local function startBrute(d)
    d.lives, d.speed = d.level[1], d.level[2]
    d.slowAt, d.clock, d.wrongAt = GetGameTimer(), GetGameTimer(), nil
    call(d, 'SET_LIVES', d.lives)
    call(d, 'SET_SPEED', d.speed)
    columns(d)
    call(d, 'OPEN_APP', 1)
    call(d, 'SET_ROULETTE_WORD', WORDS[math.random(#WORDS)])
    loop(d, 'HACKING_COUNTDOWN_CRACK_PASS')
    d.mouse = { x = 0.0, y = 0.0, n = 0, t = 0.0 }
    d.screen = 'brute'
end

local function lost(d)
    sound('HACKING_FAILURE')
    hush(d)
    call(d, 'SET_ROULETTE_OUTCOME', 0, 'LOSEBRUTE')
    return 'failed'
end

--- The desktop: My Computer, the drive, BruteForce.exe (HackConnect.exe isn't what this terminal wants).
local function desktop(d)
    if pressed(ACCEPT, CURSOR_ACCEPT) then sound('HACKING_CLICK') end
    if d.popup then
        local up = GetGameTimer() - d.popup
        if up > POPUP_MS or up > POPUP_MIN and pressed(ACCEPT, CURSOR_ACCEPT) then popup(d) end
        return
    end
    local click = answer(d)
    if click == DENIED then
        popup(d, 'ACCESSD')
    elseif d.screen == 'desktop' and click == MY_COMPUTER then
        d.screen = 'computer'
    elseif d.screen == 'computer' and click == DRIVE then
        d.screen = 'drive'
    elseif d.screen == 'drive' and click == CONNECT then
        popup(d, 'TRYBRUTE')
    elseif d.screen == 'drive' and click == BRUTE then
        return startBrute(d)
    end
    if d.waiting then return end
    if pressed(ACCEPT, CURSOR_ACCEPT) then
        ask(d, 'SET_INPUT_EVENT_SELECT')
    elseif pressed(CANCEL) then
        -- (a window at a time, as their tutorial has it: without it a player with a window open couldn't get up)
        if d.screen == 'desktop' then return 'left' end
        ask(d, 'SET_INPUT_EVENT_BACK')
        d.screen = d.screen == 'drive' and 'computer' or 'desktop'
    end
end

local function brute(d)
    local now = GetGameTimer()
    along(d)
    local rest = math.max(0, MINUTE - (now - d.clock))
    call(d, 'SET_COUNTDOWN', rest // 60000, rest % 60000 // 1000, rest % 1000)
    if now - d.slowAt > 10000 / d.level[3] and d.speed > SLOWEST then
        d.speed, d.slowAt = d.speed - 1.0, now
        columns(d)
    end
    if d.wrongAt and now - d.wrongAt > 500 then
        d.wrongAt = nil
        call(d, 'RESET_ROULETTE')
    end
    local click = answer(d)
    if click == RIGHT then
        sound('HACKING_CLICK_GOOD')
        call(d, 'SET_ROULETTE_OUTCOME', 1, 'WINBRUTE')
        sound('HACKING_SUCCESS')
        hush(d)
        return 'passed'
    elseif click == WRONG then
        if d.lives <= 1 then return lost(d) end
        sound('HACKING_CLICK_BAD')
        call(d, 'STOP_ROULETTE')
        d.wrongAt, d.lives = now, d.lives - 1
        call(d, 'SET_LIVES', d.lives)
    elseif click == TICK then
        sound('HACKING_CLICK')
    elseif click == AGAIN or click == SHUT then
        return 'failed'
    end
    if rest <= 0 then return lost(d) end
    if not d.waiting then
        if not IsPauseMenuActive() and (keys() and IsDisabledControlPressed(2, DELETE) or not keys() and pressed(CANCEL)) then
            call(d, 'CLOSE_APP')
            hush(d)
            d.screen = 'drive'
        elseif pressed(ACCEPT, CURSOR_ACCEPT) then
            ask(d, 'SET_INPUT_EVENT_SELECT')
        end
    end
end

-- ---- the blocks ---------------------------------------------------------------------------------------------------

local function newBlocks(d)
    d.at, d.lockedAt, d.columns, d.fails = 1, GetGameTimer(), {}, 0
    for n = 1, 8 do d.columns[n] = { where = 0.0, up = false, y = n <= 4 and TOP or 0.74 } end
end

local function pinSound(d, on, where)
    if on then
        if not d.pin then
            d.pin = GetSoundId()
            PlaySoundFrontend(d.pin, 'Pin_Movement', PINS, true)
        end
        SetVariableOnSound(d.pin, 'PinMovementY', where >= 0.5 and 2.0 * (1.0 - where) or 2.0 * where)
    elseif d.pin then
        StopSound(d.pin)
        ReleaseSoundId(d.pin)
        d.pin = nil
    end
end

local function blocks(d)
    local paused = IsPauseMenuActive()
    local dt = GetFrameTime()
    if not paused then DrawSprite(BLOCKS, 'DHMain', 0.5, 0.5, 0.731, 1.306, 0.0, 255, 255, 255, 255) end
    help(keys() and 'H1_HNG_KM' or 'H1_HNG')
    for n, c in ipairs(d.columns) do
        local step = COLUMN_SPEED[n] * EASE * PER_SECOND * dt
        if c.up then
            if c.where < 1.0 then c.where = c.where + step else c.up = false end
        elseif c.where > 0.0 then
            c.where = c.where - step
        else
            c.up = true
        end
        if not c.locked then
            local a = (1.0 - math.cos(c.where * math.pi)) * 0.5
            c.y = BOTTOM * (1.0 - a) + TOP * a
        end
    end
    pinSound(d, true, d.columns[d.at].where)
    if pressed(ACCEPT, CURSOR_ACCEPT) then
        local c = d.columns[d.at]
        if GetGameTimer() - d.lockedAt <= LOCKOUT then
            DrawSprite(BLOCKS, 'DHMain', 0.5, 0.5, 0.731, 1.306, 0.0, 255, 0, 0, 100)
            d.lockedAt = GetGameTimer()
            SetPadShake(0, 100, 100)
        elseif c.y >= LINE_FROM and c.y <= LINE_TO then
            c.locked, c.y = true, ON_LINE
            pinSound(d, false)
            sound('Pin_Good', PINS)
            if d.at == 8 then
                sound('Hack_Success', PINS)
                return 'passed'
            end
            d.at = d.at + 1
        else
            if d.at > 1 then
                pinSound(d, false)
                d.at = d.at - 1
                d.columns[d.at].locked = nil
            end
            DrawRect(0.5, 0.5, 4.0, 4.0, 255, 0, 0, 100)
            d.lockedAt, d.fails = GetGameTimer(), d.fails + 1
            SetPadShake(0, 100, 100)
            sound('Pin_Bad', PINS)
        end
    end
    if not paused then
        for n, c in ipairs(d.columns) do
            DrawSprite(BLOCKS, n == d.at and 'DHCompHi' or 'DHComp', COLUMN_X[n], c.y, 0.4, 0.4, 0.0, 255, 255, 255, 255)
        end
    end
    if pressed(CANCEL) then return 'left' end
end

-- ---- the scenes ---------------------------------------------------------------------------------------------------

local function phaseOf(scene)
    local id = scene and NetworkGetLocalSceneFromNetworkId(scene) or -1
    if id == -1 or not IsSynchronizedSceneRunning(id) then return nil end
    return GetSynchronizedScenePhase(id)
end

local function sceneAt(obj, kit)
    return GetOffsetFromEntityInWorldCoords(obj, kit.off.x, kit.off.y, kit.off.z), GetEntityHeading(obj) + kit.turn
end

--- Where the first clip starts, on the floor, and the way it faces.
local function startOf(obj, kit, dict)
    local at, turn = sceneAt(obj, kit)
    local p = GetAnimInitialOffsetPosition(dict, kit.enter, at.x, at.y, at.z, 0.0, 0.0, turn, 0.0, 2)
    local r = GetAnimInitialOffsetRotation(dict, kit.enter, at.x, at.y, at.z, 0.0, 0.0, turn, 0.0, 2)
    local ok, floor = GetGroundZFor_3dCoord(p.x, p.y, p.z + 0.5, false)
    return vec3(p.x, p.y, ok and p.z - floor < 2.5 and floor or p.z - 1.0), r.z
end

--- One clip of the laptop scene: the ped's, the card's and the laptop's, and the bag's where there is one.
local function laptopScene(ped, obj, props, dict, name, hold, looped, out)
    local at, turn = sceneAt(obj, LAPTOP)
    local scene = NetworkCreateSynchronisedScene(at.x, at.y, at.z, 0.0, 0.0, turn, 2, hold, looped, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, scene, dict, name, 8.0, out or -8.0, SCENE_FLAGS, 16, 1000.0, 0)
    NetworkAddEntityToSynchronisedScene(props.card, scene, dict, name .. '_card', 8.0, -8.0, 0)
    NetworkAddEntityToSynchronisedScene(props.laptop, scene, dict, name .. '_laptop', 8.0, -8.0, 0)
    if props.bag then NetworkAddEntityToSynchronisedScene(props.bag, scene, dict, name .. '_no_armour_bag', 8.0, -8.0, 0) end
    NetworkStartSynchronisedScene(scene)
    if props.bag then ForceEntityAiAndAnimationUpdate(props.bag) end
    return scene
end

local function introScene(ped, obj)
    local at, turn = sceneAt(obj, PANEL)
    local scene = NetworkCreateSynchronisedScene(at.x, at.y, at.z, 0.0, 0.0, turn, 2, true, false, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, scene, PANEL.dict, 'hack_intro', 4.0, -4.0, SCENE_FLAGS, 16, 1.5, 0)
    NetworkStartSynchronisedScene(scene)
    return scene
end

local function prop(model, ped)
    local at = GetEntityCoords(ped)
    local o = CreateObject(model, at.x, at.y, at.z, true, true, false)
    FreezeEntityPosition(o, true)
    SetEntityCollision(o, false, false)
    SetEntityInvincible(o, true)
    SetEntityVisible(o, false, false)
    local interior, room = GetInteriorFromEntity(ped), GetRoomKeyFromEntity(ped)
    if interior ~= 0 and room ~= 0 then ForceRoomForEntity(o, interior, room) end
    return o
end

local function phoneInHand(ped)
    local o = prop(PANEL.models.phone, ped)
    AttachEntityToEntity(o, ped, GetPedBoneIndex(ped, BONE_R_HAND), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
    return o
end

local function delete(props, name)
    local o = props[name]
    if o and DoesEntityExist(o) then
        if IsEntityAttached(o) then DetachEntity(o, false, false) end
        DeleteEntity(o)
    end
    props[name] = nil
end

local function seen(o) if o and DoesEntityExist(o) and not IsEntityVisible(o) then SetEntityVisible(o, true, false) end end

-- ---- the end, and the sequence ------------------------------------------------------------------------------------

local function phoneCamera(d, on)
    if on == (d.phoneCam or false) then return end
    d.phoneCam = on
    if on then
        CreateMobilePhone(0)
        CellCamActivate(true, true)
    else
        CellCamActivate(false, false)
        DestroyMobilePhone()
    end
end

--- The screen is done with: the world is back, with the kit still in hand.
local function closeScreen(d)
    hush(d)
    if d.columns then pinSound(d, false) end
    if d.moved then
        StopSound(d.moved)
        ReleaseSoundId(d.moved)
        d.moved = nil
    end
    StopAudioScene(SCENE)
    if d.up then
        d.up = nil
        M.hideBars, M.hideText = nil, nil
        SetScriptGfxDrawBehindPausemenu(false)
    end
    if d.movie then
        SetScaleformMovieAsNoLongerNeeded(d.movie)
        d.movie = nil
    end
    if d.buttons then
        SetScaleformMovieAsNoLongerNeeded(d.buttons)
        d.buttons = nil
    end
    for n = 0, 6 do SetStreamedTextureDictAsNoLongerNeeded(TEXTURES .. n) end
    SetStreamedTextureDictAsNoLongerNeeded(BLOCKS)
end

local function cleanup(d)
    local ped = PlayerPedId()
    closeScreen(d)
    phoneCamera(d, false)
    if d.faded then DoScreenFadeIn(0) end
    for _, name in ipairs({ 'card', 'laptop', 'phone', 'bag' }) do delete(d.props, name) end
    if d.dict then RemoveAnimDict(d.dict) end
    for _, m in pairs(d.kit.models) do SetModelAsNoLongerNeeded(m) end
    if not IsEntityDead(ped) then
        if d.bagOff then M.bag.on(ped) end
        if d.stage ~= 'assets' then ClearPedTasks(ped) end
        TaskClearLookAt(ped)
        SetPedCurrentWeaponVisible(ped, true, false, false, false)
        SetPedUsingActionMode(ped, true, -1, 'DEFAULT_ACTION')
    end
    SetEntityProofs(ped, false, false, false, false, false, false, false, false)
    LocalPlayer.state:set('invBusy', false, true)
    last = { i = d.i, result = d.result, stage = d.stage, lives = d.lives, fails = d.fails, ms = GetGameTimer() - d.began }
    if D == d then D = nil end
end

local function running(d)
    local s = M.state
    return s and s.phase == 'running' and s.attempt == d.attempt and DoesEntityExist(d.object)
end

--- One frame at the terminal: only the camera is the player's, and not that while the screen is up.
local function frame(d)
    Wait(0)
    if not running(d) or IsEntityDead(PlayerPedId()) then return false end
    DisableAllControlActions(0)
    for _, c in ipairs({ 245, 249 }) do EnableControlAction(0, c, true) end               -- the chat, the voice
    if not d.up then for _, c in ipairs({ 0, 1, 2 }) do EnableControlAction(0, c, true) end end
    DisablePlayerFiring(PlayerId(), true)
    if GetResourceState('pd_phone') == 'started' then exports.pd_phone:disableThisFrame() end
    return true
end

local function load(d)
    local deadline = GetGameTimer() + 10000
    d.movie = RequestScaleformMovieSkipRenderWhilePaused('Hacking_PC')
    RequestAnimDict(d.dict)
    for n = 0, 6 do RequestStreamedTextureDict(TEXTURES .. n, false) end
    RequestStreamedTextureDict(BLOCKS, false)
    for _, m in pairs(d.kit.models) do RequestModel(m) end
    while GetGameTimer() < deadline do
        if not frame(d) then return false end
        local ready = HasScaleformMovieLoaded(d.movie) and HasAnimDictLoaded(d.dict) and HasStreamedTextureDictLoaded(BLOCKS)
        for n = 0, 6 do ready = ready and HasStreamedTextureDictLoaded(TEXTURES .. n) end
        for _, m in pairs(d.kit.models) do ready = ready and HasModelLoaded(m) end
        if ready then return true end
    end
    return false
end

local function openScreen(d)
    d.up, d.screen = true, d.kit == LAPTOP and 'desktop' or 'blocks'
    M.hideBars, M.hideText = true, true
    SetScriptGfxDrawBehindPausemenu(true)
    call(d, 'SET_BACKGROUND', WALLPAPER)
    call(d, 'ADD_PROGRAM', GetIsWidescreen() and 7 or 8, 4, 'MyComputer')
    call(d, 'SET_LABELS', 'H_ICON_1', 'H_ICON_2', 'H_ICON_3', 'H_ICON_4', 'H_ICON_5', 'H_ICON_6')
    call(d, 'SET_LIVES', d.level[1], d.level[1])
    call(d, 'SET_SPEED', d.level[2])
    if d.kit == PANEL then
        newBlocks(d)
        call(d, 'SET_CURSOR_VISIBILITY', false)
    end
    StartAudioScene(SCENE)
    TriggerServerEvent('pd_mission:server:work', d.i, 'hacking', 'objects')
end

--- The hack itself, the player's hands going on under it: 'passed', 'failed' or 'left'.
local function play(d)
    openScreen(d)
    while true do
        if not frame(d) then return nil end
        local ped = PlayerPedId()
        if d.kit == LAPTOP then
            local phase = phaseOf(d.scene)
            if phase and phase > 0.99 and not IsEntityPlayingAnim(ped, d.dict, 'hack_loop', 3) then
                d.scene = laptopScene(ped, d.object, d.props, d.dict, 'hack_loop', false, true)
            end
        elseif (phaseOf(d.scene) or 0.0) > 0.99 and not IsEntityPlayingAnim(ped, d.dict, 'hack_loop', 3) then
            TaskPlayAnim(ped, d.dict, 'hack_loop', 8.0, -8.0, -1, OFFSET | HIDE | STAY | KINEMATIC | LOOP, 0.0, false, false, false)
        end
        draw(d)
        local result
        if d.screen == 'blocks' then
            result = blocks(d)
        elseif d.screen == 'brute' then
            result = brute(d)
        else
            result = desktop(d)
        end
        if not result and #(GetEntityCoords(ped) - GetEntityCoords(d.object)) > LEAVE then result = 'left' end
        if result then return result end
    end
end

local function unlockSound(rule)
    local team = M.mission.teams[M.state.team + 1]
    for _, door in ipairs(team.linkedDoors or {}) do
        local name = door.rule == rule and DOOR_SOUND[door.model]
        if name then PlaySoundFromCoord(-1, name, door.pos[1] + 0.0, door.pos[2] + 0.0, door.pos[3] + 0.0, 'HACKING_DOOR_UNLOCK_SOUNDS', true, 30, false) end
    end
end

local function pass(d)
    unlockSound(d.rule)
    d.told = true
    TriggerServerEvent('pd_mission:server:work', d.i, 'done', 'objects')
end

local function laptopIn(d, ped)
    d.props.bag = prop(LAPTOP.models.bag, ped)
    d.props.laptop = prop(LAPTOP.models.laptop, ped)
    d.props.card = prop(LAPTOP.models.card, ped)
    d.scene = laptopScene(ped, d.object, d.props, d.dict, 'hack_enter', true, false)
    local t0 = GetGameTimer()
    while true do
        if not frame(d) then return false end
        local phase, since = phaseOf(d.scene), GetGameTimer() - t0
        if not d.bagOff and (phase or since > 500) then
            M.bag.off(ped)
            d.bagOff = true
        elseif d.bagOff and HaveAllStreamingRequestsCompleted(ped) then
            seen(d.props.bag)
        end
        if phase then
            if phase > 0.227 then seen(d.props.card) end
            if phase > 0.714 then seen(d.props.laptop) end
            if phase > 0.932 then return true end
        end
        if since > 9000 then return true end
        if not phase and since > 1500 then return false end                               -- (knocked out of it)
    end
end

local function laptopOut(d, ped)
    d.scene = laptopScene(ped, d.object, d.props, d.dict, 'hack_exit', d.result ~= 'passed', false, -1.5)
    SetGameplayCamRelativePitch(0.0, 1.0)
    SetGameplayCamRelativeHeading(0.0)
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 8000 do
        if not frame(d) then return end
        local phase = phaseOf(d.scene)
        if not phase and GetGameTimer() - t0 > 600 then break end
        if d.result == 'passed' then
            if phase and phase > 0.6 and not d.told then pass(d) end
            if phase and phase > 0.99 then break end
        elseif phase and phase > 0.915 then
            break
        end
    end
    delete(d.props, 'card')
    delete(d.props, 'laptop')
    M.bag.on(ped)
    d.bagOff = nil
    ClearPedTasks(ped)
    t0 = GetGameTimer()
    while not HaveAllStreamingRequestsCompleted(ped) and GetGameTimer() - t0 < 2000 do
        if not frame(d) then return end
    end
    delete(d.props, 'bag')
end

local function phoneIn(d, ped)
    d.props.phone = phoneInHand(ped)
    d.scene = introScene(ped, d.object)
    local t0, camAt = GetGameTimer(), nil
    while true do
        if not frame(d) then return false end
        local phase, since = phaseOf(d.scene), GetGameTimer() - t0
        if phase and phase > 0.15 then seen(d.props.phone) end
        if not camAt then
            if phase and phase > 0.5 then
                camAt = GetGameTimer()
                phoneCamera(d, true)
            elseif not phase and since > 1500 or since > 6000 then
                return false
            end
        elseif not d.faded and GetGameTimer() - camAt > 1000 then
            d.faded = true
            DoScreenFadeOut(400)
        elseif d.faded and IsScreenFadedOut() then
            phoneCamera(d, false)
            DoScreenFadeIn(0)
            d.faded = nil
            return true
        end
    end
end

local function phoneOut(d, ped)
    TaskPlayAnim(ped, d.dict, 'hack_outro', 8.0, -8.0, -1, OFFSET | HIDE | KINEMATIC | STAY | ABORT, 0.0, false, false, false)
    PlaySoundFromEntity(-1, 'Hack_Success', ped, PINS, true, 20)
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 8000 do
        if not frame(d) then return end
        if IsEntityPlayingAnim(ped, d.dict, 'hack_outro', 3) then
            local at = GetEntityAnimCurrentTime(ped, d.dict, 'hack_outro')
            if at > 0.599 and d.props.phone and IsEntityVisible(d.props.phone) then SetEntityVisible(d.props.phone, false, false) end
            if at > 0.65 then break end
        elseif GetGameTimer() - t0 > 500 then
            break
        end
    end
    delete(d.props, 'phone')
    ClearPedTasks(ped)
    if d.result == 'passed' then pass(d) else sound('Hack_Failed', PINS) end
end

local function run(d)
    local ped = PlayerPedId()
    d.kit, d.props, d.stage = kitOf(d.i), {}, 'assets'
    d.attempt, d.rule = M.state.attempt, M.state.rules[tostring(M.state.team)]
    d.level = LEVEL[M.mission.objects[d.i + 1].hackDifficulty] or LEVEL.medium
    d.dict = d.kit.heels and M.heels(ped) and d.kit.heels or d.kit.dict
    LocalPlayer.state:set('invBusy', true, true)
    SetEntityProofs(ped, false, true, true, false, true, false, false, true)
    if not load(d) then return cleanup(d) end

    d.stage = 'walk'
    SetPedUsingActionMode(ped, false, -1, 'DEFAULT_ACTION')
    ClearPedTasks(ped)
    local to, heading = startOf(d.object, d.kit, d.dict)
    local function away() return #(GetEntityCoords(ped).xy - to.xy) end
    if away() > 0.2 then TaskGoStraightToCoord(ped, to.x, to.y, to.z, 1.0, 20000, heading, 0.1) else TaskAchieveHeading(ped, heading, 0) end
    TaskLookAtEntity(ped, d.object, -1, 2, 2)
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 6000 do
        if not frame(d) then return cleanup(d) end
        local off = math.abs(GetEntityHeading(ped) - heading) % 360.0
        if away() < 0.2 and math.min(off, 360.0 - off) < 10.0 then break end
        if GetGameTimer() - t0 > 1500 and away() < 0.2 and GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_GO_STRAIGHT_TO_COORD')) ~= PERFORMING then break end
    end
    SetPedCurrentWeaponVisible(ped, false, true, false, false)

    d.stage = 'in'
    local into = d.kit == LAPTOP and laptopIn or phoneIn
    if not into(d, ped) then return cleanup(d) end
    d.stage = 'hack'
    d.result = play(d)
    closeScreen(d)
    if not d.result then return cleanup(d) end
    d.stage = 'out'
    local out = d.kit == LAPTOP and laptopOut or phoneOut
    out(d, ped)
    cleanup(d)
end

-- ---- the offer ----------------------------------------------------------------------------------------------------

--- One of the run's vehicles in the way of the terminal?
local function parked(ped, obj)
    local at = GetEntityCoords(obj)
    local v = GetClosestVehicle(at.x, at.y, at.z, 1.0, 0, 70)
    return v ~= 0 and #(GetEntityCoords(v) - at) < #(GetEntityCoords(ped) - at)
end

--- Called every frame by client/tasks.lua while this team's rule has a terminal to hack.
function Terminal.tick(ped, ob, obj)
    if D then return end
    if asked then
        if GetGameTimer() - asked.at > 3000 then asked = nil end
        return
    end
    local busy = M.state.working and M.state.working['objects' .. ob.i]
    if busy and busy ~= M.serverId() then return end
    local at = GetEntityCoords(obj)
    if #(GetEntityCoords(ped) - at) >= 2.0 or IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) then return end
    if IsCutscenePlaying() or not IsScreenFadedIn() or not IsPlayerControlOn(PlayerId()) or LocalPlayer.state.invBusy then return end
    if GetResourceState('pd_phone') == 'started' and exports.pd_phone:onScreen() then return end
    local b = GetOffsetFromEntityInWorldCoords(obj, 0.0, -1.8, 0.0)
    if not IsEntityInAngledArea(ped, at.x, at.y, at.z + 2.0, b.x, b.y, b.z - 1.5, 1.2, false, true, 0) or parked(ped, obj) then return end
    if IsControlJustPressed(0, INPUT_CONTEXT) then
        asked = { i = ob.i, at = GetGameTimer() }
        TriggerServerEvent('pd_mission:server:work', ob.i, 'start', 'objects')
    else
        help('MC_HACK_1')
    end
end

RegisterNetEvent('pd_mission:client:work', function(kind, i, ok)
    if kind ~= 'objects' or not asked or asked.i ~= i then return end
    asked = nil
    if not ok then return end
    local obj = M.entity('objects', i)
    if D or not obj then return TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
    local d = { i = i, object = obj, stage = 'start', began = GetGameTimer() }
    D = d
    CreateThread(function()
        run(d)
        if not d.told then TriggerServerEvent('pd_mission:server:work', i, 'stop', 'objects') end
    end)
end)

--- Somebody of the crew is at it (their ticker, whose words are the game's).
RegisterNetEvent('pd_mission:client:hacking', function(name)
    BeginTextCommandThefeedPost('TCK_PPARTHCK')
    AddTextComponentSubstringPlayerName(name)
    EndTextCommandThefeedPostTicker(false, true)
end)

-- ---- a bot at a terminal ------------------------------------------------------------------------------------------

--- Where somebody stands to hack this terminal, or nil while the animation isn't loaded.
function M.terminalSpot(obj, game)
    local kit = game == 'HACK_COMPUTER' and LAPTOP or PANEL
    RequestAnimDict(kit.dict)
    if not HasAnimDictLoaded(kit.dict) then return nil end
    return startOf(obj, kit, kit.dict)
end

--- The bot's hands at the terminal for as long as `going()`, with the laptop or the phone; then it packs up.
function M.botTerminal(ped, obj, game, going)
    local kit = game == 'HACK_COMPUTER' and LAPTOP or PANEL
    CreateThread(function()
        local props = {}
        local wanted = kit == LAPTOP and { 'laptop', 'card' } or { 'phone' }
        local t0 = GetGameTimer()
        for _, name in ipairs(wanted) do
            RequestModel(kit.models[name])
            while not HasModelLoaded(kit.models[name]) and GetGameTimer() - t0 < 3000 do Wait(0) end
        end
        local function there() return DoesEntityExist(ped) and DoesEntityExist(obj) and not IsEntityDead(ped) and NetworkHasControlOfEntity(ped) end
        if there() and going() then
            local scene
            if kit == LAPTOP then
                for _, name in ipairs(wanted) do props[name] = prop(kit.models[name], ped) end
                scene = laptopScene(ped, obj, props, kit.dict, 'hack_enter', true, false)
            else
                props.phone = phoneInHand(ped)
                scene = introScene(ped, obj)
            end
            local looping = false
            while there() and going() do
                local phase = phaseOf(scene) or 0.0
                if phase > 0.227 then seen(props.card) end
                if phase > 0.714 then seen(props.laptop) end
                if phase > 0.15 then seen(props.phone) end
                if phase > 0.99 and not looping then
                    looping = true
                    if kit == LAPTOP then
                        scene = laptopScene(ped, obj, props, kit.dict, 'hack_loop', false, true)
                    else
                        TaskPlayAnim(ped, kit.dict, 'hack_loop', 8.0, -8.0, -1, OFFSET | HIDE | STAY | KINEMATIC | LOOP, 0.0, false, false, false)
                    end
                end
                Wait(0)
            end
        end
        for _, name in ipairs(wanted) do
            delete(props, name)
            SetModelAsNoLongerNeeded(kit.models[name])
        end
        if there() and (IsEntityPlayingAnim(ped, kit.dict, 'hack_loop', 3) or IsEntityPlayingAnim(ped, kit.dict, kit.enter, 3)) then ClearPedTasks(ped) end
        RemoveAnimDict(kit.dict)
    end)
end

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and D and D.kit then cleanup(D) end
end)

exports('devTerminal', function()
    local locked = 0
    for _, c in ipairs(D and D.columns or {}) do locked = locked + (c.locked and 1 or 0) end
    return { on = D ~= nil, stage = D and D.stage, screen = D and D.screen, lives = D and D.lives, speed = D and D.speed, at = D and D.at, locked = locked,
             y = D and D.columns and D.columns[D.at].y, up = D and D.up or false, last = last }
end)
