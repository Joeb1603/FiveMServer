-- A look at the till drawer of Rockstar's hold-up scene at one phase (prefix PHASE=0.1; OFF=true removes it):
-- a p_till_01_s in front of the player with its holdup_victim_20s_till anim held at that phase, and a camera
-- on it from the customer's side, for screenshots (bone positions can't be read from an animated object).
local dict, anim = 'mp_am_hold_up', 'holdup_victim_20s_till'
if OFF then
    if TILL_LOOK then
        DeleteObject(TILL_LOOK.till) RenderScriptCams(false, false, 0, true, false) DestroyCam(TILL_LOOK.cam, false)
    end
    TILL_LOOK = nil
    return true
end
if not TILL_LOOK then
    local model = joaat('p_till_01_s')
    RequestAnimDict(dict) RequestModel(model)
    local t = GetGameTimer() + 5000
    while (not HasAnimDictLoaded(dict) or not HasModelLoaded(model)) and GetGameTimer() < t do Wait(0) end
    local ped = PlayerPedId()
    local at = GetOffsetFromEntityInWorldCoords(ped, 0.0, 1.2, 0.0)
    local till = CreateObject(model, at.x, at.y, at.z, false, false, false)
    SetEntityHeading(till, GetEntityHeading(ped))
    FreezeEntityPosition(till, true)
    local h = GetEntityHeading(ped)
    local scene = CreateSynchronizedScene(at.x, at.y, at.z, 0.0, 0.0, h + 180.0, 2)
    SetSynchronizedSceneHoldLastFrame(scene, true)
    PlaySynchronizedEntityAnim(till, scene, anim, dict, 1000.0, -1000.0, 0, 1000.0)
    SetSynchronizedSceneRate(scene, 0.0)
    local cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    local c = GetOffsetFromEntityInWorldCoords(till, 0.6, -0.9, 0.5)
    SetCamCoord(cam, c.x, c.y, c.z)
    PointCamAtEntity(cam, till, 0.0, 0.0, 0.05, true)
    SetCamFov(cam, 40.0)
    RenderScriptCams(true, false, 0, true, false)
    TILL_LOOK = { till = till, cam = cam, scene = scene }
    Wait(200)
end
SetSynchronizedScenePhase(TILL_LOOK.scene, (PHASE or 0.0) + 0.0)
SetSynchronizedSceneRate(TILL_LOOK.scene, 0.0)
return GetSynchronizedScenePhase(TILL_LOOK.scene)
