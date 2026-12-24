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
-- Ours: the bag where its throw may be turned (every shop but the stores, throwBag). Theirs has
-- SYNCED_SCENE_ON_ABORT_STOP_SCENE (8), so taking the bag into its own scene for the turn stopped the clerk's
-- scene at the throw: he froze at 0.86, and a moment later the fill started again from 0 (Joe, 2026-12-11).
local TURNED_BAG_FLAGS = 1 | 128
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
local lastState = {}  -- post id -> the state this client last saw
local lastRun = {}    -- post id -> the robbery (state.run) this client last saw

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
Rob.robberPed = robberPed

--- The scene's cash bag or till drawer, if there is one at this post.
function Rob.prop(post, name)
    if name == 'till' then
        local main = Rob.mainTill(post)
        if main then return Rob.standIn(main) end
    end
    local s = post.scene
    local entity = GetClosestObjectOfType(s.x, s.y, s.z, 3.0, joaat(Rob.models[name]), false, false, false)
    return entity ~= 0 and entity or nil
end

--- The local handle of the post's till scene, or nil when it isn't running here. `which` = 2: the till's own
--- scene, where the till's counter isn't at a store's height (see placement).
--- Network scene ids are used again once a scene ends: the drawer held open (Rob.holdDrawer) or the bag's turned
--- throw can take the id the clerk's scene had, so his is only the one he plays their anim in (2026-12-11: a held
--- drawer passed for his scene, and its rate was set).
local function runningScene(state, which)
    local net = which == 2 and state.scene2 or state.scene
    if not net then return nil end
    local scene = NetworkGetLocalSceneFromNetworkId(net)
    if scene == -1 or not IsSynchronizedSceneRunning(scene) then return nil end
    if which ~= 2 then
        local ped = state.net and NetworkGetEntityFromNetworkId(state.net) or 0
        if ped == 0 or not IsEntityPlayingAnim(ped, DICT, SCENE_ANIM, 3) then return nil end
    end
    return scene
end

local function setRate(state, rate)
    for which = 1, 2 do
        local scene = runningScene(state, which)
        if scene then SetSynchronizedSceneRate(scene, rate + 0.0) end
    end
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
        if Rob.hasScene(post) then
            till = CreateObject(tillModel, post.till.x, post.till.y, post.till.z - 0.12, true, true, false)
            SetEntityHeading(till, post.till.w)
            FreezeEntityPosition(till, true)
            local main = Rob.mainTill(post)
            if main then Rob.hideTill(main) end     -- the map's goes on the same frame, not at the watcher's next look
        else
            till = Rob.makeStandIn(Rob.mainTill(post))
            if not till then return nil end
        end
    end
    if not bag then
        bag = CreateObject(bagModel, post.bag.x, post.bag.y, post.bag.z, true, true, false)
        SetEntityHeading(bag, post.bag.w)
        SetEntityCollision(bag, false, false)
        SetEntityInvincible(bag, true)
        SetEntityVisible(bag, false, false)     -- he takes it out from under the counter part way through
    end
    if not DoesEntityExist(bag) or not DoesEntityExist(till) then return nil end
    Rob.retain(bag, post)
    Rob.retain(till, post)
    for _, prop in ipairs({ bag, till }) do
        if not NetworkHasControlOfEntity(prop) then
            NetworkRequestControlOfEntity(prop)
            return nil
        end
    end
    return bag, till
end

local starting = {}   -- post id -> time this client started the scene (until the server's state shows it)
local walkStarted = {}  -- post id -> when this client sent the clerk to the till
local scared = {}       -- post id -> the clerk was given the scared walk

--- Where the clerk walks to the till (the tattoo artist, the barbers, the salon's hairdresser) he walks as Rockstar's
--- shop staff do: TASK_GO_STRAIGHT_TO_COORD at PEDMOVEBLENDRATIO_WALK with the ped's own walk (their barber script),
--- his face stressed. Ours before, the scared walk set (move_m/f@scared, feedback 2026-11-17: "the barber casually
--- walked over"), went at 2.1-2.8 m/s even at a walk's blend ratio: a jog (feedback 2026-11-28: "he sprinted to the
--- till, a walk would be better"). A shop's clerk left with that set from before is put back on his own walk.
local WALK = 1.0
local function scaredWalk(ped)
    ResetPedMovementClipset(ped, 0.25)
end

--- Where their till scene goes at a post. The stores: their own spot (`post.scene`). Every other shop with a
--- till on the map (ours, feedback 2026-11-28: the clerk "isn't always in the right spot ... the till doesn't
--- actually open"): on the till the map has there, turned as it is, as their scene stands on their till, at the
--- height it has over a store's floor (1 m: the clerk's feet on the floor). Where that counter is lower or higher
--- than a store's (the clothes shops 3 cm, the salon's desk 25 cm, the mask stall's table 14 cm), the till gets a
--- second scene of its own at its real height, run alongside. Returns the clerk's place, the till's (nil: the
--- same) and the map till; nil where the shop has no till (the Ponsonbys' card terminal).
local function placement(post)
    if Rob.hasScene(post) then return post.scene end
    local main = Rob.mainTill(post)
    if not main then return nil end
    local at = vec4(main.at.x, main.at.y, post.clerk.z - 0.02, main.yaw)
    if math.abs(main.origin.z - at.z) <= 0.03 then return at, nil, main end
    return at, vec4(main.origin.x, main.origin.y, main.origin.z, main.yaw), main
end
Rob.placement = placement

--- Does the clerk empty a till with their scene here (a store, or a shop with a till on the map)?
function Rob.scened(post)
    return Rob.hasScene(post) or Rob.mainTill(post) ~= nil
end

--- Walks him to where their scene starts him (nothing to do in a store: he stands there). True once there.
local walkMode = {}     -- post id -> 'nav' | 'straight': how the clerk is being walked to the scene
local stall = {}        -- post id -> { pos, at }: where he last moved from, and when

-- Ours: the scene only takes over once he stands on its start and faces its way. Started within 0.3 m mid-walk (the
-- Hawick barber, 2026-11-30: 0.22 m short and turned 62 degrees off), the scene put him there in one frame, a pop
-- in plain view; their stores never show it, the clerk stands on the spot already. The walk ends on the spot, he turns
-- on the spot to face their way (TASK_ACHIEVE_HEADING), then the scene starts.
local ON_SPOT, FACING = 0.03, 6.0
local GLIDE, GLIDE_MS = 0.4, 250

--- The last few centimetres he can't walk (a counter's edge, a table: the tattoo artist at Sandy Shores stopped
--- 0.17 m short, the mask stall's seller 0.18 m): he glides there over a quarter of a second, where the scene would
--- put him there in one frame.
local function glide(ped, start, heading)
    local from, h0 = GetEntityCoords(ped), GetEntityHeading(ped)
    local dh = (heading - h0 + 540.0) % 360.0 - 180.0
    local t0 = GetGameTimer()
    while true do
        local k = math.min((GetGameTimer() - t0) / GLIDE_MS, 1.0)
        local e = k * k * (3.0 - 2.0 * k)
        SetEntityCoordsNoOffset(ped, from.x + (start.x - from.x) * e, from.y + (start.y - from.y) * e, from.z, false, false, false)
        SetEntityHeading(ped, h0 + dh * e)
        if k >= 1.0 then return end
        Wait(0)
    end
end

local function atSceneStart(ped, post, at)
    local start = GetAnimInitialOffsetPosition(DICT, SCENE_ANIM, at.x, at.y, at.z, 0.0, 0.0, at.w, 0.0, 2)
    local rot = GetAnimInitialOffsetRotation(DICT, SCENE_ANIM, at.x, at.y, at.z, 0.0, 0.0, at.w, 0.0, 2)
    local pos = GetEntityCoords(ped)
    local away = math.sqrt((pos.x - start.x) ^ 2 + (pos.y - start.y) ^ 2)
    local off = math.abs((GetEntityHeading(ped) - rot.z + 540.0) % 360.0 - 180.0)
    local started = walkStarted[post.id]
    if away <= ON_SPOT and off <= FACING then return true end
    if taskActive(ped, 'SCRIPT_TASK_FOLLOW_NAV_MESH_TO_COORD') or taskActive(ped, 'SCRIPT_TASK_GO_STRAIGHT_TO_COORD')
        or taskActive(ped, 'SCRIPT_TASK_ACHIEVE_HEADING') then
        -- Pressed against the counter (some barbers' spot is inside its corner): as near as he gets.
        local now, last = GetGameTimer(), stall[post.id]
        if not last then
            last = { pos = pos, at = now, best = away, bestAt = now }
            stall[post.id] = last
        end
        if #(pos - last.pos) > 0.05 then last.pos, last.at = pos, now end
        if away < last.best - 0.05 then last.best, last.bestAt = away, now end
        -- Or walking on the spot against it (straight at it, no nearer for a while): the mask stall's seller shuffled
        -- 0.2 m to and fro at his table and never began (2026-12-24).
        local shuffling = walkMode[post.id] == 'straight' and now - last.bestAt > 2500
        if (now - last.at > 1500 or shuffling) and away <= 1.5 and walkMode[post.id] ~= 'turn' then
            -- As near as he gets: he faces their way on his feet first, so the scene doesn't spin him round (the
            -- mask stall's seller, short by 0.18 m, was turned 39 degrees in one frame, 2026-11-30).
            if off > FACING then
                walkMode[post.id] = 'turn'
                TaskAchieveHeading(ped, rot.z + 0.0, 1500)
                return false
            end
            if away <= GLIDE then glide(ped, start, rot.z) end
            return true
        end
        return false
    end
    if not started then
        StopAnimTask(ped, DICT, 'wary_loop', -4.0)
        ClearPedSecondaryTask(ped)
        -- Ours: he keeps an eye on the gun as he goes (head only; the walk turned it away and the salon's hairdresser
        -- walked off round the corner without a glance back, 2026-11-30).
        local robber = robberPed(Rob.state(post))
        if robber then TaskLookAtEntity(ped, robber, -1, 2048, 3) else TaskClearLookAt(ped) end
        SetFacialIdleAnimOverride(ped, 'mood_stressed_1', 0)
        walkStarted[post.id] = GetGameTimer()
        -- Round the counter if need be (the El Burro artist and the salon's hairdresser start in front of it): the
        -- navmesh walk their hold-up script has for the clerk (commented out in AM_HOLD_UP.sc, as he stands there
        -- already), sliding onto the spot and its heading at the end (ENAV_ADV_SLIDE_TO_COORD_AND_ACHIEVE_HEADING_AT_END).
        -- A short walk with nothing in the way goes straight: the navmesh route to a spot 0.5 m off at the Hawick
        -- barber went the wrong way first and turned her right round (2026-11-30).
        local ray = StartExpensiveSynchronousShapeTestLosProbe(pos.x, pos.y, pos.z - 0.4, start.x, start.y, pos.z - 0.4, 1 | 16, ped, 7)
        local _, blocked = GetShapeTestResult(ray)
        if away < 2.0 and blocked ~= 1 then
            walkMode[post.id] = 'straight'
            TaskGoStraightToCoord(ped, start.x, start.y, pos.z, WALK, 8000, rot.z + 0.0, 0.02)
            return false
        end
        walkMode[post.id] = 'nav'
        TaskFollowNavMeshToCoord(ped, start.x, start.y, start.z, WALK, 20000, 0.05, 2, rot.z + 0.0)
        return false
    end
    -- On the spot: turn to face their way, then the scene.
    if away <= ON_SPOT then
        if walkMode[post.id] == 'turn' then return true end    -- turned as far as he will
        walkMode[post.id] = 'turn'
        TaskAchieveHeading(ped, rot.z + 0.0, 1500)
        return false
    end
    -- The walk ended a few centimetres off it (it stops within its own radius): glide the rest, turning on the way.
    if away <= GLIDE and walkMode[post.id] ~= 'nav' then
        glide(ped, start, rot.z)
        return true
    end
    -- The navmesh walk ended short (behind some counters there is no navmesh: the walk ends at once): straight
    -- there instead, as their shop staff walk.
    if walkMode[post.id] == 'nav' then
        walkMode[post.id] = 'straight'
        TaskGoStraightToCoord(ped, start.x, start.y, pos.z, WALK, 8000, rot.z + 0.0, 0.02)
        return false
    end
    -- Both walks over (or turned where he stalled): as near as the counter lets him get.
    if away <= 1.5 or GetGameTimer() - started > 12000 then
        if away <= GLIDE then glide(ped, start, rot.z) end
        return true
    end
    TaskGoStraightToCoord(ped, start.x, start.y, pos.z, WALK, 8000, rot.z + 0.0, 0.02)
    return false
end

-- Ours: the bag's throw, where theirs would land it out of reach. Their anim throws the bag over the counter, 0.7 m
-- out on the customer's side and 1.1 m along: right for their stores, but at the barbers' glass case it landed in
-- the gap behind the case, where no robber can get to it (2026-11-29). In every shop but the stores, once it is out
-- of his hands (the scene at 0.86; he lets go at 0.85, it lands at 0.89) the client that controls it checks their
-- landing: floor under it, a clear arc to it, and the robber can walk to it (nothing between him and it at knee
-- height). If not, the bag gets a scene of its own, turned about where it is in the air: the rest of their throw,
-- the same arc, towards the robber (the turn, in steps of 15 degrees, whose landing passes and is nearest him, not
-- under his feet; the bag spins as it flies, so the turn doesn't show). Their bag clip is shorter than the scene
-- (21.6 s of 24.1): a scene with the bag alone counts its phase on the bag's clip, so it starts at the scene's
-- phase over that share.
local THROW_FROM = 0.86
local BAG_GONE = 0.85     -- he lets go of the bag here (their anim)
local thrown = {}       -- post id -> true once this client has watched for the throw
local turned = {}       -- post id -> true once the bag flies in a scene of its own (throw)
local stopped = {}      -- post id -> true once this client has ended the scene
local reached = {}      -- post id -> the furthest phase this client saw the clerk's scene at

local function bagShare()
    return GetAnimDuration(DICT, SCENE_ANIM .. '_bag') / GetAnimDuration(DICT, SCENE_ANIM)
end

--- The turn for the rest of the throw, the bag's spot on their clip it turns about, and where it then lands.
local function throwTurn(post, at, clipPhase, robber)
    local bagAnim = SCENE_ANIM .. '_bag'
    local rel = GetAnimInitialOffsetPosition(DICT, bagAnim, at.x, at.y, at.z, 0.0, 0.0, at.w, clipPhase, 2)
    local land = GetAnimInitialOffsetPosition(DICT, bagAnim, at.x, at.y, at.z, 0.0, 0.0, at.w, 1.0, 2)
    local target = robber and GetEntityCoords(robber) or post.bag.xyz
    local me = PlayerPedId()
    local best, bestAway, bestLand
    for step = -12, 12 do
        local r = math.rad(step * 15)
        local dx, dy = land.x - rel.x, land.y - rel.y
        local x, y = rel.x + dx * math.cos(r) - dy * math.sin(r), rel.y + dx * math.sin(r) + dy * math.cos(r)
        local floorRay = StartExpensiveSynchronousShapeTestLosProbe(x, y, land.z + 0.5, x, y, land.z - 0.5, 1 | 16, me, 7)
        local _, onFloor, floorAt = GetShapeTestResult(floorRay)
        -- their arc stays at about the height he lets go at (0.3 m over a counter) and drops at the end: level to
        -- over the landing, then down to it
        local arcRay = StartExpensiveSynchronousShapeTestLosProbe(rel.x, rel.y, rel.z, x, y, rel.z, 1 | 16, me, 7)
        local _, overHit = GetShapeTestResult(arcRay)
        local dropRay = StartExpensiveSynchronousShapeTestLosProbe(x, y, rel.z, x, y, land.z + 0.2, 1 | 16, me, 7)
        local _, dropHit = GetShapeTestResult(dropRay)
        local blocked = (overHit == 1 or dropHit == 1) and 1 or 0
        local reachRay = StartExpensiveSynchronousShapeTestLosProbe(target.x, target.y, land.z + 0.4, x, y, land.z + 0.4, 1 | 16, me, 7)
        local _, walledOff = GetShapeTestResult(reachRay)
        local away = math.sqrt((x - target.x) ^ 2 + (y - target.y) ^ 2)
        if onFloor == 1 and math.abs(floorAt.z - land.z) < 0.2 and blocked ~= 1 and walledOff ~= 1 and (not robber or away >= 0.6) then
            local spot = vec3(x, y, land.z)
            if step == 0 then return 0, rel, spot end     -- theirs lands fine: left as it is
            if not bestAway or away < bestAway then best, bestAway, bestLand = step * 15, away, spot end
        end
    end
    return best, rel, bestLand
end

--- Starts the rest of the throw turned (the bag's own scene, from where it is now on their clip).
local function throw(at, turn, scene, bag)
    local share = bagShare()
    local clipPhase = math.min(GetSynchronizedScenePhase(scene) / share, 1.0)
    local rel = GetAnimInitialOffsetPosition(DICT, SCENE_ANIM .. '_bag', at.x, at.y, at.z, 0.0, 0.0, at.w, clipPhase, 2)
    -- the scene's origin turned about the bag: the bag is where it was, the rest of its flight turned
    local r = math.rad(turn)
    local ox, oy = at.x - rel.x, at.y - rel.y
    local x, y = rel.x + ox * math.cos(r) - oy * math.sin(r), rel.y + ox * math.sin(r) + oy * math.cos(r)
    local own = NetworkCreateSynchronisedScene(x, y, at.z, 0.0, 0.0, at.w + turn, 2, true, false, 1.0, clipPhase,
        GetSynchronizedSceneRate(scene))
    NetworkAddEntityToSynchronisedScene(bag, own, DICT, SCENE_ANIM .. '_bag', 1000.0, -4.0, PROP_SCENE_FLAGS)
    NetworkStartSynchronisedScene(own)
end

--- Called with the scene running (a few times a second): 0.1 before the throw, works out the turn (a hundred shape
--- tests: not in the frame of the throw, where they would show as a hitch), then watches every frame (he lets go a
--- few frames before it lands) and turns it once.
local function throwBag(post, scene)
    if Rob.hasScene(post) or thrown[post.id] or GetSynchronizedScenePhase(scene) < THROW_FROM - 0.1 then return end
    thrown[post.id] = true
    local bag = Rob.prop(post, 'bag')
    if not bag or not NetworkHasControlOfEntity(bag) then return end
    local at = placement(post)
    local turn = throwTurn(post, at, THROW_FROM / bagShare(), robberPed(Rob.state(post)))
    if not turn or turn == 0 then return end
    CreateThread(function()
        local deadline = GetGameTimer() + 10000
        while GetGameTimer() < deadline and IsSynchronizedSceneRunning(scene) do
            if GetSynchronizedScenePhase(scene) >= THROW_FROM then
                if DoesEntityExist(bag) and NetworkHasControlOfEntity(bag) then
                    turned[post.id] = true
                    throw(at, turn, scene, bag)
                end
                return
            end
            Wait(0)
        end
    end)
end

--- Ours: the clerk is shot, scared off or goes for his gun with money in the bag. Until he throws it the bag is in his
--- hands, on his side of the counter, and stopping the scene dropped it there, behind the register (Joe, 2026-12-12:
--- "cash sometimes falls behind the register"; made to happen 2026-12-24, also with the bag already in the air).
--- It goes over the counter instead, from where it is to where his throw would land it, in one arc.
local TOSS_MS, TOSS_UP = 550, 0.45
local BAG_LANDED = 0.89
local function tossBag(post, bag, phase)
    if phase < R.fillFrom or phase >= BAG_LANDED or turned[post.id] then return end
    local at = placement(post)
    local turn, _, land = throwTurn(post, at, THROW_FROM / bagShare(), robberPed(Rob.state(post)))
    if not turn then return end
    turned[post.id] = true
    local rot = GetAnimInitialOffsetRotation(DICT, SCENE_ANIM .. '_bag', at.x, at.y, at.z, 0.0, 0.0, at.w, 1.0, 2)
    CreateThread(function()
        local from, t0 = GetEntityCoords(bag), GetGameTimer()
        SetEntityCollision(bag, false, false)
        FreezeEntityPosition(bag, true)
        while DoesEntityExist(bag) and GetGameTimer() - t0 < 5000 do
            -- control gone to another client half way: asked back, or the bag would hang frozen in the air
            while DoesEntityExist(bag) and not NetworkHasControlOfEntity(bag) and GetGameTimer() - t0 < 5000 do
                NetworkRequestControlOfEntity(bag)
                Wait(0)
            end
            if not DoesEntityExist(bag) then return end
            local k = math.min((GetGameTimer() - t0) / TOSS_MS, 1.0)
            local c = from + (land - from) * k
            SetEntityCoordsNoOffset(bag, c.x, c.y, c.z + TOSS_UP * 4.0 * k * (1.0 - k), false, false, false)
            if k >= 1.0 then
                SetEntityRotation(bag, rot.x, rot.y, rot.z + turn, 2, true)
                SetEntityCollision(bag, true, true)
                FreezeEntityPosition(bag, false)        -- the last centimetres to the floor by itself
                SetEntityDynamic(bag, true)
                SetEntityVelocity(bag, 0.0, 0.0, -0.5)
                return
            end
            Wait(0)
        end
    end)
end

local function startScene(ped, post, state, phase)
    if not loadDict(DICT) then return end
    local at, tillAt = placement(post)
    if not Rob.hasScene(post) and not atSceneStart(ped, post, at) then return end
    local bag, till = sceneProps(post)
    if not bag then return end
    walkStarted[post.id], walkMode[post.id], stall[post.id] = nil, nil, nil
    StopAnimTask(ped, DICT, 'wary_loop', -4.0)
    ClearPedSecondaryTask(ped)
    TaskLookAtEntity(ped, robberPed(state), 30000, 2048, 3)
    SetFacialIdleAnimOverride(ped, 'mood_stressed_1', 0)
    local scene = NetworkCreateSynchronisedScene(at.x, at.y, at.z, 0.0, 0.0, at.w, 2, true, false, 1.0, (phase or 0.0) + 0.0, 1.0)
    NetworkAddPedToSynchronisedScene(ped, scene, DICT, SCENE_ANIM, 4.0, -1.5, PED_SCENE_FLAGS, RBF_PLAYER_IMPACT, 1000.0, 0)
    SetEntityDynamic(bag, true)
    NetworkAddEntityToSynchronisedScene(bag, scene, DICT, SCENE_ANIM .. '_bag', 4.0, -4.0,
        Rob.hasScene(post) and PROP_SCENE_FLAGS or TURNED_BAG_FLAGS)
    local scene2
    if tillAt then
        scene2 = NetworkCreateSynchronisedScene(tillAt.x, tillAt.y, tillAt.z, 0.0, 0.0, tillAt.w, 2, true, false, 1.0, (phase or 0.0) + 0.0, 1.0)
        NetworkAddEntityToSynchronisedScene(till, scene2, DICT, SCENE_ANIM .. '_till', 4.0, -4.0, PROP_SCENE_FLAGS)
    else
        NetworkAddEntityToSynchronisedScene(till, scene, DICT, SCENE_ANIM .. '_till', 4.0, -4.0, PROP_SCENE_FLAGS)
    end
    NetworkStartSynchronisedScene(scene)
    if scene2 then NetworkStartSynchronisedScene(scene2) end
    starting[post.id], stopped[post.id] = GetGameTimer(), nil
    TriggerServerEvent('pd_robbery:server:props', post.id, NetworkGetNetworkIdFromEntity(bag), NetworkGetNetworkIdFromEntity(till), scene, scene2)
end

local function stopScene(post, state)
    -- Their drawer is out from 0.48: it stays out (stopping the scene would put the till back shut).
    local main = Rob.mainTill(post)
    local till = Rob.prop(post, 'till')
    local scene = runningScene(state, state.scene2 and 2 or 1)
    if main and till and scene and GetSynchronizedScenePhase(scene) >= Rob.DRAWER_PHASE and NetworkHasControlOfEntity(till) then
        Rob.holdDrawer(main, till)
    end
    local clerks = runningScene(state)
    -- His death can end it first: then as far as it was seen, here or by the server (another client may have gone on).
    local phase = clerks and GetSynchronizedScenePhase(clerks) or math.max(reached[post.id] or 0.0, state.phase or 0.0)
    if clerks then NetworkStopSynchronisedScene(state.scene) end
    if runningScene(state, 2) then NetworkStopSynchronisedScene(state.scene2) end
    starting[post.id], stopped[post.id] = nil, true
    -- The bag stays where it landed when he was done; cut short, it goes over the counter (tossBag).
    local bag = Rob.prop(post, 'bag')
    if bag and NetworkHasControlOfEntity(bag) and IsEntityVisible(bag) then
        SetEntityCollision(bag, true, true)
        if state.state ~= 'handsup' then tossBag(post, bag, phase) end
    end
end

--- Has the clerk's scene still to be ended here? Also when it isn't running any more: his death ends it by itself,
--- and the bag was left where that dropped it (2026-12-24).
local function sceneToEnd(post, state)
    return runningScene(state) or starting[post.id] or (reached[post.id] and not stopped[post.id])
end

--- Ends the till scene here if it is (or may be) running. For the states that cut it short.
function Rob.endScene(post, state)
    if sceneToEnd(post, state) then stopScene(post, state) end
end

-- ---- shops without the till scene (clothes and gun shops) -----------------------------------------------------

local TILL_DICT = 'oddjobs@shop_robbery@rob_till'
local bagMadeAt = {}    -- post id -> when this client put the bag on the counter
local plainSent = {}    -- post id -> this client told the server he is at the till

--- Emptying the till the plain way (only where the map has no till: the Ponsonbys' card terminal): to the till, facing it, then the same hands-in-the-drawer loop a player uses.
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
                walkStarted[post.id] = GetGameTimer()
            end
            TaskGoStraightToCoord(ped, spot.x, spot.y, pos.z, WALK, 8000, post.till.w, 0.1)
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
    if not plainSent[post.id] then
        plainSent[post.id] = true
        TriggerServerEvent('pd_robbery:server:props', post.id, nil, nil, nil, nil, true)   -- at the till: his clock starts
    end
end

-- ---- hands up: out of a robber's way ---------------------------------------------------------------------------
-- Ours (Joe, 2026-11-29): in the 24/7s the second till is along the narrow aisle behind the counter, past the clerk,
-- and a clerk standing there with his hands up blocked it. Rockstar's stores have one till, so nothing of theirs
-- covers it. A robber who comes behind the counter to within reach of him makes him back off along the aisle,
-- away from them, to the farthest clear spot up to 2.4 m off, and put his hands up again there facing them.

local ASIDE_REACH = 1.5     -- a robber this near him, behind the counter, has him step aside
local asideAt = {}          -- post id -> when he last stepped aside

--- A player behind the counter (on the clerk's side of the till) within reach of him, if there is one.
local function robberBehind(ped, post)
    local c = GetEntityCoords(ped)
    local main = Rob.mainTill(post)
    local t, h = main and main.at or post.till.xyz, math.rad(main and main.heading or post.till.w)
    local fx, fy = -math.sin(h), math.cos(h)        -- the till's front: the customer's side
    for _, player in ipairs(GetActivePlayers()) do
        local other = GetPlayerPed(player)
        if other ~= 0 and other ~= ped and not IsEntityDead(other) then
            local o = GetEntityCoords(other)
            if #(o - c) < ASIDE_REACH and (o.x - t.x) * fx + (o.y - t.y) * fy < -0.2 then return other, o end
        end
    end
    return nil
end

--- Steps him out of the way of a robber behind the counter. True while he is moving (or just started to).
local function stepAside(ped, post)
    if taskActive(ped, 'SCRIPT_TASK_PERFORM_SEQUENCE') then return true end
    local now = GetGameTimer()
    if now - (asideAt[post.id] or 0) < 2000 then return false end
    local other, o = robberBehind(ped, post)
    if not other then return false end
    local c = GetEntityCoords(ped)
    -- Along the counter (the aisle runs sideways to the till), on the side away from the robber first.
    local main = Rob.mainTill(post)
    local h = math.rad(main and main.heading or post.till.w)
    local rx, ry = math.cos(h), math.sin(h)
    if (c.x - o.x) * rx + (c.y - o.y) * ry < 0 then rx, ry = -rx, -ry end
    local to
    for _, side in ipairs({ 1, -1 }) do
        local dx, dy = rx * side, ry * side
        for _, d in ipairs({ 2.4, 1.8, 1.2 }) do
            -- at hip height: the counter is in the way, the aisle isn't
            local x, y = c.x + dx * d, c.y + dy * d
            local ray = StartExpensiveSynchronousShapeTestLosProbe(c.x, c.y, c.z - 0.4, x + dx * 0.3, y + dy * 0.3, c.z - 0.4, 1 | 16, ped, 7)
            local _, hit = GetShapeTestResult(ray)
            -- not onto the robber's side of him
            if hit == 0 and #(vec3(x, y, c.z) - o) > ASIDE_REACH then to = vec3(x, y, c.z) break end
        end
        if to then break end
    end
    asideAt[post.id] = now
    if not to then return false end
    ClearPedTasks(ped)
    local sequence = OpenSequenceTask()
    TaskGoStraightToCoord(0, to.x, to.y, to.z, WALK, 4000, GetHeadingFromVector_2d(o.x - to.x, o.y - to.y), 0.1)
    TaskHandsUp(0, -1, other, -1, false)
    CloseSequenceTask(sequence)
    TaskPerformSequence(ped, sequence)
    ClearSequenceTask(sequence)
    SetPedKeepTask(ped, true)
    return true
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
    if IsPedRagdoll(ped) or stepAside(ped, post) or taskActive(ped, 'SCRIPT_TASK_HANDS_UP') then return end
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
    if scared[post.id] then scaredWalk(ped) scared[post.id] = nil end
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
    if not Rob.scened(post) then return simpleEmptying(ped, post) end
    local scene = runningScene(state)
    if scene then
        reached[post.id] = math.max(reached[post.id] or 0.0, GetSynchronizedScenePhase(scene))
        setRate(state, state.rate or R.rateMin)
        throwBag(post, scene)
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
    -- Never the fill again from the start (Joe, 2026-12-11): a scene lost half way goes on where it was, and once
    -- the bag has left his hands he waits for the server's hands up.
    local was = math.max(reached[post.id] or 0.0, state.phase or 0.0)      -- the server's clock: this client may be new to it
    if was <= 0.0 then was = nil end
    if was and was >= BAG_GONE then return end
    if not IsPedRagdoll(ped) then startScene(ped, post, state, was) end
end

--- The register is done: hands up, facing whoever robbed him.
function behaviours.handsup(ped, post, state)
    if not Rob.scened(post) then return simpleHandsup(ped, post, state) end
    local scene = runningScene(state)
    if scene and GetSynchronizedScenePhase(scene) < 0.95 then
        setRate(state, R.rateMax)    -- the server's clock is ahead of the scene here: catch up
        throwBag(post, scene)
        local bag = Rob.prop(post, 'bag')
        if bag and not IsEntityVisible(bag) and NetworkHasControlOfEntity(bag) then
            SetEntityVisible(bag, true, false)
            SetEntityCollision(bag, true, true)
        end
        return
    end
    if scene or starting[post.id] then stopScene(post, state) end
    if IsPedRagdoll(ped) or stepAside(ped, post) or taskActive(ped, 'SCRIPT_TASK_HANDS_UP') then return end
    TaskHandsUp(ped, -1, robberPed(state), -1, false)
    SetRagdollBlockingFlags(ped, RBF_PLAYER_IMPACT)
    SetPedKeepTask(ped, true)
end

--- He runs for the back room and cowers there (their sequence).
function behaviours.flee(ped, post, state)
    if not Rob.hasScene(post) then
        if sceneToEnd(post, state) then stopScene(post, state) end
        return simpleFlee(ped)
    end
    if sceneToEnd(post, state) then stopScene(post, state) end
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
    if sceneToEnd(post, state) then stopScene(post, state) end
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
        return true
    end
    return false
end

--- Runs on every client near the post, a few times a second: hides the map's own till while the scene's
--- drawer stands in for it, has the clerk say his lines (on the client simulating him, heard by all) and
--- clears up when the store is back to normal.
Rob.watchers[#Rob.watchers + 1] = function(post, clerk, state, owner)
    local id = post.id

    -- The till's own sounds (the drawer, the cash) are in a sound bank the game only loads on request, as
    -- Rockstar's hold-up script does while a player is at a store. Asked for until it is there.
    if not bankLoaded then bankLoaded = RequestScriptAudioBank(CASH_BANK, false) and true or false end

    -- A map till and the scene till standing in for it: only one of them at a time (client/tills.lua).
    Rob.hideStoodIn(post, state)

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

    -- Another robbery than the one this client last saw here (it reopened while the player was away): what it
    -- remembers of the old one doesn't count.
    if state.run and state.run ~= lastRun[id] then
        lastRun[id] = state.run
        starting[id], walkStarted[id], plainSent[id], walkMode[id], asideAt[id] = nil, nil, nil, nil, nil
        thrown[id], turned[id], reached[id], stopped[id], stall[id] = nil, nil, nil, nil, nil
    end

    if state.state == 'idle' then
        -- Back to normal: anything of the scene the server didn't know about goes (also what an earlier run of
        -- this resource left behind), and so does the blood.
        removeProp(post, 'bag')
        local gone = removeProp(post, 'till')
        for _, till in ipairs(Rob.tills(post)) do      -- the tills robbed by hand
            local standIn = Rob.standIn(till)
            if standIn and NetworkHasControlOfEntity(standIn) then
                SetEntityAsMissionEntity(standIn, true, true)
                DeleteEntity(standIn)
                gone = true
            end
        end
        if gone then Rob.hideStoodIn(post, state) end   -- the map's tills are back as the scene's go, not a look later
        if lastState[id] ~= 'idle' then
            said[id], starting[id], walkStarted[id], plainSent[id], walkMode[id], asideAt[id] = {}, nil, nil, nil, nil, nil
            thrown[id], turned[id], reached[id], stopped[id], stall[id] = nil, nil, nil, nil, nil
            RemoveDecalsInRange(post.scene.x, post.scene.y, post.scene.z, 10.0)
        end
    end
    lastState[id] = state.state
end

