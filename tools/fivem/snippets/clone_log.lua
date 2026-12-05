-- Clones (pd_property walk-ins): every freemode ped (mp_m/f_freemode_01) within 8 m that isn't the player's own
-- ped, frame by frame for SECONDS (default 25), into CLONELOG (only frames where the count or the camera view mode
-- changed). Read with a second call: `return CLONELOG`. A clone left after a scene ends is the bug Joe saw.
CLONELOG = { rows = {}, done = false, max = 0 }
local seconds = SECONDS or 25
local FREEMODE = { [GetHashKey('mp_m_freemode_01')] = true, [GetHashKey('mp_f_freemode_01')] = true }
CreateThread(function()
    local t0 = GetGameTimer()
    local last
    while GetGameTimer() - t0 < seconds * 1000 do
        local me = PlayerPedId()
        local at = GetEntityCoords(me)
        local n, vis = 0, 0
        for _, ped in ipairs(GetGamePool('CPed')) do
            if ped ~= me and FREEMODE[GetEntityModel(ped)] and not IsPedAPlayer(ped)
                and #(GetEntityCoords(ped) - at) < 8.0 then
                n = n + 1
                if IsEntityVisible(ped) then vis = vis + 1 end
            end
        end
        if n > CLONELOG.max then CLONELOG.max = n end
        local key = n .. '/' .. vis .. '/' .. GetFollowPedCamViewMode() .. '/' .. exports.pd_property:devState().stage
        if key ~= last then
            CLONELOG.rows[#CLONELOG.rows + 1] = { t = GetGameTimer() - t0, clones = n, visible = vis,
                view = GetFollowPedCamViewMode(), stage = exports.pd_property:devState().stage }
            last = key
        end
        Wait(0)
    end
    CLONELOG.done = true
end)
return 'logging'
