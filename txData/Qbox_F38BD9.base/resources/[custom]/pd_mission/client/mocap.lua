-- The mission's mocaps (their motion-captured cutscenes), on each member's client:
--   - The end cutscene (their end mocap: the Fleeca finale's MPH_TUT_EXT, the Cargobob carrying the Kuruma off).
--     When the run is passed each member's client plays it, before the big message, and the player is stood on
--     the ground under where they were (the run's vehicles are about to go). Then the server is told, and closes
--     the run once everyone has seen it.
--   - A mid-mission mocap (their PROCESS_MOCAP_CUTSCENE for a cutscene rule that names one: the Prison Break
--     Station's MPH_PRI_STA_MCS1, the Casco driven out of its container), when the server says (server/rules.lua
--     mocapRule), with the cast in the server's order. Afterwards each player gets their end warp (a seat in a
--     mission vehicle, or a place) and the server is told; the rule ends once everyone in it has seen it.
-- Both: the picture goes black, the cutscene is loaded (then held until the server says every member in it has it
-- loaded, so all start together), the mission's own vehicles and peds it names are handed to it under their
-- handles, the crew is in it as local copies of their peds (MP_1, MP_2..., as their heist cutscenes take them:
-- tools/heist/PLAN.md "Mocap probe"), it plays, and the picture goes black again.

local HELD_MS = 450                               -- before the scene's end (their START_CELEBRATION_SCREEN)
local FADE_MS = 500
local LOAD_MS = 30000
local ANIMATE, DONT_ANIMATE = 0, 3              -- their CU_ANIMATE_EXISTING_SCRIPT_ENTITY / CU_DONT_ANIMATE_ENTITY
local PED_OPTIONS = 67                          -- ignore the model name, keep blood (their heist cutscenes' flags)
local MAX_PLAYERS = 4
local GO_WAIT_MS = 15000                        -- the longest to wait for the server's go (it sends one by 10 s)
local played                                    -- the attempt (M.runKey) whose end cutscene this client has played
local goSid                                     -- the sid the server has said "go" for (the end cutscene)
local goKey                                     -- the mid-mission mocap the server has said "go" for
local last = {}

-- their ci_CSBS_* bits of a mocap
local BS_REMOVE_FROM_VEH_START, BS_WARP_PLAYERS_END = 2, 3
-- their ciFMMC_SeatPreference_* -> a seat (GET_CUTSCENE_PED_WARP_VEHICLE_SEAT): driver, rear right, rear left, front
-- right; Passenger and the extra seats take the first free seat; None places nobody
local SEAT_PREF = { [1] = -1, [3] = 2, [4] = 1, [5] = 0 }

RegisterNetEvent('pd_mission:client:endGo', function(sid) goSid = sid end)
RegisterNetEvent('pd_mission:client:mocapGo', function(sid, key)
    if M.state and M.state.sid == sid then goKey = key end
end)

local function bit(v, n) return ((v or 0) >> n) & 1 == 1 end

local function fade(out)
    -- (asked to fade out when already black, the game fades out again from black: half a second more of it, and
    -- the fade in after it was skipped; found 2026-11-23)
    if out and IsScreenFadedOut() or not out and IsScreenFadedIn() then return end
    if out then DoScreenFadeOut(FADE_MS) else DoScreenFadeIn(FADE_MS) end
    local t = GetGameTimer()
    while (out and not IsScreenFadedOut() or not out and not IsScreenFadedIn()) and GetGameTimer() - t < 2000 do Wait(0) end
end

--- The crew's looks (server id -> appearance), as each member's game sent it at the start (client/wall.lua, through
--- the server): for a stand-in. Not a state bag: this game has none of a player out of its range (found 2026-12-23: in
--- the Station's MCS1 neither game had the other, 1.8 km off, in it).
local looks = {}
RegisterNetEvent('pd_mission:client:look', function(src, look) looks[src] = look end)

--- A bot of this run's ped (0 when it has none here).
local function botPed(s, id)
    local info = s.bots and s.bots[tostring(id)]
    local ped = info and not info.dead and info.net and NetworkDoesNetworkIdExist(info.net) and NetworkGetEntityFromNetworkId(info.net)
    return ped and ped ~= 0 and DoesEntityExist(ped) and ped or 0
end

--- The members of this run as this client sees them: the local player first in their own slot (their team's
--- number), the others after.
local function members(s)
    -- (a watcher of a bots' run, client/watch.lua, is no crew)
    local list = s.watch and {} or { { ped = PlayerPedId(), team = s.team, src = GetPlayerServerId(PlayerId()) } }
    for _, player in ipairs(GetActivePlayers()) do
        if player ~= PlayerId() then
            local src = GetPlayerServerId(player)
            local st = Player(src).state.pdMission
            if st and st.sid == s.sid then list[#list + 1] = { ped = GetPlayerPed(player), team = st.team or 0, src = src, look = looks[src] } end
        end
    end
    -- (and the players too far away for this game to have them: a stand-in in their look, perform below)
    for who, team in pairs(s.crew or {}) do
        local src = tonumber(who)
        if GetPlayerFromServerId(src) == -1 then list[#list + 1] = { ped = 0, team = team, src = src, look = looks[src] } end
    end
    -- The run's bots are crew in it too (client/bots.lua; never counted for where a player stands after).
    for _, info in pairs(s.bots or {}) do
        local ped = info.net and NetworkDoesNetworkIdExist(info.net) and NetworkGetEntityFromNetworkId(info.net)
        if ped and ped ~= 0 and DoesEntityExist(ped) and not info.dead then
            list[#list + 1] = { ped = ped, team = info.team or 0, src = math.huge, bot = true }
        elseif not info.dead then
            list[#list + 1] = { ped = 0, team = info.team or 0, src = math.huge, bot = true, look = info.look, sex = info.sex }
        end
    end
    table.sort(list, function(a, b)
        if a.team ~= b.team then return a.team < b.team end
        return (a.bot and 1 or 0) < (b.bot and 1 or 0)
    end)
    return list
end

--- The server's cast order (players' server ids, then bots' negative ids) as peds.
local function castOf(s, order)
    local list = {}
    for _, id in ipairs(order or {}) do
        if id > 0 then
            local player = GetPlayerFromServerId(id)
            local ped = player ~= -1 and GetPlayerPed(player) or 0
            -- (the look always: a player who goes out of range after this has no ped by the time the scene is cast)
            list[#list + 1] = { ped = ped, src = id, bot = false, look = looks[id] }
        else
            local info = s.bots and s.bots[tostring(id)] or {}
            list[#list + 1] = { ped = botPed(s, id), src = id, bot = true, look = not info.dead and info.look or nil, sex = info.sex }
        end
    end
    return list
end

--- Out of any vehicle and onto the pavement by the nearest road: where the player stands when the run closes
--- (the first try stood them on the ground straight below, which under the Cargobob was the river bed).
--- n: this member's place in the crew (0-based): each stands 1.5 m further along the road's side, not all on one
--- spot (found 2026-11-21: two players came out of the cutscene inside each other).
local function toGround(ped, at, n)
    if IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
    local to = at
    local found, node, heading = GetClosestVehicleNodeWithHeading(at.x, at.y, at.z, 1, 3.0, 0)
    if found then
        local r = math.rad(heading)
        local along, side = vector3(-math.sin(r), math.cos(r), 0.0), vector3(math.cos(r), math.sin(r), 0.0)
        to = node + side * 4.0 + along * (1.5 * n)
        local ok, safe = GetSafeCoordForPed(to.x, to.y, to.z, true, 16)
        if ok and #(safe - to) < 3.0 then to = safe end
    end
    RequestCollisionAtCoord(to.x, to.y, to.z)
    SetEntityCoords(ped, to.x, to.y, to.z + 0.5, false, false, false, false)
    local t = GetGameTimer()
    while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() - t < 3000 do Wait(0) end
end

--- A local ped in the look of a member who is too far away to copy (`looks`; a bot's look).
local function standIn(m)
    if not m.look then return nil end
    local model = m.bot and joaat(m.sex == 'f' and 'mp_f_freemode_01' or 'mp_m_freemode_01') or m.look.model
    if type(model) == 'string' then model = joaat(model) end
    if not model or not IsModelInCdimage(model) then return nil end
    RequestModel(model)
    local t = GetGameTimer()
    while not HasModelLoaded(model) and GetGameTimer() - t < 5000 do Wait(0) end
    if not HasModelLoaded(model) then return nil end
    local p = GetEntityCoords(PlayerPedId())
    local ped = CreatePed(4, model, p.x, p.y, p.z - 20.0, 0.0, false, false)
    SetModelAsNoLongerNeeded(model)
    FreezeEntityPosition(ped, true)
    if m.bot then M.dressBot(ped, m.look)
    else pcall(function() exports['illenium-appearance']:setPedAppearance(ped, m.look) end) end
    return ped
end

local performing = false

--- The player's car radio is off for the scene: what to put back after it.
local function radioOff()
    local veh = GetVehiclePedIsIn(PlayerPedId(), false)
    if veh == 0 or not IsPlayerVehRadioEnable() or not NetworkHasControlOfEntity(veh) then return nil end
    local station = GetPlayerRadioStationName()
    SetVehRadioStation(veh, 'OFF')
    return station and { veh = veh, station = station } or nil
end

--- Load, cast and play one mocap under a black screen, and leave the screen black. cast: the peds for MP_1, MP_2...
--- in order (their copies play; the real ones are hidden); ready(): tell the server it's loaded; go(): has the
--- server said go; stillOn(): is the run still on (cut short if it closes meanwhile: a dev end, the last member
--- leaving). x, for the bank's cashier (M.crowdScene): `section` alone of the cutscene, a ped of the mission whose look
--- its actor `handle` takes and who is out of sight meanwhile, `event` of that actor's animation -> hit(), begun().
--- What a scene needs by its name is client/scenes.lua's. clear: the area cleared for it; property: the leader's apartment.
--- held(): the picture stands still at the scene's end instead of going black (the results screen comes over it).
local function perform(name, entities, cast, ready, go, stillOn, x, clear, property, held)
    fade(true)
    -- One at a time: a scene cut short as the run ended lets go of it first, else the game has that one loaded still, or
    -- that one's clean-up takes this one away.
    local since = GetGameTimer()
    while performing and GetGameTimer() - since < 5000 do Wait(0) end
    performing = true
    if IsCutsceneActive() or HasCutsceneLoaded() then
        StopCutsceneImmediately()
        RemoveCutscene()
        while (IsCutsceneActive() or HasCutsceneLoaded()) and GetGameTimer() - since < 8000 do Wait(0) end
    end
    local set = M.scenes.prepare(name, entities, cast, clear)
    cast = set.cast
    local at, inside = M.scenes.origin(name, property)
    local parts = inside and M.scenes.parts(name) or 1
    local section = x and x.section or M.scenes.sections(name)
    if section then RequestCutsceneWithPlaybackList(name, section, 8) else RequestCutscene(name, 8) end
    local t = GetGameTimer()
    -- The crew slots keep the looks of the peds registered to them: their SET_PLAYER_COMPONENTS_FOR_CUTSCENE
    -- (CES_DONT_STREAM_AND_APPLY_VARIATIONS on each MP_n while it streams). Found 2026-11-21: without it the
    -- cutscene dressed the player and the bot in its own white T-shirts, the bot without its hair.
    local flagged = false
    while not HasCutsceneLoaded() and GetGameTimer() - t < LOAD_MS and stillOn() do
        if not flagged and CanRequestAssetsForCutsceneEntity() then
            for slot = 1, MAX_PLAYERS do SetCutsceneEntityStreamingFlags('MP_' .. slot, 0, 1) end
            if x and DoesEntityExist(x.ped) then SetCutscenePedComponentVariationFromPed(x.handle, x.ped, 0) end
            flagged = true
        end
        Wait(0)
    end
    last.flagged = flagged
    local clones, radio = {}, nil
    if HasCutsceneLoaded() and stillOn() then
        -- (made before anything is handed over: a stand-in's model takes a moment)
        for _, m in ipairs(cast) do
            if (m.ped == 0 or not DoesEntityExist(m.ped)) then m.stand = standIn(m) end
        end
        M.freeHeldVehicle()
        radio = radioOff()
        -- Their RUN_MOCAP_CUTSCENE: NETWORK_SET_IN_MP_CUTSCENE(TRUE, TRUE) (the player invincible and hidden; the
        -- other players are hidden below too). Left out 2026-11-24 to 2026-12-08: in FiveM leaving it left the
        -- player's ped fixed for good (no walking, no gravity); pd_core's client/mpcutscene.lua now unfixes them.
        -- Not their SET_LOCAL_PLAYER_VISIBLE_IN_CUTSCENE(TRUE, FALSE) but (FALSE, TRUE), set before it, as the
        -- drive-in's: locally, they register the real local ped and ours plays a copy of it, so the real one stays
        -- hidden; remotely, "not visible" makes the game hide the player from everyone else with an override
        -- (CNetObjPlayer::HideForCutscene) that only its after-cutscene pass clears, which in FiveM never reaches
        -- the local player: everyone else lost sight of them for good (2026-12-08, two players in the Station's
        -- MCS1). The run's members hide each other's real peds below anyway. And the real ped is not hidden by
        -- script (the cutscene hides it on this screen every frame): hidden by script during it, the game sets a
        -- "visible" override instead (CNetObjEntity::HideForCutscene), as stuck, and later hiding the player by
        -- script never reached the others.
        SetLocalPlayerVisibleInCutscene(false, true)
        if not NetworkIsInMpCutscene() then NetworkSetInMpCutscene(true, true) end
        M.scenes.clear(clear)
        M.scenes.register(name, set)
        set.clones = clones
        local inSlot = {}
        for n, slot in pairs(M.scenes.slots(name, set)) do inSlot[slot] = cast[n] end
        for slot = 1, MAX_PLAYERS do
            local m = inSlot[slot]
            if m and m.ped ~= 0 and DoesEntityExist(m.ped) then
                local clone = ClonePed(m.ped, false, false, true)
                clones[#clones + 1] = clone
                if not M.scenes.masked(name) then              -- (the scenes theirs takes masks and helmets off for)
                    SetPedComponentVariation(clone, 1, 0, 0, 0)
                    if IsPedWearingHelmet(clone) then ClearPedProp(clone, 0) end
                end
                M.scenes.dress(name, clone)
                RegisterEntityForCutscene(clone, 'MP_' .. slot, ANIMATE, 0, PED_OPTIONS)
            elseif m and m.stand then
                FreezeEntityPosition(m.stand, false)
                M.scenes.dress(name, m.stand)
                clones[#clones + 1] = m.stand
                RegisterEntityForCutscene(m.stand, 'MP_' .. slot, ANIMATE, 0, PED_OPTIONS)
            else
                RegisterEntityForCutscene(0, 'MP_' .. slot, DONT_ANIMATE, 0, PED_OPTIONS)
            end
        end
        -- Everyone starts together: loaded, tell the server, and wait (still black) for its go to every member.
        ready()
        t = GetGameTimer()
        while not go() and GetGameTimer() - t < GO_WAIT_MS and stillOn() do Wait(0) end
        last.waitedMs = GetGameTimer() - t
        local whole = M.scenes.startAt(name)
        if whole then StartCutsceneAtCoords(whole.x, whole.y, whole.z, 0) else StartCutscene(0) end
        if at then M.scenes.move(at, parts) end
        set.at = at
        t = GetGameTimer()
        while not IsCutscenePlaying() and GetGameTimer() - t < 5000 do Wait(0) end
        last.state, last.duration = IsCutscenePlaying() and 'playing' or 'did not start', GetCutsceneTotalDuration()
        last.startedNet = GetNetworkTimeAccurate()          -- the session's shared clock: compare across members
        M.scenes.started(name, set)
        if x then x.begun() end
        local rang = false
        fade(false)
        local t0, duration = GetGameTimer(), GetCutsceneTotalDuration()
        local fadingAt, froze
        while IsCutscenePlaying() and GetGameTimer() - t0 < duration + 5000 and stillOn() do
            -- The fade to black runs over the cutscene's own last frames: started once it had ended, the game's
            -- camera showed through the fade for half a second (found 2026-11-23 in the Station's MCS1).
            if held then
                if not froze and GetCutsceneTime() >= duration - HELD_MS then
                    froze = true
                    held()
                end
            elseif not fadingAt and GetCutsceneTime() >= duration - FADE_MS - 100 then
                fadingAt = GetCutsceneTime()
                DoScreenFadeOut(FADE_MS)
            end
            for _, player in ipairs(GetActivePlayers()) do                     -- the real players stay out of the picture
                if player ~= PlayerId() then SetEntityLocallyInvisible(GetPlayerPed(player)) end
            end
            for _, m in ipairs(cast) do                                        -- and the bots (their copies play)
                if m.bot and m.ped ~= 0 and DoesEntityExist(m.ped) then SetEntityLocallyInvisible(m.ped) end
            end
            if x then
                if DoesEntityExist(x.ped) then SetEntityLocallyInvisible(x.ped) end
                local actor = not rang and DoesCutsceneEntityExist(x.handle, 0) and GetEntityIndexOfCutsceneEntity(x.handle, 0) or 0
                if actor ~= 0 and DoesEntityExist(actor) and HasAnimEventFired(actor, joaat(x.event)) then
                    rang = true
                    x.hit()
                end
            end
            for _, e in ipairs(set.hidden) do if DoesEntityExist(e) then SetEntityLocallyInvisible(e) end end
            M.scenes.running(name, set)
            HideHudAndRadarThisFrame()
            HideHelpTextThisFrame()
            Wait(0)
        end
        last.rang = rang
        last.ran, last.fadingAt, last.froze = GetGameTimer() - t0, fadingAt, froze
        if not froze then fade(true) end
        if IsCutscenePlaying() then StopCutsceneImmediately() end
        M.scenes.finished(name, set)
        -- Their CLEANUP_MP_CUTSCENE. pd_core's unfix then parks a player on foot 180 m down for two frames
        -- (NETWORK_CONCEAL_PLAYER), which would undo the end warp done meanwhile: a few frames under the black.
        if NetworkIsInMpCutscene() then NetworkSetInMpCutscene(false, false) end
        for _ = 1, 5 do Wait(0) end
    else
        last.state = 'not loaded'
        M.scenes.dropped(set)
        ready()                                                 -- (so the others aren't held waiting for this one)
    end
    RemoveCutscene()
    if radio and GetVehiclePedIsIn(PlayerPedId(), false) == radio.veh then SetVehRadioStation(radio.veh, radio.station) end
    if inside then
        ClearFocus()
        UnpinInterior(inside)
    end
    for _, clone in ipairs(clones) do
        if DoesEntityExist(clone) then DeleteEntity(clone) end
    end
    performing = false
end

--- The drink on it (client/toast.lua): the crew in a scene of its own, black before and after.
function M.playToast(s, name, ready, go)
    last = { name = name, sid = s.sid, state = 'loading' }
    M.holdPlayer(true)
    local ok, err = pcall(perform, name, {}, members(s), ready, go, function() return M.state ~= nil and M.state.sid == s.sid end,
                          nil, nil, s.property)
    M.releasePlayer()
    if not ok then
        performing = false
        if IsCutscenePlaying() then StopCutsceneImmediately() end
        if NetworkIsInMpCutscene() then NetworkSetInMpCutscene(false, false) end
        RemoveCutscene()
        error(err, 0)
    end
    last.state = last.state == 'playing' and 'played' or last.state
end

-- ---- the end cutscene ------------------------------------------------------------------------------------------

--- Runs a cutscene's play function; an error in it lets the player go all the same: the controls, the picture, and the
--- server told, so nobody waits for this game.
local function safely(fn, told, ...)
    local ok, err = pcall(fn, ...)
    if ok then return end
    print(('^1[pd_mission] cutscene: %s^7'):format(tostring(err)))
    M.releasePlayer()
    if IsCutscenePlaying() then StopCutsceneImmediately() end
    if NetworkIsInMpCutscene() then NetworkSetInMpCutscene(false, false) end
    RemoveCutscene()
    performing = false
    SetEntityVisible(PlayerPedId(), true, false)
    if M.lastCutscene then M.lastCutscene.done = true end
    told()
    if not M.restoring then fade(false) end
end

--- The cashier gets to the alarm (client/crowd.lua: their MANAGE_MID_MISSION_CROWD_CONTROL_CUTSCENE): the scene without
--- the crew, who are where they were after it. done() whatever happens.
function M.crowdScene(s, scene, ped, begun, hit, done)
    CreateThread(function()
        last = { name = scene.name, sid = s.sid, state = 'loading', section = scene.section }
        M.lastCutscene = { mocap = true, name = scene.name }      -- (the HUD, the lines and the trackers wait for it)
        local place, attempt = M.place, s.attempt or 1
        local function on() return M.place == place and M.state ~= nil and M.state.sid == s.sid and M.state.phase == 'running' and (M.state.attempt or 1) == attempt end
        safely(function()
            M.holdPlayer(true)
            SetAudioFlag('AllowPainAndAmbientSpeechToPlayDuringCutscene', true)
            perform(scene.name, {}, {}, function() end, function() return true end, on,
                    { section = scene.section, handle = scene.handle, event = scene.event, ped = ped, begun = begun, hit = hit })
            SetAudioFlag('AllowPainAndAmbientSpeechToPlayDuringCutscene', false)
            M.releasePlayer()
            SetEntityVisible(PlayerPedId(), true, false)
            last.state = last.state == 'playing' and 'played' or last.state
            M.lastCutscene.done = true
            if M.place == place then fade(false) end
            done()
        end, done)
    end)
end

local function playEnd(s, scene)
    last = { name = scene.name, sid = s.sid, state = 'loading' }
    local before = GetEntityCoords(PlayerPedId())          -- where the run was passed: the cutscene moves what it animates
    local place = 0                                        -- this member's place among the crew, by server id
    local mine = GetPlayerServerId(PlayerId())
    for _, m in ipairs(members(s)) do
        if m.src < mine then place = place + 1 end
    end
    local function on() return M.state ~= nil and M.state.sid == s.sid end
    M.holdPlayer(true)                                     -- (no driving on behind the black screen while it loads)
    -- Their START_PRE_MOCAP_SPLASH: the flash and the sound of a mission passed, and the picture a moment longer.
    local splash, ms = M.scenes.splash(scene.name)
    if splash then
        AnimpostfxPlay('HeistLocate', 0, false)
        PlaySoundFrontend(-1, 'Mission_Pass_Notify', 'DLC_HEISTS_GENERAL_FRONTEND_SOUNDS', false)
        M.passHeard = M.runKey(s)                          -- (not again with the message after the scene: client/hud.lua)
        Wait(ms)
    end
    fade(true)
    AnimpostfxStopAll()
    M.flaresOut()
    perform(scene.name, scene.entities, members(s),
            function() TriggerServerEvent('pd_mission:server:endLoaded') end,
            function() return goSid == s.sid end, on, nil, scene.clear, s.property,
            s.wall and not s.more and function() M.freezeWall(s.wall) end or nil)      -- (the results come over its last picture)
    M.releasePlayer()
    local me = PlayerPedId()
    if not on() then                                       -- (the run closed meanwhile: the wall has put the player back)
        M.thawWall()
        SetEntityVisible(me, true, false)
        if not M.restoring then fade(false) end
        return
    end
    if s.watch then                                        -- (it hung 2 m under its bot: client/watch.lua holds it here)
        SetEntityCoordsNoOffset(me, before.x, before.y, before.z + 2.0, false, false, false)
        FreezeEntityPosition(me, true)
    else
        toGround(me, before, place)
        SetEntityVisible(me, true, false)
    end
    last.state = last.state == 'playing' and 'played' or last.state
    M.endSceneDone = M.runKey(s)
    TriggerServerEvent('pd_mission:server:endSeen')
    if s.wall and not s.more then                          -- (the results screen does; if it hasn't come in a while:)
        SetTimeout(12000, function()
            if M.state and M.state.sid == s.sid and not exports.pd_mission:celebrating() and not M.restoring then
                M.thawWall()
                fade(false)
            end
        end)
    elseif not s.more then fade(false) end                 -- (the next part's start brings the picture back)
end

CreateThread(function()
    while true do
        local s = M.state
        local scene = s and s.phase == 'passed' and M.mission and M.mission.endMocap
        if scene and played ~= M.runKey(s) then
            played, goSid = M.runKey(s), nil
            safely(playEnd, function()
                M.endSceneDone = M.runKey(s)
                TriggerServerEvent('pd_mission:server:endSeen')
            end, s, scene)
        end
        Wait(250)
    end
end)

-- ---- mid-mission mocaps ----------------------------------------------------------------------------------------

local function mocapData(index)
    for _, m in ipairs(M.mission and M.mission.mocaps or {}) do
        if m.index == index then return m end
    end
end

--- Their end warp for one of the cast (UPDATE_ON_PLAYER_EXIT_STATE, CUTSCENE_WARP_PED_TO_VEHICLE_COMMON): into its
--- seat of a mission vehicle, else (their WarpPlayersEnd bit, on foot) to its place. Returns the vehicle it went in.
local function endWarp(ped, w, bits)
    if not w or not DoesEntityExist(ped) or IsEntityDead(ped) then return nil end
    if (w.veh or -1) >= 0 and (w.seat or 0) > 0 then
        local veh = M.entity('vehicles', w.veh)
        if veh and IsVehicleDriveable(veh, false) then
            local seat = SEAT_PREF[w.seat]
            if seat and not IsVehicleSeatFree(veh, seat) and GetPedInVehicleSeat(veh, seat) ~= ped then seat = nil end
            if not seat then
                for n = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
                    if IsVehicleSeatFree(veh, n) then seat = n break end
                end
            end
            if seat then
                SetPedIntoVehicle(ped, veh, seat)
                return veh
            end
        end
    end
    local p = w.pos
    -- (indoors: out of whatever they sit in or are getting into first, else it comes along; found 2026-12-24, a bot's car
    -- on its roof in the bank)
    if bit(bits, BS_WARP_PLAYERS_END) and p and (p[1] ~= 0.0 or p[2] ~= 0.0)
       and GetInteriorAtCoords(p[1] + 0.0, p[2] + 0.0, p[3] + 1.0) ~= 0 then
        ClearPedTasksImmediately(ped)
    end
    if bit(bits, BS_WARP_PLAYERS_END) and p and (p[1] ~= 0.0 or p[2] ~= 0.0) and not IsPedInAnyVehicle(ped, true) then
        RequestCollisionAtCoord(p[1], p[2], p[3])
        -- (their places are on the ground, and the native stands a ped on what it is given)
        SetEntityCoords(ped, p[1] + 0.0, p[2] + 0.0, p[3] + 0.0, false, false, false, false)
        SetEntityHeading(ped, (w.heading or 0.0) + 0.0)
        if ped == PlayerPedId() then                       -- (their exit state: the camera behind the player)
            SetGameplayCamRelativeHeading(0.0)
            SetGameplayCamRelativePitch(0.0, 1.0)
        end
    end
end

-- Their special case for MPH_PRI_STA_MCS1 (the Casco out of its container, FM_Mission_Controller_Cutscene_2.sch:
-- RUN_MOCAP_CUTSCENE's casco camera, PROCESS_MOCAP_CUTSCENE's MOCAPPROG_CLEANUP and apply_force_to_caso_system):
-- the driver in third person sees the car roll out from a fixed, shaking camera on the deck, which hands back to the
-- gameplay camera once the car is 8 m out; steering, braking and getting out are held off till then, its top speed
-- is raised a quarter, and over the ship's edge it is pushed up at the front so it drops cleanly off the side.
local CASCO = {
    cam = vector3(871.636475, -2885.569092, 19.007753), rot = vector3(0.553330, -0.018307, -14.566518), fov = 39.489414,
    out = vector3(872.91, -2878.82, 18.41), outDist2 = 65.0,
    edgeA = vector3(878.38, -2898.845, 15.346), edgeB = vector3(864.98, -2898.745, 21.446), edgeW = 5.5,
    longestMs = 180000,             -- ours: a safety (theirs waits for the driver as long as it takes)
}

--- The gameplay camera back from the deck camera, quicker the faster the car is: 750 ms flat out, 3250 standing.
local function handBack(cam, veh)
    local unit = math.min(math.max(GetEntitySpeed(veh), 0.0), 13.0) / 13.0
    SetFollowVehicleCamViewMode(1)                         -- CAM_VIEW_MODE_THIRD_PERSON_MEDIUM
    SetGameplayCamRelativeHeading(0.0)
    RenderScriptCams(false, true, 750 + math.floor((1.0 - unit) * 2500.0 + 0.5), true, false)
    DestroyCam(cam, false)
end

local function cascoOut(veh)
    local ped = PlayerPedId()
    local cam
    local camContext = 1                                   -- CAM_VIEW_MODE_CONTEXT_IN_VEHICLE
    if GetCamViewModeForContext(camContext) ~= 4 then      -- (not first person: theirs leaves first person alone)
        cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', CASCO.cam.x, CASCO.cam.y, CASCO.cam.z, CASCO.rot.x,
                                  CASCO.rot.y, CASCO.rot.z, CASCO.fov, true, 2)
        PointCamAtEntity(cam, veh, 0.0, 0.0, 0.0, true)
        ShakeCam(cam, 'HAND_SHAKE', 0.1)
        RenderScriptCams(true, false, 0, true, false)
    end
    local casco = { cam = cam ~= nil }                      -- (`last` is another cutscene's by the time this ends)
    last.casco = casco
    CreateThread(function()
        local t0, pushed, step = GetGameTimer(), false, 0
        local held = true                                  -- their LBOOL7_PRISON_BREAK_CARGO_SCENE_TRIGGERED
        while (held or not pushed) and GetGameTimer() - t0 < CASCO.longestMs do
            ped = PlayerPedId()
            if not DoesEntityExist(veh) or not IsVehicleDriveable(veh, false) or IsEntityDead(ped) or not M.state then
                break
            end
            if held then
                DisableControlAction(0, 75, true)          -- INPUT_VEH_EXIT
                DisableControlAction(0, 72, true)          -- INPUT_VEH_BRAKE
                DisableControlAction(0, 59, true)          -- INPUT_VEH_MOVE_LR
                DisableControlAction(0, 0, true)           -- INPUT_NEXT_CAMERA (their DISABLE_CAMERA_VIEW_MODE_CYCLE)
                if GetEntitySpeed(veh) < 3.0 and GetPedInVehicleSeat(veh, -1) == ped then
                    BeginTextCommandDisplayHelp('HEIST_HELP_26')
                    EndTextCommandDisplayHelp(0, false, false, -1)
                end
                if NetworkHasControlOfEntity(veh) then ModifyVehicleTopSpeed(veh, 25.0) end
                local p = GetEntityCoords(ped)
                local d = p - CASCO.out
                if d.x * d.x + d.y * d.y + d.z * d.z > CASCO.outDist2 then
                    if cam then
                        handBack(cam, veh)
                        cam = nil
                    end
                    held = false
                    casco.handedBackMs = GetGameTimer() - t0
                end
            end
            if not pushed then
                if GetPedInVehicleSeat(veh, -1) ~= ped then
                    pushed = true                          -- (only the driver's game pushes it)
                elseif NetworkHasControlOfEntity(veh) then
                    local inEdge = IsEntityInAngledArea(veh, CASCO.edgeA.x, CASCO.edgeA.y, CASCO.edgeA.z, CASCO.edgeB.x,
                                                        CASCO.edgeB.y, CASCO.edgeB.z, CASCO.edgeW, false, true, 0)
                    if GetEntityCoords(veh).z < 13.0 then
                        pushed = true                      -- (off the ship some other way)
                    elseif step == 0 and inEdge or step == 1 then
                        ApplyForceToEntity(veh, 0, 0.0, 0.0, 4.5, 0.0, 1.2, 0.0, 0, true, true, true, false, true)
                        if step == 0 then step = 1 elseif not inEdge then pushed = true end
                        casco.pushes = (casco.pushes or 0) + 1
                    end
                end
            end
            Wait(0)
        end
        if cam then
            if DoesEntityExist(veh) then
                handBack(cam, veh)
            else
                RenderScriptCams(false, false, 0, true, false)
                DestroyCam(cam, false)
            end
        end
        if DoesEntityExist(veh) and NetworkHasControlOfEntity(veh) then
            ModifyVehicleTopSpeed(veh, 0.0)
            SetEntityProofs(veh, false, true, false, true, false, false, false, false)
        end
        casco.endedMs = GetGameTimer() - t0
    end)
end

--- The same drop off the ship's side with a bot at the wheel (client/bots.lua): straight out of the container and over the
--- edge, pushed as above. True while it is still aboard the ship, on the way out.
local SHIP_MIN, SHIP_MAX, OFF_SHIP = vector3(866.0, -2902.0, 13.0), vector3(880.0, -2866.0, 24.0), vector3(872.0, -2935.0, 5.1)
local botOff = {}                       -- the run (sid:attempt) -> when its driver was sent
function M.offShip(ped, veh)
    local s = M.state
    local d = s and s.net.vehicles and M.mission and M.mission.vehicles[1]
    if not d or not d.inObject or M.entity('vehicles', 0) ~= veh or s.root ~= 'QS6WYcjJFk2YxqYDMN8mjQ' then return false end
    local p = GetEntityCoords(veh)
    if p.x < SHIP_MIN.x or p.x > SHIP_MAX.x or p.y < SHIP_MIN.y or p.y > SHIP_MAX.y or p.z < SHIP_MIN.z then return false end
    local run = M.runKey(s)
    local sent = botOff[run]
    if sent and GetGameTimer() - sent > 20000 then return false end                -- (no use: the usual ways then)
    if sent then return true end
    botOff[run] = GetGameTimer()
    TaskVehicleDriveToCoord(ped, veh, OFF_SHIP.x, OFF_SHIP.y, OFF_SHIP.z, 18.0, 0, GetEntityModel(veh), 16777276, 3.0, 0.0)
    CreateThread(function()
        local t0, step = GetGameTimer(), 0
        ModifyVehicleTopSpeed(veh, 25.0)
        while GetGameTimer() - t0 < 20000 and DoesEntityExist(veh) and NetworkHasControlOfEntity(veh) and GetEntityCoords(veh).z > SHIP_MIN.z do
            local inEdge = IsEntityInAngledArea(veh, CASCO.edgeA.x, CASCO.edgeA.y, CASCO.edgeA.z, CASCO.edgeB.x,
                                                CASCO.edgeB.y, CASCO.edgeB.z, CASCO.edgeW, false, true, 0)
            if step == 0 and inEdge or step == 1 then
                ApplyForceToEntity(veh, 0, 0.0, 0.0, 4.5, 0.0, 1.2, 0.0, 0, true, true, true, false, true)
                step = inEdge and 1 or 2
            end
            Wait(0)
        end
        if DoesEntityExist(veh) and NetworkHasControlOfEntity(veh) then ModifyVehicleTopSpeed(veh, 0.0) end
    end)
    return true
end

local SPECIAL = { MPH_PRI_STA_MCS1 = cascoOut }

-- Their exit states for MPH_PRI_FIN_MCS2, the jump from the Velum (FM_Mission_Controller_Cutscene_2.sch): out of
-- the plane, at the end warp's place in the air (MP_1 20 m under it, MP_2 10 m, MP_3 at it), a parachute on and
-- falling (TASK_PARACHUTE). Ours: a bot past the three places takes one of theirs, 6 m aside per extra jumper.
local JUMP = 'MPH_PRI_FIN_MCS2'
local JUMP_DROP = { 20.0, 10.0, 0.0 }
local PARACHUTE = joaat('GADGET_PARACHUTE')

local function jumpOut(ped, scene, n)
    if not DoesEntityExist(ped) or IsEntityDead(ped) then return end
    local w = scene.players[n]
    local k = n
    if not w or not w.pos or (w.pos[1] == 0.0 and w.pos[2] == 0.0) then
        k = (n - 1) % #JUMP_DROP + 1
        w = scene.players[k]
    end
    if not w or not w.pos then return end
    local side = n > #JUMP_DROP and (n - #JUMP_DROP) * 6.0 or 0.0
    local h = math.rad((w.heading or 0.0) + 90.0)
    local at = vector3(w.pos[1] - math.sin(h) * side, w.pos[2] + math.cos(h) * side, w.pos[3] - (JUMP_DROP[k] or 0.0))
    if IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
    SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
    SetEntityHeading(ped, (w.heading or 0.0) + 0.0)
    GiveWeaponToPed(ped, PARACHUTE, 1, false, false)
    TaskParachute(ped, true, true)
    ForcePedAiAndAnimationUpdate(ped, true, true)
    if ped == PlayerPedId() then
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
    end
end

--- Too far off to be in it: brought to where it starts, under the black (their LBOOL2_ACTIVATE_MOCAP_CUTSCENE_WARP). Out
--- of a car first: some of these places are indoors.
local BROUGHT_MS = 6000
local function bringTo(ped, at)
    fade(true)
    if IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
    SetEntityCoords(ped, at[1] + 0.0, at[2] + 0.0, at[3] + 0.0, false, false, false, false)
    SetEntityHeading(ped, at[4] + 0.0)
    FreezeEntityPosition(ped, true)
    local since = GetGameTimer()
    repeat
        RequestCollisionAtCoord(at[1] + 0.0, at[2] + 0.0, at[3] + 0.0)
        Wait(0)
    until HasCollisionLoadedAroundEntity(ped) or GetGameTimer() - since > BROUGHT_MS
    FreezeEntityPosition(ped, false)
end

local function playMid(s, key, index, order, places, far)
    local scene = mocapData(index)
    if not scene then return end
    last = { name = scene.name, sid = s.sid, key = key, state = 'loading', order = order }
    M.lastCutscene = { mocap = true, name = scene.name, key = key }
    local mine = GetPlayerServerId(PlayerId())
    local slot
    for n, id in ipairs(places) do
        if id == mine then slot = n end
    end
    local me = PlayerPedId()
    local place, attempt = M.place, s.attempt or 1
    local function on() return M.place == place and M.state ~= nil and M.state.sid == s.sid and M.state.phase == 'running' and (M.state.attempt or 1) == attempt end
    -- (not the jump's plane: the server holds that one)
    M.holdPlayer(scene.name:upper() ~= JUMP)
    if bit(scene.bits, BS_REMOVE_FROM_VEH_START) then
        fade(true)
        if IsPedInAnyVehicle(me, false) then ClearPedTasksImmediately(me) end
    end
    local start = far and scene.starts and scene.starts[slot or 1]
    if start and (start[1] ~= 0.0 or start[2] ~= 0.0) then bringTo(me, start) end
    last.far = far
    perform(scene.name, scene.entities, castOf(s, order),
            function() TriggerServerEvent('pd_mission:server:mocapLoaded', key) end,
            function() return goKey == key end,
            on, nil, scene.clear, s.property)
    me = PlayerPedId()
    M.releasePlayer()
    if not on() then                                       -- (ended, failed or started again: whoever did that moves the player)
        SetEntityVisible(me, true, false)
        last.state = 'cut short'
        M.lastCutscene.done = true
        if M.place == place then fade(false) end
        return
    end
    local jump = scene.name:upper() == JUMP
    if jump and slot then jumpOut(me, scene, slot) end
    local veh = slot and not jump and endWarp(me, scene.players[slot], scene.bits)
    SetEntityVisible(me, true, false)
    last.slot, last.seat = slot, veh and true or false
    local special = SPECIAL[scene.name:upper()]
    if special and veh then special(veh) end
    last.state = last.state == 'playing' and 'played' or last.state
    TriggerServerEvent('pd_mission:server:mocapSeen', key)
    fade(false)
    M.lastCutscene.done = true
end

RegisterNetEvent('pd_mission:client:mocap', function(sid, key, index, order, places, far)
    local s = M.state
    if not s or s.sid ~= sid then return end
    CreateThread(function()
        safely(playMid, function() TriggerServerEvent('pd_mission:server:mocapSeen', key) end, s, key, index, order, places, far)
    end)
end)

--- The bots' end warp: every client is told, and the one that owns each bot's ped does it.
RegisterNetEvent('pd_mission:client:mocapWarp', function(sid, index, order)
    local s = M.state
    local scene = mocapData(index)
    if not s or s.sid ~= sid or not scene then return end
    -- the mission's people it puts in a vehicle (CUTSCENE_WARP_PLACED_PEDS_TO_VEHICLES: Avi, in the front of the boat)
    for _, w in ipairs(scene.peds or {}) do
        local ped = M.entity('peds', w.ped)
        if ped and NetworkHasControlOfEntity(ped) then endWarp(ped, w, 0) end
    end
    for n, id in ipairs(order) do
        if id < 0 and scene.name:upper() == JUMP then
            local ped = botPed(s, id)
            if ped ~= 0 and NetworkHasControlOfEntity(ped) then
                jumpOut(ped, scene, n)
                last.botWarps = last.botWarps or {}
                last.botWarps[tostring(id)] = 'jumped'
            end
        elseif id < 0 and n <= MAX_PLAYERS then
            local ped = botPed(s, id)
            if ped ~= 0 and NetworkHasControlOfEntity(ped) then
                -- (their RemoveFromVehStart takes the players out as it starts; a bot isn't in the cutscene's
                -- world, so it gets out here, before its end warp)
                if bit(scene.bits, BS_REMOVE_FROM_VEH_START) and IsPedInAnyVehicle(ped, false) then
                    ClearPedTasksImmediately(ped)
                end
                local veh = endWarp(ped, scene.players[n], scene.bits)
                local p = GetEntityCoords(ped)
                last.botWarps = last.botWarps or {}
                last.botWarps[tostring(id)] = veh and 'seat' or ('%.1f,%.1f,%.1f'):format(p.x, p.y, p.z)
            end
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if IsCutscenePlaying() then StopCutsceneImmediately() end
    if NetworkIsInMpCutscene() then NetworkSetInMpCutscene(false, false) end
    if DoesEntityExist(PlayerPedId()) then SetEntityVisible(PlayerPedId(), true, false) end
    if IsScreenFadedOut() then DoScreenFadeIn(0) end
end)

exports('devMocap', function() return last end)
