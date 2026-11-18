-- What the clerk does during a hold-up, on the client that simulates him (Rockstar's PROCESS_STAFF_BODY):
-- wary when a weapon is out, their till scene with the cash bag and the till drawer, hands up, running
-- for the back room. The server decides the state (server/robbery.lua); this only acts it out, and is
-- written so that another client can take over half way (control of the clerk moves between players).

local R = Rob.rules
local DICT = 'mp_am_hold_up'
local SCENE_ANIM = 'holdup_victim_20s'
-- Their flags for the scene: the clerk can't be interrupted except by weapon damage; everything uses physics,
-- stops the scene when it aborts and keeps its velocity (so the bag drops where it was let go).
local PED_SCENE_FLAGS = 4 | 1 | 8 | 128 | 16
local PROP_SCENE_FLAGS = 1 | 8 | 128
local RBF_PLAYER_IMPACT = 16
local AF_LOOPING, AF_UPPERBODY, AF_SECONDARY = 1, 16, 32
local AF_EXIT_AFTER_INTERRUPTED, AF_USE_KINEMATIC_PHYSICS = 8192, 262144
local TASK_WAITING, TASK_PERFORMING = 0, 1

-- What he says when the server raises a cue (all three clerk voices have these lines).
local LINES = {
    scared = 'SHOP_SCARED', begin = 'APOLOGY_NO_TROUBLE', hurry = 'SHOP_HURRYING', shout = 'SHOP_REACT_TO_SHOUT',
    done = 'GUN_BEG', panic = 'GENERIC_FRIGHTENED_HIGH', brave = 'SHOP_BRAVE',
    threat = 'SHOP_THREATENED', dunno = 'GUN_BEG',
}

local said = {}       -- post id -> { cue -> how many times this client has heard it raised }
local hidden = {}     -- post id -> true while the map's own till is hidden here
local lastState = {}  -- post id -> the state this client last saw

local function loadDict(dict)
    if HasAnimDictLoaded(dict) then return true end
    RequestAnimDict(dict)
    return false
end

local function loadModel(name)
    local hash = joaat(name)
    if HasModelLoaded(hash) then return hash end
    RequestModel(hash)
    return nil
end

--- The player the clerk is dealing with (who drew on him), as a ped.
local function robberPed(state)
    if state.robber then
        local player = GetPlayerFromServerId(state.robber)
        if player ~= -1 then
            local ped = GetPlayerPed(player)
            if ped ~= 0 then return ped end
        end
    end
    return cache.ped
end

--- The scene's cash bag or till drawer, if there is one at this post.
function Rob.prop(post, name)
    local s = post.scene
    local entity = GetClosestObjectOfType(s.x, s.y, s.z, 3.0, joaat(Rob.models[name]), false, false, false)
    return entity ~= 0 and entity or nil
end

--- The local handle of the post's till scene, or nil when it isn't running here.
local function runningScene(state)
    if not state.scene then return nil end
    local scene = NetworkGetLocalSceneFromNetworkId(state.scene)
    if scene == -1 or not IsSynchronizedSceneRunning(scene) then return nil end
    return scene
end

local function taskActive(ped, name)
    local status = GetScriptTaskStatus(ped, joaat(name))
    return status == TASK_WAITING or status == TASK_PERFORMING
end
Rob.taskActive = taskActive

-- ---- the till scene -----------------------------------------------------------------------------------------

--- Makes the bag and the till drawer for the scene (or finds the ones already there). Returns bag, till once
--- both exist and this client controls them; nil while still waiting.
local function sceneProps(post)
    local bagModel, tillModel = loadModel(Rob.models.bag), loadModel(Rob.models.till)
    if not bagModel or not tillModel then return nil end
    local bag, till = Rob.prop(post, 'bag'), Rob.prop(post, 'till')
    if not till then
        till = CreateObject(tillModel, post.till.x, post.till.y, post.till.z - 0.12, true, true, false)
        SetEntityHeading(till, post.till.w)
        FreezeEntityPosition(till, true)
    end
    if not bag then
        bag = CreateObject(bagModel, post.bag.x, post.bag.y, post.bag.z, true, true, false)
        SetEntityHeading(bag, post.bag.w)
        SetEntityCollision(bag, false, false)
        SetEntityInvincible(bag, true)
        SetEntityVisible(bag, false, false)     -- he takes it out from under the counter part way through
    end
    if not DoesEntityExist(bag) or not DoesEntityExist(till) then return nil end
    for _, prop in ipairs({ bag, till }) do
        if not NetworkHasControlOfEntity(prop) then
            NetworkRequestControlOfEntity(prop)
            return nil
        end
    end
    return bag, till
end

local starting = {}   -- post id -> time this client started the scene (until the server's state shows it)

local function startScene(ped, post, state)
    if not loadDict(DICT) then return end
    local bag, till = sceneProps(post)
    if not bag then return end
    StopAnimTask(ped, DICT, 'wary_loop', -4.0)
    ClearPedSecondaryTask(ped)
    TaskLookAtEntity(ped, robberPed(state), 30000, 2048, 3)
    SetFacialIdleAnimOverride(ped, 'mood_stressed_1', 0)
    local s = post.scene
    local scene = NetworkCreateSynchronisedScene(s.x, s.y, s.z, 0.0, 0.0, s.w, 2, true, false, 1.0, 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, scene, DICT, SCENE_ANIM, 4.0, -1.5, PED_SCENE_FLAGS, RBF_PLAYER_IMPACT, 1000.0, 0)
    SetEntityDynamic(bag, true)
    NetworkAddEntityToSynchronisedScene(bag, scene, DICT, SCENE_ANIM .. '_bag', 4.0, -4.0, PROP_SCENE_FLAGS)
    NetworkAddEntityToSynchronisedScene(till, scene, DICT, SCENE_ANIM .. '_till', 4.0, -4.0, PROP_SCENE_FLAGS)
    NetworkStartSynchronisedScene(scene)
    starting[post.id] = GetGameTimer()
    TriggerServerEvent('pd_robbery:server:props', post.id, NetworkGetNetworkIdFromEntity(bag), NetworkGetNetworkIdFromEntity(till), scene)
end

local function stopScene(post, state)
    if runningScene(state) then NetworkStopSynchronisedScene(state.scene) end
    starting[post.id] = nil
    -- The bag stays where it was let go: on the counter when he was done, wherever his hand was otherwise.
    local bag = Rob.prop(post, 'bag')
    if bag and NetworkHasControlOfEntity(bag) and IsEntityVisible(bag) then
        SetEntityCollision(bag, true, true)
    end
end

--- Ends the till scene here if it is (or may be) running. For the states that cut it short.
function Rob.endScene(post, state)
    if runningScene(state) or starting[post.id] then stopScene(post, state) end
end

--- Is the till scene still running on this client?
function Rob.sceneRunning(state)
    return runningScene(state) ~= nil
end

-- ---- shops without the till scene (clothes and gun shops) -----------------------------------------------------

local TILL_DICT = 'oddjobs@shop_robbery@rob_till'
local bagMadeAt = {}    -- post id -> when this client put the bag on the counter
local walkStarted = {}  -- post id -> when this client sent the clerk to the till
local scared = {}       -- post id -> the clerk was given the scared walk

--- Ours: in the shops without their scene the clerk walks to the till; with a gun on him that walk was a calm
--- stroll (feedback 2026-11-17: the barber casually walked over). He walks scared, a little faster.
local function scaredWalk(ped, on)
    if on then
        local set = IsPedMale(ped) and 'move_m@scared' or 'move_f@scared'
        RequestAnimSet(set)
        local t = GetGameTimer() + 1000
        while not HasAnimSetLoaded(set) and GetGameTimer() < t do Wait(0) end
        if HasAnimSetLoaded(set) then SetPedMovementClipset(ped, set, 0.25) end
    else
        ResetPedMovementClipset(ped, 0.25)
    end
end

--- Emptying the till the plain way: to the till, facing it, then the same hands-in-the-drawer loop a player uses.
local function simpleEmptying(ped, post)
    if not loadDict(TILL_DICT) then return end
    local spot = Rob.tillSpot(post)
    local pos = GetEntityCoords(ped)
    local away = math.sqrt((pos.x - spot.x) ^ 2 + (pos.y - spot.y) ^ 2)
    if IsEntityPlayingAnim(ped, TILL_DICT, 'loop', 3) then
        -- Turned or pushed off the till while at it (the robber walking round the counter, a bump): stop and
        -- square up to it again. Before, the loop was never checked again once it started, and he emptied the
        -- till facing the wrong way (feedback 2026-11-17).
        local off = math.abs((GetEntityHeading(ped) - post.till.w + 540.0) % 360.0 - 180.0)
        if off <= 25.0 and away <= 0.9 then return end
        StopAnimTask(ped, TILL_DICT, 'loop', -4.0)
        ClearPedTasks(ped)
    end
    local started = walkStarted[post.id]
    -- Close enough, or the walk got as near as the counter lets him (a stool or the counter's edge can keep him
    -- a little short of the spot, and the walk task then never finishes): the till is within reach.
    local arrived = away <= 0.35 or (away <= 0.75 and started and GetGameTimer() - started > 2500)
    if not arrived then
        if not taskActive(ped, 'SCRIPT_TASK_GO_STRAIGHT_TO_COORD') then
            if not started then
                StopAnimTask(ped, DICT, 'wary_loop', -4.0)
                ClearPedSecondaryTask(ped)
                TaskClearLookAt(ped)            -- the wary state's look at the robber turned him off the till
                SetFacialIdleAnimOverride(ped, 'mood_stressed_1', 0)
                scaredWalk(ped, true)
                scared[post.id] = true
                walkStarted[post.id] = GetGameTimer()
            end
            TaskGoStraightToCoord(ped, spot.x, spot.y, pos.z, 1.5, 5000, post.till.w, 0.1)
        end
        return
    end
    -- Face the till before reaching into it (the walk's final heading is skipped when he starts close by).
    local off = math.abs((GetEntityHeading(ped) - post.till.w + 540.0) % 360.0 - 180.0)
    if off > 15.0 then
        if not taskActive(ped, 'SCRIPT_TASK_ACHIEVE_HEADING') then
            ClearPedTasks(ped)
            TaskAchieveHeading(ped, post.till.w + 0.0, 800)
        end
        return
    end
    walkStarted[post.id] = nil
    TaskPlayAnim(ped, TILL_DICT, 'loop', 4.0, -4.0, -1, AF_LOOPING, 0.0, false, false, false)
end

--- Done: the bag is on the counter, the hands go up.
local function simpleHandsup(ped, post, state)
    if IsEntityPlayingAnim(ped, TILL_DICT, 'loop', 3) then StopAnimTask(ped, TILL_DICT, 'loop', -4.0) end
    if state.bag == 'ready' and not Rob.prop(post, 'bag') and GetGameTimer() - (bagMadeAt[post.id] or 0) > 3000 then
        local model = loadModel(Rob.models.bag)
        if model then
            bagMadeAt[post.id] = GetGameTimer()
            local bag = CreateObject(model, post.bag.x, post.bag.y, post.bag.z + 0.25, true, true, false)
            PlaceObjectOnGroundProperly(bag)
            -- Under the mask stall's awning it snaps up onto the cap ledge: then it goes on the measured surface.
            if GetEntityCoords(bag).z > post.bag.z + 0.3 then
                local low = GetModelDimensions(model)
                SetEntityCoordsNoOffset(bag, post.bag.x, post.bag.y, post.bag.z - low.z, false, false, false)
            end
            FreezeEntityPosition(bag, true)
            SetEntityInvincible(bag, true)
            TriggerServerEvent('pd_robbery:server:props', post.id, NetworkGetNetworkIdFromEntity(bag))
        end
    end
    if IsPedRagdoll(ped) or taskActive(ped, 'SCRIPT_TASK_HANDS_UP') then return end
    TaskHandsUp(ped, -1, robberPed(state), -1, false)
    SetPedKeepTask(ped, true)
end

--- Frightened off: Rockstar's shop staff cower where they are.
local function simpleFlee(ped)
    if IsEntityPlayingAnim(ped, TILL_DICT, 'loop', 3) then StopAnimTask(ped, TILL_DICT, 'loop', -4.0) end
    if IsPedRagdoll(ped) or taskActive(ped, 'SCRIPT_TASK_COWER') then return end
    ClearFacialIdleAnimOverride(ped)
    SetBlockingOfNonTemporaryEvents(ped, true)
    TaskCower(ped, -1)
    SetPedKeepTask(ped, true)
end

-- ---- what he does in each state -----------------------------------------------------------------------------

local behaviours = Rob.behaviours
local baseIdle = behaviours.idle

function behaviours.idle(ped, post, state)
    if IsEntityPlayingAnim(ped, DICT, 'wary_loop', 3) then
        StopAnimTask(ped, DICT, 'wary_loop', -4.0)
        ClearFacialIdleAnimOverride(ped)
    end
    if scared[post.id] then scaredWalk(ped, false) scared[post.id] = nil end
    baseIdle(ped, post, state)
end

--- A weapon is out: he watches whoever holds it.
function behaviours.wary(ped, post, state)
    if not loadDict(DICT) then return end
    if not IsEntityPlayingAnim(ped, DICT, 'wary_loop', 3) then
        TaskPlayAnim(ped, DICT, 'wary_loop', 4.0, -4.0, -1, AF_LOOPING | AF_UPPERBODY | AF_SECONDARY, 0.0, false, false, false)
        TaskLookAtEntity(ped, robberPed(state), -1, 2048, 3)
        -- Ours: the face shows it too (the loop alone barely read on the barbers: feedback 2026-11-17).
        SetFacialIdleAnimOverride(ped, 'mood_stressed_1', 0)
    end
    if not Rob.hasScene(post) then scared[post.id] = true end
end

--- Filling the bag: their scene, at the speed the server gives.
function behaviours.emptying(ped, post, state)
    if not Rob.hasScene(post) then return simpleEmptying(ped, post) end
    local scene = runningScene(state)
    if scene then
        SetSynchronizedSceneRate(scene, (state.rate or R.rateMin) + 0.0)
        local bag = Rob.prop(post, 'bag')
        if bag and not IsEntityVisible(bag) and GetSynchronizedScenePhase(scene) > R.bagShown and NetworkHasControlOfEntity(bag) then
            SetEntityVisible(bag, true, false)
            SetEntityCollision(bag, true, true)
        end
        return
    end
    -- Not running here. Started a moment ago (by us or the client before us)? Then wait for it to show up.
    if IsEntityPlayingAnim(ped, DICT, SCENE_ANIM, 3) then return end
    if starting[post.id] and GetGameTimer() - starting[post.id] < 3000 then return end
    if not IsPedRagdoll(ped) then startScene(ped, post, state) end
end

--- The register is done: hands up, facing whoever robbed him.
function behaviours.handsup(ped, post, state)
    if not Rob.hasScene(post) then return simpleHandsup(ped, post, state) end
    local scene = runningScene(state)
    if scene and GetSynchronizedScenePhase(scene) < 0.95 then
        SetSynchronizedSceneRate(scene, R.rateMax + 0.0)    -- the server's clock is ahead of the scene here: catch up
        local bag = Rob.prop(post, 'bag')
        if bag and not IsEntityVisible(bag) and NetworkHasControlOfEntity(bag) then
            SetEntityVisible(bag, true, false)
            SetEntityCollision(bag, true, true)
        end
        return
    end
    if scene or starting[post.id] then stopScene(post, state) end
    if IsPedRagdoll(ped) or taskActive(ped, 'SCRIPT_TASK_HANDS_UP') then return end
    TaskHandsUp(ped, -1, robberPed(state), -1, false)
    SetRagdollBlockingFlags(ped, RBF_PLAYER_IMPACT)
    SetPedKeepTask(ped, true)
end

--- He runs for the back room and cowers there (their sequence).
function behaviours.flee(ped, post, state)
    if not Rob.hasScene(post) then return simpleFlee(ped) end
    if runningScene(state) or starting[post.id] then stopScene(post, state) end
    if not loadDict(DICT) then return end
    if taskActive(ped, 'SCRIPT_TASK_PERFORM_SEQUENCE') or IsPedRagdoll(ped) then return end
    if IsEntityPlayingAnim(ped, DICT, 'cower_loop', 3) or IsEntityPlayingAnim(ped, DICT, 'cower_intro', 3) then return end
    ClearPedSecondaryTask(ped)
    ClearFacialIdleAnimOverride(ped)
    local c = post.cower
    local there = #(GetEntityCoords(ped) - c.xyz) < 1.5
    local sequence = OpenSequenceTask()
    if not there then
        TaskFollowNavMeshToCoord(0, c.x, c.y, c.z, 2.0, -1, 0.25, 0, c.w)
    end
    TaskPlayAnim(0, DICT, 'cower_intro', 8.0, -4.0, -1, AF_USE_KINEMATIC_PHYSICS, 0.0, false, false, false)
    TaskPlayAnim(0, DICT, 'cower_loop', 8.0, -4.0, -1, AF_LOOPING | AF_EXIT_AFTER_INTERRUPTED | AF_USE_KINEMATIC_PHYSICS, 0.0, false, false, false)
    CloseSequenceTask(sequence)
    TaskPerformSequence(ped, sequence)
    ClearSequenceTask(sequence)
    SetPedKeepTask(ped, true)
end

--- Dead: the scene, if it was running, ends where it was.
function behaviours.dead(_, post, state)
    if runningScene(state) or starting[post.id] then stopScene(post, state) end
end

-- ---- every client -------------------------------------------------------------------------------------------

local CASH_BANK = 'SCRIPT\\MARKET_CASH_REGISTER'
local bankLoaded = false

--- Called when the player is no longer near any post: the sound bank can go.
function Rob.leftPosts()
    if bankLoaded then ReleaseNamedScriptAudioBank(CASH_BANK) end
    bankLoaded = false
end

--- Deletes the scene's bag or till drawer at a post, if this client is the one that can.
local function removeProp(post, name)
    local prop = Rob.prop(post, name)
    if prop and NetworkHasControlOfEntity(prop) then
        SetEntityAsMissionEntity(prop, true, true)
        DeleteEntity(prop)
    end
end

--- Runs on every client near the post, a few times a second: hides the map's own till while the scene's
--- drawer stands in for it, has the clerk say his lines (on the client simulating him, heard by all) and
--- clears up when the store is back to normal.
Rob.watchers[#Rob.watchers + 1] = function(post, clerk, state, owner)
    local id = post.id

    -- The till's own sounds (the drawer, the cash) are in a sound bank the game only loads on request, as
    -- Rockstar's hold-up script does while a player is at a store. Asked for until it is there.
    if not bankLoaded then bankLoaded = RequestScriptAudioBank(CASH_BANK, false) and true or false end

    -- The map's till and the scene's till drawer are the same model: only one of them at a time.
    local till = state.state ~= 'idle' and Rob.prop(post, 'till')
    if till and not hidden[id] then
        for _, hide in ipairs(post.hides) do
            CreateModelHide(hide.pos.x, hide.pos.y, hide.pos.z, hide.radius, joaat(hide.model), true)
        end
        hidden[id] = true
    elseif not till and hidden[id] then
        for _, hide in ipairs(post.hides) do
            RemoveModelHide(hide.pos.x, hide.pos.y, hide.pos.z, hide.radius, joaat(hide.model), false)
        end
        hidden[id] = nil
    end

    -- A bag that has been taken goes, also when the server never learned which object it was.
    if state.bag == 'taken' then removeProp(post, 'bag') end

    -- His lines. A client that walks in half way doesn't repeat what was said before it came.
    local heard = said[id]
    local cues = state.cue or {}
    if not heard then
        heard = {}
        for name, count in pairs(cues) do heard[name] = count end
        said[id] = heard
    end
    for name, count in pairs(cues) do
        if count > (heard[name] or 0) then
            heard[name] = count
            if owner and clerk and not IsEntityDead(clerk) and LINES[name] then Rob.say(clerk, post, LINES[name]) end
        end
    end

    if state.state == 'idle' then
        -- Back to normal: anything of the scene the server didn't know about goes (also what an earlier run of
        -- this resource left behind), and so does the blood.
        removeProp(post, 'bag')
        removeProp(post, 'till')
        if lastState[id] ~= 'idle' then
            said[id], starting[id], walkStarted[id] = {}, nil, nil
            RemoveDecalsInRange(post.scene.x, post.scene.y, post.scene.z, 10.0)
        end
    end
    lastState[id] = state.state
end

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for id in pairs(hidden) do
        for _, hide in ipairs(Rob.posts[id].hides) do
            RemoveModelHide(hide.pos.x, hide.pos.y, hide.pos.z, hide.radius, joaat(hide.model), false)
        end
    end
end)
