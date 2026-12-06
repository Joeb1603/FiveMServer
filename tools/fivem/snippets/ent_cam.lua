-- Client: a scripted camera that follows an entity and looks at it (to watch a prop in an animation).
-- Prefix: ENT=<entity handle> or NET=<network id>, DIST=0.35 UP=0.12 SIDE=0.0 FOV=40.0; OFF=true removes it.
if OFF then
    OFF = nil
    if ENT_CAM and DoesCamExist(ENT_CAM) then RenderScriptCams(false, false, 0, true, false) DestroyCam(ENT_CAM, false) end
    ENT_CAM = nil
    return 'off'
end
local ent = ENT or (NET and NetworkGetEntityFromNetworkId(NET)) or 0
ENT, NET = nil, nil
if ent == 0 or not DoesEntityExist(ent) then return 'no entity' end
if not ENT_CAM or not DoesCamExist(ENT_CAM) then ENT_CAM = CreateCam('DEFAULT_SCRIPTED_CAMERA', true) end
AttachCamToEntity(ENT_CAM, ent, (SIDE or 0.0) + 0.0, -(DIST or 0.35) + 0.0, (UP or 0.12) + 0.0, false)
PointCamAtEntity(ENT_CAM, ent, 0.0, 0.0, 0.0, true)
SetCamFov(ENT_CAM, (FOV or 40.0) + 0.0)
SetCamActive(ENT_CAM, true)
RenderScriptCams(true, false, 0, true, false)
return 'on'
