-- The mission's end cutscene (their end mocap: the Fleeca finale's MPH_TUT_EXT, the Cargobob carrying the Kuruma
-- off). When the run is passed each member's client plays it, before the big message: the picture goes
-- black, the cutscene is loaded (then held until the server says every member has it loaded, so all start together), the mission's own vehicles and peds it names are handed to it under their
-- handles (MPH_Heli, MPH_Car), every member is in it as a local copy of their ped (MP_1, MP_2..., as their heist
-- cutscenes take them: tools/heist/PLAN.md "Mocap probe"), it plays, the picture goes black again, and the player
-- is stood on the ground under where they were (the run's vehicles are about to go). Then the server is told,
-- and closes the run once everyone has seen it.

local FADE_MS = 500
local LOAD_MS = 15000
local ANIMATE, DONT_ANIMATE = 0, 3              -- their CU_ANIMATE_EXISTING_SCRIPT_ENTITY / CU_DONT_ANIMATE_ENTITY
local PED_OPTIONS = 67                          -- ignore the model name, keep blood (their heist cutscenes' flags)
local MAX_PLAYERS = 4
local GO_WAIT_MS = 15000                        -- the longest to wait for the server's go (it sends one by 10 s)
local played                                    -- the sid whose end cutscene this client has played
local goSid                                     -- the sid the server has said "go" for
local last = {}

RegisterNetEvent('pd_mission:client:endGo', function(sid) goSid = sid end)

local function fade(out)
    if out then DoScreenFadeOut(FADE_MS) else DoScreenFadeIn(FADE_MS) end
    local t = GetGameTimer()
    while (out and not IsScreenFadedOut() or not out and not IsScreenFadedIn()) and GetGameTimer() - t < 2000 do Wait(0) end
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
            if st and st.sid == s.sid then list[#list + 1] = { ped = GetPlayerPed(player), team = st.team or 0, src = src } end
        end
    end
    -- The run's bots are crew in it too (client/bots.lua; never counted for where a player stands after).
    for _, info in pairs(s.bots or {}) do
        local ped = info.net and NetworkDoesNetworkIdExist(info.net) and NetworkGetEntityFromNetworkId(info.net)
        if ped and ped ~= 0 and DoesEntityExist(ped) and not info.dead then
            list[#list + 1] = { ped = ped, team = info.team or 0, src = math.huge, bot = true }
        end
    end
    table.sort(list, function(a, b)
        if a.team ~= b.team then return a.team < b.team end
        return (a.bot and 1 or 0) < (b.bot and 1 or 0)
    end)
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

local function play(s, scene)
    last = { name = scene.name, sid = s.sid, state = 'loading' }
    local before = GetEntityCoords(PlayerPedId())          -- where the run was passed: the cutscene moves what it animates
    fade(true)
    RequestCutscene(scene.name, 8)
    local t = GetGameTimer()
    -- The crew slots keep the looks of the peds registered to them: their SET_PLAYER_COMPONENTS_FOR_CUTSCENE
    -- (CES_DONT_STREAM_AND_APPLY_VARIATIONS on each MP_n while it streams). Found 2026-11-21: without it the
    -- cutscene dressed the player and the bot in its own white T-shirts, the bot without its hair.
    local flagged = false
    while not HasCutsceneLoaded() and GetGameTimer() - t < LOAD_MS do
        if not flagged and CanRequestAssetsForCutsceneEntity() then
            for slot = 1, MAX_PLAYERS do SetCutsceneEntityStreamingFlags('MP_' .. slot, 0, 1) end
            flagged = true
        end
        Wait(0)
    end
    last.flagged = flagged
    local me = PlayerPedId()
    local clones = {}
    local place = 0                                        -- this member's place among the crew, by server id
    local mine = GetPlayerServerId(PlayerId())
    for _, m in ipairs(members(s)) do
        if m.src < mine then place = place + 1 end
    end
    if HasCutsceneLoaded() then
        NetworkSetInMpCutscene(true, true)
        for _, e in ipairs(scene.entities or {}) do
            local kind = e.type == 1 and 'vehicles' or e.type == 0 and 'peds' or e.type == 2 and 'objects'
            local entity = kind and M.entity(kind, e.index)
            if entity then
                if IsEntityAttached(entity) then DetachEntity(entity, false, false) end
                RegisterEntityForCutscene(entity, e.handle, ANIMATE, 0, 0)
            end
        end
        local list = members(s)
        for slot = 1, MAX_PLAYERS do
            local m = list[slot]
            if m and DoesEntityExist(m.ped) then
                local clone = ClonePed(m.ped, false, false, true)
                clones[#clones + 1] = clone
                RegisterEntityForCutscene(clone, 'MP_' .. slot, ANIMATE, 0, PED_OPTIONS)
            else
                RegisterEntityForCutscene(0, 'MP_' .. slot, DONT_ANIMATE, 0, PED_OPTIONS)
            end
        end
        SetEntityVisible(me, false, false)
        -- Everyone starts together: loaded, tell the server, and wait (still black) for its go to every member.
        TriggerServerEvent('pd_mission:server:endLoaded')
        t = GetGameTimer()
        while goSid ~= s.sid and GetGameTimer() - t < GO_WAIT_MS and M.state and M.state.sid == s.sid do Wait(0) end
        last.waitedMs = GetGameTimer() - t
        StartCutscene(0)
        t = GetGameTimer()
        while not IsCutscenePlaying() and GetGameTimer() - t < 5000 do Wait(0) end
        last.state, last.duration = IsCutscenePlaying() and 'playing' or 'did not start', GetCutsceneTotalDuration()
        last.startedNet = GetNetworkTimeAccurate()          -- the session's shared clock: compare across members
        fade(false)
        local t0, duration = GetGameTimer(), GetCutsceneTotalDuration()
        -- (cut short if the run closes meanwhile: a dev end, the last member leaving)
        while IsCutscenePlaying() and GetGameTimer() - t0 < duration + 5000 and M.state and M.state.sid == s.sid do
            for _, player in ipairs(GetActivePlayers()) do                     -- the real players stay out of the picture
                if player ~= PlayerId() then SetEntityLocallyInvisible(GetPlayerPed(player)) end
            end
            for _, m in ipairs(list) do                                        -- and the bots (their copies play)
                if m.bot and DoesEntityExist(m.ped) then SetEntityLocallyInvisible(m.ped) end
            end
            HideHudAndRadarThisFrame()
            Wait(0)
        end
        last.ran = GetGameTimer() - t0
        fade(true)
        if IsCutscenePlaying() then StopCutsceneImmediately() end
        NetworkSetInMpCutscene(false, false)
    else
        last.state = 'not loaded'
        TriggerServerEvent('pd_mission:server:endLoaded')       -- (so the others aren't held waiting for this one)
    end
    RemoveCutscene()
    for _, clone in ipairs(clones) do
        if DoesEntityExist(clone) then DeleteEntity(clone) end
    end
    me = PlayerPedId()
    toGround(me, before, place)
    SetEntityVisible(me, true, false)
    last.state = last.state == 'playing' and 'played' or last.state
    M.endSceneDone = s.sid
    TriggerServerEvent('pd_mission:server:endSeen')
    fade(false)
end

CreateThread(function()
    while true do
        local s = M.state
        local scene = s and s.phase == 'passed' and M.mission and M.mission.endMocap
        if scene and played ~= s.sid then
            played = s.sid
            play(s, scene)
        end
        Wait(250)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if IsCutscenePlaying() then StopCutsceneImmediately() end
    if DoesEntityExist(PlayerPedId()) then SetEntityVisible(PlayerPedId(), true, false) end
    if IsScreenFadedOut() then DoScreenFadeIn(0) end
end)

exports('devMocap', function() return last end)
