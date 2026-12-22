-- Their circuit hacking game (hacking_public.sch: RUN_CIRCUIT_HACKING_MINIGAME), the phone hack of the Fleeca
-- finale: a signal is guided across a circuit board from the start port to the exit port. Accept starts it; it
-- then runs by itself and is turned up, down, left or right; touching the board's parts or its own trail kills
-- it and the board starts again. The hard set is their boards 4 to 6 one after the other and then their
-- "SYSTEM HACKED" screen; the easy set is boards 1 to 3. The boards (start, goal, walls, ports, lights) are what
-- their own code fills in and draws: data/circuit.json, written by tools/heist/circuit.py.
-- client/hack.lua runs it for the player the server gave the hack: Circuit.start(hard), then Circuit.frame()
-- every frame until it answers 'done'.

local Circuit = {}
M.circuit = Circuit

local data = json.decode(LoadResourceFile(GetCurrentResourceName(), 'data/circuit.json'))
local SOUNDS = 'DLC_HEIST_HACKING_SNAKE_SOUNDS'
local BANK = 'DLC_MPHEIST/HEIST_HACK_SNAKE'
local DICT = 'MPCircuitHack'
local GREEN, RED = { 45, 203, 134 }, { 188, 49, 43 }
local ACCEPT, CURSOR_ACCEPT, LEFT_X, LEFT_Y = 201, 237, 218, 219
local UP, DOWN, LEFT, RIGHT = 0, 1, 2, 3
local KEYS = { [UP] = 172, [DOWN] = 173, [LEFT] = 174, [RIGHT] = 175 }      -- the frontend arrows, for the keyboard
local HEAD_W, HEAD_H = data.head[1], data.head[2]
local SLOW_AFTER, SLOW_SPEED = 5, 0.082            -- on their later boards: this many deaths, then this speed
local TAIL_W = 0.003
local CORE_LIGHTS = { 0.3117, 0.3230, 0.3340, 0.3450 }
local CORE_Y, CORE_W, CORE_FADE = 0.6995, 0.01, 700.0
local PULSE = 800

local g                             -- the game in progress

local function overlap(x1, y1, w1, h1, x2, y2, w2, h2)
    return not (x1 + w1 * 0.5 < x2 - w2 * 0.5 or x2 + w2 * 0.5 < x1 - w1 * 0.5
                or y1 + h1 * 0.5 < y2 - h2 * 0.5 or y2 + h2 * 0.5 < y1 - h1 * 0.5)
end

local function play(name) PlaySoundFrontend(-1, name, SOUNDS, true) end

local function accept()
    return IsDisabledControlJustPressed(2, ACCEPT) or (IsUsingKeyboard(2) and IsDisabledControlJustPressed(2, CURSOR_ACCEPT))
end

local function help(label)
    if IsUsingKeyboard(2) and DoesTextLabelExist(label .. '_KM') then label = label .. '_KM' end
    if not DoesTextLabelExist(label) then return end
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

--- Their message movie: a title and a line in a colour (stage -1 takes it off).
local function message(stage, title, text, colour, flag)
    if not g.movie or not HasScaleformMovieLoaded(g.movie) then return end
    BeginScaleformMovieMethod(g.movie, 'SET_DISPLAY')
    ScaleformMovieMethodAddParamInt(stage)
    if stage >= 0 then
        BeginTextCommandScaleformString(title)
        EndTextCommandScaleformString()
        BeginTextCommandScaleformString(text)
        EndTextCommandScaleformString()
        ScaleformMovieMethodAddParamInt(colour[1])
        ScaleformMovieMethodAddParamInt(colour[2])
        ScaleformMovieMethodAddParamInt(colour[3])
        ScaleformMovieMethodAddParamBool(flag)
    end
    EndScaleformMovieMethod()
end

--- A board from its start (their INITIALISE_CIRCUIT_MINIGAME_LEVEL and CIRCUIT_MINIGAME_RESET).
local function reset(level)
    local l = data.levels[level + 1]
    g.level, g.l = level, l
    g.x, g.y, g.dir, g.want, g.rot = l.start[1], l.start[2], l.direction, nil, 0.0
    g.speed = l.speed
    g.moving, g.changing, g.entered, g.noVertical, g.passed, g.headGone, g.killing = false, false, false, true, false, false, false
    g.tail, g.alpha, g.sparkW, g.sparkA = {}, 255, 0.018, 255
    g.core = { 255, 255, 255, 255 }
    g.startLight, g.endLight, g.pulseEnd, g.pulseUp = 255, 255, false, false
    g.messageUp, g.sounded, g.at = false, false, GetGameTimer()
    message(-1)
    g.state = 'running'
end

function Circuit.start(hard)
    g = { hard = hard and true or false, lives = 0, state = 'assets', began = GetGameTimer(), crashes = 0, boards = 0 }
    RequestStreamedTextureDict(DICT, false)
    RequestStreamedTextureDict(hard and 'MPCircuitHack3' or 'MPCircuitHack2', false)
    g.movie = RequestScaleformMovie('HACKING_MESSAGE')
    g.trail = GetSoundId()
end

local function assetsReady()
    return HasStreamedTextureDictLoaded(DICT) and HasStreamedTextureDictLoaded(g.hard and 'MPCircuitHack3' or 'MPCircuitHack2')
           and HasScaleformMovieLoaded(g.movie)
           and (RequestScriptAudioBank(BANK, false) or GetGameTimer() - g.began > 5000)       -- (no room for the sounds: without)
end

--- Has the game been loading for so long that it isn't coming (client/hack.lua gives the controls back and tries again)?
function Circuit.stuck() return g ~= nil and g.state == 'assets' and GetGameTimer() - g.began > 12000 end

function Circuit.stop()
    if not g then return end
    if g.trail then
        StopSound(g.trail)
        ReleaseSoundId(g.trail)
    end
    if g.movie then
        message(-1)
        SetScaleformMovieAsNoLongerNeeded(g.movie)
    end
    SetStreamedTextureDictAsNoLongerNeeded(DICT)
    SetStreamedTextureDictAsNoLongerNeeded(g.hard and 'MPCircuitHack3' or 'MPCircuitHack2')
    ReleaseNamedScriptAudioBank(BANK)
    g = nil
end

local function crash()
    g.moving = false
    StopSound(g.trail)
    play('Crash')
    g.killing = true
    SetPadShake(0, 1000, 100)
    g.at = GetGameTimer()
    g.crashes = g.crashes + 1
    g.state = 'fail'
end

-- ---- their UPDATE_GAME_LOGIC_CIRCUIT_HACKING_MINIGAME ----------------------------------------------------------

local function logic(dt, arm, car)
    local function sx(x) return 0.5 - (0.5 - x) * arm end
    if accept() and not g.moving then
        g.moving, g.pulseEnd = true, true
        play('Start')
        PlaySoundFrontend(g.trail, 'Trail_Custom', SOUNDS, true)
        SetPadShake(0, 1, 150)
    end
    if not HasSoundFinished(g.trail) then SetVariableOnSound(g.trail, 'SnakeSpeed', (g.level + 1) / 6.0) end
    if g.moving then
        local before = g.dir
        local lx, ly = GetDisabledControlNormal(2, LEFT_X), GetDisabledControlNormal(2, LEFT_Y)
        local function pushed(dir)
            if IsDisabledControlPressed(2, KEYS[dir]) then return true end
            if dir == UP then return ly < -0.8 elseif dir == DOWN then return ly > 0.8
            elseif dir == LEFT then return lx < -0.8 else return lx > 0.8 end
        end
        if pushed(UP) and g.dir ~= DOWN and not g.noVertical then g.changing, g.want = true, UP
        elseif pushed(DOWN) and g.dir ~= UP and not g.noVertical then g.changing, g.want = true, DOWN
        elseif pushed(LEFT) and g.dir ~= RIGHT then g.changing, g.want = true, LEFT
        elseif pushed(RIGHT) and g.dir ~= LEFT then g.changing, g.want = true, RIGHT end
        -- A turn waits until the head is clear of its last corner, so it can't turn into itself.
        if g.changing and #g.tail > 0 then
            local corner = g.tail[#g.tail]
            local clear
            if g.want == UP or g.want == DOWN then
                clear = math.abs(g.x - corner[1]) > (HEAD_W * car) * 0.3
            else
                clear = math.abs(g.y - corner[2]) > (HEAD_W * car) * (0.3 * car)
            end
            if clear then
                g.changing, g.dir = false, g.want
                play('Turn')
            end
        end
        if #g.tail == 0 then g.tail[1] = { g.x, g.y } end
        if before ~= g.dir then
            if #g.tail >= data.maxTail then table.remove(g.tail, 1) end
            g.tail[#g.tail + 1] = { g.x, g.y }
        end
        local speedX, speedY = g.speed, g.speed * car
        if g.dir == UP then g.y, g.rot = g.y - speedY * dt, 0.0
        elseif g.dir == DOWN then g.y, g.rot = g.y + speedY * dt, 180.0
        elseif g.dir == LEFT then g.x, g.rot = g.x - speedX * dt, 270.0
        else g.x, g.rot = g.x + speedX * dt, 90.0 end
    end
    local hx, hy, hw, hh = sx(g.x), g.y, HEAD_W * arm * 0.52, HEAD_H * 0.52
    local e = g.l['end']
    if not g.passed and g.moving and overlap(hx, hy, hw, hh, sx(e[1]), e[2], e[3] * arm, e[4]) then
        g.passed, g.moving, g.headGone = true, false, true
        SetPadShake(0, 500, 50)
        g.at = GetGameTimer()
        play('Goal')
        StopSound(g.trail)
        g.boards = g.boards + 1
        g.state = 'pass'
        return
    end
    -- The start port's own wall (their wall 4) doesn't count until the head has left it.
    if not g.entered then
        local w = g.l.walls[5]
        if not overlap(hx, hy, hw, hh, sx(w[1]), w[2], w[3] * arm, w[4]) then g.entered, g.noVertical = true, false end
    end
    if g.entered then
        for _, w in ipairs(g.l.walls) do
            if (w[3] ~= 0 or w[4] ~= 0) and overlap(hx, hy, hw, hh, sx(w[1]), w[2], w[3] * arm, w[4]) then return crash() end
        end
    end
    if g.level >= 3 and g.lives >= SLOW_AFTER then g.speed = SLOW_SPEED * arm end
end

-- ---- their UPDATE_GAME_DISPLAY_CIRCUIT_HACKING_MINIGAME --------------------------------------------------------

local function sprite(dict, name, x, y, w, h, rot, colour, alpha)
    DrawSprite(dict, name, x, y, w, h, rot + 0.0, colour[1], colour[2], colour[3], math.max(0, math.min(255, math.floor(alpha + 0.5))))
end

local WHITE = { 255, 255, 255 }

local function display(dt, arm, car)
    local function sx(x) return 0.5 - (0.5 - x) * arm end
    local l = g.l
    DrawRect(0.5, 0.5, 1.0, 1.0, 0, 0, 0, 255)
    sprite(l.board[1], l.board[2], 0.5, 0.5, 1.0 * arm, 1.0, 0.0, WHITE, 255)
    local hx, hy, hw, hh = sx(g.x), g.y, HEAD_W * arm * 0.52, HEAD_H * 0.52
    local colour = g.killing and RED or GREEN
    for n, node in ipairs(g.tail) do
        local nextNode = g.tail[n + 1] or { g.x, g.y }
        local cx, cy = node[1] + (nextNode[1] - node[1]) * 0.5, node[2] + (nextNode[2] - node[2]) * 0.5
        local len, high, rot = TAIL_W, TAIL_W * car, 0.0
        if math.abs(node[1] - nextNode[1]) > 0.001 then
            rot, len, high = 90.0, math.abs(nextNode[1] - node[1]) + TAIL_W * 0.5, TAIL_W * car
        end
        if math.abs(node[2] - nextNode[2]) > 0.001 then
            rot, len, high = 0.0, TAIL_W, math.abs(nextNode[2] - node[2]) + TAIL_W * 0.5 * car
        end
        sprite(DICT, 'Tail', sx(cx), cy, len * arm, high, rot, colour, g.alpha)
        -- The head on its own trail (not the last few pieces, which it has just left).
        local hit
        if g.dir == LEFT or g.dir == RIGHT then
            hit = overlap(hx, hy, hw, hh, sx(cx), cy, (len * 0.95) * arm, high * (0.565 * car))
        else
            hit = overlap(hx, hy, hw, hh, sx(cx), cy, (len * (0.565 * car)) * arm, high * 0.95)
        end
        if hit and (n - 1) < (#g.tail - 3) and g.moving then crash() end
    end
    if g.killing or not g.headGone then sprite(DICT, 'Head', hx, hy, HEAD_W * arm, HEAD_H, g.rot, g.killing and RED or GREEN, g.alpha) end
    for _, p in ipairs(l.ports) do sprite(DICT, 'GenericPort', sx(p[1]), p[2], p[3] * arm, p[4], p[5], WHITE, 255) end
    -- The start port's lights pulse until the signal is started, then the exit port's do.
    local function pulse(value)
        if not g.pulseUp then
            if value <= 0 then g.pulseUp = true end
            return value - PULSE * dt
        end
        if value >= 255 then g.pulseUp = false end
        return value + PULSE * dt
    end
    if not g.pulseEnd then
        g.startLight = pulse(g.startLight)
    else
        g.startLight = 255
        g.endLight = pulse(g.endLight)
    end
    local lw, lh = 0.008, 0.008 * car
    sprite(DICT, 'Light', sx(l.lights[1][1]), l.lights[1][2], lw * arm, lh, 0.0, GREEN, g.startLight)
    sprite(DICT, 'Light', sx(l.lights[2][1]), l.lights[2][2], lw * arm, lh, 0.0, GREEN, g.startLight)
    local reached = g.passed and GetGameTimer() - g.at > 500
    sprite(DICT, 'Light', sx(l.lights[3][1]), l.lights[3][2], lw * arm, lh, 0.0, reached and GREEN or RED, reached and 255 or g.endLight)
    sprite(DICT, 'Light', sx(l.lights[4][1]), l.lights[4][2], lw * arm, lh, 0.0, reached and GREEN or RED, reached and 255 or g.endLight)
end

local function drawMessage()
    if g.movie and HasScaleformMovieLoaded(g.movie) then DrawScaleformMovieFullscreen(g.movie, 100, 100, 100, 255, 0) end
end

-- ---- the screens -----------------------------------------------------------------------------------------------

--- Their PASS_SCREEN: "CIRCUIT COMPLETE", then the next board; after the set's last board the end screen.
local function passScreen(dt, arm, car)
    display(dt, arm, car)
    drawMessage()
    local since = GetGameTimer() - g.at
    if since <= 1000 then return end
    local last = g.level == (g.hard and 5 or 2)
    if not g.messageUp then
        g.messageUp = true
        message(g.level % 3 + 1, 'CIRC_COMP', g.hard and 'FIN_WIN' or 'TUT_WIN', GREEN, true)
    end
    if not g.sounded then
        g.sounded = true
        play('Success')
    end
    if since <= 3000 then return end
    if not last then help('CIRC_HACK_2') end
    if accept() or since > 25000 or (last and not g.hard) then
        play('Click')
        if last then
            message(-1)
            g.messageUp, g.sounded, g.at = false, false, GetGameTimer()
            g.state = g.hard and 'hacked' or 'done'
        else
            if g.level + 1 >= 3 then g.lives = 0 end
            reset(g.level + 1)
        end
    end
end

--- Their FAIL_SCREEN: the signal burns out, "CIRCUIT FAILED", and the board starts again.
local function failScreen(dt, arm, car)
    display(dt, arm, car)
    drawMessage()
    if g.killing then
        if g.sparkA >= 15 then
            g.sparkW = g.sparkW + 0.05 * dt
            g.sparkA = g.sparkA - 255 * dt
            sprite(DICT, 'Spark', 0.5 - (0.5 - g.x) * arm, g.y, g.sparkW * arm, g.sparkW * car, g.rot, WHITE, g.sparkA)
        end
        if g.alpha > 0 then g.alpha = g.alpha - 240 * dt end
        if g.alpha < 5 then g.alpha, g.killing = 0, false end
        return
    end
    if not g.sounded then
        g.sounded = true
        play('Failure')
    end
    if not g.messageUp then
        g.messageUp = true
        message(g.level % 3, 'CIRC_FAIL', g.hard and 'FIN_FAIL' or 'TUT_FAIL', RED, false)
    end
    local since = GetGameTimer() - g.at
    if since <= 2000 then return end
    help('CIRC_HACK_3')
    if accept() or since > 25000 then
        play('Click')
        if g.level >= 3 then g.lives = g.lives + 1 end
        reset(g.level)
    end
end

--- Their SYSTEM_HACKED_SCREEN: the core's four red lights go out one by one, turn green, "SYSTEM HACKED".
local function hackedScreen(dt, arm, car)
    local function sx(x) return 0.5 - (0.5 - x) * arm end
    DrawRect(0.5, 0.5, 1.0, 1.0, 0, 0, 0, 255)
    sprite(DICT, 'CBFinalScreen', 0.5, 0.5, 1.0 * arm, 1.0, 0.0, WHITE, 255)
    local w, h = CORE_W, CORE_W * car
    local now = GetGameTimer()
    if not g.unlocked then
        if not g.dropping then
            if now - g.at > 1000 then
                play('Power_Down')
                g.dropping, g.at = true, now
            end
        else
            g.core[1] = g.core[1] - CORE_FADE * dt
            for n = 2, 4 do
                if g.core[n - 1] <= 0 then
                    if g.core[n] > 250 then play('Beep_Red') end
                    g.core[n] = g.core[n] - CORE_FADE * dt
                end
            end
            if g.core[4] <= 0 and not g.lastBeep then
                g.lastBeep, g.at = true, now
                play('Beep_Red')
            end
            if g.lastBeep and now - g.at > 500 then
                play('Beep_Green')
                g.unlocked, g.at = true, now
            end
        end
        for n, x in ipairs(CORE_LIGHTS) do sprite(DICT, 'Light', sx(x), CORE_Y, w * arm, h, 0.0, RED, g.core[n]) end
    else
        for _, x in ipairs(CORE_LIGHTS) do sprite(DICT, 'Light', sx(x), CORE_Y, w * arm, h, 0.0, GREEN, 255) end
        if not g.messageUp and now - g.at > 1000 then
            g.messageUp, g.at = true, now
            message(4, 'CIRC_HACK', 'UNLCK_FIN', GREEN, true)
        end
        if g.messageUp then
            if now - g.at > 500 and not g.sounded then
                g.sounded = true
                play('Success')
            end
            if now - g.at > 5000 then help('CIRC_HACK_2') end
            if now - g.at > 12000 or (now - g.at > 3000 and accept()) then
                message(-1)
                PlaySoundFrontend(-1, 'Put_Away', 'Phone_SoundSet_Michael', true)
                g.state = 'done'
            end
        end
    end
    drawMessage()
end

--- One frame of the game. Answers 'done' once the system is hacked; anything else means "call again".
function Circuit.frame()
    if not g then return 'done' end
    local dt = math.min(0.1, GetFrameTime())
    local width, height = GetActiveScreenResolution()
    local car = width / math.max(height, 1)
    if car > 4.0 then car = car / 3.0 end
    local arm = data.defaultAspect / car
    if g.state == 'assets' then
        if assetsReady() then reset(g.hard and 3 or 0) end
        return g.state
    end
    if IsPauseMenuActive() then return g.state end
    HideHudAndRadarThisFrame()
    SetScriptGfxDrawOrder(1)                          -- their GFX_ORDER_BEFORE_HUD: the help text stays on top
    if g.state == 'running' then
        logic(dt, arm, car)
        if g.state == 'running' or g.state == 'pass' or g.state == 'fail' then display(dt, arm, car) end
        drawMessage()
        if g.state == 'running' and GetGameTimer() - g.at > 500 then help('CIRC_HACK_1') end
    elseif g.state == 'pass' then
        passScreen(dt, arm, car)
    elseif g.state == 'fail' then
        failScreen(dt, arm, car)
    elseif g.state == 'hacked' then
        hackedScreen(dt, arm, car)
    end
    return g.state
end

--- Dev: the game's state; `set.pass` ends the board as if the signal had reached the exit port.
function Circuit.dev(set)
    if not g then return { on = false } end
    if set and set.pass and g.state == 'running' then
        g.passed, g.moving, g.headGone, g.at = true, false, true, GetGameTimer()
        StopSound(g.trail)
        g.boards = g.boards + 1
        g.state = 'pass'
    end
    return { on = true, state = g.state, level = g.level, x = g.x, y = g.y, dir = g.dir, moving = g.moving, entered = g.entered,
             tail = g.tail and #g.tail, lives = g.lives, crashes = g.crashes, boards = g.boards, hard = g.hard }
end
