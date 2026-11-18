-- Client: a scripted camera at FROM looking at AT (vector3s), or OFF=true to remove it. FOV optional.
-- Prefix: FROM=vector3(...) AT=vector3(...) [FOV=50.0]   or   OFF=true
if OFF then
    OFF = nil
    if LOOKAT_CAM and DoesCamExist(LOOKAT_CAM) then
        RenderScriptCams(false, false, 0, true, false)
        DestroyCam(LOOKAT_CAM, false)
    end
    LOOKAT_CAM = nil
    return 'off'
end
local from, at, fov = FROM, AT, FOV or 50.0
FROM, AT, FOV = nil, nil, nil
if not LOOKAT_CAM or not DoesCamExist(LOOKAT_CAM) then LOOKAT_CAM = CreateCam('DEFAULT_SCRIPTED_CAMERA', true) end
SetCamCoord(LOOKAT_CAM, from.x, from.y, from.z)
PointCamAtCoord(LOOKAT_CAM, at.x, at.y, at.z)
SetCamFov(LOOKAT_CAM, fov + 0.0)
SetCamActive(LOOKAT_CAM, true)
RenderScriptCams(true, false, 0, true, false)
return 'on'
