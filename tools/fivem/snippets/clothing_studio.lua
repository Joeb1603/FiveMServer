-- DEV: a photo studio for clothing audits (tools/clothing/audit.py and holes.py drive it). A local,
-- non-networked freemode ped stands in the character-creator room with a scripted camera on it, so
-- nobody else sees it and the player's own ped is untouched (just hidden from this camera).
--   STUDIO_CMD = 'setup'  STUDIO_SEX = 'm'|'f'        teleport there, spawn the ped, start the camera
--   STUDIO_CMD = 'dress'  STUDIO_PARTS = {{'c', slot, d, t}, {'p', slot, d, t}, ...}
--                         STUDIO_VIEW = 'wrists'|'upper'|'full'|'lower', STUDIO_ORBIT = degrees around the ped
--                         STUDIO_BACKDROP = true   flat magenta wall behind the ped (holes.py: anything
--                                                  see-through shows up as magenta inside the body)
--                         STUDIO_POSE = 'idle'|'arms'   frozen stance; 'arms' holds the arms away from the body
--   STUDIO_CMD = 'teardown'                            delete the ped and camera, back to the PD
local ROOM = vec4(402.9, -996.86, -99.0, 181.01)
local VIEWS = { -- camera offset from the ped (x right, y forward, z up), point looked at, fov
    wrists = { vec3(0.0, 1.05, -0.05), vec3(0.0, 0.0, -0.12), 50.0 },
    upper = { vec3(0.0, 1.75, 0.3), vec3(0.0, 0.0, 0.25), 50.0 },
    full = { vec3(0.0, 2.9, 0.25), vec3(0.0, 0.0, -0.1), 50.0 },
    lower = { vec3(0.0, 1.9, -0.45), vec3(0.0, 0.0, -0.55), 50.0 },
    body = { vec3(0.0, 3.4, 0.0), vec3(0.0, 0.0, -0.05), 40.0 },
}
local POSES = { -- {dict, clip, time 0..1}: played, then frozen, so every photo has the same stance
    idle = { 'mp_sleep', 'bind_pose_180', 0.0 },
    arms = { 'missfam5_yoga', 'a2_pose', 0.0 },
}
local S = STUDIO or {}
STUDIO = S

local function loadModel(model)
    RequestModel(model)
    local deadline = GetGameTimer() + 5000
    while not HasModelLoaded(model) and GetGameTimer() < deadline do Wait(0) end
end

local function placeCamera(view, orbit)
    local v = VIEWS[view] or VIEWS.upper
    local r = math.rad(orbit or 0.0)
    local c, s = math.cos(r), math.sin(r)
    local o = v[1]
    local pos = GetOffsetFromEntityInWorldCoords(S.ped, o.x * c - o.y * s, o.x * s + o.y * c, o.z)
    local look = GetOffsetFromEntityInWorldCoords(S.ped, v[2].x, v[2].y, v[2].z)
    SetCamCoord(S.cam, pos.x, pos.y, pos.z)
    PointCamAtCoord(S.cam, look.x, look.y, look.z)
    SetCamFov(S.cam, v[3])
    -- The backdrop wall stands behind the ped as seen from the camera, facing it.
    local dir = vec3(look.x - pos.x, look.y - pos.y, 0.0)
    local len = math.sqrt(dir.x * dir.x + dir.y * dir.y)
    dir = vec3(dir.x / len, dir.y / len, 0.0)
    local centre = vec3(look.x + dir.x * 0.9, look.y + dir.y * 0.9, look.z)
    local side = vec3(-dir.y, dir.x, 0.0)
    S.wall = {
        centre + side * 4.0 + vec3(0.0, 0.0, 3.0), centre - side * 4.0 + vec3(0.0, 0.0, 3.0),
        centre - side * 4.0 - vec3(0.0, 0.0, 3.0), centre + side * 4.0 - vec3(0.0, 0.0, 3.0),
    }
end

local function setPose(name)
    local pose = POSES[name]
    if not pose or S.pose == name then return end
    RequestAnimDict(pose[1])
    local deadline = GetGameTimer() + 3000
    while not HasAnimDictLoaded(pose[1]) and GetGameTimer() < deadline do Wait(0) end
    ClearPedTasksImmediately(S.ped)
    TaskPlayAnim(S.ped, pose[1], pose[2], 1000.0, 1000.0, -1, 1, 0.0, false, false, false)
    Wait(300)
    SetEntityAnimCurrentTime(S.ped, pose[1], pose[2], pose[3])
    SetEntityAnimSpeed(S.ped, pose[1], pose[2], 0.0)
    S.pose = name
end

if STUDIO_CMD == 'setup' then
    if S.ped and DoesEntityExist(S.ped) then DeleteEntity(S.ped) end
    local me = PlayerPedId()
    SetEntityCoords(me, ROOM.x + 2.0, ROOM.y + 1.5, ROOM.z, false, false, false, false)
    FreezeEntityPosition(me, true)
    local deadline = GetGameTimer() + 5000
    while not HasCollisionLoadedAroundEntity(me) and GetGameTimer() < deadline do Wait(0) end
    local model = STUDIO_SEX == 'f' and joaat('mp_f_freemode_01') or joaat('mp_m_freemode_01')
    loadModel(model)
    -- CreatePed puts the feet at z; ROOM.z is a ped-origin height (about 1 m up), so find the floor.
    local found, floor = GetGroundZFor_3dCoord(ROOM.x, ROOM.y, ROOM.z + 0.5, false)
    S.ped = CreatePed(4, model, ROOM.x, ROOM.y, found and floor or ROOM.z - 1.0, ROOM.w, false, false)
    SetModelAsNoLongerNeeded(model)
    SetEntityInvincible(S.ped, true)
    FreezeEntityPosition(S.ped, true)
    SetBlockingOfNonTemporaryEvents(S.ped, true)
    SetPedHeadBlendData(S.ped, 0, 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, false)
    FinalizeHeadBlend(S.ped)
    SetPedDefaultComponentVariation(S.ped)
    ClearAllPedProps(S.ped)
    TaskStandStill(S.ped, -1)
    S.sex = STUDIO_SEX
    S.pose = nil
    S.backdrop = false
    if not S.cam then S.cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true) end
    SetCamActive(S.cam, true)
    RenderScriptCams(true, false, 0, true, false)
    placeCamera('upper', 0.0)
    S.active = true
    if not S.thread then
        S.thread = true
        CreateThread(function()
            while true do
                if S.active then
                    HideHudAndRadarThisFrame()
                    SetEntityLocallyInvisible(PlayerPedId())
                    NetworkOverrideClockTime(12, 0, 0)
                    if S.backdrop and S.wall then
                        local w = S.wall
                        -- both windings, so the wall shows from either side
                        DrawPoly(w[1].x, w[1].y, w[1].z, w[2].x, w[2].y, w[2].z, w[3].x, w[3].y, w[3].z, 255, 0, 255, 255)
                        DrawPoly(w[1].x, w[1].y, w[1].z, w[3].x, w[3].y, w[3].z, w[4].x, w[4].y, w[4].z, 255, 0, 255, 255)
                        DrawPoly(w[3].x, w[3].y, w[3].z, w[2].x, w[2].y, w[2].z, w[1].x, w[1].y, w[1].z, 255, 0, 255, 255)
                        DrawPoly(w[4].x, w[4].y, w[4].z, w[3].x, w[3].y, w[3].z, w[1].x, w[1].y, w[1].z, 255, 0, 255, 255)
                    end
                    Wait(0)
                else
                    Wait(500)
                end
            end
        end)
    end
    Wait(1500)
    return { ped = S.ped, sex = S.sex }
end

if STUDIO_CMD == 'dress' then
    if not S.active or not DoesEntityExist(S.ped) then return 'run setup first' end
    ClearAllPedProps(S.ped)
    SetPedDefaultComponentVariation(S.ped)
    -- Plain base: no under-layer, decal or neck item unless the parts say so.
    local none_under = S.sex == 'f' and 14 or 15
    SetPedComponentVariation(S.ped, 8, none_under, 0, 0)
    SetPedComponentVariation(S.ped, 10, 0, 0, 0)
    SetPedComponentVariation(S.ped, 7, 0, 0, 0)
    for _, part in ipairs(STUDIO_PARTS or {}) do
        if part[1] == 'p' then
            SetPedPropIndex(S.ped, part[2], part[3], part[4], true)
        else
            SetPedComponentVariation(S.ped, part[2], part[3], part[4], 0)
        end
    end
    local deadline = GetGameTimer() + 4000
    while not HasPedPreloadVariationDataFinished(S.ped) and GetGameTimer() < deadline do Wait(0) end
    if STUDIO_POSE then setPose(STUDIO_POSE) end
    S.backdrop = STUDIO_BACKDROP == true
    placeCamera(STUDIO_VIEW or 'upper', STUDIO_ORBIT or 0.0)
    Wait(STUDIO_SETTLE or 700)
    return 'dressed'
end

if STUDIO_CMD == 'teardown' then
    S.active = false
    if S.ped and DoesEntityExist(S.ped) then DeleteEntity(S.ped) end
    S.ped = nil
    if S.cam then
        RenderScriptCams(false, false, 0, true, false)
        DestroyCam(S.cam, false)
        S.cam = nil
    end
    local me = PlayerPedId()
    FreezeEntityPosition(me, false)
    SetEntityCoords(me, 441.79, -982.07, 30.69, false, false, false, false)
    return 'torn down'
end
return 'unknown STUDIO_CMD'
