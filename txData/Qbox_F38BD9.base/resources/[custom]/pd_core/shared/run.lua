-- The wall between a heist run and the real world (tools/heist/PLAN.md, M3). A heist is a sealed game played from the
-- apartment TV: while a player is on a run, nothing they do may change what they own in the real world (money, guns,
-- ammo, clothes, cars, property). One test for every resource: the replicated player state `pdMission`, which
-- pd_mission sets for each member of a run (server/session.lua addMember) and clears when they leave it. Reading it
-- here keeps the other resources from depending on pd_mission.

if IsDuplicityVersion() then
    --- Is this player on a heist run?
    exports('inRun', function(src)
        local p = src and Player(src)
        return p and p.state and p.state.pdMission ~= nil or false
    end)
else
    --- Is the local player on a heist run?
    exports('inRun', function()
        return LocalPlayer.state.pdMission ~= nil
    end)
end
