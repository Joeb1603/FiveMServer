-- Server: start the Fleeca finale for the first player on Easy and step team 0 to its rule 1 (the Kuruma), where
-- the phone hack's dialogue trigger waits. Then seat the player: probe.py run mission_seat "VEH=0 SEAT=-1".
local src = tonumber(GetPlayers()[1])
if exports.pd_mission:inMission(src) then exports.pd_mission:devEnd(src) Wait(1500) end
local id, why = exports.pd_mission:start('33TxqLipLUintwlU_YDzMg', { src }, { difficulty = 'easy' })
Wait(3000)
local st = exports.pd_mission:devState(src)
if st and st.rule == 0 then
    exports.pd_mission:devSkip(src, 0)       -- (it starts beside the factory: the first rule is usually done by itself)
    Wait(600)
    st = exports.pd_mission:devState(src)
end
return { id = id, why = why, rule = st and st.rule }
