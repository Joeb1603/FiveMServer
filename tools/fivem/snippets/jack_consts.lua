-- Client: the numbers pd_core's story jacks (client/carjack.lua) fit clips with. For each jack family (pistol, rifle
-- and each story character's unarmed set; std, low, van, truck) and the layouts' open-door clips: a stand-in ped
-- plays the clip in a scene at a known origin with no rotation; prints the jacker's pelvis at phase 1 and the driver's pelvis at phase 0 (scene space, metres),
-- and the jacker's root position and heading at phase 0 (where to walk to). Slow: a thread, results in JACKCONSTS.
local SETS = {
    { 'veh@jacking@1h', 'std', 'std_perp_ds', 'std_victim_ds' },
    { 'veh@jacking@1h', 'low', 'low_perp_ds_a', 'low_victim_ds_a' },
    { 'veh@jacking@1h', 'van', 'van_perp_ds_a', 'van_victim_ds_a' },
    { 'veh@jacking@2h', 'std', 'std_perp_ds_a', 'std_victim_ds_a' },
    { 'veh@jacking@2h', 'low', 'low_perp_ds_a', 'low_victim_ds_a' },
    { 'veh@jacking@2h', 'van', 'van_perp_ds_a', 'van_victim_ds_a' },
    { 'veh@jacking@1h', 'truck', 'truck_perp_ds_a', 'truck_victim_ds_a' },
    { 'veh@jacking@2h', 'truck', 'truck_perp_ds_a', 'truck_victim_ds_a' },
    { 'veh@jacking@0h@p_m_zero@', 'std', 'std_perp_ds', 'std_victim_ds' },
    { 'veh@jacking@0h@p_m_zero@', 'low', 'low_perp_ds_a', 'low_victim_ds_a' },
    { 'veh@jacking@0h@p_m_zero@', 'van', 'van_perp_ds_a', 'van_victim_ds_a' },
    { 'veh@jacking@0h@p_m_one@', 'std', 'std_perp_ds', 'std_victim_ds' },
    { 'veh@jacking@0h@p_m_one@', 'low', 'low_perp_ds_a', 'low_victim_ds_a' },
    { 'veh@jacking@0h@p_m_one@', 'van', 'van_perp_ds_a', 'van_victim_ds_a' },
    { 'veh@jacking@0h@p_m_two@', 'std', 'std_perp_ds', 'std_victim_ds' },
    { 'veh@jacking@0h@p_m_two@', 'low', 'low_perp_ds_a', 'low_victim_ds_a' },
    { 'veh@jacking@0h@p_m_two@', 'van', 'van_perp_ds_a', 'van_victim_ds_a' },
    { 'veh@std@ds@enter_exit', 'std', 'd_open_out' },
    { 'veh@low@front_ds@enter_exit', 'low', 'd_open_out' },
    { 'veh@van@ds@enter_exit', 'van', 'd_open_out' },
}
JACKCONSTS = { running = true }
CreateThread(function()
    local pm = joaat('a_m_y_business_01')
    RequestModel(pm)
    while not HasModelLoaded(pm) do Wait(0) end
    local o = GetEntityCoords(PlayerPedId()) + vector3(0.0, 6.0, 5.0)
    local p = CreatePed(4, pm, o.x, o.y, o.z, 0.0, false, false)
    SetEntityCollision(p, false, false)
    SetBlockingOfNonTemporaryEvents(p, true)
    local function pelvis()
        local w = GetPedBoneCoords(p, 11816, 0.0, 0.0, 0.0)
        return w - o
    end
    local function play(dict, clip, phase)
        local s = CreateSynchronizedScene(o.x, o.y, o.z, 0.0, 0.0, 0.0, 2)
        TaskSynchronizedScene(p, s, dict, clip, 1000.0, -1000.0, 0, 0, 1000.0, 0)
        SetSynchronizedSceneHoldLastFrame(s, true)
        SetSynchronizedSceneRate(s, 0.0)
        SetSynchronizedScenePhase(s, phase)
        Wait(300)
        SetSynchronizedScenePhase(s, phase)
        Wait(100)
        return s
    end
    local function fmt(v) return ('vec3(%.3f, %.3f, %.3f)'):format(v.x, v.y, v.z) end
    for _, set in ipairs(SETS) do
        local dict = set[1]
        RequestAnimDict(dict)
        while not HasAnimDictLoaded(dict) do Wait(0) end
        local r = { dict = dict, fam = set[2], perp = set[3] }
        local s = play(dict, set[3], 0.0)
        r.perpStartRoot = fmt(GetEntityCoords(p) - o)
        r.perpStartHeading = GetEntityHeading(p)
        r.perpStartPelvis = fmt(pelvis())
        SetSynchronizedScenePhase(s, 1.0)
        Wait(200)
        r.perpEndPelvis = fmt(pelvis())
        r.perpEndRoot = fmt(GetEntityCoords(p) - o)
        r.perpEndHeading = GetEntityHeading(p)
        r.duration = GetAnimDuration(dict, set[3])
        ClearPedTasksImmediately(p)
        if set[4] then
            s = play(dict, set[4], 0.0)
            r.victimStartPelvis = fmt(pelvis())
            SetSynchronizedScenePhase(s, 1.0)
            Wait(200)
            r.victimEndRoot = fmt(GetEntityCoords(p) - o)
            r.victimDuration = GetAnimDuration(dict, set[4])
            ClearPedTasksImmediately(p)
        end
        JACKCONSTS[#JACKCONSTS + 1] = r
    end
    DeletePed(p)
    JACKCONSTS.running = false
end)
return true
