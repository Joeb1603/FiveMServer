-- Cops within 150m: are they in a vehicle, who owns them, can they drive-by (combat attribute 2)?
-- GTA has no getter for combat attributes, so this reports what pd_core's police.lua should be enforcing
-- alongside ownership; compare `owner` with the client that ran it.
local me = GetEntityCoords(PlayerPedId())
local out = {}
for _, ped in ipairs(GetGamePool('CPed')) do
    local pedType = GetPedType(ped)
    if (pedType == 6 or pedType == 27 or pedType == 29) and #(GetEntityCoords(ped) - me) < 150.0 then
        out[#out + 1] = {
            netId = NetworkGetEntityIsNetworked(ped) and PedToNet(ped) or false,
            type = pedType,
            dist = math.floor(#(GetEntityCoords(ped) - me)),
            inVehicle = IsPedInAnyVehicle(ped, false),
            owner = GetPlayerServerId(NetworkGetEntityOwner(ped)),
            iOwn = NetworkHasControlOfEntity(ped),
            inCombatWithMe = IsPedInCombat(ped, PlayerPedId()),
        }
    end
end
return { me = GetPlayerServerId(PlayerId()), wanted = GetPlayerWantedLevel(PlayerId()), cops = out }
