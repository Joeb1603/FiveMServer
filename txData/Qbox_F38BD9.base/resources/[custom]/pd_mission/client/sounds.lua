-- The small sound settings theirs has for single missions (FM_Mission_Controller_Init.sch MANAGE_LOCAL_PLAYER_INIT,
-- _Main.sch MAINTAIN_VEHICLE_TURRET_SOUNDS, _Peds_Body.sch DO_BIOLAB_GUN_BOOST): the rest of the crew in the heists' own
-- mix, louder at a mounted gun in Series A Funding; the Insurgents' guards' guns; the room sounds of two places. And the
-- two who talk to each other in Scope Out's briefing look at each other.

local STATION, INSURGENTS, FUNDING = 'QS6WYcjJFk2YxqYDMN8mjQ', '6k6LOpnf2E-GG38OhjS-TA', '7r5AKL5aB0qe9HiDy3nW8w'
local CREW, TURRET, SHOOTER = 'DLC_HEIST_CREW_REMOTE_PLAYER_Group', 'DLC_HEIST_REMOTE_PLAYER_ON_TURRET_Group', 'DLC_HEIST_BIOLAB_SHOOTER_GUN_BOOST_Group'
local TURRET_SCENE, GUN_SCENE = 'DLC_HEIST_VEHICLE_TURRET_BOOST_SCENE', 'DLC_HEIST_BIOLAB_ENEMY_GUN_BOOST_SCENE'
local STATION_ZONE, LAB_ZONE = 'AZ_DLC_HEIST_POLICE_STATION_BOOST', 'AZ_DLC_HEISTS_BIOLAB'
local CHAT, FACE_CREW_FROM = 'TUSCO_CHAT', 31      -- (its last lines are said to the players)
local WHILE_NOT_IN_FOV, LOOK_VERY_HIGH = 2048, 4

local on                                           -- the run it is set for: { key, mission, groups = { ped -> mix group } }
local lookers

local function scene(name, want)
    local active = IsAudioSceneActive(name)
    if want and not active then StartAudioScene(name) elseif not want and active then StopAudioScene(name) end
end

local function group(ped, name)
    if on.groups[ped] == name then return end
    if on.groups[ped] then RemoveEntityFromAudioMixGroup(ped, 0.0) end
    if name then AddEntityToAudioMixGroup(ped, name, 0.0) end
    on.groups[ped] = name
end

local function dark(m)
    for _, t in ipairs(m.teams) do
        for _, ms in ipairs(t.lightsOut or {}) do if ms and ms ~= 0 then return true end end
    end
    return false
end

local function atMountedGun(ped)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then return false end
    for seat = -1, GetVehicleModelNumberOfSeats(GetEntityModel(veh)) - 2 do
        if GetPedInVehicleSeat(veh, seat) == ped then return IsTurretSeat(veh, seat) and true or false end
    end
    return false
end

local function finish()
    if not on then return end
    for ped in pairs(on.groups) do if DoesEntityExist(ped) then RemoveEntityFromAudioMixGroup(ped, 0.0) end end
    scene(TURRET_SCENE, false)
    scene(GUN_SCENE, false)
    SetAudioFlag('EnableHeadsetBeep', false)
    if on.root == STATION then SetAmbientZoneState(STATION_ZONE, false, true) end
    if on.dark then SetAmbientZoneState(LAB_ZONE, false, false) end
    on, lookers = nil, nil
end

local function begin(s, key)
    finish()
    on = { key = key, root = s.root, dark = dark(M.mission), groups = {} }
    SetAudioFlag('EnableHeadsetBeep', true)
    if on.root == STATION then SetAmbientZoneState(STATION_ZONE, true, true) end
    if on.dark then SetAmbientZoneState(LAB_ZONE, true, false) end
end

--- A line of the crew's was started (client/dialogue.lua).
function M.chatLooks(d)
    if d.root ~= CHAT then return end
    local one, two = M.entity('peds', d.ped), M.entity('peds', d.ped2)
    if not one or not two or IsPedDeadOrDying(one, true) or IsPedDeadOrDying(two, true) then return end
    lookers = { one, two }
    for n, ped in ipairs(lookers) do
        if NetworkHasControlOfEntity(ped) then TaskLookAtEntity(ped, lookers[3 - n], -1, WHILE_NOT_IN_FOV, LOOK_VERY_HIGH) end
    end
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission and s.root == M.mission.root then
            local key = M.runKey(s)
            if not on or on.key ~= key then begin(s, key) end
            local mounted = false
            for _, player in ipairs(GetActivePlayers()) do
                local ped = GetPlayerPed(player)
                if player ~= PlayerId() and ped ~= 0 and s.crew and s.crew[tostring(GetPlayerServerId(player))] and not IsPedDeadOrDying(ped, true) then
                    local gun = on.root == FUNDING and atMountedGun(ped)
                    mounted = mounted or gun
                    group(ped, gun and TURRET or CREW)
                end
            end
            if on.root == FUNDING then scene(TURRET_SCENE, mounted or atMountedGun(PlayerPedId())) end
            if on.root == INSURGENTS then
                for idx in pairs(s.net.peds) do
                    local ped = M.entity('peds', tonumber(idx))
                    if ped and not IsPedAPlayer(ped) then
                        local fights = not IsPedDeadOrDying(ped, true) and IsPedInCombat(ped, 0)
                        group(ped, fights and SHOOTER or nil)
                        if fights then scene(GUN_SCENE, true) end
                    end
                end
            end
            for ped in pairs(on.groups) do if not DoesEntityExist(ped) then on.groups[ped] = nil end end
            if lookers and (not IsScriptedConversationOngoing() or GetCurrentScriptedConversationLine() >= FACE_CREW_FROM) then
                for _, ped in ipairs(lookers) do if DoesEntityExist(ped) and NetworkHasControlOfEntity(ped) then TaskClearLookAt(ped) end end
                lookers = nil
            end
            Wait(500)
        else
            finish()
            Wait(500)
        end
    end
end)

AddEventHandler('onResourceStop', function(res) if res == GetCurrentResourceName() then finish() end end)

--- Dev: what is set now.
exports('devSounds', function()
    if not on then return nil end
    local n = 0
    for _ in pairs(on.groups) do n = n + 1 end
    return { root = on.root, dark = on.dark, mixed = n, turret = IsAudioSceneActive(TURRET_SCENE) and true or false, guns = IsAudioSceneActive(GUN_SCENE) and true or false }
end)
