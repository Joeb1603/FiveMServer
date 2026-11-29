-- Dev: a camera on the customer's side of the near pd_robbery post's till, looking at it (prefix BACK=2.2 UP=0.9
-- SIDE=0; TILL=n for another till of the shop; OFF=true removes it). For screenshots of the clerk at the till.
if OFF then
    if COUNTERCAM then RenderScriptCams(false, false, 0, true, false) DestroyCam(COUNTERCAM, false) COUNTERCAM = nil end
    return 'off'
end
local t = exports.pd_robbery:devTills()
local till = t and t.tills[TILL or 1]
if not till then return 'no till' end
local h = math.rad(till.heading)
local fwd, right = vector3(-math.sin(h), math.cos(h), 0.0), vector3(math.cos(h), math.sin(h), 0.0)
local o = till.origin
local at = o + fwd * (BACK or 2.2) + right * (SIDE or 0.0) + vector3(0.0, 0.0, UP or 0.9)
if COUNTERCAM then DestroyCam(COUNTERCAM, false) end
COUNTERCAM = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', at.x, at.y, at.z, 0.0, 0.0, 0.0, 55.0, true, 2)
PointCamAtCoord(COUNTERCAM, o.x - fwd.x * 0.6, o.y - fwd.y * 0.6, o.z + 0.3)
RenderScriptCams(true, false, 0, true, false)
return COUNTERCAM
