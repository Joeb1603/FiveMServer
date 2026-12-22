-- Small helpers the property scripts lean on: help text, fades, the scene tool's camera pans and cuts,
-- player control, labels.

Prop.me = Prop.me or { stage = 'outside' }   -- 'outside' | 'busy' (a scene or menu) | 'inside'
Prop.me.visit = Prop.me.visit or 0
Prop.me.running = 0

-- A visit can end from outside while a scene of it still runs (the player dies, the server throws them out, a heist
-- takes them): whatever ends it calls Prop.visitOver, and everything that waits compares Prop.me.visit with what it
-- was at its start before it moves the player, fades or sets the stage.
function Prop.visitOver(why)
    Prop.me.visit = Prop.me.visit + 1
    Prop.me.over = why
end

--- Runs a scene of the visit, counted (Prop.waitRuns), its error caught: the player is let go of whatever it did.
function Prop.run(fn, ...)
    local visit = Prop.me.visit
    Prop.me.running = Prop.me.running + 1
    local r = table.pack(pcall(fn, ...))
    Prop.me.running = Prop.me.running - 1
    if r[1] then return table.unpack(r, 2, r.n) end
    print(('^1[pd_property] %s^7'):format(tostring(r[2])))
    if Prop.me.visit == visit then
        local inside = LocalPlayer.state.pdProperty ~= nil and Prop.me.property ~= nil
        Prop.me.stage = inside and 'inside' or 'outside'
        if not inside then Prop.me.property, Prop.me.part = nil, nil end
        Scenes.cleanup()
        Prop.fadeIn(500)
    end
    return nil
end

--- After Prop.visitOver: until the scenes under way have noticed and stopped.
function Prop.waitRuns(ms)
    local t = GetGameTimer() + (ms or 10000)
    while Prop.me.running > 0 and GetGameTimer() < t do Wait(0) end
end

--- Their PRINT_HELP (a game text label, optional ~1~ number).
function Prop.help(label, number)
    BeginTextCommandDisplayHelp(label)
    if number then AddTextComponentInteger(number) end
    EndTextCommandDisplayHelp(0, false, true, -1)
end

--- Their PRINT_HELP for one frame (context prompts, redrawn every frame while they apply).
function Prop.helpFrame(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

function Prop.clearHelp() ClearAllHelpMessages() end

--- A game label's text with optional components (~a~ strings, ~1~ numbers).
function Prop.text(label, ...)
    local args = { ... }
    if #args == 0 then return GetLabelText(label) end
    local s = GetLabelText(label)
    for _, v in ipairs(args) do
        if type(v) == 'number' then
            s = s:gsub('~1~', tostring(v), 1)
        else
            s = s:gsub('~a~', tostring(v), 1)
        end
    end
    return s
end

function Prop.money(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub('(%d%d%d)', '%1,'):reverse()
    if out:sub(1, 1) == ',' then out = out:sub(2) end
    return '$' .. out
end

function Prop.fadeOut(ms)
    if IsScreenFadedOut() then return end
    DoScreenFadeOut(ms or 500)
    local t = GetGameTimer() + (ms or 500) + 2000
    while not IsScreenFadedOut() and GetGameTimer() < t do Wait(0) end
end

function Prop.fadeIn(ms)
    if IsScreenFadedIn() then return end
    DoScreenFadeIn(ms or 500)
end

--- Their NET_SET_PLAYER_CONTROL(FALSE / TRUE).
function Prop.control(on)
    SetPlayerControl(PlayerId(), on, 0)
end

--- Teleport and wait for the collision (and the interior) to stream in. outside = out to the street (some street
--- spots, such as 79's garage exit, lie within a neighbouring house's interior bounds: the position can't tell).
--- Returns where the player was put (outside: stood on the ground under the spot).
function Prop.warp(pos, heading, outside)
    local ped, visit = PlayerPedId(), Prop.me.visit
    FreezeEntityPosition(ped, true)
    SetEntityCoordsNoOffset(ped, pos.x, pos.y, pos.z, false, false, false)
    if heading then SetEntityHeading(ped, heading + 0.0) end
    local interior = GetInteriorAtCoords(pos.x, pos.y, pos.z)
    outside = outside or interior == 0
    if not outside then
        PinInteriorInMemory(interior)
        local t = GetGameTimer() + 5000
        while not IsInteriorReady(interior) and GetGameTimer() < t and Prop.me.visit == visit do Wait(0) end
    else
        -- Out of an interior: the ped kept the interior's room, and with it ignored the street's collision (it
        -- stood half a second outside a stilt house, then sank through the driveway).
        ClearRoomForEntity(ped)
        -- Out to the street: a load scene, as their NET_WARP_TO_COORD does. Collision alone said "loaded" while the
        -- hillside round a stilt house (a long way from the garage interior) wasn't there yet, and the player fell
        -- through the world after the fade.
        NewLoadSceneStartSphere(pos.x, pos.y, pos.z, 50.0, 0)
        local t = GetGameTimer() + 10000
        while not IsNewLoadSceneLoaded() and GetGameTimer() < t and Prop.me.visit == visit do Wait(0) end
        NewLoadSceneStop()
    end
    RequestCollisionAtCoord(pos.x, pos.y, pos.z)
    local t = GetGameTimer() + 8000
    while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < t and Prop.me.visit == visit do
        RequestCollisionAtCoord(pos.x, pos.y, pos.z)
        Wait(0)
    end
    if Prop.me.visit ~= visit then return pos end      -- over meanwhile: the player is somebody else's now
    if outside then
        -- Their outside spots are where the feet go (they warp with SET_ENTITY_COORDS); ours puts the root there.
        -- Some are below the surface (79's garage exit: 0.4 m under its driveway), which left the player in the
        -- ground to fall through it: stand them on the ground under the spot instead.
        local ok, gz = GetGroundZFor_3dCoord(pos.x, pos.y, pos.z + 3.0, false)
        if ok and math.abs(gz - pos.z) < 3.0 then
            pos = vector3(pos.x, pos.y, gz + 1.0)
            SetEntityCoordsNoOffset(ped, pos.x, pos.y, pos.z, false, false, false)
        end
    end
    FreezeEntityPosition(ped, false)
    return pos
end

-- ---- the scene tool (SceneTool_public.sch) -------------------------------------------------------------

local cams = {}

local GAMEPLAY = -9999   -- rockstar.py's stand-in for "wherever the gameplay camera is"

local function camPos(v)
    if type(v) == 'table' and v.x == GAMEPLAY then return GetGameplayCamCoord() end
    return Prop.vec(v)
end

local function camRot(v)
    if type(v) == 'table' and v.x == GAMEPLAY then return GetGameplayCamRot(2) end
    return Prop.vec(v)
end

local function fov(f)
    if f == GAMEPLAY then return GetGameplayCamFov() end
    return (f or 50) + 0.0
end

function Prop.destroyCams()
    for _, cam in pairs(cams) do
        if DoesCamExist(cam) then DestroyCam(cam, false) end
    end
    cams = {}
end

--- SceneTool_ExecutePan: two cameras, interpolated over the pan's duration, with a hand shake (and a far clip
--- on both when given: their drive-in's SET_CAM_FAR_CLIP(1000)).
function Prop.pan(pan, farClip)
    Prop.destroyCams()
    local c0 = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    local c1 = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    cams = { c0, c1 }
    local s, e = pan.mstart or {}, pan.mend or {}
    SetCamCoord(c0, camPos(s.vpos).x, camPos(s.vpos).y, camPos(s.vpos).z)
    local r0 = camRot(s.vrot)
    SetCamRot(c0, r0.x, r0.y, r0.z, 2)
    SetCamFov(c0, fov(pan.ffov))
    local p1 = camPos(e.vpos)
    SetCamCoord(c1, p1.x, p1.y, p1.z)
    local r1 = camRot(e.vrot)
    SetCamRot(c1, r1.x, r1.y, r1.z, 2)
    SetCamFov(c1, fov(pan.ffov))
    ShakeCam(c0, 'HAND_SHAKE', (pan.fshake or 0) + 0.0)
    ShakeCam(c1, 'HAND_SHAKE', (pan.fshake or 0) + 0.0)
    if farClip then
        SetCamFarClip(c0, farClip + 0.0)
        SetCamFarClip(c1, farClip + 0.0)
    end
    if (pan.fduration or 0) > 0.1 then
        SetCamActiveWithInterp(c1, c0, math.floor(pan.fduration * 1000 + 0.5), 1, 1)
    else
        SetCamActive(c0, true)
    end
    RenderScriptCams(true, false, 0, true, false)
end

--- SceneTool_ExecuteCut: one still camera with a hand shake.
function Prop.cut(cut)
    Prop.destroyCams()
    local c = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    cams = { c }
    local m = cut.mcam or {}
    local p, r = camPos(m.vpos), camRot(m.vrot)
    SetCamCoord(c, p.x, p.y, p.z)
    SetCamRot(c, r.x, r.y, r.z, 2)
    SetCamFov(c, fov(cut.ffov))
    ShakeCam(c, 'HAND_SHAKE', (cut.fshake or 0) + 0.0)
    SetCamActive(c, true)
    RenderScriptCams(true, false, 0, true, false)
end

--- A still camera (their SET_CAM_PARAMS), optionally with a hand shake and a far clip.
function Prop.stillCam(pos, rot, f, shake, farClip)
    Prop.destroyCams()
    local c = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    cams = { c }
    SetCamCoord(c, pos.x, pos.y, pos.z)
    SetCamRot(c, rot.x, rot.y, rot.z, 2)
    SetCamFov(c, (f or 50) + 0.0)
    if farClip then SetCamFarClip(c, farClip + 0.0) end
    if shake then ShakeCam(c, 'HAND_SHAKE', shake + 0.0) end
    SetCamActive(c, true)
    RenderScriptCams(true, false, 0, true, false)
end

function Prop.endCams()
    RenderScriptCams(false, false, 0, true, false)
    Prop.destroyCams()
end

--- The local player's owned properties: { [slot] = { property, variation } } and { [property] = slot }.
function Prop.myOwned()
    local bySlot, byProperty = {}, {}
    for _, e in ipairs(LocalPlayer.state.pdOwned or {}) do
        bySlot[e.s] = { property = e.p, variation = e.v }
        byProperty[e.p] = e.s
    end
    return bySlot, byProperty
end

--- Every other player owning a property in this building: { { serverId, property, slot }, ... }.
function Prop.otherOwners(building)
    local out = {}
    local me = GetPlayerServerId(PlayerId())
    for _, player in ipairs(GetActivePlayers()) do
        local sid = GetPlayerServerId(player)
        if sid ~= me then
            for _, e in ipairs(Player(sid).state.pdOwned or {}) do
                if Prop.building(e.p) == building then
                    out[#out + 1] = { serverId = sid, property = e.p, slot = e.s, player = player }
                end
            end
        end
    end
    return out
end

function Prop.wanted()
    return GetPlayerWantedLevel(PlayerId()) > 0
end
