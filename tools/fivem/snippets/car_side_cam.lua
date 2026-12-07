-- Client: a script camera looking at the driver side of CARJACK_ENTS[1] from SIDE m out (default 4.5), a little
-- forward (FWD m, default 1.2), at chest height. OFF=true removes it.
if OFF then
    OFF = nil
    if SIDECAM then RenderScriptCams(false, false, 0, true, true) DestroyCam(SIDECAM, false) SIDECAM = nil end
    return true
end
local veh = CARJACK_ENTS[1]
local at = GetOffsetFromEntityInWorldCoords(veh, -(SIDE or 4.5), FWD or 1.2, 1.0)
local look = GetOffsetFromEntityInWorldCoords(veh, -0.8, 0.2, 0.6)
SIDE, FWD = nil, nil
if SIDECAM then DestroyCam(SIDECAM, false) end
SIDECAM = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', at.x, at.y, at.z, 0.0, 0.0, 0.0, 50.0, false, 2)
PointCamAtCoord(SIDECAM, look.x, look.y, look.z)
SetCamActive(SIDECAM, true)
RenderScriptCams(true, false, 0, true, true)
return true
