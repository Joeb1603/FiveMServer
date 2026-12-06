-- Client: previews a jack clip pair on the player and a driver at a car (after carjack_setup.lua made CARJACK_ENTS),
-- held at PHASE (0..1) so a screenshot shows that moment. DICT / PERP / VICTIM name the clips (default the pistol
-- jack, veh@jacking@1h std_perp_ds / std_victim_ds); ORIGIN = 'seat' (the driver seat bone, default) or 'car'.
-- OFF=true ends the scene.
local ped = PlayerPedId()
local veh, driver = CARJACK_ENTS[1], CARJACK_ENTS[2]
if OFF then
    OFF = nil
    if JACK_SCENE then DisposeSynchronizedScene(JACK_SCENE) JACK_SCENE = nil end
    ClearPedTasksImmediately(ped)
    return true
end
local dict = DICT or 'veh@jacking@1h'
local perp, victim = PERP or 'std_perp_ds', VICTIM or 'std_victim_ds'
local phase = PHASE or 0.0
RequestAnimDict(dict)
while not HasAnimDictLoaded(dict) do Wait(0) end
if not JACK_SCENE then
    local pos, rot
    if (ORIGIN or 'seat') == 'seat' then
        local bone = GetEntityBoneIndexByName(veh, 'seat_dside_f')
        pos = GetWorldPositionOfEntityBone(veh, bone)
    else
        pos = GetEntityCoords(veh)
    end
    rot = GetEntityRotation(veh, 2)
    JACK_SCENE = CreateSynchronizedScene(pos.x, pos.y, pos.z, rot.x, rot.y, rot.z, 2)
    SetSynchronizedSceneHoldLastFrame(JACK_SCENE, true)
    TaskSynchronizedScene(ped, JACK_SCENE, dict, perp, 1000.0, -1000.0, 0, 0, 1000.0, 0)
    TaskSynchronizedScene(driver, JACK_SCENE, dict, victim, 1000.0, -1000.0, 0, 0, 1000.0, 0)
    SetVehicleDoorOpen(veh, 0, false, true)
end
SetSynchronizedSceneRate(JACK_SCENE, 0.0)
SetSynchronizedScenePhase(JACK_SCENE, phase + 0.0)
PHASE = nil
Wait(300)
return { phase = GetSynchronizedScenePhase(JACK_SCENE), driverInCar = IsPedInVehicle(driver, veh, false), p = GetEntityCoords(ped), d = GetEntityCoords(driver) }
