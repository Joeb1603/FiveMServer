-- Client: spawns a local copy of MODEL 1.2 m in front of the player and plays ANIM from DICT on it, with a
-- camera looking at it (to see whether a glass's liquid comes from its own anim). Prefix:
-- MODEL='P_TUMBLER_CS2_S' DICT='mp_safehousewhiskey@' ANIM='first_shot_base_glass' PHASE=0.5; OFF=true removes it.
if GLASS_TEST and DoesEntityExist(GLASS_TEST) then DeleteObject(GLASS_TEST) end
GLASS_TEST = nil
if GLASS_CAM then RenderScriptCams(false, false, 0, true, false) DestroyCam(GLASS_CAM, false) GLASS_CAM = nil end
if OFF then OFF = nil return 'off' end
local model = GetHashKey(MODEL or 'P_TUMBLER_CS2_S')
local dict, anim = DICT or 'mp_safehousewhiskey@', ANIM
MODEL, DICT, ANIM = nil, nil, nil
RequestModel(model)
local t = GetGameTimer() + 5000
while not HasModelLoaded(model) and GetGameTimer() < t do Wait(0) end
local ped = PlayerPedId()
local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, 1.2, 0.3)
local o = CreateObjectNoOffset(model, p.x, p.y, p.z, false, false, false)
FreezeEntityPosition(o, true)
GLASS_TEST = o
local out = { obj = o, hasSkel = DoesEntityHaveSkeleton and DoesEntityHaveSkeleton(o) or 'n/a' }
if anim then
    RequestAnimDict(dict)
    t = GetGameTimer() + 5000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(0) end
    PlayEntityAnim(o, anim, dict, 1000.0, true, true, false, 0.0, 0)
    Wait(100)
    if PHASE then SetEntityAnimCurrentTime(o, dict, anim, PHASE + 0.0) SetEntityAnimSpeed(o, dict, anim, 0.0) end
    out.playing = IsEntityPlayingAnim(o, dict, anim, 3)
end
PHASE = nil
GLASS_CAM = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
local c = GetOffsetFromEntityInWorldCoords(ped, 0.0, 0.85, 0.42)
SetCamCoord(GLASS_CAM, c.x, c.y, c.z)
PointCamAtCoord(GLASS_CAM, p.x, p.y, p.z + 0.04)
SetCamFov(GLASS_CAM, 30.0)
SetCamActive(GLASS_CAM, true)
RenderScriptCams(true, false, 0, true, false)
return out
