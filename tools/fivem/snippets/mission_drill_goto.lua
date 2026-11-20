-- Client: stand the player in front of the Fleeca finale's deposit box (run mission_drill_setup on the server first).
local ped = PlayerPedId()
SetEntityCoords(ped, -2954.2, 484.7, 15.7, false, false, false, false)
Wait(3500)
local st = exports.pd_mission:devState().state
local e = NetworkGetEntityFromNetworkId(st.net.objects['0'])
local at = GetOffsetFromEntityInWorldCoords(e, 0.0, -1.3, 0.0)
local found, z = GetGroundZFor_3dCoord(at.x, at.y, at.z + 0.5, false)
SetEntityCoords(ped, at.x, at.y, found and z or at.z, false, false, false, false)
SetEntityHeading(ped, GetEntityHeading(e))
SetGameplayCamRelativeHeading(0.0)
return { rule = st.rule, ped = GetEntityCoords(ped) }
