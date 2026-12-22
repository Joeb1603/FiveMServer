-- The apartment bed and shower, from data/activities.json (`bed`, `shower`: recorded from their property table
-- and ob_mp_bed_*.sc / ob_mp_shower_med.sc), one player each through the server's activity locks:
--   * the bed (ob_mp_bed_low / _med / _high.sc): in a side's box, alone in it, their SA_BED_IN; E walks to the
--     animation's start and gets in (their networked scenes: get in, the sleeping loop); their stop key
--     (INPUT_SCRIPT_RUP: right mouse on a keyboard) gets out. The low and medium studios have one side and
--     `mp_bedmid`; the high-end beds a left and a right side, each with four variations of its animations (theirs
--     picks another than a player already in that bed). A helmet or mask comes off for it and goes back on after;
--   * the shower (ob_mp_shower_med.sc): at the shower, alone in the bathroom, their SA_SHWR_IN (SA_SHWR_IN2 after
--     their two minutes a game day); E plays their sequence with their cameras: undress (clothes off at their
--     phase), the water and steam effects and their sounds, the idles in turn until their stop key or the two
--     minutes run out, then out, dressed again (at their phase) and stood at their exit spot, blood washed off.
--     The shower door plays its own animation. The scene is local, as theirs.

local C = { CONTEXT = 51, SCRIPT_RUP = 222, LOOK_LR = 1, LOOK_UD = 2, PAUSE = 199 }
local NORMAL_BLEND_IN, SLOW_BLEND_IN, REALLY_SLOW_BLEND_IN, INSTANT_BLEND_IN = 8.0, 4.0, 2.0, 1000.0
local NORMAL_BLEND_OUT, REALLY_SLOW_BLEND_OUT = -8.0, -2.0
local BED_FLAGS = 1 | 4 | 256                       -- USE_PHYSICS | DONT_INTERRUPT | EXPAND_PED_CAPSULE_FROM_SKELETON
local TASK_GO_STRAIGHT = 0x7d8f4411
local SHOWER_MAX = 1000 * 60 * 2                    -- iMaxShower
local SHOWER_DOORS = { 'p_mp_showerdoor_s', 'apa_p_mp_h_showerdoor_s' }

local S = { stage = 'idle' }                        -- idle | bed | shower
local cur                                           -- { key, entry }

local function v3(v) return vector3((v and v.x) or 0.0, (v and v.y) or 0.0, (v and v.z) or 0.0) end
local function entryFor(state)
    local raw = LoadResourceFile(GetCurrentResourceName(), 'data/activities.json')
    S.data = S.data or (raw and json.decode(raw)) or { properties = {} }
    local props = S.data.properties
    return props[('%d:%d'):format(state.property, state.variation or 0)] or props[tostring(state.property)]
end

local function help(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local function loadDict(dict)
    RequestAnimDict(dict)
    local t = GetGameTimer() + 5000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(0) end
    return HasAnimDictLoaded(dict)
end

local function inBox(ped, a, b, width)
    a, b = v3(a), v3(b)
    return IsEntityInAngledArea(ped, a.x, a.y, a.z, b.x, b.y, b.z, (width or 1.0) + 0.0, false, true, 0)
end

--- IS_PLAYER_ALONE_IN_AREA: no other living ped in the box.
local function aloneIn(a, b, width)
    local me = PlayerPedId()
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= me and not IsPedInjured(ped) and inBox(ped, a, b, width) then return false end
    end
    return true
end

local function frameOff()
    HideHudAndRadarThisFrame()
    DisableAllControlActions(0)
    DisableAllControlActions(2)
    for _, c in ipairs({ C.LOOK_LR, C.LOOK_UD }) do EnableControlAction(0, c, true) end
    EnableControlAction(2, C.SCRIPT_RUP, true)
    EnableControlAction(2, C.PAUSE, true)
    if Prop.phoneOff then Prop.phoneOff() end    -- DISABLE_CELLPHONE_THIS_FRAME_ONLY
end

local function netScene(pos, rot, hold, looped)
    local p, r = v3(pos), v3(rot)
    return NetworkCreateSynchronisedScene(p.x, p.y, p.z, r.x, r.y, r.z, 2, hold, looped, 1.0, 0.0, 1.0)
end

local function scenePhase(net)
    local id = net and NetworkGetLocalSceneFromNetworkId(net) or -1
    if id ~= -1 and IsSynchronizedSceneRunning(id) then return GetSynchronizedScenePhase(id) end
    return nil
end

local function release(name)
    TriggerServerEvent('pd_property:server:actRelease', name)
end

-- ---- the bed -----------------------------------------------------------------------------------------

local function bedAnims(side)
    local s = side.right and 'r' or 'l'
    return ('f_getin_%s_bighouse'):format(s), ('f_sleep_%s_loop_bighouse'):format(s), ('f_getout_%s_bighouse'):format(s)
end

local function runBed(i, side)
    local lock = 'bed:' .. i
    if not lib.callback.await('pd_property:actRequest', false, lock) then return end
    S.stage = 'bed'
    local ped, visit = PlayerPedId(), Prop.me.visit
    local function over() return Prop.me.visit ~= visit or Prop.me.stage ~= 'inside' or IsEntityDead(ped) end
    local dict = side.dicts[math.random(1, #side.dicts)]
    local enter, idle, exit = bedAnims(side)
    if not loadDict(dict) or over() then S.stage = 'idle' release(lock) return end
    -- their eStoredMask / helmet: off for the bed, back on afterwards
    local mask = { GetPedDrawableVariation(ped, 1), GetPedTextureVariation(ped, 1) }
    local hat = { GetPedPropIndex(ped, 0), GetPedPropTextureIndex(ped, 0) }
    SetCurrentPedWeapon(ped, GetHashKey('WEAPON_UNARMED'), true)
    local p, r = v3(side.scene), v3(side.rot)
    local start = GetAnimInitialOffsetPosition(dict, enter, p.x, p.y, p.z, r.x, r.y, r.z, 0.0, 2)
    local rot = GetAnimInitialOffsetRotation(dict, enter, p.x, p.y, p.z, r.x, r.y, r.z, 0.0, 2)
    TaskGoStraightToCoord(ped, start.x, start.y, start.z, 1.0, 5000, rot.z, 0.05)
    Wait(100)
    while not over() and (GetScriptTaskStatus(ped, TASK_GO_STRAIGHT) == 1 or GetScriptTaskStatus(ped, TASK_GO_STRAIGHT) == 0) do
        frameOff()
        Wait(0)
    end
    if over() then
        if not IsEntityDead(ped) then ClearPedTasksImmediately(ped) end
        RemoveAnimDict(dict)
        S.stage = 'idle'
        release(lock)
        return
    end
    SetPedComponentVariation(ped, 1, 0, 0, 0)
    local scene = netScene(side.scene, side.rot, false, false)
    NetworkAddPedToSynchronisedScene(ped, scene, dict, enter, SLOW_BLEND_IN, REALLY_SLOW_BLEND_OUT, BED_FLAGS, 0, 1000.0, 0)
    NetworkStartSynchronisedScene(scene)
    -- TS_CHECK_ENTRY_ANIM / TS_RUN_IDLE_ANIM: the sleeping loop once the getting in is 90% through
    local t = GetGameTimer() + 1500
    while not scenePhase(scene) and GetGameTimer() < t and not over() do frameOff() Wait(0) end
    while (scenePhase(scene) or 1.0) <= 0.9 and not over() do frameOff() Wait(0) end
    if not over() then
        scene = netScene(side.scene, side.rot, false, true)
        NetworkAddPedToSynchronisedScene(ped, scene, dict, idle, NORMAL_BLEND_IN, REALLY_SLOW_BLEND_OUT, BED_FLAGS, 0, 1000.0, 0)
        NetworkStartSynchronisedScene(scene)
    end
    -- TS_WAIT_FOR_INPUT
    while S.stage == 'bed' do
        if over() then ClearHelp(true) break end      -- thrown out, or dead
        frameOff()
        if not IsPauseMenuActive() then help('SA_BED_OUT') end
        if not IsPauseMenuActive() and IsControlJustPressed(2, C.SCRIPT_RUP) then
            ClearHelp(true)
            scene = netScene(side.scene, side.rot, false, false)
            NetworkAddPedToSynchronisedScene(ped, scene, dict, exit, REALLY_SLOW_BLEND_IN, REALLY_SLOW_BLEND_OUT, BED_FLAGS, 0, 1000.0, 0)
            NetworkStartSynchronisedScene(scene)
            Wait(200)
            while scenePhase(scene) and not over() do frameOff() Wait(0) end      -- TS_RESET: until the scene ends
            break
        end
        Wait(0)
    end
    if over() and not IsEntityDead(ped) then ClearPedTasksImmediately(ped) end
    SetPedComponentVariation(ped, 1, mask[1], mask[2], 0)
    if hat[1] >= 0 and GetPedPropIndex(ped, 0) < 0 then SetPedPropIndex(ped, 0, hat[1], hat[2], true) end
    RemoveAnimDict(dict)
    S.stage = 'idle'
    release(lock)
end

-- ---- the shower --------------------------------------------------------------------------------------

local function showerAnims(female)
    if female then
        return 'mp_safehouseshower@female@', {
            enter = 'shower_undress_&_turn_on_water', toIdle = 'shower_enter_into_idle',
            idles = { 'shower_idle_a', 'shower_idle_b', 'shower_idle_b', 'shower_idle_a' }, exit = 'shower_Exit_To_Idle',
            doorIn = 'shower_undress_&_turn_on_water_door', doorOut = 'shower_Exit_To_Idle_Door',
        }, { naked = 0.5, dressed = 0.5, ptfxOn = 0.384, ptfxOff = 0.166, water = 0.129, door = 0.76 }
    end
    return 'mp_safehouseshower@male@', {
        enter = 'male_shower_undress_&_turn_on_water', toIdle = 'male_shower_enter_into_idle',
        idles = { 'male_shower_idle_a', 'male_shower_idle_b', 'male_shower_idle_c', 'male_shower_idle_d' },
        exit = 'Male_Shower_Exit_To_Idle',
        doorIn = 'male_shower_undress_&_turn_on_water_door', doorOut = 'Male_Shower_Exit_To_Idle_Door',
    }, { naked = 0.5, dressed = 0.55, ptfxOn = 0.833, ptfxOff = 0.25, water = 0.176, door = 0.8 }
end

--- STRIP_PLAYER / DRESS_PLAYER: their underwear, the look kept to put back.
local function strip(ped)
    local saved = { comps = {}, props = {} }
    for c = 0, 11 do saved.comps[c] = { GetPedDrawableVariation(ped, c), GetPedTextureVariation(ped, c), GetPedPaletteVariation(ped, c) } end
    for _, p in ipairs({ 0, 1, 2, 6, 7 }) do saved.props[p] = { GetPedPropIndex(ped, p), GetPedPropTextureIndex(ped, p) } end
    local male = GetEntityModel(ped) == GetHashKey('mp_m_freemode_01')
    SetPedComponentVariation(ped, 11, 15, 0, 0)                     -- PED_COMP_JBIB
    if GetPedDrawableVariation(ped, 3) ~= 15 then SetPedComponentVariation(ped, 3, 15, 0, 0) end
    SetPedComponentVariation(ped, 8, 15, 0, 0)                      -- PED_COMP_SPECIAL
    SetPedComponentVariation(ped, 9, 0, 0, 0)                       -- PED_COMP_SPECIAL2
    SetPedComponentVariation(ped, 7, 0, 0, 0)                       -- PED_COMP_TEETH
    SetPedComponentVariation(ped, 5, 0, 0, 0)                       -- PED_COMP_HAND
    SetPedComponentVariation(ped, 1, 0, 0, 0)                       -- PED_COMP_BERD
    SetPedComponentVariation(ped, 10, 0, 0, 0)                      -- PED_COMP_DECL
    if GetPedDrawableVariation(ped, 6) ~= 5 then SetPedComponentVariation(ped, 6, 5, 0, 0) end
    ClearAllPedProps(ped)
    local legs = male and 14 or 15
    if GetPedDrawableVariation(ped, 4) ~= legs then SetPedComponentVariation(ped, 4, legs, 0, 0) end
    return saved
end

local function dress(ped, saved)
    if not saved then return end
    for c, v in pairs(saved.comps) do SetPedComponentVariation(ped, c, v[1], v[2], v[3]) end
    for p, v in pairs(saved.props) do
        if v[1] >= 0 then SetPedPropIndex(ped, p, v[1], v[2], true) else ClearPedProp(ped, p) end
    end
end

local function cam(pos, rot, fov)
    local p, r = v3(pos), v3(rot)
    SetCamParams(S.cam, p.x, p.y, p.z, r.x, r.y, r.z, fov + 0.0, 0, 1, 1, 2)
end

local function dayKey()
    return GetClockYear() * 10000 + GetClockMonth() * 100 + GetClockDayOfMonth()
end

local function showerDoor(sh)
    local t = v3(sh.vtriggervec)
    for _, model in ipairs(SHOWER_DOORS) do
        local obj = GetClosestObjectOfType(t.x, t.y, t.z, 2.0, GetHashKey(model), false, false, false)
        if obj ~= 0 then return obj end
    end
    return 0
end

local function runShower(sh)
    if not lib.callback.await('pd_property:actRequest', false, 'shower') then return end
    S.stage = 'shower'
    local ped, visit = PlayerPedId(), Prop.me.visit
    local function over() return Prop.me.visit ~= visit or Prop.me.stage ~= 'inside' or IsEntityDead(ped) end
    local female = GetEntityModel(ped) == GetHashKey('mp_f_freemode_01')
    local dict, a, phase = showerAnims(female)
    -- Their fNonNakedPhase is 0.5 / 0.55 (0.89 in the stilt houses): the player was dressed and put outside
    -- the shower before its door opened at 0.76 / 0.8 (feedback 2026-11-17: "the shower door opens too late").
    -- Ours: their stilt house value everywhere, after the door has opened.
    phase.dressed = 0.89
    if not loadDict(dict) or over() then S.stage = 'idle' release('shower') return end
    RequestAmbientAudioBank('dlc_EXEC1/MP_APARTMENT_SHOWER_01', false, -1)
    -- HAS_SHOWER_PTFX_ASSET_LOADED: their REQUEST_PTFX_ASSET is the script's own asset, scr_mp_house (the
    -- SCRIPTFX data file); ent_amb_shower isn't in core.
    RequestNamedPtfxAsset('scr_mp_house')
    local tl = GetGameTimer() + 5000
    while not HasNamedPtfxAssetLoaded('scr_mp_house') and GetGameTimer() < tl do Wait(0) end
    if over() then S.stage = 'idle' release('shower') return end
    SetCurrentPedWeapon(ped, GetHashKey('WEAPON_UNARMED'), true)
    local door = showerDoor(sh)
    if door ~= 0 then FreezeEntityPosition(door, true) end
    local scenePos, sceneRot = v3(sh.vscenevec), v3(sh.vscenerot)
    local idlePos, idleRot = scenePos, sceneRot
    if sh.stiltScene then idlePos, idleRot = v3(sh.stiltScene.pos), v3(sh.stiltScene.rot) end
    local function localScene(pos, rot)
        return CreateSynchronizedScene(pos.x, pos.y, pos.z, rot.x, rot.y, rot.z, 2)
    end
    S.cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    SetCamActive(S.cam, true)
    RenderScriptCams(true, false, 0, true, false)
    cam(sh.vlookcamvec, sh.vlookcamrot, 40.0)
    ShakeCam(S.cam, 'HAND_SHAKE', 0.3)              -- once, as they do when the camera is made
    local scene = localScene(scenePos, sceneRot)
    TaskSynchronizedScene(ped, scene, dict, a.enter, INSTANT_BLEND_IN, NORMAL_BLEND_OUT, 1, 0, INSTANT_BLEND_IN, 4)
    if door ~= 0 then PlaySynchronizedEntityAnim(door, scene, a.doorIn, dict, REALLY_SLOW_BLEND_IN, NORMAL_BLEND_OUT, 1, 1000.0) end
    local soundId = GetSoundId()
    local saved, outfit, water, steam
    local function startPtfx()                      -- START_SHOWER_PTFX
        if water then return end
        UseParticleFxAsset('scr_mp_house')
        local h, hr = v3(sh.vshowerheadvec), v3(sh.vshowerheadrot)
        water = StartParticleFxLoopedAtCoord('ent_amb_shower', h.x, h.y, h.z, hr.x, hr.y, hr.z, 1.0, false, false, false, true)
        UseParticleFxAsset('scr_mp_house')
        local s, sr = v3(sh.vsteamvec), v3(sh.vsteamrot)
        steam = StartParticleFxLoopedAtCoord('ent_amb_shower_steam', s.x, s.y, s.z, sr.x, sr.y, sr.z, 1.0, false, false, false, true)
        S.ptfx = { water, steam }
        PlaySoundFromEntity(soundId, sh.plastic and 'GTAO_MP_APARTMENT_SHOWER_PLASTIC_MASTER' or 'MP_APARTMENT_SHOWER_MASTER', ped, 0, false, 0)
    end
    -- TS_RUN_IDLE_ANIM, SHOW_HEAD (2 s), START_SHOWER (1.5 s)
    PlaySoundFromEntity(-1, 'MP_APARTMENT_SHOWER_GET_UNDRESSED_MASTER', ped, 0, false, 0)
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < 2000 and not over() do frameOff() Wait(0) end
    if not over() then
        if not sh.stiltScene then startPtfx() end
        saved = strip(ped)
        ClearPedBloodDamage(ped)
    end
    t0 = GetGameTimer()
    while GetGameTimer() - t0 < 1500 and not over() do frameOff() Wait(0) end
    if not over() then
        cam(sh.vabovecamvec, sh.vabovecamrot, 32.0)
        if sh.stiltScene then startPtfx() end
        scene = localScene(idlePos, idleRot)
        TaskSynchronizedScene(ped, scene, dict, a.toIdle, INSTANT_BLEND_IN, NORMAL_BLEND_OUT, 1, 0, INSTANT_BLEND_IN, 0)
        if sh.stiltScene and female then SetSynchronizedScenePhase(scene, 0.3) end
        ForcePedAiAndAnimationUpdate(ped, false, false)
    end
    -- TS_WAIT_FOR_INPUT: idles in turn until their stop key or their two minutes a game day
    if S.day ~= dayKey() then S.day, S.showered = dayKey(), 0 end
    local started = GetGameTimer()
    local nextIdle = 0
    while true do
        if over() then break end                       -- thrown out, or dead
        frameOff()
        if not IsPauseMenuActive() then help('SA_SHWR_OUT') end
        if not IsSynchronizedSceneRunning(scene) or GetSynchronizedScenePhase(scene) > 0.99 then
            scene = localScene(idlePos, idleRot)
            TaskSynchronizedScene(ped, scene, dict, a.idles[(nextIdle % 4) + 1], NORMAL_BLEND_IN, NORMAL_BLEND_OUT, 1, 0, NORMAL_BLEND_IN, 0)
            nextIdle = (nextIdle + 1) % 5
        end
        local quit = S.showered + (GetGameTimer() - started) > SHOWER_MAX
        if quit or (not IsPauseMenuActive() and IsControlJustPressed(2, C.SCRIPT_RUP)) then break end
        Wait(0)
    end
    ClearHelp(true)
    S.showered = S.showered + (GetGameTimer() - started)
    -- TS_RUN_EXIT_SHOWER_ANIM / TS_CHECK_EXIT_SHOWER_ANIM
    local exitPos, exitRot = scenePos, sceneRot
    if sh.stiltExit then exitPos, exitRot = v3(sh.stiltExit.pos), v3(sh.stiltExit.rot) end
    local out = over()                                 -- then no exit scene, only the tidying up
    if not out then
        scene = localScene(exitPos, exitRot)
        TaskSynchronizedScene(ped, scene, dict, a.exit, INSTANT_BLEND_IN, NORMAL_BLEND_OUT, 1, 0, INSTANT_BLEND_IN, 0)
    end
    if door ~= 0 and not out then
        local doorScene = sh.stiltExit and localScene(scenePos, sceneRot) or scene
        PlaySynchronizedEntityAnim(door, doorScene, a.doorOut, dict, INSTANT_BLEND_IN, NORMAL_BLEND_OUT, 1, 1000.0)
    end
    if not out then
        ForcePedAiAndAnimationUpdate(ped, false, false)
        cam(sh.vturnoffcamvec, sh.vturnoffcamrot, 48.0)
    end
    -- TS_CHECK_EXIT_SHOWER_ANIM: runs until the exit scene ends, the door's part of it too after the player was
    -- dressed and put outside the shower.
    local doorSound, dressed, ptfxOff = false, false, false
    while not over() and IsSynchronizedSceneRunning(scene) and GetSynchronizedScenePhase(scene) < 0.99 do
        frameOff()
        local ph = GetSynchronizedScenePhase(scene)
        if ph >= phase.water then StopSound(soundId) end
        if not doorSound and ph >= phase.door then
            PlaySoundFromEntity(-1, 'MP_APARTMENT_SHOWER_DOOR_OPEN_MASTER', ped, 0, false, 0)
            doorSound = true
        end
        if not ptfxOff and ph > phase.ptfxOff then
            if water then StopParticleFxLooped(water, false) end
            if steam then StopParticleFxLooped(steam, false) end
            ptfxOff = true
        end
        if dressed then -- luacheck: ignore 542
        elseif ph > phase.dressed then
            dress(ped, saved)
            outfit, saved = saved, nil
            ClearPedTasks(ped)
            local e = v3(sh.vexitshowerpos)
            SetEntityCoords(ped, e.x, e.y, e.z, false, false, false, false)
            SetEntityHeading(ped, (sh.fexitshowerheading or 0.0) + 0.0)
            PlaySoundFromEntity(-1, 'MP_APARTMENT_SHOWER_GET_DRESSED_MASTER', ped, 0, false, 0)
            dressed = true
        elseif ph > 0.6 and sh.stiltScene then
            cam(sh.vexitframecamvec, sh.vexitframecamrot, 50.0)
        end
        Wait(0)
    end
    -- Then, where the base has one, their exit camera on the dressed player: dressed again every frame for
    -- 1 s, the camera cut at 1 s, the end at 1.5 s (bases without one end at once).
    if sh.exitTimerCam and not over() then
        t0 = GetGameTimer()
        while GetGameTimer() - t0 < 1000 do frameOff() dress(ped, outfit or saved) Wait(0) end
        cam(sh.exitTimerCam.pos, sh.exitTimerCam.rot, 50.0)
        while GetGameTimer() - t0 < 1500 do frameOff() Wait(0) end
    end
    if water then StopParticleFxLooped(water, false) end
    if steam then StopParticleFxLooped(steam, false) end
    StopSound(soundId)
    ReleaseSoundId(soundId)
    dress(ped, saved)
    -- CLEANUP_SHOWER_VARIABLES_AFTER_SHOWER: back to the game camera blending in over 1 m (catch-up).
    if over() then
        if not IsEntityDead(ped) then ClearPedTasksImmediately(ped) end
        RenderScriptCams(false, false, 0, true, false)
    else
        ClearPedTasks(ped)
        StopRenderingScriptCamsUsingCatchUp(false, 1.0, 3, 0)
    end
    local oldCam = S.cam
    S.cam = nil
    SetTimeout(3000, function() if DoesCamExist(oldCam) then DestroyCam(oldCam, false) end end)
    ReleaseAmbientAudioBank()
    RemoveAnimDict(dict)
    S.stage = 'idle'
    release('shower')
end

-- ---- the loop ----------------------------------------------------------------------------------------

local function free()
    return not Prop.activityRunning and not Prop.tvBusy and not Prop.radioBusy and not IsPauseMenuActive()
        and not IsPedInAnyVehicle(PlayerPedId(), false) and not IsPedRunning(PlayerPedId())
end

CreateThread(function()
    while true do
        local sleep = 300
        local state = LocalPlayer.state.pdProperty
        local inside = state and state.part == 'house' and Prop.me.stage == 'inside'
        if inside then
            local variation = state.variation or 0
            if not cur or cur.key ~= state.key or cur.variation ~= variation then
                cur = { key = state.key, variation = variation, entry = entryFor(state) }
            end
        else
            cur = nil
        end
        Prop.restBusy = S.stage ~= 'idle'
        if cur and cur.entry and S.stage == 'idle' and free() then
            local ped = PlayerPedId()
            sleep = 100
            for i, side in ipairs((cur.entry.bed or {}).sides or {}) do
                if inBox(ped, side.a, side.b, side.width) and aloneIn(side.a, side.b, side.width) then
                    sleep = 0
                    help('SA_BED_IN')
                    if IsControlJustPressed(0, C.CONTEXT) then
                        local idx, sd = i, side
                        CreateThread(function() Prop.run(runBed, idx, sd) S.stage = 'idle' end)
                    end
                    break
                end
            end
            -- the wardrobe (wardrobe_mp.sc): their WARD_TRIG at its spot; pd_clothing runs the menu
            local w = cur.entry.wardrobe
            if sleep ~= 0 and w and w.pos and GetResourceState('pd_clothing') == 'started' then
                local wp = v3(w.pos)
                local pc = GetEntityCoords(ped)
                -- Their spot is on the floor; the ped's position is its root, about a metre up.
                if #(pc.xy - wp.xy) < 1.2 and math.abs(pc.z - wp.z) < 2.0 then
                    sleep = 0
                    BeginTextCommandDisplayHelp('WARD_TRIG')            -- "Press ~a~ to change clothes."
                    AddTextComponentSubstringPlayerName('~INPUT_CONTEXT~')
                    EndTextCommandDisplayHelp(0, false, false, -1)
                    if IsControlJustPressed(0, C.CONTEXT) then
                        exports.pd_clothing:openWardrobe(wp.x, wp.y, pc.z + 0.0, (w.heading or 0.0) + 0.0)  -- stood at the root height it has here
                    end
                end
            end
            local sh = cur.entry.shower
            if sleep ~= 0 and sh and sh.vtriggervec and sh.vareaavec then
                -- Their IS_TRIGGER_AREA_OK(vTriggerVec, vTriggerSizeVec): ARE_VECTORS_ALMOST_EQUAL with the size's x,
                -- alone in the bathroom. (Until 2026-11-28 this tested the bathroom's middle, so the prompt came up
                -- away from the floor circle on their trigger: Joe's "circle on floor for taking shower in wrong place".)
                local t = v3(sh.vtriggervec)
                local size = (sh.vtriggersizevec and sh.vtriggersizevec.x or 1.0) + 0.0
                local p = GetEntityCoords(ped)
                if math.abs(p.x - t.x) <= size and math.abs(p.y - t.y) <= size and math.abs(p.z - t.z) <= size
                    and aloneIn(sh.vareaavec, sh.vareabvec, sh.fbathareawidth) then
                    sleep = 0
                    if S.day ~= dayKey() then S.day, S.showered = dayKey(), 0 end
                    if (S.showered or 0) > SHOWER_MAX then
                        help('SA_SHWR_IN2')
                    else
                        help('SA_SHWR_IN')
                        if IsControlJustPressed(2, C.CONTEXT) then CreateThread(function() Prop.run(runShower, sh) S.stage = 'idle' end) end
                    end
                end
            end
        end
        Wait(sleep)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if S.cam then RenderScriptCams(false, false, 0, true, false) DestroyCam(S.cam, false) end
    if S.stage ~= 'idle' then ClearPedTasksImmediately(PlayerPedId()) end
end)

exports('devRest', function(what, arg)
    if not cur or not cur.entry then return { stage = S.stage, entry = false } end
    if what == 'bed' then
        local side = cur.entry.bed.sides[arg or 1]
        local m = (v3(side.a) + v3(side.b)) * 0.5
        SetEntityCoords(PlayerPedId(), m.x, m.y, m.z - 0.5, false, false, false, false)
        return true
    elseif what == 'wardrobe' then
        local w = v3(cur.entry.wardrobe.pos)
        SetEntityCoords(PlayerPedId(), w.x, w.y, w.z, false, false, false, false)
        return true
    elseif what == 'shower' then
        local sh = cur.entry.shower
        local t = v3(sh.vtriggervec)
        SetEntityCoords(PlayerPedId(), t.x, t.y, t.z - 1.0, false, false, false, false)
        return true
    end
    return { stage = S.stage, sides = #((cur.entry.bed or {}).sides or {}), shower = cur.entry.shower and true or false,
        showered = S.showered, ptfx = S.ptfx and { S.ptfx[1], S.ptfx[2], DoesParticleFxLoopedExist(S.ptfx[1]),
            DoesParticleFxLoopedExist(S.ptfx[2]) } }
end)
