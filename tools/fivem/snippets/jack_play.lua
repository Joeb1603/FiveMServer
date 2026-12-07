-- Client: plays a jack clip pair at full speed on the player and carjack_setup.lua's driver, each clip from its own
-- start: the driver's at the driver seat bone (car rotation), the player's at the driver door's entry point facing
-- the car (car heading - 90). DICT / PERP / VICTIM (default the pistol jack); DOOR=true opens the door first.
-- GUN=true keeps the player's weapon drawn every frame. Logs the phase, both pelvises in car space and the door ratio every 100 ms into JACKPLAY.
local ped = PlayerPedId()
local veh, driver = CARJACK_ENTS[1], CARJACK_ENTS[2]
local dict = DICT or 'veh@jacking@1h'
local perp, victim = PERP or 'std_perp_ds', VICTIM or 'std_victim_ds'
DICT, PERP, VICTIM = nil, nil, nil
RequestAnimDict(dict)
while not HasAnimDictLoaded(dict) do Wait(0) end
FreezeEntityPosition(veh, true)
SetBlockingOfNonTemporaryEvents(driver, true)
if DOOR then SetVehicleDoorOpen(veh, 0, false, true) end
DOOR = nil
local rot = GetEntityRotation(veh, 2)
local s = GetWorldPositionOfEntityBone(veh, GetEntityBoneIndexByName(veh, 'seat_dside_f'))
local e = GetEntryPositionOfDoor(veh, 0)
local vs = CreateSynchronizedScene(s.x, s.y, s.z, rot.x, rot.y, rot.z, 2)
local ps = CreateSynchronizedScene(e.x, e.y, e.z, rot.x, rot.y, rot.z - 90.0, 2)
for _, sc in ipairs({ vs, ps }) do SetSynchronizedSceneHoldLastFrame(sc, true) end
TaskSynchronizedScene(driver, vs, dict, victim, 8.0, -8.0, 0, 0, 1000.0, 0)
TaskSynchronizedScene(ped, ps, dict, perp, 8.0, -8.0, 0, 0, 1000.0, 0)
JACKPLAY = {}
JACKSCENES = { vs, ps }
CreateThread(function()
    local t0 = GetGameTimer()
    local function at(p, bone)
        local w = GetPedBoneCoords(p, bone or 11816, 0.0, 0.0, 0.0)
        local l = GetOffsetFromEntityGivenWorldCoords(veh, w.x, w.y, w.z)
        return ('%5.2f %5.2f %5.2f'):format(l.x, l.y, l.z)
    end
    while GetGameTimer() - t0 < 7000 do
        if GUN then SetPedCurrentWeaponVisible(ped, true, true, true, true) end
        JACKPLAY[#JACKPLAY + 1] = ('%5d ph %.2f/%.2f perp %s hand %s victim %s door %.2f'):format(GetGameTimer() - t0,
            GetSynchronizedScenePhase(ps), GetSynchronizedScenePhase(vs), at(ped), at(ped, 57005), at(driver), GetVehicleDoorAngleRatio(veh, 0))
        Wait(100)
    end
    GUN = nil
end)
return true
