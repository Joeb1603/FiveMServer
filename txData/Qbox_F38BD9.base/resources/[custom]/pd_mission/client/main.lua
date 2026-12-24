-- The local player's side of a run: the state the server sends, the start, death, leaving.

M = { state = nil, mission = nil }

local FADE_MS = 500

local function serverId() return GetPlayerServerId(PlayerId()) end
M.serverId = serverId

RegisterNetEvent('pd_mission:client:state', function(state)
    if type(state) ~= 'table' then return end
    if not M.state or M.state.sid ~= state.sid or M.state.root ~= state.root then M.mission = Mission.load(state.root) end
    M.state = state
    M.changed = true
end)

--- FiveM's own wrappers drop the last argument of some natives, and the game then reads 0 for it. Found 2026-12-24: without
--- its warp time (-1, never) a ped sent somewhere on foot was put there after two seconds, 660 m off; and what a ped says is
--- heard by nobody else without its last one.
local SAY = 0x8E04FEDD28D42462                                    -- PLAY_PED_AMBIENT_SPEECH_NATIVE
function M.say(ped, line, params) Citizen.InvokeNative(SAY, ped, line, params, true) end

--- A phone to its ear (their mode 1, to call, which the wrapper leaves out).
function M.phones(ped) Citizen.InvokeNative(0xBD2A8EC3AF4DE7DB, ped, true, 1) end

--- A looping effect on an entity that everyone sees, in its own colours (the wrapper leaves out the colour: black).
function M.fxOn(name, entity, x, y, z, rx, ry, rz)
    return Citizen.InvokeNative(0x6F60E89A7B64EE1D, name, entity, x, y, z, rx, ry, rz, 1.0, false, false, false, 1.0, 1.0, 1.0, false,
                                Citizen.ResultAsInteger())
end

--- A vehicle put on the ground it is over, or up to 5 m under (their default, which the wrapper leaves out).
function M.toGround(veh) return Citizen.InvokeNative(0x49733E92263139D1, veh, 5.0) end

--- A run's attempt (a retry and a mission's second part are new ones), as a key.
function M.runKey(s) return ('%s:%s'):format(s.sid, s.attempt or 1) end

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
    if M.spectateOff then M.spectateOff() end   -- (a scene begins: who watched the crew is themself again first)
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
RegisterNetEvent('pd_mission:client:begin', function(_, at, attempt, retried, scene)
    M.place = M.place + 1
    local place = M.place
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
        if retried and not (LocalPlayer.state.pdMission and LocalPlayer.state.pdMission.watch) then
            SetEntityHealth(ped, GetEntityMaxHealth(ped))      -- a retry starts everyone alike, whoever had died
            SetPedArmour(ped, 100)
            ClearPedBloodDamage(ped)
        end
        ClearPlayerWantedLevel(PlayerId())
        if IsPedInAnyVehicle(ped, false) then ClearPedTasksImmediately(ped) end
        RequestCollisionAtCoord(at.x, at.y, at.z)
        SetEntityCoords(ped, at.x, at.y, at.z, false, false, false, false)
        SetEntityHeading(ped, at.w + 0.0)
        SetGameplayCamRelativeHeading(0.0)
        SetGameplayCamRelativePitch(0.0, 1.0)
        local t = GetGameTimer()
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() - t < 5000 do Wait(0) end
        Wait(300)
        if scene and M.place == place then M.retryScene(scene, FADE_MS) end
        if M.place ~= place then return end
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
