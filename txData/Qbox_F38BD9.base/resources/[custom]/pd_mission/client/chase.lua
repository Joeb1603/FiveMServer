-- Gang chases on the player's side (server/chase.lua keeps count of them): finding where the next car can appear when the
-- local player is the one chased, setting up and driving those this game owns, and their blips.

local ROTATE = 20.0                 -- a direction with no room: this much further round (theirs)
local DISTANCE = 220.0
local TOO_FAR, SEEN_RANGE, SEEN_SIZE = 290.0, 200.0, 10.0
local SIDE = 50.0                   -- one from behind is no further to the side than this
local NODE_TURN, NODE_RANGE = 45.0, 100.0
local RANGE = 299.0
local HATED = joaat('PD_MISSION_HATE')
local KNOCK_HARD, WILL_ADVANCE, FAR_RANGE = 3, 2, 2
local SHORT_BURSTS, BURST = 445831135, -687903391
local ENEMY_NOTICE = 100.0
-- Natives FiveM has no names for:
local FREEZE_FOR_COLLISION, GOTO_ANY_MEANS, ENGINE_BY_BULLET = 0x3910051CCECDB00C, 0xE851E480B814D4BA, 0x4D9D109F63FEE1D4

local function angle(a, b) return math.abs((a - b + 180.0) % 360.0 - 180.0) end

local function turned(dir, degrees)
    local a = math.rad(degrees)
    return vec3(dir.x * math.cos(a) - dir.y * math.sin(a), dir.x * math.sin(a) + dir.y * math.cos(a), dir.z)
end

--- The road's node near a point that runs about the way of `heading`: its place and heading, or nil.
local function roadAlong(p, heading, within)
    local a = math.rad(heading)
    local ok, at, h = GetNthClosestVehicleNodeFavourDirection(p.x, p.y, p.z, p.x - math.sin(a), p.y + math.cos(a), p.z, 0, 0, 3.0, 0.0)
    if ok and angle(h, heading) <= NODE_TURN and #(at - p) < within then return at, h end
end

local function anyoneSees(p)
    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        if ped ~= 0 and #(GetEntityCoords(ped) - p) < SEEN_RANGE then
            if player == PlayerId() then
                if IsSphereVisible(p.x, p.y, p.z, SEEN_SIZE) then return true end
            elseif IsSphereVisibleToPlayer(player, p.x, p.y, p.z, SEEN_SIZE) then
                return true
            end
        end
    end
    return false
end

local function free(p)
    return not IsAnyVehicleNearPoint(p.x, p.y, p.z, 6.0) and not IsPositionOccupied(p.x, p.y, p.z, 1.0, false, true, true, false, false, 0, false)
end

--- Their FIND_BACKUP_SPAWN_COORDS, one direction a frame.
local function find(chance, ms, on)
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    local dir = GetEntityForwardVector(veh ~= 0 and veh or ped)
    local ahead = veh ~= 0 and GetEntitySpeed(veh) >= 5.0 and math.random(0, 99) < chance
    local tried, turn, tries = ahead, 0.0, 0
    local t = GetGameTimer()
    while GetGameTimer() - t < ms and on() do
        local d = turned(dir, turn)
        local me = GetEntityCoords(ped)
        local ok, p = FindSpawnPointInDirection(me.x, me.y, me.z, d.x, d.y, d.z, DISTANCE)  -- (vectors would push its last argument along)
        local heading
        if ok then
            if ahead then
                local at, h = roadAlong(p, GetEntityHeading(ped), NODE_RANGE)
                ok, p, heading = at ~= nil, at or p, h
            else
                ok = math.abs(GetOffsetFromEntityGivenWorldCoords(ped, p.x, p.y, p.z).x) < SIDE
            end
        end
        if ok then ok = #(p - GetEntityCoords(ped)) <= TOO_FAR and not anyoneSees(p) and free(p) end
        if ok then
            if not heading then
                local to = GetEntityCoords(ped)
                heading = GetHeadingFromVector_2d(to.x - p.x, to.y - p.y)
                if tried then
                    local _, h = roadAlong(p, heading, NODE_RANGE)
                    heading = h or heading
                end
            end
            return vec4(p.x, p.y, p.z + 0.5, heading), ahead
        end
        if ahead then
            tries = tries + 1
            turn = turn + (({ 10.0, 10.0, -30.0, -10.0 })[tries] or 20.0)
            if tries >= 5 then ahead = false end
        else
            turn = turn + ROTATE
            if turn >= 360.0 then                       -- all round: from where the player faces now
                turn = 0.0
                veh = GetVehiclePedIsIn(ped, false)
                dir = GetEntityForwardVector(veh ~= 0 and veh or ped)
            end
        end
        Wait(turn == 0.0 and 250 or 0)
    end
end

RegisterNetEvent('pd_mission:client:chaseSpot', function(sid, token, chance, ms)
    CreateThread(function()
        local function on() return M.state ~= nil and M.state.sid == sid and M.state.phase == 'running' and not IsEntityDead(PlayerPedId()) end
        local at, ahead = find(chance, ms, on)
        M.chaseSpot = at and { at = at, ahead = ahead } or false
        if at and on() then TriggerServerEvent('pd_mission:server:chaseSpot', sid, token, { at.x, at.y, at.z, at.w }, ahead) end
    end)
end)

-- ---- the cars and peds this game owns ----------------------------------------------------------------------------

local mine = {}                     -- entity -> its network id, once this game set it up

local function ruleOf(info)
    local team = M.mission and M.mission.teams[(info.team or 0) + 1]
    return team and team.chase and team.chase[(info.rule or 0) + 1] or nil
end

local HOLD_MS = 4000
local held = {}                     -- car -> since when it waits for its road

local function setUpCar(v, c)
    if Entity(v).state.pdChaseReady then return end
    -- Held up until its road is there: 220 m off nothing loads it but the car itself. Not for long: without it the car
    -- drives on the road's nodes as far traffic does.
    held[v] = held[v] or GetGameTimer()
    if not HasCollisionLoadedAroundEntity(v) and GetGameTimer() - held[v] < HOLD_MS then
        FreezeEntityPosition(v, true)
        SetEntityLoadCollisionFlag(v, true)
        return
    end
    SetEntityLoadCollisionFlag(v, false)
    held[v] = nil
    FreezeEntityPosition(v, false)
    SetVehicleOnGroundProperly(v)
    SetVehicleHasStrongAxles(v, true)
    Citizen.InvokeNative(FREEZE_FOR_COLLISION, v, true)
    Citizen.InvokeNative(GOTO_ANY_MEANS, v, true)
    SetVehicleAllowNoPassengersLockon(v, true)
    SetVehicleIsStolen(v, false)
    SetVehicleCanBeUsedByFleeingPeds(v, true)
    SetVehicleEngineOn(v, true, true, false)
    if c.colour and c.colour >= 0 then
        SetVehicleColours(v, c.colour, c.colour)
        SetVehicleExtraColours(v, c.colour, 0)
    end
    if c.health and c.health > 0 and c.health ~= 100 then
        local health = c.health * 10.0
        SetEntityHealth(v, math.floor(health))
        SetVehicleEngineHealth(v, health)
        SetVehiclePetrolTankHealth(v, health)
        SetVehicleBodyHealth(v, health)
        if health <= 400.0 then Citizen.InvokeNative(ENGINE_BY_BULLET, v, true) end
    end
    if c.kind == 'KOREANS2' then
        SetVehicleModKit(v, 0)
        ToggleVehicleMod(v, 18, true)
    end
    Entity(v).state:set('pdChaseReady', true, true)
end

local DIFFICULTY = { easy = -1.0, normal = 0.0, hard = 1.0 }
local ACCURACY = { easy = 2, normal = 5, hard = 10 }
local ABILITY = { easy = 0, normal = 1, hard = 2 }

--- Their SET_UP_FMMC_BACKUP_PED_RC.
local function setUpPed(ped, info, c)
    local level = M.state.difficulty or 'normal'
    local players = 0
    for _ in pairs(M.state.crew or {}) do players = players + 1 end
    for _ in pairs(M.state.bots or {}) do players = players + 1 end
    local mod = math.min(1.0, players / math.max(1, M.mission.players and M.mission.players.max or 4)) + (DIFFICULTY[level] or 0.0)
    if not HasPedGotWeapon(ped, info.gun, false) then GiveWeaponToPed(ped, info.gun, 9999, false, true) end
    SetCurrentPedWeapon(ped, info.gun, true)
    SetEntityIsTargetPriority(ped, true, 0.0)
    SetPedRelationshipGroupHash(ped, HATED)
    SetCanAttackFriendly(ped, false, false)
    if c.kind == 'FIB' or c.cop then
        SetPedConfigFlag(ped, 330, false)
        SetPedConfigFlag(ped, 272, false)
        SetPedAsCop(ped, false)
        SetPedConfigFlag(ped, 249, true)
    end
    if c.kind == 'FIB' then SetPedConfigFlag(ped, 365, true) end
    SetPedTargetLossResponse(ped, c.kind == 'FIB' and 2 or 1)
    SetPedCombatMovement(ped, WILL_ADVANCE)
    for flag, on in pairs({ [28] = true, [50] = true, [78] = true, [64] = false, [66] = false, [1] = true, [53] = true, [2] = true, [57] = false, [5] = true, [17] = false }) do
        SetPedCombatAttributes(ped, flag, on)
    end
    if info.forwards then
        SetPedCombatAttributes(ped, 84, true)
        SetCombatFloat(ped, 17, 2.0)
        SetDriverAggressiveness(ped, 1.0)
    end
    SetPedCanBeKnockedOffVehicle(ped, KNOCK_HARD)
    SetPedFleeAttributes(ped, 2, true)
    SetPedFleeAttributes(ped, 1024, true)
    SetPedFleeAttributes(ped, 32768, false)
    SetPedFleeAttributes(ped, 16384, false)
    for _, flag in ipairs({ 251, 397, 132 }) do SetPedConfigFlag(ped, flag, true) end
    if not Entity(ped).state.pdChaseReady then
        local health = math.max(101, math.floor(200 + 50 * mod + 0.5))
        SetEntityMaxHealth(ped, health)
        SetEntityHealth(ped, health)
    end
    local accuracy, ability = ACCURACY[level] or 5, ABILITY[level] or 1
    accuracy = math.floor((accuracy + 0.25 * accuracy * mod) * 0.8 + 0.5)
    local calm = level == 'easy'
    if (c.accuracy or 0) ~= 0 then
        accuracy = c.accuracy
        ability = accuracy <= 5 and 0 or accuracy <= 10 and 1 or 2
        calm = calm or accuracy <= 5
    end
    if calm then
        SetPedShootRate(ped, 20)
        SetPedFiringPattern(ped, c.burst and BURST or SHORT_BURSTS)
    end
    SetPedCombatAbility(ped, ability)
    SetPedAccuracy(ped, math.max(0, math.min(100, accuracy)))
    SetPedDiesWhenInjured(ped, true)
    SetPedDropsWeaponsWhenDead(ped, false)
    SetPedToInformRespectedFriends(ped, RANGE, 40)
    SetPedCombatRange(ped, FAR_RANGE)
    SetPedSeeingRange(ped, RANGE)
    if c.kind == 'LOST' then SetPedLodMultiplier(ped, 2.0) end
    if GetEntityModel(ped) == joaat('mp_g_m_pros_01') then SetPedComponentVariation(ped, 9, 0, 0, 0) end
end

local function fight(ped)
    SetBlockingOfNonTemporaryEvents(ped, false)
    TaskCombatHatedTargetsAroundPed(ped, RANGE, 0)
    SetPedKeepTask(ped, true)
end

local function flee(ped, from)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedCombatAttributes(ped, 5, false)
    SetPedCombatAttributes(ped, 17, true)
    TaskSmartFleeCoord(ped, from[1] + 0.0, from[2] + 0.0, from[3] + 0.0, 5000.0, -1, false, false)
    SetPedKeepTask(ped, true)
end

local doing = {}                    -- ped -> what this game last gave it to do

local function runPed(ped, info)
    if IsPedDeadOrDying(ped, true) then
        if not Entity(ped).state.pdDead then Entity(ped).state:set('pdDead', true, true) end
        return
    end
    local c = ruleOf(info)
    if not c then return end
    local v = NetworkDoesNetworkIdExist(info.veh) and NetworkGetEntityFromNetworkId(info.veh) or 0
    local bag = Entity(ped).state
    if not bag.pdChaseReady then
        -- Its seat first: it hangs where it was made until its car is here and standing on the road.
        if v == 0 or not DoesEntityExist(v) or not Entity(v).state.pdChaseReady then
            FreezeEntityPosition(ped, true)
            SetEntityCollision(ped, false, false)
            return
        end
        FreezeEntityPosition(ped, false)
        SetEntityCollision(ped, true, true)
        SetPedIntoVehicle(ped, v, info.seat)
        if not IsPedInVehicle(ped, v, false) then return end
        setUpPed(ped, info, c)
        mine[ped] = NetworkGetNetworkIdFromEntity(ped)
        bag:set('pdChaseReady', true, true)
        if info.seat == -1 and NetworkHasControlOfEntity(v) then SetVehicleForwardSpeed(v, 5.0) end
    elseif mine[ped] ~= NetworkGetNetworkIdFromEntity(ped) then
        mine[ped] = NetworkGetNetworkIdFromEntity(ped)
        doing[ped] = nil
        setUpPed(ped, info, c)
    end
    local from = bag.pdChaseFlee
    local want = from and 'flee' or 'fight'
    if doing[ped] ~= want then
        doing[ped] = want
        if from then flee(ped, from) else fight(ped) end
    end
end

-- ---- their blips --------------------------------------------------------------------------------------------------

local blipped = {}

local function dropBlip(ped)
    if DoesEntityExist(ped) then SetPedHasAiBlip(ped, false) end
    blipped[ped] = nil
end

local function blips(s)
    local seen = {}
    local team = s and s.phase == 'running' and M.mission and M.mission.teams[s.team + 1]
    local c = team and team.chase and s.rule and team.chase[s.rule + 1] or nil
    for _, x in ipairs(team and s.chase and s.chase.peds or {}) do
        local ped = NetworkDoesNetworkIdExist(x.net) and NetworkGetEntityFromNetworkId(x.net) or 0
        if ped ~= 0 and DoesEntityExist(ped) and not x.cop and not IsPedDeadOrDying(ped, true) then
            seen[ped] = true
            if not blipped[ped] then
                blipped[ped] = true
                SetPedHasAiBlip(ped, true)
                SetPedAiBlipGangId(ped, -1)
            end
            local notice = c and c.notice and c.notice > 0 and c.notice or ENEMY_NOTICE
            SetPedAiBlipNoticeRange(ped, notice + 0.0)
            SetPedAiBlipForcedOn(ped, s.chase.lose == true or c ~= nil and c.blip == true)
        end
    end
    for ped in pairs(blipped) do if not seen[ped] then dropBlip(ped) end end
end

--- Every living ped of the run's chases this game has, for the bots (client/bots.lua): also those the server has given
--- up on, who go on shooting, but nobody who flees.
function M.chasers()
    local out = {}
    local s = M.state
    if not s or not s.chase then return out end
    for _, ped in ipairs(GetGamePool('CPed')) do
        if not IsPedAPlayer(ped) and NetworkGetEntityIsNetworked(ped) and not IsPedDeadOrDying(ped, true) then
            local bag = Entity(ped).state
            if bag.pdChase and bag.pdChase.sid == s.sid and not bag.pdChaseFlee then out[#out + 1] = ped end
        end
    end
    return out
end

CreateThread(function()
    while true do
        local s = M.state
        local running = s ~= nil and s.phase == 'running'
        if running and M.mission then
            for _, v in ipairs(GetGamePool('CVehicle')) do
                local info = NetworkGetEntityIsNetworked(v) and NetworkHasControlOfEntity(v) and Entity(v).state.pdChase
                if info and info.sid == s.sid then
                    local c = ruleOf(info)
                    if c then setUpCar(v, c) end
                end
            end
            for _, ped in ipairs(GetGamePool('CPed')) do
                local info = not IsPedAPlayer(ped) and NetworkGetEntityIsNetworked(ped) and Entity(ped).state.pdChase
                if info and info.sid == s.sid then
                    if NetworkHasControlOfEntity(ped) then runPed(ped, info) else mine[ped], doing[ped] = nil, nil end
                end
            end
        else
            mine, doing, held = {}, {}, {}
        end
        blips(running and s or nil)
        Wait(running and s.chase and 250 or 1000)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then for ped in pairs(blipped) do dropBlip(ped) end end
end)

--- Dev: every chaser this game has.
exports('devChase', function()
    local out = { spot = M.chaseSpot, lose = M.state and M.state.chase and M.state.chase.lose, peds = {} }
    for _, ped in ipairs(M.chasers()) do
        local v = GetVehiclePedIsIn(ped, false)
        local b = GetAiBlip_2(ped)
        if b == 0 then b = GetAiBlip(ped) end            -- (in a vehicle)
        out.peds[#out.peds + 1] = { dist = math.floor(#(GetEntityCoords(ped) - GetEntityCoords(PlayerPedId()))), own = NetworkHasControlOfEntity(ped), car = v ~= 0 and GetEntityModel(v) or nil,
                                    speed = math.floor(GetEntitySpeed(ped)), fighting = IsPedInCombat(ped, PlayerPedId()) and true or false, ready = Entity(ped).state.pdChaseReady, blip = b ~= 0 and DoesBlipExist(b) and true or false,
                                    gun = GetSelectedPedWeapon(ped), flee = Entity(ped).state.pdChaseFlee ~= nil }
    end
    return out
end)
