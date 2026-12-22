-- The on-foot transitions inside, the way AM_MP_PROPERTY_INT plays them with bUseNewEntryAnims (GTA Online):
--   leaving   TRAN_ANIM_APT_TO_WORLD / APT_TO_GARAGE (the front door) and GARAGE_TO_APT (the high-end garage's
--             lift, or the medium / low-end garage's door): the player walks to their spot (TASK_PED_SLIDE_TO_COORD,
--             the NAVIGATE stage), then a clone of them plays the scene (mp_doorbell / anim@apt_trans@elevator)
--             with a copy of the door, seen through the scene's own camera or their fixed one, until the phase
--             their data says the transition is done; the real player is hidden meanwhile.
--   arriving  TRAN_ANIM_WALK_INTO_PROPERTY (through the front door), WALK_INTO_GARAGE (the medium / low-end garage
--             door) and ELEVATOR_TO_GARAGE (TRANS_ANIM_WALK_OUT_OF_GARAGE_ELEVATOR: out of the 10-car garage's lift,
--             its doors sliding open): under the fade, the clone starts the scene, the screen fades in at phase 0.01,
--             and when it is done the player stands where the clone ended up.
-- Their numbers come from data/transitions.json (tools/property/transitions.py runs GET_TRANS_ANIM_DETAILS per
-- apartment; "runner" holds the literal numbers of their runner). Everything here is local to this player:
-- clone, door copies, cameras (others see the player hidden while it plays, as theirs fades them out).

Trans = {}

local raw = LoadResourceFile(GetCurrentResourceName(), 'data/transitions.json')
local D = raw and json.decode(raw) or { properties = {}, runner = {} }
local R = D.runner or {}

local SIZE_LARGE = 6                                           -- PROP_SIZE_TYPE_LARGE_APT
local TIMEOUT = 15000                                          -- ours: a scene that never reaches its phase

local function v3(v)
    if type(v) ~= 'table' then return nil end
    local x, y, z = v.x or v[1], v.y or v[2], v.z or v[3]
    if not x then return nil end
    return vector3(x + 0.0, y + 0.0, z + 0.0)
end

local function zero(v) return not v or (math.abs(v.x) + math.abs(v.y) + math.abs(v.z)) < 0.001 end

local function variation(property)
    local inst = LocalPlayer.state.pdProperty
    return inst and inst.property == property and tonumber(inst.variation) or 0
end

--- Their details for one transition of a property (custom apartments per style).
function Trans.get(property, name)
    local var = variation(property)
    local p = D.properties[('%d:%d'):format(property, var)] or D.properties[tostring(property)]
        or D.properties[('%d:1'):format(property)]
    return p and p[name]
end

local function loadDict(dict)
    if not dict or dict == '' then return false end
    RequestAnimDict(dict)
    local t = GetGameTimer() + 5000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(0) end
    return HasAnimDictLoaded(dict)
end

local function loadModel(model)
    if not model or model == 0 or not IsModelInCdimage(model) then return false end
    RequestModel(model)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < t do Wait(0) end
    return HasModelLoaded(model)
end

local function modelOf(name)
    if type(name) == 'number' then return name end
    if type(name) == 'string' and name ~= '' and name ~= 'DUMMY_MODEL_FOR_SCRIPT' then return joaat(name) end
    return 0
end

--- Their CREATE_CLONE_OF_PLAYER: a local copy of the player, out of sight until the scene places it.
local function makeClone()
    local ped = PlayerPedId()
    local c = GetEntityCoords(ped)
    local clone = CreatePed(4, GetEntityModel(ped), c.x, c.y, c.z - 10.0, GetEntityHeading(ped), false, false)
    ClonePedToTarget(ped, clone)
    SetEntityProofs(clone, true, true, true, true, true, true, true, true)
    SetEntityInvincible(clone, true)
    SetBlockingOfNonTemporaryEvents(clone, true)
    SetPedCanRagdoll(clone, false)
    local t = GetGameTimer() + 5000
    while GetGameTimer() < t and (not HaveAllStreamingRequestsCompleted(clone) or not HasPedHeadBlendFinished(clone)) do Wait(0) end
    return clone
end

local function hidePlayer(hide)
    local ped = PlayerPedId()
    SetEntityVisible(ped, not hide, false)
    SetEntityCollision(ped, not hide, not hide)
    FreezeEntityPosition(ped, hide)
    Prop.control(not hide)
end

--- The property's door n (GET_PROPERTY_INTERIOR_DOORS: 0 the entrance, 1 the garage's door to the stairs).
local function interiorDoor(property, n)
    local var = variation(property)
    local row = (var > 0 and Prop.t('GET_PROPERTY_INTERIOR_DOORS', property, n, var))
        or Prop.t('GET_PROPERTY_INTERIOR_DOORS', property, n, -1)
    local d = row and row[2]
    if not d or not d.vcoords then return nil end
    return { coords = v3(d.vcoords), model = modelOf(d.doormodel) }
end

-- ---- the 10-car garage's lift doors (FILL_GARAGE_ELEVATOR_DOOR_DETAILS, MOVE_ELEVATOR_DOOR) --------------------

local Lift = {}
local standing            -- the frozen pair that stands shut while you are in the garage (see below)

--- A lift scene's doors, or (standingDoors) the pair that stands shut. A scene's doors take the standing
--- pair's place: two copies on one spot would show through each other as they slide.
function Lift.make(standingDoors)
    if not standingDoors and standing then
        local s = standing
        standing = nil
        Lift.remove(s)
    end
    local model = joaat(R.liftModel or 'v_ilev_garageliftdoor')
    if not loadModel(model) then return nil end
    local h = R.liftHide
    if h then CreateModelHideExcludingScriptObjects(h.pos[1] + 0.0, h.pos[2] + 0.0, h.pos[3] + 0.0, h.radius + 0.0, model, true) end
    local lift = { model = model, doors = {}, open = false, sound = -1, stage = 0 }
    for i, d in ipairs(R.liftDoors or {}) do
        local c = v3(d.closed)
        local obj = CreateObjectNoOffset(model, c.x, c.y, c.z, false, false, true)   -- their bForceToBeObject: a door model is otherwise turned into a door and not made
        SetEntityRotation(obj, d.rot[1] + 0.0, d.rot[2] + 0.0, d.rot[3] + 0.0, 2, true)
        FreezeEntityPosition(obj, true)
        -- Their FORCE_ROOM_FOR_ENTITY(door, garageInterior, "GtaMloRoom001"): an object outside the room the
        -- camera is in isn't drawn.
        local interior = GetInteriorAtCoords(c.x, c.y, c.z)
        if interior ~= 0 then ForceRoomForEntity(obj, interior, joaat(R.liftRoom or 'GtaMloRoom001')) end
        lift.doors[i] = { obj = obj, closed = c, opened = v3(d.open) }
    end
    lift.standing = standingDoors
    if not standingDoors then Trans.liftScenes = (Trans.liftScenes or 0) + 1 end
    if not standingDoors then RequestScriptAudioBank('LIFTS', false) end
    return lift
end

--- Every frame: each door slides toward its target at their 0.4 m/s; their DO_GARAGE_ELEVATOR_SOUNDS.
function Lift.step(lift)
    if not lift then return end
    local step = (R.liftSpeed or 0.4) * GetFrameTime()
    local allOpen, allClosed = true, true
    for _, d in ipairs(lift.doors) do
        if DoesEntityExist(d.obj) then
            local target = lift.open and d.opened or d.closed
            local c = GetEntityCoords(d.obj)
            local delta = target - c
            local dist = #delta
            if dist > 0.001 then
                local nc = dist <= step and target or (c + delta / dist * step)
                SetEntityCoordsNoOffset(d.obj, nc.x, nc.y, nc.z, false, false, false)
            end
            if #(GetEntityCoords(d.obj) - d.opened) > 0.01 then allOpen = false end
            if #(GetEntityCoords(d.obj) - d.closed) > 0.01 then allClosed = false end
        end
    end
    -- OPENING while they move apart, OPENED, CLOSING, CLOSED (MP_PROPERTIES_ELEVATOR_DOORS).
    if lift.stage == 0 and not allClosed then
        lift.sound = GetSoundId()
        PlaySoundFrontend(lift.sound, 'OPENING', 'MP_PROPERTIES_ELEVATOR_DOORS', true)
        Sounds.heard('lift OPENING')
        lift.stage = 1
    elseif lift.stage == 1 and allOpen then
        StopSound(lift.sound) ReleaseSoundId(lift.sound) lift.sound = -1
        if lift.tone and DoesEntityExist(lift.tone) then
            PlaySoundFromEntity(-1, 'Tone', lift.tone, 'LIFT_POSH_SOUNDSET', false, 0)
            Sounds.heard('lift Tone')
        end
        PlaySoundFrontend(-1, 'OPENED', 'MP_PROPERTIES_ELEVATOR_DOORS', true)
        Sounds.heard('lift OPENED')
        lift.stage = 2
    elseif lift.stage == 2 and not allOpen then
        lift.sound = GetSoundId()
        PlaySoundFrontend(lift.sound, 'CLOSING', 'MP_PROPERTIES_ELEVATOR_DOORS', true)
        Sounds.heard('lift CLOSING')
        lift.stage = 3
    elseif lift.stage == 3 and allClosed then
        StopSound(lift.sound) ReleaseSoundId(lift.sound) lift.sound = -1
        PlaySoundFrontend(-1, 'CLOSED', 'MP_PROPERTIES_ELEVATOR_DOORS', true)
        Sounds.heard('lift CLOSED')
        lift.stage = 4
    end
    lift.isOpen, lift.isClosed = allOpen, allClosed
end

function Lift.remove(lift)
    if not lift then return end
    if lift.sound ~= -1 then StopSound(lift.sound) ReleaseSoundId(lift.sound) end
    for _, d in ipairs(lift.doors) do
        if DoesEntityExist(d.obj) then DeleteEntity(d.obj) end
    end
    local h = R.liftHide
    if h then RemoveModelHide(h.pos[1] + 0.0, h.pos[2] + 0.0, h.pos[3] + 0.0, h.radius + 0.0, lift.model, false) end
    SetModelAsNoLongerNeeded(lift.model)
    if lift == standing then standing = nil end
    if not lift.standing then Trans.liftScenes = math.max(0, (Trans.liftScenes or 0) - 1) end
    -- A scene's doors gone with the player still in the garage: the standing pair goes straight back, before
    -- the map's own doors can show (they slide open for anyone close).
    if not lift.standing and Lift.wanted() then standing = Lift.make(true) end
end

-- ---- the lift standing shut (SERVER_CREATE_DOORS, MAINTAIN_ELEVATOR_DOORS) ------------------------------------
-- Their garage with a lift keeps the map's lift doors out of the way (GET_PROPERTY_INTERIOR_DOORS gives them
-- DOORSTATE_FORCE_OPEN_THIS_FRAME) and puts two frozen, closed doors of theirs on FILL_GARAGE_ELEVATOR_DOOR_DETAILS's
-- spots, forced into GtaMloRoom001: the lift never opens as you walk up to it (Joe, 2026-12-04: "the elevator
-- doors still open when you are stood in front of them"). Ours: the map's doors hidden (as the scenes do) and
-- the same frozen pair, local to each player in the garage (theirs are network objects for the instance).

function Lift.wanted()
    local property = Prop.me.stage ~= 'outside' and Prop.me.part == 'garage' and Prop.me.property
    return property and (Prop.garageSize(property) or 0) >= 10 or false
end

CreateThread(function()
    while true do
        if Lift.wanted() then
            -- A scene's doors are about while Trans.liftScenes > 0; they hand back to a standing pair themselves.
            if not standing and (Trans.liftScenes or 0) == 0 then standing = Lift.make(true) end
        elseif standing then
            Lift.remove(standing)
        end
        Wait(250)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and standing then Lift.remove(standing) end
end)

--- Dev: the standing lift ({ wanted, standing doors' positions, scenes running, stage, part }).
exports('devLift', function()
    local doors = {}
    for i, d in ipairs(standing and standing.doors or {}) do
        local c = DoesEntityExist(d.obj) and GetEntityCoords(d.obj)
        doors[i] = c and { c.x, c.y, c.z } or false
    end
    return { wanted = Lift.wanted(), standing = standing ~= nil, doors = doors, scenes = Trans.liftScenes or 0,
        stage = Prop.me.stage, part = Prop.me.part or false, property = Prop.me.property or false }
end)

--- Close the doors after the player has taken over, then take them away (their stage 5 onwards).
local function closeLiftLater(lift)
    if not lift then return end
    CreateThread(function()
        lift.open = false
        local t = GetGameTimer() + 5000
        while GetGameTimer() < t do
            Lift.step(lift)
            if lift.isClosed and lift.stage >= 4 then break end
            Wait(0)
        end
        Lift.remove(lift)
    end)
end

-- ---- a door scene -------------------------------------------------------------------------------------------

--- Everything a scene made, for cleaning up.
local function newRun()
    return { objs = {}, hides = {}, cams = {} }
end

local function cleanup(run)
    if not run then return end
    for _, cam in ipairs(run.cams) do
        if DoesCamExist(cam) then DestroyCam(cam, false) end
    end
    if run.renderedCam then RenderScriptCams(false, false, 0, true, false) end
    Prop.endCams()
    if run.clone and DoesEntityExist(run.clone) then DeleteEntity(run.clone) end
    for _, obj in ipairs(run.objs) do
        if DoesEntityExist(obj) then DeleteEntity(obj) end
    end
    for _, h in ipairs(run.hides) do
        RemoveModelHide(h.c.x, h.c.y, h.c.z, h.r, h.model, false)
    end
    if run.dict then RemoveAnimDict(run.dict) end
end

--- The door copy their CREATE_TRANS_ANIM_PROPS makes, at the start of its animation, with the map's door hidden.
local function sceneDoor(run, door, dict, anim, loc, rot)
    if not door or door.model == 0 or not loadModel(door.model) then return nil end
    local r = (R.doorHide or 5.0) + 0.0
    CreateModelHideExcludingScriptObjects(door.coords.x, door.coords.y, door.coords.z, r, door.model, true)
    run.hides[#run.hides + 1] = { c = door.coords, r = r, model = door.model }
    local p = GetAnimInitialOffsetPosition(dict, anim, loc.x, loc.y, loc.z, rot.x, rot.y, rot.z, 0.0, 2)
    local o = GetAnimInitialOffsetRotation(dict, anim, loc.x, loc.y, loc.z, rot.x, rot.y, rot.z, 0.0, 2)
    local obj = CreateObjectNoOffset(door.model, p.x, p.y, p.z, false, false, true)
    SetEntityRotation(obj, o.x, o.y, o.z, 2, true)
    run.objs[#run.objs + 1] = obj
    return obj
end

--- The scene's camera: the animated one in the scene (TRAN_ANIM_BS_SCRIPT_CAM_IN_SCENE), else their fixed one
--- with a 0.25 hand shake, else none (the gameplay camera).
local function sceneCamera(run, d, sid)
    local camAnim = d.anims and d.anims.SYNC_SCENE_CAM or ''
    if d.camInScene and camAnim ~= '' then
        local cam = CreateCam('DEFAULT_ANIMATED_CAMERA', false)
        run.cams[#run.cams + 1] = cam
        PlaySynchronizedCamAnim(cam, sid, camAnim, d.dict)
        SetCamFarClip(cam, 1000.0)
        SetCamActive(cam, true)
        RenderScriptCams(true, false, 0, true, false)
        run.renderedCam = true
    elseif d.camera and v3(d.camera[1]) and not zero(v3(d.camera[1])) then
        Prop.stillCam(v3(d.camera[1]), v3(d.camera[2]) or vector3(0, 0, 0), d.camera[3] or 50.0, R.sceneShake or 0.25, 1000.0)
    end
end

--- Play one recorded scene. how = 'leave' (walk there first; ends with the screen faded out) or 'arrive' (the
--- screen is faded out when it starts; fades in at their phase; the player takes the clone's place at the end).
--- Returns true when it played.
local function playScene(property, name, d, how)
    local visit = Prop.me.visit
    Trans.last = { name = name, how = how, step = 'start' }
    local pedAnim = d.anims and d.anims.SYNC_SCENE_PED_A or ''
    if pedAnim == '' or not d.scene or not v3(d.scene[1]) or zero(v3(d.scene[1])) then return false end
    local run = newRun()
    if not loadDict(d.dict) then return false end
    run.dict = d.dict
    local ped = PlayerPedId()
    local loc, rot = v3(d.scene[1]), v3(d.scene[2]) or vector3(0, 0, 0)
    local size = Prop.sizeType(property)

    -- Their NAVIGATE stage: the player slides to their spot first.
    if how == 'leave' then
        local walk = d.walk and d.walk[1]
        local wp = walk and v3(walk[1])
        if wp and not zero(wp) then
            Prop.control(false)
            TaskPedSlideToCoord(ped, wp.x, wp.y, wp.z, (walk[2] or 0.0) + 0.0, 1.0)
            local t = GetGameTimer() + 3000
            while GetGameTimer() < t and Prop.me.visit == visit and #(GetEntityCoords(ped).xy - wp.xy) > 0.3 do HideHudAndRadarThisFrame() Wait(0) end
        end
    end

    -- The clone first (it takes a moment to stream in): a scene made before anyone is in it is dropped.
    Trans.last.step = 'clone'
    local clone = makeClone()
    run.clone = clone

    -- The door copy: the entrance (door 0), or the medium / low-end garage's door (door 1), which plays its own
    -- animation from their literal spot; the high-end garage's lift gets its two sliding doors.
    local doorAnim = d.anims and d.anims.SYNC_SCENE_DOOR or ''
    local own = R.garageDoor and R.garageDoor[name .. ':' .. tostring(size)]
    local lift, doorObj
    if doorAnim ~= '' then
        local door = interiorDoor(property, (name == 'WALK_INTO_GARAGE' or name == 'GARAGE_TO_APT') and 1 or 0)
        if own then
            doorObj = sceneDoor(run, door, d.dict, doorAnim, v3(own[1]), v3(own[2]))
        else
            doorObj = sceneDoor(run, door, d.dict, doorAnim, loc, rot)
        end
    elseif name == 'GARAGE_TO_APT' and size == SIZE_LARGE then
        lift = Lift.make()
    end

    if Prop.me.visit ~= visit then                  -- the visit ended while it loaded
        cleanup(run)
        if lift then Lift.remove(lift) end
        return false
    end
    -- Then the scene, with everything added in the same frame.
    hidePlayer(true)
    Trans.last.step = 'scene'
    local sid = CreateSynchronizedScene(loc.x, loc.y, loc.z, rot.x, rot.y, rot.z, 2)
    TaskSynchronizedScene(clone, sid, d.dict, pedAnim, 1000.0, -1000.0, 4, 0, 1000.0, 0)
    if doorObj then
        if own then
            local dl, dr = v3(own[1]), v3(own[2])
            local dsid = CreateSynchronizedScene(dl.x, dl.y, dl.z, dr.x, dr.y, dr.z, 2)
            PlaySynchronizedEntityAnim(doorObj, dsid, doorAnim, d.dict, 1000.0, -1000.0, 0, 1000.0)
        else
            PlaySynchronizedEntityAnim(doorObj, sid, doorAnim, d.dict, 1000.0, -1000.0, 0, 1000.0)
        end
    end
    if d.keepLast then SetSynchronizedSceneHoldLastFrame(sid, true) end
    sceneCamera(run, d, sid)
    ForcePedAiAndAnimationUpdate(clone, false, false)

    local complete = tonumber(d.complete) or 0.99
    -- Their DO_APARTMENT_DOOR_SOUNDS for the apartment's front door.
    local sounds = (name == 'APT_TO_WORLD' or name == 'APT_TO_GARAGE' or name == 'WALK_INTO_PROPERTY')
        and Sounds.door('inside', property, d.dict, name) or nil
    -- Their DO_GARAGE_ELEVATOR_SOUNDS: the posh lift's tone from the clone as the doors finish opening.
    if lift then lift.tone = clone end
    local fadedIn = how ~= 'arrive'
    -- The scene only counts as running a frame or two after it is made: until then it is not over.
    local t = GetGameTimer() + 2000
    while not IsSynchronizedSceneRunning(sid) and GetGameTimer() < t and Prop.me.visit == visit do HideHudAndRadarThisFrame() Wait(0) end
    run.ran = IsSynchronizedSceneRunning(sid)
    Trans.last.ran = run.ran and true or false
    local started = GetGameTimer()
    while run.ran and GetGameTimer() - started < TIMEOUT and Prop.me.visit == visit do
        HideHudAndRadarThisFrame()
        local running = IsSynchronizedSceneRunning(sid)
        local phase = running and GetSynchronizedScenePhase(sid) or 1.0
        if not fadedIn and phase > (R.fadeInPhase or 0.01) then
            Prop.fadeIn(R.fadeInMs or 250)
            fadedIn = true
        end
        if lift then
            local s = R.liftScene or { open = 0.22, close = 0.72 }
            lift.open = phase > s.open and phase <= s.close
            Lift.step(lift)
        end
        Sounds.step(sounds, sid)
        if not running or phase >= complete then break end
        Wait(0)
    end
    Sounds.finish(sounds, sid, d.dict, pedAnim)

    if Prop.me.visit ~= visit then
        cleanup(run)
        if lift then Lift.remove(lift) end
        return false
    end
    if how == 'arrive' then
        -- Their FINISHING stage: the player stands where the clone ended up, and the gameplay camera takes over.
        -- A scene that never ran leaves the player where they were put.
        local c, h = GetEntityCoords(clone), GetEntityHeading(clone)
        if run.ran and #(c - loc) < 10.0 then
            SetEntityCoordsNoOffset(ped, c.x, c.y, c.z, false, false, false)
            SetEntityHeading(ped, h)
        end
        cleanup(run)
        hidePlayer(false)
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
        if not fadedIn then Prop.fadeIn(R.fadeInMs or 250) end
    else
        Prop.fadeOut(250)
        cleanup(run)
        if lift then Lift.remove(lift) end
        -- The player stays hidden and still under the fade: the caller warps them and shows them again.
    end
    return run.ran
end

-- ---- out of the 10-car garage's lift (TRANS_ANIM_WALK_OUT_OF_GARAGE_ELEVATOR) --------------------------------

local function liftOut(d)
    local o = R.liftOut
    local walk = d and d.walk and d.walk[1]
    local wp = walk and v3(walk[1])
    if not o or not wp or zero(wp) then return false end
    local run, visit = newRun(), Prop.me.visit
    local lift = Lift.make()
    local ped = PlayerPedId()
    local clone = makeClone()
    run.clone = clone
    hidePlayer(true)
    local p = v3(o.pos)
    SetEntityCoordsNoOffset(clone, p.x, p.y, p.z, false, false, false)
    SetEntityHeading(clone, o.heading + 0.0)
    FreezeEntityPosition(clone, false)
    -- Their camera, turning over 5.6 s, with a 0.15 hand shake.
    local c0 = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    local c1 = CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    run.cams = { c0, c1 }
    local cp, r0, r1 = v3(o.cam), v3(o.rotFrom), v3(o.rotTo)
    for _, pair in ipairs({ { c0, r0 }, { c1, r1 } }) do
        SetCamCoord(pair[1], cp.x, cp.y, cp.z)
        SetCamRot(pair[1], pair[2].x, pair[2].y, pair[2].z, 2)
        SetCamFov(pair[1], o.fov + 0.0)
        ShakeCam(pair[1], 'HAND_SHAKE', o.shake + 0.0)
    end
    SetCamActiveWithInterp(c1, c0, o.turnMs, 1, 1)
    RenderScriptCams(true, false, 0, true, false)
    run.renderedCam = true
    Prop.fadeIn(R.fadeInMs or 250)

    local t0 = GetGameTimer()
    local toned, walking = false, false
    while GetGameTimer() - t0 < (o.toneMs or 600) + (o.walkMs or 10000) + 5000 and Prop.me.visit == visit do
        HideHudAndRadarThisFrame()
        local now = GetGameTimer() - t0
        if not toned and now >= (o.toneMs or 600) then
            PlaySoundFromEntity(-1, 'Tone', clone, 'LIFT_POSH_SOUNDSET', false, 0)
            Sounds.heard('lift Tone (out)')
            if lift then lift.open = true end
            toned = true
        end
        Lift.step(lift)
        if toned and not walking and (not lift or lift.isOpen) then
            TaskGoStraightToCoord(clone, wp.x, wp.y, wp.z, 1.0, 20000, (walk[2] or 0.0) + 0.0, 0.1)
            walking = GetGameTimer()
        end
        if walking and (#(GetEntityCoords(clone).xy - wp.xy) < 0.5 or GetGameTimer() - walking > (o.walkMs or 10000)) then
            break
        end
        Wait(0)
    end
    if Prop.me.visit ~= visit then
        cleanup(run)
        if lift then Lift.remove(lift) end
        return false
    end
    local c, h = GetEntityCoords(clone), GetEntityHeading(clone)
    SetEntityCoordsNoOffset(ped, c.x, c.y, c.z, false, false, false)
    SetEntityHeading(ped, h)
    cleanup(run)
    hidePlayer(false)
    SetGameplayCamRelativeHeading(0.0)
    SetGameplayCamRelativePitch(0.0, 1.0)
    closeLiftLater(lift)
    return true
end

-- ---- what the interior asks for ---------------------------------------------------------------------------

local function hasLift(property)
    return (Prop.garageSize(property) or 0) >= 10
end

--- Leaving part of a property on foot. to = 'world' | 'garage' (from the apartment) or 'house' (from the
--- garage). Returns true when their scene played; the screen is then faded out and the player hidden.
function Trans.leave(property, from, to)
    local name
    if from == 'house' then
        name = to == 'garage' and 'APT_TO_GARAGE' or 'APT_TO_WORLD'
    elseif from == 'garage' and to == 'house' then
        name = 'GARAGE_TO_APT'
    end
    local d = name and Trans.get(property, name)
    if not d then return false end
    local ok, played = pcall(playScene, property, name, d, 'leave')
    if not ok then print('pd_property transitions:', played) end
    return ok and played
end

--- Arriving in part of a property on foot, with the screen faded out and the player already placed inside.
--- part = 'house' | 'garage'. Returns true when their scene played (the screen is then faded in).
function Trans.arrive(property, part)
    local ok, played
    if part == 'house' then
        local d = Trans.get(property, 'WALK_INTO_PROPERTY')
        if d then ok, played = pcall(playScene, property, 'WALK_INTO_PROPERTY', d, 'arrive') end
    elseif hasLift(property) then
        ok, played = pcall(liftOut, Trans.get(property, 'ELEVATOR_TO_GARAGE'))
    else
        local d = Trans.get(property, 'WALK_INTO_GARAGE')
        if d then ok, played = pcall(playScene, property, 'WALK_INTO_GARAGE', d, 'arrive') end
    end
    if ok == false then
        print('pd_property transitions:', played)
        Trans.last = Trans.last or {}
        Trans.last.error = tostring(played)
    end
    if not played then hidePlayer(false) end
    return ok and played
end

--- Dev: their details for a property's transition.
exports('devTransition', function(property, name) return Trans.get(property, name) end)
--- Dev: what the last transition did (name, step reached, whether the scene ran, an error).
exports('devTransitionLast', function() return Trans.last end)
--- Dev: play an arrival or a leaving scene where the player stands (inside their property).
exports('devTransitionPlay', function(how, a, b)
    local property = Prop.me.property
    if not property then return 'not inside' end
    Prop.fadeOut(250)
    if how == 'leave' then Trans.leave(property, a, b) Scenes.cleanup() Prop.fadeIn(250)
    else if not Trans.arrive(property, a) then Prop.fadeIn(250) end end
    return Trans.last
end)
