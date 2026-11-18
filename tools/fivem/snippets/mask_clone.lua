-- Client: a frozen local clone of the player 2 m in front, facing the camera, for mask tests.
-- Prefix: MASK=52 [TEX=0] [BLEND=0.68] [FINAL=true]  (sets the clone's mask, head-shape mix, FinalizeHeadBlend)
-- OFF=true deletes it. The camera is a scripted one at the clone's face.
local ped = PlayerPedId()
if OFF then
    OFF = nil
    if MASK_CLONE and DoesEntityExist(MASK_CLONE) then DeleteEntity(MASK_CLONE) end
    MASK_CLONE = nil
    if MASK_CAM and DoesCamExist(MASK_CAM) then RenderScriptCams(false, false, 0, true, false) DestroyCam(MASK_CAM, false) end
    MASK_CAM = nil
    return 'off'
end
if not MASK_CLONE or not DoesEntityExist(MASK_CLONE) then
    local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, 2.0, 0.0)
    MASK_CLONE = ClonePed(ped, false, false, true)
    SetEntityCoordsNoOffset(MASK_CLONE, p.x, p.y, p.z, false, false, false)
    SetEntityHeading(MASK_CLONE, GetEntityHeading(ped) + 180.0)
    FreezeEntityPosition(MASK_CLONE, true)
    SetBlockingOfNonTemporaryEvents(MASK_CLONE, true)
    SetPedCanHeadIk(MASK_CLONE, false)
    TaskStandStill(MASK_CLONE, -1)
    Wait(500)
end
local c = MASK_CLONE
if BLEND then
    local ok, d = true, nil
    SetPedHeadBlendData(c, 31, 6, 0, 31, 6, 0, BLEND + 0.0, 0.6, 0.0, false)
    BLEND = nil
end
if MASK then SetPedComponentVariation(c, 1, MASK, TEX or 0, 0) MASK, TEX = nil, nil end
ClearPedProp(c, 1)
Wait(800)
if FINAL then FinalizeHeadBlend(c) FINAL = nil Wait(1200) end
local head = GetPedBoneCoords(c, 31086, 0.0, 0.0, 0.0)
local fwd = GetEntityForwardVector(c)
local from = head + fwd * 0.7 + vector3(0.0, 0.0, 0.03)
if not MASK_CAM or not DoesCamExist(MASK_CAM) then MASK_CAM = CreateCam('DEFAULT_SCRIPTED_CAMERA', true) end
SetCamCoord(MASK_CAM, from.x, from.y, from.z)
PointCamAtCoord(MASK_CAM, head.x, head.y, head.z + 0.03)
SetCamFov(MASK_CAM, 40.0)
SetCamActive(MASK_CAM, true)
RenderScriptCams(true, false, 0, true, false)
Wait(300)
return HasPedHeadBlendFinished(c)
