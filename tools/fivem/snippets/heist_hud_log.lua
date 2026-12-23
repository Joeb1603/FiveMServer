-- Client: note what a heist run's HUD shows on each rule (pd_mission's devHud), 0.9 s after the rule starts and again
-- just before the next one, in the global HUDLOG. Prefix `HUDLOG_OFF=true` to stop; read it with `return HUDLOG`.
if HUDLOG_OFF then HUDLOG_ON, HUDLOG_OFF = false, nil return HUDLOG end
HUDLOG, HUDLOG_ON = {}, true
CreateThread(function()
    local rule, since, noted
    while HUDLOG_ON do
        local d = exports.pd_mission:devState()
        local s = d and d.state
        if s and s.phase == 'running' then
            local key = ('%s.%d.%d'):format(s.root, s.team, s.rule)
            if key ~= rule then rule, since, noted = key, GetGameTimer(), false end
            if not noted and GetGameTimer() - since > 900 then
                noted = true
                local h = exports.pd_mission:devHud()
                h.key, h.at = key, GetEntityCoords(PlayerPedId())
                h.obs = {}
                for _, ob in ipairs(s.objectives or {}) do h.obs[#h.obs + 1] = ('%s%d:%d%s'):format(ob.kind, ob.i, ob.logic, ob.done and '*' or '') end
                HUDLOG[#HUDLOG + 1] = h
            end
        end
        Wait(50)
    end
end)
return true
