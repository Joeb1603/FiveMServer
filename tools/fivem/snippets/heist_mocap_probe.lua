-- M0 (heists): can we play a heist mocap with our own peds in it, the way Rockstar's net_heists_cutscenes.sch does?
-- They CLONE_PED each participant locally and register the clones as MP_1..MP_4 with
-- CU_ANIMATE_EXISTING_SCRIPT_ENTITY (0) and CEO_IGNORE_MODEL_NAME | CEO_PRESERVE_BODY_BLOOD_DAMAGE |
-- CEO_PRESERVE_FACE_BLOOD_DAMAGE (67); empty slots get NULL with CU_DONT_ANIMATE_ENTITY (3).
-- STEP='start'  (default) request NAME (default MPH_TUT_INT), clone the player as MP_1 and a freemode stand-in as MP_2,
--               start it in a thread and log the camera every 250 ms into the global HEIST_MOCAP.
-- STEP='read'   return HEIST_MOCAP (call while it plays and after it ends).
-- STEP='stop'   stop it and delete the peds.
local step, name, slots = STEP or 'start', NAME or 'MPH_TUT_INT', SLOTS or 2
STEP, NAME, SLOTS = nil, nil, nil

local function cleanup()
    local M = HEIST_MOCAP
    if not M then return end
    for _, p in ipairs(M.peds or {}) do
        if DoesEntityExist(p) then DeleteEntity(p) end
    end
    M.peds = {}
end

if step == 'read' then
    local M = HEIST_MOCAP or {}
    return { state = M.state, err = M.err, duration = M.duration, sections = M.sections, log = M.log, ended = M.ended }
elseif step == 'stop' then
    if IsCutscenePlaying() then StopCutsceneImmediately() end
    RemoveCutscene()
    cleanup()
    return 'stopped'
end

cleanup()
HEIST_MOCAP = { state = 'requesting', log = {}, peds = {} }
local M = HEIST_MOCAP
CreateThread(function()
    RequestCutscene(name, 8)
    local t = GetGameTimer()
    while not HasCutsceneLoaded() do
        if GetGameTimer() - t > 20000 then M.state = 'load timeout'; return end
        Wait(0)
    end
    M.state = 'loaded'
    local me = PlayerPedId()
    local clone = ClonePed(me, false, false, true)
    M.peds[#M.peds + 1] = clone
    local model = joaat('mp_m_freemode_01')
    RequestModel(model)
    while not HasModelLoaded(model) do Wait(0) end
    local c = GetEntityCoords(me)
    local stand = CreatePed(4, model, c.x + 1.0, c.y, c.z - 1.0, 0.0, false, false)
    SetPedDefaultComponentVariation(stand)
    M.peds[#M.peds + 1] = stand
    local peds = { clone, stand }
    for i = 1, 4 do
        local handle = 'MP_' .. i
        if i <= slots and peds[i] then
            RegisterEntityForCutscene(peds[i], handle, 0, 0, 67)
        else
            RegisterEntityForCutscene(0, handle, 3, 0, 67)
        end
    end
    StartCutscene(0)
    local t0 = GetGameTimer()
    while not IsCutscenePlaying() and GetGameTimer() - t0 < 5000 do Wait(0) end
    M.state = IsCutscenePlaying() and 'playing' or 'did not start'
    M.duration = GetCutsceneTotalDuration()
    local last = 0
    while IsCutscenePlaying() do
        local now = GetGameTimer()
        if now - last >= 250 then
            last = now
            local cc, cr = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
            M.log[#M.log + 1] = ('%d ms=%d cam=%.1f,%.1f,%.1f rot=%.0f,%.0f,%.0f fov=%.1f'):format(
                now - t0, GetCutsceneTime(), cc.x, cc.y, cc.z, cr.x, cr.y, cr.z, GetFinalRenderedCamFov())
            if #M.log > 400 then table.remove(M.log, 1) end
        end
        Wait(0)
    end
    M.state = 'ended'
    local cc = GetFinalRenderedCamCoord()
    M.ended = { after = GetGameTimer() - t0, cam = ('%.1f,%.1f,%.1f'):format(cc.x, cc.y, cc.z) }
    RemoveCutscene()
    cleanup()
end)
return 'started ' .. name
