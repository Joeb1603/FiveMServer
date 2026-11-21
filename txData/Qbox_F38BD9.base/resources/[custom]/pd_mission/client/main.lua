-- The local player's side of a run: the state the server sends, the start, death, leaving.

M = { state = nil, mission = nil }

local FADE_MS = 500

local function serverId() return GetPlayerServerId(PlayerId()) end
M.serverId = serverId

RegisterNetEvent('pd_mission:client:state', function(state)
    if type(state) ~= 'table' then return end
    if not M.state or M.state.sid ~= state.sid then M.mission = Mission.load(state.root) end
    M.state = state
    M.changed = true
end)

--- The start: under a black screen, to the team's start, ground loaded, then the picture back.
RegisterNetEvent('pd_mission:client:begin', function(sid, at)
    CreateThread(function()
        DoScreenFadeOut(FADE_MS)
        while not IsScreenFadedOut() do Wait(0) end
        local ped = PlayerPedId()
        if IsEntityDead(ped) then                      -- a retry after dying: back on their feet first
            NetworkResurrectLocalPlayer(at.x, at.y, at.z, at.w + 0.0, true, false)
            ped = PlayerPedId()
            SetEntityHealth(ped, GetEntityMaxHealth(ped))
            ClearPedBloodDamage(ped)
            if GetResourceState('pd_core') == 'started' then exports.pd_core:respawnDone() end
            TriggerServerEvent('pd_mission:server:respawned')
        end
        ClearPlayerWantedLevel(PlayerId())
        if IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
        RequestCollisionAtCoord(at.x, at.y, at.z)
        SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
        SetEntityHeading(ped, at.w + 0.0)
        local t = GetGameTimer()
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() - t < 5000 do Wait(0) end
        Wait(300)
        DoScreenFadeIn(FADE_MS)
        M.begunSid = sid
    end)
end)

RegisterNetEvent('pd_mission:client:ended', function(sid, why)
    if M.state and M.state.sid == sid then
        M.state, M.mission, M.changed = nil, nil, true
        -- Their MC_SCRIPT_CLEANUP: the player leaves the mission with no wanted level, passed or failed (found
        -- 2026-11-21: after the Fleeca getaway failed, both players came out with the two stars its rule had forced).
        ClearPlayerWantedLevel(PlayerId())
        SetPlayerWantedLevelNow(PlayerId(), false)
    end
    M.lastEnd = { sid = sid, why = why }
end)

-- Their scripted cutscenes: the mission's camera shots, one after the other, each moving from its start to its end
-- over its time. The switch to the first shot and back to the player happens under a black screen, and the
-- map around a far-off shot is loaded before it is shown. One with no shots is a short fade.
local function playShots(shots)
    local ped = PlayerPedId()
    FreezeEntityPosition(ped, true)
    SetEntityInvincible(ped, true)
    local cams = {}
    for n, shot in ipairs(shots) do
        local from, to = Mission.vec(shot.from), Mission.vec(shot.to)
        local rotFrom, rotTo = Mission.vec(shot.rotFrom), Mission.vec(shot.rotTo)
        local a = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', from.x, from.y, from.z, rotFrom.x, rotFrom.y, rotFrom.z, (shot.fov or 50.0) + 0.0, false, 2)
        local b = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', to.x, to.y, to.z, rotTo.x, rotTo.y, rotTo.z,
                                      ((shot.fovTo or 0) > 0 and shot.fovTo or shot.fov or 50.0) + 0.0, false, 2)
        cams[#cams + 1], cams[#cams + 2] = a, b
        SetFocusPosAndVel(from.x, from.y, from.z, 0.0, 0.0, 0.0)
        if n == 1 then
            local t = GetGameTimer()
            NewLoadSceneStart(from.x, from.y, from.z, 0.0, 0.0, 0.0, 60.0, 0)
            while not IsNewLoadSceneLoaded() and GetGameTimer() - t < 4000 do Wait(0) end
            NewLoadSceneStop()
        end
        SetCamActive(a, true)
        RenderScriptCams(true, false, 0, true, false)
        if n == 1 then DoScreenFadeIn(FADE_MS) end
        local ms = math.max(shot.ms or 0, 500)
        SetCamActiveWithInterp(b, a, ms, 0, 0)
        local last = n == #shots
        Wait(last and math.max(ms - FADE_MS, 0) or ms)
        if last then
            DoScreenFadeOut(FADE_MS)
            while not IsScreenFadedOut() do Wait(0) end
        end
    end
    RenderScriptCams(false, false, 0, true, false)
    for _, cam in ipairs(cams) do DestroyCam(cam, false) end
    ClearFocus()
    FreezeEntityPosition(ped, false)
    SetEntityInvincible(ped, false)
end

RegisterNetEvent('pd_mission:client:cutscene', function(rule, index)
    CreateThread(function()
        local cut = M.mission and M.mission.cutscenes and M.mission.cutscenes[index]
        M.lastCutscene = { rule = rule, index = index, name = cut and cut.name, shots = cut and #cut.shots or 0 }
        DoScreenFadeOut(FADE_MS)
        while not IsScreenFadedOut() do Wait(0) end
        if cut and #cut.shots > 0 then
            playShots(cut.shots)
        else
            Wait(1500)
        end
        DoScreenFadeIn(FADE_MS)
        M.lastCutscene.done = true
    end)
end)

--- What killed the local player, for the server's log: a player (their server id), a mission ped (its index), or
--- another ped or vehicle (its model), and the weapon.
local function killer(ped)
    local by, how = GetPedSourceOfDeath(ped), GetPedCauseOfDeath(ped)
    local out = { weapon = how }
    if by == 0 or not DoesEntityExist(by) then return out end
    if by == ped then out.self = true return out end
    if IsEntityAVehicle(by) and GetPedInVehicleSeat(by, -1) ~= 0 then by = GetPedInVehicleSeat(by, -1) end
    if IsPedAPlayer(by) then
        out.player = GetPlayerServerId(NetworkGetPlayerIndexFromPed(by))
    else
        local bag = Entity(by).state.pdMission
        out.mission = bag and bag.kind == 'peds' and bag.i or nil
        out.model = GetEntityModel(by)
    end
    return out
end

AddEventHandler('pd_core:client:localPlayerDied', function()
    if M.state and M.state.phase == 'running' then TriggerServerEvent('pd_mission:server:died', killer(PlayerPedId())) end
end)

--- An entity of the run on this client (0-based index), or nil while it isn't streamed in here.
function M.entity(kind, i)
    local net = M.state and M.state.net[kind] and M.state.net[kind][tostring(i)]
    if not net or not NetworkDoesNetworkIdExist(net) then return nil end
    local e = NetworkGetEntityFromNetworkId(net)
    return e ~= 0 and DoesEntityExist(e) and e or nil
end

exports('devState', function()
    return { state = M.state, hud = M.hudText, blips = M.blipCount, lastEnd = M.lastEnd, cutscene = M.lastCutscene,
             respawns = M.respawns or 0 }
end)
