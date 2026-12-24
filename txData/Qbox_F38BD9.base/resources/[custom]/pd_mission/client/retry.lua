-- A retry from a checkpoint: the crew stand together and ready their guns before the run goes on, with the mission's name
-- over it (their HAS_HEIST_STARTING_ANIM_FINISHED, net_job_intro.sch). client/main.lua plays it once everyone stands at their
-- restart place; the server says whether there is one, and each member's number in it (Session:retryScene).

local WALL, FLAG = 'intro', 10                     -- ACTIONSCRIPT_GLOBAL_ID: 5 once the card has fallen away
local SCENE_MS, OUT_MS, NEAR = 10000, 3000, 30.0
local MOVER = 524288                               -- AF_USE_MOVER_EXTRACTION
local UNARMED = joaat('WEAPON_UNARMED')
local SOLID = 1 | 2 | 16 | 64 | 256                -- the map, vehicles, objects, glass, foliage
local PHONE, PH_R_HAND = joaat('prop_npc_phone'), 28422

local function set(names)
    local out = {}
    for name in names:gmatch('%S+') do out[joaat('WEAPON_' .. name)] = true end
    return out
end

-- Which clips a gun takes: their lists, in the order they ask. Anything on none of them has no clip in a heist.
local GUNS = {
    { '1H', set('PISTOL COMBATPISTOL APPISTOL PISTOL50 SNSPISTOL HEAVYPISTOL VINTAGEPISTOL MARKSMANPISTOL REVOLVER DOUBLEACTION REVOLVER_MK2 '
        .. 'SNSPISTOL_MK2 PISTOL_MK2 RAYPISTOL CERAMICPISTOL STUNGUN_MP FLAREGUN NAVYREVOLVER GADGETPISTOL MICROSMG SMG MACHINEPISTOL') },
    { '2H', set('ASSAULTRIFLE CARBINERIFLE PUMPSHOTGUN SAWNOFFSHOTGUN ASSAULTSHOTGUN HEAVYRIFLE BULLPUPSHOTGUN SPECIALCARBINE GUSENBERG '
        .. 'MUSKET HEAVYSHOTGUN MARKSMANRIFLE COMBATPDW DBSHOTGUN COMPACTRIFLE SPECIALCARBINE_MK2') },
    { 'MELEE_1H', set('KNIFE NIGHTSTICK HAMMER CROWBAR BOTTLE DAGGER HATCHET FLASHLIGHT MACHETE SWITCHBLADE BATTLEAXE WRENCH STONE_HATCHET') },
    { 'GC', set('GOLFCLUB') },
    { 'MELEE_2H', set('BAT POOLCUE') },
    { 'MG', set('MG COMBATMG COMBATMG_MK2') },
    { 'GL', set('GRENADELAUNCHER COMPACTLAUNCHER') },
    { 'SNIPER', set('SNIPERRIFLE HEAVYSNIPER REMOTESNIPER HEAVYSNIPER_MK2 MARKSMANRIFLE_MK2 PRECISIONRIFLE') },
    { 'MINIGUN', set('MINIGUN') },
}

-- dictionary and clip per kind: %s the clip's letter; n: how many letters there are. m, f: his and hers.
local CLIPS = {
    ['1H'] = { m = { 'mp_deathmatch_intros@1hmale', 'intro_male_1h_%s_michael', 5 }, t = { 'mp_deathmatch_intros@1hmale', 'intro_male_1h_%s_trevor', 5 },
               f = { 'mp_deathmatch_intros@1hfemale', 'intro_female_1h_%s', 2 } },
    ['2H'] = { m = { 'mp_deathmatch_intros@2hmale', 'intro_male_2h_%s', 2 }, f = { 'mp_deathmatch_intros@2hfemale', 'intro_female_2h_%s', 2 } },
    MELEE_1H = { m = { 'mp_deathmatch_intros@melee@1h', 'intro_male_melee_1h_%s', 5 } },
    GC = { m = { 'mp_deathmatch_intros@melee@2h', 'intro_male_melee_2h_%s_gclub', 5 } },
    MELEE_2H = { m = { 'mp_deathmatch_intros@melee@2h', 'intro_male_melee_2h_%s', 5 } },
    MG = { m = { 'anim@deathmatch_intros@2hcombat_mgmale', 'intro_male_mg_%s', 2 }, f = { 'anim@deathmatch_intros@2hcombat_mgfemale', 'intro_female_mg_%s', 2 } },
    GL = { m = { 'anim@deathmatch_intros@2hgrenade_launchermale', 'intro_male_gl_%s', 2 }, f = { 'anim@deathmatch_intros@2hgrenade_launcherfemale', 'intro_female_gl_%s', 2 } },
    SNIPER = { m = { 'anim@deathmatch_intros@2hsniper_riflemale', 'intro_male_sr_%s', 2 }, f = { 'anim@deathmatch_intros@2hsniper_riflefemale', 'intro_female_sr_%s', 2 } },
    MINIGUN = { m = { 'anim@mp_juggernaut@', 'idle_intro', 1 } },
}
local SLOW_OUT = set('PUMPSHOTGUN SAWNOFFSHOTGUN ASSAULTSHOTGUN NIGHTSTICK')      -- (their GET_HEIST_BLEND_OUT)

-- The team's own clips, where the mission gives them (iUnarmedAnimOnCheckPoint0): some take a phone, put away at a moment.
local TEAM = 'anim@heists@team_respawn@variations@variation_%s_rot'
local OWN = { [0] = { 'b', 'respawn_b_ped_c' }, { 'b', 'respawn_b_ped_a' }, { 'c', 'respawn_c_ped_a' }, { 'c', 'respawn_c_ped_b', 0.70 },
              { 'c', 'respawn_c_ped_c' }, { 'f', 'respawn_f_ped_d', 0.78 } }

-- Their two cameras (one at random): from, to, and the pitch and roll at each; and those for where there is no room,
-- close before the player.
local CAMS = {
    { fov = 35.0, ms = SCENE_MS, { vec3(-0.6891, 9.8710, 0.4513), -1.1831, 0.0370 }, { vec3(-0.7741, 6.6618, 0.3850), -1.1831, 0.0370 } },
    { fov = 35.0, ms = SCENE_MS, { vec3(1.8023, 9.1189, 3.3368), -18.3427, 0.0809 }, { vec3(0.2255, 7.0159, 0.8049), -2.7744, 0.0809 } },
}
local TIGHT = {
    { fov = 50.0, ms = 6000, { vec3(-0.5018, 1.3645, 0.4363), -1.8752, -0.0421 }, { vec3(0.3539, 1.2485, 0.4350), -2.0975, -0.0771 } },
    { fov = 42.9246, ms = 6000, { vec3(0.9342, 1.6457, -0.1893), 11.7372, 0.0132 }, { vec3(0.5114, 1.7596, 0.3904), -1.9787, 0.0 } },
}

local function lookAtTalkers(on) Citizen.InvokeNative(0x7D395EA61622E116, on) end      -- NETWORK_SET_LOOK_AT_TALKERS

local log = {}                                     -- dev: how the last one went

local function offset(at, heading, o)
    local h = math.rad(heading)
    local c, s = math.cos(h), math.sin(h)
    return vec3(at.x + o.x * c - o.y * s, at.y + o.x * s + o.y * c, at.z + o.z)
end

local function loaded(has, ask, what, ms)
    local t = GetGameTimer()
    while not has(what) and GetGameTimer() - t < ms do
        ask(what)
        Wait(0)
    end
    return has(what) and true or false
end

-- ---- the card -------------------------------------------------------------------------------------------------------

--- The mission's name, and what the player stands to get: up through the scene, away at its end (a "breakpoint").
local function card(p, over)
    CreateThread(function()
        local movies = {}
        for i, name in ipairs({ 'MP_CELEBRATION_BG', 'MP_CELEBRATION_FG', 'MP_CELEBRATION' }) do movies[i] = RequestScaleformMovie(name) end
        local t = GetGameTimer()
        for _, sf in ipairs(movies) do
            while not HasScaleformMovieLoaded(sf) and GetGameTimer() - t < 5000 do Wait(0) end
        end
        local function raw(text) return { text = text } end
        local function call(method, ...) M.wallCall(movies, method, raw(WALL), ...) end
        if not over() and M.mission then
            ResetGlobalActionscriptFlag(FLAG)
            call('CLEANUP')
            call('CREATE_STAT_WALL', raw('HUD_COLOUR_HSHARD'))
            local kind = raw(M.mission.finale and 'MP_ACT_HEIST' or 'FMMC_RSTAR_HP')
            if p.take then
                call('ADD_INTRO_TO_WALL', kind, raw(M.mission.name), raw(' '), raw(''), raw('CELEB_POTENTIAL_CUT'), math.floor(p.take), 5, raw('$'))
            else
                call('ADD_INTRO_TO_WALL', kind, raw(M.mission.name))
            end
            call('ADD_BREAKPOINT')
            call('ADD_BACKGROUND_TO_WALL', 75, 1)
            call('SHOW_STAT_WALL')
            ThefeedFlushQueue()
            local gone
            while GetGlobalActionscriptFlag(FLAG) ~= 5 and (not gone or GetGameTimer() - gone < 10000) do
                if not gone and over() then
                    gone = GetGameTimer()
                    call('RESUME_FROM_BREAKPOINT')
                end
                HideHudAndRadarThisFrame()
                ThefeedHideThisFrame()
                DrawScaleformMovieFullscreenMasked(movies[1], movies[2], 255, 255, 255, 255)
                DrawScaleformMovieFullscreen(movies[3], 255, 255, 255, 255, 0)
                Wait(0)
            end
            log.cardGone = gone and GetGameTimer() - gone
        end
        for _, sf in ipairs(movies) do SetScaleformMovieAsNoLongerNeeded(sf) end
    end)
end

-- ---- the people -----------------------------------------------------------------------------------------------------

--- What this one does: dictionary, clip, and how it is played; nil when there is nothing for the gun in its hands.
local function clipFor(ped, n, own)
    local mine = OWN[own or -1]
    if mine then return { TEAM:format(mine[1]), mine[2], blend = 1.5, out = 1.5, from = 0.0, phone = mine[3] } end
    local gun = GetSelectedPedWeapon(ped)
    if gun == UNARMED then                         -- (theirs: the gun they started with)
        gun = GetBestPedWeapon(ped, false)
        if gun == UNARMED or gun == 0 then return nil end
        SetCurrentPedWeapon(ped, gun, true)
    end
    for _, kind in ipairs(GUNS) do
        if kind[2][gun] then
            local c = CLIPS[kind[1]]
            -- (his: Michael's or Trevor's, by chance)
            local his = c.t and math.random(2) == 2 and c.t or c.m
            local pick = IsPedMale(ped) and his or c.f or c.m
            local letter = ('abcde'):sub((n - 1) % pick[3] + 1, (n - 1) % pick[3] + 1)
            return { pick[1], pick[2]:format(letter), blend = 8.0, out = SLOW_OUT[gun] and 1.5 or 8.0, from = math.random() * 0.1,
                     style = pick == c.t and kind[1] == '1H' and 'TREVOR_ACTION' or 'MICHAEL_ACTION' }
        end
    end
end

local function act(ped, c)
    if not c or not loaded(HasAnimDictLoaded, RequestAnimDict, c[1], 5000) then return end
    if c.style and IsPedMale(ped) then
        if loaded(HasActionModeAssetLoaded, RequestActionModeAsset, c.style, 2000) then SetPedUsingActionMode(ped, true, -1, c.style) end
    elseif c.style then
        SetPedUsingActionMode(ped, true, -1, 'DEFAULT_ACTION')
    end
    if c.phone and loaded(HasModelLoaded, RequestModel, PHONE, 3000) then
        local p = GetPedBoneCoords(ped, PH_R_HAND, 0.0, 0.0, 0.0)
        c.prop = CreateObject(PHONE, p.x, p.y, p.z, true, false, false)
        AttachEntityToEntity(c.prop, ped, GetPedBoneIndex(ped, PH_R_HAND), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
        SetModelAsNoLongerNeeded(PHONE)
    end
    TaskPlayAnim(ped, c[1], c[2], c.blend, -c.out, -1, MOVER, c.from, false, false, false)
    SetPedDesiredHeading(ped, GetEntityHeading(ped))
end

local function dropPhone(ped, c, now)
    if not c or not c.prop then return end
    if now or IsEntityPlayingAnim(ped, c[1], c[2], 3) and GetEntityAnimCurrentTime(ped, c[1], c[2]) >= c.phone then
        if DoesEntityExist(c.prop) then DeleteEntity(c.prop) end
        c.prop = nil
    end
end

--- The bots of this game's standing with the crew do it too (ours: theirs has only players).
local function botsNear(at)
    local out = {}
    for id, info in pairs(M.state and M.state.bots or {}) do
        local ped = M.botPed(id)
        if ped and not IsPedDeadOrDying(ped, true) and #(GetEntityCoords(ped) - at) < NEAR then
            out[#out + 1] = { ped = ped, id = tonumber(id) or 0, team = info.team }
        end
    end
    table.sort(out, function(a, b) return a.id > b.id end)
    return out
end

--- The middle of the crew who stand within 30 m of the player.
local function middle(at, bots)
    local sum, n = at, 1
    for _, src in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(src)
        local bag = Player(GetPlayerServerId(src)).state.pdMission
        if ped ~= PlayerPedId() and ped ~= 0 and M.crewPed(ped) and bag and not bag.watch then
            local p = GetEntityCoords(ped)
            if #(p - at) < NEAR then sum, n = sum + p, n + 1 end
        end
    end
    for _, b in ipairs(bots) do sum, n = sum + GetEntityCoords(b.ped), n + 1 end
    return sum / n
end

-- ---- the cameras ----------------------------------------------------------------------------------------------------

--- Is there room for this pair, from the player out to where they move?
local function room(ped, pair)
    local a, b = pair[1][1], pair[2][1]
    local p = GetEntityCoords(ped)
    local found, z = GetGroundZFor_3dCoord(p.x, p.y, p.z + 5.0, false)
    local from = vec3(p.x, p.y, (found and z or p.z - 1.0) + 1.5)
    local to = offset(from, GetEntityHeading(ped), (a + b) / 2.0)
    local test = StartShapeTestCapsule(from.x, from.y, from.z, to.x, to.y, to.z, #(a - b) / 2.0, SOLID, ped, SOLID)
    for _ = 1, 60 do
        local state, hit = GetShapeTestResult(test)
        if state == 2 then return not hit or hit == 0 end
        if state == 0 then return false end
        Wait(0)
    end
    return false
end

local function shot(cam, at, heading, fov, s)
    local p = offset(at, heading, s[1])
    SetCamCoord(cam, p.x, p.y, p.z)
    SetCamRot(cam, s[2], s[3], GetHeadingFromVector_2d(at.x - p.x, at.y - p.y), 2)
    SetCamFov(cam, fov)
end

local function cameras(ped, at)
    local pair = CAMS[math.random(2)]
    local ok = room(ped, pair)
    if not ok then pair, at = TIGHT[math.random(2)], GetEntityCoords(ped) end
    local h = GetEntityHeading(ped)
    local a, b = CreateCam('DEFAULT_SCRIPTED_CAMERA', false), CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    shot(a, at, h, pair.fov, pair[1])
    shot(b, at, h, pair.fov, pair[2])
    SetCamActive(a, true)
    RenderScriptCams(true, false, 0, true, false)
    log.tight = not ok
    return a, b, pair.ms
end

--- From the scene to the game's own view, over the player's shoulder.
local function blendOut(ped)
    local a, b = CreateCam('DEFAULT_SCRIPTED_CAMERA', false), CreateCam('DEFAULT_SCRIPTED_CAMERA', false)
    AttachCamToEntity(a, ped, 0.7983, -0.9226, 0.5243, true)
    PointCamAtEntity(a, ped, -0.2782, 1.8498, 0.1298, true)
    SetCamFov(a, 50.0)
    AttachCamToEntity(b, ped, 0.1208, -1.7733, 0.6538, true)
    PointCamAtEntity(b, ped, 0.4472, 1.1540, 0.0844, true)
    SetCamFov(b, 50.0)
    SetCamActive(a, true)
    RenderScriptCams(false, true, OUT_MS, false, false)
    if GetSelectedPedWeapon(ped) == UNARMED then
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
    end
    SetCamActiveWithInterp(b, a, OUT_MS, 3, 3)                 -- (GRAPH_TYPE_DECEL)
    return a, b
end

-- ---- all of it ------------------------------------------------------------------------------------------------------

--- Plays it, from a black screen to the player's own view and controls. p: n (the player's number in the crew), of (how
--- many players there are), own (the team's own clip), take (what they stand to get). Returns early once `place` is over.
function M.retryScene(p, fadeMs)
    local place = M.place
    local ped = PlayerPedId()
    local function over() return M.place ~= place or IsEntityDead(ped) end
    log = { at = GetGameTimer(), n = p.n, own = p.own }
    M.holdPlayer(false)
    M.inRetry = true
    local cams, acts, stopped = {}, {}, false
    local ok, err = pcall(function()
        local t = GetGameTimer()
        while p.n + (p.bots or 0) > 1 and #botsNear(GetEntityCoords(ped)) < (p.bots or 0) and GetGameTimer() - t < 3000 and not over() do Wait(50) end
        local bots = botsNear(GetEntityCoords(ped))
        local at = middle(GetEntityCoords(ped), bots)
        ClearAreaOfPeds(at.x, at.y, at.z, 50.0, 0)
        acts[1] = { ped, clipFor(ped, p.n, p.own) }
        for i, b in ipairs(bots) do
            if NetworkHasControlOfEntity(b.ped) then acts[#acts + 1] = { b.ped, clipFor(b.ped, p.of + i, p.owns and p.owns[tostring(b.team)]) } end
        end
        for _, a in ipairs(acts) do
            if a[2] then loaded(HasAnimDictLoaded, RequestAnimDict, a[2][1], 5000) end
        end
        if over() then return end
        local a, b, ms = cameras(ped, at)
        cams[1], cams[2] = a, b
        for _, one in ipairs(acts) do act(one[1], one[2]) end
        log.clips = {}
        for i, one in ipairs(acts) do log.clips[i] = one[2] and one[2][2] or 'none' end
        lookAtTalkers(true)
        StartAudioScene('MP_DM_INTRO_SCENE')
        SetCamActiveWithInterp(b, a, ms, 1, 1)
        ShakeCam(a, 'HAND_SHAKE', 0.3)
        ShakeCam(b, 'HAND_SHAKE', 0.3)
        DoScreenFadeIn(fadeMs)
        card(p, function() return stopped or over() end)
        local t0 = GetGameTimer()
        while GetGameTimer() - t0 < SCENE_MS and not over() do
            for _, one in ipairs(acts) do dropPhone(one[1], one[2]) end
            HideHelpTextThisFrame()
            Wait(0)
        end
        stopped = true
        if over() then return end
        local oldA, oldB = cams[1], cams[2]
        cams[3], cams[4] = blendOut(ped)
        DestroyCam(oldA, false)
        DestroyCam(oldB, false)
        t0 = GetGameTimer()
        while GetGameTimer() - t0 < OUT_MS and not over() do
            HideHelpTextThisFrame()
            Wait(0)
        end
    end)
    stopped = true
    if not ok then print('[pd_mission] retry scene: ' .. tostring(err)) end
    if M.place ~= place or IsEntityDead(ped) or not ok then RenderScriptCams(false, false, 0, true, false) end
    for _, cam in pairs(cams) do if DoesCamExist(cam) then DestroyCam(cam, false) end end
    for _, one in ipairs(acts) do
        dropPhone(one[1], one[2], true)
        if one[2] then RemoveAnimDict(one[2][1]) end
    end
    StopAudioScene('MP_DM_INTRO_SCENE')
    lookAtTalkers(false)
    M.inRetry = nil
    M.releasePlayer()
    log.ms = GetGameTimer() - log.at
end

exports('devRetryScene', function() return log end)
