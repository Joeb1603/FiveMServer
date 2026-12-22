-- Their front-door cutscenes, the way GTA Online plays them (bUseNewEntryAnims is on in AM_MP_PROPERTY_EXT):
--   in   RUN_ENTRY_CUTSCENE(ENTRY_CUTSCENE_TYPE_FRONT_DOOR): a clone of the player and a copy of the building's
--        door play anim@apt_trans@hinge_r|l "ext_player" / "ext_door" as a synced scene at the building's
--        enter scene spot (GET_TRANSITION_ENTER_SCENE_DETAILS), seen through their transition camera
--        (GET_PROPERTY_TRANSITION_CAM_DETAILS, walking in) with a 0.25 hand shake; the real door is hidden
--        meanwhile. From phase 0.6 (or after 5 s) the second cut: the building's establishing pan (scene 1,
--        SceneTool_ExecutePan) for its duration plus its exit delay.
--   out  TRAN_ANIM_OUT_APT_EXT_DOOR in AM_MP_PROPERTY_INT: the same pair at the exit scene spot
--        (GET_TRANSITION_EXIT_SCENE_DETAILS, GET_TRANSITION_EXIT_SCENE_ANIM_DICT), their transition camera
--        walking out; then the player stands at one of their exit spawn points.
-- Everything here is local to this player (clone, door copy, cameras).

Scenes = {}

local HINGE_L_BUILDINGS = { [17] = true, [20] = true, [58] = true, [59] = true, [61] = true, [62] = true,
                            [64] = true, [67] = true }  -- GET_ENTRY_CUTSCENE_DATA: 17, 20, 58, stilts 1B 2B 4B 5A 7A 13A
local START_PHASE = 0.2            -- their fStartPhase for the front door
local SECOND_CUT_PHASE = 0.6       -- their fSyncedSceneCompleteStage

local function loadDict(dict)
    RequestAnimDict(dict)
    local t = GetGameTimer() + 5000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(0) end
    return HasAnimDictLoaded(dict)
end

local function loadModel(model)
    if not IsModelInCdimage(model) then return false end
    RequestModel(model)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < t do Wait(0) end
    return HasModelLoaded(model)
end

--- The building's doors (GET_BUILDING_DOOR_DETAILS 0 and 1): { coords, model } or nil.
local function buildingDoor(building, i)
    local d = Prop.t('GET_BUILDING_DOOR_DETAILS', building, i)
    if not d or not d[2] then return nil end
    local det = d[2]
    if Prop.isZero(det.vcoords) then return nil end
    return { coords = Prop.vec(det.vcoords), model = det.doormodel and joaat(det.doormodel) or 0, loc = d[1] }
end

--- Their propertyDoors[1] if it is set, else [0] (the door the cutscene animates and hides).
local function animatedDoor(building)
    local d1 = buildingDoor(building, 1)
    if building ~= 5 and d1 then return d1 end
    return buildingDoor(building, 0)
end

local function makeClone()
    local ped = PlayerPedId()
    local model = GetEntityModel(ped)
    local c = GetEntityCoords(ped)
    local clone = CreatePed(4, model, c.x, c.y, c.z - 10.0, GetEntityHeading(ped), false, false)
    ClonePedToTarget(ped, clone)
    FreezeEntityPosition(clone, true)
    SetEntityProofs(clone, true, true, true, true, true, true, true, true)
    SetEntityInvincible(clone, true)
    SetBlockingOfNonTemporaryEvents(clone, true)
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

--- One front-door transition. dir 'in' or 'out'. Returns when the clone's part is over (phase 0.6 / 5 s).
local function frontDoor(property, entrance, dir)
    local visit = Prop.me.visit
    local building = Prop.building(property)
    local camKey = dir == 'in' and 1 or 0
    local cam = Prop.t('GET_PROPERTY_TRANSITION_CAM_DETAILS', building, entrance, camKey)
    local scene = Prop.t(dir == 'in' and 'GET_TRANSITION_ENTER_SCENE_DETAILS' or 'GET_TRANSITION_EXIT_SCENE_DETAILS', building, entrance)
    if not cam or not scene or Prop.isZero(scene.vloc) then return false end
    local dict
    if dir == 'in' then
        dict = HINGE_L_BUILDINGS[building] and 'anim@apt_trans@hinge_l' or 'anim@apt_trans@hinge_r'
    else
        dict = Prop.t('GET_TRANSITION_EXIT_SCENE_ANIM_DICT', building, entrance) or 'anim@apt_trans@hinge_r'
    end
    if not loadDict(dict) then return false end
    local special = Prop.t('GET_SPECIAL_PROPERTY_DOOR_FOR_ANIMATION', building, entrance, dir == 'in' and 0 or 1)
    local door = animatedDoor(building)
    local doorModel = (special and special ~= 'DUMMY_MODEL_FOR_SCRIPT' and joaat(special)) or (door and door.model) or 0
    local obj
    if doorModel ~= 0 and loadModel(doorModel) then
        local c = GetEntityCoords(PlayerPedId())
        obj = CreateObjectNoOffset(doorModel, c.x, c.y, c.z - 20.0, false, false, true)
    end
    local clone = makeClone()
    if Prop.me.visit ~= visit then
        if DoesEntityExist(clone) then DeleteEntity(clone) end
        if obj and DoesEntityExist(obj) then DeleteEntity(obj) end
        return false
    end
    hidePlayer(true)

    local sLoc, sRot = Prop.vec(scene.vloc), Prop.vec(scene.vrot)
    local hidden
    if door then
        CreateModelHide(door.coords.x, door.coords.y, door.coords.z, 1.0, door.model, true)
        hidden = door
    end
    Prop.stillCam(Prop.vec(cam.vloc), Prop.vec(cam.vrot), cam.ifov or 50, 0.25, 1000.0)
    local sid = CreateSynchronizedScene(sLoc.x, sLoc.y, sLoc.z, sRot.x, sRot.y, sRot.z, 2)
    FreezeEntityPosition(clone, false)
    TaskSynchronizedScene(clone, sid, dict, 'ext_player', 1000.0, -1000.0, 4, 0, 1000.0, 0)
    if obj then
        PlaySynchronizedEntityAnim(obj, sid, 'ext_door', dict, 1000.0, -1000.0, 0, 1000.0)
    end
    SetSynchronizedScenePhase(sid, START_PHASE)
    -- Their DO_APARTMENT_DOOR_SOUNDS (EXT going in, INT's TRAN_ANIM_OUT_APT_EXT_DOOR coming out).
    local sounds = Sounds.door(dir == 'in' and 'enter' or 'exit', property, dict)

    local started = GetGameTimer()
    while GetGameTimer() - started < 5000 and Prop.me.visit == visit do
        HideHudAndRadarThisFrame()
        Sounds.step(sounds, sid)
        if IsSynchronizedSceneRunning(sid) and GetSynchronizedScenePhase(sid) > SECOND_CUT_PHASE then break end
        Wait(0)
    end
    Sounds.finish(sounds, sid, dict, 'ext_player')
    if DoesEntityExist(clone) then DeleteEntity(clone) end
    if obj and DoesEntityExist(obj) then DeleteEntity(obj) end
    if hidden then RemoveModelHide(hidden.coords.x, hidden.coords.y, hidden.coords.z, 1.0, hidden.model, false) end
    RemoveAnimDict(dict)
    return true
end

--- Walking in through the front door: the door transition, then scene 1's establishing pan.
--- The screen ends faded out, ready for the interior.
function Scenes.walkIn(property, entrance)
    local building, visit = Prop.building(property), Prop.me.visit
    local shown = frontDoor(property, entrance, 'in')
    if Prop.me.visit ~= visit then return end
    local s1 = Prop.scene(1, building, entrance)
    if shown and s1 and s1.ok then
        local pan = s1.scene.mpans and s1.scene.mpans['0']
        if pan then
            Prop.pan(pan)
            local wait = math.floor(((pan.fduration or 0) + (s1.scene.fexitdelay or 0)) * 1000)
            local t = GetGameTimer() + wait
            while GetGameTimer() < t and Prop.me.visit == visit do HideHudAndRadarThisFrame() Wait(0) end
        end
    end
    if Prop.me.visit ~= visit then return end
    Prop.fadeOut(500)
    Prop.endCams()
end

--- Walking out of the front door, after the warp outside (the screen is faded out when this starts).
function Scenes.walkOut(property, entrance)
    local building, visit = Prop.building(property), Prop.me.visit
    entrance = entrance or 0
    -- Stand at their exit spawn point first, so the camera and streaming are right.
    local spawn = Prop.t('GET_TRANSITION_ANIM_CUSTOM_EXIT_SPAWN_COORDS', building, entrance, 0)
    local p = Prop.prop(property)
    local exit = p and p.house and p.house.exits and p.house.exits['0']
    local pos, heading
    if spawn and not Prop.isZero(spawn.vloc) then
        pos, heading = Prop.vec(spawn.vloc), (spawn.vrot and spawn.vrot.z) or 0.0
    elseif exit then
        pos, heading = Prop.vec(exit.voutplayerloc), exit.foutplayerheading or 0.0
    end
    if pos then pos = Prop.warp(pos, heading, true) end
    if Prop.me.visit ~= visit then return end
    Prop.fadeIn(500)
    frontDoor(property, entrance, 'out')
    if Prop.me.visit ~= visit then return end      -- died in the doorway: they are at the police station by now
    Prop.endCams()
    hidePlayer(false)
    if pos then
        SetEntityCoordsNoOffset(PlayerPedId(), pos.x, pos.y, pos.z, false, false, false)
        SetEntityHeading(PlayerPedId(), heading + 0.0)
    end
    SetGameplayCamRelativeHeading(0.0)
end

--- Undo anything a scene left behind (death or a resource stop mid-scene).
function Scenes.cleanup()
    Prop.endCams()
    local ped = PlayerPedId()
    SetEntityVisible(ped, true, false)
    SetEntityCollision(ped, true, true)
    FreezeEntityPosition(ped, false)
    Prop.control(true)
end
