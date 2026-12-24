-- What the mission's people do while they stand about (Rockstar's PROCESS_PED_ANIMATION and TASK_PERFORM_AMBIENT_ANIMATION;
-- tools/heist/build.py `anim`): one smokes, one is on the phone, the welders weld, the hostages cower. Each has an idle, and
-- some a special one for a rule, or for the moment the alarm wakes them (`breakout`). Run by the game that owns the ped, only
-- while it has nothing else to do; `pdAnim` tells the others what it is at, and each game hangs the things in its hands on it.

local LEFT_HAND, RIGHT_HAND = 60309, 28422                  -- PH_L_HAND, PH_R_HAND
local LOOP, HOLD, FIRM, OFFSET, OVERRIDE, AFTER, KINEMATIC, MOVER = 1, 2, 8, 4096, 1024, 8192, 262144, 524288
local INSTANT, NORMAL, SLOW, SLOWER, WALK = 1000.0, 8.0, 4.0, 2.0, 1.5
local BUMPS = 32768 | 8192 | 16 | 16384                     -- ragdoll blocked: bumped by a ped or a player, a player's impact
local LOOK = 4 | 32 | 64                                    -- while not in view, widest yaw, widest pitch
local SCENE = { PHYSICS = 1, TAG_OUT = 2, FIRM = 4, STOPS = 8, IMPACT = 32, LOOPED = 64, VELOCITY = 128, CAPSULE = 256 }

local CROWD = 'anim@heists@ornate_bank@hostages@'
local STATION = 'anim@heists@prison_heiststation@cop_reactions'
local PRISON = 'anim@heists@prison_heist'
local WITSEC = 'anim@heists@ornate_bank@witsec@jetski_owner'
local FLOOR = 'anim@heists@fleeca_bank@ig_7_jetski_owner'
local LESTER = 'anim@heists@fleeca_bank@scope_out@lester_in_car'
local POPOV, POPOV_REACT = 'anim@heists@prison_heistunfinished_biztarget_idle', 'anim@heists@prison_heistunfinished_biz@popov_react'
local BODHI = 'anim@heists@narcotics@finale@ig_4_car_intro'
local GATE = 'anim@heists@prison_heistig1_p1_guard_checks_bus'

-- ---- what is played ------------------------------------------------------------------------------------------------
-- scenario: one of the game's own; clip: { dict, name, blend in, blend out, flags }; seq: clips one after the other;
-- once: not started again if something stops it; firm: nothing around it disturbs it.
local PLAYS = {
    PHONE = { phone = true },
    SMOKE = { scenario = 'WORLD_HUMAN_SMOKING' },
    HANG = { scenario = 'WORLD_HUMAN_HANG_OUT_STREET' },
    SMOKEP = { scenario = 'WORLD_HUMAN_SMOKING_POT' },
    DRINK = { scenario = 'WORLD_HUMAN_DRINKING' },
    GUARD_IDLE_A = { scenario = 'WORLD_HUMAN_GUARD_STAND' },
    WELDING = { scenario = 'WORLD_HUMAN_WELDING', noEntry = true },
    CLIPBOARD = { seq = {
        { 'missheistdockssetup1ig_9@main_action', 'forklift_supervise_mainaction_supervisor', NORMAL, WALK, 0 },
        { 'missheistdockssetup1ig_9@start_idle', 'forklift_supervise_idlea_supervisor', NORMAL, WALK, 0 },
        { 'missheistdockssetup1ig_9@start_idle', 'forklift_supervise_idlebase_supervisor', NORMAL, WALK, 0 },
        { 'missheistdockssetup1ig_9@main_action', 'forklift_supervise_mainaction_supervisor', NORMAL, WALK, 0 },
        { 'missheistdockssetup1ig_9@start_idle', 'forklift_supervise_idlea_supervisor', NORMAL, WALK, LOOP } } },
    WELDING_KNEELING = { clip = { 'missheistdockssetup1ig_3@talk', 'oh_hey_vin_dockworker', NORMAL, NORMAL, LOOP }, unarmed = true },
    BROKEN_CAR = { clip = { 'anim@heists@narcotics@funding@biker_loop', 'biker_combined_loop', NORMAL, NORMAL, 0 } },
    BIKE_INSPECTION = { clip = { 'anim@heists@narcotics@funding@gang_idle', 'gang_chatting_idle01', NORMAL, SLOW, LOOP } },
    DOOR_KNOCK = { clip = { 'anim@heists@narcotics@funding@horny_biker', 'horny_biker_loop', NORMAL, NORMAL, LOOP } },
    SIT_DOWN_DRINKING = { clip = { 'anim@heists@narcotics@funding@gang_chat', 'gang_chatting_combined', INSTANT, NORMAL, OFFSET | OVERRIDE | LOOP },
        unarmed = true, at = 'chair' },
    HOSTAGE_2 = { clip = { CROWD .. 'ped_c@', 'idle', SLOWER, SLOWER, LOOP | FIRM | KINEMATIC | MOVER }, firm = true, cower = true },
    HOSTAGE_4 = { clip = { CROWD .. 'ped_e@', 'idle', SLOWER, SLOWER, LOOP | FIRM | KINEMATIC | MOVER }, firm = true, cower = true },
    PRISONBREAK_BUS_GUARD_A_IDLE_CHAT = { clip = { 'anim@heists@prison_heistig_2_p1_exit_bus', 'loop_a_guard_a', NORMAL, NORMAL, LOOP } },
    PRISONBREAK_RASHKOVSKY_IDLE = { clip = { 'anim@heists@prison_heistig_5_p1_rashkovsky_idle', 'idle_180', SLOW, SLOW, LOOP | FIRM },
        firm = true, frozen = true, blind = true },
    PRISONPLANE_AGENT_A_REACT = { follows = true, seq = { { PRISON, 'ped_a_react', NORMAL, NORMAL, 0 }, { PRISON, 'ped_a_loop_b', NORMAL, NORMAL, LOOP | AFTER } },
        firm = true, once = true },
    PRISONPLANE_AGENT_B_IDLE = { clip = { PRISON, 'ped_b_loop_a', NORMAL, NORMAL, LOOP | KINEMATIC | MOVER | AFTER }, at = 'agent', firm = true, once = true },
    PRISONPLANE_AGENT_B_REACT = { follows = true, seq = { { PRISON, 'ped_b_react', NORMAL, NORMAL, KINEMATIC | MOVER | AFTER },
        { PRISON, 'ped_b_loop_b', NORMAL, NORMAL, LOOP | KINEMATIC | MOVER | AFTER } }, firm = true, once = true },
    KARENCODES_KARENIDLE = { clip = { 'anim@heists@humane_labs@finale@ext_idles', 'loop_karen', SLOW, SLOW, LOOP | KINEMATIC | MOVER },
        at = 'karen', firm = true, once = true },
    KARENCODES_DRIVERIDLE = { clip = { 'anim@heists@humane_labs@finale@ext_idles', 'loop_ped', SLOW, SLOW, LOOP | KINEMATIC | MOVER },
        at = 'driver', firm = true, once = true },
    CASHIER_LOOP = { clip = { 'anim@heists@fleeca_bank@scope_out@cashier_loop', 'CASHIER_LOOP', NORMAL, NORMAL, LOOP | FIRM | KINEMATIC | MOVER } },
    STATION_COP_BEHIND_DESK_IDLE = { clip = { STATION, 'cop_b_idle', NORMAL, NORMAL, LOOP }, once = true },
    STATION_COP_BESIDE_LADY_IDLE = { clip = { STATION, 'cop_a_idle', NORMAL, NORMAL, LOOP }, once = true },
    STATION_COP_BEHIND_DESK_REACT = { follows = true, seq = { { STATION, 'cop_b_reaction', NORMAL, NORMAL, 0 }, { STATION, 'cop_b_idle', NORMAL, NORMAL, LOOP } },
        once = true, says = 'GENERIC_HI' },
    STATION_COP_BESIDE_LADY_REACT = { follows = true, seq = { { STATION, 'cop_a_reaction', NORMAL, SLOW, 0 }, { STATION, 'cop_a_idle', SLOW, NORMAL, LOOP } },
        once = true, says = 'GENERIC_HOWS_IT_GOING' },
    -- (the slow blend out covers the change to the next one)
    STATION_DRUNK_LADY_IDLE = { clip = { STATION, 'drunk_idle', NORMAL, 0.1, LOOP | AFTER }, once = true, frozen = true },
    STATION_DRUNK_LADY_REACT = { follows = true, seq = { { STATION, 'drunk_talk', NORMAL, 0.1, 0 }, { STATION, 'drunk_idle', NORMAL, NORMAL, LOOP | AFTER } },
        firm = true, once = true, frozen = true },
    VALKYRIE_AGENT_IDLE = { clip = { 'amb@world_human_stand_guard@male@base', 'base', NORMAL, NORMAL, LOOP }, once = true },
    VALKYRIE_AGENT_HANDOVER = { follows = true, seq = { { 'anim@heists@humane_labs@finale@heli_react', 'heli_react', NORMAL, SLOW, FIRM | KINEMATIC } },
        after = 'WORLD_HUMAN_GUARD_STAND', once = true, blocks = 8192 | 16 | 16384 | 128 },
    SIT_ON_FLOOR = { clip = { FLOOR, 'owner_idle', NORMAL, INSTANT, LOOP | FIRM }, firm = true, breakout = true },
    UNFSHDBIZ_JUDGE_IDLE = { clip = { POPOV, 'target_idle', NORMAL, NORMAL, LOOP | OFFSET }, at = 'popov', firm = true, breakout = true },
    HEIST_TUT_LESTER_PHONE_INTRO = { clip = { LESTER, 'Lester_INTRO', NORMAL, INSTANT, FIRM | HOLD }, firm = true, once = true, inCar = true },
    HEIST_TUT_LESTER_PHONE_OUTRO = { clip = { LESTER, 'Lester_OUTRO', SLOW, SLOW, FIRM }, firm = true, once = true, inCar = true, follows = true },
    FLOOR_STAND_REACT = { clip = { FLOOR, 'owner_reaction', INSTANT, SLOW, 0 }, once = true, follows = true, firm = true },
    UNFSHDBIZ_JUDGE_BREAKOUT = { popov = true, once = true, follows = true, firm = true },
    WITSEC_CHAIR_SNOOZE = { scene = 'snooze', firm = true, breakout = true },
    WITSEC_CHAIR_STAND_UP = { scene = 'standUp', once = true, firm = true, follows = true },
    GUARD_WAVING_IDLE = { scene = 'gate' },
    TREVOR_NARCFIN_BODHI_LOOP = { scene = 'bodhi', firm = true },
    TREVOR_NARCFIN_BODHI_OUTRO = { scene = 'bodhiOut', once = true, firm = true, follows = true },
}

-- in its hands: { model, bone }, and whether it falls when the ped stops (else it is just gone)
local THINGS = {
    CLIPBOARD = { { joaat('p_cs_clipboard'), LEFT_HAND }, { joaat('prop_pencil_01'), RIGHT_HAND }, falls = true },
    WELDING_KNEELING = { { joaat('prop_weld_torch'), RIGHT_HAND }, falls = true },
    SIT_DOWN_DRINKING = { { joaat('prop_cs_beer_bot_01'), RIGHT_HAND }, falls = true },
    UNFSHDBIZ_JUDGE_IDLE = { { joaat('prop_cs_tablet'), LEFT_HAND }, falls = true },
    HEIST_TUT_LESTER_PHONE_INTRO = { { joaat('prop_amb_phone'), LEFT_HAND } },
    HEIST_TUT_LESTER_PHONE_OUTRO = { { joaat('prop_amb_phone'), LEFT_HAND }, upTo = 0.8 },
    FLOOR_STAND_REACT = { { joaat('prop_amb_phone'), RIGHT_HAND }, from = 0.33 },
}

local CHAIR, PHONE = joaat('hei_prop_hei_skid_chair'), joaat('prop_phone_ing')
local BODHI2, FBI_CARS = joaat('bodhi2'), { joaat('fbi'), joaat('fbi2') }

local TASK = {
    scenario = joaat('SCRIPT_TASK_START_SCENARIO_IN_PLACE'), clip = joaat('SCRIPT_TASK_PLAY_ANIM'),
    seq = joaat('SCRIPT_TASK_PERFORM_SEQUENCE'), scene = joaat('SCRIPT_TASK_SYNCHRONIZED_SCENE'), look = joaat('SCRIPT_TASK_LOOK_AT_ENTITY'),
}

local mem = {}                      -- ped this game owns -> { a (what it is at), at, scene, ready }

local function given(ped, task) return GetScriptTaskStatus(ped, task) ~= 7 end

local function loaded(dict)
    if HasAnimDictLoaded(dict) then return true end
    RequestAnimDict(dict)
    return false
end

local function model(m)
    if HasModelLoaded(m) then return true end
    RequestModel(m)
    return false
end

local function vehicleNear(at, range, ...)
    local best, far = nil, range
    for _, v in ipairs(GetGamePool('CVehicle')) do
        local m, d = GetEntityModel(v), #(GetEntityCoords(v) - at)
        local fits = select('#', ...) == 0
        for n = 1, select('#', ...) do fits = fits or m == select(n, ...) end
        if fits and d < far then best, far = v, d end
    end
    return best
end

-- ---- where some of them are put ------------------------------------------------------------------------------------

--- -> position, rotation; false: not yet (the car it stands by isn't there).
local PLACES = {
    chair = function(ped, d)
        local p = d.pos
        return vec3(p[1] - 0.664, p[2] - 0.303, p[3] - 0.002), vec3(0.0, 0.0, (d.heading or 0) + 0.0), ped
    end,
    popov = function() return vec3(-1806.5146, 427.6125, 131.7062), vec3(0.0, 0.0, 3.63) end,
    agent = function(ped)
        local car = vehicleNear(vec3(-966.931, -2976.155, 13.946), 10.0, FBI_CARS[1], FBI_CARS[2])
        if not car then return false end
        local p = GetOffsetFromEntityInWorldCoords(car, 0.0, 2.475, 0.0)
        return vec3(p.x, p.y, p.z + 0.37), GetEntityRotation(ped, 2)
    end,
    karen = function(ped)
        local car = vehicleNear(GetEntityCoords(ped), 40.0)
        if not car then return false end
        return GetOffsetFromEntityInWorldCoords(car, 1.22, -1.26, 0.368), vec3(0.0, 0.0, GetEntityHeading(car) - 78.46)
    end,
    driver = function(ped)
        local car = vehicleNear(GetEntityCoords(ped), 40.0)
        if not car then return false end
        return GetOffsetFromEntityInWorldCoords(car, -1.22, -0.23, 0.498), vec3(0.0, 0.0, GetEntityHeading(car) - 93.84)
    end,
}

-- ---- synchronised scenes: a chair, a car, a phone in the act -------------------------------------------------------

--- An object of a scene: every game sees it, and whichever owns it takes it away when the run is over.
local function sceneProp(ped, what, at)
    for _, o in ipairs(GetGamePool('CObject')) do
        if GetEntityModel(o) == what and #(GetEntityCoords(o) - at) < 10.0 and Entity(o).state.pdAnimProp then return o end
    end
    if not model(what) then return nil end
    local o = CreateObject(what, at.x, at.y, at.z, true, true, false)
    SetModelAsNoLongerNeeded(what)
    if o == 0 then return nil end
    Entity(o).state:set('pdAnimProp', (Entity(ped).state.pdMission or {}).sid or 0, true)
    return o
end

local function scene(at, rot, order, holds, loops)
    return NetworkCreateSynchronisedScene(at.x, at.y, at.z, rot.x, rot.y, rot.z, order, holds, loops, 1.0, 0.0, 1.0)
end

local FIRM_SCENE = SCENE.PHYSICS | SCENE.CAPSULE | SCENE.STOPS | SCENE.FIRM
local SCENES
SCENES = {
    snooze = function(ped, d)
        if not loaded(WITSEC) then return nil end
        local at = Mission.vec(d.pos)
        local chair = sceneProp(ped, CHAIR, at)
        if not chair then return nil end
        local s = scene(at, vec3(0.0, 0.0, (d.heading or 0) + 90.0), 2, false, true)
        NetworkAddPedToSynchronisedScene(ped, s, WITSEC, 'idle', INSTANT, -INSTANT, FIRM_SCENE, 0, INSTANT, 0)
        NetworkAddEntityToSynchronisedScene(chair, s, WITSEC, 'idle_chair', INSTANT, -INSTANT, 0)
        return s
    end,
    standUp = function(ped, d)
        if not loaded(WITSEC) then return nil end
        local at = Mission.vec(d.pos)
        local chair = sceneProp(ped, CHAIR, at)
        if not chair then return nil end
        local s = scene(at, vec3(0.0, 0.0, (d.heading or 0) + 90.0), 2, false, false)
        NetworkAddPedToSynchronisedScene(ped, s, WITSEC, 'exit', INSTANT, -SLOW, FIRM_SCENE | SCENE.VELOCITY, 0, INSTANT, 0)
        NetworkAddEntityToSynchronisedScene(chair, s, WITSEC, 'exit_chair', INSTANT, -SLOW, 0)
        return s
    end,
    gate = function(ped)
        if not loaded(GATE) then return nil end
        local s = scene(vec3(1831.298, 2604.0881, 45.889), vec3(0.0, 0.0, 7.72), 2, false, true)
        NetworkAddPedToSynchronisedScene(ped, s, GATE, 'loop', NORMAL, -NORMAL, SCENE.LOOPED, 0, INSTANT, 0)
        return s
    end,
    bodhi = function(ped)
        local car = vehicleNear(GetEntityCoords(ped), 20.0, BODHI2)
        if not car or not loaded(BODHI) then return nil end
        if not NetworkHasControlOfEntity(car) then NetworkRequestControlOfEntity(car) return nil end
        local at = GetEntityCoords(car)
        local phone = sceneProp(ped, PHONE, at)
        if not phone then return nil end
        local s = scene(at, GetEntityRotation(car, 2), 2, false, true)
        NetworkAddPedToSynchronisedScene(ped, s, BODHI, 'TREVOR_LOOP', NORMAL, -INSTANT, FIRM_SCENE & ~SCENE.FIRM | SCENE.VELOCITY, 0, INSTANT, 0)
        NetworkAddEntityToSynchronisedScene(car, s, BODHI, 'BODHI_LOOP', NORMAL, -INSTANT, 1)
        NetworkAddEntityToSynchronisedScene(phone, s, BODHI, 'PHONE_LOOP', NORMAL, -INSTANT, 0)
        return s
    end,
    bodhiOut = function(ped)
        local car = vehicleNear(GetEntityCoords(ped), 20.0, BODHI2)
        if not car or #(GetEntityCoords(car) - GetEntityCoords(ped)) > 8.0 then return false end       -- (no car to get out of)
        if not loaded(BODHI) then return nil end
        if not NetworkHasControlOfEntity(car) then NetworkRequestControlOfEntity(car) return nil end
        local at = GetEntityCoords(car)
        local s = scene(at, GetEntityRotation(car, 2), 2, false, false)
        NetworkAddPedToSynchronisedScene(ped, s, BODHI, 'TREVOR_OUTRO', SLOW, -WALK, SCENE.PHYSICS | SCENE.VELOCITY | SCENE.STOPS | SCENE.TAG_OUT, 0, INSTANT, 0)
        NetworkAddEntityToSynchronisedScene(car, s, BODHI, 'BODHI_OUTRO', NORMAL, -NORMAL, SCENE.PHYSICS | SCENE.VELOCITY | SCENE.STOPS)
        local phone = sceneProp(ped, PHONE, at)
        if phone then NetworkAddEntityToSynchronisedScene(phone, s, BODHI, 'PHONE_OUTRO', SLOW, -NORMAL, 0) end
        return s
    end,
}

-- ---- one ped -------------------------------------------------------------------------------------------------------

local function played(ped, c, at, rot)
    local out = c[4]
    if at then
        TaskPlayAnimAdvanced(ped, c[1], c[2], at.x, at.y, at.z, rot.x, rot.y, rot.z, c[3], -out, -1, c[5], 0.0, 2, 0)
    else
        TaskPlayAnim(ped, c[1], c[2], c[3], -out, -1, c[5], 0.0, false, false, false)
    end
end

--- Popov springs up from his chair, or only turns if they are at his back.
local function popovClip()
    local me = GetEntityCoords(PlayerPedId())
    local near = IsPointInAngledArea(me.x, me.y, me.z, -1823.6, 420.9, 126.7, -1790.4, 418.6, 141.6, 15.75, false, true)
        and not IsPointInAngledArea(me.x, me.y, me.z, -1820.3, 425.7, 130.8, -1806.5, 424.8, 138.4, 7.0, false, true)
    if near then return { POPOV_REACT, 'popov_react', NORMAL, WALK, OFFSET | KINEMATIC | FIRM } end
    return { POPOV, 'target_breakout', NORMAL, WALK, OFFSET | KINEMATIC | FIRM }
end

--- Is it (still) at it?
local function playing(ped, x, w)
    if w.phone then return IsPedRunningMobilePhoneTask(ped) end
    if w.scenario then return given(ped, TASK.scenario) end
    if w.seq then return given(ped, TASK.seq) end
    if w.scene then return given(ped, TASK.scene) or IsEntityPlayingAnim(ped, x.dict or '', x.clip or '', 3) end
    return given(ped, TASK.clip) or IsEntityPlayingAnim(ped, x.dict or '', x.clip or '', 3)
end

local SCENE_CLIP = { snooze = { WITSEC, 'idle' }, standUp = { WITSEC, 'exit' }, gate = { GATE, 'loop' },
                     bodhi = { BODHI, 'TREVOR_LOOP' }, bodhiOut = { BODHI, 'TREVOR_OUTRO' } }

--- Set going. true once it is; false: its things are still loading.
local function begin(ped, x, w, d)
    if w.scene then
        local s = SCENES[w.scene](ped, d)
        if s == nil then return false end
        if s then NetworkStartSynchronisedScene(s) end
        x.dict, x.clip = SCENE_CLIP[w.scene][1], SCENE_CLIP[w.scene][2]
    elseif w.phone then
        SetPedConfigFlag(ped, 242, false)                       -- PCF_PhoneDisableTextingAnimations
        SetPedConfigFlag(ped, 243, false)                       -- PCF_PhoneDisableTalkingAnimations
        M.phones(ped)
    elseif w.scenario then
        TaskStartScenarioInPlace(ped, w.scenario, 0, not w.noEntry)
    elseif w.seq then
        for _, c in ipairs(w.seq) do if not loaded(c[1]) then return false end end
        local seq = OpenSequenceTask(0)
        for _, c in ipairs(w.seq) do played(0, c) end
        if w.after then TaskStartScenarioInPlace(0, w.after, 0, true) end
        CloseSequenceTask(seq)
        TaskPerformSequence(ped, seq)
        ClearSequenceTask(seq)
        x.dict, x.clip = w.seq[1][1], w.seq[1][2]
    else
        local c = w.popov and popovClip() or w.clip
        local at, rot
        if not loaded(c[1]) then return false end
        if w.at then
            at, rot = PLACES[w.at](ped, d)
            if at == false then return false end
        end
        if w.unarmed then SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true) end
        if w.at == 'popov' and #(GetEntityCoords(ped) - at) > 2.0 then SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false) end
        played(ped, c, at, rot)
        x.dict, x.clip = c[1], c[2]
    end
    if w.unarmed then SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true) end
    if w.frozen then FreezeEntityPosition(ped, true) end
    if w.frozen or w.blocks then SetRagdollBlockingFlags(ped, w.blocks or BUMPS) end
    if w.says then M.say(ped, w.says, 'SPEECH_PARAMS_FORCE') end
    if w.at then SetPedLegIkMode(ped, 0) end
    x.at = GetGameTimer()
    return true
end

--- Let go of: what holding it still took is given back; `clear`: what it is doing is ended too.
local function stop(ped, x, clear)
    local w = PLAYS[x.a]
    if w and not IsPedDeadOrDying(ped, true) then
        if w.frozen then FreezeEntityPosition(ped, false) end
        if w.frozen or w.blocks then ClearRagdollBlockingFlags(ped, w.blocks or BUMPS) end
        if w.at then SetPedLegIkMode(ped, 2) end
        if w.scenario and not clear then SetPedShouldPlayImmediateScenarioExit(ped) end
        if clear then ClearPedTasks(ped) end
        if x.a == 'DRINK' then DropAmbientProp(ped) end
    end
    x.a, x.dict, x.clip = nil, nil, nil
    if Entity(ped).state.pdAnim then Entity(ped).state:set('pdAnim', false, true) end
end

local function midpoint(s, team, rule)
    for _, r in ipairs(s.midpoints and s.midpoints[tostring(team)] or {}) do if r == rule then return true end end
    return false
end

local function idleOn(s, a)
    if not a.idle then return false end
    local on = a.idleOn
    if not on then return true end
    local now = s.rules[tostring(on[1])]
    if not now then return false end
    if on[3] == 'just' and now ~= on[2] or on[3] == 'before' and now > on[2] or on[3] == 'after' and now < on[2] then return false end
    if not on[4] then return true end
    local mid = midpoint(s, on[1], on[2])
    if on[3] == 'before' then return not mid end
    return mid
end

--- The nearest player (bots too) of one of the teams in the set (nil: any).
local function nearest(s, ped, teams)
    local here, best, at = GetEntityCoords(ped), nil, 1e9
    for src, team in pairs(s.crew or {}) do
        if not teams or teams & (1 << (tonumber(team) or 0)) ~= 0 then
            local id = tonumber(src) or 0
            local p
            if id > 0 then
                local player = GetPlayerFromServerId(id)
                p = player ~= -1 and GetPlayerPed(player)
            else
                p = M.botPed and M.botPed(id)
            end
            if p and p ~= 0 and DoesEntityExist(p) and not IsPedDeadOrDying(p, true) then
                local dist = #(GetEntityCoords(p) - here)
                if dist < at then best, at = p, dist end
            end
        end
    end
    return best, at
end

local function specialOn(s, ped, a, x)
    local on = a.specialOn
    if not on or s.rules[tostring(on[1])] ~= on[2] then return false end
    if on[3] and not midpoint(s, on[1], on[2]) then return false end
    if not a.range then return true end
    local _, dist = nearest(s, ped, a.teams)
    return dist <= a.range or x.a == a.special and PLAYS[a.special].once
end

--- It can't, whatever its orders are.
local function unfit(ped)
    return IsPedRagdoll(ped) or IsPedGettingUp(ped) or IsPedInWrithe(ped) or IsPedEvasiveDiving(ped) or IsPedInCombat(ped, 0)
        or IsPedFleeing(ped) or IsPedInMeleeCombat(ped)
end

--- Twice a second for a ped this game owns (client/peds.lua).
--- One whose animation nothing interrupts, with a way out of its own.
function M.wakesAlone(d)
    local x = d.anim and PLAYS[d.anim.idle]
    return x ~= nil and x.firm == true and x.breakout == true
end

function M.animate(ped, d)
    local a, s = d and d.anim, M.state
    if not a or not s or not s.rules then return end
    local x = mem[ped]
    if not x then
        local was = Entity(ped).state.pdAnim                    -- (another game had it at it: it goes on)
        x = { a = was and was.a or nil, broke = was and was.broke or nil }
        if x.a and PLAYS[x.a] then
            local w = PLAYS[x.a]
            local c = w.scene and SCENE_CLIP[w.scene] or w.clip or w.seq and w.seq[1]
            if c then x.dict, x.clip = c[1], c[2] end
        end
        if x.broke and x.a then M.animBreaking[ped] = true end
        mem[ped] = x
    end
    if IsPedDeadOrDying(ped, true) then return end

    local want, forced
    local alarmed = Entity(ped).state.pdAggro or Entity(ped).state.pdTalked
    local w = x.a and PLAYS[x.a]
    if x.broke then
        -- springing up at the alarm: until it is through (or past its start), then it is free to fight
        local at = x.clip and IsEntityPlayingAnim(ped, x.dict, x.clip, 3) and GetEntityAnimCurrentTime(ped, x.dict, x.clip) or nil
        local done = x.a and GetGameTimer() - (x.at or 0) > 1500 and not at or at and at > (x.a == 'FLOOR_STAND_REACT' and 0.08 or 0.92)
        if done then stop(ped, x, true) M.animBreaking[ped] = nil SetBlockingOfNonTemporaryEvents(ped, false) end
        if x.a or done then return end
    elseif alarmed then
        if a.breaks and w and w.breakout then want, forced = a.special, true end
    elseif not unfit(ped) and not M.brainGoing(ped) and not (M.talkNear and M.talkNear(ped))
        and (not IsPedInAnyVehicle(ped, true) or (PLAYS[a.idle or ''] or {}).inCar) and (not IsPedInGroup(ped) or (PLAYS[a.idle or ''] or {}).inCar) then
        if a.special and specialOn(s, ped, a, x) then want = a.special
        elseif idleOn(s, a) then want = a.idle end
        -- (one that is through with its special stays as that left it, till its idle is on again)
    end

    if want ~= x.a then
        local n = want and PLAYS[want]
        if x.a and not (n and n.follows) then
            -- (an alarmed one is already told what to do instead)
            stop(ped, x, not alarmed and not unfit(ped) and not M.brainGoing(ped) and not IsPedInGroup(ped))
            if w.firm and not alarmed and not IsPedInGroup(ped) then SetBlockingOfNonTemporaryEvents(ped, false) end
        end
        if not n then return end
        if x.a and n.follows then
            local old = PLAYS[x.a]
            if not begin(ped, x, n, d) then return end
            if old.frozen and not n.frozen then FreezeEntityPosition(ped, false) end
        elseif not begin(ped, x, n, d) then
            return
        end
        x.a = want
        if forced then x.broke, M.animBreaking[ped] = true, true end
        SetBlockingOfNonTemporaryEvents(ped, n.firm == true)
        Entity(ped).state:set('pdAnim', { a = want, broke = x.broke }, true)
    elseif x.a and not w.once and GetGameTimer() - (x.at or 0) > 1500 and not playing(ped, x, w) then
        begin(ped, x, w, d)
    end
    if not x.a then return end
    w = PLAYS[x.a]
    if x.a == 'FLOOR_STAND_REACT' and not x.broke and not x.called and IsEntityPlayingAnim(ped, x.dict, x.clip, 3)
        and GetEntityAnimCurrentTime(ped, x.dict, x.clip) > 0.9 then
        x.called = true
        M.phones(ped)
    end
    if a.holds then SetRagdollBlockingFlags(ped, BUMPS) end
    if x.a == a.idle and not w.inCar and not given(ped, TASK.look) then
        local who, dist = nearest(s, ped)
        if who and dist < 30.0 and (w.blind or M.pedSees(ped, who)) then TaskLookAtEntity(ped, who, 10000, LOOK, 4) end
    end
end

M.animBreaking = {}                 -- ped -> it is springing up at the alarm: not told to fight yet

-- ---- on every game: what they hold, and what is heard --------------------------------------------------------------

local held = {}                     -- ped -> { a, objects }
local knocking, knockedOut, talking = false, false, nil

local function letGo(ped, falls)
    local h = held[ped]
    held[ped] = nil
    for _, o in ipairs(h and h.objects or {}) do
        if DoesEntityExist(o) then
            DetachEntity(o, true, true)
            if falls and DoesEntityExist(ped) then
                ActivatePhysics(o)
                SetEntityAsNoLongerNeeded(o)
            else
                DeleteEntity(o)
            end
        end
    end
end

local function hold(ped, a, things)
    local objects = {}
    for _, t in ipairs(things) do if not model(t[1]) then return end end
    local p = GetEntityCoords(ped)
    for _, t in ipairs(things) do
        local o = CreateObject(t[1], p.x, p.y, p.z, false, false, false)
        SetEntityCollision(o, false, false)
        AttachEntityToEntity(o, ped, GetPedBoneIndex(ped, t[2]), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, true, true, false, false, 2, true)
        SetModelAsNoLongerNeeded(t[1])
        objects[#objects + 1] = o
    end
    held[ped] = { a = a, objects = objects }
end

--- Does it hold them now (some only for part of the act)?
local function holds(ped, name, things)
    local c = PLAYS[name].clip
    if not things.from and not things.upTo then return true end
    if not IsEntityPlayingAnim(ped, c[1], c[2], 3) then return false end
    local at = GetEntityAnimCurrentTime(ped, c[1], c[2])
    return at >= (things.from or 0.0) and at < (things.upTo or 2.0)
end

local STREAM = 'CUTSCENES_MPH_PRI_STA_IG2_SYNC_MASTERED_ONLY'
local KNOCK_SCENE = 'DLC_HEIST_SERIES_A_BIKERS_TRAILERPARK_SCENE'

CreateThread(function()
    while true do
        local s = M.state
        if s and (s.phase == 'running' or s.phase == 'starting') and M.mission then
            local seen, lady, knocks = {}, nil, false
            for i, d in ipairs(M.mission.peds) do
                local ped = d.anim and M.entity('peds', i - 1)
                if ped and DoesEntityExist(ped) then
                    seen[ped] = true
                    if not NetworkHasControlOfEntity(ped) then mem[ped], M.animBreaking[ped] = nil, nil end
                    local bag = Entity(ped).state.pdAnim
                    local name = bag and not IsPedDeadOrDying(ped, true) and bag.a or nil
                    local things = name and THINGS[name]
                    if held[ped] and held[ped].a ~= name then letGo(ped, (THINGS[held[ped].a] or {}).falls) end
                    if things then
                        local on = holds(ped, name, things)
                        if on and not held[ped] then hold(ped, name, things)
                        elseif not on and held[ped] then letGo(ped, false) end
                    end
                    if name == 'STATION_DRUNK_LADY_REACT' and IsEntityPlayingAnim(ped, STATION, 'drunk_talk', 3) then lady = ped end
                    if d.anim.idle == 'DOOR_KNOCK' then
                        if IsPedDeadOrDying(ped, true) then knockedOut = true elseif name == 'DOOR_KNOCK' then knocks = true end
                    end
                end
            end
            for ped in pairs(held) do if not seen[ped] then letGo(ped, false) end end
            if lady and not talking then
                if LoadStream(STREAM, '') then
                    PlayStreamFromPed(lady)
                    talking = lady
                end
            elseif talking and not lady then
                StopStream()
                talking = nil
            end
            if knocks and not knockedOut and not knocking then
                knocking = true
                StartAudioScene(KNOCK_SCENE)
            elseif knocking and (knockedOut or not knocks) then
                knocking = false
                StopAudioScene(KNOCK_SCENE)
            end
            Wait(150)
        else
            for ped in pairs(held) do letGo(ped, false) end
            if talking then StopStream() talking = nil end
            if knocking then StopAudioScene(KNOCK_SCENE) knocking = false end
            knockedOut = false
            if next(mem) then
                mem, M.animBreaking = {}, {}
                for _, o in ipairs(GetGamePool('CObject')) do
                    if Entity(o).state.pdAnimProp and NetworkHasControlOfEntity(o) then DeleteEntity(o) end
                end
            end
            Wait(1000)
        end
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for ped in pairs(held) do letGo(ped, false) end
end)

exports('devAnims', function()
    local out = {}
    for i, d in ipairs(M.mission and M.mission.peds or {}) do
        local ped = d.anim and M.entity('peds', i - 1)
        if ped and DoesEntityExist(ped) then
            local x, bag = mem[ped] or {}, Entity(ped).state.pdAnim
            local w = x.a and PLAYS[x.a]
            out[tostring(i - 1)] = { idle = d.anim.idle, special = d.anim.special, at = bag and bag.a, playing = w and playing(ped, x, w) and true or false,
                                     broke = x.broke, holds = held[ped] and #held[ped].objects or 0, mine = NetworkHasControlOfEntity(ped),
                                     unfit = unfit(ped), alarmed = Entity(ped).state.pdAggro or Entity(ped).state.pdTalked,
                                     going = M.brainGoing(ped), near = M.talkNear(ped) }
        end
    end
    return out
end)
