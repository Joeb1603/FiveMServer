-- Client: local copies of the player in a grid in the sky, each with another mask (SLOT='mask') or hat (SLOT='hat'), for a
-- screenshot of 18 at once. Prefix: ITEMS={ {drawable, texture}, ... } SLOT='mask' FEMALE=true for the other sex
-- (OFF=true removes them all). tools/robbery/CLAUDE.md, "How you walk in".
local ped = PlayerPedId()
for _, c in ipairs(GRID or {}) do if DoesEntityExist(c) then DeleteEntity(c) end end
GRID = {}
if OFF then
    OFF = nil
    if GRID_CAM then RenderScriptCams(false, false, 0, true, false) DestroyCam(GRID_CAM, false) GRID_CAM = nil end
    return 'off'
end
local at = vector3(441.8, -982.0, 75.0)
SetEntityCoordsNoOffset(ped, at.x, at.y + 6.0, at.z, false, false, false)
FreezeEntityPosition(ped, true)
NetworkOverrideClockTime(12, 0, 0)
local female = FEMALE and GetHashKey('mp_f_freemode_01')
FEMALE = nil
if female then RequestModel(female) while not HasModelLoaded(female) do Wait(50) end end
local COLS, DX, DZ = 6, 0.62, 0.62
for i, item in ipairs(ITEMS) do
    local col, row = (i - 1) % COLS, (i - 1) // COLS
    local c
    if female then
        c = CreatePed(4, female, at.x, at.y, at.z, 180.0, false, false)
        SetPedHeadBlendData(c, 21, 21, 0, 21, 21, 0, 0.5, 0.5, 0.0, false)
        SetPedDefaultComponentVariation(c)
    else
        c = ClonePed(ped, false, false, true)
    end
    FreezeEntityPosition(c, true)
    SetEntityCoordsNoOffset(c, at.x + (col - (COLS - 1) / 2) * DX, at.y + row * 0.7, at.z + row * DZ, false, false, false)
    SetEntityHeading(c, 180.0)
    SetBlockingOfNonTemporaryEvents(c, true)
    SetPedCanHeadIk(c, false)
    ClearAllPedProps(c)
    SetPedComponentVariation(c, 1, 0, 0, 0)
    if SLOT == 'hat' then SetPedPropIndex(c, 0, item[1], item[2], true) else SetPedComponentVariation(c, 1, item[1], item[2], 0) end
    GRID[i] = c
end
if not GRID_CAM then GRID_CAM = CreateCam('DEFAULT_SCRIPTED_CAMERA', true) end
SetCamCoord(GRID_CAM, at.x, at.y - 8.0, at.z + 1.25)
PointCamAtCoord(GRID_CAM, at.x, at.y, at.z + 1.25)
SetCamFov(GRID_CAM, 14.5)
SetCamActive(GRID_CAM, true)
RenderScriptCams(true, false, 0, true, false)
local deadline = GetGameTimer() + 6000
Wait(1200)
for _, c in ipairs(GRID) do while not HaveAllStreamingRequestsCompleted(c) and GetGameTimer() < deadline do Wait(50) end end
Wait(500)
return #GRID
