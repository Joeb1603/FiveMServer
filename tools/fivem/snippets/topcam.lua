-- Dev: a scripted camera looking down at a point (prefix X, Y, Z; HEIGHT default 3.5; OFF = true removes it).
if OFF then
    if TOPCAM then RenderScriptCams(false, false, 0, true, false); DestroyCam(TOPCAM, false); TOPCAM = nil end
    return 'off'
end
if TOPCAM then DestroyCam(TOPCAM, false) end
local h = HEIGHT or 3.5
TOPCAM = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', X + 0.0, Y - 1.5, Z + h, -60.0, 0.0, 0.0, 60.0, true, 2)
PointCamAtCoord(TOPCAM, X + 0.0, Y + 0.0, Z + 0.0)
RenderScriptCams(true, false, 0, true, false)
return TOPCAM
