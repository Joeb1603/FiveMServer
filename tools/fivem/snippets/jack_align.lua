-- Client: measures how far a jack clip pair is from the car's driver seat, in car space. Needs carjack_setup.lua's
-- car and driver, the driver still seated. Records the seated driver's pelvis, plays DICT / PERP / VICTIM (default
-- the pistol jack) as a synchronized scene at the driver seat bone plus OFFSET (car space, default 0,0,0), and reads
-- the victim's pelvis at phase 0 and the player's at phase 1 (where they should be seated). Ends the scene.
local ped = PlayerPedId()
local veh, driver = CARJACK_ENTS[1], CARJACK_ENTS[2]
local dict = DICT or 'veh@jacking@1h'
local perp, victim = PERP or 'std_perp_ds', VICTIM or 'std_victim_ds'
local off = OFFSET or vector3(0.0, 0.0, 0.0)
OFFSET = nil
local PELVIS = 11816
local function localOf(p, bone)
    local w = GetPedBoneCoords(p, bone, 0.0, 0.0, 0.0)
    return GetOffsetFromEntityGivenWorldCoords(veh, w.x, w.y, w.z)
end
RequestAnimDict(dict)
while not HasAnimDictLoaded(dict) do Wait(0) end
local seated = localOf(driver, PELVIS)
local seatBone = GetEntityBoneIndexByName(veh, 'seat_dside_f')
local s = GetWorldPositionOfEntityBone(veh, seatBone)
local sl = GetOffsetFromEntityGivenWorldCoords(veh, s.x, s.y, s.z) + off
local pos = GetOffsetFromEntityInWorldCoords(veh, sl.x, sl.y, sl.z)
local rot = GetEntityRotation(veh, 2)
local scene = CreateSynchronizedScene(pos.x, pos.y, pos.z, rot.x, rot.y, rot.z, 2)
SetSynchronizedSceneHoldLastFrame(scene, true)
TaskSynchronizedScene(ped, scene, dict, perp, 1000.0, -1000.0, 0, 0, 1000.0, 0)
TaskSynchronizedScene(driver, scene, dict, victim, 1000.0, -1000.0, 0, 0, 1000.0, 0)
SetSynchronizedSceneRate(scene, 0.0)
SetSynchronizedScenePhase(scene, 0.0)
Wait(500)
local victimStart = localOf(driver, PELVIS)
local perpStart = localOf(ped, PELVIS)
SetSynchronizedScenePhase(scene, 1.0)
Wait(500)
local perpEnd = localOf(ped, PELVIS)
local victimEnd = localOf(driver, PELVIS)
DisposeSynchronizedScene(scene)
local function f(v) return ('%.2f %.2f %.2f'):format(v.x, v.y, v.z) end
return { seated = f(seated), victimStart = f(victimStart), perpEnd = f(perpEnd), perpStart = f(perpStart),
    victimEnd = f(victimEnd), seatBone = f(sl) }
