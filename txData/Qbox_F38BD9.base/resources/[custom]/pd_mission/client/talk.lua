-- What a ped says to somebody who comes near (Rockstar's HANDLE_PED_SPEECH; tools/heist/build.py `talk`): it turns to them, or
-- the second time holds its gun on them, and shouts a line. One with `hostile` fights whoever is still there that many
-- seconds later, or comes back a third time. It ends there: it is not the alarm (server/spook.lua), only this one's
-- patience. Run by the game that owns the ped; `pdTalked` tells the others.

local TIMING = { START = 0, MID = 1, RANGE = 2, AREA = 3, SPOOKED = 4 }
local ANY_TEAM, ANY_RULE = -2, -2
local PARAMS = 'SPEECH_PARAMS_FORCE_SHOUTED_CRITICAL'
local LOOK = 4 | 32 | 64                                    -- while not in view, widest yaw, widest pitch
local FAR = 40.0

-- line number (FMMC_DIALOGUE_LINE_*) -> what is said. 0, the warning, goes by the distance; 8 is a conversation.
local WARNING, STOP, HELLO = 0, 8, 3
local LINES = {
    [1] = 'MP_SUSPECT_SPOTTED_UP', [2] = 'GENERIC_THANKS', [3] = 'GENERIC_HI', [4] = 'GENERIC_FRIGHTENED_HIGH',
    [5] = 'GENERIC_SHOCKED_HIGH', [6] = 'SURROUNDED', [7] = 'FALL_BACK', [9] = 'STOP_VEHICLE_BOAT_MEGAPHONE',
    [10] = 'STOP_VEHICLE_GENERIC_MEGAPHONE', [11] = 'STOP_VEHICLE_GENERIC_WARNING_MEGAPHONE', [12] = 'SHOT_AT_HELI_MEGAPHONE',
}

local peds = {}                                             -- ped -> { visits, near, since, said, greeted }

--- Its rule is on (iDialogueTeam, iDialogueObjective)?
local function ruleOn(s, d)
    if d.any or d.rule == ANY_RULE then return true end
    for t, r in pairs(s.rules) do
        if r == d.rule and (d.team == ANY_TEAM or tonumber(t) == d.team) then return true end
    end
    return false
end

local function midpointOn(s, d)
    if d.any then return true end
    for t, rules in pairs(s.midpoints or {}) do
        if d.team == ANY_TEAM or tonumber(t) == d.team then
            for _, r in ipairs(rules) do if r == d.rule then return true end end
        end
    end
    return false
end

--- The nearest of the crew, bots too.
local function nearest(s, ped)
    local here, best, at = GetEntityCoords(ped), nil, 1e9
    local function try(p)
        if p and p ~= 0 and DoesEntityExist(p) and not IsPedDeadOrDying(p, true) then
            local dist = #(GetEntityCoords(p) - here)
            if dist < at then best, at = p, dist end
        end
    end
    for src in pairs(s.crew or {}) do
        local id = tonumber(src) or 0
        if id > 0 then
            local player = GetPlayerFromServerId(id)
            if player ~= -1 then try(GetPlayerPed(player)) end
        elseif M.botPed then
            try(M.botPed(id))
        end
    end
    return best, at
end

--- Are they near enough? (nil: not to be told yet, and nothing changes: it doesn't see them, or its moment hasn't come)
local function inRange(s, ped, d, who, dist)
    if d.los and not M.pedSees(ped, who) then return nil end
    if d.when == TIMING.START then return true end
    if d.when == TIMING.MID then return midpointOn(s, d) or nil end
    if d.when == TIMING.RANGE then return dist < d.range end
    if d.when == TIMING.AREA then
        local a, b = d.area[1], d.area[2]
        return IsEntityInAngledArea(who, a[1] + 0.0, a[2] + 0.0, a[3] + 0.0, b[1] + 0.0, b[2] + 0.0, b[3] + 0.0, d.area[3] + 0.0, false, true, 0)
    end
    return d.when == TIMING.SPOOKED and Entity(ped).state.pdAggro or nil
end

local function fighting(ped)
    return IsPedInCombat(ped, 0) or IsPedFleeing(ped) or IsPedEvasiveDiving(ped) or IsPedRagdoll(ped) or IsPedGettingUp(ped)
end

--- Turned to them, or its gun held on them from the second visit on (one that dislikes or hates them). One on its way
--- somewhere or in a vehicle only looks.
local function face(ped, i, x, d, who)
    local ms = d.hostile and -1 or 10000
    TaskLookAtEntity(ped, who, ms, LOOK, 4)
    if IsPedInAnyVehicle(ped, true) or M.brainGoing(ped) then return end
    SetPedShouldPlayImmediateScenarioExit(ped)
    ClearPedTasks(ped)
    local relation = M.mission.peds[i + 1].relation[(M.state.team or 0) + 1]
    if x.visits >= 2 and relation ~= Mission.RELATION.LIKE then
        local gun = GetBestPedWeapon(ped, false)
        SetCurrentPedWeapon(ped, gun, true)
        TaskAimGunAtEntity(ped, who, ms, false)
    else
        TaskTurnPedToFaceEntity(ped, who, ms)
    end
end

local function speak(ped, i, d, dist, near)
    if d.line == STOP then
        return IsScriptedConversationOngoing() or M.converse({ block = 'PBFAU', root = 'PBF_STOP', ped = i, voice = '' })
    end
    local line = LINES[d.line]
    if d.line == WARNING then line = dist < 15.0 and 'PROVOKE_TRESPASS' or 'SHOUT_THREATEN_PED' end
    if line and (near or dist < FAR) then PlayPedAmbientSpeechNative(ped, line, PARAMS) end
end

--- Is it dealing with somebody who came near (client/anims.lua: it doesn't go back to its cigarette meanwhile)?
function M.talkNear(ped)
    return peds[ped] ~= nil and peds[ped].said == true
end

local function process(s, ped, i, d)
    local x = peds[ped]
    if not x then x = { visits = 0 } peds[ped] = x end
    if not ruleOn(s, d) then return end
    local who, dist = nearest(s, ped)
    if not who then return end
    local near = inRange(s, ped, d, who, dist)
    if near == nil then return end
    if not near then
        x.near, x.since, x.said = nil, nil, nil             -- (gone: it all starts again on the next visit)
        return
    end
    local now = GetGameTimer()
    if not x.near then x.near, x.since, x.visits = true, now, x.visits + 1 end
    if not x.said and not (d.line == HELLO and x.greeted) then
        x.said, x.greeted = true, true
        if not fighting(ped) then face(ped, i, x, d, who) end
        speak(ped, i, d, dist, true)
    end
    if d.hostile and (now - x.since > d.hostile * 1000 or x.visits >= 3) then Entity(ped).state:set('pdTalked', true, true) end
end

CreateThread(function()
    while true do
        local s = M.state
        if s and s.phase == 'running' and M.mission then
            for i, d in ipairs(M.mission.peds) do
                local ped = d.talk and M.entity('peds', i - 1)
                if ped and NetworkHasControlOfEntity(ped) and not IsPedDeadOrDying(ped, true) and not IsPedInGroup(ped)
                    and not Entity(ped).state.pdTalked and not M.crowdHolds(i - 1) then
                    process(s, ped, i - 1, d.talk)
                elseif ped and not NetworkHasControlOfEntity(ped) then
                    peds[ped] = nil
                end
            end
            Wait(200)
        else
            if next(peds) then peds = {} end
            Wait(1000)
        end
    end
end)

exports('devTalk', function()
    local out = {}
    for ped, x in pairs(peds) do
        local info = DoesEntityExist(ped) and Entity(ped).state.pdMission
        if info then
            out[tostring(info.i)] = { visits = x.visits, near = x.near, said = x.said, out = Entity(ped).state.pdTalked,
                                      aiming = GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_AIM_GUN_AT_ENTITY')) ~= 7,
                                      turning = GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_TURN_PED_TO_FACE_ENTITY')) ~= 7, combat = IsPedInCombat(ped, 0) }
        end
    end
    return out
end)
