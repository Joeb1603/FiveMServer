-- A rule's smaller settings for the local player, as theirs: the ready stance on foot (or never), no radar, the pull of
-- the car in front, and the health bars of vehicles that have to be kept in one piece.

local COMBAT_ON, COMBAT_OFF = 24, 29         -- ciBS_RULE2_FORCE_COMBAT_MODE, ciBS_RULE3_FORCE_COMBAT_MODE_OFF
local HIDE_RADAR, HEALTH_BAR = 31, 18        -- ciBS_RULE_HIDE_RADAR, ciBS_RULE_ENABLE_HEALTH_BAR
local SLIPSTREAM = 4                         -- ciBS_RULE2_SLIPSTREAM
local NO_ACTION_MODE = 200                   -- PRF_DisableActionMode

local stance, slip, radarOff = false, false, false

local function bit(v, b) return (v or 0) >> b & 1 == 1 end

local function combat(want, never)
    local ped = PlayerPedId()
    if not want and not never then
        if stance then
            stance = false
            SetPedUsingActionMode(ped, false, 1000, 'DEFAULT_ACTION')
        end
        return
    end
    if IsPedInAnyVehicle(ped, true) or GetVehiclePedIsTryingToEnter(ped) ~= 0 or IsPedInCover(ped, false) or IsPedGoingIntoCover(ped) then return end
    if GetResourceState('pd_phone') == 'started' and exports.pd_phone:cameraOn() then return end
    if never then
        SetPedResetFlag(ped, NO_ACTION_MODE, true)
        if IsPedUsingActionMode(ped) then SetPedUsingActionMode(ped, false, -1, 'DEFAULT_ACTION') end
    elseif not IsPedUsingActionMode(ped) and not GetPedStealthMovement(ped) then
        stance = true
        SetPedUsingActionMode(ped, true, -1, 'DEFAULT_ACTION')
    end
end

local function slipstream(want)
    if want == slip then return end
    slip = want
    SetEnableVehicleSlipstreaming(want)
end

--- (Turned off again every frame: pd_core's minimap turns it on in a vehicle.)
local function radar(hide)
    if hide then
        radarOff = true
        DisplayRadar(false)
    elseif radarOff then
        radarOff = false
        DisplayRadar(true)
    end
end

local last = {}                              -- vehicle index -> its health when this game last had it

--- The bars of the vehicles that have one on this rule (client/hud.lua draws them).
function M.healthBars()
    local s, out = M.state, {}
    local team = s and M.mission and M.mission.teams[s.team + 1]
    if not team or s.rule < 0 or s.rule >= team.rules or not bit(team.ruleBits[s.rule + 1], HEALTH_BAR) then return out end
    for n, v in ipairs(M.mission.vehicles) do
        local e = v.healthBar and M.entity('vehicles', n - 1)
        if e then
            local most = v.healthBar
            -- (GET_VEHICLE_HEALTH_PERCENTAGE by hash: FiveM's wrapper takes the vehicle alone)
            last[n] = Citizen.InvokeNative(0xB8EF61207C2393A9, e, most[1] + 0.0, most[2] + 0.0, most[3] + 0.0, 1000.0, 1000.0, 1000.0,
                                           Citizen.ResultAsFloat())
        end
        if v.healthBar and s.net.vehicles[tostring(n - 1)] and last[n] then
            local label = team.blipName[s.rule + 1]
            label = label and label ~= '' and label:upper() or GetLabelText('VEH_HEALTH')
            local driver = e and GetPedInVehicleSeat(e, -1) or 0
            if driver ~= 0 and IsPedAPlayer(driver) then label = ('%s - %s'):format(GetPlayerName(NetworkGetPlayerIndexFromPed(driver)), label) end
            out[#out + 1] = { label = label, meter = math.max(0.0, math.min(last[n] / 100.0, 1.0)) }
        end
    end
    return out
end

local function off()
    combat(false, false)
    slipstream(false)
    radar(false)
    last = {}
end

CreateThread(function()
    while true do
        local s = M.state
        local team = s and s.phase == 'running' and M.mission and not s.watch and M.mission.teams[s.team + 1]
        if team and s.rule >= 0 and s.rule < team.rules then
            local r = s.rule + 1
            combat(bit(team.ruleBits2[r], COMBAT_ON), bit(team.ruleBits3[r], COMBAT_OFF))
            slipstream(bit(team.ruleBits2[r], SLIPSTREAM))
            radar(M.hideRadar or bit(team.ruleBits[r], HIDE_RADAR))
            Wait(0)
        else
            if stance or slip or radarOff or next(last) then off() end
            Wait(250)
        end
    end
end)

AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then off() end end)

exports('devOptions', function()
    return { stance = stance, slip = slip, radarOff = radarOff, action = IsPedUsingActionMode(PlayerPedId()), bars = M.healthBars() }
end)
