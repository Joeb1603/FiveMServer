-- The clerk as this client sees him. The server makes one networked ped per post (server/clerks.lua);
-- here every client finds the clerk of the post it is near, and the client the game has given control
-- of him makes him look and behave the way the post's state says. Control moves between players, so
-- this runs on every client and is applied again whenever control arrives here.

local NEAR_RANGE = 60.0     -- look for the clerk of a post within this range of it
local SPEECH = 'SPEECH_PARAMS_FORCE'

-- Ped components the looks are written for: head, hair, torso, legs, "special" (Rockstar's order).
local LOOK_COMPONENTS = { 0, 2, 3, 4, 8 }
local RBF_PLAYER_IMPACT = 16

local near          -- the post this client is near, or nil
local clerk         -- its clerk's ped handle, or nil
local dressed = {}  -- ped -> the look this client last put on him
local greeted = {}  -- post id -> true once he has greeted this player on this visit

--- What the clerk does in each state when this client simulates him: state -> function(ped, post, state).
--- client/holdup.lua adds the hold-up states.
Rob.behaviours = {}
--- Run on every client near a post, a few times a second: function(post, clerk or nil, state, owner).
Rob.watchers = {}

--- The post this client is near and its clerk (nil, nil when not near one; post, nil while he isn't there).
function Rob.near()
    if clerk and not DoesEntityExist(clerk) then clerk = nil end
    return near, clerk
end

--- A post's public state (see `publish` in server/clerks.lua).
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
    if look then    -- the stores' clerks have a look for the time of day; other shops' staff come as the game makes them
        for i, component in ipairs(LOOK_COMPONENTS) do
            SetPedComponentVariation(ped, component, look.parts[i][1], look.parts[i][2], 0)
        end
    end
    SetPedKeepTask(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetEntityIsTargetPriority(ped, true, 0.0)
    SetRagdollBlockingFlags(ped, RBF_PLAYER_IMPACT)
    SetPedCanEvasiveDive(ped, false)
    SetPedConfigFlag(ped, 17, true)             -- BlockNonTemporaryEvents survives a change of owner
    SetPedRelationshipGroupHash(ped, joaat('CIVMALE'))
    dressed[ped] = lookName
    if Rob.onSetUp then Rob.onSetUp(ped) end    -- a clerk who was fighting is made hostile again (client/extras.lua)
end

-- Lines the stores' clerks have that other shops' staff don't, and what they say instead: every moment of a hold-up
-- its own, as the game won't say one it has only just said (they were all the same scream, 2026-12-25).
local FALLBACK = {
    SHOP_SCARED = 'GENERIC_FRIGHTENED_HIGH', APOLOGY_NO_TROUBLE = 'GENERIC_SHOCKED_MED', SHOP_HURRYING = 'GENERIC_FRIGHTENED_MED',
    SHOP_REACT_TO_SHOUT = 'GENERIC_SHOCKED_HIGH', GUN_BEG = 'GENERIC_FRIGHTENED_HIGH', SHOP_THREATENED = 'GENERIC_INSULT_HIGH',
    SHOP_NO_ENTRY = 'GENERIC_SHOCKED_MED', SHOP_STUBBORN = 'GENERIC_INSULT_MED',
    SHOP_BRAVE = 'GENERIC_INSULT_HIGH', SHOP_NO_COPS = 'GENERIC_SHOCKED_MED', SHOP_GREET = 'GENERIC_HI',
}

-- And where that one won't take either: a line can die after a frame, and the game then refuses to say some of them
-- again (the "shocked" ones; measured 2026-12-25).
local SECOND = {
    SHOP_NO_ENTRY = 'GENERIC_INSULT_MED', SHOP_THREATENED = 'GENERIC_INSULT_MED', SHOP_STUBBORN = 'GENERIC_WHATEVER',
    APOLOGY_NO_TROUBLE = 'GENERIC_FRIGHTENED_MED', SHOP_REACT_TO_SHOUT = 'GENERIC_FRIGHTENED_MED', SHOP_HURRYING = 'GENERIC_FRIGHTENED_HIGH',
}

-- The voices Rockstar's shop scripts give their staff, by model. A model can have several, and the game may pick one
-- without the shop lines (the country gun shops' clerk greeted nobody, 2026-12-25).
local VOICES = {
    s_m_y_ammucity_01 = 'S_M_Y_AMMUCITY_01_WHITE_MINI_01', s_m_m_ammucountry = 'S_M_M_AMMUCOUNTRY_WHITE_MINI_01',
    u_m_y_tattoo_01 = 'U_M_Y_TATTOO_01_WHITE_MINI_01', s_f_m_fembarber = 'S_F_M_FEMBARBER_BLACK_MINI_01',
    s_m_m_hairdress_01 = 'S_M_M_HAIRDRESSER_01_BLACK_MINI_01', s_m_y_shop_mask = 'S_M_Y_SHOP_MASK_WHITE_MINI_01',
}

--- The game picks a ped's voice when he first speaks; until then he seems to have no line at all
--- (DoesContextExistForThisPed), so his first one was dropped or a plainer one said. Each client gives him his.
local function giveVoice(ped, post)
    local voice = VOICES[post.model:lower()]
    if voice then SetAmbientVoiceName(ped, voice) else SetPedVoiceFull(ped) end
end

local function speak(ped, post, context, second)
    local look = post.looks[Rob.state(post).look or 'day'] or post.looks.day
    if look then
        PlayPedAmbientSpeechWithVoiceNative(ped, context, look.voice, SPEECH, false)
        return
    end
    -- No voice of Rockstar's choosing: the ped's own, with a plainer line where it lacks this one.
    if not DoesContextExistForThisPed(ped, context, false) then context = second and SECOND[context] or FALLBACK[context] or context end
    PlayPedAmbientSpeechNative(ped, context, SPEECH)
end

local SAY_TRIES, SAY_CHECK_MS = 5, 150
local saying = 0

--- A line of his, heard by this player: for one everybody hears, every client says it (the game's own passing on,
--- PLAY_PED_AMBIENT_SPEECH_AND_CLONE, often didn't reach a robber whose partner's client had the clerk). A line that
--- cuts off one he is still saying often dies after a frame, so it is said again until it takes (measured
--- 2026-12-25: 1 to 3 tries).
function Rob.say(ped, post, context)
    saying = saying + 1
    local mine = saying
    CreateThread(function()
        for try = 1, SAY_TRIES do
            speak(ped, post, context, try > 2)
            Wait(SAY_CHECK_MS)
            if mine ~= saying or not DoesEntityExist(ped) or IsEntityDead(ped) or IsAnySpeechPlaying(ped) then
                return
            end
        end
    end)
end

--- Keeps an entity of the post (the clerk, the bag, a scene till) in the shop's interior, as their hold-up does
--- (RETAIN_ENTITY_IN_INTERIOR with GET_INTERIOR_AT_COORDS(vRegStaff)). Without it a clerk let go by the till scene
--- could lose the interior and drop through its floor (three of the barbers, 2026-11-29). Once per entity, as theirs:
--- every call takes the entity out of the interior's list and puts it back, and it isn't drawn that frame. Called
--- every 250 ms, the clerk blinked out four times a second (Joe, 2026-11-29: "the shop keeper ... is flickering";
--- measured on a recording of the Hawick Suburban, `tools/fivem/flicker.py`).
local retained = {}     -- entity -> true once retained here (dropped when control goes, to be done again on its return)

function Rob.retain(entity, post)
    if not entity or retained[entity] or not DoesEntityExist(entity) then return end
    local c = post.clerk
    local interior = GetInteriorAtCoords(c.x, c.y, c.z)
    if interior == 0 then return end
    -- RETAIN_ENTITY_IN_INTERIOR: FiveM's Lua only has it under its hash
    Citizen.InvokeNative(0xEE4B783969C74BA1, entity, interior)
    retained[entity] = true
end

--- Control of an entity went to another client: retain it again if it comes back.
function Rob.unretain(entity)
    if entity then retained[entity] = nil end
end

local STALL_RANGE = 5.0

--- Is a ped in the store's main room (where the counter is)?
function Rob.inMainRoom(post, ped)
    -- The mask stall is outdoors: no room to go by (and everyone outdoors is in room 0), so it is the ground round it.
    if post.rooms.main == 0 then return #(GetEntityCoords(ped) - post.clerk.xyz) <= STALL_RANGE end
    local room = GetRoomKeyFromEntity(ped) & 0xFFFFFFFF
    return room == post.rooms.main or (post.rooms.main2 ~= 0 and room == post.rooms.main2)
end

local OWN_MANNER = { guns = true, tattoo = true, barber = true }
local lastTurn, lastFaced = 0, nil

--- Standing at the counter: he looks at whoever is in the shop and turns to face them now and then.
function Rob.behaviours.idle(ped, post, state)
    -- The gun shop clerk, the tattoo artist and the barber have their own manner (pd_guns/client/clerk.lua,
    -- pd_tattoo/client/artist.lua, pd_barber/client/keeper.lua).
    if OWN_MANNER[post.kind] then return end
    -- Whoever he is telling to unmask, else the player whose game runs him.
    local warned = state and state.warning and GetPlayerFromServerId(state.warning) or -1
    local player = warned ~= -1 and GetPlayerPed(warned) or cache.ped
    if player ~= lastFaced then lastFaced, lastTurn = player, 0 end
    if not Rob.inMainRoom(post, player) then return end
    local now = GetGameTimer()
    if now - lastTurn >= 5000 and GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_TURN_PED_TO_FACE_ENTITY')) ~= 1 then
        lastTurn = now
        TaskTurnPedToFaceEntity(ped, player, 10000)
        TaskLookAtEntity(ped, player, -1, 2048, 3)
    end
end

CreateThread(function()
    while true do
        local player = cache.ped
        local pos = GetEntityCoords(player)
        local post = nearestPost(pos)
        if post ~= near then
            if near and not post and Rob.leftPosts then Rob.leftPosts() end
            near, clerk = post, nil
        end
        if near then
            if not clerk or not DoesEntityExist(clerk) then
                clerk = findClerk(near)
                if clerk then giveVoice(clerk, near) end
            end
            local state = Rob.state(near)
            local owner = false
            if clerk then
                local dead = IsEntityDead(clerk)
                owner = NetworkHasControlOfEntity(clerk)
                if owner then
                    Rob.retain(clerk, near)
                    local bag = Entity(clerk).state.pdClerk
                    local lookName = bag and bag.look or 'day'
                    if not dead and dressed[clerk] ~= lookName then setUp(clerk, near, lookName) end
                    local behave = Rob.behaviours[state.state]
                    if not dead and Rob.reaching(clerk, state) then behave = nil end     -- the alarm (client/alarm.lua)
                    if behave and (not dead or state.state == 'dead') then behave(clerk, near, state) end
                else
                    dressed[clerk] = nil        -- set him up again if control comes (back) to us
                    Rob.unretain(clerk)
                end

                if state.reach then Rob.holdReach(clerk) end

                -- His greeting, once per visit, for this player alone. The staff with a manner of their own greet
                -- from their own scripts (they were greeting twice, 2026-12-25).
                local inside = Rob.inMainRoom(near, player)
                if inside and not greeted[near.id] and state.state == 'idle' and not dead and not OWN_MANNER[near.kind] then
                    greeted[near.id] = true
                    -- Masked, or with a gun out: he has something else to say (server/warnings.lua).
                    if not Rob.unwelcome(near) then
                        Rob.tell(near, clerk, GetPlayerWantedLevel(cache.playerId) > 0 and 'noCops' or 'greet')
                    end
                elseif not inside and greeted[near.id] and #(pos - near.clerk.xyz) > 25.0 then
                    greeted[near.id] = nil
                end
            end
            for i = 1, #Rob.watchers do Rob.watchers[i](near, clerk, state, owner) end
            Wait(250)
        else
            Wait(1000)
        end
    end
end)

--- For a resource with one of our clerks behind its counter (pd_guns): the clerk standing within `range` of
--- a point. Returns his ped, whether he is serving (nothing going on), and whether this client simulates him.
exports('clerkAt', function(coords, range)
    local post, ped = Rob.near()
    if not post or not ped or IsEntityDead(ped) or #(coords - post.clerk.xyz) > (range or 3.0) then return nil, false, false end
    return ped, Rob.state(post).state == 'idle', NetworkHasControlOfEntity(ped)
end)

--- For a shop's own "press E" prompt (pd_guns, pd_clothing): is somebody serving at the counter within
--- `range` of a point? True where there is no post of ours.
exports('servingAt', function(coords, range)
    for _, post in pairs(Rob.posts) do
        if #(coords - post.clerk.xyz) <= (range or 8.0) then return Rob.state(post).state == 'idle' end
    end
    return true
end)

--- Is there a post of ours within `range` of a point? (pd_barber: use our clerk, or make its own.)
exports('hasPostAt', function(coords, range)
    for _, post in pairs(Rob.posts) do
        if #(coords - post.clerk.xyz) <= (range or 8.0) then return true end
    end
    return false
end)

exports('devState', function()
    local post, ped = Rob.near()
    if not post then return false end
    local state = Rob.state(post)
    local scene = state.scene and NetworkGetLocalSceneFromNetworkId(state.scene) or -1
    local bag = Rob.prop and Rob.prop(post, 'bag')
    return {
        post = post.id, key = post.key, state = state.state, look = state.look, clerk = ped and true or false,
        control = ped and NetworkHasControlOfEntity(ped) or false, dead = ped and IsEntityDead(ped) or false,
        coords = ped and GetEntityCoords(ped) or nil, heading = ped and GetEntityHeading(ped) or nil,
        health = ped and GetEntityHealth(ped) or nil,
        rate = state.rate, bag = state.bag, till = state.till, robber = state.robber, line = state.line,
        scenePhase = scene ~= -1 and IsSynchronizedSceneRunning(scene) and GetSynchronizedScenePhase(scene) or nil,
        bagCoords = bag and GetEntityCoords(bag) or nil, bagVisible = bag and IsEntityVisible(bag) or nil,
        tillProp = Rob.prop and Rob.prop(post, 'till') ~= nil or false,
        wanted = GetPlayerWantedLevel(cache.playerId),
    }
end)
