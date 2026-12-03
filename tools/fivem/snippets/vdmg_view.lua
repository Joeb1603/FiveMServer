-- Vehicle damage probe: a camera on car VNET (or entity ENT) from SIDE ('fl','fr','rl','rr','l','r','f','b')
-- at DIST metres. With PAIR=true the clone (CLONE, from vdmg_restore.lua) is put 3 m to its right first,
-- same heading, so both show. OFF=true removes the camera.
if OFF then
    OFF = nil
    if VDMG_CAM and DoesCamExist(VDMG_CAM) then RenderScriptCams(false, false, 0, true, false) DestroyCam(VDMG_CAM, false) end
    VDMG_CAM = nil
    return 'off'
end
local v = ENT or NetToVeh(VNET)
if PAIR and CLONE and DoesEntityExist(CLONE) then
    local p = GetOffsetFromEntityInWorldCoords(v, 3.2, 0.0, 0.0)
    SetEntityCoordsNoOffset(CLONE, p.x, p.y, p.z + 0.3, false, false, false)
    SetEntityHeading(CLONE, GetEntityHeading(v))
    SetVehicleOnGroundProperly(CLONE)
    PAIR = nil
end
local dirs = { fl = { -1, 1 }, fr = { 1, 1 }, rl = { -1, -1 }, rr = { 1, -1 }, l = { -1, 0 }, r = { 1, 0 }, f = { 0, 1 }, b = { 0, -1 } }
local d = dirs[SIDE or 'fl']
local dist = DIST or 6.0
local mid = GetOffsetFromEntityInWorldCoords(v, PAIRMID and 1.6 or 0.0, 0.0, 0.3)
local from = GetOffsetFromEntityInWorldCoords(v, d[1] * dist + (PAIRMID and 1.6 or 0.0), d[2] * dist, HEIGHT or 1.6)
if not VDMG_CAM or not DoesCamExist(VDMG_CAM) then VDMG_CAM = CreateCam('DEFAULT_SCRIPTED_CAMERA', true) end
SetCamCoord(VDMG_CAM, from.x, from.y, from.z)
PointCamAtCoord(VDMG_CAM, mid.x, mid.y, mid.z)
SetCamFov(VDMG_CAM, (FOV or 50.0) + 0.0)
SetCamActive(VDMG_CAM, true)
RenderScriptCams(true, false, 0, true, false)
return 'on'
