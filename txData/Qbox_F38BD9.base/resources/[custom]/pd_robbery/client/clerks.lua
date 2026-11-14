-- The clerk as this client sees him. The server makes one networked ped per post (server/clerks.lua);
-- here every client finds the clerk of the post it is near, and the client the game has given control
-- of him makes him look and behave the way the post's state says. Control moves between players, so
-- this runs on every client and is applied again whenever control arrives here.

local NEAR_RANGE = 60.0    -- look for the clerk of a post within this range of it
local SPEECH = 'SPEECH_PARAMS_FORCE'

-- Ped components the looks are written for: head, hair, torso, legs, "special" (Rockstar's order).
local LOOK_COMPONENTS = { 0, 2, 3, 4, 8 }
local RBF_PLAYER_IMPACT = 16

local near          -- the post this client is near, or nil
local clerk         -- its clerk's ped handle, or nil
local dressed = {}  -- ped -> the look this client last put on him
local greeted = {}  -- post id -> true once he has greeted this player on this visit

--- The post this client is near and its clerk (nil, nil when not near one; post, nil while he isn't there).
function Rob.near()
    if clerk and not DoesEntityExist(clerk) then clerk = nil end
    return near, clerk
end

--- A post's public state: { state, net, look }.
function Rob.state(post)
    return GlobalState[Rob.stateKey(post.id)] or { state = 'idle' }
end

local function nearestPost(pos)
    local best, bestDist
    for _, post in pairs(Rob.posts) do
        local d = #(pos - post.clerk.xyz)
        if d <= NEAR_RANGE and (not bestDist or d < bestDist) then best, bestDist = post, d end
    end
    return best
end

local function findClerk(post)
    local net = Rob.state(post).net
    if net and NetworkDoesEntityExistWithNetworkId(net) then
        local ped = NetworkGetEntityFromNetworkId(net)
        local bag = DoesEntityExist(ped) and Entity(ped).state.pdClerk
        if bag and bag.post == post.id then return ped end
    end
    return nil
end

--- What the client simulating the clerk sets up on him. Safe to repeat.
local function setUp(ped, post, lookName)
    local look = post.looks[lookName] or post.looks.day
    for i, component in ipairs(LOOK_COMPONENTS) do
        SetPedComponentVariation(ped, component, look.parts[i][1], look.parts[i][2], 0)
    end
    SetPedKeepTask(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetEntityIsTargetPriority(ped, true, 0.0)
    SetRagdollBlockingFlags(ped, RBF_PLAYER_IMPACT)
    SetPedCanEvasiveDive(ped, false)
    SetPedConfigFlag(ped, 17, true)             -- BlockNonTemporaryEvents survives a change of owner
    SetPedRelationshipGroupHash(ped, joaat('CIVMALE'))
    dressed[ped] = lookName
end

--- A line of his, heard only by this player (greetings and the like).
function Rob.sayLocal(ped, post, context)
    local state = Rob.state(post)
    local look = post.looks[state.look or 'day'] or post.looks.day
    PlayPedAmbientSpeechWithVoiceNative(ped, context, look.voice, SPEECH, false)
end

--- A line of his that everybody near hears. Only the client simulating him can send it.
function Rob.say(ped, post, context)
    local state = Rob.state(post)
    local look = post.looks[state.look or 'day'] or post.looks.day
    PlayPedAmbientSpeechWithVoiceNative(ped, context, look.voice, SPEECH, true)
end

local function inMainRoom(post, ped)
    local room = GetRoomKeyFromEntity(ped) & 0xFFFFFFFF
    return room == post.rooms.main or (post.rooms.main2 ~= 0 and room == post.rooms.main2)
end

local lastTurn = 0

--- Standing at the counter: he looks at whoever is in the shop and turns to face them now and then.
local function idle(ped, post)
    local player = cache.ped
    if not inMainRoom(post, player) then return end
    local now = GetGameTimer()
    if now - lastTurn >= 5000 and GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_TURN_PED_TO_FACE_ENTITY')) ~= 1 then
        lastTurn = now
        TaskTurnPedToFaceEntity(ped, player, 10000)
        TaskLookAtEntity(ped, player, -1, 2048, 3)
    end
end

--- What the clerk does in each state when this client simulates him. Later files add the hold-up states.
Rob.behaviours = { idle = idle }

CreateThread(function()
    while true do
        local player = cache.ped
        local pos = GetEntityCoords(player)
        local post = nearestPost(pos)
        if post ~= near then
            near, clerk = post, nil
        end
        if near then
            if not clerk or not DoesEntityExist(clerk) then clerk = findClerk(near) end
            if clerk then
                local state = Rob.state(near)
                local bag = Entity(clerk).state.pdClerk
                local lookName = bag and bag.look or 'day'
                if NetworkHasControlOfEntity(clerk) and not IsEntityDead(clerk) then
                    if dressed[clerk] ~= lookName then setUp(clerk, near, lookName) end
                    local behave = Rob.behaviours[state.state]
                    if behave then behave(clerk, near, state) end
                else
                    dressed[clerk] = nil        -- set him up again if control comes (back) to us
                end

                -- His greeting, once per visit, for this player alone.
                local inside = inMainRoom(near, player)
                if inside and not greeted[near.id] and state.state == 'idle' and not IsEntityDead(clerk) then
                    greeted[near.id] = true
                    Rob.sayLocal(clerk, near, GetPlayerWantedLevel(cache.playerId) > 0 and 'SHOP_NO_COPS' or 'SHOP_GREET')
                elseif not inside and greeted[near.id] and #(pos - near.clerk.xyz) > 25.0 then
                    greeted[near.id] = nil
                end
            end
            Wait(250)
        else
            Wait(1000)
        end
    end
end)

exports('devState', function()
    local post, ped = Rob.near()
    if not post then return false end
    local state = Rob.state(post)
    return {
        post = post.id, key = post.key, state = state.state, look = state.look, clerk = ped and true or false,
        control = ped and NetworkHasControlOfEntity(ped) or false, dead = ped and IsEntityDead(ped) or false,
        coords = ped and GetEntityCoords(ped) or nil, heading = ped and GetEntityHeading(ped) or nil,
        health = ped and GetEntityHealth(ped) or nil,
    }
end)
