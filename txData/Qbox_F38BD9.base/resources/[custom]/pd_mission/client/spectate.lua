-- Watching the rest of the crew (their heist spectate, net_spectator_cam.sch PROCESS_HEIST_SPECTATE and the
-- Interaction Menu's "Spectate Crew"): on the rules that allow it (`spectate` in the mission data: a team done with
-- its own part, waiting for the others) a player who stands somewhere safe picks one of the crew in the menu. Their own
-- ped is hidden, frozen and can't be hurt meanwhile; left / right change who is watched, Backspace leaves after a
-- question. It ends by itself with the rule, the run, the player's death or the watched one leaving.

local FADE_MS = 500
local FIND_MS = 8000                -- how long the watched one may take to stream in
local ASK_MS = 500                  -- (someone across the map isn't on this client: the server says where they are)

local watching                      -- { id, ped, waypoint, veh }
local whereAt = {}                  -- id -> their place, as the server last said it

local function allowed()
    local s = M.state
    local team = s and s.phase == 'running' and not s.watch and M.mission and M.mission.teams[s.team + 1]
    return team and s.rule and team.spectate[s.rule + 1] == true or false
end

--- Everybody else on the run, bots too: { id, name, dead }.
local function crew()
    local out, me = {}, GetPlayerServerId(PlayerId())
    local s = M.state
    for who in pairs(s.crew or {}) do
        local id = tonumber(who)
        if id ~= me then
            local player = GetPlayerFromServerId(id)
            out[#out + 1] = { id = id, name = s.names and s.names[who] or player ~= -1 and GetPlayerName(player) or ('Player %d'):format(id) }
        end
    end
    for id, b in pairs(s.bots or {}) do out[#out + 1] = { id = tonumber(id), name = b.name, dead = b.dead } end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

local function pedOf(id)
    if id >= 0 then
        local player = GetPlayerFromServerId(id)
        local ped = player ~= -1 and GetPlayerPed(player) or 0
        return ped ~= 0 and DoesEntityExist(ped) and ped or nil
    end
    local b = M.state and M.state.bots and M.state.bots[tostring(id)]
    local ped = b and b.net and NetworkDoesNetworkIdExist(b.net) and NetworkGetEntityFromNetworkId(b.net) or 0
    return ped ~= 0 and DoesEntityExist(ped) and ped or nil
end

--- Their IS_SAFE_TO_USE_HEIST_SPECTATE, as the menu words it: nil when safe.
local function unsafe()
    local ped = PlayerPedId()
    if GetPlayerWantedLevel(PlayerId()) > 0 then return 'PIM_HHEIS3' end
    if IsEntityInWater(ped) or IsPedInMeleeCombat(ped) or IsEntityDead(ped) then return 'PIM_HHEIS2' end
    if GetEntitySpeed(ped) > 3.0 or IsEntityInAir(ped) then return 'PIM_HHEIS1' end
end

local function hide(on)
    local ped = PlayerPedId()
    if on then
        local veh = GetVehiclePedIsIn(ped, false)
        if veh ~= 0 then watching.veh = veh end
        SetEntityVisible(ped, false, false)
        SetEntityInvincible(ped, true)
        FreezeEntityPosition(veh ~= 0 and veh or ped, true)
    else
        SetEntityVisible(ped, true, false)
        SetEntityInvincible(ped, false)
        FreezeEntityPosition(ped, false)
        if watching.veh and DoesEntityExist(watching.veh) and NetworkHasControlOfEntity(watching.veh) then
            FreezeEntityPosition(watching.veh, false)
        end
    end
end

--- Bring the picture to somebody (the screen is black): the world loaded round them, then the game's spectator camera.
local function show(id)
    if not watching then return false end
    if watching.ped then NetworkSetInSpectatorMode(false, watching.ped) end
    watching.id, watching.ped = id, nil
    local till, asked = GetGameTimer() + FIND_MS, 0
    whereAt[id] = nil
    while watching and GetGameTimer() < till and allowed() do
        local ped = pedOf(id)
        local at = ped and GetEntityCoords(ped) or whereAt[id]
        if at then SetFocusPosAndVel(at.x, at.y, at.z, 0.0, 0.0, 0.0) end
        if ped then
            RequestCollisionAtCoord(at.x, at.y, at.z)
            SetFocusEntity(ped)
            NetworkSetInSpectatorMode(true, ped)
            watching.ped = ped
            Wait(500)
            return watching ~= nil
        end
        if GetGameTimer() - asked > ASK_MS then
            asked = GetGameTimer()
            TriggerServerEvent('pd_mission:server:spectateAt', id)
        end
        Wait(0)
    end
    return false
end

RegisterNetEvent('pd_mission:client:spectateAt', function(id, x, y, z) whereAt[id] = vector3(x, y, z) end)

local function black()
    DoScreenFadeOut(FADE_MS)
    while not IsScreenFadedOut() do Wait(0) end
end

--- A cutscene has begun, or the run's ending is about to: the screen is the scene's.
local function sceneOn()
    local s = M.state
    return M.lastCutscene ~= nil and not M.lastCutscene.done
        or s ~= nil and s.phase == 'passed' and M.mission ~= nil and M.mission.endMocap and M.endSceneDone ~= M.runKey(s) or false
end

--- Back to themself: all of it at once.
local function restore()
    if watching.ped then NetworkSetInSpectatorMode(false, watching.ped) end
    NetworkSetInSpectatorMode(false, PlayerPedId())
    ClearFocus()
    hide(false)
    SetMinimapBlockWaypoint(false)
    if watching.waypoint then SetNewWaypoint(watching.waypoint.x, watching.waypoint.y) end
    watching = nil
end

local function leave()
    if not watching then return end
    local s = M.state
    if sceneOn() or not s or s.phase ~= 'running' then           -- (a scene or the run's end does its own fades)
        restore()
        if not sceneOn() and IsScreenFadedOut() then DoScreenFadeIn(FADE_MS) end
        return
    end
    if not IsScreenFadedOut() then black() end
    if not watching then return end                              -- (a scene began meanwhile)
    restore()
    Wait(FADE_MS)
    if not sceneOn() then DoScreenFadeIn(FADE_MS) end
end

function M.spectateOff()
    if watching then restore() end
end

--- Next (1) or last (-1) of the crew.
local function other(step)
    local list = crew()
    if #list < 2 then return end
    local n = 1
    for k, c in ipairs(list) do if c.id == watching.id then n = k end end
    black()
    if not show(list[(n - 1 + step) % #list + 1].id) or sceneOn() then leave() return end
    DoScreenFadeIn(FADE_MS)
end

local function buttons()
    local sf = RequestScaleformMovie('instructional_buttons')
    if not HasScaleformMovieLoaded(sf) then return end
    local function call(name, ...)
        BeginScaleformMovieMethod(sf, name)
        for _, v in ipairs({ ... }) do
            if type(v) == 'number' then ScaleformMovieMethodAddParamInt(v) else ScaleformMovieMethodAddParamTextureNameString(v) end
        end
        EndScaleformMovieMethod()
    end
    call('CLEAR_ALL')
    call('SET_DATA_SLOT', 0, GetControlInstructionalButton(2, 202, true), GetLabelText('HUD_INPUT69'))
    call('SET_DATA_SLOT', 1, GetControlInstructionalButton(2, 190, true), GetLabelText('HUD_SPECDN'))
    call('DRAW_INSTRUCTIONAL_BUTTONS')
    DrawScaleformMovieFullscreen(sf, 255, 255, 255, 255, 0)
end

local function watch(id)
    if watching or not allowed() or unsafe() then return end
    black()
    if sceneOn() then return end
    watching = { id = id }
    if IsWaypointActive() then watching.waypoint = GetBlipInfoIdCoord(GetFirstBlipInfoId(8)) end
    SetWaypointOff()
    SetMinimapBlockWaypoint(true)
    hide(true)
    if not show(id) or sceneOn() then leave() return end
    DoScreenFadeIn(FADE_MS)
    local asking = false
    while watching do
        DisableAllControlActions(0)
        DisableAllControlActions(2)
        for _, c in ipairs({ 1, 2, 199, 200, 245, 249 }) do EnableControlAction(0, c, true) end    -- look, pause, chat, talk
        local ped = pedOf(watching.id)
        if not allowed() or IsEntityDead(PlayerPedId()) or sceneOn() then break end
        if not ped then                                    -- (gone from this game: found again, or they left)
            black()
            if not watching or not show(watching.id) or sceneOn() then break end
            DoScreenFadeIn(FADE_MS)
        elseif ped ~= watching.ped then                    -- a new ped of theirs (they came back from a death)
            NetworkSetInSpectatorMode(false, watching.ped)
            SetFocusEntity(ped)
            NetworkSetInSpectatorMode(true, ped)
            watching.ped = ped
        end
        if asking then
            SetWarningMessageWithHeader('SPEC_LEAVE', 'SPEC_SURE', 20, '', false, -1, '', '', true, 0)       -- yes / no
            if IsDisabledControlJustPressed(2, 201) then
                PlaySoundFrontend(-1, 'SELECT', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
                break
            elseif IsDisabledControlJustPressed(2, 202) then
                PlaySoundFrontend(-1, 'CANCEL', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
                asking = false
            end
        else
            buttons()
            if IsDisabledControlJustPressed(2, 202) and not IsPauseMenuActive() then
                PlaySoundFrontend(-1, 'CANCEL', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
                asking = true
            elseif IsDisabledControlJustPressed(2, 190) then
                other(1)
            elseif IsDisabledControlJustPressed(2, 189) then
                other(-1)
            end
        end
        Wait(0)
    end
    leave()
end

--- For the Interaction Menu: nil when the rule doesn't allow it, else the crew and why it can't be used now.
exports('spectateCrew', function()
    if not allowed() then return nil end
    return { crew = crew(), why = unsafe() }
end)
exports('spectate', function(id) CreateThread(function() watch(id) end) end)
exports('devSpectate', function() return watching and { id = watching.id, ped = watching.ped } or nil end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() or not watching then return end
    NetworkSetInSpectatorMode(false, PlayerPedId())
    ClearFocus()
    hide(false)
    SetMinimapBlockWaypoint(false)
    DoScreenFadeIn(0)
end)

-- "When stationary in a safe location use the Interaction Menu to spectate other players": once as such a rule comes
-- up after one that didn't allow it, for 15 s.
CreateThread(function()
    local was = false
    while true do
        local now = allowed()
        if now and not was and #crew() > 0 then
            BeginTextCommandDisplayHelp('HSPECHELP')
            EndTextCommandDisplayHelp(0, false, true, 15000)
        end
        was = now
        Wait(500)
    end
end)
