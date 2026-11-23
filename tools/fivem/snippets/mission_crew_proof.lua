-- Client: make the local player and every bot of the run this game owns proof against bullets, fire, explosions,
-- collisions and melee (a test run that shouldn't end on a stray shot). PROOF=false takes it off again.
local on = PROOF ~= false
SetEntityProofs(PlayerPedId(), on, on, on, on, on, false, false, false)
local n = 0
local s = exports.pd_mission:devState().state
for _, b in pairs(s and s.bots or {}) do
    if b.net and NetworkDoesNetworkIdExist(b.net) then
        local ped = NetworkGetEntityFromNetworkId(b.net)
        if ped ~= 0 and NetworkHasControlOfEntity(ped) then
            SetEntityProofs(ped, on, on, on, on, on, false, false, false)
            n = n + 1
        end
    end
end
return { player = on, bots = n }
