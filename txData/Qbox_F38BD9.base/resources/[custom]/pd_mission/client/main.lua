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

-- Who puts the player somewhere now: a number that goes up with every start, retry and end. A respawn or a cutscene
-- still under way compares it after each wait and leaves the player alone once it has changed.
M.place = 0

local EVOLVE_MS = 250
local evolved = {}
--- Changes a networked looping effect: every frame here, four times a second for everyone else. Each change that is sent
--- is a network event of its own, and one a frame fills the game's pool of 510 in seconds: it crashes.
function M.evolve(fx, name, value)
    SetParticleFxLoopedEvolution(fx, name, value + 0.0, true)
    local now = GetGameTimer()
    if now < (evolved[name] or 0) then return end
    evolved[name] = now + EVOLVE_MS
    SetParticleFxLoopedEvolution(fx, name, value + 0.0, false)
end

--- The screen to black, whatever fade is running (one asked for during a fade in can be lost), 3 s at most.
function M.black()
    local t = GetGameTimer()
    while not IsScreenFadedOut() and GetGameTimer() - t < 3000 do
        if not IsScreenFadingOut() then DoScreenFadeOut(FADE_MS) end
        Wait(0)
    end
end

--- Is this ped one of the crew (a player, or a bot of ours), and alive?
function M.crewPed(ped)
    if not ped or ped == 0 or not DoesEntityExist(ped) or IsPedDeadOrDying(ped, true) then return false end
    return (IsPedAPlayer(ped) or Entity(ped).state.pdBot ~= nil) and true or false
end

-- The player held for a cutscene, from its first fade to its last: no controls, no HUD, can't be hurt, and their
-- vehicle (when they drive it) stopped where it is; an aircraft goes on at its speed after.
local held
function M.holdPlayer(withVehicle)
    if held then return end
    local ped = PlayerPedId()
    held = {}
    SetEntityInvincible(ped, true)
    local veh = GetVehiclePedIsIn(ped, false)
    if withVehicle and veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped and NetworkHasControlOfEntity(veh)
        and not IsEntityPositionFrozen(veh) then
        held.veh, held.air = veh, IsEntityInAir(veh) and GetEntityVelocity(veh) or nil
        FreezeEntityPosition(veh, true)
    end
    CreateThread(function()
        while held do
            DisableAllControlActions(0)
            EnableControlAction(0, 249, true)          -- (push to talk)
            HideHudAndRadarThisFrame()
            Wait(0)
        end
    end)
end

--- Only the vehicle let go again (a cutscene is about to animate it).
function M.freeHeldVehicle()
    if not held or not held.veh then return end
    if DoesEntityExist(held.veh) then
        FreezeEntityPosition(held.veh, false)
        if held.air then SetEntityVelocity(held.veh, held.air.x, held.air.y, held.air.z) end
    end
    held.veh = nil
end

function M.releasePlayer()
    if not held then return end
    M.freeHeldVehicle()
    held = nil
    if not (M.state and M.state.watch) then SetEntityInvincible(PlayerPedId(), false) end
end

AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then M.releasePlayer() end end)

--- The start: under a black screen, to the team's start, ground loaded, then the picture back. The server's rules wait
--- for it (Session:holding).
RegisterNetEvent('pd_mission:client:begin', function(_, at, attempt)
    M.place = M.place + 1
    CreateThread(function()
        M.black()
        local ped = PlayerPedId()
        if IsEntityDead(ped) then                      -- a retry after dying: back on their feet first
            NetworkResurrectLocalPlayer(at.x, at.y, at.z, at.w + 0.0, true, false)
            ped = PlayerPedId()
            SetEntityHealth(ped, GetEntityMaxHealth(ped))
            ClearPedBloodDamage(ped)
            if GetResourceState('pd_core') == 'started' then exports.pd_core:respawnDone() end
            TriggerServerEvent('pd_mission:server:respawned')
        end
        if (attempt or 1) > 1 and not (LocalPlayer.state.pdMission and LocalPlayer.state.pdMission.watch) then
            SetEntityHealth(ped, GetEntityMaxHealth(ped))      -- a retry starts everyone alike, whoever had died
            SetPedArmour(ped, 100)
        end
        ClearPlayerWantedLevel(PlayerId())
        if IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
        RequestCollisionAtCoord(at.x, at.y, at.z)
        SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
        SetEntityHeading(ped, at.w + 0.0)
        local t = GetGameTimer()
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() - t < 5000 do Wait(0) end
        Wait(300)
        TriggerServerEvent('pd_mission:server:arrived', attempt or 1)
        DoScreenFadeIn(FADE_MS)
    end)
end)

RegisterNetEvent('pd_mission:client:ended', function(sid, why)
    M.place = M.place + 1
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
-- on(): is the run still on. Cut short when it isn't: the picture goes back to the player at once.
local function playShots(shots, on)
    local ped = PlayerPedId()
    FreezeEntityPosition(ped, true)
    local cams = {}
    local function hold(ms)
        local t = GetGameTimer()
        while GetGameTimer() - t < ms and on() do Wait(0) end
    end
    for n, shot in ipairs(shots) do
        if not on() then break end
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
            while not IsNewLoadSceneLoaded() and GetGameTimer() - t < 4000 and on() do Wait(0) end
            NewLoadSceneStop()
        end
        SetCamActive(a, true)
        M.inShots = true
        RenderScriptCams(true, false, 0, true, false)
        if n == 1 then DoScreenFadeIn(FADE_MS) end
        local ms = math.max(shot.ms or 0, 500)
        SetCamActiveWithInterp(b, a, ms, 0, 0)
        local last = n == #shots
        hold(last and math.max(ms - FADE_MS, 0) or ms)
        if last and on() then M.black() end
    end
    RenderScriptCams(false, false, 0, true, false)
    M.inShots = nil
    for _, cam in ipairs(cams) do DestroyCam(cam, false) end
    ClearFocus()
    FreezeEntityPosition(ped, false)
end

RegisterNetEvent('pd_mission:client:cutscene', function(rule, index)
    CreateThread(function()
        local cut = M.mission and M.mission.cutscenes and M.mission.cutscenes[index]
        M.lastCutscene = { rule = rule, index = index, name = cut and cut.name, shots = cut and #cut.shots or 0 }
        local mine = M.place
        local function on() return M.place == mine and M.state ~= nil and M.state.phase == 'running' end
        M.holdPlayer(true)
        M.hideText, M.hideBars = true, true
        M.black()
        local ok, err = pcall(function()
            if cut and #cut.shots > 0 then playShots(cut.shots, on) elseif on() then Wait(1500) end
        end)
        if not ok then print(('^1[pd_mission] cutscene: %s^7'):format(tostring(err))) end
        M.releasePlayer()
        M.hideText, M.hideBars = nil, nil
        M.lastCutscene.done = true
        TriggerServerEvent('pd_mission:server:cutsceneSeen', rule)
        if M.place == mine then DoScreenFadeIn(FADE_MS) end      -- (else whoever moves the player now has the screen)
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
