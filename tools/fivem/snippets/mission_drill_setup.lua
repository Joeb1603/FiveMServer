-- Server: start the Fleeca finale for the first player on Easy and step both teams to the drill (team 0's rule 6).
-- The result is left in the global DRILL_SETUP (the steps take longer than the bridge waits): read it with a
-- second call, `return DRILL_SETUP`.
DRILL_SETUP = nil
CreateThread(function()
    local src = tonumber(GetPlayers()[1])
    if exports.pd_mission:inMission(src) then exports.pd_mission:devEnd(src) Wait(1500) end
    local id, why = exports.pd_mission:start('33TxqLipLUintwlU_YDzMg', { src }, { difficulty = DIFFICULTY or 'easy' })
    Wait(4000)
    for _ = 1, 6 do exports.pd_mission:devSkip(src, 0) Wait(600) end
    for _ = 1, 8 do exports.pd_mission:devSkip(src, 1) Wait(600) end
    local st = exports.pd_mission:devState(src)
    DRILL_SETUP = { id = id, why = why, rule = st and st.rule, extras = st and st.extras }
end)
return true
