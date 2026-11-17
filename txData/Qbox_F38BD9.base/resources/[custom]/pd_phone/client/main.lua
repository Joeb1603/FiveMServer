-- pd_phone: GTA Online's phone, with story mode's phone in the hand.
-- The data (data/phone.json, data/web.json) is what Rockstar's own phone and internet scripts send the
-- game's movies, recorded by tools/phone/rockstar.py and built by tools/phone/build.py. This file loads it
-- and holds the helpers that send recorded calls to a movie.

Phone = Phone or {}

local function loadJson(name)
    local text = LoadResourceFile(GetCurrentResourceName(), 'data/' .. name)
    if not text then
        print(('^1[pd_phone] data/%s is missing: run tools/phone/build.py^7'):format(name))
        return {}
    end
    return json.decode(text)
end

Phone.data = loadJson('phone.json')
Phone.web = loadJson('web.json')

Phone.SOUNDSET = 'Phone_SoundSet_Michael' -- their soundset for the Online phone (cellphone_flashhand)
Phone.FRONTEND = 2                         -- FRONTEND_CONTROL
Phone.PLAYER = 0                           -- PLAYER_CONTROL

--- A text label for a movie parameter, with its substrings and numbers put in.
local function pushLabel(label, components)
    if label == nil or label == '' then -- their empty label: nothing shows
        BeginTextCommandScaleformString('STRING')
        AddTextComponentSubstringPlayerName('')
        EndTextCommandScaleformString()
        return
    end
    BeginTextCommandScaleformString(label)
    for _, c in ipairs(components or {}) do
        local kind, value = c[1], c[2]
        if kind == 'i' then
            AddTextComponentInteger(value)
        elseif kind == 'f' then
            AddTextComponentFloat(value + 0.0, 2)
        elseif kind == 'l' then
            AddTextComponentSubstringTextLabel(value)
        elseif kind == 'w' then
            AddTextComponentSubstringWebsite(value)
        else
            AddTextComponentSubstringPlayerName(value)
        end
    end
    EndTextCommandScaleformString()
end

--- One recorded parameter (see tools/phone/rockstar.py Recorder for the kinds).
function Phone.push(p)
    local kind, value = p[1], p[2]
    if kind == 'i' then
        ScaleformMovieMethodAddParamInt(math.floor(value))
    elseif kind == 'f' then
        ScaleformMovieMethodAddParamFloat(value + 0.0)
    elseif kind == 'b' then
        ScaleformMovieMethodAddParamBool(value == true)
    elseif kind == 'l' then
        pushLabel(value, p[3])
    elseif kind == 'p' then
        ScaleformMovieMethodAddParamPlayerNameString(value)
    elseif kind == 't' then
        ScaleformMovieMethodAddParamTextureNameString(value)
    elseif kind == 's' then
        ScaleformMovieMethodAddParamLiteralString(value)
    end
end

--- A method call with plain arguments: numbers go as ints (as their LEGACY wrappers ROUND them),
--- floats when given as {'f', x}, strings as text labels.
function Phone.call(movie, method, ...)
    BeginScaleformMovieMethod(movie, method)
    for _, a in ipairs({ ... }) do
        local t = type(a)
        if t == 'number' then
            ScaleformMovieMethodAddParamInt(math.floor(a))
        elseif t == 'boolean' then
            ScaleformMovieMethodAddParamBool(a)
        elseif t == 'string' then
            pushLabel(a)
        elseif t == 'table' then
            Phone.push(a)
        end
    end
    EndScaleformMovieMethod()
end

--- Sends a recorded list of calls to a movie. `hooks` may handle the entries that aren't movie methods
--- (GO_TO_WEBSITE) or change a call before it goes (return false to skip it). rame: the caller's drawing,
--- kept up while a text block it asks for loads.
function Phone.replay(movie, calls, hooks, frame)
    for _, c in ipairs(calls or {}) do
        local name, params = c[1], c[2]
        if hooks and hooks[name] then
            local keep = hooks[name](params)
            if keep ~= false and keep ~= nil then
                BeginScaleformMovieMethod(movie, name)
                for _, p in ipairs(keep == true and params or keep) do Phone.push(p) end
                EndScaleformMovieMethod()
            end
        elseif name == 'PLAY_SOUND_FRONTEND' then
            PlaySoundFrontend(-1, params[1][2], params[2][2], true)
        elseif name == 'REQUEST_ADDITIONAL_TEXT' then
            Phone.wantText(params[1][2], frame)
        elseif name ~= 'GO_TO_WEBSITE' then
            BeginScaleformMovieMethod(movie, name)
            for _, p in ipairs(params) do Phone.push(p) end
            EndScaleformMovieMethod()
        end
    end
end

--- Asks a movie method for an int answer and waits for it (a few frames). `frame` is called on every frame of
--- the wait: the caller's own drawing, which would otherwise miss those frames (the browser flashed off for a
--- moment on every click, the phone's screen on every app launch).
function Phone.ask(movie, method, frame)
    BeginScaleformMovieMethod(movie, method)
    local ret = EndScaleformMovieMethodReturnValue()
    local deadline = GetGameTimer() + 1000
    while not IsScaleformMovieMethodReturnValueReady(ret) and GetGameTimer() < deadline do
        Wait(0)
        if frame then frame() end -- this frame's drawing: the caller already drew the one it asked in
    end
    return GetScaleformMovieMethodReturnValueInt(ret)
end

-- Dev: frames a per-frame drawing missed while it was up (a flash on screen). Each drawing calls
-- Phone.drawn(name) when it draws and Phone.drawnReset(name) when it starts; devState reports Phone.gaps.
Phone.gaps = {}
Phone.gapLog = {} -- the last few, with the frame they ended on
local lastDrawn = {}

function Phone.drawn(name)
    local frame = GetFrameCount()
    local last = lastDrawn[name]
    if last and frame - last > 1 then
        Phone.gaps[name] = (Phone.gaps[name] or 0) + (frame - last - 1)
        Phone.gapLog[#Phone.gapLog + 1] = ('%s missed %d at frame %d'):format(name, frame - last - 1, frame)
        if #Phone.gapLog > 20 then table.remove(Phone.gapLog, 1) end
    end
    lastDrawn[name] = frame
end

function Phone.drawnReset(name)
    lastDrawn[name] = nil
    Phone.gaps[name] = 0
end

function Phone.sound(name, set)
    PlaySoundFrontend(-1, name, set or Phone.SOUNDSET, true)
end

-- Text blocks the browser asks for (Eyefind's news): loaded into a free slot on request, as their
-- REQUEST_ADDITIONAL_TEXT does, and released with the browser.
local textSlots = {}

function Phone.wantText(block, frame)
    for slot = 0, 9 do
        if HasThisAdditionalTextLoaded(block, slot) then return true end
    end
    for slot = 9, 0, -1 do
        if not HasAdditionalTextLoaded(slot) then
            RequestAdditionalText(block, slot)
            textSlots[#textSlots + 1] = slot
            local deadline = GetGameTimer() + 3000
            while not HasThisAdditionalTextLoaded(block, slot) and GetGameTimer() < deadline do
                Wait(0)
                if frame then frame() end
            end
            return HasThisAdditionalTextLoaded(block, slot)
        end
    end
    return false
end

function Phone.releaseText()
    for _, slot in ipairs(textSlots) do ClearAdditionalText(slot, true) end
    textSlots = {}
end

--- The player's phone settings (qbx metadata `pd_phone`, kept by the server), with Online's defaults.
Phone.settings = {}
for k, v in pairs(Phone.data.settings and Phone.data.settings.defaults or {}) do Phone.settings[k] = v end

function Phone.loadSettings()
    local saved = lib.callback.await('pd_phone:settings', false)
    for k, v in pairs(Phone.data.settings.defaults) do
        Phone.settings[k] = saved and saved[k] ~= nil and saved[k] or v
    end
end

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    CreateThread(Phone.loadSettings)
end)

CreateThread(function()
    if LocalPlayer.state.isLoggedIn then Phone.loadSettings() end
end)
