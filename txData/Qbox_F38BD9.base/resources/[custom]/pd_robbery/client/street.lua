-- Any ped at gunpoint, on the players' screens (server/street.lua decides): the robber's side (whom they aim at, the
-- prompts) and what the held person does, on whichever client simulates them.

local R = Rob.rules
local E, Q = 51, 52                     -- as the clerk's orders (client/player.lua)
local COVER, TORCH = 44, 54             -- the same buttons' other uses
local HAND_DICT, HAND = 'mp_common', 'givetake1_a'
local HAND_MS = 1500
local AF_UPPERBODY, AF_SECONDARY = 16, 32
local CA_ALWAYS_FIGHT = 46
local SHOT_MS = 3000                    -- nobody is grabbed this soon after a shot of the player's: that is a gunfight
local AMBIENT = { [4] = true, [5] = true }              -- population types: from a scenario, or walking about
local LAW = { [6] = true, [27] = true, [29] = true }    -- ped types: police, SWAT, army
local GANGS = {}
for _, name in ipairs({ 'AMBIENT_GANG_LOST', 'AMBIENT_GANG_MEXICAN', 'AMBIENT_GANG_FAMILY', 'AMBIENT_GANG_BALLAS',
    'AMBIENT_GANG_MARABUNTE', 'AMBIENT_GANG_CULT', 'AMBIENT_GANG_SALVA', 'AMBIENT_GANG_WEICHENG',
    'AMBIENT_GANG_HILLBILLY', 'GANG_1', 'GANG_2', 'GANG_9', 'GANG_10' }) do
    GANGS[joaat(name) & 0xFFFFFFFF] = true
end

AddTextEntry('PDSTREET_ROB', 'Press ~INPUT_CONTEXT~ to rob them.~n~Press ~INPUT_CONTEXT_SECONDARY~ to put them on their knees.')
AddTextEntry('PDSTREET_ROB_UP', 'Press ~INPUT_CONTEXT~ to rob them.~n~Press ~INPUT_CONTEXT_SECONDARY~ to let them stand up.')
AddTextEntry('PDSTREET_DOWN', 'Press ~INPUT_CONTEXT_SECONDARY~ to put them on their knees.')
AddTextEntry('PDSTREET_UP', 'Press ~INPUT_CONTEXT_SECONDARY~ to let them stand up.')
AddTextEntry('PDSTREET_NOTHING', 'They have nothing on them.')

local held = {}         -- net id -> their state (server/street.lua), as last heard; false: over, to be let go

-- ---- the robber -------------------------------------------------------------------------------------------------

local devPed, devUntil, devPress = nil, 0, nil

local function yes(answer) return answer and answer ~= 0 end

--- Whom the player aims at: with the crosshair, or locked on.
local function aimedPed()
    if GetGameTimer() < devUntil then return devPed end
    local id = cache.playerId
    local ok, entity = GetEntityPlayerIsFreeAimingAt(id)
    if not yes(ok) then ok, entity = GetPlayerTargetEntity(id) end
    if yes(ok) and entity and entity ~= 0 and IsEntityAPed(entity) then return entity end
    return nil
end

local lastShot = -SHOT_MS

--- Can the player hold anybody up now?
local function able(ped)
    if IsPedInAnyVehicle(ped, true) or IsEntityDead(ped) or IsPedRagdoll(ped) or not Rob.gunInHand(ped) or not IsPedArmed(ped, 4) then return false end
    local state = LocalPlayer.state
    return not Rob.elsewhere() and not state.pdTaxiUsing and not state.invBusy
end

--- Not in the middle of something: the police on them, or shots of their own.
local function calm(now)
    local id = cache.playerId
    return now - lastShot >= SHOT_MS and (GetPlayerWantedLevel(id) == 0 or yes(ArePlayerStarsGreyedOut(id)))
end

local function group(ped) return GetPedRelationshipGroupHash(ped) & 0xFFFFFFFF end

--- Somebody the game put on the street, near enough and not busy fighting. (Checked again by the server.)
local function anybody(ped, me)
    return not IsPedAPlayer(ped) and IsPedHuman(ped) and not IsEntityDead(ped) and AMBIENT[GetEntityPopulationType(ped)]
        and NetworkGetEntityIsNetworked(ped) and not LAW[GetPedType(ped)] and group(ped) ~= joaat('COP') & 0xFFFFFFFF
        and not IsPedInAnyVehicle(ped, true) and not IsPedRagdoll(ped) and not IsPedInCombat(ped, me)
        and #(GetEntityCoords(ped) - GetEntityCoords(me)) <= R.streetRange
end

--- Who else sees it: people about who aren't held up themselves.
local seenCount, seenAt = 0, 0
local function witnesses(victim, now)
    if now - seenAt < 1000 then return seenCount end
    seenAt, seenCount = now, 0
    local at = GetEntityCoords(victim)
    for _, other in ipairs(GetGamePool('CPed')) do
        if other ~= victim and #(GetEntityCoords(other) - at) < 20.0 and not IsPedAPlayer(other) and IsPedHuman(other)
            and not IsEntityDead(other) and not (NetworkGetEntityIsNetworked(other) and held[NetworkGetNetworkIdFromEntity(other)])
            and HasEntityClearLosToEntity(other, victim, 17) then
            seenCount = seenCount + 1
        end
    end
    return seenCount
end

local function tell(net, kind, arg) TriggerServerEvent('pd_robbery:server:street', net, kind, arg) end

--- The held person of this player's: net id, state, ped.
local function mine()
    for net, state in pairs(held) do
        if state and state.by == cache.serverId and state.s == 'held' and NetworkDoesNetworkIdExist(net) then
            local ped = NetworkGetEntityFromNetworkId(net)
            if ped ~= 0 and not IsEntityDead(ped) then return net, state, ped end
        end
    end
end

local function help(label)
    BeginTextCommandDisplayHelp(label)
    EndTextCommandDisplayHelp(0, false, true, -1)
end

local function pressed(control, name)
    if devPress == name then
        devPress = nil
        return true
    end
    return IsControlJustPressed(0, control)
end

local nothingUntil = 0

--- Tells pd_property while a prompt is up here: its doors and signs read the same key.
local promptUp = false
local function setPrompt(on)
    if on == promptUp then return end
    promptUp = on
    LocalPlayer.state:set('pdStreetPrompt', on, false)
end

--- Is one of the shop's prompts up, for the same keys (client/player.lua)?
local function shopPrompt(now)
    return Rob.promptAt and now - Rob.promptAt < 100 or Rob.ordersAt and now - Rob.ordersAt < 100
end

CreateThread(function()
    local at, since, lastTake, lastAim, lastAsk = nil, 0, 0, 0, 0
    while true do
        local me, now = cache.ped, GetGameTimer()
        if IsPedShooting(me) then lastShot = now end
        if not able(me) then
            at = nil
            setPrompt(false)
            Wait(200)
        else
            local net, state, ped = mine()
            local target = aimedPed()
            -- The clerk comes first: their shop's aim is a loose one (client/player.lua).
            local prompt = false
            local clerks = Rob.clerkAimedAt and now - Rob.clerkAimedAt < 500
            if net then
                at = nil
                if not NetworkHasControlOfEntity(ped) and now - lastAsk >= 250 then      -- the robber's own game is the quickest
                    lastAsk = now
                    NetworkRequestControlOfEntity(ped)
                end
                local covering = target == ped or yes(IsPlayerFreeAiming(cache.playerId)) and IsPedFacingPed(me, ped, 20.0)
                if covering then
                    if target == ped then Rob.streetAt = now end     -- in the crosshair: before the clerk's orders
                    local seen = witnesses(ped, now)
                    if now - lastAim >= 400 then
                        lastAim = now
                        tell(net, 'aim', seen)
                    end
                    if not shopPrompt(now) then      -- the bag's and the till's E come first
                        prompt = true
                        DisableControlAction(0, COVER, true)
                        DisableControlAction(0, TORCH, true)
                        if now < nothingUntil then help('PDSTREET_NOTHING')
                        elseif state.paid then help(state.down and 'PDSTREET_UP' or 'PDSTREET_DOWN')
                        else help(state.down and 'PDSTREET_ROB_UP' or 'PDSTREET_ROB') end
                        if not state.paid and pressed(E, 'rob') then tell(net, 'rob', seen)
                        elseif pressed(Q, 'kneel') then tell(net, 'kneel', seen) end
                    end
                end
            elseif target and not clerks and calm(now) and anybody(target, me) then
                if at ~= target then at, since = target, now end
                if now - since >= R.streetAimMs and now - lastTake >= 500 then
                    lastTake = now
                    if not NetworkHasControlOfEntity(target) then NetworkRequestControlOfEntity(target) end
                    tell(NetworkGetNetworkIdFromEntity(target), 'take', GANGS[group(target)] == true)
                end
            else
                at = nil
            end
            setPrompt(prompt)
            Wait(0)
        end
    end
end)

RegisterNetEvent('pd_robbery:client:streetPaid', function(amount)
    if amount > 0 then PlaySoundFrontend(-1, 'ROBBERY_MONEY_TOTAL', 'HUD_FRONTEND_CUSTOM_SOUNDSET', true)
    else nothingUntil = GetGameTimer() + 3000 end
end)

-- ---- the one at gunpoint ----------------------------------------------------------------------------------------

local doing = {}        -- net id -> { s, handedAt }: what this client has them doing

AddStateBagChangeHandler('pdStreet', nil, function(bag, _, value)
    local net = tonumber(bag:match('^entity:(%d+)$'))
    if net then held[net] = type(value) == 'table' and value or false end
end)

local function robber(state)
    local player = GetPlayerFromServerId(state.by)
    local ped = player ~= -1 and GetPlayerPed(player) or 0
    return ped ~= 0 and ped or nil
end

local function speak(ped, context) PlayPedAmbientSpeechNative(ped, context, 'SPEECH_PARAMS_FORCE') end

local acts = {}

function acts.held(ped, state, my, fresh)
    SetBlockingOfNonTemporaryEvents(ped, true)      -- or the game has them run, or put their hands up, by itself
    if fresh then my.paid = state.paid end          -- robbed before, or another game showed it
    if IsPedRagdoll(ped) then return end
    if fresh and not Rob.taskActive(ped, 'SCRIPT_TASK_HANDS_UP') and not Rob.kneeling(ped) then
        ClearPedTasks(ped)
        speak(ped, 'GENERIC_FRIGHTENED_HIGH')
    end
    local now = GetGameTimer()
    if state.paid and not my.paid then      -- over it goes
        if not HasAnimDictLoaded(HAND_DICT) then return RequestAnimDict(HAND_DICT) end
        my.paid, my.handedAt = true, now
        if not state.down then
            TaskPlayAnim(ped, HAND_DICT, HAND, 8.0, -4.0, HAND_MS, AF_UPPERBODY | AF_SECONDARY, 0.0, false, false, false)
        end
    end
    if state.down then return Rob.kneel(ped) end
    if Rob.getUp(ped) or my.handedAt and now - my.handedAt < HAND_MS then return end
    if not Rob.taskActive(ped, 'SCRIPT_TASK_HANDS_UP') then
        TaskHandsUp(ped, -1, robber(state) or cache.ped, -1, false)
        SetPedKeepTask(ped, true)
    end
end

function acts.run(ped, state, _, fresh)
    if not fresh then return end
    ClearPedTasks(ped)              -- kneeling never ends by itself
    speak(ped, 'GENERIC_FRIGHTENED_HIGH')
    TaskSmartFleePed(ped, robber(state) or cache.ped, 100.0, -1, false, false)
    SetPedKeepTask(ped, true)
end

function acts.fight(ped, state, _, fresh)
    local who = robber(state)
    if not fresh or not who then return end
    ClearPedTasks(ped)
    speak(ped, 'GENERIC_INSULT_HIGH')
    SetPedCombatAttributes(ped, CA_ALWAYS_FIGHT, true)
    TaskCombatPed(ped, who, 0, 16)
    SetPedKeepTask(ped, true)
end

--- Given back to the game (they were never taken out of its hands: no SET_ENTITY_AS_MISSION_ENTITY).
local function letGo(ped)
    SetBlockingOfNonTemporaryEvents(ped, false)
    if Rob.taskActive(ped, 'SCRIPT_TASK_HANDS_UP') or Rob.kneeling(ped) then ClearPedTasks(ped) end
end

CreateThread(function()
    while true do
        local any = false
        for net, state in pairs(held) do
            any = true
            local ped = NetworkDoesNetworkIdExist(net) and NetworkGetEntityFromNetworkId(net) or 0
            if ped == 0 then
                held[net], doing[net] = nil, nil
            elseif not state then
                if NetworkHasControlOfEntity(ped) and not IsEntityDead(ped) then letGo(ped) end
                held[net], doing[net] = nil, nil
            elseif NetworkHasControlOfEntity(ped) and not IsEntityDead(ped) then
                local my = doing[net]
                local fresh = not my or my.s ~= state.s
                if fresh then
                    my = { s = state.s }
                    doing[net] = my
                end
                acts[state.s](ped, state, my, fresh)
            else
                doing[net] = nil            -- somebody else's: from the start if they come (back) to this client
            end
        end
        Wait(any and 100 or 250)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    setPrompt(false)
    for net in pairs(held) do
        local ped = NetworkDoesNetworkIdExist(net) and NetworkGetEntityFromNetworkId(net) or 0
        if ped ~= 0 and NetworkHasControlOfEntity(ped) then letGo(ped) end
    end
end)

-- ---- dev hooks (the server checks everything these send) -----------------------------------------------------------

--- Aims at a ped for `ms` (a gun has to be in the hand); presses E or Q ('rob', 'kneel') when the prompt is next up.
exports('devStreetAim', function(ped, ms) devPed, devUntil = ped, GetGameTimer() + (ms or 1000) return true end)
exports('devStreetPress', function(what) devPress = what return true end)
exports('devStreetSees', function(ped) return anybody(ped, cache.ped) and true or false end)
