-- Logs the post's clerk (position, heading, tasks, anims) every 200 ms for 25 s into CLERKLOG.
CLERKLOG = {}
CreateThread(function()
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 25000 do
        local s = exports.pd_robbery:devState()
        local g = s and GlobalState['pdRob:' .. s.post]
        local ped = g and g.net and NetworkGetEntityFromNetworkId(g.net) or 0
        if ped ~= 0 then
            local c = GetEntityCoords(ped)
            local tasks = {}
            for _, n in ipairs({ 'SCRIPT_TASK_GO_STRAIGHT_TO_COORD', 'SCRIPT_TASK_PLAY_ANIM', 'SCRIPT_TASK_HANDS_UP', 'SCRIPT_TASK_TURN_PED_TO_FACE_ENTITY', 'SCRIPT_TASK_FOLLOW_NAV_MESH_TO_COORD', 'SCRIPT_TASK_ACHIEVE_HEADING' }) do
                if GetScriptTaskStatus(ped, joaat(n)) < 2 then tasks[#tasks + 1] = n:sub(13) end
            end
            CLERKLOG[#CLERKLOG + 1] = string.format('%5d %s %.2f %.2f %.2f h%.0f till%d %s', GetGameTimer() - t0, s.state, c.x, c.y, c.z, GetEntityHeading(ped),
                IsEntityPlayingAnim(ped, 'oddjobs@shop_robbery@rob_till', 'loop', 3) and 1 or 0, table.concat(tasks, ','))
        end
        Wait(200)
    end
end)
return true
