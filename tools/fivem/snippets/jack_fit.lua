-- Client: which pistol-jack clip family fits each car model (MODELS, a list; default a spread of layouts). For each
-- model: a frozen car at the test spot with a seated driver and a stand-in jacker; each family (std, low, van,
-- truck) plays at phase 0 and 1 from its own starts (the driver's clip at the driver seat bone, the jacker's at the
-- driver door entry point facing the car); the error is the driver's pelvis at phase 0 against where it sat plus
-- the jacker's pelvis at phase 1 against the same spot (car space, metres). Slow: runs in a thread, results in
-- JACKFIT (read with a second call).
local models = MODELS or { 'asea', 'premier', 'infernus', 'adder', 'sabregt', 'speedo', 'mule', 'granger', 'baller',
    'cavalcade', 'bison', 'sadler', 'stratum', 'blista', 'panto', 'habanero', 'huntley', 'xls', 'boxville', 'journey', 'pony' }
MODELS = nil
local DICT = WEAPON_DICT or 'veh@jacking@1h'
WEAPON_DICT = nil
local FAMILIES = DICT == 'veh@jacking@1h'
    and { std = { 'std_perp_ds', 'std_victim_ds' }, low = { 'low_perp_ds_a', 'low_victim_ds_a' }, van = { 'van_perp_ds_a', 'van_victim_ds_a' }, truck = { 'truck_perp_ds_a', 'truck_victim_ds_a' } }
    or { std = { 'std_perp_ds_a', 'std_victim_ds_a' }, low = { 'low_perp_ds_a', 'low_victim_ds_a' }, van = { 'van_perp_ds_a', 'van_victim_ds_a' }, truck = { 'truck_perp_ds_a', 'truck_victim_ds_a' } }
JACKFIT = { running = true }
CreateThread(function()
    RequestAnimDict(DICT)
    while not HasAnimDictLoaded(DICT) do Wait(0) end
    local pm = joaat('a_m_y_business_01')
    RequestModel(pm)
    while not HasModelLoaded(pm) do Wait(0) end
    local base = GetEntityCoords(PlayerPedId()) + vector3(6.0, 0.0, 0.0)
    for _, m in ipairs(models) do
        local h = joaat(m)
        RequestModel(h)
        local t = GetGameTimer() + 4000
        while not HasModelLoaded(h) and GetGameTimer() < t do Wait(0) end
        local veh = CreateVehicle(h, base.x, base.y, base.z, 0.0, false, false)
        SetVehicleOnGroundProperly(veh)
        Wait(200)
        FreezeEntityPosition(veh, true)
        local driver = CreatePedInsideVehicle(veh, 4, pm, -1, false, false)
        local jacker = CreatePed(4, pm, base.x - 3.0, base.y, base.z, 0.0, false, false)
        SetBlockingOfNonTemporaryEvents(driver, true)
        SetBlockingOfNonTemporaryEvents(jacker, true)
        Wait(300)
        local function loc(p)
            local w = GetPedBoneCoords(p, 11816, 0.0, 0.0, 0.0)
            return GetOffsetFromEntityGivenWorldCoords(veh, w.x, w.y, w.z)
        end
        local seated = loc(driver)
        local row = { model = m, layout = GetVehicleLayoutHash(veh) }
        local bestF, bestE
        for fam, clips in pairs(FAMILIES) do
            local rot = GetEntityRotation(veh, 2)
            local s = GetWorldPositionOfEntityBone(veh, GetEntityBoneIndexByName(veh, 'seat_dside_f'))
            local e = GetEntryPositionOfDoor(veh, 0)
            local vs = CreateSynchronizedScene(s.x, s.y, s.z, rot.x, rot.y, rot.z, 2)
            local ps = CreateSynchronizedScene(e.x, e.y, e.z, rot.x, rot.y, rot.z - 90.0, 2)
            TaskSynchronizedScene(driver, vs, DICT, clips[2], 1000.0, -1000.0, 0, 0, 1000.0, 0)
            TaskSynchronizedScene(jacker, ps, DICT, clips[1], 1000.0, -1000.0, 0, 0, 1000.0, 0)
            for _, sc in ipairs({ vs, ps }) do SetSynchronizedSceneHoldLastFrame(sc, true) SetSynchronizedSceneRate(sc, 0.0) SetSynchronizedScenePhase(sc, 0.0) end
            Wait(250)
            local vStart = loc(driver)
            SetSynchronizedScenePhase(ps, 1.0)
            Wait(250)
            local pEnd = loc(jacker)
            local err = #(vStart - seated) + #(pEnd - seated)
            row[fam] = ('%.2f (end %.2f %.2f %.2f)'):format(err, pEnd.x - seated.x, pEnd.y - seated.y, pEnd.z - seated.z)
            if not bestE or err < bestE then bestF, bestE = fam, err end
            DisposeSynchronizedScene(vs)
            DisposeSynchronizedScene(ps)
            ClearPedTasksImmediately(jacker)
            ClearPedTasksImmediately(driver)
            SetPedIntoVehicle(driver, veh, -1)
            Wait(150)
        end
        row.best = ('%s %.2f'):format(bestF, bestE)
        JACKFIT[#JACKFIT + 1] = row
        DeleteEntity(jacker)
        DeleteEntity(driver)
        DeleteEntity(veh)
        SetModelAsNoLongerNeeded(h)
    end
    JACKFIT.running = false
end)
return true
