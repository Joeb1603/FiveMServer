-- The clerks. One networked ped per post, made by the server when a player first comes near and removed
-- when nobody is left, so every player sees the same clerk. Which client simulates him is up to the
-- game (whoever is nearest); client/clerks.lua makes that client do what the post's state asks for.
--
-- A post's public state is GlobalState['pdRob:<id>'] (see `publish`). States:
--   idle      the clerk is at his counter (or will be as soon as somebody comes near)
--   wary      somebody in the store has a weapon out
--   standoff  they have a gun on somebody and want them out; no robbery yet (server/standoff.lua)
--   held      somebody aims at them: hands up, nothing demanded yet (server/orders.lua)
--   emptying  he is filling the bag from the till
--   handsup   the register is done, his hands are up
--   attack    he is fighting back
--   flee      he ran for the back room
--   dead      he was killed; the body stays until the store reopens
-- From the moment a hold-up starts (or he dies) the store waits to be put back: as soon as every player
-- is away from it (the robbers died or left), or at `reopenAt` at the latest, everything is cleared away
-- and a new clerk turns up. Only `idle` stores serve customers.

Clerks = { posts = {} }

local R = Rob.rules
local MODEL_TIMEOUT_MS = 5000

for id, def in pairs(Rob.posts) do
    Clerks.posts[id] = { id = id, def = def, state = 'idle', ped = nil, net = nil, look = nil, reopenAt = nil }
end

--- Tells every client where a post stands. Only what a client needs to show the scene: the server's
--- rolls (how much cash, does he know the code, is he armed) never leave the server.
local function publish(post)
    GlobalState[Rob.stateKey(post.id)] = {
        state = post.state, net = post.net, look = post.look,
        robber = post.robber,       -- server id of the player he is watching
        rate = post.rate,           -- speed of the till scene
        bag = post.bag,             -- nil | 'ready' (on the counter) | 'taken'
        till = post.till,           -- nil | 'full' (can be emptied by hand) | 'busy' | 'empty'
        tills = post.rob and post.tills,      -- ours: the shop's other tills, key -> 'full' (some left) | 'busy' | 'empty' (none yet: full)
        open = post.open,           -- tills whose drawer is open: key (the clerk's: 'main') -> true
        warning = post.warning,     -- server id of the player he is telling to unmask or put a gun away (server/warnings.lua)
        reach = post.reach and post.reach.n,      -- his hand is going to the alarm (server/alarm.lua)
        out = post.out,             -- sent out into the open (post.open in the shop's data)
        down = post.down,           -- on their knees
        stubborn = post.rob and post.rob.stubborn or nil,       -- won't, until a shot lands near them (server/orders.lua)
        level = Rob.level and Rob.level(post.id) or 0,          -- how often this shop was robbed lately (server/memory.lua)
        line = post.line,           -- the last thing he said: { n = its number, what = the moment, i = which text }
        arms = post.arms,           -- what he fights with: { weapon, accuracy }
        scene = post.scene,         -- network id of the till scene, so any client can follow it
        run = post.rob and post.rob.startedAt,    -- tells one robbery of the shop from the next
        phase = post.rob and post.rob.phase,      -- how far he is with the bag, for a client that takes him over
        scene2 = post.scene2,       -- the till's own scene, where its counter isn't at a store's height
    }
end
Clerks.publish = publish

--- Changes a post's state and tells every client.
function Clerks.setState(post, state)
    post.state = state
    publish(post)
end

--- The clerk's entity, or nil when he doesn't exist right now.
function Clerks.ped(post)
    if post.ped and DoesEntityExist(post.ped) then return post.ped end
    return nil
end

--- The clerk's health as a client last sent it, or nil while there is none to go by. A ped no client
--- simulates reads 0 on the server (owner -1), and so does a new one until its first sync arrives: a clerk
--- made while the player near him was still loading the area after a long teleport, or with no player in
--- his routing bucket, used to count as killed within a second (the Ponsonbys assistant, 2026-11-17).
function Clerks.health(post)
    local ped = Clerks.ped(post)
    if not ped or NetworkGetEntityOwner(ped) == -1 then return nil end
    local health = GetEntityHealth(ped)
    if health >= 100 then post.synced = true end
    if not post.synced then return nil end
    return health
end

local function hour()
    local time = GlobalState.currentTime    -- Renewed-Weathersync's clock
    return type(time) == 'table' and tonumber(time.hour) or 12
end

local function spawn(post)
    local def = post.def
    post.spawning = true
    -- CreatePed puts the feet at the given height; the scene's start position is the ped's origin, a metre up.
    local ped = CreatePed(4, joaat(def.model), def.clerk.x, def.clerk.y, def.clerk.z - 1.0, def.clerk.w, true, true)
    local deadline = GetGameTimer() + MODEL_TIMEOUT_MS
    while not DoesEntityExist(ped) and GetGameTimer() < deadline do Wait(50) end
    post.spawning = false
    if not DoesEntityExist(ped) then
        print(('^3[pd_robbery] the clerk of post %d (%s) could not be created^7'):format(post.id, def.key))
        return
    end
    if post.state ~= 'idle' then      -- something happened while he was being made
        DeleteEntity(ped)
        return
    end
    if SetEntityOrphanMode then SetEntityOrphanMode(ped, 2) end   -- stays when the client simulating him leaves
    post.look = Rob.isDay(def, hour()) and 'day' or 'night'
    post.ped, post.net, post.synced = ped, NetworkGetNetworkIdFromEntity(ped), nil
    Entity(ped).state:set('pdClerk', { post = post.id, look = post.look }, true)
    publish(post)
end

local function remove(post)
    local ped = Clerks.ped(post)
    if ped then DeleteEntity(ped) end
    post.ped, post.net, post.synced = nil, nil, nil
end

--- Starts the store's cooldown, if it isn't running yet.
function Clerks.cooldown(post)
    if not post.reopenAt then post.reopenAt = GetGameTimer() + R.cooldownMs end
end

--- Everything back to normal: the old clerk (or his body) goes, a new one turns up when somebody is near.
function Clerks.reopen(post)
    remove(post)
    if Clerks.onReopen then Clerks.onReopen(post) end
    post.reopenAt, post.emptySince = nil, nil
    Clerks.setState(post, 'idle')
end

--- Called for each post once a second with the distance of the nearest player.
local function tick(post, nearest)
    local now = GetGameTimer()
    if post.reopenAt then
        -- Nobody about any more (the robbers died or left): the store is put back straight away.
        if nearest > R.resetRange then
            post.emptySince = post.emptySince or now
            if now - post.emptySince >= R.resetAfterMs then Clerks.reopen(post) end
        else
            post.emptySince = nil
        end
    end
    if post.reopenAt and now >= post.reopenAt then
        -- Somebody is still standing in it: at the latest a few minutes after its time.
        if now >= post.reopenAt + R.cooldownMs * 0.5 then Clerks.reopen(post) end
    end
    local ped = Clerks.ped(post)
    if post.ped and not ped then                 -- the entity went away under us (deleted by something else)
        post.ped, post.net = nil, nil
        if post.state ~= 'idle' and post.state ~= 'dead' then
            -- No clerk left to rob: nothing more happens here until the store reopens.
            Clerks.cooldown(post)
            if Clerks.onClerkGone then Clerks.onClerkGone(post) end
        end
        publish(post)
    end

    local health = Clerks.health(post)
    if health and post.state ~= 'dead' and health < 100 then
        local was = post.state
        Clerks.cooldown(post)
        Clerks.setState(post, 'dead')
        TriggerEvent('pd_robbery:server:clerkDied', post.id, was)
        return
    end

    if post.state == 'idle' then
        if not ped and not post.spawning and nearest <= R.spawnRange then
            CreateThread(function() spawn(post) end)
        elseif ped and nearest > R.despawnRange then
            remove(post)
            publish(post)
        end
    end
end

CreateThread(function()
    for _, post in pairs(Clerks.posts) do publish(post) end
    while true do
        local coords = {}
        for _, src in ipairs(GetPlayers()) do
            local ped = GetPlayerPed(src)
            -- Only players in the clerks' routing bucket (0): someone in a property instance can't see or
            -- simulate a clerk, so a clerk made for them would stand there with no client to run him.
            if ped ~= 0 and GetPlayerRoutingBucket(src) == 0 then coords[#coords + 1] = GetEntityCoords(ped) end
        end
        for _, post in pairs(Clerks.posts) do
            local nearest = math.huge
            local at = post.def.clerk.xyz
            for i = 1, #coords do
                local d = #(coords[i] - at)
                if d < nearest then nearest = d end
            end
            tick(post, nearest)
        end
        Wait(1000)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, post in pairs(Clerks.posts) do
        local ped = Clerks.ped(post)
        if ped then DeleteEntity(ped) end
        if Clerks.onReopen then Clerks.onReopen(post) end
        GlobalState[Rob.stateKey(post.id)] = nil
    end
end)

-- Console, dev only: where every post stands.
RegisterCommand('pd_robbery_posts', function(source)
    if source ~= 0 then return end
    for id = 1, #Clerks.posts do
        local post = Clerks.posts[id]
        print(('%2d %-22s %-8s clerk=%s look=%s reopen=%s'):format(id, post.def.key, post.state, tostring(Clerks.ped(post) ~= nil),
            tostring(post.look), post.reopenAt and math.ceil((post.reopenAt - GetGameTimer()) / 1000) .. 's' or '-'))
    end
end, true)
