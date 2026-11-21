-- Server: start the Fleeca finale for the first player on Easy and step team 0 to its rule 8 (the getaway: the
-- Cargobob spawns), team 1 keeping up. Left in GETAWAY_SETUP (read with `return GETAWAY_SETUP`).
-- Then: probe.py run mission_seat "VEH=0 SEAT=-1 AT=vec3(-2700.0, 2400.0, 16.6)" puts the player in the Kuruma near the bridge.
GETAWAY_SETUP = nil
CreateThread(function()
    local src = tonumber(GetPlayers()[1])
    if exports.pd_mission:inMission(src) then exports.pd_mission:devEnd(src) Wait(1500) end
    local id, why = exports.pd_mission:start('33TxqLipLUintwlU_YDzMg', { src }, { difficulty = 'easy' })
    Wait(4000)
    for _ = 1, 12 do
        local st = exports.pd_mission:devState(src)
        if not st or st.rule >= 8 then break end
        exports.pd_mission:devSkip(src, 0)
        Wait(700)
    end
    local st = exports.pd_mission:devState(src)
    GETAWAY_SETUP = { id = id, why = why, rule = st and st.rule }
end)
return true
