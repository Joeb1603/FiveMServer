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
    end
    M.lastEnd = { sid = sid, why = why }
end)

-- Their scripted cutscenes (camera shots) come with M1.6: a short fade stands in for now.
RegisterNetEvent('pd_mission:client:cutscene', function(rule)
    CreateThread(function()
        DoScreenFadeOut(FADE_MS)
        while not IsScreenFadedOut() do Wait(0) end
        Wait(1500)
        DoScreenFadeIn(FADE_MS)
    end)
    M.lastCutscene = rule
end)

AddEventHandler('pd_core:client:localPlayerDied', function()
    if M.state and M.state.phase == 'running' then TriggerServerEvent('pd_mission:server:died') end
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
