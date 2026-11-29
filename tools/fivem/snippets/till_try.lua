-- Dev: try a till (prop_till_01, local) at a spot: post POST's till spot moved RIGHT / FWD metres in the till's
-- own frame and turned TURN degrees, set down on whatever surface a ray finds below it; a camera looks at it from
-- the customer's side (BACK, UP). OFF=true removes both. Returns where it stands and the surface's height above
-- the floor.
if TILL_TRY then DeleteObject(TILL_TRY) TILL_TRY = nil end
if OFF then
    if TILL_CAM then RenderScriptCams(false, false, 0, true, false) DestroyCam(TILL_CAM, false) TILL_CAM = nil end
    return 'off'
end
local x, y, z, w = TX, TY, TZ, TW
local fwd, right = vector3(-math.sin(math.rad(w)), math.cos(math.rad(w)), 0.0), vector3(math.cos(math.rad(w)), math.sin(math.rad(w)), 0.0)
local at = vector3(x, y, z) + right * (RIGHT or 0.0) + fwd * (FWD or 0.0)
local ray = StartExpensiveSynchronousShapeTestLosProbe(at.x, at.y, at.z + 0.6, at.x, at.y, at.z - 1.2, 1 | 16, PlayerPedId(), 7)
local _, hit, surf = GetShapeTestResult(ray)
local model = joaat('prop_till_01')
RequestModel(model) while not HasModelLoaded(model) do Wait(0) end
local low = GetModelDimensions(model)
local top = hit == 1 and surf.z or at.z
TILL_TRY = CreateObject(model, at.x, at.y, top - low.z, false, false, false)
SetEntityCoordsNoOffset(TILL_TRY, at.x, at.y, top - low.z, false, false, false)
SetEntityHeading(TILL_TRY, w + (TURN or 0.0))
FreezeEntityPosition(TILL_TRY, true)
local c = at + fwd * (BACK or 2.0) + vector3(0.0, 0.0, UP or 1.0)
if TILL_CAM then DestroyCam(TILL_CAM, false) end
TILL_CAM = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', c.x, c.y, c.z, 0.0, 0.0, 0.0, 55.0, true, 2)
PointCamAtCoord(TILL_CAM, at.x, at.y, top)
RenderScriptCams(true, false, 0, true, false)
local _, floor = GetGroundZFor_3dCoord(at.x, at.y, top - 0.3, false)
return ('till at %.2f,%.2f,%.3f surface %.3f hit %s floor %.2f (%.2f above)'):format(at.x, at.y, top - low.z, top, tostring(hit), floor, top - floor)
