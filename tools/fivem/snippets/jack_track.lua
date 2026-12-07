-- Client: the path of a jack clip pair through its phases, in car space (needs carjack_setup.lua's car and seated
-- driver; the car is frozen here). A synchronized scene at the driver seat bone plays DICT / PERP / VICTIM (default
-- the pistol jack); every STEP of phase (default 0.1) it logs the player's and the driver's pelvis and the
-- player's right hand. Ends the scene and puts the driver back in the seat.
local ped = PlayerPedId()
local veh, driver = CARJACK_ENTS[1], CARJACK_ENTS[2]
FreezeEntityPosition(veh, true)
SetBlockingOfNonTemporaryEvents(driver, true)
local dict = DICT or 'veh@jacking@1h'
local perp, victim = PERP or 'std_perp_ds', VICTIM or 'std_victim_ds'
local step = STEP or 0.1
DICT, PERP, VICTIM, STEP = nil, nil, nil, nil
local function at(p, bone)
    local w = GetPedBoneCoords(p, bone, 0.0, 0.0, 0.0)
    local l = GetOffsetFromEntityGivenWorldCoords(veh, w.x, w.y, w.z)
    return ('%5.2f %5.2f %5.2f'):format(l.x, l.y, l.z)
end
RequestAnimDict(dict)
while not HasAnimDictLoaded(dict) do Wait(0) end
local s = GetWorldPositionOfEntityBone(veh, GetEntityBoneIndexByName(veh, 'seat_dside_f'))
local rot = GetEntityRotation(veh, 2)
local scene = CreateSynchronizedScene(s.x, s.y, s.z, rot.x, rot.y, rot.z, 2)
SetSynchronizedSceneHoldLastFrame(scene, true)
TaskSynchronizedScene(ped, scene, dict, perp, 1000.0, -1000.0, 0, 0, 1000.0, 0)
TaskSynchronizedScene(driver, scene, dict, victim, 1000.0, -1000.0, 0, 0, 1000.0, 0)
SetSynchronizedSceneRate(scene, 0.0)
local out = { ('%s/%s  ground z %.2f'):format(dict, perp, GetEntityHeightAboveGround(veh) * -1) }
local ph = 0.0
while ph <= 1.0001 do
    SetSynchronizedScenePhase(scene, ph)
    Wait(250)
    out[#out + 1] = ('%.2f perp pelvis %s hand %s | victim pelvis %s'):format(ph, at(ped, 11816), at(ped, 57005), at(driver, 11816))
    ph = ph + step
end
DisposeSynchronizedScene(scene)
ClearPedTasksImmediately(ped)
ClearPedTasksImmediately(driver)
SetPedIntoVehicle(driver, veh, -1)
local door = GetEntryPositionOfDoor(veh, 0)
SetEntityCoords(ped, door.x, door.y, door.z - 0.9, false, false, false, false)
return table.concat(out, '\n')
