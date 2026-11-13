-- DEV: pd_clothing edge cases. Set EDGE_CASE before running: 'death', 'far', 'wanted', 'state'.
local function state()
    local ped = PlayerPedId()
    return {
        session = exports.pd_clothing:devState().inSession,
        frozen = IsEntityPositionFrozen(ped),
        scriptCam = not IsGameplayCamRendering(),
        fadedOut = IsScreenFadedOut(),
        invBusy = LocalPlayer.state.invBusy == true,
        invincible = GetPlayerInvincible(PlayerId()),
        dead = IsEntityDead(ped),
        coords = GetEntityCoords(ped),
    }
end

local function enterBinco()
    local ped = PlayerPedId()
    SetEntityCoords(ped, 425.30, -807.06, 29.49)
    Wait(1500)
    TriggerEvent('pd_clothing:client:devEnter', 4)
    Wait(3000)
end

local case = EDGE_CASE
if case == 'state' then return state() end

if case == 'death' then
    enterBinco()
    local before = state()
    SetEntityHealth(PlayerPedId(), 0)
    Wait(4000)
    return { before = before, after = state() }
end

if case == 'far' then
    SetEntityCoords(PlayerPedId(), 420.0, -800.0, 29.49)
    Wait(1000)
    TriggerEvent('pd_clothing:client:devEnter', 4)
    Wait(2000)
    return state()
end

if case == 'wanted' then
    SetEntityCoords(PlayerPedId(), 425.30, -807.06, 29.49)
    Wait(1000)
    SetPlayerWantedLevel(PlayerId(), 2, false)
    SetPlayerWantedLevelNow(PlayerId(), false)
    Wait(500)
    TriggerEvent('pd_clothing:client:devEnter', 4)
    Wait(2000)
    local result = state()
    SetPlayerWantedLevel(PlayerId(), 0, false)
    SetPlayerWantedLevelNow(PlayerId(), false)
    return result
end

if case == 'enter' then
    enterBinco()
    return state()
end
return 'unknown case'
