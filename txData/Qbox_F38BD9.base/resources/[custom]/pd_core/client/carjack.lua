-- Story mode's gunpoint jack (Joe, 2026-12-06: "in single player there is an animation where you open the door and
-- point a pistol at the driver"; 2026-12-07: "let the player pick the hijack style in the interaction menu").
--
-- In story mode the engine plays a custom jack when the player is armed (CTaskEnterVehicle's alternate jack clips,
-- only when no network game is in progress, TaskEnterVehicle.cpp): the player walks to the driver door, pulls it
-- open, points the gun at the driver, drags them out and gets in. In a network game the engine plays Online's jack
-- instead (the player pulls the driver out by hand, gun or not). This file plays story mode's from the game's own
-- clips (veh@jacking@1h for a pistol or one-handed SMG, veh@jacking@2h for anything held in two hands) when the
-- Interaction Menu's "Hijack Style" is Story Mode (the default; KVP here, exports.pd_core:hijackStyle()); GTA
-- Online leaves F to the engine.
--
-- How it lines up (measured, tools/fivem/snippets/jack_fit.lua, jack_consts.lua, jack_hand.lua):
--   * the driver's clip plays in a scene at the car's driver seat bone (seat_dside_f) with the car's rotation;
--   * the jacker's in a scene at the driver door's entry point (GET_ENTRY_POSITION_OF_DOOR) turned to face the car
--     (car heading - 90); the jacker starts exactly there and ends seated within 5-25 cm;
--   * each car takes the clip family (std, low, van) whose end puts the jacker's pelvis nearest where the driver
--     sits; a car none fits within FIT_MAX is left to the engine's own jack;
--   * the clips open the door themselves (the left hand pulls the handle at about phase 0.10-0.20): the door is
--     swung to follow that hand (SET_VEHICLE_DOOR_CONTROL), then closed with the layout's d_close_in once seated.
-- As the engine does: the stolen car is reported (CRIME_STEAL_CAR, PossiblyReportStolentVehicle; it is a star at
-- once only with police within 25 m or a cop's car, CCrime::ReportCrime, so that is when REPORT_CRIME, which
-- skips witnesses, is called: the witnesses who phone it in otherwise can't be reached from a script) and the jacking
-- speech runs as the door opens (audSpeechAudioEntity::TriggerJackingSpeech: the jacker's JACKING_CAR_MALE /
-- FEMALE and the driver's GENERIC_FRIGHTENED_HIGH, answered by JACKED_GENERIC); a random driver jacked by an armed
-- player runs (ForceFleeAfterJack, TaskExitVehicle.cpp), a cop fights.
--
-- Unarmed (Joe, 2026-12-07: "implement the jack styles without a gun from story and make them configurable"): story
-- mode's own unarmed jacks, one set per character (veh@jacking@0h@p_m_zero@ Michael, p_m_one@ Franklin, p_m_two@
-- Trevor), which the engine takes from the entry point's clip set map (CF_JackingAnims, by player index:
-- GetCustomPlayerJackingClipSet, GetAlternateClipInfoForPed). The Interaction Menu's "Unarmed Hijack" picks one of
-- them or GTA Online (the engine's own; exports.pd_core:unarmedJack()). These clips start with the door already
-- open (the engine's State_OpenDoor runs first): the layout's d_open_out plays at the entry point, the door
-- following it, then the jack in a scene at the entry point turned with the car (not -90: measured).
-- Where each set is used: not in the C++ or the scripts (the only truck reference in the C++ is
-- clipset@veh@truck@ds@enter_exit, in a be-jacked fix-up in TaskExitVehicle.cpp): the armed sets are the entry
-- points' jacking variations (CEntryAnimVariations::m_JackingAnims, conditional clip sets chosen by
-- CVehicleClipRequestHelper::ChooseVariationClipSetFromEntryIndex, TaskHelpers.cpp) and the characters' sets their
-- clip set maps, both in the game's vehiclelayouts.meta, which the source drop doesn't have. So the family (std,
-- low, van, truck) is chosen by fit here; truck fits semi and tall cabs (Phantom, Mixer, Towtruck, Packer).
--
-- Multiplayer: both scenes are networked synchronised scenes, so other players see it; this client takes network
-- control of the driver and the car first and leaves the jack to the engine if it can't. A driver who is a player
-- is always the engine's.

local KVP = 'pd_hijack_style'
local STYLES = { story = true, online = true }
local style = GetResourceKvpString(KVP)
if not STYLES[style] then style = 'story' end

exports('hijackStyle', function(set)
    if set ~= nil and STYLES[set] then
        style = set
        SetResourceKvp(KVP, set)
    end
    return style
end)

local UNARMED_KVP = 'pd_hijack_unarmed'
local UNARMED = { online = true, michael = true, franklin = true, trevor = true }
local unarmed = GetResourceKvpString(UNARMED_KVP)
if not UNARMED[unarmed] then unarmed = 'franklin' end

exports('unarmedJack', function(set)
    if set ~= nil and UNARMED[set] then
        unarmed = set
        SetResourceKvp(UNARMED_KVP, set)
    end
    return unarmed
end)

local INPUT_ENTER = 23
local CRIME_STEAL_CAR = 8
local DETECTION_RANGE = 25.0   -- CrimeInformation.psc's m_ImmediateDetectionRange default
local REACH = 6.0            -- metres from the driver door's entry point the player can press F from
local FIT_MAX = 0.5          -- the worst jacker end (metres from the seated driver) a clip family may have
local WALK_TIMEOUT = 5000

-- The jacker's pelvis at the clip's end, in the scene's space, and the clip names (jack_consts.lua). turn: the
-- jacker's scene against the car's heading (-90: facing the car, x towards its rear, y into it; 0: turned with
-- the car). opensDoor: the clip pulls the door open itself (the armed ones); else d_open_out plays first.
local function unarmedSet(dict, fins)
    return {
        dict = dict, turn = 0.0, opensDoor = false,
        std = { perp = 'std_perp_ds', victim = 'std_victim_ds', fin = fins[1] },
        low = { perp = 'low_perp_ds_a', victim = 'low_victim_ds_a', fin = fins[2] },
        van = { perp = 'van_perp_ds_a', victim = 'van_victim_ds_a', fin = fins[3] },
    }
end
local FAMILIES = {
    ['1h'] = {
        dict = 'veh@jacking@1h', turn = -90.0, opensDoor = true,
        std = { perp = 'std_perp_ds', victim = 'std_victim_ds', fin = vec3(-0.447, 0.844, -0.455) },
        low = { perp = 'low_perp_ds_a', victim = 'low_victim_ds_a', fin = vec3(-0.765, 0.986, -0.547) },
        van = { perp = 'van_perp_ds_a', victim = 'van_victim_ds_a', fin = vec3(-0.398, 1.246, -0.015) },
        truck = { perp = 'truck_perp_ds_a', victim = 'truck_victim_ds_a', fin = vec3(-0.334, 1.385, 0.968) },
    },
    ['2h'] = {
        dict = 'veh@jacking@2h', turn = -90.0, opensDoor = true,
        std = { perp = 'std_perp_ds_a', victim = 'std_victim_ds_a', fin = vec3(-0.450, 0.844, -0.455) },
        low = { perp = 'low_perp_ds_a', victim = 'low_victim_ds_a', fin = vec3(-0.736, 1.018, -0.551) },
        van = { perp = 'van_perp_ds_a', victim = 'van_victim_ds_a', fin = vec3(-0.398, 1.246, -0.015) },
        truck = { perp = 'truck_perp_ds_a', victim = 'truck_victim_ds_a', fin = vec3(-0.333, 1.385, 0.968) },
    },
    michael = unarmedSet('veh@jacking@0h@p_m_zero@',
        { vec3(0.846, 0.523, -0.452), vec3(0.986, 0.765, -0.551), vec3(1.246, 0.398, -0.014) }),
    franklin = unarmedSet('veh@jacking@0h@p_m_one@',
        { vec3(0.846, 0.525, -0.452), vec3(0.985, 0.765, -0.552), vec3(1.208, 0.504, -0.014) }),
    trevor = unarmedSet('veh@jacking@0h@p_m_two@',
        { vec3(0.844, 0.525, -0.452), vec3(0.985, 0.765, -0.552), vec3(1.246, 0.398, -0.014) }),
}
local FAMILY_ORDER = { 'std', 'low', 'van', 'truck' }
-- each layout's enter / exit clips (d_open_out, d_close_in)
local DOOR_DICT = { std = 'veh@std@ds@enter_exit', low = 'veh@low@front_ds@enter_exit', van = 'veh@van@ds@enter_exit',
    truck = 'veh@truck@ds@enter_exit' }

-- Synced scene playback flags (commands_task.sch)
local SS_DONT_INTERRUPT = 4
local SS_ABORT_ON_DEATH = 2048
local SS_OUT_OF_VEHICLE_AT_START = 65536

local GROUP_PISTOL = joaat('GROUP_PISTOL')
local ONE_HANDED = {
    [joaat('WEAPON_MICROSMG')] = true, [joaat('WEAPON_MACHINEPISTOL')] = true, [joaat('WEAPON_MINISMG')] = true,
}
local TWO_HANDED_GROUPS = {
    [joaat('GROUP_SMG')] = true, [joaat('GROUP_RIFLE')] = true, [joaat('GROUP_MG')] = true,
    [joaat('GROUP_SHOTGUN')] = true, [joaat('GROUP_SNIPER')] = true,
}
local LAW_TYPES = { [6] = true, [27] = true, [29] = true }

local busy = false
local current = nil   -- the jack under way, once it holds the car and driver: { veh, driver } (let go if we stop)
local killed = false  -- the player died since the jack began: pd_core respawns them at once, so the dead ped is easily missed
local last = nil   -- what the last jack did (dev export)

--- Which set this jack plays for what the player holds: '1h', '2h', a character's unarmed set, or nil (the engine's:
--- the GTA Online styles, melee, thrown and heavy weapons).
local function grip(ped)
    local w = GetSelectedPedWeapon(ped)
    if w == 0 or w == joaat('WEAPON_UNARMED') then
        return unarmed ~= 'online' and unarmed or nil
    end
    if style ~= 'story' then return nil end
    local g = GetWeapontypeGroup(w)
    if g == GROUP_PISTOL or ONE_HANDED[w] then return '1h' end
    if TWO_HANDED_GROUPS[g] then return '2h' end
    return nil
end

local function boneLocal(veh, name)
    local i = GetEntityBoneIndexByName(veh, name)
    if i == -1 then return nil end
    local w = GetWorldPositionOfEntityBone(veh, i)
    return GetOffsetFromEntityGivenWorldCoords(veh, w.x, w.y, w.z)
end

--- The family whose jacker end is nearest the seated driver's pelvis, and its error.
local function fit(veh, driver, set)
    local e = GetEntryPositionOfDoor(veh, 0)
    local eL = GetOffsetFromEntityGivenWorldCoords(veh, e.x, e.y, e.z)
    local pw = GetPedBoneCoords(driver, 11816, 0.0, 0.0, 0.0)
    local pelvis = GetOffsetFromEntityGivenWorldCoords(veh, pw.x, pw.y, pw.z)
    local best, bestErr
    for _, name in ipairs(FAMILY_ORDER) do
        local f = set[name] and set[name].fin
        if f then
            -- scene space to car space: a scene turned -90 degrees from the car has its x along the car's -y and its y
            -- along the car's +x; one turned with the car is the car's own
            local fin = set.turn == 0.0 and eL + f or eL + vec3(f.y, -f.x, f.z)
            local err = #(fin - pelvis)
            if not bestErr or err < bestErr then best, bestErr = name, err end
        end
    end
    return best, bestErr
end

--- Can a player drag this driver out? The engine's own rule (CTaskVehicleBase CanDisplacePed): not if he has
--- CPED_CONFIG_FLAG_DontDragMeOutCar (26, what SET_PED_CAN_BE_DRAGGED_OUT FALSE sets: GTA Online's taxi driver,
--- pd_taxi) or PlayersDontDragMeOutOfCar (398), unless he is injured. Without it F at a called cab's driver door
--- threw the driver out (Joe, 2026-12-10). The flags are the owner's; another player's machine reads the state bag
--- `noJack` the owner sets as well.
local function draggable(driver)
    if IsPedInjured(driver) then return true end
    return not (GetPedConfigFlag(driver, 26, true) or GetPedConfigFlag(driver, 398, true) or Entity(driver).state.noJack)
end

AddEventHandler('pd_core:client:localPlayerDied', function() killed = true end)
local function gone(ped) return killed or IsEntityDead(ped) end

--- How far a point is from a vehicle's body (its model's box).
local function bodyDistance(veh, pos)
    local min, max = GetModelDimensions(GetEntityModel(veh))
    local o = GetOffsetFromEntityGivenWorldCoords(veh, pos.x, pos.y, pos.z)
    local dx = math.max(min.x - o.x, 0.0, o.x - max.x)
    local dy = math.max(min.y - o.y, 0.0, o.y - max.y)
    local dz = math.max(min.z - o.z, 0.0, o.z - max.z)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

--- The car this jack would take: the nearest one with an NPC driver whose driver door the player is near and on
--- the driver's side of. nil when the engine should have F: also when a vehicle this jack isn't for (the player's
--- own parked car, a bike) is nearer, since F is meant for that one then.
local function target(ped)
    local pos = GetEntityCoords(ped)
    local best, bestDist
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        local d = #(GetEntityCoords(veh) - pos)
        if d < REACH + 4.0 and IsThisModelACar(GetEntityModel(veh)) then
            local driver = GetPedInVehicleSeat(veh, -1)
            if driver ~= 0 and not IsPedAPlayer(driver) and not IsEntityDead(driver) and draggable(driver)
                and not Entity(driver).state.pdBot and GetEntitySpeed(veh) < 1.5
                and GetVehicleDoorLockStatus(veh) <= 1 and GetEntryPositionOfDoor(veh, 0) ~= vec3(0, 0, 0) then
                local entry = GetEntryPositionOfDoor(veh, 0)
                local dd = #(entry - pos)
                local side = GetOffsetFromEntityGivenWorldCoords(veh, pos.x, pos.y, pos.z).x
                if dd < REACH and side < 0.0 and (not bestDist or dd < bestDist) then best, bestDist = veh, dd end
            end
        end
    end
    if not best then return nil end
    local reach = bodyDistance(best, pos)
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if veh ~= best and #(GetEntityCoords(veh) - pos) < REACH + 10.0 and not IsEntityDead(veh) then
            local driver = GetPedInVehicleSeat(veh, -1)
            if (driver == 0 or IsPedAPlayer(driver)) and bodyDistance(veh, pos) < reach then return nil end
        end
    end
    return best
end

-- Emergency vehicles (class 18) that aren't the law's.
local NOT_LAW = { [joaat('AMBULANCE')] = true, [joaat('FIRETRUK')] = true, [joaat('LGUARD')] = true, [joaat('BLAZER2')] = true }

--- CWanted::WorkOutPolicePresence: a live cop, or a police car, within the crime's immediate detection range.
local function policeNear(pos)
    for _, p in ipairs(GetGamePool('CPed')) do
        if LAW_TYPES[GetPedType(p)] and not IsEntityDead(p) and #(GetEntityCoords(p) - pos) < DETECTION_RANGE then
            return true
        end
    end
    for _, v in ipairs(GetGamePool('CVehicle')) do
        if GetVehicleClass(v) == 18 and not NOT_LAW[GetEntityModel(v)] and #(GetEntityCoords(v) - pos) < DETECTION_RANGE then return true end
    end
    return false
end

local function control(ent, ms)
    local t = GetGameTimer() + ms
    while not NetworkHasControlOfEntity(ent) and GetGameTimer() < t do
        NetworkRequestControlOfEntity(ent)
        Wait(0)
    end
    return NetworkHasControlOfEntity(ent)
end

local function loadDict(d)
    RequestAnimDict(d)
    local t = GetGameTimer() + 3000
    while not HasAnimDictLoaded(d) and GetGameTimer() < t do Wait(0) end
    return HasAnimDictLoaded(d)
end

local function engineJack(ped, veh)
    TaskEnterVehicle(ped, veh, 10000, -1, 2.0, 8, 0)   -- 8: ECF_JACK_ANYONE
end

--- audSpeechAudioEntity::TriggerJackingSpeech for a local player jacking a car's driver.
local function speech(ped, driver)
    local jackerLine = IsPedMale(driver) and 'JACKING_CAR_MALE' or 'JACKING_CAR_FEMALE'
    local r = math.random(4)
    local jackerSpeaks = r <= 2 or r == 3
    local otherSpeaks = r <= 2 or r == 4
    if IsAnySpeechPlaying(driver) then jackerSpeaks, otherSpeaks = true, false end
    CreateThread(function()
        if jackerSpeaks and otherSpeaks then
            if r == 1 then
                PlayPedAmbientSpeechNative(ped, jackerLine, 'SPEECH_PARAMS_FORCE')
                Wait(1200)
                PlayPedAmbientSpeechNative(driver, 'JACKED_GENERIC', 'SPEECH_PARAMS_FORCE')
            else
                PlayPedAmbientSpeechNative(driver, 'GENERIC_FRIGHTENED_HIGH', 'SPEECH_PARAMS_FORCE')
                Wait(1200)
                PlayPedAmbientSpeechNative(ped, jackerLine, 'SPEECH_PARAMS_FORCE')
            end
        elseif jackerSpeaks then
            PlayPedAmbientSpeechNative(ped, jackerLine, 'SPEECH_PARAMS_FORCE')
        else
            PlayPedAmbientSpeechNative(driver, 'GENERIC_FRIGHTENED_HIGH', 'SPEECH_PARAMS_FORCE')
        end
    end)
end

--- Swings the driver door so its handle follows the jacker's left hand around the hinge while the hand pulls it
--- (opening only), then opens it fully once the hand has let go. Returns the next ratio.
local function followHand(veh, ped, ratio, phase, hinge, sign, reach)
    if phase > 0.3 then
        return math.min(1.0, ratio + 0.05)
    end
    local handle = boneLocal(veh, 'handle_dside_f')
    if not hinge or not handle then
        return phase > 0.1 and math.min(1.0, (phase - 0.1) / 0.1) or ratio
    end
    local hw = GetPedBoneCoords(ped, 18905, 0.0, 0.0, 0.0)   -- SKEL_L_Hand
    local hand = GetOffsetFromEntityGivenWorldCoords(veh, hw.x, hw.y, hw.z)
    local dh = vec2(hand.x - hinge.x, hand.y - hinge.y)
    if math.abs(#dh - reach) > 0.35 then return ratio end
    local aHand = math.atan(dh.y, dh.x)
    local aHandle = math.atan(handle.y - hinge.y, handle.x - hinge.x)
    local delta = (aHand - aHandle + math.pi) % (2 * math.pi) - math.pi
    delta = delta * sign
    if delta > 0.0 then ratio = math.min(1.0, ratio + delta / 1.2 * 0.6) end
    return ratio
end

local function jack(ped, veh, g)
    busy, killed = true, false
    last = { started = GetGameTimer(), steps = {} }
    local function step(s) last.steps[#last.steps + 1] = ('%d %s'):format(GetGameTimer() - last.started, s) end
    local driver = GetPedInVehicleSeat(veh, -1)
    local set = FAMILIES[g]
    local fam, err = fit(veh, driver, set)
    last.family, last.err, last.grip = fam, err, g
    step(('fit %s %.2f'):format(tostring(fam), err or -1))
    if not fam or err > FIT_MAX or not loadDict(set.dict) or not loadDict(DOOR_DICT[fam]) then
        step('engine (fit)')
        engineJack(ped, veh)
        busy = false
        return
    end
    -- hold the car still while the player walks up
    if control(driver, 500) then TaskVehicleTempAction(driver, veh, 27, 3000) end

    local entry = GetEntryPositionOfDoor(veh, 0)
    local heading = GetEntityHeading(veh) - 90.0
    -- Run while far, walk the last 4 m (a run overshoots the spot by 2 m: the task ends there and the momentum
    -- carries on, and a run slows down slowly), go again if it stopped short, then turn to the clip's start
    -- heading (the walk task reaches the spot but doesn't turn on it).
    local t, gait, issued, turning = GetGameTimer() + WALK_TIMEOUT, nil, 0, nil
    while GetGameTimer() < t do
        local p = GetEntityCoords(ped)
        local dist = #(vec2(p.x, p.y) - vec2(entry.x, entry.y))
        local there = dist < 0.3
        local want = dist > 4.0 and 2.0 or 1.0
        if not there and (gait ~= want or (GetGameTimer() > issued + 300 and GetScriptTaskStatus(ped, 0x7D8F4411) == 7)) then   -- SCRIPT_TASK_GO_STRAIGHT_TO_COORD
            TaskGoStraightToCoord(ped, entry.x, entry.y, entry.z, want, WALK_TIMEOUT, heading, 0.05)
            gait, issued = want, GetGameTimer()
        end
        local dh = math.abs((GetEntityHeading(ped) - heading + 180.0) % 360.0 - 180.0)
        if there and (dh < 10.0 or (turning and GetGameTimer() > turning)) then break end
        if there and not turning then
            TaskAchieveHeading(ped, heading, 800)
            turning = GetGameTimer() + 800
        end
        Wait(0)
        SetPedCurrentWeaponVisible(ped, true, true, true, true)
        if gone(ped) or IsControlJustPressed(0, 32) or IsControlJustPressed(0, 33) then
            step('walk abandoned')
            if not killed then ClearPedTasks(ped) end
            busy = false
            return
        end
        -- the car pulled away or its driver changed: the engine's own jack (it chases a moving car)
        if IsEntityDead(driver) or GetPedInVehicleSeat(veh, -1) ~= driver or GetEntitySpeed(veh) > 2.0 then
            step('engine (car moved)')
            engineJack(ped, veh)
            busy = false
            return
        end
    end
    -- Something is in the way (a fence, a wall): the scene would put them at the door from wherever they stand. The
    -- engine's own jack finds a way round, or doesn't.
    local short = #(GetEntityCoords(ped).xy - entry.xy)
    if short > 0.6 then
        step(('engine (blocked, %.1f m short)'):format(short))
        engineJack(ped, veh)
        busy = false
        return
    end
    if not (control(driver, 1000) and control(veh, 1000)) then
        step('engine (control)')
        engineJack(ped, veh)
        busy = false
        return
    end
    if gone(ped) then busy = false return end
    step('scene')
    current = { veh = veh, driver = driver }
    SetEntityAsMissionEntity(driver, true, true)
    SetVehicleForwardSpeed(veh, 0.0)
    FreezeEntityPosition(veh, true)
    if LAW_TYPES[GetPedType(driver)] or policeNear(GetEntityCoords(ped)) then
        ReportCrime(PlayerId(), CRIME_STEAL_CAR, GetWantedLevelThreshold(1))
    end

    local rot = GetEntityRotation(veh, 2)
    local seat = GetWorldPositionOfEntityBone(veh, GetEntityBoneIndexByName(veh, 'seat_dside_f'))
    entry = GetEntryPositionOfDoor(veh, 0)
    local clips = set[fam]
    local ratio, spoke = 0.0, false
    if not set.opensDoor then
        -- the engine's State_OpenDoor before an unarmed jack: the layout's d_open_out at the entry point, facing the
        -- car; the handle is pulled over its middle (no Door tags reach a script), and the jacking speech starts
        local ds = NetworkCreateSynchronisedScene(entry.x, entry.y, entry.z, rot.x, rot.y, rot.z - 90.0, 2, true, false,
            1.0, 0.0, 1.0)
        NetworkAddPedToSynchronisedScene(ped, ds, DOOR_DICT[fam], 'd_open_out', 8.0, -8.0,
            SS_DONT_INTERRUPT | SS_ABORT_ON_DEATH, 0, 1000.0, 0)
        NetworkStartSynchronisedScene(ds)
        local localDs, tt = -1, GetGameTimer() + 3000
        while GetGameTimer() < tt do
            Wait(0)
            DisableControlAction(0, INPUT_ENTER, true)
            if localDs == -1 then localDs = NetworkGetLocalSceneFromNetworkId(ds) end
            local phase = localDs ~= -1 and IsSynchronizedSceneRunning(localDs) and GetSynchronizedScenePhase(localDs)
            if phase then
                ratio = math.max(ratio, math.min(1.0, (phase - 0.2) / 0.6))
                SetVehicleDoorControl(veh, 0, 1, ratio)
                if not spoke and ratio > 0.1 then
                    spoke = true
                    speech(ped, driver)
                end
                if phase >= 0.99 then break end
            end
            if gone(ped) then break end
        end
        step('door open')
    end
    if gone(ped) then                                  -- killed as the door opened: the driver stays where he is
        FreezeEntityPosition(veh, false)
        SetPedAsNoLongerNeeded(driver)
        current = nil
        busy = false
        return
    end
    local vs = NetworkCreateSynchronisedScene(seat.x, seat.y, seat.z, rot.x, rot.y, rot.z, 2, true, false, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(driver, vs, set.dict, clips.victim, 8.0, -8.0,
        SS_DONT_INTERRUPT | SS_ABORT_ON_DEATH | SS_OUT_OF_VEHICLE_AT_START, 0, 1000.0, 0)
    local ps = NetworkCreateSynchronisedScene(entry.x, entry.y, entry.z, rot.x, rot.y, rot.z + set.turn, 2, true, false,
        1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, ps, set.dict, clips.perp, 8.0, -8.0, SS_DONT_INTERRUPT | SS_ABORT_ON_DEATH, 0, 1000.0, 0)
    NetworkStartSynchronisedScene(vs)
    NetworkStartSynchronisedScene(ps)

    local hinge = boneLocal(veh, 'door_dside_f')
    local handle0 = boneLocal(veh, 'handle_dside_f')
    local sign, reach = 1.0, 0.0
    if hinge and handle0 then
        -- which way round the hinge opens the door: the way that takes the handle out from the car's side
        local a = math.atan(handle0.y - hinge.y, handle0.x - hinge.x)
        local r = #vec2(handle0.x - hinge.x, handle0.y - hinge.y)
        local outPlus = hinge.x + r * math.cos(a + 0.1)
        sign = outPlus < handle0.x and 1.0 or -1.0
        reach = r
    end
    local victimDone = false
    local localPs, localVs = -1, -1
    t = GetGameTimer() + 12000
    while GetGameTimer() < t do
        Wait(0)
        if localPs == -1 then localPs = NetworkGetLocalSceneFromNetworkId(ps) end
        if localVs == -1 then localVs = NetworkGetLocalSceneFromNetworkId(vs) end
        SetPedCurrentWeaponVisible(ped, true, true, true, true)
        DisableControlAction(0, INPUT_ENTER, true)
        if gone(ped) then step('player died') break end
        local phase = localPs ~= -1 and IsSynchronizedSceneRunning(localPs) and GetSynchronizedScenePhase(localPs) or nil
        if phase then
            if set.opensDoor then
                ratio = followHand(veh, ped, ratio, phase, hinge, sign, reach)
            else
                ratio = math.min(1.0, ratio + 0.05)
            end
            SetVehicleDoorControl(veh, 0, 1, ratio)
            if not spoke and ratio > 0.1 then
                spoke = true
                speech(ped, driver)
            end
            if phase >= 0.99 then step('seated') break end
        elseif localPs ~= -1 then
            step('scene gone')
            break
        end
        if not victimDone and localVs ~= -1 and (IsEntityDead(driver) or not IsSynchronizedSceneRunning(localVs)
            or GetSynchronizedScenePhase(localVs) >= 0.99) then
            victimDone = true
            step('victim out')
            NetworkStopSynchronisedScene(vs)
            ClearPedTasks(driver)
            if not IsEntityDead(driver) then
                if LAW_TYPES[GetPedType(driver)] then
                    TaskCombatPed(driver, ped, 0, 16)
                else
                    TaskSmartFleePed(driver, ped, 100.0, -1, false, false)
                end
            end
            SetPedKeepTask(driver, true)
            SetPedAsNoLongerNeeded(driver)
        end
    end
    FreezeEntityPosition(veh, false)
    if not victimDone then
        NetworkStopSynchronisedScene(vs)
        ClearPedTasks(driver)
        TaskSmartFleePed(driver, ped, 100.0, -1, false, false)
        SetPedAsNoLongerNeeded(driver)
    end
    NetworkStopSynchronisedScene(ps)
    current = nil
    if gone(ped) or #(GetEntityCoords(ped) - GetEntityCoords(veh)) > 6.0 then busy = false return end
    -- seated: into the car for real, then pull the door shut (the layout's d_close_in, the door following it)
    if GetPedInVehicleSeat(veh, -1) == 0 or GetPedInVehicleSeat(veh, -1) == ped then
        SetPedIntoVehicle(ped, veh, -1)
        local cd = DOOR_DICT[fam]
        if loadDict(cd) then
            TaskPlayAnim(ped, cd, 'd_close_in', 8.0, -8.0, -1, 48, 0.0, false, false, false)
            local dur = GetAnimDuration(cd, 'd_close_in') * 1000
            local t0 = GetGameTimer()
            while GetGameTimer() - t0 < dur do
                local p = (GetGameTimer() - t0) / dur
                -- the arm reaches out over the first third and pulls the door in over the rest
                if p > 0.3 then SetVehicleDoorControl(veh, 0, 1, math.max(0.0, ratio * (1.0 - (p - 0.3) / 0.6))) end
                Wait(0)
            end
        end
        SetVehicleDoorShut(veh, 0, false)
        step('in')
    else
        step('seat taken')
    end
    last.ended = GetGameTimer()
    busy = false
end

CreateThread(function()
    while true do
        local sleep = 250
        local ped = PlayerPedId()
        if not busy and not IsPedInAnyVehicle(ped, true) and not IsEntityDead(ped)
            and not IsPedRagdoll(ped) and not LocalPlayer.state.invBusy then
            local g = grip(ped)
            local veh = g and target(ped)
            if veh then
                -- F is ours while a car this jack would take is at hand: check every frame for the next 250 ms
                local t = GetGameTimer() + 250
                while GetGameTimer() < t do
                    DisableControlAction(0, INPUT_ENTER, true)
                    if IsDisabledControlJustPressed(0, INPUT_ENTER) then
                        jack(ped, veh, g)
                        break
                    end
                    Wait(0)
                end
                sleep = 0
            end
        end
        Wait(sleep)
    end
end)

-- Stopped in the middle of one: the car moves again and the driver is the game's.
AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() or not current then return end
    if DoesEntityExist(current.veh) then FreezeEntityPosition(current.veh, false) end
    if DoesEntityExist(current.driver) then SetPedAsNoLongerNeeded(current.driver) end
end)

-- Dev hooks (devexec): the last jack's steps, and a jack on a given car as if F had been pressed.
exports('devCarjack', function() return last end)
exports('devJack', function(veh)
    local ped = PlayerPedId()
    local g = grip(ped)
    if not g or busy then return false end
    CreateThread(function() jack(ped, veh, g) end)
    return true
end)
