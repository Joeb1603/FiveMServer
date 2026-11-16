-- DEV: log what the game camera renders (position, rotation, field of view), plus the help text and the
-- player's car, every STEP ms for SECONDS, into a global; a second call with READ=true returns the log.
-- Screenshots lag and can repeat a frame; this is how a cutscene's shots are checked.
--   python tools/fivem/devexec.py "SECONDS=60 STEP=250 $(cat tools/fivem/snippets/camlog.lua)"
--   ... (drive in, start the thing) ...
--   python tools/fivem/devexec.py "READ=true $(cat tools/fivem/snippets/camlog.lua)"
-- devexec globals outlive the call: take READ / SECONDS / STEP and clear them.
local read, seconds, stepMs = READ, SECONDS, STEP
READ, SECONDS, STEP = nil, nil, nil
if read then
    local log = CAMLOG or {}
    -- Collapse runs of the same shot: only rows where the camera moved more than a hair are kept.
    local out, last = {}, nil
    for _, r in ipairs(log) do
        if not last or #(vector3(r[2], r[3], r[4]) - vector3(last[2], last[3], last[4])) > 0.05
            or math.abs(r[8] - last[8]) > 0.5 or r[9] ~= last[9] then
            out[#out + 1] = r
            last = r
        end
    end
    return { rows = #log, kept = out, running = CAMLOG_RUNNING }
end

CAMLOG = {}
CAMLOG_GEN = (CAMLOG_GEN or 0) + 1
local gen, step, until_ = CAMLOG_GEN, stepMs or 250, GetGameTimer() + (seconds or 60) * 1000
CAMLOG_RUNNING = true
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() < until_ and gen == CAMLOG_GEN do
        local c, r = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
        local veh = GetVehiclePedIsIn(PlayerPedId(), false)
        CAMLOG[#CAMLOG + 1] = { GetGameTimer() - t0, math.floor(c.x * 100) / 100, math.floor(c.y * 100) / 100,
            math.floor(c.z * 100) / 100, math.floor(r.x), math.floor(r.y), math.floor(r.z),
            math.floor(GetFinalRenderedCamFov() * 10) / 10, IsScreenFadedOut() and 'faded' or (IsScriptedConversationOngoing() and 'talk' or '-'),
            veh ~= 0 and GetEntityModel(veh) or 0 }
        Wait(step)
    end
    if gen == CAMLOG_GEN then CAMLOG_RUNNING = false end
end)
return { started = true }
