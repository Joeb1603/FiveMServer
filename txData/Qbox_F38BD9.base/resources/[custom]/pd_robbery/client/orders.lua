-- What a clerk with their hands up does when told to (server/orders.lua): stands there, walks out into the open, kneels
-- and gets up again. On the client simulating them, and written so another can take over at any point.

local WALK = 1.0
local DICT = 'mp_am_hold_up'
local ARREST = 'random@arrests'         -- Rockstar's arrest scenes: down on the knees, stay, get up (re_arrests.sc)
local DOWN, KNEEL, GET_UP = 'idle_2_hands_up', 'kneeling_arrest_idle', 'kneeling_arrest_get_up'
local DOWN_FROM = 0.33        -- before that the clip raises the hands, which are up already
local HANDS_DICT, HANDS = 'missminuteman_1ig_2', 'handsup_base'      -- hands up while walking, on the upper body
local AF_LOOPING, AF_UPPERBODY, AF_SECONDARY = 1, 16, 32
local NEAR, WALK_MAX_MS = 0.6, 15000

local walks = {}        -- post id -> { run, since, done }: the walk out, as this client runs it

local function load(dict)
    if HasAnimDictLoaded(dict) then return true end
    RequestAnimDict(dict)
    return false
end

local function playing(ped, clip) return IsEntityPlayingAnim(ped, ARREST, clip, 3) end

local function lowerWalkingHands(ped)
    if IsEntityPlayingAnim(ped, HANDS_DICT, HANDS, 3) then StopAnimTask(ped, HANDS_DICT, HANDS, -4.0) end
end

--- On the way out into the open. True while walking there.
local function walkOut(ped, post, state)
    local to, c = post.open, GetEntityCoords(ped)
    if not to then return false end
    local walk = walks[post.id]
    if not walk or walk.run ~= state.run then
        walk = { run = state.run }
        walks[post.id] = walk
    end
    if walk.done then return false end
    local now = GetGameTimer()
    if #(c.xy - to.xy) <= NEAR or walk.since and now - walk.since > WALK_MAX_MS then     -- there, or as far as they got
        walk.done = true
        lowerWalkingHands(ped)
        ClearPedTasks(ped)
        return false
    end
    if not load(HANDS_DICT) then return true end
    if not Rob.taskActive(ped, 'SCRIPT_TASK_FOLLOW_NAV_MESH_TO_COORD') then
        walk.since = walk.since or now
        TaskFollowNavMeshToCoord(ped, to.x, to.y, to.z, WALK, -1, 0.25, 0, to.w)
        SetPedKeepTask(ped, true)
    end
    if not IsEntityPlayingAnim(ped, HANDS_DICT, HANDS, 3) then
        TaskPlayAnim(ped, HANDS_DICT, HANDS, 4.0, -4.0, -1, AF_LOOPING | AF_UPPERBODY | AF_SECONDARY, 0.0, false, false, false)
    end
    return true
end

--- The order they are carrying out. True while that decides what they do (else: hands up where they stand).
local function obey(ped, post, state)
    if IsPedRagdoll(ped) then return true end
    if state.down then
        if playing(ped, KNEEL) or playing(ped, DOWN) or not load(ARREST) then return true end
        lowerWalkingHands(ped)
        local sequence = OpenSequenceTask()
        TaskPlayAnim(0, ARREST, DOWN, 4.0, -4.0, -1, 0, DOWN_FROM, false, false, false)
        TaskPlayAnim(0, ARREST, KNEEL, 8.0, -4.0, -1, AF_LOOPING, 0.0, false, false, false)
        CloseSequenceTask(sequence)
        TaskPerformSequence(ped, sequence)
        ClearSequenceTask(sequence)
        SetPedKeepTask(ped, true)
        return true
    end
    if playing(ped, KNEEL) or playing(ped, DOWN) then
        TaskPlayAnim(ped, ARREST, GET_UP, 4.0, -4.0, -1, 0, 0.0, false, false, false)
        return true
    end
    if playing(ped, GET_UP) and GetEntityAnimCurrentTime(ped, ARREST, GET_UP) < 0.75 then return true end
    return state.out ~= nil and walkOut(ped, post, state)
end

local behaviours = Rob.behaviours

--- Aimed at: hands up, facing whoever aims. The same as with the till done, which is where the rest of it is.
function behaviours.held(ped, _, state)
    if IsEntityPlayingAnim(ped, DICT, 'wary_loop', 3) then StopAnimTask(ped, DICT, 'wary_loop', -4.0) end
    if IsPedRagdoll(ped) or Rob.taskActive(ped, 'SCRIPT_TASK_HANDS_UP') then return end
    SetFacialIdleAnimOverride(ped, 'mood_stressed_1', 0)
    TaskHandsUp(ped, -1, Rob.robberPed(state), -1, false)
    SetPedKeepTask(ped, true)
end

local baseHandsup = behaviours.handsup
function behaviours.handsup(ped, post, state)
    if not Rob.sceneBusy(post, state) and obey(ped, post, state) then return end
    baseHandsup(ped, post, state)
end

-- The gun is down again and nothing was asked: so are the hands.
for _, name in ipairs({ 'idle', 'wary' }) do
    local base = behaviours[name]
    behaviours[name] = function(ped, post, state)
        if Rob.taskActive(ped, 'SCRIPT_TASK_HANDS_UP') then ClearPedTasks(ped) end
        base(ped, post, state)
    end
end

local dropped = {}      -- post id -> the robbery (state.run) in which this client ended the order

--- They run, or fight (client/extras.lua): that ends what they were told to do. Kneeling is a task sequence that never
--- ends by itself, and so is having stepped aside; the run to the back room waits for one to be over.
function Rob.dropOrder(ped, post, state)
    lowerWalkingHands(ped)
    if dropped[post.id] == state.run then return end
    dropped[post.id] = state.run
    if Rob.taskActive(ped, 'SCRIPT_TASK_PERFORM_SEQUENCE') then ClearPedTasks(ped) end
end
