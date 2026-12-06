-- Client: spawns MODELS in a row 0.9 m in front of the player at hand height, frozen, with a camera on them.
-- Prefix: MODELS={'P_WINE_GLASS_S','P_WHISKEY_BOTTLE_S'} ; OFF=true removes them.
for _, o in ipairs(PROPS_ROW or {}) do if DoesEntityExist(o) then DeleteObject(o) end end
PROPS_ROW = {}
if PROPS_CAM then RenderScriptCams(false, false, 0, true, false) DestroyCam(PROPS_CAM, false) PROPS_CAM = nil end
if OFF then OFF = nil return 'off' end
local models = MODELS or { 'P_WINE_GLASS_S', 'P_WHISKEY_BOTTLE_S', 'P_TUMBLER_CS2_S', 'P_TUMBLER_01_S' }
MODELS = nil
local ped = PlayerPedId()
local out = {}
for i, name in ipairs(models) do
    local m = GetHashKey(name)
    RequestModel(m)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(m) and GetGameTimer() < t do Wait(0) end
    local p = GetOffsetFromEntityInWorldCoords(ped, (i - (#models + 1) / 2) * 0.14, 0.9, 0.2)
    local o = CreateObjectNoOffset(m, p.x, p.y, p.z, false, false, false)
    FreezeEntityPosition(o, true)
    PROPS_ROW[#PROPS_ROW + 1] = o
    out[name] = GetEntityBoneCount(o)
end
local c = GetOffsetFromEntityInWorldCoords(ped, 0.0, 0.2, 0.35)
local f = GetOffsetFromEntityInWorldCoords(ped, 0.0, 0.9, 0.25)
PROPS_CAM = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
SetCamCoord(PROPS_CAM, c.x, c.y, c.z)
PointCamAtCoord(PROPS_CAM, f.x, f.y, f.z)
SetCamFov(PROPS_CAM, 40.0)
SetCamActive(PROPS_CAM, true)
RenderScriptCams(true, false, 0, true, false)
return out
