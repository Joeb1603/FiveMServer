-- Client: a scripted camera 0.75 m in front of the player's face, looking at it (OFF=true removes it).
-- For checking masks, hats and glasses on the player's own head. The player is frozen while it is on.
local ped = PlayerPedId()
if OFF then
    OFF = nil
    if FACE_CAM and DoesCamExist(FACE_CAM) then RenderScriptCams(false, false, 0, true, false) DestroyCam(FACE_CAM, false) end
    FACE_CAM = nil
    FreezeEntityPosition(ped, false)
    return 'off'
end
FreezeEntityPosition(ped, true)
local head = GetPedBoneCoords(ped, 31086, 0.0, 0.0, 0.0)          -- SKEL_Head
local fwd = GetEntityForwardVector(ped)
local side = SIDE or 0.0
SIDE = nil
local right = vector3(fwd.y, -fwd.x, 0.0)
local from = head + fwd * 0.75 + right * side + vector3(0.0, 0.0, 0.03)
if not FACE_CAM or not DoesCamExist(FACE_CAM) then FACE_CAM = CreateCam('DEFAULT_SCRIPTED_CAMERA', true) end
SetCamCoord(FACE_CAM, from.x, from.y, from.z)
PointCamAtCoord(FACE_CAM, head.x, head.y, head.z + 0.03)
SetCamFov(FACE_CAM, 40.0)
SetCamActive(FACE_CAM, true)
RenderScriptCams(true, false, 0, true, false)
return 'on'
