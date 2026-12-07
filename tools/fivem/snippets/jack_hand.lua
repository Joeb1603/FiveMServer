-- Client: the jacker's left hand through a jack clip (DICT, CLIP; default the pistol std jack), in scene space
-- (x along the car's rear, y into the car, z up; see jack_consts.lua), every 0.05 of phase, into JACKHAND.
local dict, clip = DICT or 'veh@jacking@1h', CLIP or 'std_perp_ds'
DICT, CLIP = nil, nil
JACKHAND = { running = true }
CreateThread(function()
    local pm = joaat('a_m_y_business_01')
    RequestModel(pm)
    while not HasModelLoaded(pm) do Wait(0) end
    RequestAnimDict(dict)
    while not HasAnimDictLoaded(dict) do Wait(0) end
    local o = GetEntityCoords(PlayerPedId()) + vector3(0.0, 6.0, 5.0)
    local p = CreatePed(4, pm, o.x, o.y, o.z, 0.0, false, false)
    SetEntityCollision(p, false, false)
    local s = CreateSynchronizedScene(o.x, o.y, o.z, 0.0, 0.0, 0.0, 2)
    TaskSynchronizedScene(p, s, dict, clip, 1000.0, -1000.0, 0, 0, 1000.0, 0)
    SetSynchronizedSceneHoldLastFrame(s, true)
    SetSynchronizedSceneRate(s, 0.0)
    for i = 0, 20 do
        SetSynchronizedScenePhase(s, i / 20)
        Wait(150)
        local l = GetPedBoneCoords(p, 18905, 0.0, 0.0, 0.0) - o
        local r = GetPedBoneCoords(p, 57005, 0.0, 0.0, 0.0) - o
        JACKHAND[#JACKHAND + 1] = ('%.2f L %5.2f %5.2f %5.2f  R %5.2f %5.2f %5.2f'):format(i / 20, l.x, l.y, l.z, r.x, r.y, r.z)
    end
    DeletePed(p)
    JACKHAND.running = false
end)
return true
